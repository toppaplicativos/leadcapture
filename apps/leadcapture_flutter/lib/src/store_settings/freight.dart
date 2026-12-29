import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

const _green = Color(0xff174b39),
    _muted = Color(0xff6b746f),
    _stroke = Color(0xffe2e8e4),
    _wash = Color(0xffeef6f0);

abstract interface class FreightSettingsBackend {
  Future<JsonMap> get(Session session, String brandId, String path);
  Future<JsonMap> patch(
    Session session,
    String brandId,
    String path,
    JsonMap body,
  );
  Future<JsonMap> preview(
    Session session,
    String brandId,
    String path,
    JsonMap body,
  );
}

class HttpFreightSettingsBackend implements FreightSettingsBackend {
  HttpFreightSettingsBackend({http.Client? client, String origin = apiOrigin})
    : _client = client ?? http.Client(),
      _origin = Uri.parse(origin) {
    if ((_origin.scheme != 'https' &&
            !(_origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(_origin.host))) ||
        _origin.userInfo.isNotEmpty ||
        _origin.hasQuery ||
        _origin.hasFragment ||
        !['', '/'].contains(_origin.path)) {
      throw ArgumentError('Origem inválida');
    }
  }
  final http.Client _client;
  final Uri _origin;
  Future<JsonMap> _request(
    Session s,
    String brand,
    String path,
    String method, [
    JsonMap? body,
  ]) async {
    if (brand.isEmpty || !RegExp(r'^(/[a-zA-Z0-9_-]+)*$').hasMatch(path)) {
      throw const ApiFailure('Consulta inválida.');
    }
    try {
      final request =
          http.Request(
              method,
              _origin.resolve('/api/freight-settings-native$path'),
            )
            ..followRedirects = false
            ..headers.addAll({
              'Authorization': 'Bearer ${s.token}',
              'x-brand-id': brand,
              'Accept': 'application/json',
            });
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      final response = await http.Response.fromStream(
        await _client.send(request).timeout(const Duration(seconds: 20)),
      ).timeout(const Duration(seconds: 10));
      final result = object(jsonDecode(response.body));
      if (response.statusCode != 200 ||
          result['success'] != true ||
          result['brand_id'] != brand) {
        throw ApiFailure(switch (result['error']) {
          'revision_conflict' =>
            'Outra edição foi salva. Atualize e confira antes de tentar novamente.',
          'overlapping_tiers' =>
            'As faixas de distância não podem se sobrepor.',
          'radius_below_tiers' =>
            'O raio deve cobrir o teto de todas as faixas fechadas.',
          'invalid_tiers' =>
            'Confira os limites, os valores e os prazos das faixas.',
          'invalid_origin' => 'Confira o CEP e a UF da origem.',
          'invalid_phone' => 'Informe o telefone de expedição com DDD.',
          'invalid_pilot' =>
            'Informe uma retirada ou CEPs válidos e a respectiva tarifa.',
          'checkout_pilot_not_registered' =>
            'O checkout nativo ainda não está cadastrado para esta loja.',
          'freight_policy_required' => 'Defina uma tarifa ou faixa de entrega.',
          'weight_required' =>
            'Informe o peso mínimo antes de limitar o frete grátis por distância.',
          'pilot_disabled' => 'Edição indisponível nesta organização.',
          _ =>
            'Não foi possível confirmar as configurações. Verifique sua conexão.',
        }, status: response.statusCode);
      }
      return result;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure('Não foi possível confirmar a consulta.');
    }
  }

  @override
  Future<JsonMap> get(Session s, String b, String p) =>
      _request(s, b, p, 'GET');
  @override
  Future<JsonMap> patch(Session s, String b, String p, JsonMap body) =>
      _request(s, b, p, 'PATCH', body);
  @override
  Future<JsonMap> preview(Session s, String b, String p, JsonMap body) =>
      _request(s, b, p, 'POST', body);
}

