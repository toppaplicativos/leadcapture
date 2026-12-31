import 'dart:math';

import 'package:flutter/material.dart';
import '../affiliate_portal/api.dart';
import '../backend.dart' show ApiFailure;

Map<String, dynamic> _map(dynamic v) =>
    v is Map ? Map<String, dynamic>.from(v) : {};
List<Map<String, dynamic>> _rows(dynamic v) => v is List
    ? v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
    : [];
String _s(dynamic v, [String fallback = '—']) =>
    v == null || v.toString().isEmpty ? fallback : v.toString();
double? _n(dynamic v) => v is num ? v.toDouble() : double.tryParse('$v');
String _money(dynamic v) {
  final n = _n(v);
  if (n == null || !n.isFinite) return '—';
  final text = n.toStringAsFixed(2).split('.');
  return 'R\$ ${text[0].replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]}.')},${text[1]}';
}

String _date(dynamic v) {
  final d = DateTime.tryParse('$v')?.toLocal();
  return d == null
      ? '—'
      : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

String _status(dynamic v) =>
    const {
      'criado': 'Criado',
      'aguardando_pagamento': 'Aguardando pagamento',
      'pago': 'Pago',
      'entregue': 'Entregue',
      'cancelado': 'Cancelado',
      'estornado': 'Estornado',
      'abandonado': 'Abandonado',
      'pending': 'Pendente',
      'approved': 'Aprovada',
      'paid': 'Pago',
      'requested': 'Solicitado',
      'processing': 'Em processamento',
      'cancelled': 'Cancelado',
      'delivered': 'Entregue',
      'denied': 'Recusado',
    }['$v'] ??
    _s(v);
String _op() => List.generate(
  16,
  (_) => Random.secure().nextInt(256),
).map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// Explicit type only. No guesses from a legacy key or provider calls.
enum AffiliatePixType { cpf, cnpj, email, phone, random }

String? validateAffiliatePix(AffiliatePixType type, String raw) {
  final value = raw.trim();
  if (value.isEmpty) return 'Informe sua chave';
  switch (type) {
    case AffiliatePixType.email:
      return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value) &&
              value.length <= 77
          ? null
          : 'Confira o e-mail';
    case AffiliatePixType.phone:
      return RegExp(r'^\+[1-9]\d{7,14}$').hasMatch(value)
          ? null
          : 'Use formato internacional, por exemplo +55...';
    case AffiliatePixType.random:
      return RegExp(
            r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
          ).hasMatch(value)
          ? null
          : 'Informe a chave aleatória completa';
    case AffiliatePixType.cpf:
      final s = value.replaceAll(RegExp(r'[.\-]'), '');
      if (!RegExp(r'^\d{11}$').hasMatch(s) || s.split('').toSet().length == 1) {
        return 'CPF inválido';
      }
      final d = s.split('').map(int.parse).toList();
      int digit(int k) {
        final sum = List.generate(
          k,
          (i) => d[i] * (k + 1 - i),
        ).fold<int>(0, (a, b) => a + b);
        final r = (sum * 10) % 11;
        return r == 10 ? 0 : r;
      }
      return digit(9) == d[9] && digit(10) == d[10] ? null : 'CPF inválido';
    case AffiliatePixType.cnpj:
      final s = value.toUpperCase().replaceAll(RegExp(r'[./\-]'), '');
      if (!RegExp(r'^[A-Z0-9]{12}\d{2}$').hasMatch(s) ||
          s.split('').toSet().length == 1) {
        return 'CNPJ inválido';
      }
      final d = s.codeUnits.map((n) => n - 48).toList();
      int digit(List<int> w) {
        final sum = List.generate(
          w.length,
          (i) => d[i] * w[i],
        ).fold<int>(0, (a, b) => a + b);
        final r = sum % 11;
        return r < 2 ? 0 : 11 - r;
      }
      return digit([5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2]) == d[12] &&
              digit([6, 5, 4, 3, 2, 9, 8, 7, 6, 5, 4, 3, 2]) == d[13]
          ? null
          : 'CNPJ inválido';
  }
}

class AffiliateCommercePage extends StatefulWidget {
  const AffiliateCommercePage({
    required this.api,
    required this.route,
    required this.navigate,
    this.focus,
    this.detail,
    super.key,
  });
  final AffiliatePortalApi api;
  final String route;
  final void Function(String) navigate;
  final String? focus, detail;
  @override
  State<AffiliateCommercePage> createState() => _AffiliateCommercePageState();
}

