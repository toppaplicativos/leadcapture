import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

const _ink = Color(0xff162b24),
    _muted = Color(0xff52665d),
    _line = Color(0xffdce6df),
    _forest = Color(0xff265745),
    _paper = Color(0xfff3f7f4);

abstract interface class NativeCouponBackend {
  Future<JsonMap> list(Session session, String brandId);
  Future<JsonMap> create(Session session, String brandId, JsonMap body);
  Future<JsonMap> update(
    Session session,
    String brandId,
    String id,
    JsonMap body,
  );
  Future<JsonMap> disable(
    Session session,
    String brandId,
    String id,
    JsonMap body,
  );
}

class HttpNativeCouponBackend implements NativeCouponBackend {
  HttpNativeCouponBackend({http.Client? client, String origin = apiOrigin})
    : client = client ?? http.Client(),
      origin = Uri.parse(origin) {
    if ((this.origin.scheme != 'https' &&
            !(this.origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(this.origin.host))) ||
        this.origin.userInfo.isNotEmpty ||
        this.origin.hasQuery ||
        this.origin.hasFragment ||
        !['', '/'].contains(this.origin.path)) {
      throw ArgumentError('Origem inválida');
    }
  }
  final http.Client client;
  final Uri origin;
  Future<JsonMap> _request(
    Session s,
    String b,
    String path,
    String method, [
    JsonMap? body,
  ]) async {
    if (b.isEmpty || !RegExp(r'^(/[A-Za-z0-9_-]+)*$').hasMatch(path)) {
      throw const ApiFailure('Consulta inválida.');
    }
    try {
      final req =
          http.Request(
              method,
              origin.resolve('/api/coupon-settings-native$path'),
            )
            ..followRedirects = false
            ..headers.addAll({
              'Accept': 'application/json',
              'Authorization': 'Bearer ${s.token}',
              'x-brand-id': b,
            });
      if (body != null) {
        req.headers['Content-Type'] = 'application/json';
        req.body = jsonEncode(body);
      }
      final r = await http.Response.fromStream(
        await client.send(req).timeout(const Duration(seconds: 20)),
      ).timeout(const Duration(seconds: 10));
      final j = object(jsonDecode(r.body));
      if (r.statusCode != 200 || j['success'] != true || j['brand_id'] != b) {
        throw ApiFailure(switch (j['error']) {
          'duplicate_code' => 'Este código já existe nesta marca.',
          'revision_conflict' => 'O cupom mudou. Atualize antes de editar.',
          'managed_coupon' =>
            'Este código é administrado pelo programa de afiliados ou por outra integração.',
          'specialized_coupon' => 'Essa regra precisa da gestão especializada.',
          'pilot_disabled' =>
            'Edição de cupons ainda não habilitada nesta organização.',
          'used_code_immutable' =>
            'O código já tem resgates e não pode ser renomeado.',
          'invalid_product' => 'O produto não está disponível nesta marca.',
          'invalid_limit' =>
            'Confira o limite de usos e os resgates existentes.',
          'invalid_period' => 'Confira a data de início e validade.',
          'invalid_discount' => 'Confira os valores do desconto.',
          'invalid_code' =>
            'Use letras, números, hífen ou sublinhado no código.',
          'operation_conflict' =>
            'A tentativa anterior já foi registrada. Atualize.',
          _ =>
            r.statusCode == 401
                ? 'Sessão expirada. Entre novamente.'
                : 'Não foi possível confirmar os cupons. Confira a conexão e tente atualizar.',
        }, status: r.statusCode);
      }
      return j;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure(
        'Não foi possível confirmar a operação. Atualize antes de tentar novamente.',
      );
    }
  }

  @override
  Future<JsonMap> list(Session s, String b) => _request(s, b, '', 'GET');
  @override
  Future<JsonMap> create(Session s, String b, JsonMap body) =>
      _request(s, b, '', 'POST', body);
  @override
  Future<JsonMap> update(Session s, String b, String id, JsonMap body) =>
      _request(s, b, '/$id', 'PUT', body);
  @override
  Future<JsonMap> disable(Session s, String b, String id, JsonMap body) =>
      _request(s, b, '/$id/disable', 'POST', body);
}

