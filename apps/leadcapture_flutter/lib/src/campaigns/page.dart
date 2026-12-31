import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../operations/readiness.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';
import 'controller.dart';
import 'audience_review.dart';
import 'consent_lab.dart';
import 'sandbox_queue.dart';

const _bg = Color(0xfff4f7f4),
    _border = Color(0xffdfe7df),
    _mint = Color(0xffe4f4e9),
    _amber = Color(0xff9b5f18);
IconData _channelIcon(String ch) => switch (ch) {
  'whatsapp' => Icons.chat_outlined,
  'instagram' => Icons.camera_alt_outlined,
  'email' => Icons.mail_outline,
  _ => Icons.notifications_outlined,
};
String _date(String raw) {
  final d = DateTime.tryParse(raw)?.toLocal();
  return d == null
      ? '—'
      : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

class CampaignsPage extends StatefulWidget {
  const CampaignsPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.api,
    required this.onLogout,
    this.readinessApi,
  });
  final Session session;
  final WorkspaceBackend workspace;
  final CampaignBackend api;
  final Future<void> Function() onLogout;
  final ReadinessBackend? readinessApi;
  @override
  State<CampaignsPage> createState() => _CampaignsPageState();
}

class _CampaignsPageState extends State<CampaignsPage> {
  late final c = CampaignController(
    widget.session,
    widget.workspace,
    widget.api,
  )..initialize();
  late final ReadinessBackend? readinessApi =
      widget.readinessApi ??
      (widget.api is HttpCampaignBackend
          ? HttpReadinessBackend(
              client: (widget.api as HttpCampaignBackend).client,
              origin: (widget.api as HttpCampaignBackend).origin,
            )
          : null);
  Future<void> showReadiness() async {
    final api = readinessApi, brand = c.brand;
    if (api == null || brand == null) return;
    final action = await openReadiness(
      context,
      api: api,
      session: widget.session,
      brand: brand.id,
      brandName: brand.name,
      originArea: 'campaigns',
    );
    if (!mounted || c.brand?.id != brand.id || action == null) return;
    if (action == 'campaigns' || action == 'campaign_history') {
      await changeTab(action == 'campaign_history' ? 0 : 1);
    } else if (action == 'automations' || action == 'automation_history') {
      await navigate('/automacoes');
    }
  }

  final search = TextEditingController();
  int tab = 0;
  String filter = 'all';
  @override
  void initState() {
    super.initState();
    search.addListener(_search);
  }