class _AffiliateCommercePageState extends State<AffiliateCommercePage> {
  Map<String, dynamic> data = {}, draftData = {};
  bool loading = true;
  String? error, draftError;
  int epoch = 0, page = 1;
  String filter = 'all', saleFilter = 'all', programFilter = 'all';
  final pix = TextEditingController(), amount = TextEditingController();
  AffiliatePixType? pixType;
  String? pixResult, payoutResult;
  bool get orders => widget.route == 'vendas';
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(covariant AffiliateCommercePage old) {
    super.didUpdateWidget(old);
    if (old.route != widget.route || old.api != widget.api) {
      data = {};
      draftData = {};
      filter = 'all';
      saleFilter = 'all';
      programFilter = 'all';
      page = 1;
      pix.clear();
      amount.clear();
      pixResult = null;
      payoutResult = null;
      pixType = null;
      load();
    }
  }

  @override
  void dispose() {
    pix.dispose();
    amount.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final seq = ++epoch;
    setState(() {
      loading = true;
      error = null;
      draftError = null;
    });
    try {
      final path = orders
          ? 'orders'
          : widget.route == 'resumo'
          ? 'overview'
          : 'finance';
      final result = _map(
        await widget.api.get(
          '/native-commerce/$path',
          query: orders ? {'page': '$page', 'filter': filter} : null,
        ),
      );
      if (result['success'] != true) throw StateError('response');
      if (!mounted || seq != epoch) return;
      setState(() => data = result);
      if (orders) {
        try {
          final d = _map(
            await widget.api.get(
              '/native-drafts',
              query: {'kind': 'commerce_order'},
            ),
          );
          if (!mounted || seq != epoch) return;
          setState(() => draftData = d);
        } catch (_) {
          if (mounted && seq == epoch) {
            setState(
              () => draftError = 'Rascunhos indisponíveis. Tente atualizar.',
            );
          }
        }
      }
    } catch (_) {
      if (mounted && seq == epoch) {
        setState(
          () => error =
              'Não foi possível atualizar esta área. Confira a conexão e tente novamente.',
        );
      }
    } finally {
      if (mounted && seq == epoch) setState(() => loading = false);
    }
  }

