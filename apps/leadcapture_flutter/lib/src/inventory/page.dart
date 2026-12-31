import 'dart:async';
import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../landing.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import '../orders/operations.dart';
import '../orders/operations_page.dart';
import 'api.dart';
import 'controller.dart';

const _paper = Color(0xfff4f7f5),
    _forest = Color(0xff174b39),
    _pale = Color(0xffe4f2e9),
    _amber = Color(0xfffff1db),
    _red = Color(0xffa64638);
const _statuses = {
  'normal': 'Normal',
  'low': 'Estoque baixo',
  'empty': 'Sem saldo',
  'review': 'Conferir',
  'untracked': 'Sem controle',
  'specialized': 'Especializado',
  'legacy': 'Legado',
};
const _movements = {
  'entrada': 'Entrada',
  'saida': 'Saída',
  'ajuste': 'Contagem / ajuste',
  'reserva': 'Reserva',
  'liberacao': 'Liberação',
  'expedicao': 'Expedição',
};
const _stages = {
  'paid_manual': 'Recebimento registrado',
  'paid_gateway_test': 'Pagamento de teste confirmado',
  'preparing': 'Em separação',
  'ready': 'Pronto para envio',
  'in_transit': 'Em rota',
  'delivered': 'Entregue',
};
String numText(dynamic x) => x == null ? '—' : str(x);
String dateText(dynamic x) {
  final d = DateTime.tryParse(str(x))?.toLocal();
  return d == null
      ? '—'
      : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')} · ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

String reference(dynamic x) {
  final s = str(x);
  return s.length > 8
      ? '#${s.substring(0, 8).toUpperCase()}'
      : '#${s.toUpperCase()}';
}

bool consistent(JsonMap p) => ['normal', 'low', 'empty'].contains(p['status']);
Color statusColor(String x) => switch (x) {
  'normal' => _forest,
  'low' || 'review' || 'specialized' || 'legacy' => const Color(0xff855b24),
  'empty' => _red,
  _ => muted,
};
Color statusBg(String x) => switch (x) {
  'normal' => _pale,
  'low' || 'review' || 'specialized' || 'legacy' => _amber,
  'empty' => const Color(0xffffe9e4),
  _ => const Color(0xffefefed),
};

class InventoryPage extends StatefulWidget {
  const InventoryPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.backend,
    required this.onLogout,
    this.marker = const InventoryMarker(),
    this.orderBackend,
  });
  final Session session;
  final WorkspaceBackend workspace;
  final InventoryBackend backend;
  final Future<void> Function() onLogout;
  final OrderOperationMarker marker;
  final OrderOpsBackend? orderBackend;
  @override
  State<InventoryPage> createState() => _InventoryPageState();
}

class _InventoryPageState extends State<InventoryPage> {
  late final InventoryController c;
  final search = TextEditingController();
  Timer? debounce;
  @override
  void initState() {
    super.initState();
    c = InventoryController(
      widget.session,
      widget.workspace,
      widget.backend,
      widget.marker,
    );
    c.initialize();
  }

  @override
  void dispose() {
    debounce?.cancel();
    search.dispose();
    c.dispose();
    super.dispose();
  }