/// Responsive freight studio; works inside the Store Settings workspace, no
/// extra organization switch or nested navigation stack.
class NativeFreightPanel extends StatefulWidget {
  const NativeFreightPanel({
    super.key,
    required this.session,
    required this.brandId,
    this.backend,
    this.storeId,
  });
  final Session session;
  final String brandId;
  final FreightSettingsBackend? backend;
  final String? storeId;
  @override
  State<NativeFreightPanel> createState() => NativeFreightPanelState();
}

class NativeFreightPanelState extends State<NativeFreightPanel> {
  late FreightSettingsBackend api;
  List<JsonMap> stores = [];
  String? storeId, revision, error, notice;
  bool loading = true, busy = false, editable = false, previewing = false;
  bool specifyPilot = false, dirty = false;
  int epoch = 0;
  int previewEpoch = 0;
  int sequence = 0;
  int selectionEpoch = 0;
  JsonMap? pilot, preview;
  String shipping = 'delivery', provider = 'auto', simMethod = 'delivery';
  final fields = <String, TextEditingController>{
    for (final k in [
      'delivery_fee',
      'delivery_radius_km',
      'free_shipping_above',
      'free_shipping_min_weight_kg',
      'free_shipping_max_distance_km',
      'default_eta_minutes',
      'delivery_time_text',
      'frete_texto',
      'expedition_phone',
      'cep',
      'address',
      'city',
      'state',
      'pickup_address',
      'delivery_prefixes',
      'delivery_cents',
      'distance',
      'subtotal',
      'weight',
    ])
      k: TextEditingController(),
  };
  List<_TierEdit> _tierEdits = [];
  @override
  void initState() {
    super.initState();
    api = widget.backend ?? HttpFreightSettingsBackend();
    fields['distance']!.text = '4';
    fields['subtotal']!.text = '90';
    fields['weight']!.text = '1';
    _load();
  }