  Widget panel(String title, Widget child, {Widget? trailing}) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (trailing != null) trailing,
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    ),
  );
  Widget metric(String label, String value, IconData icon) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 12),
          Text(value, style: Theme.of(context).textTheme.headlineSmall),
          Text(label, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    ),
  );
  Widget grid(List<Widget> children) => LayoutBuilder(
    builder: (c, b) {
      final count = b.maxWidth >= 960
          ? 4
          : b.maxWidth >= 500
          ? 3
          : 2;
      return Wrap(
        spacing: 10,
        runSpacing: 10,
        children: children
            .map(
              (x) => SizedBox(
                width: (b.maxWidth - (count - 1) * 10) / count,
                child: x,
              ),
            )
            .toList(),
      );
    },
  );
  Widget note(String text, {IconData icon = Icons.info_outline}) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.secondaryContainer,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20),
        const SizedBox(width: 10),
        Expanded(child: Text(text)),
      ],
    ),
  );
  Widget split(Widget a, Widget b) => LayoutBuilder(
    builder: (c, box) => box.maxWidth >= 850
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: a),
              const SizedBox(width: 14),
              Expanded(flex: 2, child: b),
            ],
          )
        : Column(children: [a, const SizedBox(height: 12), b]),
  );
  Widget nav(String label, String path, IconData icon) => OutlinedButton.icon(
    onPressed: () => widget.navigate(path),
    icon: Icon(icon),
    label: Text(label),
  );
  Widget line(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 7),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );
  Widget get spacer => const SizedBox(height: 14);
  Widget financeTabs() => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final pair in [
        ['comissoes', 'Comissões'],
        ['saques', 'Saques'],
        ['pagamentos', 'Recebimento Pix'],
      ])
        ChoiceChip(
          label: Text(pair[1]),
          selected: widget.route == pair[0],
          onSelected: (_) => widget.navigate(pair[0]),
        ),
    ],
  );
  Widget overview() {
    final commission = _map(data['commission']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Seu resultado',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                _money(data['available']),
                style: Theme.of(context).textTheme.displaySmall,
              ),
              Text(
                data['needs_reconciliation'] == true
                    ? 'Saldo em revisão'
                    : 'Saldo indicativo para saque',
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: () => widget.navigate('comissoes'),
                    icon: const Icon(Icons.wallet),
                    label: const Text('Minha carteira'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => widget.navigate('vendas'),
                    icon: const Icon(Icons.shopping_bag_outlined),
                    label: const Text('Meus pedidos'),
                  ),
                ],
              ),
            ],
          ),
        ),
        spacer,
        grid([
          metric(
            'Valor atribuído',
            _money(data['attributed_value']),
            Icons.trending_up,
          ),
          metric(
            'Conversões',
            _s(data['conversions']),
            Icons.check_circle_outline,
          ),
          metric('Cliques', _s(data['clicks']), Icons.ads_click),
          metric(
            'Em andamento',
            _s(data['orders_in_progress']),
            Icons.pending_actions,
          ),
        ]),
        spacer,
        split(
          panel(
            'Próximas ações',
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                nav('Oportunidades', 'oportunidades', Icons.radar),
                nav('Divulgar', 'divulgacao', Icons.campaign_outlined),
                nav('Catálogo', 'produtos', Icons.inventory_2_outlined),
                nav('Aprender', 'aprendizado', Icons.school_outlined),
              ],
            ),
          ),
          panel(
            'Regras da comissão',
            Column(
              children: [
                line(
                  'Referência',
                  commission['value'] == null
                      ? 'Não disponível'
                      : commission['mode'] == 'percentage'
                      ? '${commission['value']}%'
                      : _money(commission['value']),
                ),
                line('Modelo', _s(commission['mode'])),
                const Text(
                  'Referência legada; regras específicas por programa podem ser diferentes.',
                ),
              ],
            ),
          ),
        ),
        spacer,
        panel(
          'Conversões recentes',
          salesList(_rows(data['sales']).take(4).toList(), compact: true),
        ),
      ],
    );
  }

  Widget salesList(List<Map<String, dynamic>> rows, {bool compact = false}) =>
      rows.isEmpty
      ? const Padding(
          padding: EdgeInsets.all(12),
          child: Text('Nenhum registro atribuído nesta consulta.'),
        )
      : Column(
          children: rows
              .map(
                (s) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: compact,
                  title: Text('Venda ${_short(s['id'])}'),
                  subtitle: Text(
                    '${_date(s['created_at'])} · ${_status(s['order_status'])} · ${_status(s['commission_status'])}',
                  ),
                  trailing: Text(
                    _money(s['commission_amount']),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              )
              .toList(),
        );
  String _short(dynamic id) {
    final s = _s(id);
    return s.length > 8 ? s.substring(0, 8) : s;
  }

  Future<void> showOrder(Map<String, dynamic> o) => showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Pedido ${_short(o['id'])}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            line('Estado', _status(o['status'])),
            line('Pagamento', _s(o['payment_method'])),
            line('Total', _money(o['total'])),
            line('Data', _date(o['created_at'])),
            const Divider(),
            for (final i in _rows(o['items']))
              line(
                '${i['quantidade']} × ${i['nome']}',
                _money(i['valor_total']),
              ),
            if ((_n(o['items_count']) ?? 0) > _rows(o['items']).length)
              const Text('Prévia limitada aos primeiros itens.'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text('Fechar'),
        ),
      ],
    ),
  );
  Future<void> compose([Map<String, dynamic>? d]) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 740, maxHeight: 840),
          child: _OrderComposer(api: widget.api, draft: d),
        ),
      ),
    );
    if (mounted) load();
  }

  Widget orderList() {
    final rows = _rows(data['orders']);
    final sum = _map(data['summary']);
    final draftRows = _rows(draftData['drafts']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        grid([
          metric('Pedidos', _s(sum['total']), Icons.receipt_long),
          metric('Em aberto', _s(sum['open']), Icons.pending_actions),
          metric(
            'Aguardam pagamento',
            _s(sum['awaiting']),
            Icons.payments_outlined,
          ),
          metric(
            'Valor dos pedidos',
            _money(sum['order_value']),
            Icons.shopping_bag_outlined,
          ),
        ]),
        spacer,
        panel(
          'Pedidos atribuídos',
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final item in {
                    'all': 'Todos',
                    'open': 'Em aberto',
                    'awaiting': 'Aguardando',
                    'completed': 'Entregues',
                    'cancelled': 'Cancelados',
                  }.entries)
                    ChoiceChip(
                      label: Text(item.value),
                      selected: filter == item.key,
                      onSelected: (_) {
                        setState(() {
                          filter = item.key;
                          page = 1;
                        });
                        load();
                      },
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (rows.isEmpty) const Text('Nenhum pedido nesta consulta.'),
              for (final o in rows)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.receipt_outlined),
                  title: Text('Pedido ${_short(o['id'])}'),
                  subtitle: Text(
                    '${_date(o['created_at'])} · ${_status(o['status'])} · ${o['items_count']} itens',
                  ),
                  trailing: Text(_money(o['total'])),
                  onTap: () => showOrder(o),
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  IconButton(
                    tooltip: 'Página anterior',
                    onPressed: page > 1
                        ? () {
                            setState(() => page--);
                            load();
                          }
                        : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text('Página $page'),
                  IconButton(
                    tooltip: 'Próxima página',
                    onPressed: data['more'] == true
                        ? () {
                            setState(() => page++);
                            load();
                          }
                        : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
            ],
          ),
          trailing: IconButton(
            tooltip: 'Novo rascunho',
            onPressed: () => compose(),
            icon: const Icon(Icons.add_circle_outline),
          ),
        ),
        spacer,
        panel(
          'Preparação de pedidos',
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              note(
                'Prepare produtos e pagamento, sem identificar cliente, reservar estoque ou gerar checkout.',
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: () => compose(),
                icon: const Icon(Icons.add),
                label: const Text('Novo pedido • rascunho'),
              ),
              if (draftError != null) Text(draftError!),
              if (draftRows.isEmpty && draftError == null)
                const Padding(
                  padding: EdgeInsets.all(10),
                  child: Text('Nenhum rascunho salvo.'),
                ),
              for (final d in draftRows)
                ListTile(
                  title: Text('Rascunho ${_short(d['id'])}'),
                  subtitle: Text(
                    '${_date(d['updated_at'])} · ${_rows(_map(d['payload'])['items']).length} itens',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => compose(d),
                ),
            ],
          ),
        ),
        spacer,
        note('O valor dos pedidos é volume atribuído, não receita liquidada.'),
      ],
    );
  }

  Widget finance() {
    final c = _map(data['commission']);
    final rows = _rows(data['payouts']);
    final sales = _rows(data['sales']);
    final min = data['min_withdrawal'], days = data['payment_days'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        financeTabs(),
        spacer,
        grid([
          metric(
            'Saldo indicativo',
            _money(data['available']),
            Icons.account_balance_wallet_outlined,
          ),
          metric('Pendente', _money(data['pending']), Icons.pending_actions),
          metric(
            'Reservado em saques',
            _money(data['reserved']),
            Icons.lock_outline,
          ),
          metric(
            'Pago em repasses',
            _money(data['paid']),
            Icons.check_circle_outline,
          ),
        ]),
        if (data['needs_reconciliation'] == true) ...[
          spacer,
          note(
            'As informações de vendas e repasses precisam de conciliação. Não há saldo disponível comprovado.',
            icon: Icons.warning_amber,
          ),
        ],
        spacer,
        if (widget.route == 'comissoes') ...[
          split(
            panel(
              'Comissão em referência',
              Column(
                children: [
                  line('Acumulado registrado', _money(data['accumulated'])),
                  line('Aprovado no livro', _money(data['approved'])),
                  line(
                    'Modelo de referência',
                    c['mode'] == 'percentage' ? 'Percentual' : _s(c['mode']),
                  ),
                  line(
                    'Valor',
                    c['value'] == null
                        ? '—'
                        : c['mode'] == 'percentage'
                        ? '${c['value']}%'
                        : _money(c['value']),
                  ),
                  const Text(
                    'Consulte as regras do programa. O valor disponível desconta pagamentos e solicitações em curso.',
                  ),
                ],
              ),
            ),
            panel(
              'Acesso ao recebimento',
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  line(
                    'Chave cadastrada',
                    data['has_pix'] == true
                        ? 'Sim, tipo não confirmado'
                        : 'Não',
                  ),
                  line('Mínimo', _money(min)),
                  line(
                    'Prazo de referência',
                    days == null ? '—' : '$days dias',
                  ),
                  nav(
                    'Simular saque',
                    'saques',
                    Icons.account_balance_wallet_outlined,
                  ),
                  nav('Configurar Pix', 'pagamentos', Icons.qr_code_2),
                ],
              ),
            ),
          ),
          spacer,
          if (_rows(data['programs']).isNotEmpty) ...[
            panel(
              'Seus programas ativos',
              Column(
                children: [
                  for (final p in _rows(data['programs']))
                    ExpansionTile(
                      title: Text(_s(p['name'])),
                      subtitle: Text(
                        p['mode'] == 'percentage'
                            ? '${p['value']}%'
                            : _money(p['value']),
                      ),
                      children: [
                        line('Modelo', _s(p['mode'])),
                        line('Mínimo do programa', _money(p['min_withdrawal'])),
                        line('Prazo', '${p['payment_days']} dias'),
                        if (_s(p['rules'], '').isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.all(8),
                            child: Text(_s(p['rules'])),
                          ),
                      ],
                    ),
                ],
              ),
            ),
            spacer,
          ],
          panel(
            'Histórico de comissões',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: [
                    for (final e in {
                      'all': 'Todas',
                      'pending': 'Pendentes',
                      'approved': 'Aprovadas',
                      'paid': 'Pagas',
                    }.entries)
                      ChoiceChip(
                        label: Text(e.value),
                        selected: saleFilter == e.key,
                        onSelected: (_) => setState(() => saleFilter = e.key),
                      ),
                  ],
                ),
                if (_rows(data['programs']).isNotEmpty)
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: [
                      ChoiceChip(
                        label: const Text('Todos os programas'),
                        selected: programFilter == 'all',
                        onSelected: (_) =>
                            setState(() => programFilter = 'all'),
                      ),
                      for (final p in _rows(data['programs']))
                        ChoiceChip(
                          label: Text(_s(p['name'])),
                          selected: programFilter == p['id'],
                          onSelected: (_) =>
                              setState(() => programFilter = _s(p['id'])),
                        ),
                    ],
                  ),
                salesList(
                  sales
                      .where(
                        (r) =>
                            (saleFilter == 'all' ||
                                r['commission_status'] == saleFilter) &&
                            (programFilter == 'all' ||
                                r['program_id'] == programFilter),
                      )
                      .toList(),
                ),
              ],
            ),
          ),
        ],
        if (widget.route == 'saques') ...[
          split(
            panel(
              'Simular saque',
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  line('Mínimo da política de saque', _money(min)),
                  line(
                    'Chave Pix cadastrada',
                    data['has_pix'] == true ? 'Sim' : 'Não',
                  ),
                  TextField(
                    controller: amount,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Valor em reais',
                      prefixText: 'R\$ ',
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: () {
                      final n = double.tryParse(
                        amount.text.trim().replaceAll(',', '.'),
                      );
                      final a = _n(data['available']), m = _n(min);
                      setState(
                        () => payoutResult = n == null || !n.isFinite || n <= 0
                            ? 'Informe um valor válido.'
                            : a == null || m == null
                            ? 'Saldo ou política indisponível; não é possível calcular.'
                            : n < m
                            ? 'Valor inferior ao mínimo.'
                            : n > a
                            ? 'Saldo indicativo insuficiente.'
                            : data['has_pix'] != true
                            ? 'Cadastre e confirme uma chave antes de solicitar.'
                            : 'Prévia compatível: ${_money(n)}. Não solicitada nem transferida.',
                      );
                    },
                    icon: const Icon(Icons.calculate_outlined),
                    label: const Text('Conferir valor'),
                  ),
                  if (payoutResult != null) ...[
                    const SizedBox(height: 10),
                    note(payoutResult!),
                  ],
                ],
              ),
            ),
            panel(
              'Antes de solicitar',
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  note(
                    'Nenhum saque efetivo nesta versão de homologação. A simulação não move dinheiro.',
                  ),
                  const SizedBox(height: 10),
                  nav('Conferir Pix', 'pagamentos', Icons.qr_code_2),
                ],
              ),
            ),
          ),
          spacer,
          panel(
            'Histórico de repasses',
            rows.isEmpty
                ? const Text('Nenhum repasse nesta consulta.')
                : Column(
                    children: rows
                        .map(
                          (r) => ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(_status(r['status'])),
                            subtitle: Text(_date(r['created_at'])),
                            trailing: Text(_money(r['amount'])),
                          ),
                        )
                        .toList(),
                  ),
          ),
        ],
        if (widget.route == 'pagamentos') ...[
          split(
            panel(
              'Chave para recebimento',
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  note(
                    data['has_pix'] == true
                        ? 'Existe chave cadastrada. O tipo legado não é inferido; escolha explicitamente para validar outra chave.'
                        : 'Não há chave registrada nesta consulta.',
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<AffiliatePixType>(
                    isExpanded: true,
                    initialValue: pixType,
                    decoration: const InputDecoration(
                      labelText: 'Tipo da chave Pix',
                    ),
                    items: AffiliatePixType.values
                        .map(
                          (x) => DropdownMenuItem(
                            value: x,
                            child: Text(
                              const {
                                AffiliatePixType.cpf: 'CPF',
                                AffiliatePixType.cnpj: 'CNPJ',
                                AffiliatePixType.email: 'E-mail',
                                AffiliatePixType.phone:
                                    'Telefone internacional',
                                AffiliatePixType.random: 'Chave aleatória',
                              }[x]!,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => setState(() {
                      pixType = v;
                      pix.clear();
                      pixResult = null;
                    }),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: pix,
                    enabled: pixType != null,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      labelText: 'Chave para validar localmente',
                    ),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: pixType == null
                        ? null
                        : () {
                            final e = validateAffiliatePix(pixType!, pix.text);
                            setState(
                              () => pixResult =
                                  e ??
                                  'Formato e dígitos verificados localmente. Chave não salva nem verificada em banco.',
                            );
                            if (e == null) pix.clear();
                          },
                    icon: const Icon(Icons.verified_user_outlined),
                    label: const Text('Validar formato'),
                  ),
                  if (pixResult != null) ...[
                    const SizedBox(height: 10),
                    note(pixResult!),
                  ],
                ],
              ),
            ),
            panel(
              'Privacidade e segurança',
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Nunca exibimos a chave anterior neste fluxo. Não fazemos inferência de tipo, consulta bancária ou alteração de chave.',
                  ),
                  const SizedBox(height: 12),
                  note(
                    'Gravação efetiva depende de backend com tipo explícito, confirmação e auditoria.',
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final names = {
      'resumo': 'Início',
      'vendas': 'Pedidos',
      'comissoes': 'Carteira',
      'saques': 'Saques',
      'pagamentos': 'Recebimento Pix',
    };
    return RefreshIndicator(
      onRefresh: load,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 32),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1240),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            names[widget.route] ?? 'Comercial',
                            style: Theme.of(context).textTheme.headlineMedium
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          Text(
                            orders
                                ? 'Acompanhe e prepare seus pedidos'
                                : widget.route == 'resumo'
                                ? 'Visão geral do seu trabalho'
                                : 'Sua atividade financeira, com transparência',
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Atualizar',
                      onPressed: loading ? null : load,
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                ),
                spacer,
                if (loading) const LinearProgressIndicator(),
                if (error != null) ...[
                  note(error!, icon: Icons.error_outline),
                  OutlinedButton(
                    onPressed: load,
                    child: const Text('Tentar novamente'),
                  ),
                ] else if (data.isNotEmpty) ...[
                  if (orders)
                    orderList()
                  else if (widget.route == 'resumo')
                    overview()
                  else
                    finance(),
                ] else if (loading) ...[
                  grid(
                    List.generate(
                      4,
                      (_) => metric('Carregando', '—', Icons.more_horiz),
                    ),
                  ),
                  spacer,
                  Container(
                    height: 220,
                    decoration: BoxDecoration(
                      color: Theme.of(
                        context,
                      ).colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(18),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OrderComposer extends StatefulWidget {
  const _OrderComposer({required this.api, this.draft});
  final AffiliatePortalApi api;
  final Map<String, dynamic>? draft;
  @override
  State<_OrderComposer> createState() => _OrderComposerState();
}

class _OrderComposerState extends State<_OrderComposer> {
  final search = TextEditingController();
  List<Map<String, dynamic>> products = [];
  final cart = <String, int>{};
  final catalog = <String, Map<String, dynamic>>{};
  String payment = 'pix';
  int step = 0, page = 1, epoch = 0;
  bool loading = true, more = false, writing = false;
  String? error, op;
  Map<String, dynamic>? receipt, payload;
  bool uncertain = false;
  @override
  void initState() {
    super.initState();
    final d = _map(widget.draft?['payload']);
    for (final r in _rows(d['items'])) {
      if (r['product_id'] is String && _n(r['quantity']) != null) {
        cart[r['product_id'] as String] = _n(r['quantity'])!.toInt();
      }
    }
    if (['pix', 'card', 'boleto'].contains(d['payment_method'])) {
      payment = d['payment_method'];
    }
    load();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final e = ++epoch;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final r = _map(
        await widget.api.get(
          '/native-commerce/catalog',
          query: {'search': search.text.trim(), 'page': '$page'},
        ),
      );
      if (!mounted || e != epoch) return;
      if (r['success'] != true) throw StateError('catalog');
      setState(() {
        products = _rows(r['products']);
        for (final p in products) {
          catalog[_s(p['id'])] = p;
        }
        more = r['more'] == true;
      });
    } catch (_) {
      if (mounted && e == epoch) {
        setState(() => error = 'Catálogo não disponível.');
      }
    } finally {
      if (mounted && e == epoch) setState(() => loading = false);
    }
  }

  double? unitPrice(String id) {
    final p = catalog[id];
    if (p == null) return null;
    return _n(p['promo_price']) ?? _n(p['price']);
  }

  double? get total {
    double sum = 0;
    for (final e in cart.entries) {
      final price = unitPrice(e.key);
      if (price == null) return null;
      sum += price * e.value;
    }
    return sum;
  }

  void setQty(String id, int n) {
    setState(() {
      if (n <= 0) {
        cart.remove(id);
      } else if (n <= 100 && (cart.containsKey(id) || cart.length < 30)) {
        cart[id] = n;
      }
    });
  }

  Future<void> save() async {
    if (writing || uncertain || cart.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Salvar rascunho privado?'),
        content: const Text(
          'Não cria pedido, cobrança ou reserva. Apenas a seleção de produtos e a modalidade de pagamento serão salvas.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Confirmar rascunho'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    op = _op();
    payload = {
      'items': cart.entries
          .map((e) => {'product_id': e.key, 'quantity': e.value})
          .toList(),
      'payment_method': payment,
    };
    await submit();
  }

  Future<void> submit() async {
    setState(() {
      writing = true;
      error = null;
    });
    try {
      final r = await widget.api.saveDraft(
        'commerce_order',
        payload!,
        operationId: op!,
        revision: widget.draft?['revision']?.toString(),
      );
      final d = _map(r['draft']);
      if (d.isEmpty || d['operation_id'] != op) throw StateError('receipt');
      if (mounted) {
        setState(() {
          receipt = d;
          uncertain = false;
        });
      }
    } catch (ex) {
      if (mounted) {
        final refused =
            ex is ApiFailure && [400, 401, 403, 404, 409].contains(ex.status);
        setState(() {
          uncertain = !refused;
          error = refused
              ? 'Gravação recusada. Confira a habilitação, os produtos e a revisão do rascunho.'
              : 'Confirmação não recebida. Confira o recibo antes de qualquer nova tentativa.';
        });
      }
    } finally {
      if (mounted) setState(() => writing = false);
    }
  }

  Future<void> recover() async {
    if (writing || op == null) return;
    setState(() => writing = true);
    try {
      final r = _map(await widget.api.get('/native-drafts/receipt/$op'));
      final d = _map(r['draft']);
      if (d['operation_id'] != op) throw StateError('receipt');
      if (mounted) {
        setState(() {
          receipt = d;
          uncertain = false;
          error = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => error =
              'Recibo ainda não localizado. Pode consultar novamente ou repetir o mesmo identificador, nunca criar outro automaticamente.',
        );
      }
    } finally {
      if (mounted) setState(() => writing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !writing && !uncertain,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Preparar pedido',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: 'Fechar',
                  onPressed: writing || uncertain
                      ? null
                      : () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (var n = 0; n < 3; n++)
                  Chip(
                    label: Text(
                      '${n + 1}. ${['Produtos', 'Pagamento', 'Revisão'][n]}',
                    ),
                    backgroundColor: step == n
                        ? Theme.of(context).colorScheme.primaryContainer
                        : null,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            if (loading || writing) const LinearProgressIndicator(),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (receipt != null) ...[
              const SizedBox(height: 20),
              const Icon(Icons.check_circle_outline, size: 52),
              const Text(
                'Rascunho salvo. Nenhum pedido foi criado.',
                textAlign: TextAlign.center,
              ),
              Text(
                'Recibo: ${receipt!['operation_id']}',
                textAlign: TextAlign.center,
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Concluir'),
              ),
            ] else ...[
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (step == 0) ...[
                        TextField(
                          controller: search,
                          onSubmitted: (_) {
                            page = 1;
                            load();
                          },
                          decoration: InputDecoration(
                            labelText: 'Buscar produto',
                            suffixIcon: IconButton(
                              tooltip: 'Buscar',
                              onPressed: () {
                                page = 1;
                                load();
                              },
                              icon: const Icon(Icons.search),
                            ),
                          ),
                        ),
                        for (final p in products)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(_s(p['name'])),
                            subtitle: Text(
                              '${_money(unitPrice(_s(p['id'])))} / ${_s(p['unit'])}',
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'Remover unidade',
                                  onPressed: () => setQty(
                                    _s(p['id']),
                                    (cart[p['id']] ?? 0) - 1,
                                  ),
                                  icon: const Icon(Icons.remove_circle_outline),
                                ),
                                Text('${cart[p['id']] ?? 0}'),
                                IconButton(
                                  tooltip: 'Adicionar unidade',
                                  onPressed: () => setQty(
                                    _s(p['id']),
                                    (cart[p['id']] ?? 0) + 1,
                                  ),
                                  icon: const Icon(Icons.add_circle_outline),
                                ),
                              ],
                            ),
                          ),
                        if (products.isEmpty && !loading)
                          const Text('Nenhum produto encontrado.'),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            IconButton(
                              onPressed: page > 1
                                  ? () {
                                      page--;
                                      load();
                                    }
                                  : null,
                              icon: const Icon(Icons.chevron_left),
                            ),
                            Text('$page'),
                            IconButton(
                              onPressed: more
                                  ? () {
                                      page++;
                                      load();
                                    }
                                  : null,
                              icon: const Icon(Icons.chevron_right),
                            ),
                          ],
                        ),
                        const Divider(),
                        Text('${cart.length} produtos escolhidos'),
                        for (final e in cart.entries)
                          ListTile(
                            title: Text(_s(catalog[e.key]?['name'], e.key)),
                            subtitle: Text('${e.value} unidades'),
                            trailing: IconButton(
                              onPressed: () => setQty(e.key, 0),
                              icon: const Icon(Icons.delete_outline),
                            ),
                          ),
                      ],
                      if (step == 1) ...[
                        const Text(
                          'Forma de pagamento pretendida',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final e in {
                              'pix': 'Pix',
                              'card': 'Cartão',
                              'boleto': 'Boleto',
                            }.entries)
                              ChoiceChip(
                                label: Text(e.value),
                                selected: payment == e.key,
                                onSelected: (_) =>
                                    setState(() => payment = e.key),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Dados pessoais, endereço, frete, validação de estoque e checkout serão preenchidos apenas em fluxo homologado.',
                        ),
                      ],
                      if (step == 2) ...[
                        const Text(
                          'Revise a proposta',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        for (final e in cart.entries)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(_s(catalog[e.key]?['name'], e.key)),
                            subtitle: Text('${e.value} unidades'),
                            trailing: Text(
                              _money(
                                unitPrice(e.key) == null
                                    ? null
                                    : unitPrice(e.key)! * e.value,
                              ),
                            ),
                          ),
                        const Divider(),
                        Text(
                          'Estimativa de catálogo: ${_money(total)}',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        Text('Pagamento pretendido: $payment'),
                        const Text(
                          'Não inclui descontos, frete, estoque ou valor final. Nenhum pedido será emitido.',
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              if (uncertain) ...[
                FilledButton(
                  onPressed: writing ? null : recover,
                  child: const Text('Consultar recibo'),
                ),
                OutlinedButton(
                  onPressed: writing ? null : submit,
                  child: const Text('Repetir a mesma operação'),
                ),
              ] else
                Row(
                  children: [
                    if (step > 0)
                      TextButton(
                        onPressed: () => setState(() => step--),
                        child: const Text('Voltar'),
                      ),
                    const Spacer(),
                    FilledButton(
                      onPressed: writing || cart.isEmpty
                          ? null
                          : step < 2
                          ? () => setState(() => step++)
                          : save,
                      child: Text(step < 2 ? 'Continuar' : 'Salvar rascunho'),
                    ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }
}