  void path(String route) => openDesktopDestination(
    context,
    path: route,
    currentPath: '/estoque',
    session: widget.session,
    access: c.access,
    enabled: c.ready && !c.busy,
  );
  Future<void> organization() async {
    if (c.busy) return;
    final b = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Organização')),
            for (final b in c.brands)
              ListTile(
                title: Text(b.name),
                leading: const Icon(Icons.business_outlined),
                trailing: b.id == c.brand?.id
                    ? const Icon(Icons.check, color: emerald)
                    : null,
                enabled: b.available,
                onTap: b.available ? () => Navigator.pop(ctx, b) : null,
              ),
          ],
        ),
      ),
    );
    if (mounted && b != null && b.id != c.brand?.id) {
      debounce?.cancel();
      search.clear();
      await c.initialize(b);
    }
  }

  Future<void> legacy() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Abrir gestor web?'),
        content: const Text(
          'Registros legados, variantes e divergências dependem de conferência especializada. Nenhum saldo será reconciliado automaticamente.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Abrir web'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) await openExisting(context, '/estoque/app');
  }

  Future<void> retire() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Encerrar tentativa?'),
        content: const Text(
          'Se o movimento já foi registrado, o recibo será recuperado. Caso contrário, a tentativa será bloqueada sem alterar o saldo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Encerrar'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) await c.recover(retire: true);
  }

  Future<void> movement() async {
    if (!c.canWrite) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => MovementEditor(controller: c),
    );
  }

  Future<void> openOrder(JsonMap row) async {
    final b = c.brand;
    if (b == null ||
        c.expeditions?['operations_enabled'] != true ||
        !objects(
          c.expeditions?['items'],
        ).any((x) => x['order_id'] == row['order_id'])) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => OrderOperationsPage(
          session: widget.session,
          brand: b.id,
          brandName: b.name,
          backend: widget.orderBackend ?? HttpOrderOpsBackend(),
          orderId: str(row['order_id']),
        ),
      ),
    );
    if (mounted && c.brand?.id == b.id) await c.loadSection(2);
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (ctx, _) {
      final compact = MediaQuery.sizeOf(ctx).width < 720;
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

                    Expanded(
                      flex: compact ? 3 : 1,
                      child: TextButton.icon(
                        onPressed: c.busy ? null : organization,
                        icon: const Icon(Icons.business_outlined, size: 17),
                        label: Text(
                          c.brand?.name ?? 'Organização',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Atualizar estoque',
                      onPressed: c.busy || c.loading || c.sectionLoading
                          ? null
                          : () => c.ready ? c.refresh() : c.initialize(),
                      icon: const Icon(Icons.refresh),
                    ),
                    if (!compact)
                      IconButton(
                        tooltip: 'Sair',
                        onPressed: c.busy ? null : widget.onLogout,
                        icon: const Icon(Icons.logout),
                      ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: DesktopMenuFrame(
                  currentPath: '/estoque',
                  access: c.access,
                  enabled: c.ready && !c.busy,
                  onPath: path,
                  child: c.initializing
                      ? _skeleton()
                      : !c.ready
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.inventory_outlined,
                                  size: 48,
                                  color: muted,
                                ),
                                Text(
                                  c.error ??
                                      'Estoque indisponível nesta organização.',
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 16),
                                FilledButton(
                                  onPressed: c.expired
                                      ? widget.onLogout
                                      : organization,
                                  child: Text(
                                    c.expired
                                        ? 'Entrar novamente'
                                        : 'Escolher organização',
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : LayoutBuilder(builder: (ctx, b) => _body(b.maxWidth)),
                ),
              ),
              if (compact &&
                  c.ready &&
                  c.selected == null &&
                  MediaQuery.viewInsetsOf(ctx).bottom == 0)
                Container(
                  color: Colors.white,
                  child: Row(
                    children: [
                      _nav('Assistente', Icons.auto_awesome, '/assistente'),
                      _nav('Produtos', Icons.inventory_2_outlined, '/produtos'),
                      _nav('Estoque', Icons.inventory_outlined, '/estoque'),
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
  Widget _nav(String l, IconData i, String route) => Expanded(
    child: InkWell(
      onTap: () => path(route),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(i, color: route == '/estoque' ? emerald : muted),
            Text(
              l,
              style: TextStyle(
                fontSize: 10,
                color: route == '/estoque' ? emerald : muted,
              ),
            ),
          ],
        ),
      ),
    ),
  );
  Widget _skeleton() => ListView(
    padding: const EdgeInsets.all(18),
    children: [
      for (int i = 0; i < 6; i++)
        Container(
          height: i == 0 ? 76 : 68,
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
          ),
        ),
    ],
  );
  Widget _body(double width) {
    final split = width >= 690;
    if (!split && c.selected != null && c.tab == 0) return _detail();
    return Padding(
      padding: EdgeInsets.all(split ? 24 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'OPERAÇÃO  /  INVENTÁRIO',
                      style: TextStyle(
                        color: emerald,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.4,
                      ),
                    ),
                    Text(
                      'Estoque',
                      style: TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -1.1,
                      ),
                    ),
                  ],
                ),
              ),
              if (split)
                OutlinedButton.icon(
                  key: const Key('stock-access-native'),
                  onPressed: () => path('/estoque/acessos'),
                  icon: const Icon(
                    Icons.admin_panel_settings_outlined,
                    size: 18,
                  ),
                  label: const Text('Acessos'),
                )
              else
                IconButton(
                  key: const Key('stock-access-native'),
                  tooltip: 'Gerenciar acessos de estoque',
                  onPressed: () => path('/estoque/acessos'),
                  icon: const Icon(Icons.admin_panel_settings_outlined),
                ),
              const SizedBox(width: 7),
              OutlinedButton.icon(
                onPressed: () => path('/produtos'),
                icon: const Icon(Icons.inventory_2_outlined, size: 18),
                label: Text(split ? 'Catálogo de produtos' : 'Produtos'),
              ),
            ],
          ),
          if (split)
            const Text(
              'Saldo, reservas e expedição em uma operação integrada.',
              style: TextStyle(color: muted, fontSize: 13),
            ),
          const SizedBox(height: 15),
          if (c.pending != null || c.notice != null) _notice(),
          _tabs(),
          const SizedBox(height: 14),
          if (c.tab == 0) ...[
            if (c.snapshot != null) _metrics(split),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: search,
                    maxLength: 100,
                    decoration: InputDecoration(
                      counterText: '',
                      prefixIcon: const Icon(Icons.search),
                      hintText: split
                          ? 'Buscar produto ou código'
                          : 'Buscar produto',
                      suffixIcon: search.text.isEmpty
                          ? null
                          : IconButton(
                              onPressed: () {
                                debounce?.cancel();
                                search.clear();
                                c.filter(query: '');
                              },
                              icon: const Icon(Icons.close),
                            ),
                    ),
                    onChanged: (v) {
                      debounce?.cancel();
                      debounce = Timer(
                        const Duration(milliseconds: 300),
                        () => c.filter(query: v),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  tooltip: 'Filtrar situação do estoque',
                  onPressed: c.loading ? null : _filter,
                  icon: Badge(
                    isLabelVisible: c.status.isNotEmpty,
                    child: const Icon(Icons.tune),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 9),
            if (c.status.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: InputChip(
                  label: Text(_statuses[c.status] ?? c.status),
                  onDeleted: () => c.filter(state: ''),
                ),
              ),
            Expanded(
              child: split
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          flex: width > 1050 ? 7 : 6,
                          child: _stockList(width > 1050),
                        ),
                        const SizedBox(width: 14),
                        Expanded(flex: 5, child: _detail()),
                      ],
                    )
                  : _stockList(false),
            ),
          ] else if (c.tab == 1) ...[
            const Text(
              'Histórico do inventário',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),
            const Text(
              'Registro de movimentos de saldo físico e reservas. A projeção de venda não é somada novamente.',
              style: TextStyle(color: muted, fontSize: 12),
            ),
            const SizedBox(height: 10),
            Expanded(child: _history()),
          ] else ...[
            const Text(
              'Fila de expedição',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),
            const Text(
              'Pedidos do piloto nativo. Separe, registre a saída e confirme a entrega sem baixar o estoque uma segunda vez.',
              style: TextStyle(color: muted, fontSize: 12),
            ),
            const SizedBox(height: 10),
            Expanded(child: _expeditions(split)),
          ],
        ],
      ),
    );
  }

  Widget _tabs() => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: line),
    ),
    child: Row(
      children: [
        for (final (i, l, icon) in [
          (0, 'Saldo', Icons.inventory_outlined),
          (1, 'Histórico', Icons.swap_vert_rounded),
          (2, 'Expedição', Icons.local_shipping_outlined),
        ])
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => c.switchTab(i),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  color: c.tab == i ? _pale : Colors.white,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 18, color: c.tab == i ? _forest : muted),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        l,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: c.tab == i
                              ? FontWeight.w800
                              : FontWeight.w600,
                          fontSize: 12,
                          color: c.tab == i ? _forest : muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );
  Widget _notice() => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: c.pending == null ? _pale : _amber,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(c.notice ?? 'Movimentação aguardando confirmação.'),
        if (c.pending != null)
          Wrap(
            spacing: 10,
            children: [
              TextButton(
                onPressed: c.busy ? null : () => c.recover(),
                child: const Text('Verificar recibo'),
              ),
              TextButton(
                onPressed: c.busy ? null : retire,
                child: const Text('Encerrar tentativa'),
              ),
            ],
          ),
      ],
    ),
  );
  Widget _metrics(bool split) {
    final s = c.snapshot!;
    final values = [
      (
        split ? 'Físico registrado' : 'Físico',
        s['current'],
        Icons.inventory_2_outlined,
      ),
      ('Reservado', s['reserved'], Icons.lock_clock_outlined),
      ('Disponível', s['available'], Icons.check_circle_outline),
      (
        split ? 'Requer conferência' : 'Conferir',
        s['review'],
        Icons.warning_amber_rounded,
      ),
    ];
    return LayoutBuilder(
      builder: (ctx, b) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (l, v, i) in values)
                SizedBox(
                  width: (b.maxWidth - 24) / 4,
                  child: split ? _metric(l, v, i) : _metricCompact(l, v, i),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${numText(s['reconciled'])} itens conciliados · ${numText(s['alerts'])} alertas · ${numText(s['untracked'])} sem controle',
            style: const TextStyle(color: muted, fontSize: 11),
          ),
          Text(
            split
                ? 'Totais apenas de saldos consistentes; não são contagem física verificada.'
                : 'Saldos registrados e conciliados, não contagem física.',
            style: const TextStyle(color: muted, fontSize: 10),
          ),
        ],
      ),
    );
  }

  Widget _metricCompact(String title, dynamic value, IconData icon) =>
      Container(
        padding: const EdgeInsets.fromLTRB(8, 8, 5, 8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: const Color(0xffe2e9e3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: _forest, size: 17),
            Text(
              numText(value),
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 21,
                height: 1.15,
              ),
            ),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: muted, fontSize: 10),
            ),
          ],
        ),
      );
  Widget _metric(String title, dynamic value, IconData icon) => Container(
    padding: const EdgeInsets.fromLTRB(11, 9, 9, 9),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(13),
      border: Border.all(color: const Color(0xffe2e9e3)),
    ),
    child: Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: _pale,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(icon, color: _forest, size: 17),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                numText(value),
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  height: 1.15,
                ),
              ),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 10, color: muted),
              ),
            ],
          ),
        ),
      ],
    ),
  );
  Future<void> _filter() async {
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
              title: Text(
                'Situação do estoque',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            for (final entry in {'': 'Todos', ..._statuses}.entries)
              ListTile(
                title: Text(entry.value),
                trailing: c.status == entry.key
                    ? const Icon(Icons.check, color: emerald)
                    : null,
                onTap: () => Navigator.pop(ctx, entry.key),
              ),
          ],
        ),
      ),
    );
    if (v != null && mounted) await c.filter(state: v);
  }

  Widget _stockList(bool wide) {
    if (c.loading && c.snapshot == null) return _skeleton();
    if (c.error != null) return _error(c.error!, c.load);
    final rows = objects(c.snapshot?['items']),
        total = int.tryParse(str(c.snapshot?['total'])) ?? 0;
    if (rows.isEmpty) {
      return _empty(
        'Nenhum registro encontrado',
        'Altere a busca ou o filtro.',
        Icons.inventory_outlined,
      );
    }
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '$total registros',
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  color: muted,
                ),
              ),
            ),
            if (c.loading)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (wide)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                const Expanded(
                  flex: 5,
                  child: Text(
                    'Produto',
                    style: TextStyle(fontSize: 11, color: muted),
                  ),
                ),
                for (final h in ['Físico', 'Reserva', 'Livre'])
                  Expanded(
                    flex: 2,
                    child: Text(
                      h,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 11, color: muted),
                    ),
                  ),
                const SizedBox(width: 86),
              ],
            ),
          ),
        Expanded(
          child: ListView.separated(
            itemCount: rows.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (ctx, i) => _stockCard(rows[i], wide),
          ),
        ),
        _pager(
          c.page,
          total,
          24,
          () => c.filter(next: c.page - 1),
          () => c.filter(next: c.page + 1),
        ),
      ],
    );
  }

  Widget _stockCard(JsonMap p, bool wide) {
    final state = str(p['status']), ok = consistent(p);
    final name = Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: _pale,
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Icon(
            Icons.inventory_2_outlined,
            color: _forest,
            size: 21,
          ),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                str(p['name']),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                  height: 1.2,
                ),
              ),
              Text(
                p['active'] == true
                    ? str(p['unit'], 'unidade')
                    : 'Inativo / rascunho',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: muted, fontSize: 10),
              ),
            ],
          ),
        ),
      ],
    );
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: c.busy ? null : () => c.select(str(p['id'])),
        child: Container(
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.selected == p['id'] ? emerald : line),
          ),
          child: wide
              ? Row(
                  children: [
                    Expanded(flex: 5, child: name),
                    for (final k in [
                      'stock_current',
                      'stock_reserved',
                      'stock_available',
                    ])
                      Expanded(
                        flex: 2,
                        child: Text(
                          ok ? numText(p[k]) : '—',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: k == 'stock_available' ? _forest : ink,
                          ),
                        ),
                      ),
                    SizedBox(
                      width: 86,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: _badge(state),
                      ),
                    ),
                  ],
                )
              : Column(
                  children: [
                    Row(
                      children: [
                        Expanded(child: name),
                        _badge(state),
                        const Icon(Icons.chevron_right, color: muted, size: 17),
                      ],
                    ),
                    const SizedBox(height: 9),
                    if (ok)
                      Row(
                        children: [
                          _smallBalance('Físico', p['stock_current']),
                          _smallBalance('Reserva', p['stock_reserved']),
                          _smallBalance(
                            'Disponível',
                            p['stock_available'],
                            strong: true,
                          ),
                        ],
                      )
                    else
                      Row(
                        children: [
                          Icon(
                            Icons.info_outline,
                            size: 14,
                            color: statusColor(state),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              state == 'untracked'
                                  ? 'Quantidade não rastreada'
                                  : state == 'specialized'
                                  ? 'Oferta com controle especializado'
                                  : state == 'legacy'
                                  ? 'Registro legado · conferir vínculo'
                                  : 'Dados divergentes · confira a ficha',
                              style: TextStyle(
                                color: statusColor(state),
                                fontSize: 11,
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _smallBalance(String label, dynamic x, {bool strong = false}) =>
      Expanded(
        child: Container(
          margin: EdgeInsets.only(right: strong ? 0 : 6),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: strong ? _pale : _paper,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                numText(x),
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 17,
                  color: strong ? _forest : ink,
                ),
              ),
              Text(label, style: const TextStyle(fontSize: 10, color: muted)),
            ],
          ),
        ),
      );
  Widget _badge(String state) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
    decoration: BoxDecoration(
      color: statusBg(state),
      borderRadius: BorderRadius.circular(18),
    ),
    child: Text(
      _statuses[state] ?? state,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w700,
        color: statusColor(state),
      ),
    ),
  );
  Widget _detail() {
    if (c.selected == null) {
      return Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(17),
        ),
        child: _empty(
          'Selecione um produto',
          'Veja saldo, reservas, fontes e histórico sem sair do contexto.',
          Icons.inventory_outlined,
        ),
      );
    }
    if (c.detailLoading) return _skeleton();
    if (c.detailError != null) {
      return _error(
        c.detailError!,
        () => c.select(c.selected!, recovered: true),
      );
    }
    final d = c.detail, p = object(d?['product']);
    if (d == null) return _skeleton();
    final state = str(p['status']),
        ok = consistent(p),
        rs = objects(d['reservations']),
        moves = objects(d['movements']);
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(17),
      ),
      child: ListView(
        key: ValueKey(
          'stock-detail-${c.selected}-${c.receipt?['operation_id'] ?? ""}',
        ),
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              IconButton(
                tooltip: 'Voltar ao estoque',
                onPressed: c.busy ? null : c.closeDetail,
                icon: const Icon(Icons.arrow_back),
              ),
              const Expanded(
                child: Text(
                  'Ficha de estoque',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              _badge(state),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            str(p['name']),
            style: const TextStyle(
              fontSize: 23,
              fontWeight: FontWeight.w800,
              height: 1.12,
            ),
          ),
          Text(
            '${str(p['unit'], 'unidade')} · ${p['active'] == true ? 'Ativo' : 'Inativo / rascunho'}',
            style: const TextStyle(color: muted, fontSize: 12),
          ),
          const SizedBox(height: 14),
          if (c.pending != null || c.notice != null) _notice(),
          _panel('Saldo conciliado', [
            if (ok)
              Row(
                children: [
                  _smallBalance('Físico', p['stock_current']),
                  _smallBalance('Reserva', p['stock_reserved']),
                  _smallBalance(
                    'Disponível',
                    p['stock_available'],
                    strong: true,
                  ),
                ],
              )
            else
              Text(
                'Disponibilidade não confirmada. Não use estes números para autorizar uma venda.',
                style: TextStyle(
                  color: statusColor(state),
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
            const SizedBox(height: 8),
            _kv('Alerta mínimo', numText(p['stock_min'])),
            _kv('Projeção catálogo / PDV', numText(p['catalog_available'])),
            const Text(
              'Disponível = saldo físico registrado − reservas ativas. A vitrine exige publicação e verificação próprias.',
              style: TextStyle(fontSize: 11, color: muted),
            ),
          ]),
          if (d['editable'] == true)
            FilledButton.icon(
              onPressed: c.canWrite ? movement : null,
              icon: const Icon(Icons.swap_vert),
              label: const Text('Registrar movimento'),
            )
          else
            OutlinedButton.icon(
              onPressed: legacy,
              icon: const Icon(Icons.fact_check_outlined),
              label: const Text('Conferir gestão no web'),
            ),
          const SizedBox(height: 12),
          _panel('Conferência das fontes', [
            _kv('Saldo registrado no IMS', numText(p['stock_current'])),
            _kv('Reservas registradas no IMS', numText(p['stock_reserved'])),
            _kv('Soma das reservas ativas', numText(p['reserved_sum'])),
            _kv('Projeção disponível no IMS', numText(p['stock_available'])),
            _kv('Catálogo / PDV', numText(p['catalog_available'])),
            _kv(
              'Espelho comercial',
              p['mirror_count'] == 0
                  ? 'Não vinculado'
                  : numText(p['mirror_available']),
            ),
            const SizedBox(height: 5),
            Text(
              ok
                  ? 'Fontes consistentes neste registro.'
                  : 'Apenas conferência: nenhum ajuste automático foi executado.',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: ok ? emerald : statusColor(state),
              ),
            ),
          ]),
          _panel('Reservas ativas (${numText(p['reservation_count'])})', [
            if (rs.isEmpty)
              const Text(
                'Nenhuma reserva ativa registrada.',
                style: TextStyle(color: muted, fontSize: 12),
              ),
            for (final r in rs)
              _kv(
                'Pedido ${reference(r['order_id'])}',
                '${numText(r['quantity'])} · ${r['status_pedido'] == null ? 'Vínculo não verificado' : 'Reservado'}',
              ),
            if (rs.length >= 100)
              const Text(
                'Até 100 reservas nesta ficha.',
                style: TextStyle(color: muted, fontSize: 11),
              ),
          ]),
          _panel('Movimentações recentes', [
            if (moves.isEmpty)
              const Text(
                'Nenhum movimento registrado.',
                style: TextStyle(color: muted),
              ),
            for (final m in moves.take(6)) _moveRow(m, small: true),
            TextButton(
              onPressed: () => c.switchTab(1),
              child: const Text('Abrir histórico geral'),
            ),
          ]),
          OutlinedButton.icon(
            onPressed: () => path('/tirar-pedido'),
            icon: const Icon(Icons.add_shopping_cart),
            label: const Text('Abrir PDV'),
          ),
        ],
      ),
    );
  }

  Widget _panel(String title, List<Widget> children) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(
      border: Border.all(color: line),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
        ),
        const SizedBox(height: 9),
        ...children,
      ],
    ),
  );
  Widget _kv(String k, String v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 3,
          child: Text(k, style: const TextStyle(color: muted, fontSize: 12)),
        ),
        Expanded(
          flex: 2,
          child: Text(
            v,
            textAlign: TextAlign.right,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
          ),
        ),
      ],
    ),
  );
  Widget _history() {
    if (c.sectionLoading && c.history == null) return _skeleton();
    if (c.sectionError != null) {
      return _error(c.sectionError!, () => c.loadSection(1));
    }
    final rows = objects(c.history?['items']),
        total = int.tryParse(str(c.history?['total'])) ?? 0;
    if (rows.isEmpty) {
      return _empty(
        'Nenhum movimento registrado',
        'As entradas, saídas e reservas aparecerão aqui.',
        Icons.history,
      );
    }
    return Column(
      children: [
        Expanded(
          child: ListView.separated(
            itemCount: rows.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (ctx, i) => Container(
              padding: const EdgeInsets.all(13),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: line),
              ),
              child: _moveRow(rows[i]),
            ),
          ),
        ),
        _pager(
          c.historyPage,
          total,
          30,
          () => c.loadSection(1, next: c.historyPage - 1),
          () => c.loadSection(1, next: c.historyPage + 1),
        ),
      ],
    );
  }

  Widget _moveRow(JsonMap m, {bool small = false}) {
    final type = str(m['type']),
        before = int.tryParse(str(m['stock_before'])),
        after = int.tryParse(str(m['stock_after'])),
        delta = before != null && after != null ? after - before : null;
    final icon = switch (type) {
      'entrada' => Icons.south_west,
      'saida' => Icons.north_east,
      'reserva' => Icons.lock_outline,
      'liberacao' => Icons.lock_open,
      'expedicao' => Icons.local_shipping_outlined,
      _ => Icons.fact_check_outlined,
    };
    return Padding(
      padding: EdgeInsets.symmetric(vertical: small ? 7 : 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: small ? 30 : 40,
            height: small ? 30 : 40,
            decoration: BoxDecoration(
              color: _pale,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: _forest, size: small ? 16 : 21),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  small
                      ? (_movements[type] ?? type)
                      : str(m['product_name'], 'Produto'),
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
                Text(
                  '${_movements[type] ?? type} · ${dateText(m['created_at'])}',
                  style: const TextStyle(color: muted, fontSize: 11),
                ),
                if (str(m['reason']).isNotEmpty && !small)
                  Text(
                    str(m['reason']),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: muted, fontSize: 11),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                type == 'reserva' || type == 'liberacao'
                    ? ' ${numText(m['quantity'])} un.'
                    : delta == null
                    ? '—'
                    : '${delta > 0 ? '+' : ''}$delta un.',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: (delta ?? 0) < 0 ? _red : _forest,
                  fontSize: 13,
                ),
              ),
              Text(
                '${numText(m['stock_before'])} → ${numText(m['stock_after'])}',
                style: const TextStyle(fontSize: 10, color: muted),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _expeditions(bool split) {
    if (c.sectionLoading && c.expeditions == null) return _skeleton();
    if (c.sectionError != null) {
      return _error(c.sectionError!, () => c.loadSection(2));
    }
    final d = c.expeditions ?? {},
        rows = objects(d['items']),
        total = int.tryParse(str(d['total'])) ?? 0;
    if (d['available'] != true) {
      return _empty(
        'Fila nativa ainda indisponível',
        'Operações legadas continuam em Pedidos.',
        Icons.local_shipping_outlined,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final (k, l, i) in [
              ('preparing', 'Separação', Icons.inventory_outlined),
              ('ready', 'Prontos', Icons.check_box_outlined),
              ('in_transit', 'Em rota', Icons.local_shipping_outlined),
              ('delivered', 'Entregues', Icons.check_circle_outline),
            ])
              Expanded(
                child: Container(
                  margin: EdgeInsets.only(right: k == 'delivered' ? 0 : 7),
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(i, color: emerald, size: 17),
                      Text(
                        numText(d[k]),
                        style: const TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        l,
                        style: const TextStyle(fontSize: 10, color: muted),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: rows.isEmpty
              ? _empty(
                  'Nenhum pedido na fila',
                  'Quando um recebimento for registrado no PDV, o pedido aparecerá aqui.',
                  Icons.local_shipping_outlined,
                )
              : ListView(
                  children: [
                    for (final (keys, title) in [
                      (['ready'], 'Pronto para envio'),
                      (
                        ['paid_manual', 'paid_gateway_test', 'preparing'],
                        'Separação',
                      ),
                      (['in_transit'], 'Em rota'),
                      (['delivered'], 'Entregues'),
                    ])
                      if (rows.any((x) => keys.contains(x['stage']))) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            title,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: _forest,
                            ),
                          ),
                        ),
                        for (final r in rows.where(
                          (x) => keys.contains(x['stage']),
                        ))
                          Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(13),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(13),
                              border: Border.all(color: line),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 42,
                                  height: 42,
                                  decoration: BoxDecoration(
                                    color: _pale,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: const Icon(
                                    Icons.local_shipping_outlined,
                                    color: _forest,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Pedido ${reference(r['order_id'])}',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 13,
                                        ),
                                      ),
                                      Text(
                                        '${numText(r['items_count'])} itens · ${numText(r['total_units'])} unidades',
                                        style: const TextStyle(
                                          color: muted,
                                          fontSize: 11,
                                        ),
                                      ),
                                      Text(
                                        _stages[str(r['stage'])] ??
                                            str(r['stage']),
                                        style: const TextStyle(
                                          color: emerald,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                TextButton(
                                  onPressed: d['operations_enabled'] == true
                                      ? () => openOrder(r)
                                      : null,
                                  child: Text(split ? 'Acompanhar' : 'Abrir'),
                                ),
                              ],
                            ),
                          ),
                      ],
                  ],
                ),
        ),
        if (total > 0)
          _pager(
            c.expeditionPage,
            total,
            30,
            () => c.loadSection(2, next: c.expeditionPage - 1),
            () => c.loadSection(2, next: c.expeditionPage + 1),
          ),
        OutlinedButton(
          onPressed: () => path('/pedidos'),
          child: const Text('Ver todos os pedidos'),
        ),
      ],
    );
  }

  Widget _pager(
    int page,
    int total,
    int size,
    VoidCallback prev,
    VoidCallback next,
  ) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      IconButton(
        tooltip: 'Página anterior',
        onPressed: page > 1 ? prev : null,
        icon: const Icon(Icons.chevron_left),
      ),
      Text('Página $page de ${(total / size).ceil()}'),
      IconButton(
        tooltip: 'Próxima página',
        onPressed: page * size < total ? next : null,
        icon: const Icon(Icons.chevron_right),
      ),
    ],
  );
  Widget _empty(String title, String sub, IconData icon) => Center(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 46, color: muted),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          Text(
            sub,
            textAlign: TextAlign.center,
            style: const TextStyle(color: muted, fontSize: 12),
          ),
        ],
      ),
    ),
  );
  Widget _error(String text, Future<void> Function() retry) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(text, textAlign: TextAlign.center),
        TextButton(onPressed: retry, child: const Text('Tentar novamente')),
      ],
    ),
  );
}

