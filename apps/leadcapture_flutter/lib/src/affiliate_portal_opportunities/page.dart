import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import '../affiliate_portal/api.dart';

typedef Data = Map<String, dynamic>;
Data obj(dynamic x) => x is Map ? Map<String, dynamic>.from(x) : {};
List<Data> rows(dynamic x) => x is List
    ? x.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
    : [];
String str(dynamic x, [String fallback = '']) =>
    x is String && x.isNotEmpty ? x : fallback;
const _ink = Color(0xff17362c),
    _green = Color(0xff116a48),
    _muted = Color(0xff61706a);
const _labels = {
  'pending': 'Pendente',
  'new': 'Novo',
  'assigned': 'Atribuído',
  'active': 'Ativo',
  'first_contact': 'Primeiro contato',
  'followup_1': 'Retorno 1',
  'followup_2': 'Retorno 2',
  'followup_3': 'Retorno 3',
  'followup_4': 'Retorno 4',
  'followup_5': 'Retorno 5',
  'followup_6': 'Retorno 6',
  'followup_7': 'Retorno 7',
  'qualify': 'Qualificação',
  'proposal': 'Proposta',
  'close': 'Fechamento',
  'post_sale': 'Pós-venda',
  'followup': 'Retorno',
  'auto_reply': 'Resposta automática registrada',
  'called': 'Ligação registrada',
  'voicemail': 'Caixa postal',
  'busy': 'Linha ocupada',
  'callback_requested': 'Retorno solicitado',
  'waiting': 'Aguardando',
  'post_sale_completed': 'Pós-venda concluído',
  'open': 'Aberto',
  'contacted': 'Contatado',
  'engaged': 'Engajado',
  'negotiating': 'Em negociação',
  'converted': 'Convertido',
  'lost': 'Perdido',
  'recycled': 'Reciclado',
  'dismiss': 'Dispensado',
  'channel_unavailable': 'Canal indisponível',
  'not_matching': 'Sem aderência',
  'done': 'Concluído',
  'cancelled': 'Cancelado',
  'unknown': 'Não informado',
  'distribution': 'Distribuição',
  'panfleteiro_capture': 'Captação',
  'capture': 'Captação',
  'catalog': 'Catálogo',
  'manual': 'Manual',
  'campaign': 'Campanha',
  'store': 'Loja',
  'organic': 'Orgânico',
  'referral': 'Indicação',
  'link': 'Link',
  'whatsapp': 'WhatsApp',
  'phone': 'Telefone',
  'email': 'E-mail',
  'instagram': 'Instagram',
  'visit': 'Visita',
  'note': 'Nota',
  'follow_up': 'Acompanhamento',
  'initial_contact': 'Contato inicial',
  'call': 'Ligação',
  'message': 'Mensagem',
  'review': 'Revisão',
  'check_reply': 'Verificar resposta',
  'task_done': 'Tarefa concluída',
  'sent': 'Envio registrado',
  'replied': 'Resposta registrada',
  'no_answer': 'Sem resposta',
  'convert': 'Conversão registrada',
  'reminder': 'Lembrete',
};
String label(dynamic v) => _labels[str(v)] ?? 'Não informado';
String fmt(dynamic v) {
  final d = DateTime.tryParse(str(v))?.toLocal();
  if (d == null) return 'Não informado';
  String p(int n) => n.toString().padLeft(2, '0');
  return '${p(d.day)}/${p(d.month)} • ${p(d.hour)}:${p(d.minute)}';
}

String operationId() =>
    'opp-${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32).toRadixString(16)}';

