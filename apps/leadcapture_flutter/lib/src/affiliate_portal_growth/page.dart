import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../affiliate_portal/api.dart';
import '../backend.dart';

const _ink = Color(0xff182a23),
    _green = Color(0xff116a48),
    _mint = Color(0xffe7f4e9),
    _paper = Color(0xfff4f7f3),
    _line = Color(0xffdce6df),
    _muted = Color(0xff68736c),
    _amber = Color(0xff9a5d19);
typedef _Json = Map<String, dynamic>;
_Json _map(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : {};
List<_Json> _rows(dynamic v) => v is List
    ? v.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList()
    : [];
String _s(dynamic v, [String fallback = '—']) =>
    v == null || v.toString().trim().isEmpty ? fallback : v.toString();
double? _number(dynamic v) => v is num ? v.toDouble() : double.tryParse('$v');
String _num(dynamic v, {int decimals = 0}) {
  final n = _number(v);
  if (n == null || !n.isFinite) return '—';
  final raw = n.toStringAsFixed(decimals).split('.');
  final whole = raw[0].replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
    (m) => '${m[1]}.',
  );
  return decimals == 0 ? whole : '$whole,${raw[1]}';
}

String _money(dynamic v) =>
    _number(v) == null ? '—' : 'R\$ ${_num(v, decimals: 2)}';
String _commission(_Json p) {
  final v = _number(p['commission_value']);
  if (v == null || !v.isFinite) return 'Não informada';
  return switch (p['commission_mode']) {
    'percentage' => '${_num(v, decimals: v % 1 == 0 ? 0 : 2)}%',
    'fixed_per_order' => '${_money(v)}/pedido',
    'fixed_per_unit' => '${_money(v)}/un.',
    'fixed_per_kg' => '${_money(v)}/kg',
    _ => 'Não informada',
  };
}