class MovementEditor extends StatefulWidget {
  const MovementEditor({super.key, required this.controller});
  final InventoryController controller;
  @override
  State<MovementEditor> createState() => _MovementEditorState();
}

class _MovementEditorState extends State<MovementEditor> {
  final quantity = TextEditingController(), reason = TextEditingController();
  String action = 'entry';
  JsonMap? q, m;
  String? error;
  InventoryController get c => widget.controller;
  @override
  void dispose() {
    quantity.dispose();
    reason.dispose();
    super.dispose();
  }

  Future<void> review() async {
    final n = int.tryParse(quantity.text.trim());
    if (n == null ||
        n < 0 ||
        n > 1000000 ||
        (action != 'count' && n == 0) ||
        reason.text.trim().isEmpty) {
      setState(() => error = 'Informe quantidade inteira e motivo.');
      return;
    }
    final req = {'action': action, 'quantity': n, 'reason': reason.text.trim()};
    setState(() => error = null);
    final r = await c.review(req);
    if (!mounted) return;
    setState(() {
      if (r == null) {
        error = c.notice ?? 'Não foi possível revisar o movimento.';
      } else {
        q = r;
        m = req;
      }
    });
  }

  Future<void> apply() async {
    if (q == null || m == null) return;
    await c.apply(m!, q!);
    if (!mounted) return;
    if (c.receipt?['state'] == 'confirmed') {
      Navigator.pop(context);
      return;
    }
    setState(() => error = c.notice ?? 'Não foi possível confirmar.');
  }

