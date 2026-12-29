import 'dart:async';
import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../landing.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import '../dashboard/api.dart';
import '../inbox/api.dart' show InboxLaunch;
import 'api.dart';
import 'controller.dart';
import 'operations.dart';
import 'operations_page.dart';

const _paper = Color(0xfff4f7f5),
    _forest = Color(0xff174b39),
    _pale = Color(0xffe1f2e8);
const _status = {
  'criado': 'Criado',
  'novo': 'Novo',
  'aguardando_pagamento': 'Aguardando',
  'pago': 'Pago registrado',
  'em_preparacao': 'Preparando',
  'em_entrega': 'Em entrega',
  'entregue': 'Entregue',
  'cancelado': 'Cancelado',
  'estornado': 'Estornado',
  'abandonado': 'Abandonado',
};
const _pay = {
  'pending': 'Aguardando',
  'marked_paid': 'Marcado como pago',
  'review': 'Revisar pagamento',
  'refund_recorded': 'Estorno registrado',
  'closed': 'Encerrado',
};
const _methods = {
  'pix': 'Pix',
  'cartao': 'Cartão',
  'boleto': 'Boleto',
  'desconhecido': 'Não informado',
};
String _num(dynamic x) => str(x, '—');
String _money(dynamic x) {
  final n = int.tryParse(str(x));
  if (n == null || n.abs() > 9007199254740991) return '—';
  final whole = (n.abs() ~/ 100).toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => '.',
  );
  return '${n < 0 ? '-' : ''}R\$ $whole,${(n.abs() % 100).toString().padLeft(2, '0')}';
}