String _date(dynamic v) {
  final d = DateTime.tryParse('$v')?.toLocal();
  return d == null
      ? '—'
      : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

String _status(dynamic v) =>
    const {
      'not_applied': 'Disponível',
      'pending': 'Em análise',
      'rejected': 'Não aprovado',
      'onboarding': 'A concluir',
      'active': 'Ativo',
      'completed': 'Concluído',
      'suspended': 'Suspenso',
      'revoked': 'Revogado',
      'approved': 'Aprovado',
      'paused': 'Pausado',
      'ended': 'Encerrado',
      'invited': 'Convidado',
      'accepted': 'Participando',
      'declined': 'Recusado',
      'open': 'Aberto',
      'none': 'Sem aceite',
    }['$v'] ??
    _s(v);
String _metric(dynamic v) =>
    const {
      'sales_gmv': 'Total vendido',
      'sales_kg': 'Quantidade (kg)',
      'sales_count': 'Pedidos',
      'commission': 'Comissão',
      'clicks': 'Cliques',
      'conversions': 'Conversões',
      'claims': 'Oportunidades',
    }['$v'] ??
    'Indicador';
String _metricValue(dynamic m, dynamic v) =>
    ['sales_gmv', 'commission'].contains(m)
    ? _money(v)
    : m == 'sales_kg'
    ? '${_num(v, decimals: 3)} kg'
    : _num(v);
String _id(dynamic v) =>
    v is String && RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(v) ? v : '';
String _op() {
  final r = Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

String _subject(String kind, _Json p) => switch (kind) {
  'growth_application' => 'program:${p['program_id']}',
  'growth_learning' => 'module:${p['module_id']}',
  'growth_challenge' => 'challenge:${p['challenge_id']}',
  'growth_onboarding' =>
    'onboarding:${p['enrollment_id']}:${p['item_type']}:${p['item_id']}',
  _ => '',
};

/// Marketplace, learning, leaderboard, awards and exact program onboarding.
/// All edits are private proposals, not applications, acceptances or unlocks.
class AffiliateGrowthPage extends StatefulWidget {
  const AffiliateGrowthPage({
    required this.api,
    required this.route,
    required this.navigate,
    this.focus,
    this.detail,
    super.key,
  });
  final AffiliatePortalApi api;
  final String route;
  final String? focus, detail;
  final void Function(String) navigate;
  @override
  State<AffiliateGrowthPage> createState() => _GrowthState();
}

class _GrowthState extends State<AffiliateGrowthPage> {
  final query = TextEditingController();
  _Json data = {};
  List<_Json> drafts = [];
  bool loading = true, busy = false, draftsAvailable = false, awards = false;
  String? error, draftError, notice, operation, pendingKind, pendingRevision;
  _Json? pendingPayload, selectedModule;
  String filter = 'all', period = 'month';
  int epoch = 0, firstStep = 0;
  final Set<String> reviewed = {};
  bool _focusHandled = false;
  bool get guide =>
      widget.route == 'onboarding' &&
      (widget.detail == null || widget.detail!.isEmpty);
  String get kind => switch (widget.route) {
    'mercado' => 'growth_application',
    'aprendizado' => 'growth_learning',
    'ranking' => 'growth_challenge',
    _ => 'growth_onboarding',
  };
  bool get locked => busy || pendingPayload != null;
  @override
  void initState() {
    super.initState();
    _configure();
    load();
  }

  void _configure() {
    awards = widget.route == 'ranking' && widget.focus != null;
    firstStep = 0;
    selectedModule = null;
    filter = 'all';
    period = 'month';
    query.clear();
    reviewed.clear();
    _focusHandled = false;
  }

  @override
  void didUpdateWidget(covariant AffiliateGrowthPage old) {
    super.didUpdateWidget(old);
    if (old.route != widget.route ||
        old.detail != widget.detail ||
        old.focus != widget.focus ||
        old.api != widget.api) {
      epoch++;
      pendingPayload = null;
      pendingKind = null;
      pendingRevision = null;
      operation = null;
      data = {};
      drafts = [];
      busy = false;
      _configure();
      load();
    }
  }

  @override
  void dispose() {
    epoch++;
    query.dispose();
    super.dispose();
  }

  String _path() => switch (widget.route) {
    'mercado' => '/growth-native/marketplace',
    'aprendizado' => '/growth-native/learning',
    'ranking' =>
      awards ? '/growth-native/challenges' : '/growth-native/ranking',
    _ => '/growth-native/onboarding/${_id(widget.detail)}',
  };
  Future<void> load() async {
    if (guide) {
      setState(() => loading = false);
      return;
    }
    if (widget.route == 'onboarding' && _id(widget.detail).isEmpty) {
      setState(() {
        loading = false;
        error = 'Inscrição inválida.';
      });
      return;
    }
    final e = ++epoch;
    setState(() {
      loading = true;
      error = null;
      draftError = null;
      notice = null;
      data = {};
      draftsAvailable = false;
    });
    try {
      final out = await widget.api.get(
        _path(),
        query: widget.route == 'ranking' && !awards ? {'period': period} : null,
      );
      if (!mounted || epoch != e) return;
      final d = _map(out);
      final required = switch (widget.route) {
        'mercado' => 'opportunities',
        'aprendizado' => 'modules',
        'ranking' => awards ? 'challenges' : 'items',
        _ => 'steps',
      };
      if (d[required] is! List) {
        throw const ApiFailure('Resposta sem confirmação.');
      }
      if (widget.route == 'onboarding' &&
          _map(d['enrollment'])['id'] != widget.detail) {
        throw const ApiFailure('Inscrição não corresponde ao endereço.');
      }
      if (widget.route == 'ranking' &&
          !awards &&
          (d['period'] != period || d['snapshot_written'] != false)) {
        throw const ApiFailure('Período sem confirmação.');
      }
      if (widget.route == 'ranking' &&
          awards &&
          d['actual_acceptance_allowed'] != false) {
        throw const ApiFailure('Consulta de premiações não confirmada.');
      }
      data = d;
      try {
        final receipts = _map(
          await widget.api.get('/native-drafts', query: {'kind': kind}),
        );
        if (!mounted || epoch != e) return;
        if (receipts['drafts'] is! List) {
          throw const ApiFailure('Histórico de propostas não confirmado.');
        }
        drafts = _rows(
          receipts['drafts'],
        ).where((r) => r['kind'] == kind).toList();
        draftsAvailable = true;
      } catch (_) {
        if (mounted && epoch == e) {
          drafts = [];
          draftError =
              'Histórico privado indisponível. Nenhuma proposta enviada.';
        }
      }
    } catch (x) {
      if (mounted && epoch == e) {
        error = x is ApiFailure
            ? x.message
            : 'Não foi possível carregar esta área.';
      }
    } finally {
      if (mounted && epoch == e) setState(() => loading = false);
    }
    if (mounted &&
        epoch == e &&
        !_focusHandled &&
        widget.focus != null &&
        widget.focus != 'awards') {
      _focusHandled = true;
      final target = widget.focus;
      if (widget.route == 'mercado') {
        final item = _rows(
          data['opportunities'],
        ).where((r) => r['id'] == target || r['slug'] == target).firstOrNull;
        if (item != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && epoch == e) programDetail(item);
          });
        }
      } else if (widget.route == 'ranking' && awards) {
        final item = _rows(
          data['challenges'],
        ).where((r) => r['id'] == target).firstOrNull;
        if (item != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && epoch == e) challengeDetail(item);
          });
        }
      }
    }
  }

  _Json? existing(String k, _Json p) => drafts
      .where(
        (d) =>
            d['kind'] == k && _subject(k, _map(d['payload'])) == _subject(k, p),
      )
      .firstOrNull;
  bool saved(String k, _Json p) {
    final d = existing(k, p);
    return d != null &&
        p.entries.every((e) => _map(d['payload'])[e.key] == e.value);
  }

  Future<void> prepare(String k, _Json payload) async {
    if (locked || !draftsAvailable || saved(k, payload)) return;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Salvar proposta privada?'),
        content: const Text(
          'Apenas um registro para revisão. Não será enviada candidatura, aceite, conclusão oficial ou liberação de recursos.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Salvar proposta'),
          ),
        ],
      ),
    );
    if (!mounted || accepted != true) return;
    pendingKind = k;
    pendingPayload = Map.of(payload);
    operation = _op();
    pendingRevision = existing(k, payload)?['revision'] as String?;
    await retry();
  }

  Future<void> retry() async {
    if (busy ||
        pendingPayload == null ||
        operation == null ||
        pendingKind == null) {
      return;
    }
    final e = epoch, op = operation!, k = pendingKind!, p = pendingPayload!;
    setState(() {
      busy = true;
      draftError = null;
      notice = null;
    });
    try {
      final result = await widget.api.saveDraft(
        k,
        p,
        operationId: op,
        revision: pendingRevision,
      );
      if (!mounted || epoch != e) return;
      final receipt = _map(result['draft']);
      if (receipt['kind'] != k ||
          receipt['operation_id'] != op ||
          receipt['revision'] is! String ||
          !p.entries.every((x) => _map(receipt['payload'])[x.key] == x.value)) {
        throw const ApiFailure('Operação sem recibo confirmado.');
      }
      drafts.removeWhere(
        (x) => _subject(k, _map(x['payload'])) == _subject(k, p),
      );
      drafts.insert(0, receipt);
      pendingPayload = null;
      pendingKind = null;
      pendingRevision = null;
      operation = null;
      notice = 'Proposta privada salva. O estado oficial permanece inalterado.';
    } catch (x) {
      if (mounted && epoch == e) {
        draftError = x is ApiFailure
            ? x.message
            : 'Proposta sem confirmação. Recupere a mesma tentativa.';
        if (x is ApiFailure &&
            x.status != null &&
            x.status! >= 400 &&
            x.status! < 500) {
          pendingPayload = null;
          pendingKind = null;
          pendingRevision = null;
          operation = null;
        }
      }
    } finally {
      if (mounted && epoch == e) setState(() => busy = false);
    }
  }

  Future<void> recover() async {
    if (operation == null || busy) return;
    // Retrying the exact operation id is safe under the portal receipt contract.
    await retry();
  }

  void copy(String v) {
    Clipboard.setData(ClipboardData(text: v));
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Copiado.')));
  }

  Widget card(
    Widget child, {
    Color color = Colors.white,
    EdgeInsets padding = const EdgeInsets.all(18),
  }) => Container(
    width: double.infinity,
    padding: padding,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: _line),
    ),
    child: child,
  );
  Widget badge(String s, {bool warning = false}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: warning ? const Color(0xffffefdb) : _mint,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      s,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: warning ? _amber : _green,
      ),
    ),
  );
  Widget title(String h, String sub) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        h,
        style: const TextStyle(
          fontSize: 26,
          fontWeight: FontWeight.w800,
          color: _ink,
          height: 1.15,
        ),
      ),
      const SizedBox(height: 6),
      Text(
        sub,
        style: const TextStyle(fontSize: 13, color: _muted, height: 1.4),
      ),
    ],
  );
  Widget section(String h) => Text(
    h,
    style: const TextStyle(
      fontSize: 18,
      fontWeight: FontWeight.w800,
      color: _ink,
    ),
  );
  Widget info(String s, {bool warning = false}) => card(
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          warning ? Icons.info_outline : Icons.check_circle_outline,
          color: warning ? _amber : _green,
          size: 19,
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(s, style: const TextStyle(fontSize: 12, height: 1.4)),
        ),
      ],
    ),
    color: warning ? const Color(0xfffff6e9) : _mint,
    padding: const EdgeInsets.all(12),
  );
  Widget skeleton() => Column(
    children: [
      for (var i = 0; i < 4; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: 13),
          child: card(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 120,
                  height: 15,
                  decoration: BoxDecoration(
                    color: _line,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  height: i == 0 ? 45 : 65,
                  decoration: BoxDecoration(
                    color: _paper,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ],
            ),
          ),
        ),
    ],
  );
  Widget blank(String h, String sub, IconData icon) => card(
    Column(
      children: [
        Icon(icon, size: 36, color: _muted),
        const SizedBox(height: 9),
        Text(h, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 5),
        Text(
          sub,
          textAlign: TextAlign.center,
          style: const TextStyle(color: _muted, fontSize: 12),
        ),
      ],
    ),
  );
  Widget metrics(List<(String, String, IconData)> values) => Row(
    children: [
      for (final (i, v) in values.indexed) ...[
        if (i > 0) const SizedBox(width: 7),
        Expanded(
          child: SizedBox(
            height: 122,
            child: card(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(v.$3, color: _green, size: 19),
                  const SizedBox(height: 7),
                  Text(
                    v.$1,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 17,
                      height: 1.1,
                      fontWeight: FontWeight.w800,
                      color: _ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    v.$2,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 10,
                      height: 1.1,
                      color: _muted,
                    ),
                  ),
                ],
              ),
              padding: const EdgeInsets.all(11),
            ),
          ),
        ),
      ],
    ],
  );
  Widget wrapCards(List<Widget> cards, double width, {int cols = 2}) => Wrap(
    spacing: 12,
    runSpacing: 12,
    children: [
      for (final w in cards)
        SizedBox(
          width: width >= 780 ? (width - 12 * (cols - 1)) / cols : width,
          child: w,
        ),
    ],
  );
  Widget filters(
    Map<String, String> keys,
    String current,
    ValueChanged<String> choose,
  ) => Wrap(
    spacing: 7,
    runSpacing: 7,
    children: [
      for (final p in keys.entries)
        ChoiceChip(
          label: Text(p.value),
          selected: current == p.key,
          onSelected: locked ? null : (_) => choose(p.key),
        ),
    ],
  );
  Widget programCard(_Json p) {
    final id = _id(p['id']),
        enrollment = _id(p['enrollment_id']),
        payload = {'program_id': id};
    return card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: _ink,
              borderRadius: BorderRadius.circular(15),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.storefront_outlined,
                      color: Color(0xffb6dfc8),
                      size: 25,
                    ),
                    const Spacer(),
                    Flexible(
                      child: badge(
                        _status(p['participation_status']),
                        warning: [
                          'pending',
                          'rejected',
                          'suspended',
                        ].contains(p['participation_status']),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  _s(p['name']),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (_rows(p['offers']).isNotEmpty)
                  Text(
                    _s(_rows(p['offers']).first['title']),
                    style: const TextStyle(
                      color: Color(0xffc9ddd0),
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (_s(p['description'], '').isNotEmpty)
            Text(
              _s(p['description']),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: _muted, height: 1.45),
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Comissão do programa',
                      style: TextStyle(fontSize: 11, color: _muted),
                    ),
                    Text(
                      _commission(p),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 20,
                        color: _green,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text(
                      'Ofertas publicadas',
                      style: TextStyle(fontSize: 11, color: _muted),
                    ),
                    Text(
                      '${_rows(p['offers']).length}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 20,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 11),
          OutlinedButton.icon(
            key: ValueKey('growth-program-$id'),
            onPressed: locked ? null : () => programDetail(p),
            icon: const Icon(Icons.info_outline, size: 18),
            label: const Text('Ver programa'),
          ),
          if (p['can_continue'] == true && enrollment.isNotEmpty) ...[
            const SizedBox(height: 7),
            FilledButton.icon(
              onPressed: locked
                  ? null
                  : () => widget.navigate('onboarding/$enrollment'),
              icon: const Icon(Icons.checklist),
              label: const Text('Concluir o solicitado'),
            ),
          ],
          if (p['can_apply'] == true && id.isNotEmpty) ...[
            const SizedBox(height: 7),
            FilledButton.icon(
              key: ValueKey('growth-apply-$id'),
              onPressed:
                  locked ||
                      !draftsAvailable ||
                      saved('growth_application', payload)
                  ? null
                  : () => prepare('growth_application', payload),
              icon: const Icon(Icons.bookmark_add_outlined),
              label: Text(
                saved('growth_application', payload)
                    ? 'Proposta salva'
                    : 'Preparar candidatura',
              ),
            ),
          ],
          if (p['participation_status'] == 'pending')
            const Padding(
              padding: EdgeInsets.only(top: 7),
              child: Text(
                'Aguardando avaliação oficial.',
                style: TextStyle(color: _muted, fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> programDetail(_Json p) async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * .82,
            maxWidth: 720,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(20),
                  children: [
                    title(
                      _s(p['name']),
                      'Informações publicadas pelo programa',
                    ),
                    const SizedBox(height: 12),
                    badge(_status(p['participation_status'])),
                    const SizedBox(height: 12),
                    Text(
                      'Comissão: ${_commission(p)}',
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: _green,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Prazo cadastrado de repasse: ${_s(p['payment_days'])} dias · mínimo ${_money(p['min_withdrawal'])}',
                      style: const TextStyle(fontSize: 12, color: _muted),
                    ),
                    for (final pair in [
                      ('Descrição', p['description']),
                      ('Regras de comissão', p['commission_rules']),
                      ('Elegibilidade', p['eligibility_rules']),
                    ])
                      if (_s(pair.$2, '').isNotEmpty) ...[
                        const SizedBox(height: 14),
                        section(pair.$1),
                        const SizedBox(height: 5),
                        Text(_s(pair.$2), style: const TextStyle(height: 1.45)),
                      ],
                    const SizedBox(height: 14),
                    section('Ofertas publicadas'),
                    for (final o in _rows(p['offers']))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(
                          Icons.inventory_2_outlined,
                          color: _green,
                        ),
                        title: Text(_s(o['title'])),
                        subtitle: Text(
                          _s(o['description'], _s(o['product_name'], '')),
                        ),
                      ),
                    info(
                      'A aplicação real não será enviada nesta homologação.',
                      warning: true,
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('Fechar'),
                      ),
                    ),
                    if (p['can_apply'] == true &&
                        draftsAvailable &&
                        !saved('growth_application', {
                          'program_id': p['id'],
                        })) ...[
                      const SizedBox(width: 9),
                      Expanded(
                        child: FilledButton(
                          onPressed: () => Navigator.pop(ctx, 'apply'),
                          child: const Text('Preparar'),
                        ),
                      ),
                    ],
                    if (p['can_continue'] == true &&
                        _id(p['enrollment_id']).isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton(
                          onPressed: () => Navigator.pop(ctx, 'onboarding'),
                          child: const Text('Etapas'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (selected == 'apply') {
      await prepare('growth_application', {'program_id': p['id']});
    }
    if (selected == 'onboarding') {
      widget.navigate('onboarding/${_id(p['enrollment_id'])}');
    }
  }

  Widget market(double w) {
    final all = _rows(data['opportunities']),
        q = query.text.trim().toLowerCase();
    final rows = all.where((p) {
      if (filter == 'available' && p['can_apply'] != true) return false;
      if (filter == 'mine' &&
          ![
            'active',
            'onboarding',
            'completed',
          ].contains(p['participation_status'])) {
        return false;
      }
      if (filter == 'pending' && p['participation_status'] != 'pending') {
        return false;
      }
      if (q.isEmpty) return true;
      return '${p['name']} ${p['description']} ${_rows(p['offers']).map((x) => "${x['title']} ${x['product_name']}").join(' ')}'
          .toLowerCase()
          .contains(q);
    }).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title(
          'Mercado',
          'Encontre programas, compare ofertas e prepare sua participação.',
        ),
        const SizedBox(height: 15),
        metrics([
          ('${all.length}', 'Programas', Icons.storefront_outlined),
          (
            '${all.where((p) => p['can_apply'] == true).length}',
            'Disponíveis',
            Icons.explore_outlined,
          ),
          (
            '${all.where((p) => p['enrollment_id'] != null).length}',
            'Meus programas',
            Icons.work_outline,
          ),
        ]),
        const SizedBox(height: 15),
        TextField(
          controller: query,
          key: const Key('growth-market-search'),
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Buscar programa ou oferta',
          ),
        ),
        const SizedBox(height: 10),
        filters(
          {
            'all': 'Todos',
            'available': 'Disponíveis',
            'mine': 'Meus',
            'pending': 'Em análise',
          },
          filter,
          (v) => setState(() => filter = v),
        ),
        const SizedBox(height: 14),
        if (data['partial'] == true)
          info(
            'Lista parcial; consulte o gestor para mais programas.',
            warning: true,
          ),
        if (rows.isEmpty)
          blank(
            'Nenhum programa neste filtro',
            'Ajuste a busca ou aguarde novos programas.',
            Icons.storefront_outlined,
          )
        else
          wrapCards(rows.map(programCard).toList(), w),
      ],
    );
  }

  Widget learning(double w) {
    final modules = _rows(data['modules']),
        training = _map(data['training']),
        required = modules.where((m) => m['is_required'] == true).toList();
    final planned = required
        .where((m) => saved('growth_learning', {'module_id': m['id']}))
        .length;
    if (selectedModule != null) return moduleDetail(selectedModule!, training);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title(
          'Aprendizado',
          'Conhecimento oficial da marca e registro privado da sua leitura.',
        ),
        const SizedBox(height: 15),
        card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.school_outlined, color: _green, size: 30),
              const SizedBox(height: 10),
              section('Sua jornada de conhecimento'),
              const SizedBox(height: 6),
              Text(
                '$planned de ${required.length} obrigatórios com leitura em rascunho',
                style: const TextStyle(color: _muted, fontSize: 12),
              ),
              const SizedBox(height: 10),
              LinearProgressIndicator(
                value: required.isEmpty ? 0 : planned / required.length,
                minHeight: 7,
                borderRadius: BorderRadius.circular(12),
                color: _green,
                backgroundColor: _line,
              ),
              const SizedBox(height: 8),
              const Text(
                'Não representa certificação nem liberação de recursos.',
                style: TextStyle(color: _muted, fontSize: 11),
              ),
            ],
          ),
          color: _mint,
        ),
        const SizedBox(height: 14),
        if (training.isNotEmpty)
          card(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                section('Regra geral cadastrada'),
                const SizedBox(height: 5),
                Text(
                  _commission(training),
                  style: const TextStyle(
                    fontSize: 24,
                    color: _green,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  'Por programa, a regra pode ser diferente. Consulte o Mercado.',
                  style: const TextStyle(fontSize: 12, color: _muted),
                ),
                if (_s(training['commission_rules'], '').isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    _s(training['commission_rules']),
                    style: const TextStyle(fontSize: 13, height: 1.4),
                  ),
                ],
              ],
            ),
          ),
        const SizedBox(height: 14),
        section('Módulos publicados'),
        const SizedBox(height: 9),
        if (modules.isEmpty)
          blank(
            'Conteúdo em atualização',
            'A marca ainda não publicou módulos para este acesso.',
            Icons.menu_book_outlined,
          )
        else
          wrapCards(
            modules
                .map(
                  (m) => card(
                    InkWell(
                      key: ValueKey('growth-module-${m['id']}'),
                      onTap: locked
                          ? null
                          : () => setState(() => selectedModule = m),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(13),
                            decoration: BoxDecoration(
                              color: _mint,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Icon(
                              Icons.menu_book_outlined,
                              color: _green,
                            ),
                          ),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _s(m['title']),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 15,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Wrap(
                                  spacing: 5,
                                  runSpacing: 5,
                                  children: [
                                    if (m['is_required'] == true)
                                      badge('Obrigatório', warning: true),
                                    if (saved('growth_learning', {
                                      'module_id': m['id'],
                                    }))
                                      badge('Leitura em rascunho'),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right, color: _muted),
                        ],
                      ),
                    ),
                  ),
                )
                .toList(),
            w,
          ),
      ],
    );
  }

  Widget moduleDetail(_Json m, _Json training) {
    final payload = {'module_id': _id(m['id'])};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          onPressed: locked
              ? null
              : () => setState(() => selectedModule = null),
          icon: const Icon(Icons.arrow_back),
          label: const Text('Voltar ao aprendizado'),
        ),
        const SizedBox(height: 8),
        title(_s(m['title']), 'Módulo publicado pela marca'),
        const SizedBox(height: 14),
        card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.menu_book_outlined, color: _green, size: 32),
              const SizedBox(height: 12),
              SelectableText(
                _s(
                  m['content_text'],
                  'Conteúdo escrito ainda não disponibilizado.',
                ),
                style: const TextStyle(fontSize: 14, height: 1.6),
              ),
              if (m['media_declared'] == true) ...[
                const SizedBox(height: 12),
                info(
                  'Há mídia associada. A abertura aguarda validação do arquivo autorizado.',
                  warning: true,
                ),
              ],
            ],
          ),
        ),
        if (m['module_type'] == 'programa' &&
            _s(training['terms_text'], '').isNotEmpty) ...[
          const SizedBox(height: 14),
          card(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                section('Termos gerais'),
                const SizedBox(height: 8),
                SelectableText(
                  _s(training['terms_text']),
                  style: const TextStyle(height: 1.6),
                ),
              ],
            ),
          ),
        ],
        if (m['module_type'] == 'comissao' && training.isNotEmpty) ...[
          const SizedBox(height: 14),
          card(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                section('Comissão geral'),
                Text(
                  _commission(training),
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: _green,
                    fontSize: 22,
                  ),
                ),
                Text(
                  _s(training['commission_rules'], 'Sem regras detalhadas.'),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 15),
        FilledButton.icon(
          key: const Key('growth-learning-save'),
          onPressed:
              locked ||
                  !draftsAvailable ||
                  saved('growth_learning', payload) ||
                  payload['module_id'] == ''
              ? null
              : () => prepare('growth_learning', payload),
          icon: const Icon(Icons.bookmark_add_outlined),
          label: Text(
            saved('growth_learning', payload)
                ? 'Leitura registrada em rascunho'
                : 'Registrar leitura (rascunho)',
          ),
        ),
      ],
    );
  }

  Widget ranking(double w) {
    final me = _map(data['me']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title(
          'Ranking & Premiações',
          'Acompanhe seu desempenho e as metas da rede.',
        ),
        const SizedBox(height: 14),
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(
              value: false,
              label: Text('Ranking'),
              icon: Icon(Icons.leaderboard_outlined),
            ),
            ButtonSegment(
              value: true,
              label: Text('Premiações'),
              icon: Icon(Icons.emoji_events_outlined),
            ),
          ],
          selected: {awards},
          onSelectionChanged: locked
              ? null
              : (v) {
                  setState(() => awards = v.first);
                  load();
                },
        ),
        const SizedBox(height: 15),
        if (!awards) ...[
          filters(
            {'month': 'Mês', 'week': '7 dias', '30d': '30 dias', 'all': 'Tudo'},
            period,
            (v) {
              setState(() => period = v);
              load();
            },
          ),
          const SizedBox(height: 14),
          if (me.isNotEmpty)
            card(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'SUA POSIÇÃO',
                    style: TextStyle(
                      color: Color(0xffbbd8c8),
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Text(
                          '#${_num(me['rank'])}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w900,
                            fontSize: 40,
                            height: 1,
                          ),
                        ),
                      ),
                      Text(
                        '${_num(me['score'], decimals: 2)} pts',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'de ${_num(me['of'])} parceiros • ${_s(data['timezone'])}',
                    style: const TextStyle(
                      color: Color(0xffbbd8c8),
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 13),
                  metrics([
                    (
                      _money(me['sales_gmv']),
                      'Total registrado',
                      Icons.point_of_sale_outlined,
                    ),
                    (
                      _num(me['sales_count']),
                      'Pedidos',
                      Icons.receipt_long_outlined,
                    ),
                    (_num(me['clicks']), 'Cliques', Icons.ads_click_outlined),
                  ]),
                ],
              ),
              color: _ink,
            )
          else
            blank(
              'Posição não confirmada',
              'Seu registro não apareceu neste período.',
              Icons.leaderboard_outlined,
            ),
          const SizedBox(height: 15),
          card(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                section('Classificação da rede'),
                const SizedBox(height: 8),
                for (final r in _rows(data['items']))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Container(
                      width: 42,
                      height: 42,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: (_number(r['rank']) ?? 99) <= 3
                            ? const Color(0xffffefdb)
                            : _mint,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '#${_num(r['rank'])}',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                    title: Text(
                      _s(r['display_name']),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: r['is_you'] == true
                        ? const Text('Você', style: TextStyle(color: _green))
                        : null,
                    trailing: Text(
                      '${_num(r['score'], decimals: 2)} pts',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: _green,
                      ),
                    ),
                  ),
                if (_rows(data['items']).isEmpty)
                  const Text('Nenhum parceiro neste período.'),
                const Divider(),
                Text(
                  _s(data['metrics_legend']),
                  style: const TextStyle(
                    color: _muted,
                    fontSize: 11,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ] else ...[
          info(
            'O progresso e os vencedores são registros já calculados. Esta página não avalia prêmios nem altera a participação.',
          ),
          const SizedBox(height: 12),
          if (_rows(data['challenges']).isEmpty)
            blank(
              'Nenhuma premiação publicada',
              'A marca pode liberar novos desafios.',
              Icons.emoji_events_outlined,
            )
          else
            wrapCards(_rows(data['challenges']).map(challengeCard).toList(), w),
        ],
      ],
    );
  }

  Widget challengeCard(_Json ch) {
    final p = _number(ch['progress_pct']), id = _id(ch['id']);
    return card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 62,
                height: 62,
                decoration: BoxDecoration(
                  color: const Color(0xffffefdb),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: const Icon(Icons.card_giftcard, color: _amber, size: 31),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _s(ch['title']),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 17,
                      ),
                    ),
                    const SizedBox(height: 5),
                    badge(
                      ch['is_winner'] == true
                          ? 'Vitória registrada'
                          : _status(ch['status']),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            _s(ch['prize_label'], 'Prêmio sem descrição'),
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 19,
              color: _green,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${_metric(ch['metric'])}: meta ${_metricValue(ch['metric'], ch['target_value'])}',
            style: const TextStyle(color: _muted, fontSize: 12),
          ),
          const SizedBox(height: 12),
          if (p != null) ...[
            LinearProgressIndicator(
              value: (p / 100).clamp(0, 1),
              minHeight: 7,
              borderRadius: BorderRadius.circular(12),
              color: _green,
            ),
            const SizedBox(height: 5),
            Text(
              '${_num(p)}% registrado · ${_date(ch['progress_updated_at'])}',
              style: const TextStyle(fontSize: 11, color: _muted),
            ),
          ] else
            const Text(
              'Sem progresso calculado confirmado.',
              style: TextStyle(fontSize: 12, color: _muted),
            ),
          const SizedBox(height: 12),
          if (saved('growth_challenge', {
                'challenge_id': id,
                'decision': 'accept',
              }) ||
              saved('growth_challenge', {
                'challenge_id': id,
                'decision': 'decline',
              }))
            badge('Decisão em rascunho'),
          OutlinedButton.icon(
            key: ValueKey('growth-challenge-$id'),
            onPressed: locked ? null : () => challengeDetail(ch),
            icon: const Icon(Icons.emoji_events_outlined, size: 18),
            label: const Text('Ver desafio'),
          ),
        ],
      ),
    );
  }

  Future<void> challengeDetail(_Json ch) async {
    final decision = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 700,
            maxHeight: MediaQuery.sizeOf(ctx).height * .84,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(20),
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 88,
                          height: 88,
                          decoration: BoxDecoration(
                            color: const Color(0xffffefdb),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Icon(
                            Icons.card_giftcard,
                            color: _amber,
                            size: 42,
                          ),
                        ),
                        const SizedBox(width: 15),
                        Expanded(
                          child: title(
                            _s(ch['title']),
                            _s(ch['prize_label'], 'Premiação da rede'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 15),
                    if (ch['is_winner'] == true)
                      info(
                        'Vitória registrada nesta premiação. Não é confirmação de entrega do prêmio.',
                      ),
                    if (ch['eligible'] != true)
                      info(
                        _s(
                          ch['eligibility_reason'],
                          'Elegibilidade não confirmada.',
                        ),
                        warning: true,
                      ),
                    const SizedBox(height: 10),
                    card(
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          section('Meta e progresso'),
                          const SizedBox(height: 6),
                          Text(
                            '${_metricValue(ch['metric'], ch['progress_value'])} / ${_metricValue(ch['metric'], ch['target_value'])}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 20,
                              color: _green,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Início: ${_date(ch['starts_at'])} • fim: ${_date(ch['ends_at'])}',
                            style: const TextStyle(color: _muted, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    for (final pair in [
                      ('Descrição', ch['description']),
                      ('Prêmio', ch['prize_description']),
                    ])
                      if (_s(pair.$2, '').isNotEmpty) ...[
                        section(pair.$1),
                        const SizedBox(height: 5),
                        Text(_s(pair.$2), style: const TextStyle(height: 1.45)),
                        const SizedBox(height: 12),
                      ],
                    if (_s(ch['rules_text'], '').isNotEmpty)
                      ExpansionTile(
                        title: const Text('Ver todas as regras'),
                        tilePadding: EdgeInsets.zero,
                        children: [
                          SelectableText(
                            _s(ch['rules_text']),
                            style: const TextStyle(height: 1.5),
                          ),
                        ],
                      ),
                    const SizedBox(height: 8),
                    info(
                      'A decisão fica privada para revisão. A participação oficial não muda.',
                      warning: true,
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: ch['can_prepare'] == true && draftsAvailable
                    ? Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => Navigator.pop(ctx, 'decline'),
                              child: const Text('Agora não (rascunho)'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton(
                              onPressed: () => Navigator.pop(ctx, 'accept'),
                              child: const Text('Preparar aceite'),
                            ),
                          ),
                        ],
                      )
                    : SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('Fechar'),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted && ['accept', 'decline'].contains(decision)) {
      await prepare('growth_challenge', {
        'challenge_id': ch['id'],
        'decision': decision,
      });
    }
  }

  Widget firstRun() {
    const steps = [
      (
        'Bem-vindo ao seu app de parceiro',
        'Uma central só sua para acompanhar programas, links, contatos e comissão.',
        Icons.waving_hand_outlined,
      ),
      (
        'Três passos para começar',
        'Escolha um programa, compartilhe seus recursos oficiais e acompanhe os registros de venda.',
        Icons.share_outlined,
      ),
      (
        'Acompanhe os alertas',
        'Consulte oportunidades, pedidos e carteira. A ativação de notificações fica nas configurações.',
        Icons.notifications_active_outlined,
      ),
      (
        'Sua operação começa agora',
        'Explore o Mercado e escolha programas de acordo com suas regras.',
        Icons.rocket_launch_outlined,
      ),
    ];
    final s = steps[firstStep];
    return card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              badge('GUIA OPCIONAL'),
              const Spacer(),
              TextButton(
                onPressed: () => widget.navigate('mercado'),
                child: const Text('Pular'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          LinearProgressIndicator(
            value: (firstStep + 1) / steps.length,
            color: _green,
            minHeight: 6,
            borderRadius: BorderRadius.circular(12),
          ),
          const SizedBox(height: 22),
          Container(
            height: 180,
            decoration: BoxDecoration(
              color: _ink,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Icon(s.$3, size: 80, color: const Color(0xffb8dec7)),
          ),
          const SizedBox(height: 20),
          title(s.$1, s.$2),
          const SizedBox(height: 20),
          if (firstStep == 2)
            OutlinedButton.icon(
              onPressed: () => widget.navigate('notificacoes'),
              icon: const Icon(Icons.settings_outlined),
              label: const Text('Ir às notificações'),
            ),
          Row(
            children: [
              if (firstStep > 0) ...[
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => setState(() => firstStep--),
                    child: const Text('Voltar'),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: FilledButton(
                  onPressed: () => firstStep == 3
                      ? widget.navigate('mercado')
                      : setState(() => firstStep++),
                  child: Text(
                    firstStep == 3 ? 'Começar no Mercado' : 'Continuar',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Não habilita notificações ou termos automaticamente.',
            style: TextStyle(color: _muted, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget onboarding(double w) {
    if (guide) return firstRun();
    final e = _map(data['enrollment']),
        steps = _rows(
          data['steps'],
        ).where((x) => x['step_type'] != 'resource_unlock').toList();
    final complete = steps.where((x) => x['status'] == 'completed').length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          onPressed: locked ? null : () => widget.navigate('mercado'),
          icon: const Icon(Icons.arrow_back),
          label: const Text('Voltar ao Mercado'),
        ),
        title('Concluir o solicitado', _s(e['program_name'])),
        const SizedBox(height: 14),
        card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              badge(_status(e['status'])),
              const SizedBox(height: 10),
              Text(
                _commission(e),
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: _green,
                ),
              ),
              Text(
                '$complete de ${steps.length} etapas concluídas no servidor',
                style: const TextStyle(fontSize: 12, color: _muted),
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: steps.isEmpty ? 0 : complete / steps.length,
                color: _green,
                minHeight: 7,
                borderRadius: BorderRadius.circular(12),
              ),
              const SizedBox(height: 7),
              Text(
                data['resources_unlocked'] == true
                    ? 'Recursos confirmados pelo servidor'
                    : 'Recursos ainda não liberados. Revisões privadas não desbloqueiam etapas.',
                style: const TextStyle(fontSize: 12, color: _muted),
              ),
            ],
          ),
          color: _mint,
        ),
        if (data['resources_unlocked'] == true) ...[
          const SizedBox(height: 12),
          card(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                section('Recursos liberados'),
                for (final p in [
                  ('Código do link', data['enrollment_code']),
                  ('Cupom', data['coupon_code']),
                ])
                  if (_s(p.$2, '').isNotEmpty)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(p.$1),
                      subtitle: SelectableText(_s(p.$2)),
                      trailing: IconButton(
                        onPressed: () => copy(_s(p.$2)),
                        icon: const Icon(Icons.copy_outlined),
                        tooltip: 'Copiar',
                      ),
                    ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 15),
        section('Etapas do programa'),
        const SizedBox(height: 9),
        for (final step in steps)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: stepCard(e, step),
          ),
        if (steps.isEmpty)
          blank(
            'Sem etapas registradas',
            'Confirme o programa no Mercado.',
            Icons.fact_check_outlined,
          ),
      ],
    );
  }

  Widget stepCard(_Json e, _Json step) {
    final id = _id(step['id']),
        done = step['status'] == 'completed',
        blocked = step['locked'] == true && !done;
    final p = {
      'enrollment_id': _id(e['id']),
      'item_type': 'step',
      'item_id': id,
      'reviewed': true,
    };
    final isTerms = [
          'terms_accept',
          'policy_accept',
        ].contains(step['step_type']),
        needReview = isTerms || step['step_type'] == 'orientation';
    final body = switch (step['step_type']) {
      'terms_accept' => e['terms_text'],
      'policy_accept' => e['policies_text'],
      'orientation' => e['orientation_text'],
      _ => null,
    };
    final possible =
        !blocked &&
        !done &&
        data['draft_allowed'] == true &&
        draftsAvailable &&
        !locked &&
        (!needReview || reviewed.contains(id)) &&
        !saved('growth_onboarding', p);
    return card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                done
                    ? Icons.check_circle
                    : blocked
                    ? Icons.lock_outline
                    : Icons.radio_button_unchecked,
                color: done
                    ? _green
                    : blocked
                    ? _muted
                    : _green,
                size: 23,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _s(step['title']),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (_s(step['description'], '').isNotEmpty)
                      Text(
                        _s(step['description']),
                        style: const TextStyle(
                          color: _muted,
                          fontSize: 12,
                          height: 1.4,
                        ),
                      ),
                  ],
                ),
              ),
              badge(
                done
                    ? 'Concluída'
                    : blocked
                    ? 'Bloqueada'
                    : saved('growth_onboarding', p)
                    ? 'Revisão privada'
                    : 'Pendente',
                warning: blocked,
              ),
            ],
          ),
          if (!blocked) ...[
            if (_s(body, '').isNotEmpty) ...[
              const SizedBox(height: 11),
              card(
                SelectableText(
                  _s(body),
                  style: const TextStyle(fontSize: 13, height: 1.55),
                ),
                color: _paper,
              ),
            ],
            for (final training in _rows(step['trainings'])) ...[
              const SizedBox(height: 10),
              card(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _s(training['title']),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 6),
                    SelectableText(
                      _s(
                        training['content_text'],
                        _s(
                          training['description'],
                          'Conteúdo ainda não publicado.',
                        ),
                      ),
                      style: const TextStyle(height: 1.45, fontSize: 13),
                    ),
                    if (training['media_declared'] == true)
                      const Text(
                        'Mídia declarada, aguarda arquivo autorizado.',
                        style: TextStyle(fontSize: 11, color: _muted),
                      ),
                    if (training['status'] == 'completed')
                      badge('Concluído no servidor')
                    else
                      TextButton.icon(
                        key: ValueKey('growth-training-${training['id']}'),
                        onPressed:
                            locked ||
                                !draftsAvailable ||
                                data['draft_allowed'] != true ||
                                saved('growth_onboarding', {
                                  'enrollment_id': e['id'],
                                  'item_type': 'training',
                                  'item_id': training['id'],
                                  'reviewed': true,
                                })
                            ? null
                            : () => prepare('growth_onboarding', {
                                'enrollment_id': e['id'],
                                'item_type': 'training',
                                'item_id': training['id'],
                                'reviewed': true,
                              }),
                        icon: const Icon(Icons.bookmark_add_outlined),
                        label: Text(
                          saved('growth_onboarding', {
                                'enrollment_id': e['id'],
                                'item_type': 'training',
                                'item_id': training['id'],
                                'reviewed': true,
                              })
                              ? 'Revisão privada salva'
                              : 'Registrar revisão do treinamento',
                        ),
                      ),
                  ],
                ),
                color: _paper,
              ),
            ],
            if (!done && needReview && !saved('growth_onboarding', p))
              CheckboxListTile(
                key: ValueKey('growth-review-$id'),
                contentPadding: EdgeInsets.zero,
                value: reviewed.contains(id),
                onChanged: locked
                    ? null
                    : (v) => setState(
                        () =>
                            v == true ? reviewed.add(id) : reviewed.remove(id),
                      ),
                title: Text(
                  isTerms
                      ? 'Li este conteúdo para revisão (não é aceite oficial).'
                      : 'Revisei a orientação.',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            if (!done)
              OutlinedButton.icon(
                key: ValueKey('growth-onboarding-$id'),
                onPressed: possible
                    ? () => prepare('growth_onboarding', p)
                    : null,
                icon: const Icon(Icons.bookmark_add_outlined),
                label: Text(
                  saved('growth_onboarding', p)
                      ? 'Revisão privada salva'
                      : 'Registrar revisão (rascunho)',
                ),
              ),
          ] else
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: Text(
                'A etapa anterior precisa ser concluída oficialmente.',
                style: TextStyle(color: _muted, fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, b) {
      final margin = b.maxWidth < 600 ? 14.0 : 24.0,
          width = min(b.maxWidth - 2 * margin, 1180.0);
      return ColoredBox(
        color: _paper,
        child: RefreshIndicator(
          onRefresh: locked ? () async {} : load,
          child: ListView(
            padding: EdgeInsets.all(margin),
            children: [
              Center(
                child: SizedBox(
                  width: max(0, width),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (busy) const LinearProgressIndicator(minHeight: 2),
                      if (error != null) ...[
                        info(error!, warning: true),
                        const SizedBox(height: 9),
                        FilledButton.icon(
                          onPressed: locked ? null : load,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Tentar novamente'),
                        ),
                      ],
                      if (draftError != null) ...[
                        info(draftError!, warning: true),
                        const SizedBox(height: 8),
                      ],
                      if (notice != null) ...[
                        info(notice!),
                        const SizedBox(height: 8),
                      ],
                      if (pendingPayload != null) ...[
                        card(
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              section('Proposta sem confirmação'),
                              const Text(
                                'Recupere a mesma tentativa antes de editar.',
                              ),
                              const SizedBox(height: 8),
                              FilledButton(
                                onPressed: busy ? null : recover,
                                child: const Text('Recuperar proposta'),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                      if (loading)
                        skeleton()
                      else if (error == null)
                        switch (widget.route) {
                          'mercado' => market(width),
                          'aprendizado' => learning(width),
                          'ranking' => ranking(width),
                          _ => onboarding(width),
                        },
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