  Future<void> recover(bool retire) async {
    if (retire) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Encerrar tentativa?'),
          content: const Text(
            'O recibo existente será recuperado; caso contrário, a tentativa será bloqueada.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Voltar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Encerrar'),
            ),
          ],
        ),
      );
      if (yes != true || !mounted) return;
    }
    await c.recover(retire: retire);
    if (!mounted) return;
    if (c.receipt?['state'] == 'confirmed') {
      Navigator.pop(context);
      return;
    }
    setState(() {
      error = c.notice;
      if (c.pending == null) {
        q = null;
        m = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (ctx, _) {
      final p = object(c.detail?['product']);
      return PopScope(
        canPop: !c.busy,
        child: Dialog(
          insetPadding: const EdgeInsets.all(15),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 550),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          q == null
                              ? 'Registrar movimento'
                              : 'Revisar movimentação',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 22,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Fechar',
                        onPressed: c.busy ? null : () => Navigator.pop(ctx),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  Text(str(p['name']), style: const TextStyle(color: muted)),
                  const SizedBox(height: 16),
                  if (q == null) ...[
                    Row(
                      children: [
                        for (final (k, l) in [
                          ('entry', 'Entrada'),
                          ('exit', 'Saída'),
                          ('count', 'Contagem'),
                        ])
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(right: 5),
                              child: ChoiceChip(
                                label: Text(l),
                                selected: action == k,
                                selectedColor: _pale,
                                onSelected: c.busy || c.pending != null
                                    ? null
                                    : (_) => setState(() => action = k),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      action == 'count'
                          ? 'Informe o saldo físico contado. Reservas ativas não serão removidas.'
                          : 'Informe unidades do movimento. O saldo reservado permanece protegido.',
                      style: const TextStyle(color: muted, fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('stock-quantity'),
                      controller: quantity,
                      enabled: !c.busy && c.pending == null,
                      keyboardType: TextInputType.number,
                      maxLength: 7,
                      decoration: InputDecoration(
                        labelText: action == 'count'
                            ? 'Saldo físico contado'
                            : 'Quantidade',
                        counterText: '',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('stock-reason'),
                      controller: reason,
                      enabled: !c.busy && c.pending == null,
                      maxLength: 180,
                      minLines: 2,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Motivo do movimento',
                        alignLabelWithHint: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                  ] else ...[
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: _pale,
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Conferência de saldo',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 8),
                          for (final (k, l) in [
                            ('current', 'Físico'),
                            ('reserved', 'Reservas'),
                            ('available', 'Disponível'),
                          ])
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              child: Row(
                                children: [
                                  Expanded(child: Text(l)),
                                  Text(
                                    '${numText(object(q!['before'])[k])} → ${numText(object(q!['after'])[k])}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w800,
                                      color: _forest,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          const Divider(),
                          Text('Motivo: ${str(q!['reason'])}'),
                          const Text(
                            'A disponibilidade do catálogo é atualizada na mesma operação. Nenhuma mensagem ou cobrança será enviada.',
                            style: TextStyle(fontSize: 11, color: muted),
                          ),
                        ],
                      ),
                    ),
                    if (c.pending == null)
                      TextButton(
                        onPressed: c.busy
                            ? null
                            : () => setState(() {
                                q = null;
                                m = null;
                                error = null;
                              }),
                        child: const Text('Alterar informações'),
                      ),
                  ],
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        error!,
                        style: const TextStyle(color: _red, fontSize: 12),
                      ),
                    ),
                  if (c.pending != null)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FilledButton(
                          onPressed: c.busy ? null : () => recover(false),
                          child: const Text('Verificar recibo'),
                        ),
                        TextButton(
                          onPressed: c.busy ? null : () => recover(true),
                          child: const Text('Encerrar tentativa'),
                        ),
                      ],
                    )
                  else
                    FilledButton.icon(
                      onPressed: c.busy
                          ? null
                          : q == null
                          ? review
                          : apply,
                      icon: c.busy
                          ? const SizedBox(
                              width: 17,
                              height: 17,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Icon(
                              q == null
                                  ? Icons.fact_check_outlined
                                  : Icons.check_circle_outline,
                            ),
                      label: Text(
                        c.busy
                            ? 'Confirmando…'
                            : q == null
                            ? 'Revisar movimento'
                            : 'Confirmar movimentação',
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}