  @override
  void didUpdateWidget(covariant NativeFreightPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.brandId != oldWidget.brandId ||
        widget.storeId != oldWidget.storeId ||
        widget.backend != oldWidget.backend) {
      api = widget.backend ?? HttpFreightSettingsBackend();
      _load();
    }
  }

  @override
  void dispose() {
    epoch++;
    for (final f in fields.values) {
      f.dispose();
    }
    for (final t in _tierEdits) {
      t.dispose();
    }
    super.dispose();
  }

  String val(String key) => fields[key]!.text.trim();
  double? n(String key) => _decimal(val(key));
  bool current(int e) => mounted && e == epoch;
  void _set(String k, dynamic v) {
    fields[k]!.text = v?.toString() ?? '';
  }

  void _apply(JsonMap data) {
    final lg = object(data['logistics']);
    revision = str(data['revision']);
    editable =
        data['mutation_enabled'] == true &&
        revision != null &&
        revision!.isNotEmpty;
    shipping =
        ['delivery', 'pickup', 'both', 'none'].contains(lg['shipping_mode'])
        ? str(lg['shipping_mode'])
        : 'delivery';
    provider = ['auto', 'brasilapi', 'viacep'].contains(lg['cep_provider'])
        ? str(lg['cep_provider'])
        : 'auto';
    if (shipping == 'pickup') {
      simMethod = 'pickup';
    } else {
      simMethod = 'delivery';
    }
    for (final k in [
      'delivery_fee',
      'delivery_radius_km',
      'free_shipping_above',
      'free_shipping_min_weight_kg',
      'free_shipping_max_distance_km',
      'default_eta_minutes',
      'delivery_time_text',
      'frete_texto',
      'expedition_phone',
    ]) {
      _set(k, lg[k]);
    }
    final origin = object(lg['origin']);
    for (final k in ['cep', 'address', 'city', 'state']) {
      _set(k, origin[k]);
    }
    for (final t in _tierEdits) {
      t.dispose();
    }
    _tierEdits = objects(lg['tiers']).map(_TierEdit.new).toList();
    pilot = data['pilot'] is Map ? object(data['pilot']) : null;
    _set('pickup_address', pilot?['pickup_address']);
    _set(
      'delivery_prefixes',
      (pilot?['delivery_prefixes'] as List? ?? []).join(', '),
    );
    _set(
      'delivery_cents',
      pilot?['delivery_cents'] == null
          ? null
          : (pilot!['delivery_cents'] as num) / 100,
    );
    specifyPilot = false;
    dirty = false;
    preview = null;
  }

  Future<void> _load([String? selected]) async {
    final e = ++epoch;
    previewEpoch++;
    setState(() {
      loading = true;
      busy = false;
      previewing = false;
      error = null;
      notice = null;
      revision = null;
      pilot = null;
      editable = false;
      preview = null;
    });
    try {
      final result = await api.get(widget.session, widget.brandId, '');
      if (!current(e)) {
        return;
      }
      stores = objects(result['stores']);
      final desired = selected ?? widget.storeId ?? storeId;
      final match = stores.where((s) => s['id'] == desired).firstOrNull;
      if (widget.storeId != null && match == null) {
        storeId = null;
        throw const ApiFailure('Loja indisponível nesta organização.');
      }
      storeId = str(match?['id'] ?? stores.firstOrNull?['id']);
      if (storeId!.isEmpty) {
        storeId = null;
        return;
      }
      final detail = await api.get(widget.session, widget.brandId, '/$storeId');
      if (!current(e)) {
        return;
      }
      _apply(detail);
    } catch (e2) {
      if (current(e)) {
        error = e2 is ApiFailure
            ? e2.message
            : 'Não foi possível carregar o frete.';
      }
    } finally {
      if (current(e)) {
        setState(() => loading = false);
      }
    }
  }

  JsonMap _payload() => {
    'shipping_mode': shipping,
    'cep_provider': provider,
    for (final k in [
      'delivery_fee',
      'delivery_radius_km',
      'free_shipping_above',
      'free_shipping_min_weight_kg',
      'free_shipping_max_distance_km',
      'default_eta_minutes',
    ])
      k: n(k),
    for (final k in ['delivery_time_text', 'frete_texto'])
      k: val(k).isEmpty ? null : val(k),
    'expedition_phone': val('expedition_phone').isEmpty
        ? null
        : val('expedition_phone').replaceAll(RegExp(r'\D'), ''),
    'origin': {
      for (final k in ['cep', 'address', 'city', 'state'])
        k: val(k).isEmpty
            ? null
            : k == 'cep'
            ? val(k).replaceAll(RegExp(r'\D'), '')
            : k == 'state'
            ? val(k).toUpperCase()
            : val(k),
    },
    'tiers': _tierEdits.map((t) => t.toJson()).toList(),
  };
  JsonMap _pilotPayload() {
    final cost = n('delivery_cents');
    return {
      'pickup_address': val('pickup_address').isEmpty
          ? null
          : val('pickup_address'),
      'delivery_prefixes': val(
        'delivery_prefixes',
      ).split(RegExp(r'[,;\s]+')).where((x) => x.isNotEmpty).toList(),
      'delivery_cents': cost == null ? null : (cost * 100).round(),
    };
  }

  Future<void> _save() async {
    if (!editable || busy || storeId == null || revision == null) {
      return;
    }
    final e = epoch;
    JsonMap body;
    try {
      body = {
        'revision': revision,
        'logistics': _payload(),
        if (specifyPilot && pilot != null) 'pilot': _pilotPayload(),
      };
    } on FormatException catch (ex) {
      setState(() => error = ex.message);
      return;
    }
    setState(() {
      busy = true;
      previewEpoch++;
      previewing = false;
      error = null;
      notice = null;
    });
    try {
      final res = await api.patch(
        widget.session,
        widget.brandId,
        '/$storeId',
        body,
      );
      if (!current(e)) {
        return;
      }
      _apply(res);
      notice = 'Configurações de frete salvas.';
    } catch (ex) {
      if (current(e)) {
        error = ex is ApiFailure
            ? ex.message
            : 'Não foi possível confirmar a gravação. Atualize antes de repetir.';
      }
    } finally {
      if (current(e)) {
        setState(() => busy = false);
      }
    }
  }

  Future<void> _simulate() async {
    if (storeId == null || previewing || busy) {
      return;
    }
    final e = epoch;
    final pe = ++previewEpoch;
    JsonMap payload;
    try {
      payload = {
        'logistics': _payload(),
        'simulation': {
          'distance_km': n('distance'),
          'cart_total': n('subtotal'),
          'weight_kg': n('weight'),
          'method': simMethod,
        },
      };
    } on FormatException catch (ex) {
      setState(() => error = ex.message);
      return;
    }
    setState(() {
      previewing = true;
      preview = null;
      error = null;
    });
    try {
      final res = await api.preview(
        widget.session,
        widget.brandId,
        '/$storeId/preview',
        payload,
      );
      if (current(e) && pe == previewEpoch) {
        preview = object(res['preview']);
      }
    } catch (ex) {
      if (current(e) && pe == previewEpoch) {
        error = ex is ApiFailure ? ex.message : 'Não foi possível simular.';
      }
    } finally {
      if (current(e) && pe == previewEpoch) {
        setState(() => previewing = false);
      }
    }
  }

  void _edit([bool markDirty = true]) {
    if (mounted) {
      setState(() {
        preview = null;
        previewEpoch++;
        previewing = false;
        notice = null;
        if (markDirty) {
          dirty = true;
        }
      });
    }
  }

  Future<void> _reload([String? selected]) async {
    if (dirty) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text("Descartar alteração de frete?"),
          content: const Text("As regras editadas ainda não foram salvas."),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text("Continuar editando"),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text("Descartar"),
            ),
          ],
        ),
      );
      if (discard != true || !mounted) {
        if (mounted) {
          setState(() => selectionEpoch++);
        }
        return;
      }
    }
    await _load(selected);
  }

  void _add() {
    final last = _tierEdits.lastOrNull;
    double? base;
    try {
      base = last == null ? 0 : _decimal(last.fields['to_km']!.text);
    } on FormatException catch (e) {
      setState(() => error = e.message);
      return;
    }
    if (base == null) {
      setState(
        () => error = 'Defina o teto da última faixa antes de adicionar outra.',
      );
      return;
    }
    final distanceFrom = base;
    final newId = 'tier_${DateTime.now().microsecondsSinceEpoch}_${sequence++}';
    setState(() {
      previewEpoch++;
      previewing = false;
      dirty = true;
      _tierEdits.add(
        _TierEdit({
          'id': newId,
          'label': 'Nova faixa',
          'mode': 'fixed',
          'from_km': distanceFrom,
          'to_km': distanceFrom + 5,
          'fixed_fee': 15,
          'eta_minutes': 60,
        }),
      );
      notice = null;
      preview = null;
    });
  }

  Widget _field(
    String key,
    String label, {
    String? hint,
    String? prefix,
    bool numeric = false,
    int lines = 1,
    bool sim = false,
  }) => TextField(
    controller: fields[key],
    enabled: sim ? !busy : editable && !busy,
    onChanged: (_) => _edit(!sim),
    keyboardType: numeric
        ? const TextInputType.numberWithOptions(decimal: true)
        : TextInputType.text,
    maxLines: lines,
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      prefixText: prefix,
      filled: true,
      fillColor: const Color(0xfffafbf9),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _stroke),
      ),
    ),
  );
  Widget _select<T>(
    String label,
    T value,
    Map<T, String> choices,
    ValueChanged<T> changed, {
    bool sim = false,
  }) {
    return DropdownButtonFormField<T>(
      initialValue: value,
      decoration: InputDecoration(
        labelText: label,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      ),
      isExpanded: true,
      items: choices.entries
          .map(
            (e) => DropdownMenuItem(
              value: e.key,
              child: Text(
                e.value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          )
          .toList(),
      onChanged: (sim ? !busy : editable && !busy)
          ? (v) {
              if (v != null) {
                setState(() => changed(v));
                _edit(!sim);
              }
            }
          : null,
    );
  }

  Widget _card(
    IconData icon,
    String title,
    String subtitle,
    List<Widget> children,
  ) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: _stroke),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: _wash,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: _green, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: _green,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: const TextStyle(fontSize: 12, color: _muted),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        ...children,
      ],
    ),
  );
  Widget _grid(List<Widget> children, {double min = 200}) => LayoutBuilder(
    builder: (context, b) {
      final count = b.maxWidth >= min * 3 + 24
          ? 3
          : b.maxWidth >= min * 2 + 12
          ? 2
          : 1;
      final width = (b.maxWidth - (count - 1) * 12) / count;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: children
            .map((w) => SizedBox(width: width, child: w))
            .toList(),
      );
    },
  );
  Widget _service() => _card(
    Icons.local_shipping_outlined,
    'Modalidades',
    'Escolha como os pedidos são recebidos.',
    [
      _select(
        'Tipo de entrega',
        shipping,
        {
          'delivery': 'Entrega',
          'pickup': 'Retirada na loja',
          'both': 'Entrega + retirada',
          'none': 'Sem frete (digital)',
        },
        (v) {
          shipping = v;
          if (v == 'pickup') {
            simMethod = 'pickup';
          } else {
            simMethod = 'delivery';
          }
        },
      ),
      const SizedBox(height: 12),
      _grid([
        _field(
          'delivery_fee',
          'Taxa de contingência',
          numeric: true,
          prefix: 'R\$ ',
          hint: 'Opcional',
        ),
        _field('delivery_radius_km', 'Raio máximo (km)', numeric: true),
        _field('default_eta_minutes', 'Prazo padrão (min)', numeric: true),
      ]),
      const SizedBox(height: 12),
      _field(
        'delivery_time_text',
        'Texto de prazo',
        hint: 'Ex.: Entrega no mesmo dia',
      ),
      const SizedBox(height: 12),
      _field('frete_texto', 'Política de frete', lines: 2),
      const SizedBox(height: 12),
      _field(
        'expedition_phone',
        'Telefone da expedição',
        hint: 'DDD e telefone',
      ),
    ],
  );
  Widget _origin() => _card(
    Icons.place_outlined,
    'Origem da entrega',
    'O endereço de referência para calcular distância.',
    [
      _grid([
        _field('cep', 'CEP da origem', hint: '00000-000'),
        _field('city', 'Cidade'),
        _field('state', 'UF', hint: 'SP'),
      ]),
      const SizedBox(height: 12),
      _field('address', 'Endereço completo'),
      const SizedBox(height: 12),
      _select('Consulta de CEP', provider, {
        'auto': 'Automático',
        'brasilapi': 'BrasilAPI',
        'viacep': 'ViaCEP',
      }, (v) => provider = v),
      const SizedBox(height: 8),
      const Text(
        'A alteração de endereço invalida coordenadas antigas. O web app calcula o CEP quando necessário.',
        style: TextStyle(color: _muted, fontSize: 12),
      ),
    ],
  );
  Widget _free() => _card(
    Icons.local_offer_outlined,
    'Frete grátis',
    'Regra por valor ou por peso; deixe vazio para desativar.',
    [
      _grid([
        _field(
          'free_shipping_above',
          'A partir de',
          numeric: true,
          prefix: 'R\$ ',
        ),
        _field(
          'free_shipping_min_weight_kg',
          'Peso mínimo (kg)',
          numeric: true,
        ),
        _field(
          'free_shipping_max_distance_km',
          'Limite do benefício (km)',
          numeric: true,
        ),
      ]),
    ],
  );
  Widget _tierCard(_TierEdit t, int i) => Container(
    decoration: BoxDecoration(
      color: const Color(0xfff8faf8),
      border: Border.all(color: _stroke),
      borderRadius: BorderRadius.circular(13),
    ),
    padding: const EdgeInsets.all(14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Faixa ${i + 1}',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  color: _green,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Remover faixa',
              onPressed: editable && !busy
                  ? () {
                      setState(() {
                        previewEpoch++;
                        previewing = false;
                        dirty = true;
                        _tierEdits.remove(t);
                        t.dispose();
                        preview = null;
                        notice = null;
                      });
                    }
                  : null,
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
        _grid([
          t.field(
            'label',
            'Nome da faixa',
            enabled: editable && !busy,
            onChange: _edit,
          ),
          _select('Cálculo', t.mode, {
            'fixed': 'Valor fixo',
            'per_km': 'Base + km',
            'km_range': 'Faixa fixa (legado)',
          }, (v) => t.mode = v),
          t.field(
            'from_km',
            'De (km)',
            numeric: true,
            enabled: editable && !busy,
            onChange: _edit,
          ),
          t.field(
            'to_km',
            'Até (km)',
            numeric: true,
            hint: 'Sem teto',
            enabled: editable && !busy,
            onChange: _edit,
          ),
          if (t.mode == 'per_km') ...[
            t.field(
              'base_fee',
              'Taxa base (R\$)',
              numeric: true,
              enabled: editable && !busy,
              onChange: _edit,
            ),
            t.field(
              'price_per_km',
              'Por km (R\$)',
              numeric: true,
              enabled: editable && !busy,
              onChange: _edit,
            ),
          ] else
            t.field(
              'fixed_fee',
              'Preço (R\$)',
              numeric: true,
              enabled: editable && !busy,
              onChange: _edit,
            ),
          t.field(
            'eta_minutes',
            'Prazo (min)',
            numeric: true,
            enabled: editable && !busy,
            onChange: _edit,
          ),
        ]),
      ],
    ),
  );
  Widget _tiers() => _card(
    Icons.route_outlined,
    'Faixas por distância',
    'Configure intervalos sem sobreposição. O menor intervalo vence no limite compartilhado.',
    [
      if (_tierEdits.isEmpty)
        const Text('Sem faixas cadastradas.', style: TextStyle(color: _muted)),
      for (var i = 0; i < _tierEdits.length; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _tierCard(_tierEdits[i], i),
        ),
      OutlinedButton.icon(
        onPressed: editable && !busy && _tierEdits.length < 25 ? _add : null,
        icon: const Icon(Icons.add),
        label: const Text('Adicionar faixa'),
      ),
    ],
  );
  Widget _pilot() => _card(
    Icons.phonelink_outlined,
    'Checkout nativo',
    'Regras simples, separadas do cálculo por quilômetros.',
    [
      if (pilot == null)
        const Text(
          'A loja ainda não possui configuração de checkout nativo. As regras web permanecem disponíveis; o cadastro e a ativação do piloto dependem de homologação.',
          style: TextStyle(color: _muted),
        )
      else ...[
        Row(
          children: [
            Icon(
              pilot!['enabled'] == true
                  ? Icons.check_circle_outline
                  : Icons.lock_outline,
              color: _green,
              size: 18,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                pilot!['enabled'] == true
                    ? 'Piloto cadastrado como habilitado'
                    : 'Piloto cadastrado, desativado',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          'O checkout simples valida prefixos de cinco dígitos do CEP e uma tarifa fixa. Não aplica as faixas ou o frete grátis do legado.',
          style: TextStyle(color: _muted, fontSize: 12),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: specifyPilot,
          onChanged: editable && !busy
              ? (v) => setState(() => specifyPilot = v)
              : null,
          title: const Text('Editar regras do piloto existente'),
        ),
        if (specifyPilot) ...[
          _field('pickup_address', 'Endereço público de retirada', lines: 2),
          const SizedBox(height: 12),
          _field('delivery_prefixes', 'Prefixos CEP', hint: '01001, 01002'),
          const SizedBox(height: 12),
          _field(
            'delivery_cents',
            'Tarifa do piloto',
            numeric: true,
            prefix: 'R\$ ',
          ),
          const SizedBox(height: 8),
          const Text(
            'Esta edição não ativa o checkout nem altera o limite de pedidos pendentes.',
            style: TextStyle(color: _muted, fontSize: 12),
          ),
        ],
      ],
    ],
  );
  Widget _simulator() => _card(
    Icons.calculate_outlined,
    'Simulador de regras',
    'Prévia com distância informada. Não consulta CEP, mapas ou transportadora.',
    [
      _select(
        'Modalidade',
        simMethod,
        {'delivery': 'Entrega', 'pickup': 'Retirada'},
        (v) => simMethod = v,
        sim: true,
      ),
      const SizedBox(height: 12),
      _grid([
        _field('distance', 'Distância (km)', numeric: true, sim: true),
        _field(
          'subtotal',
          'Valor da compra',
          numeric: true,
          prefix: 'R\$ ',
          sim: true,
        ),
        _field('weight', 'Peso (kg)', numeric: true, sim: true),
      ]),
      const SizedBox(height: 16),
      SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: previewing || busy ? null : _simulate,
          icon: previewing
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(Icons.calculate_outlined),
          label: Text(previewing ? 'Calculando…' : 'Simular frete'),
        ),
      ),
      if (preview != null) ...[
        const SizedBox(height: 16),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _wash,
            borderRadius: BorderRadius.circular(14),
          ),
          child: preview!['ok'] == true
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'FRETE ESTIMADO',
                      style: TextStyle(
                        color: _muted,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _money(preview!['fee']),
                      style: const TextStyle(
                        color: _green,
                        fontSize: 28,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    if (preview!['tier'] != null)
                      Text(
                        str(preview!['tier']),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    if (preview!['eta_minutes'] != null)
                      Text('Prazo estimado: ${preview!['eta_minutes']} min'),
                    const SizedBox(height: 8),
                    const Text(
                      'Estimativa das regras em edição, não é uma cotação de endereço real.',
                      style: TextStyle(fontSize: 11, color: _muted),
                    ),
                  ],
                )
              : Text(
                  switch (preview!['reason']) {
                    'outside_radius' => 'Fora da área de entrega.',
                    'no_tier' => 'Nenhuma faixa cobre a distância.',
                    'pickup_unavailable' => 'Retirada não disponível.',
                    'delivery_unavailable' => 'Entrega não disponível.',
                    'distance_required' =>
                      'Informe a distância ou configure uma taxa fixa.',
                    _ => 'Não há tarifa para esta simulação.',
                  },
                  style: const TextStyle(
                    color: _green,
                    fontWeight: FontWeight.w700,
                  ),
                ),
        ),
      ],
    ],
  );
  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(50),
          child: CircularProgressIndicator(),
        ),
      );
    }
    if (storeId == null || revision == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.local_shipping_outlined, size: 42, color: _muted),
              const SizedBox(height: 10),
              Text(error ?? 'Nenhuma loja disponível.'),
              TextButton(
                onPressed: _load,
                child: const Text('Tentar novamente'),
              ),
            ],
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, b) {
        final wide = b.maxWidth >= 920;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                SizedBox(
                  width: wide ? 420 : b.maxWidth - 8,
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Frete & entrega',
                        style: TextStyle(
                          fontSize: 27,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -.8,
                          color: _green,
                        ),
                      ),
                      Text(
                        'Origem, cobertura, tarifas e benefícios.',
                        style: TextStyle(color: _muted),
                      ),
                    ],
                  ),
                ),
                if (widget.storeId == null && stores.length > 1)
                  SizedBox(
                    width: 220,
                    child: DropdownButtonFormField<String>(
                      key: ValueKey("store-$selectionEpoch-$storeId"),
                      initialValue: storeId,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Loja'),
                      items: stores
                          .map(
                            (s) => DropdownMenuItem(
                              value: str(s['id']),
                              child: Text(
                                str(s['name']),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: busy
                          ? null
                          : (v) {
                              if (v != null) {
                                _reload(v);
                              }
                            },
                    ),
                  ),
                OutlinedButton.icon(
                  onPressed: busy ? null : () => _reload(storeId),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Atualizar'),
                ),
                FilledButton.icon(
                  onPressed: editable && !busy ? _save : null,
                  icon: busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.check),
                  label: Text(busy ? 'Salvando…' : 'Salvar frete'),
                ),
              ],
            ),
            if (!editable)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'Modo consulta · alterações dependem da habilitação da organização.',
                  style: TextStyle(color: _muted),
                ),
              ),
            if (error != null)
              Container(
                margin: const EdgeInsets.only(top: 12),
                padding: const EdgeInsets.all(12),
                width: double.infinity,
                decoration: BoxDecoration(
                  color: const Color(0xffffefea),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  error!,
                  style: const TextStyle(color: Color(0xff993d2f)),
                ),
              ),
            if (notice != null)
              Container(
                margin: const EdgeInsets.only(top: 12),
                padding: const EdgeInsets.all(12),
                width: double.infinity,
                decoration: BoxDecoration(
                  color: _wash,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  notice!,
                  style: const TextStyle(
                    color: _green,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            const SizedBox(height: 18),
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 6,
                    child: Column(
                      children: [
                        _service(),
                        const SizedBox(height: 14),
                        _origin(),
                        const SizedBox(height: 14),
                        _tiers(),
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    flex: 4,
                    child: Column(
                      children: [
                        _simulator(),
                        const SizedBox(height: 14),
                        _free(),
                        const SizedBox(height: 14),
                        _pilot(),
                      ],
                    ),
                  ),
                ],
              )
            else
              Column(
                children: [
                  _service(),
                  const SizedBox(height: 14),
                  _origin(),
                  const SizedBox(height: 14),
                  _free(),
                  const SizedBox(height: 14),
                  _tiers(),
                  const SizedBox(height: 14),
                  _simulator(),
                  const SizedBox(height: 14),
                  _pilot(),
                ],
              ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: editable && !busy ? _save : null,
                icon: const Icon(Icons.check),
                label: const Text("Salvar alterações de frete"),
              ),
            ),
            const SizedBox(height: 20),
          ],
        );
      },
    );
  }
}