  void _search() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    search.dispose();
    c.dispose();
    super.dispose();
  }

  void snack(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<bool> canLeave() async {
    if (c.writing || c.pending != null) {
      snack('Confirme o recibo antes de mudar de tela.');
      return false;
    }
    if (!c.dirty) return true;
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Descartar alterações?'),
            content: const Text('O planejamento ainda não foi salvo.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Continuar editando'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Descartar'),
              ),
            ],
          ),
        ) ==
        true;
  }

  Future<void> close() async {
    if (await canLeave() && mounted) c.close(discard: true);
  }

  Future<void> changeTab(int i) async {
    if (i == tab) return;
    if (await canLeave() && mounted) {
      c.close(discard: true);
      setState(() {
        tab = i;
        filter = 'all';
        search.clear();
      });
    }
  }

  Future<void> navigate(String path) async {
    if (path == '/campanhas') return;
    if (c.writing || c.pending != null) {
      await canLeave();
      return;
    }
    // Do not clear a draft/detail before a route actually replaces this page.
    await openDesktopDestination(
      context,
      path: path,
      currentPath: '/campanhas',
      session: widget.session,
      access: c.access,
      enabled: c.ready,
      confirmLeave: () async => await canLeave() && mounted && c.ready,
    );
  }

  Future<void> changeBrand() async {
    if (!await canLeave() || !mounted) return;
    final choice = await showModalBottomSheet<BrandChoice>(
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
    if (mounted && choice != null && choice.id != c.brand?.id) {
      c.close(discard: true);
      search.clear();
      await c.initialize(choice);
    }
  }

  Future<void> confirmSave({bool? archived}) async {
    final p = c.draft;
    if (p == null ||
        !c.editable ||
        (!c.dirty && archived == null) ||
        !p.valid) {
      return;
    }
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          archived == true
              ? 'Arquivar planejamento?'
              : archived == false
              ? 'Restaurar planejamento?'
              : 'Salvar planejamento?',
        ),
        content: Text(
          '“${p.title}” • ${p.blocks.length} blocos. Este registro não é enviado ao motor de campanhas, não contém destinatários ativos e não dispara mensagens.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirmar registro'),
          ),
        ],
      ),
    );
    if (yes == true &&
        mounted &&
        c.draft?.id == p.id &&
        c.draft?.version == p.version) {
      if (archived != null) c.edit(p.copy(archived: archived));
      await c.save();
    }
  }

  Widget panel(
    Widget child, {
    Color color = Colors.white,
    EdgeInsets padding = const EdgeInsets.all(16),
  }) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: color,
      border: Border.all(color: _border),
      borderRadius: BorderRadius.circular(18),
    ),
    child: child,
  );
  Widget title(String text, [String? subtitle]) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        text,
        style: const TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w800,
          height: 1.2,
        ),
      ),
      if (subtitle != null) ...[
        const SizedBox(height: 4),
        Text(subtitle, style: const TextStyle(color: muted, fontSize: 12)),
      ],
    ],
  );
  Widget notice(
    String text, {
    IconData icon = Icons.info_outline,
    Color color = _mint,
  }) => panel(
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: emerald, size: 19),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text, style: const TextStyle(fontSize: 12, height: 1.4)),
        ),
      ],
    ),
    color: color,
    padding: const EdgeInsets.all(12),
  );
  Widget heading(bool compact) => Container(
    color: Colors.white,
    padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 24, vertical: 10),
    child: Row(
      children: [
        IconButton(
          tooltip: 'Voltar ao assistente',
          onPressed: () => navigate('/assistente'),
          icon: const Icon(Icons.arrow_back),
        ),
        const SizedBox(width: 6),
        const Icon(Icons.campaign_outlined, color: emerald),
        const SizedBox(width: 9),
        const Expanded(
          child: Text(
            'Campanhas',
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
          ),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: compact ? 150 : 270),
          child: TextButton.icon(
            onPressed: c.writing ? null : changeBrand,
            icon: const Icon(Icons.business_outlined, size: 17),
            label: Text(
              c.brand?.name ?? 'Organização',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        if (!compact)
          IconButton(
            tooltip: 'Sair',
            onPressed: () async {
              if (await canLeave()) {
                c.close(discard: true);
                await widget.onLogout();
              }
            },
            icon: const Icon(Icons.logout),
          ),
      ],
    ),
  );
  Widget skeleton() => ListView(
    padding: const EdgeInsets.all(18),
    children: [
      for (var i = 0; i < 6; i++)
        Container(
          height: i == 0 ? 44 : 90,
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: i == 0 ? _border : Colors.white,
            borderRadius: BorderRadius.circular(16),
          ),
          padding: const EdgeInsets.all(14),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(width: 160, height: 16, color: _border),
          ),
        ),
    ],
  );
  Widget metric(String name, String val, IconData icon) => panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 19, color: emerald),
        const SizedBox(height: 8),
        Text(
          val,
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
        ),
        Text(name, style: const TextStyle(fontSize: 11, color: muted)),
      ],
    ),
    padding: const EdgeInsets.all(12),
  );
  Widget listBody() {
    final q = search.text.trim().toLowerCase(),
        history = c.history
            .where(
              (x) =>
                  (filter == 'all' || x.status == filter) &&
                  x.title.toLowerCase().contains(q),
            )
            .toList(),
        plans = c.plans
            .where(
              (x) =>
                  (filter == 'all' || (filter == 'archived') == x.archived) &&
                  x.title.toLowerCase().contains(q),
            )
            .toList();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        title(
          'Central de campanhas',
          'Histórico registrado e planejamento multicanal',
        ),
        if (readinessApi != null) ...[
          const SizedBox(height: 12),
          ReadinessEntry(onTap: c.writing ? null : showReadiness),
        ],
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: metric(
                'No histórico',
                c.snapshot?.historyAvailable == true
                    ? '${c.history.length}${c.historyMore ? '+' : ''}'
                    : '—',
                Icons.insights_outlined,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: metric(
                'Registros de plano',
                c.snapshot?.plansAvailable == true
                    ? '${c.plans.length}${c.plansMore ? '+' : ''}'
                    : '—',
                Icons.dashboard_customize_outlined,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        SegmentedButton<int>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(
              value: 0,
              label: Text('Histórico'),
              icon: Icon(Icons.history),
            ),
            ButtonSegment(
              value: 1,
              label: Text('Planejamentos'),
              icon: Icon(Icons.edit_note),
            ),
          ],
          selected: {tab},
          onSelectionChanged: c.writing ? null : (v) => changeTab(v.first),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: search,
          decoration: const InputDecoration(
            hintText: 'Buscar nos registros carregados',
            prefixIcon: Icon(Icons.search),
          ),
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          initialValue: filter,
          key: ValueKey('filter-$tab'),
          decoration: const InputDecoration(labelText: 'Estado', isDense: true),
          items: [
            const DropdownMenuItem(value: 'all', child: Text('Todos')),
            if (tab == 0)
              for (final v in campaignStatuses.entries)
                DropdownMenuItem(value: v.key, child: Text(v.value))
            else ...const [
              DropdownMenuItem(value: 'active', child: Text('Em planejamento')),
              DropdownMenuItem(value: 'archived', child: Text('Arquivados')),
            ],
          ],
          onChanged: (v) => setState(() => filter = v ?? 'all'),
        ),
        const SizedBox(height: 12),
        if (tab == 1)
          FilledButton.icon(
            onPressed: c.editable && !c.blocked ? c.create : null,
            icon: const Icon(Icons.add),
            label: const Text('Novo planejamento'),
          ),
        if (c.error != null) ...[
          const SizedBox(height: 10),
          notice(c.error!, icon: Icons.error_outline, color: Colors.white),
        ],
        if (c.loading) const LinearProgressIndicator(),
        if (c.snapshot == null && !c.loading) ...[
          const SizedBox(height: 10),
          OutlinedButton(
            onPressed: c.load,
            child: const Text('Tentar novamente'),
          ),
        ],
        const SizedBox(height: 10),
        if (tab == 0 && c.snapshot?.historyAvailable != true)
          notice('Histórico indisponível. Não há métricas confirmadas.'),
        if (tab == 1 && c.snapshot?.plansAvailable != true)
          notice('Armazenamento de planejamento ainda indisponível.'),
        if (tab == 1 && c.snapshot?.enabled != true)
          notice(
            'A edição depende de habilitação do piloto para esta organização.',
          ),
        if (tab == 0 && c.snapshot?.historyAvailable == true && history.isEmpty)
          notice('Nenhuma campanha nos registros carregados.'),
        if (tab == 1 && c.snapshot?.plansAvailable == true && plans.isEmpty)
          notice('Nenhum planejamento nesta seleção.'),
        for (final r in tab == 0 ? history : <CampaignRecord>[]) ...[
          panel(
            InkWell(
              onTap: !c.blocked ? () => c.selectHistory(r) : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          r.title,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                      const Icon(Icons.chevron_right, size: 19, color: muted),
                    ],
                  ),
                  const SizedBox(height: 7),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      _pill(
                        campaignStatuses[r.status]!,
                        r.status == 'running' ? _mint : const Color(0xfff0f1ef),
                      ),
                      Text(
                        _date(r.created),
                        style: const TextStyle(fontSize: 12, color: muted),
                      ),
                    ],
                  ),
                  const SizedBox(height: 9),
                  Text(
                    '${r.counters['sent_count'] ?? '—'} enviados   •   ${r.counters['replied_count'] ?? '—'} respostas',
                    style: const TextStyle(fontSize: 12, color: muted),
                  ),
                ],
              ),
            ),
            color: c.selected?.record.id == r.id ? _mint : Colors.white,
          ),
          const SizedBox(height: 9),
        ],
        for (final r in tab == 1 ? plans : <PlanSummary>[]) ...[
          panel(
            InkWell(
              onTap: !c.blocked ? () => c.selectPlan(r) : null,
              child: Row(
                children: [
                  const Icon(Icons.edit_note, color: emerald, size: 25),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          r.title,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        Text(
                          '${r.blockCount} blocos • v${r.version} • ${r.archived ? 'Arquivado' : 'Planejamento'}',
                          style: const TextStyle(fontSize: 12, color: muted),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, size: 20),
                ],
              ),
            ),
            color: c.draft?.id == r.id ? _mint : Colors.white,
          ),
          const SizedBox(height: 9),
        ],
        if (tab == 0 && c.historyMore || tab == 1 && c.plansMore)
          OutlinedButton(
            onPressed: c.loading
                ? null
                : () => c.load(appendHistory: tab == 0, appendPlans: tab == 1),
            child: const Text('Carregar mais'),
          ),
        OutlinedButton.icon(
          onPressed: c.loading ? null : () => c.load(),
          icon: const Icon(Icons.refresh),
          label: const Text('Atualizar registros'),
        ),
      ],
    );
  }

  Widget _pill(String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      label,
      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
    ),
  );
  Widget detail(CampaignDetail d, bool compact) => ListView(
    padding: const EdgeInsets.all(18),
    children: [
      if (compact)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: close,
            icon: const Icon(Icons.arrow_back),
            label: const Text('Voltar às campanhas'),
          ),
        ),
      title(
        d.record.title,
        'Histórico • ${campaignStatuses[d.record.status]} • ${_date(d.record.created)}',
      ),
      const SizedBox(height: 12),
      notice(
        'Histórico legado: confirmação de entrega indisponível. Nenhuma ação de disparo nesta tela.',
      ),
      const SizedBox(height: 12),
      LayoutBuilder(
        builder: (context, box) {
          final columns = box.maxWidth >= 850
              ? 5
              : box.maxWidth >= 550
              ? 3
              : 2;
          return Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final e in campaignCounters.entries)
                SizedBox(
                  width: (box.maxWidth - 10 * (columns - 1)) / columns,
                  child: metric(
                    e.value,
                    '${d.record.counters[e.key] ?? '—'}',
                    Icons.analytics_outlined,
                  ),
                ),
            ],
          );
        },
      ),
      const SizedBox(height: 8),
      const Text(
        '* O contador de entrega do legado pode incluir envios sem recibo de entrega.',
        style: TextStyle(fontSize: 11, color: muted),
      ),
      const SizedBox(height: 15),
      title(
        'Indicadores de resposta',
        'Proporções históricas; taxas de entrega dependem de comprovação.',
      ),
      const SizedBox(height: 10),
      LayoutBuilder(
        builder: (context, box) {
          final columns = box.maxWidth >= 850 ? 4 : 2;
          final ratios = [
            ('Entrega / envio', 'delivered_count', 'sent_count'),
            ('Leitura / entrega', 'read_count', 'delivered_count'),
            ('Resposta / entrega', 'replied_count', 'delivered_count'),
            ('Descadastro / envio', 'opted_out_count', 'sent_count'),
          ];
          return Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final r in ratios)
                SizedBox(
                  width: (box.maxWidth - 10 * (columns - 1)) / columns,
                  child: panel(
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          r.$1,
                          style: const TextStyle(color: muted, fontSize: 12),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          d.record.rate(r.$2, r.$3) == null
                              ? '—'
                              : '${(d.record.rate(r.$2, r.$3)! * 100).toStringAsFixed(1).replaceAll('.', ',')}%',
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        if (d.record.rate(r.$2, r.$3) != null) ...[
                          const SizedBox(height: 8),
                          LinearProgressIndicator(
                            value: d.record.rate(r.$2, r.$3),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            '${d.record.counters[r.$2]} de ${d.record.counters[r.$3]}',
                            style: const TextStyle(fontSize: 11, color: muted),
                          ),
                        ] else
                          Text(
                            r.$2 == 'delivered_count' ||
                                    r.$3 == 'delivered_count'
                                ? 'Entrega não verificada'
                                : 'Base ausente ou inconsistente',
                            style: const TextStyle(fontSize: 11, color: muted),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
      const SizedBox(height: 15),
      title(
        'Composição registrada',
        d.record.usesAI
            ? 'IA registrada no legado • somente consulta'
            : 'Composição manual • somente consulta',
      ),
      if (d.record.scheduled.isNotEmpty)
        Text('Agendamento registrado: ${_date(d.record.scheduled)}'),
      const SizedBox(height: 12),
      if (d.template.isNotEmpty) panel(Text(d.template)),
      for (final b in d.blocks) ...[
        const SizedBox(height: 8),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${campaignChannels[b['channel']]}  •  ${campaignTypeLabels[b['actionType']]}',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  color: emerald,
                ),
              ),
              const SizedBox(height: 7),
              Text(b['content'] as String),
              const SizedBox(height: 5),
              const Text(
                'Configuração e destinatários não expostos.',
                style: TextStyle(fontSize: 11, color: muted),
              ),
            ],
          ),
        ),
      ],
      if (d.omitted > 0)
        Text('${d.omitted} blocos não projetados neste histórico.'),
    ],
  );
  Widget field(
    String label,
    String value,
    ValueChanged<String> change, {
    int max = 800,
    int lines = 1,
    Key? key,
    String? hint,
    bool enabled = true,
  }) => TextFormField(
    key: key,
    initialValue: value,
    enabled: enabled,
    maxLength: max,
    maxLines: lines,
    onChanged: change,
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      counterText: '',
      alignLabelWithHint: lines > 1,
    ),
  );
  void updateBlock(CampaignPlan p, CampaignBlock b) {
    c.edit(p.copy(blocks: [for (final x in p.blocks) x.id == b.id ? b : x]));
  }

  Widget blockEditor(CampaignPlan p, CampaignBlock b, int index, bool enabled) {
    final options = b.needsOptions;
    return panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _mint,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${index + 1}'.padLeft(2, '0'),
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: emerald,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${campaignChannels[b.channel]} • ${campaignTypeLabels[b.type]}',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              IconButton(
                tooltip: 'Subir bloco ${index + 1}',
                onPressed: enabled && index > 0
                    ? () {
                        final all = [...p.blocks];
                        all.removeAt(index);
                        all.insert(index - 1, b);
                        c.edit(p.copy(blocks: all));
                      }
                    : null,
                icon: const Icon(Icons.keyboard_arrow_up),
              ),
              IconButton(
                tooltip: 'Descer bloco ${index + 1}',
                onPressed: enabled && index < p.blocks.length - 1
                    ? () {
                        final all = [...p.blocks];
                        all.removeAt(index);
                        all.insert(index + 1, b);
                        c.edit(p.copy(blocks: all));
                      }
                    : null,
                icon: const Icon(Icons.keyboard_arrow_down),
              ),
              IconButton(
                tooltip: 'Remover bloco ${index + 1}',
                onPressed: enabled && p.blocks.length > 1
                    ? () => c.edit(
                        p.copy(
                          blocks: p.blocks.where((x) => x.id != b.id).toList(),
                        ),
                      )
                    : null,
                icon: const Icon(Icons.delete_outline, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, box) {
              final channel = DropdownButtonFormField<String>(
                key: ValueKey('${b.id}-channel'),
                initialValue: b.channel,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Canal',
                  isDense: true,
                ),
                items: [
                  for (final e in campaignChannels.entries)
                    DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: enabled
                    ? (v) {
                        if (v != null && v != b.channel) {
                          updateBlock(
                            p,
                            b.copy(
                              channel: v,
                              type: campaignTypes[v]!.first,
                              options: [],
                            ),
                          );
                        }
                      }
                    : null,
              );
              final type = DropdownButtonFormField<String>(
                key: ValueKey('${b.id}-${b.channel}-type'),
                initialValue: b.type,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Formato',
                  isDense: true,
                ),
                items: [
                  for (final t in campaignTypes[b.channel]!)
                    DropdownMenuItem(
                      value: t,
                      child: Text(campaignTypeLabels[t]!),
                    ),
                ],
                onChanged: enabled
                    ? (v) {
                        if (v != null && v != b.type) {
                          updateBlock(p, b.copy(type: v, options: []));
                        }
                      }
                    : null,
              );
              return box.maxWidth < 340
                  ? Column(children: [channel, const SizedBox(height: 9), type])
                  : Row(
                      children: [
                        Expanded(child: channel),
                        const SizedBox(width: 9),
                        Expanded(child: type),
                      ],
                    );
            },
          ),
          const SizedBox(height: 12),
          field(
            b.media
                ? 'Descrição da mídia planejada'
                : b.type == 'deeplink'
                ? 'Destino interno planejado'
                : b.type == 'divider'
                ? 'Descrição opcional'
                : 'Conteúdo da mensagem',
            b.content,
            (x) => updateBlock(p, b.copy(content: x)),
            max: 1600,
            lines: 3,
            key: ValueKey('${p.id}-${p.version}-${b.id}-content'),
            enabled: enabled,
            hint: b.media
                ? 'Arquivo a selecionar na homologação'
                : b.type == 'deeplink'
                ? 'Ex.: tela de pedidos'
                : 'Olá, {{nome}}!',
          ),
          if (options) ...[
            const SizedBox(height: 10),
            field(
              'Opções (uma por linha)',
              b.options.join('\n'),
              (x) => updateBlock(
                p,
                b.copy(
                  options: x
                      .split('\n')
                      .map((s) => s.trim())
                      .where((s) => s.isNotEmpty)
                      .toList(),
                ),
              ),
              lines: 3,
              max: 810,
              key: ValueKey('${p.id}-${p.version}-${b.id}-${b.type}-options'),
              enabled: enabled,
            ),
            Text(
              'De ${b.optionMin} a ${b.optionMax} opções, até 80 caracteres cada.',
              style: const TextStyle(fontSize: 11, color: muted),
            ),
          ],
          if (!b.valid)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'Complete os campos deste bloco.',
                style: TextStyle(color: _amber, fontSize: 11),
              ),
            ),
        ],
      ),
      padding: const EdgeInsets.all(13),
    );
  }

  Widget preview(CampaignPlan p) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      title(
        'Prévia da sequência',
        'Exemplos fictícios; sem renderizar mídia ou links externos.',
      ),
      const SizedBox(height: 12),
      for (final b in p.blocks) ...[
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(_channelIcon(b.channel), size: 20, color: emerald),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      campaignChannels[b.channel]!,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  _pill(campaignTypeLabels[b.type]!, _mint),
                ],
              ),
              const SizedBox(height: 12),
              if (b.media)
                Container(
                  height: 78,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _bg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.image_outlined,
                    color: muted,
                    size: 32,
                  ),
                ),
              if (b.type == 'divider') const Divider(),
              if (b.preview.isNotEmpty) Text(b.preview),
              for (final op in b.options)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 7),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: _mint,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    op,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: emerald,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
      ],
    ],
  );
  Future<void> configureStrategy(CampaignPlan p) async {
    final current = p.strategy;
    final tomorrow = DateTime.now()
        .add(const Duration(days: 1))
        .toIso8601String()
        .substring(0, 10);
    var segment = current?.segment ?? 'opted_in_customers';
    var zone = current?.timezone ?? 'America/Fortaleza';
    var date = current?.date ?? tomorrow;
    var time = current?.time ?? '09:00';
    var cap = '${current?.audienceCap ?? 100}';
    var daily = '${current?.dailyCap ?? 25}';
    final result = await showDialog<CampaignStrategy>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) {
          final candidate = CampaignStrategy(
            segment: segment,
            date: date,
            time: time,
            timezone: zone,
            audienceCap: int.tryParse(cap) ?? 0,
            dailyCap: int.tryParse(daily) ?? 0,
          );
          return AlertDialog(
            title: const Text('Público, agenda e limites'),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Defina a intenção da campanha. Nenhum contato será selecionado e nada será agendado.',
                    ),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<String>(
                      initialValue: segment,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Segmento pretendido',
                      ),
                      items: [
                        for (final e in campaignSegments.entries)
                          DropdownMenuItem(
                            value: e.key,
                            child: Text(
                              e.value,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) setModal(() => segment = v);
                      },
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: zone,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Fuso horário',
                      ),
                      items: [
                        for (final e in campaignZones.entries)
                          DropdownMenuItem(value: e.key, child: Text(e.value)),
                      ],
                      onChanged: (v) {
                        if (v != null) setModal(() => zone = v);
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      initialValue: date,
                      keyboardType: TextInputType.datetime,
                      maxLength: 10,
                      decoration: const InputDecoration(
                        labelText: 'Data pretendida (AAAA-MM-DD)',
                        counterText: '',
                      ),
                      onChanged: (v) => setModal(() => date = v.trim()),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      initialValue: time,
                      keyboardType: TextInputType.datetime,
                      maxLength: 5,
                      decoration: const InputDecoration(
                        labelText: 'Horário local (HH:mm)',
                        counterText: '',
                      ),
                      onChanged: (v) => setModal(() => time = v.trim()),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      initialValue: cap,
                      keyboardType: TextInputType.number,
                      maxLength: 5,
                      decoration: const InputDecoration(
                        labelText: 'Teto total de pessoas',
                        counterText: '',
                        helperText: '1 a 10.000; não seleciona pessoas.',
                      ),
                      onChanged: (v) => setModal(() => cap = v),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      initialValue: daily,
                      keyboardType: TextInputType.number,
                      maxLength: 5,
                      decoration: const InputDecoration(
                        labelText: 'Teto diário de pessoas',
                        counterText: '',
                      ),
                      onChanged: (v) => setModal(() => daily = v),
                    ),
                    const SizedBox(height: 16),
                    notice(
                      candidate.valid
                          ? 'No mínimo ${candidate.minimumDays} dia(s) para alcançar o teto, antes de restrições de canal e consentimento.'
                          : 'Preencha data e horário válidos e um teto diário entre 1 e o total.',
                      icon: Icons.calendar_today_outlined,
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: candidate.valid
                    ? () => Navigator.pop(ctx, candidate)
                    : null,
                child: const Text('Aplicar planejamento'),
              ),
            ],
          );
        },
      ),
    );
    if (mounted &&
        result != null &&
        c.draft?.id == p.id &&
        c.draft?.version == p.version &&
        c.editable) {
      c.edit(c.draft!.copy(strategy: result));
    }
  }

  Widget strategyCard(CampaignPlan p, bool enabled) {
    final s = p.strategy;
    return panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.event_available_outlined, color: emerald),
              const SizedBox(width: 8),
              Expanded(
                child: title('Plano de alcance', 'Público, agenda e ritmo'),
              ),
              IconButton(
                tooltip: 'Configurar plano de alcance',
                onPressed: enabled ? () => configureStrategy(p) : null,
                icon: const Icon(Icons.tune),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (s == null) ...[
            const Text(
              'Sem plano de alcance. Defina o segmento, a data e os tetos antes de revisar a sequência.',
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: enabled ? () => configureStrategy(p) : null,
              icon: const Icon(Icons.add),
              label: const Text('Definir alcance'),
            ),
          ] else ...[
            _pill(campaignSegments[s.segment]!, _mint),
            const SizedBox(height: 10),
            Text(
              '${s.date.split('-').reversed.join('/')} às ${s.time} • ${campaignZones[s.timezone]}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              '${s.audienceCap} pessoas no total • ${s.dailyCap}/dia • mínimo de ${s.minimumDays} dia(s)',
            ),
            const SizedBox(height: 10),
            Text(
              'Teto teórico: ${p.personTouchBlocks * s.audienceCap} etapas de contato no total • ${p.socialBlocks} etapas Instagram não-Direct (sem estimativa de alcance).',
              style: const TextStyle(color: muted, fontSize: 12),
            ),
          ],
          const SizedBox(height: 10),
          const Divider(),
          const Text(
            'Obrigatório antes de enviar',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          for (final msg in [
            'Consentimento individual e descadastro',
            'Conta e limite de cada canal',
            'Revisão humana e autorização de envio',
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  const Icon(Icons.lock_outline, size: 16, color: _amber),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(msg, style: const TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ),
          const Text(
            'Planejamento não é agendamento. Revise o público na versão salva.',
            style: TextStyle(fontSize: 11, color: muted),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed:
                  s != null &&
                      p.version > 0 &&
                      !p.archived &&
                      c.ready &&
                      !c.dirty &&
                      !c.writing &&
                      !c.stale &&
                      c.pending == null
                  ? () => showDialog<void>(
                      context: context,
                      builder: (_) => AudienceReviewDialog(
                        api: widget.api,
                        session: widget.session,
                        brand: c.brand!.id,
                        plan: p,
                      ),
                    )
                  : null,
              icon: const Icon(Icons.people_alt_outlined),
              label: const Text('Revisar público elegível'),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed:
                  s != null &&
                      p.version > 0 &&
                      !p.archived &&
                      c.ready &&
                      !c.dirty &&
                      !c.writing &&
                      !c.stale &&
                      c.pending == null
                  ? () => showDialog<void>(
                      context: context,
                      builder: (_) => SandboxQueueDialog(
                        api: widget.api,
                        session: widget.session,
                        brand: c.brand!.id,
                        plan: p,
                      ),
                    )
                  : null,
              icon: const Icon(Icons.playlist_play),
              label: const Text('Laboratório de fila'),
            ),
          ),
          if (widget.api is ConsentLabBackend) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed:
                    s != null &&
                        p.version > 0 &&
                        !p.archived &&
                        c.ready &&
                        !c.dirty &&
                        !c.writing &&
                        !c.stale &&
                        c.pending == null
                    ? () => openConsentLab(
                        context,
                        api: widget.api as ConsentLabBackend,
                        session: widget.session,
                        brand: c.brand!.id,
                        plan: p,
                      )
                    : null,
                icon: const Icon(Icons.verified_user_outlined),
                label: const Text('Consentimento e canais'),
              ),
            ),
          ],
          if (s != null && (p.version == 0 || c.dirty))
            const Text(
              'Salve a versão atual para conferir a elegibilidade.',
              style: TextStyle(fontSize: 11, color: muted),
            ),
        ],
      ),
    );
  }

  Widget composer(CampaignPlan p, bool compact) {
    final enabled = c.editable && !p.archived;
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final side = box.maxWidth >= 760;
              final editor = ListView(
                key: const PageStorageKey('campaign-editor'),
                padding: const EdgeInsets.all(18),
                children: [
                  if (compact)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: close,
                        icon: const Icon(Icons.arrow_back),
                        label: const Text('Voltar aos planejamentos'),
                      ),
                    ),
                  title(
                    p.version == 0 ? 'Novo planejamento' : p.title,
                    '${p.version == 0 ? 'Em edição' : 'Versão ${p.version}'} • ${p.archived ? 'Arquivado' : 'Não enviável'}',
                  ),
                  const SizedBox(height: 12),
                  notice(
                    'Planeje os conteúdos sem conectar canais, selecionar destinatários ou ativar disparos. IA permanece desligada.',
                    icon: Icons.shield_outlined,
                  ),
                  if (c.error != null) ...[
                    const SizedBox(height: 10),
                    notice(
                      c.error!,
                      icon: Icons.error_outline,
                      color: Colors.white,
                    ),
                  ],
                  if (c.info != null) ...[
                    const SizedBox(height: 10),
                    notice(c.info!, icon: Icons.verified_outlined),
                  ],
                  const SizedBox(height: 13),
                  panel(
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        title(
                          'Estratégia',
                          'Defina o objetivo antes de compor a sequência.',
                        ),
                        const SizedBox(height: 12),
                        field(
                          'Nome da campanha',
                          p.title,
                          (x) => c.edit(p.copy(title: x)),
                          key: ValueKey('${p.id}-${p.version}-name'),
                          max: 120,
                          enabled: enabled,
                        ),
                        const SizedBox(height: 10),
                        field(
                          'Objetivo',
                          p.goal,
                          (x) => c.edit(p.copy(goal: x)),
                          key: ValueKey('${p.id}-${p.version}-goal'),
                          lines: 2,
                          enabled: enabled,
                          hint:
                              'Ex.: apresentar a coleção às pessoas que optaram por receber novidades',
                        ),
                        const SizedBox(height: 10),
                        field(
                          'Público pretendido (sem dados pessoais)',
                          p.audience,
                          (x) => c.edit(p.copy(audience: x)),
                          key: ValueKey('${p.id}-${p.version}-audience'),
                          lines: 2,
                          enabled: enabled,
                          hint: 'Ex.: clientes com consentimento a confirmar',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  strategyCard(p, enabled),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: title(
                          'Sequência',
                          '${p.blocks.length} de 20 blocos • ordem de planejamento',
                        ),
                      ),
                      IconButton(
                        tooltip: 'Prévia da campanha',
                        onPressed: () => showDialog(
                          context: context,
                          builder: (ctx) => Dialog(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 520),
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.all(18),
                                child: Column(
                                  children: [
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: IconButton(
                                        tooltip: 'Fechar prévia',
                                        onPressed: () => Navigator.pop(ctx),
                                        icon: const Icon(Icons.close),
                                      ),
                                    ),
                                    preview(p),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        icon: const Icon(Icons.visibility_outlined),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  for (int i = 0; i < p.blocks.length; i++) ...[
                    KeyedSubtree(
                      key: ValueKey(p.blocks[i].id),
                      child: blockEditor(p, p.blocks[i], i, enabled),
                    ),
                    const SizedBox(height: 10),
                  ],
                  OutlinedButton.icon(
                    onPressed: enabled && p.blocks.length < 20
                        ? () => c.edit(
                            p.copy(
                              blocks: [
                                ...p.blocks,
                                CampaignBlock(
                                  id: newCampaignId(),
                                  channel: 'whatsapp',
                                  type: 'text',
                                ),
                              ],
                            ),
                          )
                        : null,
                    icon: const Icon(Icons.add),
                    label: const Text('Adicionar bloco'),
                  ),
                  if (!side) ...[const SizedBox(height: 20), preview(p)],
                ],
              );
              if (!side) return editor;
              final width = box.maxWidth >= 1020 ? 320.0 : 270.0;
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: editor),
                  const VerticalDivider(width: 1),
                  SizedBox(
                    width: width,
                    child: ColoredBox(
                      color: Colors.white,
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(15),
                        child: preview(p),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        Container(
          color: Colors.white,
          padding: const EdgeInsets.all(12),
          child: c.pending != null
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (c.writing) const LinearProgressIndicator(),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton(
                          onPressed: c.writing ? null : c.reconcile,
                          child: const Text('Verificar salvamento'),
                        ),
                        OutlinedButton(
                          onPressed: c.writing ? null : c.retry,
                          child: const Text('Repetir mesma operação'),
                        ),
                      ],
                    ),
                  ],
                )
              : Row(
                  children: [
                    if (p.version > 0 && !c.dirty)
                      OutlinedButton(
                        onPressed: c.editable
                            ? () => confirmSave(archived: !p.archived)
                            : null,
                        child: Text(p.archived ? 'Restaurar' : 'Arquivar'),
                      )
                    else
                      OutlinedButton(
                        onPressed: c.writing ? null : close,
                        child: const Text('Descartar'),
                      ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: enabled && c.dirty && p.valid
                            ? () => confirmSave()
                            : null,
                        icon: const Icon(Icons.save_outlined),
                        label: const Text('Salvar planejamento'),
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) {
      final mobile = MediaQuery.sizeOf(context).width < 720;
      final hasDetail = c.draft != null || c.selected != null || c.opening;
      return PopScope(
        canPop: !c.blocked && !hasDetail,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) close();
        },
        child: Scaffold(
          backgroundColor: _bg,
          body: SafeArea(
            child: Column(
              children: [
                heading(mobile),
                const Divider(height: 1),
                Expanded(
                  child: DesktopMenuFrame(
                    currentPath: '/campanhas',
                    access: c.access,
                    enabled: !c.writing,
                    onPath: navigate,
                    child: c.initializing
                        ? skeleton()
                        : !c.ready
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.campaign_outlined,
                                    size: 48,
                                    color: muted,
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    c.error ??
                                        'Campanhas indisponíveis para esta organização.',
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 15),
                                  FilledButton(
                                    onPressed: c.expired
                                        ? widget.onLogout
                                        : () => c.initialize(),
                                    child: Text(
                                      c.expired
                                          ? 'Entrar novamente'
                                          : 'Tentar novamente',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : LayoutBuilder(
                            builder: (context, box) {
                              final split = box.maxWidth >= 900;
                              final content = c.opening
                                  ? skeleton()
                                  : c.draft != null
                                  ? composer(c.draft!, !split)
                                  : c.selected != null
                                  ? detail(c.selected!, !split)
                                  : Center(
                                      child: Padding(
                                        padding: const EdgeInsets.all(24),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(
                                              Icons.campaign_outlined,
                                              size: 52,
                                              color: emerald,
                                            ),
                                            const SizedBox(height: 12),
                                            const Text(
                                              'Selecione uma campanha ou planejamento',
                                              style: TextStyle(
                                                fontSize: 18,
                                                fontWeight: FontWeight.w800,
                                              ),
                                              textAlign: TextAlign.center,
                                            ),
                                            const SizedBox(height: 8),
                                            const Text(
                                              'Revise o histórico e organize o próximo conteúdo em segurança.',
                                              style: TextStyle(color: muted),
                                              textAlign: TextAlign.center,
                                            ),
                                            if (c.snapshot?.enabled ==
                                                true) ...[
                                              const SizedBox(height: 16),
                                              FilledButton.icon(
                                                onPressed: () async {
                                                  await changeTab(1);
                                                  if (mounted) c.create();
                                                },
                                                icon: const Icon(Icons.add),
                                                label: const Text(
                                                  'Criar planejamento',
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    );
                              if (!split) {
                                return hasDetail ? content : listBody();
                              }
                              return Row(
                                children: [
                                  SizedBox(width: 360, child: listBody()),
                                  const VerticalDivider(width: 1),
                                  Expanded(child: content),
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
    },
  );
}