String _date(dynamic x) {
  final d = DateTime.tryParse(str(x));
  return d == null
      ? '—'
      : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

String _ref(dynamic x) {
  final id = str(x).replaceAll(RegExp('[^a-zA-Z0-9]'), '');
  return '#${id.length > 8 ? id.substring(0, 8).toUpperCase() : id.toUpperCase()}';
}

String _channel(dynamic x) => switch (str(x).toLowerCase()) {
  'checkout_web' => 'Site',
  'whatsapp' => 'WhatsApp',
  'manual' => 'Manual',
  'api' => 'API',
  _ => str(x, 'Não informado'),
};
String _human(dynamic x) => str(x, 'Não informado').replaceAll('_', ' ');

class OrdersPage extends StatefulWidget {
  const OrdersPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.backend,
    required this.onLogout,
    this.openPos = false,
  });
  final Session session;
  final WorkspaceBackend workspace;
  final OrdersBackend backend;
  final Future<void> Function() onLogout;
  final bool openPos;
  @override
  State<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends State<OrdersPage> {
  late final OrdersController state;
  final search = TextEditingController();
  Timer? debounce;
  @override
  void initState() {
    super.initState();
    state = OrdersController(widget.session, widget.workspace, widget.backend);
    state.initialize().then((_) {
      if (widget.openPos && mounted && state.ready) nativeOperation();
    });
  }

  @override
  void dispose() {
    debounce?.cancel();
    search.dispose();
    state.dispose();
    super.dispose();
  }

  void path(String p) => openDesktopDestination(
    context,
    path: p,
    currentPath: '/pedidos',
    session: widget.session,
    access: state.access,
    enabled: state.ready,
  );
  Future<void> chooseBrand() async {
    final choice = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
              title: Text(
                'Organização',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20),
              ),
            ),
            for (final b in state.brands)
              ListTile(
                title: Text(b.name),
                leading: const Icon(Icons.business_outlined),
                enabled: b.available,
                trailing: state.brand?.id == b.id
                    ? const Icon(Icons.check, color: emerald)
                    : null,
                onTap: b.available ? () => Navigator.pop(c, b) : null,
              ),
          ],
        ),
      ),
    );
    if (mounted && choice != null && choice.id != state.brand?.id) {
      debounce?.cancel();
      search.clear();
      await state.initialize(choice);
    }
  }

  Future<void> nativeOperation([String? orderId]) async {
    final b = state.brand;
    if (b == null || !state.ready) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OrderOperationsPage(
          session: widget.session,
          brand: b.id,
          brandName: b.name,
          backend: HttpOrderOpsBackend(),
          orderId: orderId,
        ),
      ),
    );
    if (mounted && state.brand?.id == b.id) await state.refresh();
  }

  Future<void> legacy() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Abrir operação no web?'),
        content: const Text(
          'Agendamentos, alterações de status, expedição, cancelamentos e pagamentos continuam no sistema atual. Confira a organização e o pedido antes de agir. Nenhuma ação será disparada pelo Flutter.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Abrir web'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await openExisting(context, '/pedidos');
  }

  void conversation(JsonMap c) {
    final d = state.detail, b = state.brand;
    final phone = str(d?['conversation_phone']);
    if (b == null ||
        d == null ||
        state.access?.modules['whatsapp'] != true ||
        !RegExp(r'^[1-9][0-9]{9,14}$').hasMatch(phone) ||
        !objects(d['conversations']).any((x) => x['id'] == c['id'])) {
      return;
    }
    Navigator.pushNamed(
      context,
      '/mensagens',
      arguments: InboxLaunch(widget.session, b.id, str(c['id']), phone),
    );
  }

  void analyze(JsonMap order) {
    if (state.access?.canChat != true ||
        state.brand == null ||
        state.detail == null) {
      return;
    }
    Navigator.pushNamed(
      context,
      '/assistente',
      arguments: DashboardAnalysisLaunch(
        widget.session,
        state.brand!.id,
        'Revise o pedido ${order['id']} nesta organização. Explique as próximas etapas operacionais e as divergências entre situação do pedido, entrega e pagamento. Não altere estado, envie mensagens, gere cobrança ou execute ações. Receita líquida e estornos exigem conciliação.',
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: state,
    builder: (c, _) {
      final width = MediaQuery.sizeOf(c).width, compact = width < 720;
      return Scaffold(
        backgroundColor: _paper,
        body: SafeArea(
          child: Column(
            children: [
              Container(
                color: Colors.white,
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 14 : 24,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Expanded(
                      flex: compact ? 4 : 2,
                      child: Wordmark(size: compact ? 27 : 30),
                    ),
                    if (!compact) const Spacer(),
                    if (!compact) const DesktopMenuSwitch(),
                    Expanded(
                      flex: compact ? 3 : 1,
                      child: TextButton.icon(
                        onPressed: chooseBrand,
                        icon: const Icon(Icons.business_outlined, size: 17),
                        label: Text(
                          state.brand?.name ?? 'Organização',
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Atualizar pedidos',
                      onPressed: state.loading
                          ? null
                          : () => state.ready
                                ? state.refresh()
                                : state.initialize(),
                      icon: const Icon(Icons.refresh),
                    ),
                    if (!compact)
                      IconButton(
                        tooltip: 'Sair',
                        onPressed: widget.onLogout,
                        icon: const Icon(Icons.logout),
                      ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: DesktopMenuFrame(
                  currentPath: '/pedidos',
                  access: state.access,
                  enabled: state.ready,
                  onPath: path,
                  child: state.initializing
                      ? _skeleton()
                      : !state.ready
                      ? _unavailable()
                      : LayoutBuilder(builder: (c, b) => _body(b.maxWidth)),
                ),
              ),
              if (compact &&
                  state.ready &&
                  state.selected == null &&
                  MediaQuery.viewInsetsOf(c).bottom == 0)
                Container(
                  color: Colors.white,
                  child: Row(
                    children: [
                      _nav('Assistente', Icons.auto_awesome, '/assistente'),
                      _nav('Painel', Icons.dashboard_outlined, '/dashboard'),
                      _nav('Clientes', Icons.contacts_outlined, '/clientes'),
                      _nav('Pedidos', Icons.receipt_long_outlined, '/pedidos'),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
  Widget _nav(String label, IconData icon, String route) => Expanded(
    child: InkWell(
      onTap: () => path(route),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: route == '/pedidos' ? emerald : muted),
            Text(
              label,
              style: TextStyle(
                fontSize: 10,
                color: route == '/pedidos' ? emerald : muted,
              ),
            ),
          ],
        ),
      ),
    ),
  );
  Widget _unavailable() => Center(
    child: Padding(
      padding: const EdgeInsets.all(26),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.receipt_long_outlined, size: 48, color: muted),
          const SizedBox(height: 12),
          Text(
            state.error ?? 'Pedidos indisponíveis nesta organização.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: state.expired ? widget.onLogout : chooseBrand,
            child: Text(
              state.expired ? 'Entrar novamente' : 'Escolher organização',
            ),
          ),
          TextButton(
            onPressed: () => state.initialize(),
            child: const Text('Tentar novamente'),
          ),
        ],
      ),
    ),
  );
  Widget _skeleton() => ListView(
    padding: const EdgeInsets.all(22),
    children: [
      for (var i = 0; i < 5; i++)
        Container(
          height: 96,
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: const Color(0xffe3eae5),
            borderRadius: BorderRadius.circular(16),
          ),
        ),
    ],
  );
  Widget _body(double width) {
    final wide = width >= 1000, tablet = width >= 680;
    final keyboard = !tablet && MediaQuery.viewInsetsOf(context).bottom > 0;
    if (!tablet && state.selected != null) return _detail(true);
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            tablet ? 24 : 16,
            tablet ? 24 : 18,
            tablet ? 24 : 16,
            12,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'OPERAÇÃO COMERCIAL',
                          style: TextStyle(
                            color: emerald,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.6,
                          ),
                        ),
                        Text(
                          'Pedidos e vendas',
                          style: TextStyle(
                            fontSize: tablet ? 29 : 25,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -1.1,
                          ),
                        ),
                        const Text(
                          'Acompanhe cada pedido, do registro à entrega.',
                          style: TextStyle(color: muted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Agendamentos e operação anterior',
                    onPressed: legacy,
                    icon: const Icon(Icons.open_in_new, size: 18),
                  ),
                  if (tablet)
                    OutlinedButton.icon(
                      onPressed: () => nativeOperation(),
                      icon: const Icon(Icons.add_shopping_cart, size: 17),
                      label: const Text('Novo pedido'),
                    )
                  else
                    IconButton(
                      tooltip: 'Novo pedido',
                      onPressed: () => nativeOperation(),
                      icon: const Icon(Icons.add_shopping_cart),
                    ),
                ],
              ),
              if (!keyboard) const SizedBox(height: 15),
              if (!keyboard)
                LayoutBuilder(
                  builder: (c, b) {
                    final count = tablet ? 4 : 2;
                    final size = (b.maxWidth - (count - 1) * 9) / count;
                    final s = state.snapshot;
                    return Wrap(
                      spacing: 9,
                      runSpacing: 9,
                      children: [
                        _metric(
                          size,
                          'Pedidos',
                          _num(s?['period_count']),
                          Icons.shopping_bag_outlined,
                        ),
                        _metric(
                          size,
                          'Valor registrado',
                          _money(s?['placed_cents']),
                          Icons.payments_outlined,
                          accent: true,
                        ),
                        _metric(
                          size,
                          'Aguardando',
                          _num(s?['pending_count']),
                          Icons.schedule_outlined,
                          onTap: () => filterPaymentState("pending"),
                          selected: state.paymentState == "pending",
                        ),
                        _metric(
                          size,
                          'Revisar pagamento',
                          _num(s?['review_count']),
                          Icons.fact_check_outlined,
                          onTap: () => filterPaymentState("review"),
                          selected: state.paymentState == "review",
                        ),
                      ],
                    );
                  },
                ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: search,
                      decoration: const InputDecoration(
                        hintText: 'Cliente ou código',
                        prefixIcon: Icon(Icons.search),
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(
                          vertical: 12,
                          horizontal: 12,
                        ),
                      ),
                      onChanged: (v) {
                        debounce?.cancel();
                        debounce = Timer(
                          const Duration(milliseconds: 350),
                          () => state.filter(query: v.trim()),
                        );
                      },
                      onSubmitted: (v) {
                        debounce?.cancel();
                        state.filter(query: v.trim());
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  PopupMenuButton<int>(
                    tooltip: 'Período',
                    initialValue: state.days,
                    onSelected: (v) {
                      debounce?.cancel();
                      state.filter(period: v, query: search.text.trim());
                    },
                    itemBuilder: (_) => [
                      for (final d in [7, 30, 90])
                        PopupMenuItem(value: d, child: Text('$d dias')),
                    ],
                    child: _filterLabel(
                      Icons.calendar_today_outlined,
                      '${state.days} dias',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 9),
              Row(
                children: [
                  Expanded(
                    child: _drop(
                      'Situação',
                      state.status,
                      {
                        '': 'Todas',
                        ...(_status.entries
                            .where((e) => e.key != 'criado')
                            .fold(
                              <String, String>{},
                              (m, e) => m..[e.key] = e.value,
                            )),
                      },
                      (v) {
                        debounce?.cancel();
                        state.filter(state: v, query: search.text.trim());
                      },
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: _drop(
                      'Pagamento',
                      state.payment,
                      {'': 'Todos', ..._methods},
                      (v) {
                        debounce?.cancel();
                        state.filter(method: v, query: search.text.trim());
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        Expanded(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              tablet ? 24 : 14,
              0,
              tablet ? 24 : 14,
              12,
            ),
            child: tablet
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(flex: wide ? 6 : 5, child: _list(tablet)),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: wide ? 4 : 5,
                        child: _card(
                          state.selected == null
                              ? _emptyDetail()
                              : _detail(false),
                        ),
                      ),
                    ],
                  )
                : _list(false),
          ),
        ),
      ],
    );
  }

  void filterPaymentState(String value) {
    debounce?.cancel();
    state.filter(
      financial: state.paymentState == value ? "" : value,
      query: search.text.trim(),
    );
  }

  Widget _metric(
    double width,
    String label,
    String value,
    IconData icon, {
    bool accent = false,
    bool selected = false,
    VoidCallback? onTap,
  }) => Semantics(
    button: onTap != null,
    selected: selected,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(15),
      child: Container(
        width: width,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: accent
              ? _forest
              : selected
              ? _pale
              : Colors.white,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(
            color: accent
                ? _forest
                : selected
                ? emerald
                : line,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 16, color: accent ? _pale : emerald),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: accent ? _pale : muted,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.6,
                  color: accent ? Colors.white : ink,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  Widget _filterLabel(IconData icon, String label) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: line),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: emerald),
        const SizedBox(width: 6),
        Text(
          label,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
        const Icon(Icons.expand_more, size: 16),
      ],
    ),
  );
  Widget _drop(
    String label,
    String value,
    Map<String, String> values,
    ValueChanged<String> onChange,
  ) => DropdownButtonFormField<String>(
    initialValue: value,
    key: ValueKey('$label-$value'),
    isExpanded: true,
    decoration: InputDecoration(
      labelText: label,
      isDense: true,
      contentPadding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
    ),
    items: values.entries
        .map(
          (e) => DropdownMenuItem(
            value: e.key,
            child: Text(
              e.value,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ),
        )
        .toList(),
    onChanged: (v) {
      if (v != null) onChange(v);
    },
  );
  Widget _card(Widget child) => Container(
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: line),
    ),
    child: child,
  );
  Widget _list(bool tablet) {
    final items = objects(state.snapshot?['orders']),
        total = int.tryParse(str(state.snapshot?['total'])) ?? 0;
    return _card(
      Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(15, 12, 15, 12),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Pedidos recentes',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                ),
                Text(
                  '${state.snapshot == null ? '—' : total} resultados',
                  style: const TextStyle(color: muted, fontSize: 11),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: state.loading
                ? _skeleton()
                : state.error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(state.error!, textAlign: TextAlign.center),
                          TextButton(
                            onPressed: state.load,
                            child: const Text('Tentar novamente'),
                          ),
                        ],
                      ),
                    ),
                  )
                : items.isEmpty
                ? const Center(
                    child: Text(
                      'Nenhum pedido nesta consulta.',
                      style: TextStyle(color: muted),
                    ),
                  )
                : ListView.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, i) =>
                        const Divider(height: 1, color: line),
                    itemBuilder: (c, i) => _row(items[i], tablet),
                  ),
          ),
          if (total > 25 || state.page > 1)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    tooltip: 'Página anterior',
                    onPressed: state.page > 1 && !state.loading
                        ? () => state.filter(nextPage: state.page - 1)
                        : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text(
                    'Página ${state.page} de ${(total / 25).ceil().clamp(1, 10000)}',
                  ),
                  IconButton(
                    tooltip: 'Próxima página',
                    onPressed: state.page * 25 < total && !state.loading
                        ? () => state.filter(nextPage: state.page + 1)
                        : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _pill(String label, {bool warning = false}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: warning ? const Color(0xfffff0df) : _pale,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w600,
        color: warning ? const Color(0xff925713) : _forest,
      ),
    ),
  );
  Widget _row(JsonMap o, bool tablet) {
    final selected = state.selected == o['id'],
        review = o['payment_state'] == 'review';
    return Material(
      color: selected ? _pale : Colors.white,
      child: InkWell(
        onTap: () => state.select(str(o['id'])),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 37,
                height: 37,
                decoration: BoxDecoration(
                  color: const Color(0xffedf3ef),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(
                  Icons.receipt_long_outlined,
                  size: 19,
                  color: emerald,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      str(o['customer_name'], 'Cliente não identificado'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    Text(
                      '${_ref(o['id'])} · ${_channel(o['channel'])} · ${_date(o['created_at'])}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: muted, fontSize: 10),
                    ),
                    const SizedBox(height: 4),
                    _pill(
                      _status[str(o['business_status'])] ?? 'Não informado',
                      warning: review || o['payment_state'] == 'pending',
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    _money(o['total_cents']),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    _methods[str(o['payment_method'])] ?? 'Não informado',
                    style: const TextStyle(color: muted, fontSize: 10),
                  ),
                  if (review)
                    const Text(
                      'Revisar',
                      style: TextStyle(color: Color(0xff925713), fontSize: 10),
                    ),
                ],
              ),
              const SizedBox(width: 3),
              const Icon(Icons.chevron_right, size: 17, color: muted),
            ],
          ),
        ),
      ),
    );
  }

  Widget _emptyDetail() => const Center(
    child: Padding(
      padding: EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.receipt_long_outlined, size: 48, color: emerald),
          SizedBox(height: 14),
          Text(
            'Detalhes do pedido',
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          ),
          SizedBox(height: 5),
          Text(
            'Selecione um pedido para conferir\nitens, pagamento e histórico.',
            textAlign: TextAlign.center,
            style: TextStyle(color: muted),
          ),
        ],
      ),
    ),
  );
  Widget _detail(bool mobile) {
    final d = state.detail,
        o = object(d?['order']),
        items = objects(d?['items']),
        events = objects(d?['timeline']),
        ledger = object(d?['payment_records']);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Voltar aos pedidos',
                onPressed: state.closeDetail,
                icon: Icon(mobile ? Icons.arrow_back : Icons.close),
              ),
              Expanded(
                child: Text(
                  'Pedido ${_ref(state.selected)}',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Atualizar detalhe',
                onPressed: state.detailLoading
                    ? null
                    : () => state.select(state.selected!),
                icon: const Icon(Icons.refresh, size: 19),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: state.detailLoading
              ? _skeleton()
              : d == null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(state.detailError ?? 'Detalhes indisponíveis.'),
                      TextButton(
                        onPressed: () => state.select(state.selected!),
                        child: const Text('Tentar novamente'),
                      ),
                    ],
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(14),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: _forest,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            str(o['customer_name'], 'Cliente não identificado'),
                            style: const TextStyle(fontSize: 13, color: _pale),
                          ),
                          Text(
                            _money(o['total_cents']),
                            style: const TextStyle(
                              fontSize: 29,
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              letterSpacing: -.8,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 7,
                            runSpacing: 6,
                            children: [
                              _pill(
                                _status[str(o['business_status'])] ??
                                    'Não informado',
                              ),
                              _pill(_channel(o['channel'])),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 13),
                    _section('Situação e pagamento', Icons.fact_check_outlined, [
                      _kv(
                        'Pagamento',
                        _pay[str(o['payment_state'])] ?? 'Não verificado',
                      ),
                      _kv(
                        'Meio',
                        _methods[str(o['payment_method'])] ?? 'Não informado',
                      ),
                      _kv('Entrega', _human(o['delivery_status'])),
                      _kv('Registro', _date(o['created_at'])),
                      const Divider(height: 20),
                      Text(
                        d['payment_records_state'] == 'available'
                            ? 'Registros de transação desta conta: ${_num(ledger['records'])} · marcados pagos: ${_num(ledger['marked_paid_records'])}.'
                            : 'Registros de transação indisponíveis.',
                        style: const TextStyle(fontSize: 12, color: muted),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Não equivale a saldo recebido. Receita líquida e estornos ainda exigem conciliação.',
                        style: TextStyle(
                          fontSize: 11,
                          color: Color(0xff925713),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 12),
                    _section('Itens do pedido', Icons.inventory_2_outlined, [
                      if (items.isEmpty)
                        const Text(
                          'Nenhum item registrado.',
                          style: TextStyle(color: muted),
                        ),
                      for (final i in items)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      str(i['name'], 'Item'),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 12,
                                      ),
                                    ),
                                    Text(
                                      '${_num(i['quantity'])} × ${_money(i['unit_cents'])}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Text(
                                _money(i['total_cents']),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      const Divider(height: 20),
                      _kv('Subtotal', _money(o['subtotal_cents'])),
                      _kv('Desconto', _money(o['discount_cents'])),
                      _kv('Total registrado', _money(o['total_cents'])),
                    ]),
                    const SizedBox(height: 12),
                    _section('Cliente', Icons.person_outline, [
                      _kv('Nome', str(o['customer_name'], 'Não informado')),
                      _kv(
                        'Telefone registrado',
                        str(o['customer_phone'], 'Não informado'),
                      ),
                      _kv('E-mail', str(o['customer_email'], 'Não informado')),
                      if (state.access?.modules['whatsapp'] == true) ...[
                        const Divider(height: 20),
                        const Text(
                          'Atendimento por número registrado',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 12,
                          ),
                        ),
                        if (d['conversations_state'] != 'available')
                          const Text(
                            'Correspondência indisponível ou número não verificado.',
                            style: TextStyle(fontSize: 11, color: muted),
                          ),
                        if (d['conversations_state'] == 'available' &&
                            objects(d['conversations']).isEmpty)
                          const Text(
                            'Nenhuma conversa correspondente nesta organização.',
                            style: TextStyle(fontSize: 11, color: muted),
                          ),
                        for (final c in objects(d['conversations']))
                          TextButton.icon(
                            onPressed: () => conversation(c),
                            icon: const Icon(
                              Icons.chat_bubble_outline,
                              size: 16,
                            ),
                            label: Text(
                              'Abrir conversa · ${str(c['instance_name'], 'WhatsApp')}',
                              maxLines: 2,
                            ),
                          ),
                      ],
                    ]),
                    const SizedBox(height: 12),
                    _section('Histórico recente', Icons.history, [
                      if (events.isEmpty)
                        const Text(
                          'Nenhum evento registrado.',
                          style: TextStyle(color: muted),
                        ),
                      for (final e in events)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(
                                Icons.circle,
                                size: 10,
                                color: emerald,
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _status[str(e['status'])] ??
                                          _human(e['status']),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 12,
                                      ),
                                    ),
                                    Text(
                                      _date(e['timestamp']),
                                      style: const TextStyle(
                                        color: muted,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                    ]),
                    const SizedBox(height: 12),
                    if (state.access?.canChat == true)
                      OutlinedButton.icon(
                        onPressed: () => analyze(o),
                        icon: const Icon(Icons.auto_awesome, size: 18),
                        label: const Text('Preparar análise no assistente'),
                      ),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: () => nativeOperation(str(o['id'])),
                      icon: const Icon(Icons.task_alt, size: 18),
                      label: const Text('Acompanhar operação nativa'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: legacy,
                      icon: const Icon(Icons.open_in_new, size: 18),
                      label: const Text('Gerenciar no sistema atual'),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Pedidos legados e agendamentos permanecem no web. O novo PDV é habilitado por organização após homologação.',
                      style: TextStyle(fontSize: 11, color: muted),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _kv(String k, String v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(k, style: const TextStyle(fontSize: 11, color: muted)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            v,
            textAlign: TextAlign.end,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );
  Widget _section(String title, IconData icon, List<Widget> children) =>
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 17, color: emerald),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 9),
            ...children,
          ],
        ),
      );
}