String _money(num value) =>
    'R\$ ${value.toStringAsFixed(2).replaceAll('.', ',')}';
String _num(dynamic v) => v == null
    ? ''
    : v is num && v % 1 == 0
    ? v.toInt().toString()
    : v.toString().replaceAll('.', ',');
int _count(dynamic v) => v is num ? v.toInt() : 0;
String _date(dynamic v) {
  final d = DateTime.tryParse(v?.toString() ?? '')?.toLocal();
  return d == null
      ? 'Sem data'
      : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

String _discount(JsonMap c) => c['discount_type'] == 'percentage'
    ? '${_num(c['discount_value'])}%'
    : _money((c['discount_value'] as num?) ?? 0);
const _statuses = {
  'active': 'Ativo',
  'inactive': 'Inativo',
  'scheduled': 'Agendado',
  'expired': 'Expirado',
  'exhausted': 'Esgotado',
};
String _restriction(dynamic r) => switch (r) {
  'managed' => 'Gerenciado por integração',
  'audit_required' => 'Histórico exige conferência',
  'specialized' => 'Regra especializada',
  _ => 'Somente leitura',
};
String _uuid() {
  final r = Random.secure(), b = List.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

class NativeCouponPanel extends StatefulWidget {
  const NativeCouponPanel({
    super.key,
    required this.session,
    required this.brandId,
    this.backend,
  });
  final Session session;
  final String brandId;
  final NativeCouponBackend? backend;
  @override
  State<NativeCouponPanel> createState() => _NativeCouponPanelState();
}

class _NativeCouponPanelState extends State<NativeCouponPanel> {
  late NativeCouponBackend _api;
  List<JsonMap> _coupons = [], _products = [];
  bool _busy = true,
      _canWrite = false,
      _truncated = false,
      _productsTruncated = false,
      _saving = false;
  String? _error;
  String _search = '', _filter = 'all';
  int _generation = 0;
  final _searchController = TextEditingController();
  @override
  void initState() {
    super.initState();
    _api = widget.backend ?? HttpNativeCouponBackend();
    _load();
  }

  @override
  void didUpdateWidget(covariant NativeCouponPanel old) {
    super.didUpdateWidget(old);
    if (old.brandId != widget.brandId ||
        old.session.token != widget.session.token ||
        old.backend != widget.backend) {
      _api = widget.backend ?? HttpNativeCouponBackend();
      _coupons = [];
      _products = [];
      _canWrite = false;
      _saving = false;
      _searchController.clear();
      _search = '';
      _filter = 'all';
      _load();
    }
  }

  @override
  void dispose() {
    _generation++;
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final g = ++_generation;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final j = await _api.list(widget.session, widget.brandId);
      if (!mounted || g != _generation) return;
      setState(() {
        _coupons = objects(j['coupons']);
        _products = objects(j['products']);
        _canWrite = j['mutation_enabled'] == true;
        _truncated = j['truncated'] == true;
        _productsTruncated = j['products_truncated'] == true;
      });
    } catch (e) {
      if (mounted && g == _generation) {
        setState(() {
          _error = e.toString();
          _canWrite = false;
        });
      }
    } finally {
      if (mounted && g == _generation) setState(() => _busy = false);
    }
  }

  Future<void> _edit([JsonMap? row]) async {
    if (!_canWrite || _saving || row != null && row['can_edit'] != true) return;
    final brand = widget.brandId, session = widget.session, g = _generation;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _CouponEditor(
        row: row,
        products: _products,
        productsTruncated: _productsTruncated,
        onSave: (payload, op) async {
          if (!mounted || g != _generation || widget.brandId != brand) {
            throw const ApiFailure(
              'Organização alterada. Abra o formulário novamente.',
            );
          }
          if (row == null) {
            await _api.create(session, brand, {
              'operation_id': op,
              'coupon': payload,
            });
          } else {
            await _api.update(session, brand, str(row['id']), {
              'revision': row['revision'],
              'coupon': payload,
            });
          }
        },
      ),
    );
    if (mounted && g == _generation) {
      await _load();
      if (saved == true && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(row == null ? 'Cupom criado' : 'Cupom atualizado'),
          ),
        );
      }
    }
  }

  Future<void> _disable(JsonMap row) async {
    if (!_canWrite || _saving || row['can_edit'] != true) return;
    final b = widget.brandId, g = _generation, s = widget.session;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Desativar ${row['code']}?'),
        content: const Text(
          'O código deixa de aceitar novos pedidos. Os resgates e descontos já registrados serão preservados.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Desativar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted || g != _generation) return;
    setState(() => _saving = true);
    try {
      await _api.disable(s, b, str(row['id']), {
        'revision': row['revision'],
        'confirm': true,
      });
      if (mounted && g == _generation) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Cupom desativado')));
      }
    } catch (e) {
      if (mounted && g == _generation) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    } finally {
      if (mounted && g == _generation) {
        setState(() => _saving = false);
        await _load();
      }
    }
  }

  Widget _metric(String title, String v, IconData icon, Color color) =>
      Container(
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _line),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: color.withValues(alpha: .1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: color, size: 19),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    v,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: _ink,
                    ),
                  ),
                  Text(
                    title,
                    style: const TextStyle(fontSize: 12, color: _muted),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      );
  Widget _card(JsonMap c) {
    final status = str(c['status'], 'inactive'),
        active = status == 'active',
        limit = _count(c['usage_limit_total']),
        used = _count(c['used_count']),
        color = active
            ? _forest
            : status == 'expired'
            ? const Color(0xffa35344)
            : const Color(0xff866229);
    return Container(
      padding: const EdgeInsets.all(17),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.local_offer_outlined, color: color, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  str(c['code']),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                    color: _ink,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: .09),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _statuses[status] ?? status,
                  style: TextStyle(
                    fontSize: 10,
                    color: color,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            _discount(c),
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 32,
              color: color,
              letterSpacing: -1,
            ),
          ),
          Text(
            str(c['description'], 'Cupom de desconto').isEmpty
                ? 'Cupom de desconto'
                : str(c['description']),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: _muted, fontSize: 13),
          ),
          const SizedBox(height: 14),
          if (c['min_subtotal'] is num)
            Text(
              'Pedido mínimo  •  ${_money(c['min_subtotal'] as num)}',
              style: const TextStyle(fontSize: 12, color: _muted),
            ),
          if (c['max_discount_cap'] is num)
            Text(
              'Teto de desconto  •  ${_money(c['max_discount_cap'] as num)}',
              style: const TextStyle(fontSize: 12, color: _muted),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(Icons.event_outlined, size: 16, color: _muted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  c['expires_at'] == null
                      ? 'Sem validade'
                      : 'Até ${_date(c['expires_at'])}',
                  style: const TextStyle(fontSize: 12, color: _muted),
                ),
              ),
              Text(
                limit > 0 ? '$used / $limit usos' : '$used usos',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                  color: _ink,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (limit > 0)
            LinearProgressIndicator(
              value: (used / limit).clamp(0, 1).toDouble(),
              minHeight: 5,
              borderRadius: BorderRadius.circular(8),
              backgroundColor: _paper,
              color: _forest,
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  c['checkout'] == 'native_simple'
                      ? 'Cupom geral • checkout nativo'
                      : c['can_edit'] == true
                      ? 'Produtos selecionados • loja original'
                      : _restriction(c['restriction']),
                  style: const TextStyle(
                    fontSize: 11,
                    color: _muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Copiar código',
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: str(c['code']))),
                icon: const Icon(Icons.copy_outlined, size: 18),
              ),
              if (_canWrite && c['can_edit'] == true) ...[
                IconButton(
                  tooltip: 'Editar cupom',
                  onPressed: _saving ? null : () => _edit(c),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                ),
                if (c['active'] == true)
                  IconButton(
                    tooltip: 'Desativar cupom',
                    onPressed: _saving ? null : () => _disable(c),
                    icon: const Icon(Icons.pause_circle_outline, size: 19),
                  ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = _coupons
        .where(
          (c) =>
              (_filter == 'all' ||
                  (_filter == 'active'
                      ? c['status'] == 'active'
                      : c['status'] != 'active')) &&
              ('${c['code']} ${c['description'] ?? ''}').toLowerCase().contains(
                _search.toLowerCase(),
              ),
        )
        .toList();
    return LayoutBuilder(
      builder: (ctx, box) {
        final narrow = box.maxWidth < 620;
        final columns = box.maxWidth >= 1120
            ? 3
            : box.maxWidth >= 650
            ? 2
            : 1;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Cupons e descontos',
                        style: TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.w800,
                          color: _ink,
                          letterSpacing: -.6,
                        ),
                      ),
                      const SizedBox(height: 3),
                      const Text(
                        'Crie incentivos para vender mais, com controle de uso e validade.',
                        style: TextStyle(fontSize: 13, color: _muted),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Atualizar cupons',
                  onPressed: _busy || _saving ? null : _load,
                  icon: const Icon(Icons.refresh),
                ),
                if (!narrow) const SizedBox(width: 8),
                if (!narrow)
                  FilledButton.icon(
                    onPressed: _canWrite && !_busy && !_saving
                        ? () => _edit()
                        : null,
                    icon: const Icon(Icons.add),
                    label: const Text('Novo cupom'),
                    style: FilledButton.styleFrom(
                      backgroundColor: _forest,
                      foregroundColor: Colors.white,
                    ),
                  ),
              ],
            ),
            if (narrow) ...[
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _canWrite && !_busy && !_saving
                      ? () => _edit()
                      : null,
                  icon: const Icon(Icons.add),
                  label: const Text('Novo cupom'),
                  style: FilledButton.styleFrom(
                    backgroundColor: _forest,
                    foregroundColor: Colors.white,
                  ),
                ),
              ),
            ],
            if (_busy) ...[
              const SizedBox(height: 16),
              const LinearProgressIndicator(),
            ] else if (_error != null) ...[
              const SizedBox(height: 18),
              Text(_error!, style: const TextStyle(color: Colors.redAccent)),
              TextButton(
                onPressed: _load,
                child: const Text('Tentar novamente'),
              ),
            ] else ...[
              if (!_canWrite) ...[
                const SizedBox(height: 15),
                const Text(
                  'Consulta disponível. A edição depende de habilitação desta organização.',
                  style: TextStyle(color: _muted, fontSize: 12),
                ),
              ],
              if (_truncated) ...[
                const SizedBox(height: 12),
                const Text(
                  'Exibindo os primeiros 200 cupons. Indicadores desta lista.',
                  style: TextStyle(color: _muted, fontSize: 12),
                ),
              ],
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final m in <(String, String, IconData, Color)>[
                    (
                      'Total',
                      '${_coupons.length}',
                      Icons.confirmation_number_outlined,
                      _forest,
                    ),
                    (
                      'Ativos',
                      '${_coupons.where((c) => c['status'] == 'active').length}',
                      Icons.check_circle_outline,
                      _forest,
                    ),
                    (
                      'Resgates',
                      '${_coupons.fold<int>(0, (a, c) => a + _count(c['used_count']))}',
                      Icons.trending_up,
                      const Color(0xff5366a0),
                    ),
                    (
                      'Agendados',
                      '${_coupons.where((c) => c['status'] == 'scheduled').length}',
                      Icons.schedule,
                      const Color(0xff98702a),
                    ),
                  ])
                    SizedBox(
                      width:
                          (box.maxWidth - (narrow ? 10 : 30)) /
                          (narrow ? 2 : 4),
                      child: _metric(m.$1, m.$2, m.$3, m.$4),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search, size: 20),
                  hintText: 'Buscar código ou descrição',
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: _line),
                  ),
                ),
                onChanged: (v) => setState(() => _search = v),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: [
                  for (final f in {
                    'all': 'Todos',
                    'active': 'Ativos',
                    'other': 'Outros',
                  }.entries)
                    ChoiceChip(
                      label: Text(f.value),
                      selected: _filter == f.key,
                      onSelected: (_) => setState(() => _filter = f.key),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              if (rows.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(25),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: _line),
                  ),
                  child: const Column(
                    children: [
                      Icon(
                        Icons.confirmation_number_outlined,
                        size: 34,
                        color: _muted,
                      ),
                      SizedBox(height: 12),
                      Text(
                        'Nenhum cupom encontrado',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text('Crie um novo código ou ajuste os filtros.'),
                    ],
                  ),
                )
              else
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final c in rows)
                      SizedBox(
                        width: (box.maxWidth - (columns - 1) * 12) / columns,
                        child: _card(c),
                      ),
                  ],
                ),
              const SizedBox(height: 20),
            ],
          ],
        );
      },
    );
  }
}