class AffiliateOpportunityPage extends StatefulWidget {
  const AffiliateOpportunityPage({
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
  State<AffiliateOpportunityPage> createState() =>
      _AffiliateOpportunityPageState();
}

class _AffiliateOpportunityPageState extends State<AffiliateOpportunityPage> {
  final search = TextEditingController();
  Data? data, selected;
  String filter = 'all', view = 'pool';
  bool loading = true, failed = false, focusMissing = false;
  int epoch = 0, page = 1;
  String get route => widget.route.replaceFirst(RegExp(r'^/'), '');
  String get title => route == 'clientes'
      ? 'Carteira de clientes'
      : route == 'contatos' || route == 'leads'
      ? 'Central de contatos'
      : 'Oportunidades';
  String get initialView => route == 'clientes'
      ? 'customers'
      : route == 'contatos' || route == 'leads'
      ? 'contacts'
      : switch (widget.detail) {
          'tarefas' => 'tasks',
          'historico' => 'history',
          _ => 'pool',
        };
  @override
  void initState() {
    super.initState();
    view = initialView;
    unawaited(load());
  }

  @override
  void didUpdateWidget(covariant AffiliateOpportunityPage old) {
    super.didUpdateWidget(old);
    if (old.api != widget.api ||
        old.route != widget.route ||
        old.detail != widget.detail ||
        old.focus != widget.focus) {
      view = initialView;
      page = 1;
      selected = null;
      data = null;
      filter = 'all';
      unawaited(load());
    }
  }

  @override
  void dispose() {
    epoch++;
    search.dispose();
    super.dispose();
  }

  Future<void> load() async {
    final e = ++epoch;
    setState(() {
      loading = true;
      failed = false;
      focusMissing = false;
    });
    try {
      final raw = obj(
        await widget.api.get(
          '/native-opportunities',
          query: {
            'view': view,
            'page': '$page',
            'limit': '50',
            if (widget.focus != null) 'focus': widget.focus!,
          },
        ),
      );
      if (raw['view'] != view ||
          raw['execution_enabled'] != false ||
          raw['items'] is! List) {
        throw StateError('projection');
      }
      if (!mounted || e != epoch) return;
      final candidate = obj(raw['focus_item']);
      final hit =
          candidate.isNotEmpty &&
              (candidate['id'] == widget.focus ||
                  candidate['ref_id'] == widget.focus)
          ? candidate
          : null;
      setState(() {
        data = raw;
        loading = false;
        if (widget.focus != null) {
          selected = hit;
          focusMissing = hit == null;
        }
      });
    } catch (_) {
      if (mounted && e == epoch) {
        setState(() {
          data = null;
          loading = false;
          failed = true;
        });
      }
    }
  }

  void tab(String v) {
    if (view == v) return;
    setState(() {
      view = v;
      page = 1;
      filter = 'all';
      search.clear();
      selected = null;
      data = null;
    });
    unawaited(load());
  }

  DateTime? get now => DateTime.tryParse(str(data?['as_of']));
  String taskState(Data r) {
    if (r['status'] == 'done') return 'done';
    final due = DateTime.tryParse(str(r['due_at']));
    if (now == null || due == null) return 'unknown';
    return due.isAfter(now!) ? 'future' : 'due';
  }

  List<Data> get items => rows(data?['items']);
  List<Data> get shown => items.where((r) {
    if (filter != 'all' &&
        (view == 'tasks' ? taskState(r) != filter : r['status'] != filter)) {
      return false;
    }
    final q = search.text.toLowerCase().trim();
    return q.isEmpty ||
        str(r['label']).toLowerCase().contains(q) ||
        label(r['status']).toLowerCase().contains(q) ||
        label(r['source']).toLowerCase().contains(q) ||
        label(r['task_type']).toLowerCase().contains(q);
  }).toList();
  String get sub => switch (view) {
    'pool' => 'Explore a fila elegível sem assumir contatos.',
    'tasks' => 'Tarefas reais e prazos da sua agenda.',
    'history' => 'Eventos registrados no seu histórico operacional.',
    'received' => 'Veja contatos recebidos, atribuídos ou novos no seu escopo.',
    'contacts' => 'Acompanhe a jornada de cada contato da sua carteira.',
    'customers' => 'Conversões e pedidos registrados, ainda sem conciliação.',
    _ => '',
  };
  Widget pill(String text, {bool active = false}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: active ? const Color(0xffe2f0e8) : const Color(0xffeff2f0),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12,
        color: active ? _green : _muted,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
  Widget card(Widget child) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: const Color(0xffe0e6e2)),
      borderRadius: BorderRadius.circular(18),
    ),
    child: child,
  );
  Widget metric(String name, String amount, IconData icon) => card(
    Row(
      children: [
        Container(
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: const Color(0xffe5f2ea),
            borderRadius: BorderRadius.circular(13),
          ),
          child: Icon(icon, color: _green),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                amount,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 23,
                  color: _ink,
                ),
              ),
              Text(name, style: const TextStyle(color: _muted, fontSize: 12)),
            ],
          ),
        ),
      ],
    ),
  );
  Widget metrics(double w) {
    final a = metric(
      'Registros no servidor',
      data == null ? '—' : '${data!['total']}',
      Icons.layers_outlined,
    );
    final b = metric(
      view == 'tasks' ? 'Devidas nesta página' : 'Exibidos nesta página',
      '${view == 'tasks' ? items.where((r) => taskState(r) == 'due').length : shown.length}',
      Icons.check_circle_outline,
    );
    return w < 520
        ? Column(children: [a, const SizedBox(height: 10), b])
        : Row(
            children: [
              Expanded(child: a),
              const SizedBox(width: 12),
              Expanded(child: b),
            ],
          );
  }

  Widget filters() => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final entry
          in (view == 'tasks'
                  ? {
                      'all': 'Todas',
                      'due': 'Devidas',
                      'future': 'Próximas',
                      'done': 'Concluídas',
                    }
                  : (view == 'contacts' || view == 'received')
                  ? {
                      'all': 'Todos',
                      'new': 'Novos',
                      'assigned': 'Atribuídos',
                      'active': 'Ativos',
                      'contacted': 'Contatados',
                      'engaged': 'Engajados',
                      'negotiating': 'Negociação',
                      'converted': 'Convertidos',
                      'lost': 'Perdidos',
                    }
                  : view == 'customers'
                  ? {'all': 'Todos', 'converted': 'Convertidos'}
                  : {'all': 'Todos'})
              .entries)
        FilterChip(
          label: Text(entry.value),
          selected: filter == entry.key,
          onSelected: (_) => setState(() => filter = entry.key),
        ),
    ],
  );
  Widget rowCard(Data r) => card(
    InkWell(
      onTap: () => setState(() => selected = r),
      borderRadius: BorderRadius.circular(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            backgroundColor: const Color(0xffe4f1e9),
            foregroundColor: _green,
            child: Icon(
              view == 'tasks'
                  ? Icons.event_note_outlined
                  : view == 'history'
                  ? Icons.timeline
                  : view == 'pool'
                  ? Icons.explore_outlined
                  : Icons.person_outline,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  str(r['label'], 'Registro'),
                  style: const TextStyle(
                    color: _ink,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  view == 'tasks'
                      ? label(r['task_type'])
                      : view == 'history'
                      ? label(r['action'])
                      : 'Origem: ${label(r['source'])}',
                  style: const TextStyle(color: _muted),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 5,
                  children: [
                    if (view != 'history')
                      pill(
                        view == 'tasks'
                            ? (taskState(r) == 'due'
                                  ? 'Devida'
                                  : taskState(r) == 'future'
                                  ? 'Agendada'
                                  : label(r['status']))
                            : label(r['status']),
                        active: true,
                      ),
                    if (view == 'pool' ||
                        view == 'contacts' ||
                        view == 'received')
                      pill(
                        r['has_channel'] == true
                            ? 'Canal registrado'
                            : 'Sem canal',
                      ),
                    if (view == 'customers')
                      pill(
                        r['has_order'] == true
                            ? 'Pedido registrado'
                            : 'Conversão registrada',
                      ),
                    pill(fmt(view == 'tasks' ? r['due_at'] : r['at'])),
                  ],
                ),
              ],
            ),
          ),
          const Icon(Icons.chevron_right, color: _muted),
        ],
      ),
    ),
  );
  Future<void> review(Data r) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _DraftDialog(
        api: widget.api,
        view: view == 'received' ? 'contacts' : view,
        item: r,
      ),
    );
  }

  Widget detailPane(Data r) => card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                str(r['label'], 'Detalhe'),
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
            ),
            IconButton(
              onPressed: () => setState(() => selected = null),
              tooltip: 'Fechar detalhe',
              icon: const Icon(Icons.close),
            ),
          ],
        ),
        const Divider(),
        Text(
          view == 'tasks'
              ? 'Prazo: ${fmt(r['due_at'])}'
              : 'Registro: ${fmt(r['at'])}',
        ),
        const SizedBox(height: 10),
        Text(
          view == 'history'
              ? 'Evento: ${label(r['action'])}'
              : 'Estado: ${label(r['status'])}',
        ),
        if (view == 'tasks') ...[
          const SizedBox(height: 10),
          Text('Tipo: ${label(r['task_type'])}'),
          Text('Canal: ${label(r['channel'])}'),
          Text(
            taskState(r) == 'due'
                ? 'Tarefa devida conforme relógio do servidor.'
                : taskState(r) == 'future'
                ? 'Tarefa futura; não antecipar.'
                : 'Estado registrado no servidor.',
          ),
        ],
        if (view == 'history') ...[
          const SizedBox(height: 10),
          Text(
            r['contact_exists'] == true
                ? 'Vínculo atual confirmado.'
                : 'Contato não disponível no escopo atual.',
          ),
        ],
        const SizedBox(height: 16),
        const Text(
          'Privacidade e autorização',
          style: TextStyle(fontWeight: FontWeight.w800, color: _ink),
        ),
        const SizedBox(height: 6),
        const Text(
          'Identidade protegida. Canal registrado não prova autorização para contato. Nenhuma mensagem, ligação, reserva ou atualização operacional será executada.',
          style: TextStyle(color: _muted, height: 1.5),
        ),
        const SizedBox(height: 14),
        if (['pool', 'contacts', 'received', 'tasks'].contains(view))
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              icon: const Icon(Icons.edit_note),
              onPressed: () => review(r),
              label: Text(
                view == 'pool'
                    ? 'Preparar revisão'
                    : view == 'tasks'
                    ? 'Planejar tarefa'
                    : 'Planejar progresso',
              ),
            ),
          ),
        if (view == 'tasks' && r['ref_id'] != null)
          TextButton(
            onPressed: () => widget.navigate(
              'contatos?focus=${Uri.encodeQueryComponent(str(r['ref_id']))}',
            ),
            child: const Text('Abrir contato'),
          ),
        if (view == 'history' && r['contact_exists'] == true)
          TextButton(
            onPressed: () => widget.navigate(
              'contatos?focus=${Uri.encodeQueryComponent(str(r['ref_id']))}',
            ),
            child: const Text('Abrir contato'),
          ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final wide = c.maxWidth >= 960;
      return SingleChildScrollView(
        padding: EdgeInsets.all(c.maxWidth < 500 ? 14 : 24),
        child: Column(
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
                        'RELACIONAMENTO • AFILIADO',
                        style: TextStyle(
                          color: _green,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.1,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: c.maxWidth < 500 ? 27 : 34,
                          fontWeight: FontWeight.w800,
                          color: _ink,
                        ),
                      ),
                      const SizedBox(height: 7),
                      Text(
                        sub,
                        style: const TextStyle(
                          color: _muted,
                          fontSize: 14,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: loading ? null : load,
                  tooltip: 'Atualizar',
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            const SizedBox(height: 18),
            if (route == 'oportunidades')
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in {
                    'pool': 'Novas',
                    'received': 'Recebidas',
                    'tasks': 'Tarefas',
                    'history': 'Histórico',
                  }.entries)
                    ChoiceChip(
                      label: Text(e.value),
                      selected: view == e.key,
                      onSelected: (_) => tab(e.key),
                    ),
                ],
              ),
            const SizedBox(height: 12),
            if (view == 'pool')
              card(
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.shield_outlined, color: _green),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        data?['pool_enabled'] == true
                            ? 'Fila aberta para consulta. Assumir e recusar exigem homologação separada.'
                            : data?['pool_enabled'] == false
                            ? 'Fila aberta não confirmada neste programa. Nenhum item será assumido.'
                            : 'Verificando disponibilidade da fila.',
                        style: const TextStyle(color: _muted, height: 1.4),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            metrics(c.maxWidth),
            if (view == 'customers' &&
                obj(data?['sales_summary']).isNotEmpty) ...[
              const SizedBox(height: 12),
              card(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Vendas registradas • sem conciliação',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${obj(data?['sales_summary'])['recorded_sales']} registros · R\$ ${obj(data?['sales_summary'])['recorded_order_total']} em pedidos · R\$ ${obj(data?['sales_summary'])['recorded_commission']} em comissão registrada',
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Não representa recebimento, pagamento ou clientes únicos.',
                      style: TextStyle(color: _muted),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            if (focusMissing)
              card(
                const Text(
                  'O registro solicitado não foi localizado neste escopo. Atualize ou escolha outro registro.',
                ),
              ),
            if (loading) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 15),
              for (var i = 0; i < 3; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: card(
                    Container(height: 44, color: const Color(0xffedf1ee)),
                  ),
                ),
            ] else if (failed)
              card(
                Column(
                  children: [
                    const Text(
                      'Consulta indisponível. Nenhum dado foi inventado.',
                    ),
                    TextButton(
                      onPressed: load,
                      child: const Text('Tentar novamente'),
                    ),
                  ],
                ),
              )
            else ...[
              TextField(
                controller: search,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Buscar nesta página',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              filters(),
              const SizedBox(height: 12),
              if (!wide && selected != null) ...[
                detailPane(selected!),
                const SizedBox(height: 12),
              ],
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: listing()),
                    const SizedBox(width: 16),
                    Expanded(
                      flex: 2,
                      child: selected == null
                          ? card(
                              const Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(
                                    Icons.touch_app_outlined,
                                    color: _green,
                                    size: 36,
                                  ),
                                  SizedBox(height: 14),
                                  Text(
                                    'Detalhes e próximos passos',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 19,
                                      color: _ink,
                                    ),
                                  ),
                                  SizedBox(height: 8),
                                  Text(
                                    'Selecione um registro para revisar evidências, prazos e ações de planejamento.',
                                    style: TextStyle(
                                      color: _muted,
                                      height: 1.5,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : detailPane(selected!),
                    ),
                  ],
                )
              else
                listing(),
            ],
            const SizedBox(height: 18),
            const Text(
              'Homologação • sem execução automática ou envio de mensagens',
              style: TextStyle(color: _muted, fontSize: 12),
            ),
          ],
        ),
      );
    },
  );
  Widget listing() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (shown.isEmpty)
        card(
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: Text('Nenhum registro nesta seleção.')),
          ),
        ),
      for (final r in shown)
        Padding(padding: const EdgeInsets.only(bottom: 10), child: rowCard(r)),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            onPressed: page > 1
                ? () {
                    setState(() {
                      page--;
                      selected = null;
                    });
                    unawaited(load());
                  }
                : null,
            tooltip: 'Página anterior',
            icon: const Icon(Icons.chevron_left),
          ),
          Text('Página $page'),
          IconButton(
            onPressed:
                page * 50 <
                    (data?['total'] is num ? (data!['total'] as num) : 0)
                ? () {
                    setState(() {
                      page++;
                      selected = null;
                    });
                    unawaited(load());
                  }
                : null,
            tooltip: 'Próxima página',
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
    ],
  );
}

