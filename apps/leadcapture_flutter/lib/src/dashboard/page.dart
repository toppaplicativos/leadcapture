import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';
import 'controller.dart';

const _accent = Color(0xff146b49),
    _mint = Color(0xffe1f4ea),
    _paper = Color(0xfff5f7f5),
    _dark = Color(0xff183b30);
String _num(int? n) {
  if (n == null) return '—';
  return n.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => '.',
  );
}

String _money(int? n) => n == null
    ? '—'
    : 'R\$ ${_num(n ~/ 100)},${(n % 100).toString().padLeft(2, '0')}';
String _date(dynamic v) {
  final d = DateTime.tryParse(str(v));
  return d == null
      ? '—'
      : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}';
}

String _dateFull(dynamic v) {
  final d = DateTime.tryParse(str(v));
  return d == null ? '—' : '${_date(v)}/${d.year}';
}

int? _count(dynamic v) => int.tryParse(str(v));
const _status = {
  'criado': 'Criado',
  'aguardando_pagamento': 'Aguardando pagamento',
  'pago': 'Pago',
  'cancelado': 'Cancelado',
  'estornado': 'Estornado',
  'abandonado': 'Abandonado',
};

class DashboardPage extends StatefulWidget {
  const DashboardPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.backend,
    required this.onLogout,
  });
  final Session session;
  final WorkspaceBackend workspace;
  final DashboardBackend backend;
  final Future<void> Function() onLogout;
  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  late final DashboardController state;
  @override
  void initState() {
    super.initState();
    state = DashboardController(
      widget.session,
      widget.workspace,
      widget.backend,
    );
    state.initialize();
  }

  @override
  void dispose() {
    state.dispose();
    super.dispose();
  }

  void path(String p) => openDesktopDestination(
    context,
    path: p,
    currentPath: '/dashboard',
    session: widget.session,
    access: state.access,
    enabled: state.ready,
  );
  Future<void> chooseBrand() async {
    final b = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
              title: Text(
                'Organização',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
            ),
            for (final b in state.brands)
              ListTile(
                leading: const Icon(Icons.business_outlined),
                title: Text(b.name),
                enabled: b.available,
                trailing: state.brand?.id == b.id
                    ? const Icon(Icons.check, color: _accent)
                    : null,
                onTap: b.available ? () => Navigator.pop(c, b) : null,
              ),
          ],
        ),
      ),
    );
    if (mounted && b != null && b.id != state.brand?.id) {
      await state.initialize(b);
    }
  }

  void analyze(String prompt) {
    if (state.access?.canChat != true ||
        state.brand == null ||
        state.snapshot == null ||
        state.stale ||
        state.loading) {
      return;
    }
    final snap = state.snapshot!;
    final contextPrompt =
        'Analise ${state.brand!.name}, de ${snap.period['start']} a ${snap.period['end']} (${snap.period['zone']}). $prompt Use apenas dados confirmados e sinalize fontes indisponíveis. Não suponha conversão entre captação, mensagens e pedidos nem trate status de pedido como confirmação do provedor. Receita líquida exige conciliação.';
    Navigator.pushNamed(
      context,
      '/assistente',
      arguments: DashboardAnalysisLaunch(
        widget.session,
        state.brand!.id,
        contextPrompt,
      ),
    );
  }

  @override
  Widget build(BuildContext c) => AnimatedBuilder(
    animation: state,
    builder: (c, _) {
      final compact = MediaQuery.sizeOf(c).width < 720;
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
                      tooltip: 'Atualizar painel',
                      onPressed: state.loading
                          ? null
                          : () =>
                                state.ready ? state.load() : state.initialize(),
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
                  currentPath: '/dashboard',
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
              if (compact && state.ready)
                Container(
                  color: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      _nav('Assistente', Icons.auto_awesome, '/assistente'),
                      _nav('Painel', Icons.dashboard_outlined, '/dashboard'),
                      _nav('Clientes', Icons.contacts_outlined, '/clientes'),
                      _nav(
                        'Mensagens',
                        Icons.chat_bubble_outline,
                        '/mensagens',
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
  Widget _nav(String label, IconData icon, String p) => Expanded(
    child: InkWell(
      onTap: p == '/dashboard' ? null : () => path(p),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: p == '/dashboard' ? _accent : muted),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                color: p == '/dashboard' ? _accent : muted,
              ),
            ),
          ],
        ),
      ),
    ),
  );
  Widget _unavailable() => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.dashboard_outlined, size: 52, color: muted),
          const SizedBox(height: 12),
          Text(
            state.error ?? 'Organização indisponível.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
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
    padding: const EdgeInsets.all(24),
    children: [
      for (var i = 0; i < 6; i++)
        Container(
          height: i == 0 ? 100 : 125,
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: const Color(0xffe6ebe7),
            borderRadius: BorderRadius.circular(18),
          ),
        ),
    ],
  );
  Widget _body(double width) {
    final wide = width >= 1020,
        tablet = width >= 680,
        s = state.snapshot,
        orders = s?.module('orders'),
        wa = s?.module('whatsapp'),
        leads = s?.module('leads'),
        clients = s?.module('clients');
    return RefreshIndicator(
      onRefresh: state.load,
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          tablet ? 26 : 18,
          22,
          tablet ? 26 : 18,
          30,
        ),
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 12,
            children: [
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'INTELIGÊNCIA COMERCIAL',
                    style: TextStyle(
                      fontSize: 11,
                      letterSpacing: 1.6,
                      fontWeight: FontWeight.w800,
                      color: _accent,
                    ),
                  ),
                  Text(
                    'Painel geral',
                    style: TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1.6,
                    ),
                  ),
                  Text(
                    'Acompanhe o que move sua operação.',
                    style: TextStyle(color: muted, fontSize: 13),
                  ),
                ],
              ),
              if (tablet)
                FilledButton.icon(
                  onPressed:
                      state.access?.canChat == true &&
                          !state.loading &&
                          !state.stale &&
                          s != null
                      ? () => analyze(
                          'Priorize três ações comerciais, sem executar ações externas.',
                        )
                      : null,
                  icon: const Icon(Icons.auto_awesome, size: 18),
                  label: const Text('Analisar com IA'),
                ),
            ],
          ),
          const SizedBox(height: 18),
          _card(
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
              child: Wrap(
                spacing: 14,
                runSpacing: 9,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Icon(
                    Icons.calendar_today_outlined,
                    size: 18,
                    color: _accent,
                  ),
                  for (final d in [7, 30, 90])
                    ChoiceChip(
                      label: Text('$d dias'),
                      selected: state.days == d,
                      onSelected: (_) => state.changePeriod(days: d),
                      selectedColor: _mint,
                      showCheckmark: false,
                    ),
                  if (s != null)
                    Text(
                      '${_dateFull(s.period['start'])} – ${_dateFull(s.period['end'])}',
                      style: const TextStyle(fontSize: 12, color: muted),
                    ),
                  DropdownButton<String>(
                    isDense: true,
                    value: state.zone,
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(
                        value: 'America/Sao_Paulo',
                        child: Text('Brasília', style: TextStyle(fontSize: 12)),
                      ),
                      DropdownMenuItem(
                        value: 'UTC',
                        child: Text('UTC', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) state.changePeriod(zone: v);
                    },
                  ),
                ],
              ),
            ),
          ),
          if (state.loading) ...[
            const SizedBox(height: 10),
            const LinearProgressIndicator(color: _accent),
          ],
          if (state.error != null) ...[
            const SizedBox(height: 12),
            _banner(
              state.stale
                  ? 'Dados anteriores • atualização falhou'
                  : 'Não foi possível carregar os indicadores',
              state.error!,
              Icons.warning_amber_rounded,
            ),
          ],
          if (s == null) ...[
            const SizedBox(height: 16),
            if (state.loading)
              for (var i = 0; i < 4; i++)
                Container(
                  height: 110,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                )
            else
              Center(
                child: TextButton(
                  onPressed: state.load,
                  child: const Text('Tentar novamente'),
                ),
              ),
          ],
          if (s != null) ...[
            if (s.partial) ...[
              const SizedBox(height: 10),
              _banner(
                'Algumas fontes não responderam',
                'Os demais dados continuam disponíveis. Não substituímos ausências por zero.',
                Icons.info_outline,
              ),
            ],
            const SizedBox(height: 16),
            _hero(orders!, s),
            const SizedBox(height: 14),
            _grid(wide ? 4 : 2, [
              _metric(
                'Novos leads',
                _num(leads!.count('captured')),
                'Captados no período',
                Icons.radar,
                leads,
                '/leads',
              ),
              _metric(
                'Conversas recebidas',
                _num(wa!.count('inbound_conversations')),
                'Com mensagem recebida',
                Icons.chat_bubble_outline,
                wa,
                '/mensagens',
              ),
              _metric(
                'Novos clientes',
                _num(clients!.count('registered')),
                'Cadastros no período',
                Icons.person_add_alt,
                clients,
                '/clientes',
              ),
              _metric(
                'Pedidos',
                _num(orders.count('orders')),
                'Registrados no período',
                Icons.receipt_long_outlined,
                orders,
                '/pedidos',
              ),
            ]),
            const SizedBox(height: 24),
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 3, child: _chart(orders, s)),
                  const SizedBox(width: 14),
                  Expanded(flex: 2, child: _attention(s)),
                ],
              )
            else ...[
              _chart(orders, s),
              const SizedBox(height: 14),
              _attention(s),
            ],
            const SizedBox(height: 24),
            _heading(
              'Captação e relacionamento',
              'Indicadores independentes, sem inferir conversões entre bases.',
            ),
            const SizedBox(height: 10),
            _grid(tablet ? 3 : 1, [
              _moduleCard('Radar', Icons.radar, leads, [
                ('Captados', leads.count('captured')),
                ('Em relacionamento', leads.count('engaged')),
                ('Com status convertido', leads.count('converted')),
              ], '/leads'),
              _moduleCard('WhatsApp', Icons.forum_outlined, wa, [
                ('Recebidas', wa.count('inbound_messages')),
                ('Saídas registradas', wa.count('recorded_outbound')),
                ('Com não lidas agora', wa.count('unread_now')),
              ], '/mensagens'),
              _moduleCard('Carteira', Icons.contacts_outlined, clients, [
                ('Cadastrados no período', clients.count('registered')),
                ('Ativos agora', clients.count('active_now')),
                ('Convertidos ativos', clients.count('converted_now')),
              ], '/clientes'),
            ]),
            const SizedBox(height: 12),
            _banner(
              'Conversão entre etapas: não disponível',
              'Ainda não há vínculo auditável entre lead, conversa e compra. Os totais não formam um funil de conversão.',
              Icons.link_off,
            ),
            const SizedBox(height: 24),
            _heading(
              'Vendas e pedidos',
              'Distribuição no mesmo período selecionado.',
            ),
            const SizedBox(height: 10),
            _grid(tablet ? 2 : 1, [
              _breakdown('Status dos pedidos', orders, 'statuses'),
              _breakdown('Canais de entrada', orders, 'channels'),
            ]),
            const SizedBox(height: 24),
            _heading(
              'Operação agora',
              'Visão atual, independente do intervalo de datas.',
            ),
            const SizedBox(height: 10),
            _grid(tablet ? 3 : 1, [
              _moduleCard(
                'Campanhas',
                Icons.campaign_outlined,
                s.module('campaigns'),
                [
                  ('Ativas agora', s.module('campaigns').count('active_now')),
                  (
                    'Criadas no período',
                    s.module('campaigns').count('created'),
                  ),
                ],
                '/campanhas',
              ),
              _moduleCard(
                'Estoque',
                Icons.inventory_2_outlined,
                s.module('stock'),
                [
                  ('Unidades rastreadas', s.module('stock').count('units')),
                  ('Sem estoque', s.module('stock').count('empty')),
                  ('Estoque baixo', s.module('stock').count('low')),
                ],
                '/estoque',
              ),
              _moduleCard(
                'Afiliados',
                Icons.handshake_outlined,
                s.module('affiliates'),
                [
                  ('Total', s.module('affiliates').count('total')),
                  ('Ativos agora', s.module('affiliates').count('active_now')),
                ],
                '/afiliados',
              ),
            ]),
            const SizedBox(height: 10),
            _metric(
              'Produtos ativos',
              _num(s.module('catalog').count('products')),
              'Catálogo administrativo (sem duplicar tabelas)',
              Icons.storefront_outlined,
              s.module('catalog'),
              '/produtos',
            ),
            const SizedBox(height: 22),
            _heading(
              'Análises guiadas',
              'Perguntas prontas para revisar no Assistente antes do envio.',
            ),
            const SizedBox(height: 10),
            _grid(tablet ? 2 : 1, [
              for (final item in [
                (
                  'Oportunidades de captação',
                  Icons.radar,
                  'Identifique oportunidades nos leads e próximos contatos.',
                ),
                (
                  'Atendimento WhatsApp',
                  Icons.forum_outlined,
                  'Analise conversas e priorize respostas humanas.',
                ),
                (
                  'Vendas e pedidos',
                  Icons.receipt_long_outlined,
                  'Identifique gargalos nos pedidos e pagamentos.',
                ),
                (
                  'Saúde de estoque',
                  Icons.inventory_2_outlined,
                  'Identifique riscos de estoque e ações sugeridas.',
                ),
              ])
                _card(
                  ListTile(
                    leading: Icon(item.$2, color: _accent),
                    title: Text(
                      item.$1,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    trailing: const Icon(Icons.arrow_forward),
                    onTap:
                        state.access?.canChat == true &&
                            !state.stale &&
                            !state.loading
                        ? () => analyze(item.$3)
                        : null,
                  ),
                ),
            ]),
            const SizedBox(height: 16),
            Text(
              'Dados do servidor • ${state.zone == 'UTC' ? 'UTC' : 'horário de Brasília'} • atualização ${_dateFull(s.asOf)}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11, color: muted),
            ),
          ],
        ],
      ),
    );
  }

  Widget _card(Widget child) => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: line),
      borderRadius: BorderRadius.circular(18),
    ),
    child: child,
  );
  Widget _heading(String title, String sub) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        title,
        style: const TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w800,
          letterSpacing: -.4,
        ),
      ),
      Text(sub, style: const TextStyle(fontSize: 12, color: muted)),
    ],
  );
  Widget _banner(String title, String sub, IconData icon) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: const Color(0xffe9efec),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: _accent, size: 19),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
              Text(sub, style: const TextStyle(fontSize: 12, color: muted)),
            ],
          ),
        ),
      ],
    ),
  );
  Widget _grid(int cols, List<Widget> items) => LayoutBuilder(
    builder: (c, b) => Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        for (final w in items)
          SizedBox(width: (b.maxWidth - 12 * (cols - 1)) / cols, child: w),
      ],
    ),
  );
  Widget _metric(
    String title,
    String value,
    String detail,
    IconData icon,
    DashboardModule m,
    String dest,
  ) => _card(
    InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => path(dest),
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: _accent, size: 19),
                const Spacer(),
                const Icon(Icons.arrow_outward, size: 16, color: muted),
              ],
            ),
            const SizedBox(height: 9),
            Text(
              value,
              style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w800,
                letterSpacing: -.7,
              ),
            ),
            Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
            const SizedBox(height: 3),
            Text(
              m.available ? detail : m.reason,
              style: const TextStyle(color: muted, fontSize: 11),
            ),
          ],
        ),
      ),
    ),
  );
  Widget _hero(DashboardModule o, DashboardSnapshot s) => Container(
    decoration: BoxDecoration(
      color: _dark,
      borderRadius: BorderRadius.circular(22),
    ),
    padding: const EdgeInsets.all(21),
    child: LayoutBuilder(
      builder: (c, b) {
        final wide = b.maxWidth >= 560;
        final left = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'VALOR DOS PEDIDOS',
              style: TextStyle(
                color: Color(0xffb4dccc),
                letterSpacing: 1.3,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 7),
            Text(
              _money(o.count('placed_cents')),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 35,
                fontWeight: FontWeight.w800,
                letterSpacing: -1.1,
              ),
            ),
            Text(
              o.available
                  ? 'Todos os pedidos registrados, inclusive não pagos.'
                  : o.reason,
              style: const TextStyle(color: Color(0xffb4dccc), fontSize: 12),
            ),
          ],
        );
        final right = Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xff285447),
            borderRadius: BorderRadius.circular(15),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'MARCADOS COMO PAGOS',
                style: TextStyle(
                  color: Color(0xffb4dccc),
                  fontSize: 11,
                  letterSpacing: 1,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                _money(o.count('marked_paid_cents')),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                !o.available
                    ? o.reason
                    : o.count('uncertain_payments') != null &&
                          o.count('uncertain_payments')! > 0
                    ? 'Há pagamentos com dados conflitantes.'
                    : 'Valor dos pedidos com status pago. Não é confirmação do provedor.',
                style: const TextStyle(color: Color(0xffbadacd), fontSize: 11),
              ),
              const SizedBox(height: 5),
              const Text(
                'Receita líquida confirmada: indisponível. Estornos parciais não conciliados.',
                style: TextStyle(color: Color(0xffbadacd), fontSize: 10),
              ),
            ],
          ),
        );
        return wide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(flex: 5, child: left),
                  const SizedBox(width: 18),
                  Expanded(flex: 4, child: right),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [left, const SizedBox(height: 14), right],
              );
      },
    ),
  );
  Widget _chart(DashboardModule o, DashboardSnapshot s) {
    final rows = o.rows('daily'),
        start = DateTime.tryParse(str(s.period['start'])),
        end = DateTime.tryParse(str(s.period['end']));
    final byDate = {for (final r in rows) str(r['date']): r};
    final length = start != null && end != null
        ? math.min(90, end.difference(start).inDays + 1)
        : 0;
    final timeline = List.generate(math.max(0, length), (i) {
      final day = start!
          .add(Duration(days: i))
          .toIso8601String()
          .substring(0, 10);
      return byDate[day] ??
          {'date': day, 'placed_cents': 0, 'marked_paid_cents': 0, 'orders': 0};
    });
    final maxValue = timeline.fold<int>(
      0,
      (m, r) => math.max(m, _count(r['placed_cents']) ?? 0),
    );
    final maxLabel = _money(maxValue);
    return _card(
      Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Evolução dos pedidos',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const Text(
              'Valor diário por data de criação do pedido',
              style: TextStyle(fontSize: 12, color: muted),
            ),
            const SizedBox(height: 13),
            if (!o.available)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 42),
                child: Center(
                  child: Text(o.reason, style: const TextStyle(color: muted)),
                ),
              )
            else if (maxValue == 0)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 42),
                child: Center(
                  child: Text(
                    'Nenhum valor de pedido neste período.',
                    style: TextStyle(color: muted),
                  ),
                ),
              )
            else ...[
              Text(
                maxLabel,
                style: const TextStyle(fontSize: 10, color: muted),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 144,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final r in timeline)
                      Expanded(
                        child: Tooltip(
                          message:
                              '${_date(r['date'])} • ${_money(_count(r['placed_cents']))} • marcado pago ${_money(_count(r['marked_paid_cents']))}',
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 1),
                            child: Stack(
                              alignment: Alignment.bottomCenter,
                              children: [
                                FractionallySizedBox(
                                  heightFactor:
                                      ((_count(r['placed_cents']) ?? 0) /
                                              maxValue)
                                          .clamp(0.0, 1.0),
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: const Color(0xffb9d5c8),
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                  ),
                                ),
                                if (_count(r['marked_paid_cents']) != null)
                                  FractionallySizedBox(
                                    heightFactor:
                                        ((_count(r['marked_paid_cents']) ?? 0) /
                                                maxValue)
                                            .clamp(0.0, 1.0),
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: _accent,
                                        borderRadius: BorderRadius.circular(3),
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
              ),
              const Divider(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _date(s.period['start']),
                    style: const TextStyle(fontSize: 10, color: muted),
                  ),
                  Text(
                    _date(s.period['end']),
                    style: const TextStyle(fontSize: 10, color: muted),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Wrap(
                spacing: 14,
                runSpacing: 6,
                children: [
                  _Legend(Color(0xffb9d5c8), 'Valor dos pedidos'),
                  _Legend(_accent, 'Marcados como pagos'),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _attention(DashboardSnapshot s) {
    final wa = s.module('whatsapp'),
        orders = s.module('orders'),
        stock = s.module('stock');
    return _card(
      Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Prioridades da operação',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const Text(
              'Sinais dos módulos disponíveis',
              style: TextStyle(color: muted, fontSize: 12),
            ),
            const SizedBox(height: 8),
            for (final x in [
              (
                'Conversas não lidas',
                wa.count('unread_now'),
                Icons.mark_chat_unread_outlined,
                '/mensagens',
              ),
              (
                'Pedidos aguardando',
                orders.count('pending'),
                Icons.pending_actions_outlined,
                '/pedidos',
              ),
              (
                'Produtos sem estoque',
                stock.count('empty'),
                Icons.inventory_2_outlined,
                '/estoque',
              ),
            ])
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  backgroundColor: _mint,
                  child: Icon(x.$3, color: _accent, size: 19),
                ),
                title: Text(
                  x.$1,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text(
                  x.$2 == null
                      ? 'Indisponível'
                      : x.$2 == 0
                      ? 'Nenhuma pendência registrada'
                      : '${_num(x.$2)} para revisar',
                  style: const TextStyle(fontSize: 11, color: muted),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => path(x.$4),
              ),
          ],
        ),
      ),
    );
  }

  Widget _moduleCard(
    String title,
    IconData icon,
    DashboardModule m,
    List<(String, int?)> metrics,
    String p,
  ) => _card(
    Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: _accent, size: 19),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Abrir $title',
                icon: const Icon(Icons.arrow_outward, size: 17),
                onPressed: () => path(p),
              ),
            ],
          ),
          if (!m.available)
            Text(m.reason, style: const TextStyle(fontSize: 12, color: muted)),
          for (final x in metrics)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      x.$1,
                      style: const TextStyle(fontSize: 12, color: muted),
                    ),
                  ),
                  Text(
                    _num(x.$2),
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
  Widget _breakdown(String title, DashboardModule o, String key) => _card(
    Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          if (!o.available)
            Text(o.reason, style: const TextStyle(color: muted))
          else if (o.rows(key).isEmpty)
            const Text(
              'Nenhum pedido no período.',
              style: TextStyle(color: muted),
            )
          else
            for (final x in o.rows(key))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _status[str(x['key'])] ?? str(x['key']),
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        Text(
                          _num(_count(x['count'])),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    LinearProgressIndicator(
                      value:
                          ((_count(x['count']) ?? 0) /
                                  math.max(1, o.count('orders') ?? 0))
                              .clamp(0.0, 1.0),
                      color: _accent,
                      backgroundColor: _mint,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ],
                ),
              ),
        ],
      ),
    ),
  );
}

class _Legend extends StatelessWidget {
  const _Legend(this.color, this.text);
  final Color color;
  final String text;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
      const SizedBox(width: 5),
      Text(text, style: const TextStyle(fontSize: 11, color: muted)),
    ],
  );
}
