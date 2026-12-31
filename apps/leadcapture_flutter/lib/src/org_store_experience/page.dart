import 'dart:convert';
import 'package:flutter/material.dart';
import '../backend.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';
import 'preview.dart';

const _ink = Color(0xff173d30),
    _green = Color(0xff1d684f),
    _quiet = Color(0xff65736b),
    _bg = Color(0xfff3f6f2),
    _border = Color(0xffdce5dd);
const _tabs = [
  ('Vitrine', Icons.storefront_outlined),
  ('Contato', Icons.forum_outlined),
  ('Links', Icons.link_outlined),
  ('App', Icons.install_mobile_outlined),
  ('Clientes', Icons.people_outline),
];

class OrgStoreExperiencePage extends StatefulWidget {
  const OrgStoreExperiencePage({
    super.key,
    required this.session,
    required this.workspace,
    required this.toolPath,
    required this.onLogout,
    this.api,
    this.qa = false,
  });
  final Session session;
  final WorkspaceBackend workspace;
  final String toolPath;
  final VoidCallback onLogout;
  final StoreExperienceBackend? api;
  final bool qa;
  @override
  State<OrgStoreExperiencePage> createState() => _OrgStoreExperiencePageState();
}

class _OrgStoreExperiencePageState extends State<OrgStoreExperiencePage> {
  late final StoreExperienceBackend api =
      widget.api ?? HttpStoreExperienceBackend();
  BrandChoice? brand;
  List<BrandChoice> brands = [];
  WorkspaceAccess? access;
  List<JsonMap> stores = [];
  ExperienceDetail? detail;
  JsonMap? doc;
  int epoch = 0, resetEpoch = 0, tab = 0, draftRevision = 0;
  String? draftSource,
      error,
      pendingSignature,
      pendingOp,
      applySignature,
      applyOp;
  String? applyReceipt;
  bool loading = true,
      saving = false,
      dirty = false,
      previewOnly = false,
      productPage = false,
      expired = false;
  @override
  void initState() {
    super.initState();
    _load();
  }

  bool current(int n) => mounted && n == epoch;
  bool get stale =>
      detail != null &&
      draftSource != null &&
      draftSource != detail!.sourceRevision;
  bool get editable =>
      detail?.privateEnabled == true && !stale && !saving && !loading;
  Future<void> _load({BrandChoice? target, String? storeId}) async {
    final n = ++epoch;
    setState(() {
      loading = true;
      error = null;
      expired = false;
      detail = null;
      doc = null;
      dirty = false;
      access = null;
      stores = [];
      brand = null;
      pendingSignature = null;
      pendingOp = null;
      applySignature = null;
      applyOp = null;
      applyReceipt = null;
    });
    try {
      final set = await widget.workspace.brands(widget.session);
      if (!current(n)) return;
      final pick = set.items
          .where((b) => b.available && b.id == (target?.id ?? set.activeId))
          .firstOrNull;
      setState(() => brands = set.items);
      if (pick == null) {
        throw const ApiFailure('Selecione uma organização ativa.');
      }
      if (target != null && target.id != set.activeId) {
        await widget.workspace.activateBrand(widget.session, pick.id);
      }
      if (!current(n)) return;
      final entitlement = await widget.workspace.access(
        widget.session,
        pick.id,
      );
      if (!current(n)) return;
      setState(() {
        brand = pick;
        access = entitlement;
      });
      if (!entitlement.brandActive ||
          entitlement.maintenance ||
          entitlement.modules['catalog'] != true) {
        throw const ApiFailure(
          'Configuração da loja indisponível nesta organização.',
        );
      }
      final all = await api.list(widget.session, pick.id);
      if (!current(n)) return;
      setState(() => stores = all.stores);
      if (stores.isEmpty) {
        throw const ApiFailure(
          'Nenhuma loja ativa ou rascunho encontrado. Configure uma loja na central.',
        );
      }
      final id = storeId != null && stores.any((s) => s['id'] == storeId)
          ? storeId
          : exText(stores.first['id']);
      final next = await api.detail(widget.session, pick.id, id);
      if (!current(n)) return;
      setState(() {
        detail = next;
        doc = cloneDocument(next.draft?.document ?? next.source);
        draftRevision = next.draft?.revision ?? 0;
        draftSource = next.draft?.sourceRevision;
        resetEpoch++;
      });
    } catch (e) {
      if (current(n)) {
        setState(() {
          error = e is ApiFailure
              ? e.message
              : 'Não foi possível carregar a experiência.';
          expired = e is ApiFailure && e.status == 401;
        });
      }
    } finally {
      if (current(n)) setState(() => loading = false);
    }
  }