class _DraftDialog extends StatefulWidget {
  const _DraftDialog({
    required this.api,
    required this.view,
    required this.item,
  });
  final AffiliatePortalApi api;
  final String view;
  final Data item;
  @override
  State<_DraftDialog> createState() => _DraftDialogState();
}

class _DraftDialogState extends State<_DraftDialog> {
  String choice = 'review', consent = 'unknown';
  String? notice, operation, revision;
  bool busy = false, locked = false, done = false;
  List<Data> prior = [];
  @override
  void initState() {
    super.initState();
    unawaited(loadPrior());
  }

  Future<void> loadPrior() async {
    try {
      final r = obj(
        await widget.api.get('/native-drafts', query: {'kind': kind}),
      );
      final list = rows(r['drafts'])
          .where(
            (d) =>
                d['kind'] == kind &&
                obj(d['payload'])['ref_id'] == payload['ref_id'] &&
                obj(d['payload'])['ref_type'] == payload['ref_type'],
          )
          .toList();
      if (mounted) setState(() => prior = list);
    } catch (_) {}
  }

  String get kind => widget.view == 'pool'
      ? 'opportunity_review'
      : widget.view == 'tasks'
      ? 'attendance_task_review'
      : 'contact_progress';
  Map<String, String> get choices => widget.view == 'pool'
      ? {'review': 'Revisar oportunidade', 'skip_review': 'Avaliar recusa'}
      : widget.view == 'tasks'
      ? {
          'review': 'Revisar tarefa',
          'defer_review': 'Avaliar reagendamento',
          'completion_review': 'Avaliar conclusão',
        }
      : {
          'review': 'Revisar contato',
          'follow_up': 'Planejar retorno',
          'engaged': 'Avaliar engajamento',
          'lost': 'Avaliar perda',
          'converted': 'Avaliar conversão',
        };
  Data get payload => {
    'ref_id': widget.view == 'tasks'
        ? widget.item['id']
        : widget.item['ref_id'],
    'ref_type': widget.view == 'tasks' ? 'task' : widget.item['ref_type'],
    if (widget.view == 'contacts') ...{
      'stage': choice,
      'consent_review': consent,
    } else
      'decision': choice,
  };
  Future<void> save() async {
    if (busy || done) return;
    setState(() {
      busy = true;
      notice = null;
      operation ??= operationId();
      locked = true;
    });
    try {
      Data? recovered;
      if (locked && operation != null) {
        try {
          final receipt = obj(
            await widget.api.get('/native-drafts/receipt/$operation'),
          );
          if (obj(receipt['draft']).isNotEmpty) recovered = receipt;
        } catch (_) {}
      }
      final r =
          recovered ??
          await widget.api.saveDraft(
            kind,
            payload,
            operationId: operation!,
            revision: revision,
          );
      if (!mounted) return;
      final draft = obj(r['draft']).isEmpty ? r : obj(r['draft']);
      if (draft['operation_id'] != operation ||
          draft['kind'] != kind ||
          obj(draft['payload']).length != payload.length ||
          payload.entries.any((e) => obj(draft['payload'])[e.key] != e.value)) {
        throw StateError('receipt');
      }
      setState(() {
        done = true;
        notice =
            'Proposta privada salva. Recibo: ${str(draft['operation_id'])}';
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => notice =
              'Resposta não confirmada. Recupere o mesmo pedido; não será executado novamente.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      title: const Text('Revisão privada'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(str(widget.item['label'])),
              const SizedBox(height: 10),
              const Text(
                'Planejamento não muda o estado real, não comprova consentimento e não aciona canais.',
              ),
              if (prior.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text(
                  'Propostas privadas já registradas',
                  style: TextStyle(fontWeight: FontWeight.w700, color: _ink),
                ),
                for (final d in prior.take(3))
                  Text(
                    'Recibo: ${str(d['operation_id']).split('-').first}… · ${fmt(d['updated_at'])}',
                    style: const TextStyle(color: _muted, fontSize: 12),
                  ),
              ],
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: choice,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Próximo passo'),
                items: choices.entries
                    .map(
                      (e) =>
                          DropdownMenuItem(value: e.key, child: Text(e.value)),
                    )
                    .toList(),
                onChanged: locked ? null : (v) => setState(() => choice = v!),
              ),
              if (widget.view == 'contacts') ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: consent,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Revisão da autorização',
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'unknown',
                      child: Text('Não comprovada'),
                    ),
                    DropdownMenuItem(
                      value: 'verify',
                      child: Text('Verificar evidência'),
                    ),
                    DropdownMenuItem(
                      value: 'withdrawal_review',
                      child: Text('Revisar retirada'),
                    ),
                  ],
                  onChanged: locked
                      ? null
                      : (v) => setState(() => consent = v!),
                ),
              ],
              if (notice != null) ...[
                const SizedBox(height: 16),
                Text(
                  notice!,
                  style: TextStyle(color: done ? _green : Colors.deepOrange),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.of(context).pop(),
          child: Text(done ? 'Concluir' : 'Fechar'),
        ),
        if (!done)
          FilledButton(
            onPressed: busy ? null : save,
            child: Text(
              busy
                  ? 'Salvando…'
                  : locked
                  ? 'Recuperar proposta'
                  : 'Salvar proposta',
            ),
          ),
      ],
    ),
  );
}