double? _decimal(String raw) {
  final v = raw.trim().replaceAll(',', '.');
  if (v.isEmpty) {
    return null;
  }
  final n = double.tryParse(v);
  if (n == null || !n.isFinite || n < 0) {
    throw const FormatException('Informe valores numéricos não negativos.');
  }
  return n;
}

String _money(dynamic value) => value is num
    ? 'R\$ ${value.toStringAsFixed(2).replaceFirst('.', ',')}'
    : '—';

class _TierEdit {
  _TierEdit(JsonMap j)
    : id = str(j['id']),
      mode = ['fixed', 'km_range', 'per_km'].contains(j['mode'])
          ? str(j['mode'])
          : 'fixed',
      fields = {
        for (final k in [
          'label',
          'from_km',
          'to_km',
          'fixed_fee',
          'base_fee',
          'price_per_km',
          'eta_minutes',
        ])
          k: TextEditingController(text: j[k]?.toString() ?? ''),
      };
  final String id;
  String mode;
  final Map<String, TextEditingController> fields;
  JsonMap toJson() => {
    'id': id,
    'mode': mode,
    'label': fields['label']!.text.trim(),
    for (final k in [
      'from_km',
      'to_km',
      'fixed_fee',
      'base_fee',
      'price_per_km',
      'eta_minutes',
    ])
      k: _decimal(fields[k]!.text),
  };
  Widget field(
    String key,
    String label, {
    bool numeric = false,
    String? hint,
    required bool enabled,
    required VoidCallback onChange,
  }) => TextField(
    controller: fields[key],
    enabled: enabled,
    onChanged: (_) => onChange(),
    keyboardType: numeric
        ? const TextInputType.numberWithOptions(decimal: true)
        : TextInputType.text,
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
    ),
  );
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
  }
}