class _CouponEditor extends StatefulWidget {
  const _CouponEditor({
    required this.row,
    required this.products,
    required this.productsTruncated,
    required this.onSave,
  });
  final JsonMap? row;
  final List<JsonMap> products;
  final bool productsTruncated;
  final Future<void> Function(JsonMap, String) onSave;
  @override
  State<_CouponEditor> createState() => _CouponEditorState();
}

class _CouponEditorState extends State<_CouponEditor> {
  final _form = GlobalKey<FormState>();
  late final Map<String, TextEditingController> _c;
  late String _type, _target;
  late Set<String> _ids;
  late bool _active;
  String? _starts, _expires, _error;
  bool _saving = false, _uncertain = false;
  final _op = _uuid();
  @override
  void initState() {
    super.initState();
    final r = widget.row ?? {};
    _c = {
      for (final k in [
        'code',
        'description',
        'discount_value',
        'min_subtotal',
        'max_discount_cap',
        'usage_limit_total',
      ])
        k: TextEditingController(
          text: k == 'code' || k == 'description' ? str(r[k]) : _num(r[k]),
        ),
    };
    _type = str(r['discount_type'], 'percentage');
    _target = str(r['applies_to'], 'all');
    _ids =
        (r['applies_to_ids'] is List
                ? (r['applies_to_ids'] as List).whereType<String>()
                : <String>[])
            .toSet();
    _active = r['active'] != false;
    _starts = r['starts_at'] as String?;
    _expires = r['expires_at'] as String?;
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  double? _number(String key) =>
      double.tryParse(_c[key]!.text.trim().replaceAll(',', '.'));
  Future<void> _pick(bool end) async {
    final current = DateTime.tryParse(
          (end ? _expires : _starts) ?? '',
        )?.toLocal(),
        now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: current ?? now,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (!mounted || date == null) return;
    setState(() {
      final local = end
          ? DateTime(date.year, date.month, date.day, 23, 59, 59, 999)
          : DateTime(date.year, date.month, date.day);
      if (end) {
        _expires = local.toUtc().toIso8601String();
      } else {
        _starts = local.toUtc().toIso8601String();
      }
    });
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (_target == 'product' && _ids.isEmpty) {
      setState(() => _error = 'Selecione pelo menos um produto.');
      return;
    }
    if (_starts != null &&
        _expires != null &&
        !DateTime.parse(_starts!).isBefore(DateTime.parse(_expires!))) {
      setState(() => _error = 'A validade deve ser posterior ao início.');
      return;
    }
    final payload = <String, dynamic>{
      'code': _c['code']!.text.trim().toUpperCase(),
      'description': _c['description']!.text.trim(),
      'discount_type': _type,
      'discount_value': _number('discount_value'),
      'min_subtotal': _number('min_subtotal'),
      'max_discount_cap': _type == 'percentage'
          ? _number('max_discount_cap')
          : null,
      'applies_to': _target,
      'applies_to_ids': _target == 'product' ? _ids.toList() : [],
      'starts_at': _starts,
      'expires_at': _expires,
      'usage_limit_total': int.tryParse(_c['usage_limit_total']!.text.trim()),
      'active': _active,
    };
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(payload, _op);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _uncertain =
              e is! ApiFailure ||
              e.status == null ||
              e.status! >= 500 ||
              e.status == 409;
          _saving = false;
        });
      }
    }
  }

  Widget _field(
    String k,
    String title, {
    bool required = false,
    String? prefix,
    String? suffix,
  }) {
    final numeric = k != 'code' && k != 'description',
        locked = k == 'code' && _count(widget.row?['used_count']) > 0;
    return TextFormField(
      controller: _c[k],
      enabled: !_saving && !_uncertain && !locked,
      decoration: InputDecoration(
        labelText: title,
        prefixText: prefix,
        suffixText: suffix,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        helperText: locked ? 'Código já utilizado' : null,
      ),
      keyboardType: numeric
          ? const TextInputType.numberWithOptions(decimal: true)
          : TextInputType.text,
      maxLength: k == 'description'
          ? 500
          : k == 'code'
          ? 64
          : null,
      onChanged: (_) => setState(() {}),
      validator: (v) {
        final text = (v ?? '').trim();
        if (k == 'code') {
          return RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(text)
              ? null
              : 'Informe um código válido';
        }
        if (!numeric) return null;
        if (text.isEmpty) return required ? 'Obrigatório' : null;
        if (k == 'usage_limit_total') {
          final n = int.tryParse(text);
          return n == null ||
                  n < 1 ||
                  n > 1000000 ||
                  n < _count(widget.row?['used_count'])
              ? 'Limite inválido'
              : null;
        }
        final n = _number(k);
        if (n == null ||
            !n.isFinite ||
            n <= 0 ||
            n > 10000000 ||
            ((n * 100).round() - n * 100).abs() > 1e-7 ||
            k == 'discount_value' && _type == 'percentage' && n > 100) {
          return 'Valor inválido';
        }
        return null;
      },
    );
  }

  Widget _dateField(String label, bool end, String? value) =>
      OutlinedButton.icon(
        onPressed: _saving || _uncertain ? null : () => _pick(end),
        icon: const Icon(Icons.calendar_today_outlined, size: 16),
        label: Row(
          children: [
            Expanded(
              child: Text(
                '$label: ${_date(value)}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (value != null)
              IconButton(
                tooltip: 'Limpar data',
                onPressed: _saving || _uncertain
                    ? null
                    : () => setState(() {
                        if (end) {
                          _expires = null;
                        } else {
                          _starts = null;
                        }
                      }),
                icon: const Icon(Icons.clear, size: 17),
              ),
          ],
        ),
      );
  @override
  Widget build(BuildContext context) {
    final v = _number('discount_value') ?? 0,
        cap = _number('max_discount_cap'),
        sampleDiscount = max(
          0,
          min(
            200,
            _type == 'percentage'
                ? min(200 * v / 100, cap ?? double.infinity)
                : v,
          ),
        );
    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 740),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 10, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.row == null ? 'Novo cupom' : 'Editar cupom',
                          style: const TextStyle(
                            fontSize: 23,
                            fontWeight: FontWeight.w800,
                            color: _ink,
                          ),
                        ),
                        const Text(
                          'Defina a campanha e as condições de uso.',
                          style: TextStyle(fontSize: 13, color: _muted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: _saving
                        ? null
                        : () => Navigator.pop(context, false),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Form(
                  key: _form,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _field('code', 'Código promocional', required: true),
                      const SizedBox(height: 10),
                      _field('description', 'Descrição da campanha (opcional)'),
                      const SizedBox(height: 12),
                      const Text(
                        'Benefício',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: _ink,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          ChoiceChip(
                            label: const Text('Percentual (%)'),
                            selected: _type == 'percentage',
                            onSelected: _saving || _uncertain
                                ? null
                                : (_) => setState(() => _type = 'percentage'),
                          ),
                          ChoiceChip(
                            label: const Text('Valor fixo (R\$)'),
                            selected: _type == 'fixed',
                            onSelected: _saving || _uncertain
                                ? null
                                : (_) => setState(() => _type = 'fixed'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _field(
                        'discount_value',
                        'Desconto',
                        required: true,
                        suffix: _type == 'percentage' ? '%' : null,
                        prefix: _type == 'fixed' ? 'R\$ ' : null,
                      ),
                      const SizedBox(height: 12),
                      _field(
                        'min_subtotal',
                        'Pedido mínimo (opcional)',
                        prefix: 'R\$ ',
                      ),
                      if (_type == 'percentage') ...[
                        const SizedBox(height: 12),
                        _field(
                          'max_discount_cap',
                          'Desconto máximo (opcional)',
                          prefix: 'R\$ ',
                        ),
                      ],
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(15),
                        decoration: BoxDecoration(
                          color: _paper,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Simulação · pedido de R\$ 200,00',
                              style: TextStyle(fontSize: 12, color: _muted),
                            ),
                            Text(
                              (_number('min_subtotal') ?? 0) > 200
                                  ? 'Pedido abaixo do mínimo.'
                                  : '${_money(sampleDiscount)} de desconto · total ${_money(200 - sampleDiscount)}',
                              style: const TextStyle(
                                color: _forest,
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                              ),
                            ),
                            const Text(
                              'Apenas exemplo, sujeito à validade, produtos e limite.',
                              style: TextStyle(fontSize: 11, color: _muted),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 19),
                      const Text(
                        'Aplicação e validade',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: _ink,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        children: [
                          ChoiceChip(
                            label: const Text('Toda a loja'),
                            selected: _target == 'all',
                            onSelected: _saving || _uncertain
                                ? null
                                : (_) => setState(() => _target = 'all'),
                          ),
                          ChoiceChip(
                            label: const Text('Produtos selecionados'),
                            selected: _target == 'product',
                            onSelected: _saving || _uncertain
                                ? null
                                : (_) => setState(() => _target = 'product'),
                          ),
                        ],
                      ),
                      if (_target == 'product') ...[
                        const SizedBox(height: 10),
                        const Text(
                          'Cupons por produto são usados pela loja original. O checkout nativo aceita apenas cupom geral.',
                          style: TextStyle(color: _muted, fontSize: 12),
                        ),
                        if (widget.productsTruncated)
                          const Text('Primeiros 500 produtos ativos.'),
                        SizedBox(
                          height: 150,
                          child: ListView.builder(
                            itemCount: widget.products.length,
                            itemBuilder: (ctx, i) {
                              final p = widget.products[i];
                              final id = str(p['id']);
                              return CheckboxListTile(
                                dense: true,
                                value: _ids.contains(id),
                                title: Text(
                                  str(p['name']),
                                  style: const TextStyle(fontSize: 13),
                                ),
                                onChanged: _saving || _uncertain
                                    ? null
                                    : (yes) => setState(() {
                                        if (yes == true) {
                                          if (_ids.length < 30) _ids.add(id);
                                        } else {
                                          _ids.remove(id);
                                        }
                                      }),
                              );
                            },
                          ),
                        ),
                        Text('${_ids.length}/30 selecionados'),
                      ],
                      const SizedBox(height: 12),
                      _dateField('Início', false, _starts),
                      const SizedBox(height: 8),
                      _dateField('Validade', true, _expires),
                      const SizedBox(height: 12),
                      _field(
                        'usage_limit_total',
                        'Limite total de usos (opcional)',
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Cupom ativo',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: const Text(
                          'Respeita o período e o limite de resgates.',
                        ),
                        value: _active,
                        onChanged: _saving || _uncertain
                            ? null
                            : (v) => setState(() => _active = v),
                      ),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Text(
                            _error!,
                            style: const TextStyle(color: Colors.redAccent),
                          ),
                        ),
                      if (_uncertain)
                        const Text(
                          'Feche e atualize a lista antes de editar novamente.',
                          style: TextStyle(color: _muted, fontSize: 12),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _saving
                          ? null
                          : () => Navigator.pop(context, false),
                      child: Text(
                        _uncertain ? 'Fechar e atualizar' : 'Cancelar',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: _saving || _uncertain ? null : _save,
                      style: FilledButton.styleFrom(
                        backgroundColor: _forest,
                        foregroundColor: Colors.white,
                      ),
                      child: Text(_saving ? 'Salvando...' : 'Salvar cupom'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