  Future<bool> _confirmLeave() async {
    if (saving) return false;
    if (!dirty) return true;
    return await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Descartar alterações locais?'),
            content: const Text(
              'A última proposta confirmada continuará salva na organização.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Continuar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Descartar'),
              ),
            ],
          ),
        ) ==
        true;
  }

  Future<void> _navigate(String path) async => openDesktopDestination(
    context,
    path: path,
    currentPath: widget.toolPath,
    session: widget.session,
    access: access,
    enabled: !loading && !saving,
    confirmLeave: _confirmLeave,
  );
  Future<void> _chooseBrand() async {
    if (!await _confirmLeave() || !mounted) return;
    final pick = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Escolha a organização')),
            for (final b in brands)
              ListTile(
                enabled: b.available,
                leading: const Icon(Icons.business_outlined),
                title: Text(b.name),
                trailing: b.id == brand?.id
                    ? const Icon(Icons.check, color: _green)
                    : null,
                onTap: () => Navigator.pop(c, b),
              ),
          ],
        ),
      ),
    );
    if (pick != null && mounted && pick.id != brand?.id) {
      await _load(target: pick);
    }
  }

  Future<void> _chooseStore() async {
    if (!await _confirmLeave() || !mounted) return;
    final pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Escolha a loja')),
            for (final s in stores)
              ListTile(
                leading: const Icon(Icons.storefront_outlined),
                title: Text(exText(s['name'])),
                subtitle: Text('/${exText(s['slug'])}'),
                trailing: s['id'] == detail?.storeId
                    ? const Icon(Icons.check, color: _green)
                    : null,
                onTap: () => Navigator.pop(c, s['id'] as String),
              ),
          ],
        ),
      ),
    );
    if (pick != null && mounted && pick != detail?.storeId) {
      await _load(target: brand, storeId: pick);
    }
  }

  Future<void> _refresh() async {
    if (await _confirmLeave() && mounted) {
      await _load(target: brand, storeId: detail?.storeId);
    }
  }

  Future<void> _resetSource() async {
    if (detail == null || saving) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Recomeçar da origem atual?'),
        content: const Text(
          'A proposta local passará a usar a configuração vigente da loja. Nada será publicado.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Carregar origem'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() {
      doc = cloneDocument(detail!.source);
      draftSource = detail!.sourceRevision;
      dirty = true;
      resetEpoch++;
      error = null;
      pendingSignature = null;
      pendingOp = null;
    });
  }

  JsonMap group(String key) => exMap(doc![key]);
  // Mutations are on a local proposal only; never write any canonical setting.
  void _set(String section, String field, dynamic value) {
    if (!editable) return;
    setState(() {
      (doc![section] as Map)[field] = value;
      dirty = true;
      error = null;
    });
  }

  void _setButton(String field, dynamic value) {
    if (!editable) return;
    setState(() {
      final b = doc!['whatsapp']['button'] as Map;
      b[field] = value;
      if (b['shape'] == 'circle') {
        b['content'] = 'icon';
      }
      dirty = true;
      error = null;
    });
  }

  Future<void> _save() async {
    final b = brand, det = detail, document = doc;
    if (!editable || b == null || det == null || document == null || !dirty) {
      return;
    }
    final signature = jsonEncode([
      det.storeId,
      draftRevision,
      det.sourceRevision,
      document,
    ]);
    if (signature != pendingSignature) {
      pendingSignature = signature;
      pendingOp = experienceOperation();
    }
    final body = <String, dynamic>{
      'operation_id': pendingOp,
      'revision': draftRevision,
      'source_revision': det.sourceRevision,
      'document': cloneDocument(document),
    };
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final result = await api.save(widget.session, b.id, det.storeId, body);
      if (!mounted) return;
      setState(() {
        draftRevision = result.revision;
        draftSource = result.sourceRevision;
        doc = cloneDocument(result.document);
        dirty = false;
        pendingOp = null;
        pendingSignature = null;
        resetEpoch++;
      });
      _notice('Versão privada confirmada. Nenhuma mudança publicada.');
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiFailure
              ? e.message
              : 'Salvamento não confirmado. Repita a mesma operação.',
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _apply() async {
    final b = brand, det = detail;
    if (!editable ||
        dirty ||
        draftRevision < 1 ||
        det?.applyEnabled != true ||
        b == null ||
        det == null) {
      return;
    }
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Aplicar campos homologados?'),
        content: const Text(
          'Somente campos conhecidos de anúncio, confiança (visibilidade), conversão, contato, PWA, texto de compartilhamento, carrossel e SEO serão mesclados. Tipos de cliente, itens personalizados de confiança, imagem e modelo de layout continuam privados. Nenhum serviço externo é acionado.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Confirmar aplicação'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    final signature = jsonEncode([
      det.storeId,
      draftRevision,
      det.sourceRevision,
    ]);
    if (signature != applySignature) {
      applySignature = signature;
      applyOp = experienceOperation();
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final result = await api.apply(widget.session, b.id, det.storeId, {
        'operation_id': applyOp,
        'revision': draftRevision,
        'source_revision': det.sourceRevision,
        'confirm': true,
      });
      if (!mounted) return;
      final outcome =
          '${result.applied.length} campo(s) aplicados • ${result.deferred.length} permanecem privados.';
      await _load(target: b, storeId: det.storeId);
      if (mounted) {
        setState(() => applyReceipt = outcome);
        _notice(outcome);
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiFailure
              ? e.message
              : 'Aplicação não confirmada. Repita para recuperar o recibo.',
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  void _notice(String t) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          margin: EdgeInsets.fromLTRB(
            12,
            0,
            12,
            MediaQuery.sizeOf(context).width < 650 ? 145 : 70,
          ),
          content: Text(t),
        ),
      );
    }
  }

  Future<void> _promoDate() async {
    final now = DateTime.now().toUtc().subtract(const Duration(hours: 3)),
        first = DateTime(now.year, now.month, now.day);
    final d = await showDatePicker(
      context: context,
      initialDate: first.add(const Duration(days: 1)),
      firstDate: first,
      lastDate: first.add(const Duration(days: 730)),
    );
    if (d == null || !mounted) return;
    final tm = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 20, minute: 0),
    );
    if (tm == null || !mounted) return;
    final utc = DateTime.utc(
      d.year,
      d.month,
      d.day,
      tm.hour,
      tm.minute,
    ).add(const Duration(hours: 3));
    if (!utc.isAfter(DateTime.now().toUtc())) {
      _notice('Escolha uma data e hora futura.');
      return;
    }
    _set('conversion', 'promo_ends_at', utc.toIso8601String());
  }

  String _promoLabel() {
    final raw = exText(group('conversion')['promo_ends_at']);
    if (raw.isEmpty) return 'Sem término informado';
    final d = DateTime.tryParse(
      raw,
    )?.toUtc().subtract(const Duration(hours: 3));
    if (d == null) return 'Data não confirmada';
    String f(int n) => n.toString().padLeft(2, '0');
    return '${f(d.day)}/${f(d.month)}/${d.year} • ${f(d.hour)}:${f(d.minute)} BRT';
  }

  List<JsonMap> get changes => exList(doc!['client_changes'], max: 30);
  Future<void> _editType({JsonMap? existing, int? at}) async {
    if (!editable) return;
    if (at == null && changes.length >= 30) {
      _notice("Limite de 30 propostas de classificação.");
      return;
    }
    final c = at != null ? changes[at] : existing;
    var name = exText(c?['name']),
        desc = exText(c?['description']),
        color = exText(c?['color'], '#25D366');
    final form = GlobalKey<FormState>();
    final id = existing?['id'] ?? (at != null ? changes[at]['id'] : null),
        action = id == null ? 'create' : 'update';
    final choice = await showDialog<JsonMap>(
      context: context,
      barrierDismissible: false,
      builder: (cx) => AlertDialog(
        title: Text(
          id == null ? 'Propor tipo de cliente' : 'Propor edição de tipo',
        ),
        content: SingleChildScrollView(
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: name,
                  onChanged: (value) => name = value,
                  maxLength: 100,
                  decoration: const InputDecoration(labelText: 'Nome'),
                  validator: (v) =>
                      v == null || v.trim().isEmpty ? 'Nome obrigatório' : null,
                ),
                const SizedBox(height: 8),
                TextFormField(
                  initialValue: desc,
                  onChanged: (value) => desc = value,
                  maxLength: 500,
                  maxLines: 2,
                  decoration: const InputDecoration(labelText: 'Descrição'),
                ),
                const SizedBox(height: 8),
                TextFormField(
                  initialValue: color,
                  onChanged: (value) => color = value,
                  maxLength: 7,
                  decoration: const InputDecoration(labelText: 'Cor #RRGGBB'),
                  validator: (v) =>
                      RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(v ?? '')
                      ? null
                      : 'Cor inválida',
                ),
                const Text(
                  'Esta proposta não modifica o cadastro dos clientes.',
                  style: TextStyle(fontSize: 11, color: _quiet),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(cx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(cx, {
                  'action': action,
                  'id': id,
                  'name': name.trim(),
                  'description': desc.trim(),
                  'color': color.toUpperCase().trim(),
                });
              }
            },
            child: const Text('Confirmar proposta'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted || !editable) return;
    final next = changes;
    if (at != null) {
      next[at] = choice;
    } else {
      next.add(choice);
    }
    setState(() {
      doc!['client_changes'] = next;
      dirty = true;
      error = null;
    });
  }

  Future<void> _removeType(JsonMap row, int? at) async {
    if (!editable) return;
    if (at == null && changes.length >= 30) {
      _notice("Limite de 30 propostas de classificação.");
      return;
    }
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(
          row['id'] != null
              ? 'Propor retirada de tipo?'
              : 'Excluir proposta de criação?',
        ),
        content: const Text(
          'A classificação atual e os pedidos existentes não serão alterados.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Confirmar'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted || !editable) return;
    final list = changes;
    if (row['id'] == null && at != null) {
      list.removeAt(at);
    } else {
      final value = {'action': 'archive', 'id': row['id']};
      if (at != null) {
        list[at] = value;
      } else {
        list.add(value);
      }
    }
    setState(() {
      doc!['client_changes'] = list;
      dirty = true;
      error = null;
    });
  }

  void _undoType(int at) {
    if (!editable) return;
    final list = changes..removeAt(at);
    setState(() {
      doc!['client_changes'] = list;
      dirty = true;
      error = null;
    });
  }

  Widget _card(List<Widget> children) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: _border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
  Widget _title(String name, [String? desc]) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          name,
          style: const TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 17,
            color: _ink,
          ),
        ),
        if (desc != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              desc,
              style: const TextStyle(color: _quiet, fontSize: 12, height: 1.4),
            ),
          ),
      ],
    ),
  );
  Widget _switch(String section, String key, String name, [String? desc]) =>
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        value: group(section)[key] == true,
        onChanged: editable ? (v) => _set(section, key, v) : null,
        title: Text(
          name,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
        ),
        subtitle: desc == null
            ? null
            : Text(desc, style: const TextStyle(fontSize: 11, color: _quiet)),
        activeThumbColor: _green,
      );
  Widget _text(
    String section,
    String key,
    String label,
    int max, {
    int lines = 1,
    String? hint,
    bool button = false,
  }) {
    final value = button
        ? exMap(group('whatsapp')['button'])[key]
        : group(section)[key];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        key: ValueKey('ex-$section-$key-$resetEpoch'),
        initialValue: exText(value),
        enabled: editable,
        maxLength: max,
        maxLines: lines,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          counterText: '',
          isDense: true,
          filled: true,
          fillColor: _bg,
          border: OutlineInputBorder(
            borderSide: BorderSide.none,
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        onChanged: (v) => button ? _setButton(key, v) : _set(section, key, v),
      ),
    );
  }

  Widget _select(
    String section,
    String key,
    String label,
    List<(String, String)> opts, {
    bool button = false,
  }) {
    final value = button
        ? exMap(group('whatsapp')['button'])[key]
        : group(section)[key];
    final items = [...opts];
    if (value is String && !items.any((x) => x.$1 == value)) {
      items.add((value, value.isEmpty ? 'Não registrado' : value));
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          filled: true,
          fillColor: _bg,
          border: OutlineInputBorder(
            borderSide: BorderSide.none,
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            key: ValueKey('ex-$section-$key'),
            value: items.any((x) => x.$1 == value) ? value as String : null,
            isExpanded: true,
            isDense: true,
            items: [
              for (final e in items)
                DropdownMenuItem(
                  value: e.$1,
                  child: Text(
                    e.$2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
            ],
            onChanged: editable
                ? (v) {
                    if (v != null) {
                      if (button) {
                        _setButton(key, v);
                      } else {
                        _set(section, key, v);
                      }
                    }
                  }
                : null,
          ),
        ),
      ),
    );
  }

  Widget _info(String message) => _card([
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.info_outline, color: _green, size: 18),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            message,
            style: const TextStyle(color: _quiet, fontSize: 12, height: 1.4),
          ),
        ),
      ],
    ),
  ]);
  List<Widget> _conversion() => [
    _card([
      _title(
        'Barra de anúncio',
        'Complete os controles de visibilidade e interação.',
      ),
      _switch('announcement', 'enabled', 'Exibir faixa'),
      _switch('announcement', 'dismissible', 'Cliente pode fechar'),
      _text('announcement', 'text', 'Texto da faixa', 160),
      _text(
        'announcement',
        'link_url',
        'URL HTTPS opcional',
        1000,
        hint: 'https://...',
      ),
    ]),
    _card([
      _title('Faixa de confiança', 'Frete, prazo e pagamento, sem WhatsApp.'),
      _switch('trust', 'enabled', 'Exibir faixa de confiança'),
      TextFormField(
        key: ValueKey('ex-trust-items-$resetEpoch'),
        initialValue: (group('trust')['items'] as List).join('\n'),
        maxLines: 3,
        maxLength: 150,
        enabled: editable,
        decoration: const InputDecoration(
          labelText: 'Até 3 rótulos (um por linha)',
          hintText: 'Pagamento seguro\nPrazo de entrega',
          counterText: '',
        ),
        onChanged: (v) => _set(
          'trust',
          'items',
          v
              .split('\n')
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .toList(),
        ),
      ),
    ]),
    _card([
      _title(
        'Conversão da vitrine',
        'Ajustes que afetam vitrine, produto e carrinho legado.',
      ),
      _switch('conversion', 'show_best_sellers', 'Seção em destaque'),
      _text('conversion', 'best_sellers_title', 'Título da seção', 60),
      InputDecorator(
        decoration: const InputDecoration(
          labelText: 'Quantidade em destaque',
          isDense: true,
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<int>(
            value: group('conversion')['best_sellers_limit'] as int,
            isDense: true,
            isExpanded: true,
            items: [
              for (var n = 4; n <= 12; n++)
                DropdownMenuItem(value: n, child: Text('$n produtos')),
            ],
            onChanged: editable
                ? (v) {
                    if (v != null) _set('conversion', 'best_sellers_limit', v);
                  }
                : null,
          ),
        ),
      ),
      const SizedBox(height: 8),
      _switch('conversion', 'show_product_badges', 'Badges nos produtos'),
      _switch('conversion', 'show_pdp_trust', 'Confiança no produto'),
      _switch('conversion', 'sticky_atc', 'Barra fixa de compra'),
      _switch('conversion', 'cart_drawer', 'Carrinho lateral'),
      _switch('conversion', 'cart_upsell', 'Sugestão complementar'),
      _switch(
        'conversion',
        'urgency_low_stock',
        'Aviso de estoque baixo',
        'Só será exibido com estoque real confirmado.',
      ),
    ]),
    _card([
      _title(
        'Oferta com prazo',
        'Não crie urgência fictícia. Data de término real, Fortaleza (UTC−3).',
      ),
      _text('conversion', 'promo_label', 'Rótulo da oferta', 80),
      Text(
        _promoLabel(),
        style: const TextStyle(fontWeight: FontWeight.w700, color: _ink),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: editable ? _promoDate : null,
            icon: const Icon(Icons.event_outlined, size: 17),
            label: const Text('Definir término'),
          ),
          if (group('conversion')['promo_ends_at'] != null)
            TextButton(
              onPressed: editable
                  ? () => _set('conversion', 'promo_ends_at', null)
                  : null,
              child: const Text('Remover'),
            ),
        ],
      ),
    ]),
  ];
  List<Widget> _contact() => [
    _card([
      _title('WhatsApp da loja', 'Número é gerenciado na Central da loja.'),
      Text(
        detail!.identity['phone_configured'] == true
            ? 'Número público configurado'
            : 'Número público ainda não configurado',
        style: TextStyle(
          color: detail!.identity['phone_configured'] == true ? _green : _quiet,
          fontWeight: FontWeight.w700,
          fontSize: 13,
        ),
      ),
      const SizedBox(height: 9),
      _switch('whatsapp', 'enabled', 'Ativar contato na proposta'),
      _switch('whatsapp', 'show_fab', 'Atalho flutuante'),
      _switch(
        'whatsapp',
        'show_in_hero',
        'Atalho na capa (legado)',
        'Evite duplicar o contato com o botão flutuante.',
      ),
      _select('whatsapp', 'position', 'Posição', [
        ('bottom-right', 'Inferior direito'),
        ('bottom-left', 'Inferior esquerdo'),
      ]),
      _select('whatsapp', 'scope', 'Exibir em', [
        ('all', 'Todas as páginas'),
        ('home_only', 'Só página inicial'),
        ('product_only', 'Só página de produto'),
      ]),
      _text('whatsapp', 'message', 'Mensagem inicial', 1000, lines: 3),
    ]),
    _card([
      _title(
        'Aparência do botão',
        'Veja formato, tamanho e cores na prévia sem abrir uma conversa.',
      ),
      _select('button', 'shape', 'Formato', [
        ('circle', 'Círculo'),
        ('rounded', 'Arredondado'),
        ('pill', 'Pílula'),
      ], button: true),
      _select('button', 'size', 'Tamanho', [
        ('sm', 'Pequeno'),
        ('md', 'Médio'),
        ('lg', 'Grande'),
      ], button: true),
      _select(
        'button',
        'content',
        'Conteúdo',
        exMap(group('whatsapp')['button'])['shape'] == 'circle'
            ? [('icon', 'Só ícone')]
            : [
                ('icon', 'Só ícone'),
                ('icon_text', 'Ícone e texto'),
                ('text', 'Só texto'),
              ],
        button: true,
      ),
      _text('button', 'label', 'Texto do botão', 40, button: true),
      _select('button', 'color_preset', 'Paleta', [
        ('whatsapp', 'Verde WhatsApp'),
        ('brand', 'Cor da marca'),
        ('dark', 'Escuro'),
        ('soft', 'Suave'),
        ('outline', 'Contorno'),
        ('custom', 'Personalizado'),
      ], button: true),
      if (exMap(group('whatsapp')['button'])['color_preset'] == 'custom') ...[
        _text('button', 'bg_color', 'Cor de fundo (hex)', 9, button: true),
        _text('button', 'text_color', 'Cor do texto (hex)', 9, button: true),
        _text(
          'button',
          'border_color',
          'Cor do contorno (hex)',
          9,
          button: true,
        ),
      ],
      _select('button', 'effect', 'Efeito', [
        ('none', 'Nenhum'),
        ('shadow', 'Sombra'),
        ('pulse', 'Pulso (prévia estática)'),
        ('glow', 'Brilho'),
      ], button: true),
    ]),
    _info(
      'Nenhuma conexão, mensagem, chamada ou link de WhatsApp é aberto por esta ferramenta.',
    ),
  ];
  List<Widget> _links() => [
    _card([
      _title(
        'Preview de compartilhamento',
        'Metadados do catálogo público, não do programa de recrutamento de afiliados.',
      ),
      _text('share', 'title', 'Título do link', 120),
      _text('share', 'description', 'Descrição do link', 160, lines: 3),
      _text(
        'share',
        'image_url',
        'Referência de imagem pública',
        2048,
        hint: 'https://...',
      ),
      const Text(
        'Não carrega a imagem nesta homologação. URL sem credenciais, parâmetros ou fragmentos.',
        style: TextStyle(fontSize: 11, color: _quiet),
      ),
    ]),
    _card([
      _title(
        'Layout e categorias',
        'Escolha o modelo proposto e o carrossel de conteúdos.',
      ),
      _select('design', 'template_id', 'Modelo de layout', [
        for (final t in detail!.templates)
          (exText(t['id']), exText(t['name'], exText(t['id']))),
      ]),
      _switch('design', 'category_carousel', 'Exibir carrossel'),
      _select('design', 'category_shape', 'Formato das capas', [
        ('round', 'Redondo'),
        ('rounded', 'Cantos arredondados'),
      ]),
      const Text(
        'As capas das categorias continuam no cadastro original. O modelo proposto não altera as seções publicadas.',
        style: TextStyle(fontSize: 11, color: _quiet),
      ),
    ]),
    _card([
      _title(
        'SEO e indexação',
        'Preferências de catálogo registradas. A publicação das meta tags e a indexação pelos buscadores não foram homologadas.',
      ),
      _switch('seo', 'auto_index', 'Propor indexação automática'),
      Text(
        'Slug atual: /${exText(detail!.identity['slug'])}',
        style: const TextStyle(fontSize: 12, color: _quiet),
      ),
    ]),
  ];
  List<Widget> _app() => [
    _card([
      _title(
        'Convite de instalação',
        'Personalize o cartão de instalação com a identidade da sua marca.',
      ),
      _switch('pwa', 'enabled', 'Exibir convite'),
      _text('pwa', 'title', 'Título personalizado', 80),
      _text('pwa', 'subtitle', 'Descrição', 180, lines: 3),
      for (var i = 1; i <= 4; i++)
        _text('pwa', 'benefit_$i', 'Benefício $i', 90),
      _text('pwa', 'cta_label', 'Texto do botão instalar', 40),
      _text('pwa', 'dismiss_label', 'Texto do botão recusar', 40),
    ]),
    _info(
      'A prévia não instala app, não concede permissões e não envia notificações. Validação física do PWA permanece pendente.',
    ),
  ];
  List<Widget> _clients() {
    final source = detail!.clientTypes, list = changes;
    return [
      _card([
        _title(
          'Tipos de cliente',
          'Classificações aparecem no cadastro e ajudam a organizar os pedidos. As alterações são propostas privadas.',
        ),
        FilledButton.icon(
          onPressed: editable && detail!.clientsAvailable && list.length < 30
              ? () => _editType()
              : null,
          icon: const Icon(Icons.add, size: 18),
          label: const Text('Propor tipo de cliente'),
        ),
        if (!detail!.clientsAvailable)
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: Text(
              'Tabela de classificações indisponível.',
              style: TextStyle(color: _quiet, fontSize: 12),
            ),
          ),
        if (detail!.generalExcluded > 0)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              '${detail!.generalExcluded} tipo(s) gerais da conta não incluídos: escopo de marca não confirmado.',
              style: const TextStyle(color: _quiet, fontSize: 12),
            ),
          ),
      ]),
      for (final row in source) ...[
        _typeTile(row, list.indexWhere((x) => x['id'] == row['id'])),
      ],
      for (var i = 0; i < list.length; i++)
        if (list[i]['action'] == 'create') _typeTile(list[i], i, created: true),
      if (source.isEmpty && list.isEmpty)
        _info('Nenhum tipo específico cadastrado para esta marca.'),
      _info(
        'Retirar um tipo é apenas uma proposta. A classificação dos clientes e os pedidos não são modificados.',
      ),
    ];
  }

  Widget _typeTile(JsonMap original, int at, {bool created = false}) {
    final change = at >= 0 ? changes[at] : null,
        row = change == null || change['action'] == 'archive'
            ? original
            : change;
    return _card([
      Row(
        children: [
          CircleAvatar(
            radius: 15,
            backgroundColor: experienceColor(row['color']),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  exText(row['name']),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                Text(
                  exText(row['description']),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: _quiet),
                ),
              ],
            ),
          ),
          if (change != null)
            _badge(switch (change['action']) {
              'create' => 'Novo',
              'archive' => 'Retirar',
              _ => 'Alterado',
            }),
        ],
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 4,
        children: [
          if (change?['action'] != 'archive')
            OutlinedButton.icon(
              onPressed: editable
                  ? () => _editType(
                      existing: created ? null : original,
                      at: at >= 0 ? at : null,
                    )
                  : null,
              icon: const Icon(Icons.edit_outlined, size: 15),
              label: const Text('Editar'),
            ),
          if (change?['action'] != 'archive')
            TextButton(
              onPressed: editable
                  ? () => _removeType(row, at >= 0 ? at : null)
                  : null,
              child: Text(created ? 'Excluir proposta' : 'Propor retirada'),
            ),
          if (at >= 0)
            TextButton(
              onPressed: editable ? () => _undoType(at) : null,
              child: const Text('Desfazer proposta'),
            ),
        ],
      ),
    ]);
  }

  Widget _badge(String label) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: const Color(0xffe3f0e7),
      borderRadius: BorderRadius.circular(99),
    ),
    child: Text(
      label,
      style: const TextStyle(
        fontSize: 10,
        color: _green,
        fontWeight: FontWeight.w800,
      ),
    ),
  );
  String get _tabTitle => switch (tab) {
    0 => 'Conversão da vitrine',
    1 => 'Experiência de contato',
    2 => 'Compartilhamento e layout',
    3 => 'Convite PWA',
    _ => 'Classificação de clientes',
  };
  Widget _intro() => Container(
    padding: const EdgeInsets.all(17),
    decoration: BoxDecoration(
      gradient: const LinearGradient(colors: [_ink, _green]),
      borderRadius: BorderRadius.circular(17),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'LOJA • EXPERIÊNCIA AVANÇADA',
          style: TextStyle(
            color: Color(0xffcae3d4),
            fontSize: 10,
            fontWeight: FontWeight.w800,
            letterSpacing: .7,
          ),
        ),
        const SizedBox(height: 9),
        Text(
          _tabTitle,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w800,
            fontSize: 22,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          draftRevision > 0
              ? 'Versão privada $draftRevision • ${dirty ? 'alterações locais' : 'confirmada'}'
              : 'Base atual da loja • crie uma proposta',
          style: const TextStyle(color: Color(0xffe5f0e9), fontSize: 12),
        ),
      ],
    ),
  );
  Widget _editor() => ListView(
    key: ValueKey('experience-editor-$tab-$resetEpoch'),
    padding: const EdgeInsets.all(14),
    children: [
      _intro(),
      const SizedBox(height: 13),
      if (stale)
        _card([
          _title(
            'A origem mudou',
            'Esta proposta foi construída sobre uma versão anterior. Visualize o conteúdo ou recomece da configuração atual.',
          ),
          OutlinedButton(
            onPressed: detail!.privateEnabled ? _resetSource : null,
            child: const Text('Recomeçar da origem atual'),
          ),
        ]),
      if (detail?.privateEnabled != true)
        _info(
          'Edição privada ainda não habilitada para esta marca. Consulte as configurações registradas.',
        ),
      if (applyReceipt != null) _info(applyReceipt!),
      if (detail?.applyEnabled == true)
        _card([
          _title(
            'Aplicação controlada',
            'Propostas confirmadas podem ser aplicadas apenas nos campos permitidos. A vinculação de classificação e alterações públicas especiais continuam privadas.',
          ),
          OutlinedButton.icon(
            key: const Key('experience-apply'),
            onPressed: editable && !dirty && draftRevision > 0 ? _apply : null,
            icon: const Icon(Icons.verified_outlined, size: 17),
            label: const Text('Aplicar campos homologados'),
          ),
        ]),
      ...switch (tab) {
        0 => _conversion(),
        1 => _contact(),
        2 => _links(),
        3 => _app(),
        _ => _clients(),
      },
    ],
  );
  Widget _preview() => ExperiencePreview(
    doc: doc!,
    identity: detail!.identity,
    tab: tab,
    clients: detail!.clientTypes,
    productPage: productPage,
    onSurface: (v) => setState(() => productPage = v),
  );
  Widget _header() => Container(
    color: Colors.white,
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    child: Row(
      children: [
        IconButton(
          tooltip: 'Voltar à Central da loja',
          onPressed: saving || loading ? null : () => _navigate('/loja'),
          icon: const Icon(Icons.arrow_back, size: 20),
        ),
        const Icon(Icons.tune, color: _green, size: 22),
        const SizedBox(width: 7),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Experiência da loja',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                brand?.name ?? 'Organização',
                style: const TextStyle(color: _quiet, fontSize: 11),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        if (widget.qa) _badge('QA'),
        IconButton(
          tooltip: 'Trocar organização',
          onPressed: brands.isEmpty || saving || loading ? null : _chooseBrand,
          icon: const Icon(Icons.business_outlined),
        ),
        IconButton(
          tooltip: 'Atualizar',
          onPressed: saving || loading ? null : _refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
  );
  Widget _storeHeader() => Container(
    color: Colors.white,
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 9),
    child: Row(
      children: [
        const Icon(Icons.storefront_outlined, color: _green, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                exText(detail!.identity['store_name']),
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                '/${exText(detail!.identity['slug'])}',
                style: const TextStyle(color: _quiet, fontSize: 10),
              ),
            ],
          ),
        ),
        _badge(detail!.identity['status'] == 'active' ? 'Ativa' : 'Rascunho'),
        if (stores.length > 1)
          TextButton(
            onPressed: saving ? null : _chooseStore,
            child: const Text('Trocar'),
          ),
      ],
    ),
  );
  Widget _tabsWide() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.fromLTRB(14, 8, 14, 5),
    child: Row(
      children: [
        for (var i = 0; i < _tabs.length; i++)
          Padding(
            padding: const EdgeInsets.only(right: 7),
            child: ChoiceChip(
              key: ValueKey('experience-tab-$i'),
              label: Text(_tabs[i].$1),
              avatar: Icon(_tabs[i].$2, size: 16),
              selected: tab == i,
              showCheckmark: false,
              onSelected: (_) => setState(() => tab = i),
              selectedColor: const Color(0xffdceee3),
            ),
          ),
      ],
    ),
  );
  Widget _tabsMobile() => NavigationBar(
    height: 62,
    selectedIndex: tab,
    onDestinationSelected: (i) => setState(() => tab = i),
    destinations: [
      for (var i = 0; i < _tabs.length; i++)
        NavigationDestination(
          key: ValueKey('experience-tab-$i'),
          icon: Icon(_tabs[i].$2),
          label: _tabs[i].$1,
        ),
    ],
  );
  Widget _bottom(bool mobile) => Container(
    color: Colors.white,
    padding: EdgeInsets.fromLTRB(14, 8, 14, mobile ? 8 : 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              error!,
              style: const TextStyle(color: Colors.redAccent, fontSize: 12),
            ),
          ),
        Row(
          children: [
            Expanded(
              child: Text(
                stale
                    ? 'Origem alterada'
                    : dirty
                    ? 'Alterações locais'
                    : draftRevision == 0
                    ? 'Base atual'
                    : 'Proposta v$draftRevision',
                style: const TextStyle(
                  fontSize: 12,
                  color: _quiet,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (!stale && draftRevision > 0)
              IconButton(
                tooltip: 'Recomeçar da base',
                onPressed: detail?.privateEnabled == true && !saving
                    ? _resetSource
                    : null,
                icon: const Icon(Icons.restore, size: 20),
              ),
            FilledButton.icon(
              key: const Key('experience-save'),
              onPressed: editable && dirty ? _save : null,
              icon: Icon(
                saving ? Icons.hourglass_top : Icons.lock_outline,
                size: 16,
              ),
              label: Text(saving ? 'Confirmando…' : 'Salvar proposta'),
              style: FilledButton.styleFrom(backgroundColor: _green),
            ),
          ],
        ),
      ],
    ),
  );
  Widget _skeleton() => ListView(
    padding: const EdgeInsets.all(14),
    children: [
      for (final h in [120.0, 180.0, 92.0])
        Container(
          height: h,
          margin: const EdgeInsets.only(bottom: 14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
          ),
        ),
    ],
  );
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !dirty && !saving,
    onPopInvokedWithResult: (didPop, _) async {
      if (!didPop && !saving && await _confirmLeave() && context.mounted) {
        setState(() => dirty = false);
        Navigator.of(context).pop();
      }
    },
    child: Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        child: Column(
          children: [
            _header(),
            const Divider(height: 1, color: _border),
            Expanded(
              child: DesktopMenuFrame(
                currentPath: widget.toolPath,
                access: access,
                enabled: !loading && !saving,
                onPath: _navigate,
                child: loading
                    ? _skeleton()
                    : detail == null || doc == null
                    ? Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.storefront_outlined,
                                color: _quiet,
                                size: 48,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                error ?? 'Loja indisponível.',
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 12),
                              FilledButton(
                                onPressed: expired ? widget.onLogout : _refresh,
                                child: Text(
                                  expired
                                      ? 'Entrar novamente'
                                      : 'Tentar novamente',
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : LayoutBuilder(
                        builder: (c, b) {
                          final mobile = b.maxWidth < 650,
                              split = b.maxWidth >= 760;
                          return Column(
                            children: [
                              _storeHeader(),
                              const Divider(height: 1, color: _border),
                              if (!mobile) _tabsWide(),
                              if (!split)
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    14,
                                    8,
                                    14,
                                    2,
                                  ),
                                  child: SegmentedButton<bool>(
                                    segments: const [
                                      ButtonSegment(
                                        value: false,
                                        label: Text('Configurar'),
                                        icon: Icon(Icons.tune),
                                      ),
                                      ButtonSegment(
                                        value: true,
                                        label: Text('Prévia'),
                                        icon: Icon(Icons.visibility_outlined),
                                      ),
                                    ],
                                    selected: {previewOnly},
                                    onSelectionChanged: (v) =>
                                        setState(() => previewOnly = v.first),
                                  ),
                                ),
                              Expanded(
                                child: split
                                    ? Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          Expanded(flex: 3, child: _editor()),
                                          const VerticalDivider(
                                            width: 1,
                                            color: _border,
                                          ),
                                          Expanded(
                                            flex: 2,
                                            child: ListView(
                                              padding: const EdgeInsets.all(14),
                                              children: [_preview()],
                                            ),
                                          ),
                                        ],
                                      )
                                    : previewOnly
                                    ? ListView(
                                        padding: const EdgeInsets.all(14),
                                        children: [_preview()],
                                      )
                                    : _editor(),
                              ),
                              const Divider(height: 1, color: _border),
                              _bottom(mobile),
                              if (mobile) _tabsMobile(),
                            ],
                          );
                        },
                      ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
