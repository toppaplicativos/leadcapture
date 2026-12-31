import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';
import 'controller.dart';
import 'graph.dart';

const _bg = Color(0xfff4f7f4),
    _border = Color(0xffdfe7df),
    _mint = Color(0xffe4f4e9),
    _warn = Color(0xff9b5f18);
const _states = {
  'draft': 'Rascunho legado',
  'active': 'Ativo',
  'paused': 'Pausado',
  'unknown': 'Não confirmado',
};
String _date(String raw) {
  final d = DateTime.tryParse(raw)?.toLocal();
  return d == null
      ? '—'
      : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

class FlowsPage extends StatefulWidget {
  const FlowsPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.api,
    required this.onLogout,
  });
  final Session session;
  final WorkspaceBackend workspace;
  final FlowBackend api;
  final Future<void> Function() onLogout;
  @override
  State<FlowsPage> createState() => _FlowsPageState();
}

class _FlowsPageState extends State<FlowsPage> {
  late final c = FlowController(widget.session, widget.workspace, widget.api)
    ..initialize();
  final search = TextEditingController();
  int tab = 0;
  @override
  void initState() {
    super.initState();
    search.addListener(redraw);
  }

  void redraw() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    search.dispose();
    c.dispose();
    super.dispose();
  }

  void toast(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<bool> canLeave() async {
    if (c.writing || c.pending != null) {
      toast('Confirme o recibo antes de sair.');
      return false;
    }
    if (!c.dirty) return true;
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Descartar o desenho não salvo?'),
            content: const Text(
              'As alterações locais deste planejamento serão descartadas.',
            ),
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
    if (tab == i) return;
    if (await canLeave() && mounted) {
      c.close(discard: true);
      setState(() {
        tab = i;
        search.clear();
      });
    }
  }

  Future<void> navigate(String path) async {
    if (path == '/fluxos') return;
    if (c.writing || c.pending != null) {
      await canLeave();
      return;
    }
    // Do not clear a draft/detail before a route actually replaces this page.
    await openDesktopDestination(
      context,
      path: path,
      currentPath: '/fluxos',
      session: widget.session,
      access: c.access,
      enabled: c.ready,
      confirmLeave: () async => await canLeave() && mounted && c.ready,
    );
  }

  Future<void> brand() async {
    if (!await canLeave() || !mounted) return;
    final b = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Organização')),
            for (final x in c.brands)
              ListTile(
                title: Text(x.name),
                leading: const Icon(Icons.business_outlined),
                enabled: x.available,
                trailing: x.id == c.brand?.id
                    ? const Icon(Icons.check, color: emerald)
                    : null,
                onTap: x.available ? () => Navigator.pop(ctx, x) : null,
              ),
          ],
        ),
      ),
    );
    if (mounted && b != null && b.id != c.brand?.id) {
      c.close(discard: true);
      search.clear();
      await c.initialize(b);
    }
  }

  Future<void> addNode() async {
    final p = c.draft;
    if (p == null || !c.editable || p.archived || p.graph.nodes.length >= 40) {
      return;
    }
    final n = await showModalBottomSheet<LabNode>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => FractionallySizedBox(
        heightFactor: .85,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 24),
          children: [
            title(
              'Biblioteca de blocos',
              'Escolha um bloco para adicionar ao desenho. Ações são apenas planejadas.',
            ),
            const SizedBox(height: 14),
            for (final group in flowTypes.entries.where(
              (e) => e.key != 'trigger',
            )) ...[
              Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 5),
                child: Text(
                  flowTypeLabels[group.key]!,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: nodeColor(group.key),
                  ),
                ),
              ),
              for (final sub in group.value)
                ListTile(
                  dense: true,
                  leading: Icon(
                    nodeIcon(group.key),
                    color: nodeColor(group.key),
                  ),
                  title: Text(flowSubtypeLabels[sub]!),
                  trailing: const Icon(Icons.add),
                  onTap: () =>
                      Navigator.pop(ctx, LabNode.create(group.key, sub)),
                ),
            ],
          ],
        ),
      ),
    );
    if (mounted && n != null && c.draft?.id == p.id) {
      c.add(n);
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
              ? 'Arquivar desenho?'
              : archived == false
              ? 'Restaurar desenho?'
              : 'Salvar desenho?',
        ),
        content: Text(
          '${p.title} • ${p.graph.nodes.length} blocos. O registro fica no laboratório, não publica e não executa o fluxo.${p.graph.problems.isEmpty ? '' : ' O grafo ainda tem pontos de revisão.'}',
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

  Future<void> simulate() async {
    final p = c.draft;
    if (p == null || !p.graph.structural || c.writing || c.pending != null) {
      return;
    }
    final scenario = await showDialog<JsonMap>(
      context: context,
      builder: (_) => const _ScenarioDialog(),
    );
    if (scenario != null && mounted && c.draft?.id == p.id) {
      await c.simulate(scenario);
      if (mounted && c.simulation != null) {
        final outcome = c.simulation!;
        Widget contents(BuildContext ctx) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: IconButton(
                tooltip: 'Fechar resultado',
                onPressed: () => Navigator.pop(ctx),
                icon: const Icon(Icons.close),
              ),
            ),
            result(outcome),
          ],
        );
        if (MediaQuery.sizeOf(context).width >= 720) {
          await showDialog(
            context: context,
            builder: (ctx) => Dialog(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: 660,
                  maxHeight: 650,
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(18),
                  child: contents(ctx),
                ),
              ),
            ),
          );
        } else {
          await showModalBottomSheet(
            context: context,
            showDragHandle: true,
            isScrollControlled: true,
            useSafeArea: true,
            builder: (ctx) => FractionallySizedBox(
              heightFactor: .87,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(18),
                child: contents(ctx),
              ),
            ),
          );
        }
      }
    }
  }

  Widget panel(
    Widget child, {
    Color color = Colors.white,
    EdgeInsets padding = const EdgeInsets.all(14),
  }) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: color,
      border: Border.all(color: _border),
      borderRadius: BorderRadius.circular(16),
    ),
    child: child,
  );
  Widget title(String a, [String? b]) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        a,
        style: const TextStyle(
          fontSize: 21,
          fontWeight: FontWeight.w800,
          height: 1.2,
        ),
      ),
      if (b != null) ...[
        const SizedBox(height: 5),
        Text(
          b,
          style: const TextStyle(fontSize: 12, color: muted, height: 1.4),
        ),
      ],
    ],
  );
  Widget notice(
    String msg, {
    Color color = _mint,
    IconData icon = Icons.info_outline,
  }) => panel(
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: emerald, size: 19),
        const SizedBox(width: 9),
        Expanded(
          child: Text(msg, style: const TextStyle(fontSize: 12, height: 1.4)),
        ),
      ],
    ),
    color: color,
    padding: const EdgeInsets.all(12),
  );
  Widget badge(String name, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Text(
      name,
      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
    ),
  );
  Widget top(bool compact) => Container(
    color: Colors.white,
    padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 20, vertical: 10),
    child: Row(
      children: [
        IconButton(
          tooltip: 'Voltar ao assistente',
          onPressed: () => navigate('/assistente'),
          icon: const Icon(Icons.arrow_back),
        ),
        const Icon(Icons.account_tree_outlined, color: emerald),
        const SizedBox(width: 7),
        const Expanded(
          child: Text(
            'Fluxos',
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
          ),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: compact ? 150 : 270),
          child: TextButton.icon(
            onPressed: brand,
            icon: const Icon(Icons.business_outlined, size: 18),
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
          height: i == 0 ? 46 : 90,
          margin: const EdgeInsets.only(bottom: 11),
          decoration: BoxDecoration(
            color: i == 0 ? _border : Colors.white,
            borderRadius: BorderRadius.circular(15),
          ),
          padding: const EdgeInsets.all(15),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(width: 160, height: 15, color: _border),
          ),
        ),
    ],
  );
  Widget list() {
    final q = search.text.toLowerCase().trim(),
        history = c.history
            .where((r) => r.title.toLowerCase().contains(q))
            .toList(),
        plans = c.plans
            .where((r) => r.title.toLowerCase().contains(q))
            .toList();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        title('Central de fluxos', 'Jornadas registradas e laboratório visual'),
        const SizedBox(height: 12),
        panel(
          Row(
            children: [
              const Icon(Icons.account_tree_outlined, color: emerald, size: 27),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${c.snapshot?.historyAvailable == true ? c.history.length : '—'} ${c.history.length == 1 ? 'fluxo carregado' : 'fluxos carregados'}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                    Text(
                      '${c.snapshot?.plansAvailable == true ? c.plans.length : '—'} ${c.plans.length == 1 ? 'desenho de laboratório' : 'desenhos de laboratório'}',
                      style: const TextStyle(fontSize: 12, color: muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SegmentedButton<int>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(
              value: 0,
              label: Text('Registrados'),
              icon: Icon(Icons.history),
            ),
            ButtonSegment(
              value: 1,
              label: Text('Laboratório'),
              icon: Icon(Icons.science_outlined),
            ),
          ],
          selected: {tab},
          onSelectionChanged: (v) => changeTab(v.first),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: search,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Buscar registros carregados',
          ),
        ),
        const SizedBox(height: 12),
        if (tab == 1)
          FilledButton.icon(
            onPressed: c.editable && !c.blocked ? c.create : null,
            icon: const Icon(Icons.add),
            label: const Text('Novo desenho'),
          ),
        if (c.loading) const LinearProgressIndicator(),
        if (c.error != null) ...[
          notice(c.error!, color: Colors.white, icon: Icons.error_outline),
          const SizedBox(height: 8),
        ],
        if (tab == 0 && c.snapshot?.historyAvailable != true)
          notice('Fluxos de origem indisponíveis.'),
        if (tab == 1 && c.snapshot?.plansAvailable != true)
          notice('Armazenamento do laboratório indisponível.'),
        if (tab == 1 && c.snapshot?.editable != true)
          notice('Edição ainda não habilitada nesta organização.'),
        if (tab == 0 && c.snapshot?.historyAvailable == true && history.isEmpty)
          notice('Nenhum fluxo registrado nesta seleção.'),
        if (tab == 1 && c.snapshot?.plansAvailable == true && plans.isEmpty)
          notice('Nenhum desenho nesta seleção.'),
        const SizedBox(height: 8),
        for (final r in tab == 0 ? history : <FlowRecord>[]) ...[
          panel(
            InkWell(
              onTap: c.blocked ? null : () => c.openHistory(r.id),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.account_tree_outlined, color: emerald),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          r.title,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                      const Icon(Icons.chevron_right, color: muted),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 7,
                    runSpacing: 5,
                    children: [
                      badge(
                        _states[r.status]!,
                        r.status == 'active' ? _mint : const Color(0xffedf0ed),
                      ),
                      Text(
                        '${r.count ?? '—'} blocos • versão publicada ${r.version}',
                        style: const TextStyle(fontSize: 11, color: muted),
                      ),
                    ],
                  ),
                  if (r.description.isNotEmpty) ...[
                    const SizedBox(height: 7),
                    Text(
                      r.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: muted),
                    ),
                  ],
                ],
              ),
            ),
            color: c.historical?.record.id == r.id ? _mint : Colors.white,
          ),
          const SizedBox(height: 8),
        ],
        for (final r in tab == 1 ? plans : <FlowPlanSummary>[]) ...[
          panel(
            InkWell(
              onTap: c.blocked ? null : () => c.openPlan(r.id),
              child: Row(
                children: [
                  const Icon(Icons.edit_note, color: emerald, size: 24),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          r.title,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        Text(
                          '${r.count} blocos • v${r.version} • ${r.archived ? 'Arquivado' : 'Não publicado'}',
                          style: const TextStyle(fontSize: 12, color: muted),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
            ),
            color: c.draft?.id == r.id ? _mint : Colors.white,
          ),
          const SizedBox(height: 8),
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

  Widget historical(HistoricFlow h, bool compact) => ListView(
    padding: const EdgeInsets.all(18),
    children: [
      if (compact)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: close,
            icon: const Icon(Icons.arrow_back),
            label: const Text('Voltar aos fluxos'),
          ),
        ),
      title(
        h.record.title,
        '${_states[h.record.status]} • versão publicada ${h.record.version} • ${_date(h.record.updated)}',
      ),
      const SizedBox(height: 12),
      notice(
        'Grafo registrado no motor de origem. Configurações, dados de sessão e ações reais não são carregados; consulte apenas a estrutura.',
      ),
      if (h.record.description.isNotEmpty) ...[
        const SizedBox(height: 9),
        Text(h.record.description),
      ],
      const SizedBox(height: 12),
      FlowGraphView(
        graph: h.graph,
        compact: MediaQuery.sizeOf(context).width < 620,
        height: 340,
      ),
      if ((h.omittedNodes ?? 0) > 0 || (h.omittedEdges ?? 0) > 0)
        notice(
          'Há blocos/conexões omitidos na projeção; não é um grafo executável.',
        ),
      const SizedBox(height: 20),
      title(
        'Execuções recentes',
        'Últimos 50 registros • sem contato ou conteúdo',
      ),
      const SizedBox(height: 9),
      if (!h.runsAvailable)
        notice('Histórico indisponível.')
      else if (h.runs.isEmpty)
        notice('Nenhuma execução registrada.'),
      for (final r in h.runs) ...[
        panel(
          Row(
            children: [
              const Icon(Icons.history, color: emerald),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      str(r['status']),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '${str(r['trigger_subtype'])} • ${_date(str(r['started_at']))}',
                      style: const TextStyle(fontSize: 11, color: muted),
                    ),
                  ],
                ),
              ),
              Text('v${r['published_version'] ?? '—'}'),
            ],
          ),
        ),
        const SizedBox(height: 8),
      ],
      if (h.runsMore) notice('Há mais execuções no motor de origem.'),
    ],
  );
  Widget field(
    String label,
    String value,
    ValueChanged<String> update, {
    Key? key,
    int max = 120,
    int lines = 1,
    bool enabled = true,
    TextInputType? keyboard,
  }) => TextFormField(
    key: key,
    initialValue: value,
    enabled: enabled,
    maxLength: max,
    maxLines: lines,
    keyboardType: keyboard,
    onChanged: update,
    decoration: InputDecoration(
      labelText: label,
      counterText: '',
      alignLabelWithHint: lines > 1,
    ),
  );
  Widget inspector(FlowPlan p, LabNode n) {
    final enabled = c.editable && !p.archived;
    void change(LabNode node) => c.edit(p.copy(graph: p.graph.replace(node)));
    return panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(nodeIcon(n.type), color: nodeColor(n.type)),
              const SizedBox(width: 8),
              Expanded(
                child: title('Configurar bloco', flowTypeLabels[n.type]),
              ),
              if (n.type != 'trigger')
                IconButton(
                  tooltip: 'Remover bloco',
                  onPressed: enabled
                      ? () {
                          c.remove(n.id);
                        }
                      : null,
                  icon: const Icon(Icons.delete_outline),
                ),
            ],
          ),
          const SizedBox(height: 12),
          field(
            'Nome do bloco',
            n.label,
            (v) => change(n.copy(label: v)),
            key: ValueKey('${p.id}-${p.version}-${n.id}-label'),
            max: 100,
            enabled: enabled,
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            key: ValueKey('${n.id}-subtype'),
            initialValue: n.subtype,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Tipo do bloco',
              isDense: true,
            ),
            items: [
              for (final sub in flowTypes[n.type]!)
                DropdownMenuItem(
                  value: sub,
                  child: Text(flowSubtypeLabels[sub]!),
                ),
            ],
            onChanged: enabled
                ? (v) {
                    if (v != null && v != n.subtype) {
                      change(
                        n.copy(
                          subtype: v,
                          data: LabNode.defaultData(n.type, v),
                        ),
                      );
                    }
                  }
                : null,
          ),
          if (n.data.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final e in n.data.entries) ...[
              field(
                switch (e.key) {
                  'note' => 'Descrição planejada',
                  'threshold' => 'Score mínimo',
                  'value' => 'Valor mínimo (R\$)',
                  'tag' => 'Tag esperada',
                  'status' => 'Status esperado',
                  'city' => 'Cidade esperada',
                  'method' => 'Forma de pagamento',
                  'minutes' => 'Espera em minutos',
                  _ => e.key,
                },
                str(e.value),
                (v) {
                  final val = switch (e.key) {
                    'threshold' || 'minutes' => int.tryParse(v) ?? -1,
                    'value' => double.tryParse(v.replaceAll(',', '.')) ?? -1,
                    _ => v,
                  };
                  change(n.copy(data: {...n.data, e.key: val}));
                },
                key: ValueKey(
                  '${p.id}-${p.version}-${n.id}-${n.subtype}-${e.key}',
                ),
                max: e.key == 'note' ? 800 : 80,
                lines: e.key == 'note' ? 3 : 1,
                enabled: enabled,
                keyboard: ['threshold', 'value', 'minutes'].contains(e.key)
                    ? const TextInputType.numberWithOptions(decimal: true)
                    : null,
              ),
              if (e.key == 'note')
                const Text(
                  'Descrição, sem credenciais, mídia ou dados pessoais.',
                  style: TextStyle(fontSize: 11, color: muted),
                ),
            ],
          ],
          if (!n.valid)
            const Text(
              'Complete a configuração deste bloco.',
              style: TextStyle(color: _warn, fontSize: 12),
            ),
          const SizedBox(height: 14),
          title('Conexões', 'Escolha um destino para cada saída.'),
          if (n.handles.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'Este bloco encerra ou aguarda atendimento.',
                style: TextStyle(fontSize: 12, color: muted),
              ),
            ),
          for (final h in n.handles) ...[
            const SizedBox(height: 9),
            Builder(
              builder: (context) {
                final current = p.graph.edges
                    .where((e) => e.from == n.id && e.handle == h)
                    .firstOrNull
                    ?.to;
                final targets = p.graph.nodes
                    .where(
                      (x) =>
                          x.id != n.id &&
                          x.type != 'trigger' &&
                          !p.graph.connect(n.id, h, x.id).cycle,
                    )
                    .toList();
                return DropdownButtonFormField<String>(
                  key: ValueKey('${n.id}-$h-${current ?? "none"}'),
                  initialValue: targets.any((x) => x.id == current)
                      ? current
                      : 'none',
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: 'Saída ${handleLabel(h)}',
                    isDense: true,
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: 'none',
                      child: Text('Sem conexão'),
                    ),
                    for (final x in targets)
                      DropdownMenuItem(
                        value: x.id,
                        child: Text(x.label, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: enabled
                      ? (v) {
                          if (v != null &&
                              !c.connect(n.id, h, v == 'none' ? null : v)) {
                            toast('A conexão criaria um ciclo.');
                          }
                        }
                      : null,
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  void chooseNode(String id, bool mobile) {
    c.select(id);
    if (!mobile) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => AnimatedBuilder(
        animation: c,
        builder: (context, _) {
          final p = c.draft, n = c.selected;
          if (p == null || n == null) {
            return const SizedBox(
              height: 140,
              child: Center(child: Text('Bloco removido.')),
            );
          }
          return FractionallySizedBox(
            heightFactor: .75,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                inspector(p, n),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Concluir configuração'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget result(FlowSimulation s) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      title('Resultado do percurso', flowOutcomes[s.outcome]),
      const SizedBox(height: 10),
      notice(
        'Cenário estático. Nenhuma ação, mensagem, IA, webhook, espera ou mudança de registro foi executada.',
        icon: Icons.shield_outlined,
      ),
      if (s.errors.isNotEmpty) ...[
        const SizedBox(height: 12),
        for (final e in s.errors)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text('• $e', style: const TextStyle(color: _warn)),
          ),
      ],
      if (s.trace.isNotEmpty) ...[
        const SizedBox(height: 14),
        for (int i = 0; i < s.trace.length; i++) ...[
          panel(
            Row(
              children: [
                CircleAvatar(
                  radius: 17,
                  backgroundColor: _mint,
                  foregroundColor: emerald,
                  child: Text('${i + 1}'),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        str(s.trace[i]['label']),
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      Text(
                        flowEffects[s.trace[i]['effect']]!,
                        style: const TextStyle(fontSize: 12, color: muted),
                      ),
                    ],
                  ),
                ),
                if (s.trace[i]['handle'] != null)
                  badge(handleLabel(str(s.trace[i]['handle'])), _mint),
              ],
            ),
          ),
          const SizedBox(height: 7),
        ],
      ],
    ],
  );
  Widget composer(FlowPlan p, bool compact) => Column(
    children: [
      Expanded(
        child: ListView(
          key: const Key("flow-composer-scroll"),
          padding: const EdgeInsets.all(18),
          children: [
            if (compact)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: close,
                  icon: const Icon(Icons.arrow_back),
                  label: const Text('Voltar ao laboratório'),
                ),
              ),
            title(
              p.version == 0 ? 'Novo desenho de fluxo' : p.title,
              '${p.version == 0 ? 'Edição local' : 'Versão ${p.version}'} • ${p.archived ? 'Arquivado' : 'Não publicado'}',
            ),
            const SizedBox(height: 10),
            notice(
              'Construa a jornada com gatilhos, condições e conexões. O laboratório não chama o motor, não envia mensagens e não altera contatos.',
            ),
            if (c.error != null) ...[
              const SizedBox(height: 9),
              notice(c.error!, color: Colors.white, icon: Icons.error_outline),
            ],
            if (c.info != null) ...[
              const SizedBox(height: 9),
              notice(c.info!, icon: Icons.verified_outlined),
            ],
            const SizedBox(height: 12),
            panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  field(
                    'Nome do desenho',
                    p.title,
                    (v) => c.edit(p.copy(title: v)),
                    key: ValueKey('${p.id}-${p.version}-title'),
                    enabled: c.editable && !p.archived,
                  ),
                  const SizedBox(height: 9),
                  field(
                    'Objetivo da jornada',
                    p.description,
                    (v) => c.edit(p.copy(description: v)),
                    key: ValueKey('${p.id}-${p.version}-description'),
                    max: 800,
                    lines: 2,
                    enabled: c.editable && !p.archived,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 15),
            Row(
              children: [
                Expanded(
                  child: title(
                    'Grafo visual',
                    '${p.graph.nodes.length} de 40 blocos • ${p.graph.edges.length} conexões',
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed:
                      c.editable && !p.archived && p.graph.nodes.length < 40
                      ? addNode
                      : null,
                  icon: const Icon(Icons.add),
                  label: const Text('Bloco'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, box) {
                final mobile = box.maxWidth < 650,
                    side = box.maxWidth >= 860,
                    n = c.selected;
                final graph = FlowGraphView(
                  graph: p.graph,
                  selected: c.nodeId,
                  onSelect: (id) => chooseNode(id, mobile),
                  height: side ? 400 : 315,
                  compact: mobile,
                  highlight:
                      c.simulation?.trace
                          .map((r) => str(r['node_id']))
                          .toSet() ??
                      {},
                );
                if (mobile) return graph;
                if (side) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: graph),
                      const SizedBox(width: 11),
                      SizedBox(
                        width: 310,
                        child: n == null
                            ? notice('Selecione um bloco para configurar.')
                            : inspector(p, n),
                      ),
                    ],
                  );
                }
                return Column(
                  children: [
                    graph,
                    const SizedBox(height: 10),
                    if (n != null) inspector(p, n),
                  ],
                );
              },
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed:
                      p.graph.structural &&
                          !c.validating &&
                          !c.writing &&
                          c.pending == null
                      ? c.validate
                      : null,
                  icon: const Icon(Icons.rule),
                  label: const Text('Validar grafo'),
                ),
                FilledButton.icon(
                  onPressed:
                      p.graph.structural &&
                          !c.simulating &&
                          !c.writing &&
                          c.pending == null
                      ? simulate
                      : null,
                  icon: const Icon(Icons.science_outlined),
                  label: const Text('Simular percurso'),
                ),
              ],
            ),
            if (c.validating || c.simulating)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: LinearProgressIndicator(),
              ),
            const SizedBox(height: 12),
            title(
              'Revisão do grafo',
              p.graph.problems.isEmpty
                  ? 'Estrutura local completa.'
                  : 'Há pontos para completar. O esboço ainda pode ser salvo.',
            ),
            const SizedBox(height: 9),
            if (p.graph.problems.isNotEmpty)
              panel(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final e in p.graph.problems)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          '• $e',
                          style: const TextStyle(color: _warn, fontSize: 12),
                        ),
                      ),
                  ],
                ),
              )
            else
              notice(
                'Todas as saídas locais estão conectadas. Confirme a validação canônica.',
                icon: Icons.check_circle_outline,
              ),
            if (c.serverProblems != null) ...[
              const SizedBox(height: 9),
              if (c.serverProblems!.isEmpty)
                notice(
                  'Validação canônica concluída. Nenhuma execução foi iniciada.',
                  icon: Icons.verified_outlined,
                )
              else
                panel(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [for (final e in c.serverProblems!) Text('• $e')],
                  ),
                ),
            ],
            if (c.simulation != null) ...[
              const SizedBox(height: 18),
              result(c.simulation!),
            ],
          ],
        ),
      ),
      Container(
        color: Colors.white,
        padding: const EdgeInsets.all(12),
        child: c.pending != null
            ? Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: c.writing ? null : c.reconcile,
                    child: const Text('Verificar recibo'),
                  ),
                  OutlinedButton(
                    onPressed: c.writing ? null : c.retry,
                    child: const Text('Repetir mesma operação'),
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
                      onPressed: c.editable && c.dirty && p.valid && !p.archived
                          ? () => confirmSave()
                          : null,
                      icon: const Icon(Icons.save_outlined),
                      label: const Text('Salvar desenho'),
                    ),
                  ),
                ],
              ),
      ),
    ],
  );
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) {
      final mobile = MediaQuery.sizeOf(context).width < 720,
          hasDetail = c.opening || c.historical != null || c.draft != null;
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
                top(mobile),
                const Divider(height: 1),
                Expanded(
                  child: DesktopMenuFrame(
                    currentPath: '/fluxos',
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
                                    Icons.account_tree_outlined,
                                    size: 48,
                                    color: muted,
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    c.error ??
                                        'Fluxos indisponíveis para esta organização.',
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 14),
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
                            builder: (context, b) {
                              final split = b.maxWidth >= 1000;
                              final body = c.opening
                                  ? skeleton()
                                  : c.draft != null
                                  ? composer(c.draft!, !split)
                                  : c.historical != null
                                  ? historical(c.historical!, !split)
                                  : Center(
                                      child: Padding(
                                        padding: const EdgeInsets.all(24),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(
                                              Icons.account_tree_outlined,
                                              size: 54,
                                              color: emerald,
                                            ),
                                            const SizedBox(height: 12),
                                            const Text(
                                              'Selecione um fluxo ou crie uma jornada',
                                              style: TextStyle(
                                                fontSize: 18,
                                                fontWeight: FontWeight.w800,
                                              ),
                                              textAlign: TextAlign.center,
                                            ),
                                            const SizedBox(height: 8),
                                            const Text(
                                              'Veja o grafo de origem ou desenhe um novo percurso independente.',
                                              textAlign: TextAlign.center,
                                              style: TextStyle(color: muted),
                                            ),
                                            if (c.snapshot?.editable ==
                                                true) ...[
                                              const SizedBox(height: 16),
                                              FilledButton.icon(
                                                onPressed: () async {
                                                  await changeTab(1);
                                                  if (mounted) c.create();
                                                },
                                                icon: const Icon(Icons.add),
                                                label: const Text(
                                                  'Criar desenho',
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    );
                              if (!split) return hasDetail ? body : list();
                              return Row(
                                children: [
                                  SizedBox(width: 340, child: list()),
                                  const VerticalDivider(width: 1),
                                  Expanded(child: body),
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

class _ScenarioDialog extends StatefulWidget {
  const _ScenarioDialog();
  @override
  State<_ScenarioDialog> createState() => _ScenarioDialogState();
}

class _ScenarioDialogState extends State<_ScenarioDialog> {
  final score = TextEditingController(text: '75'),
      value = TextEditingController(text: '150'),
      tags = TextEditingController(text: 'interessado'),
      status = TextEditingController(text: 'novo'),
      city = TextEditingController(text: 'Fortaleza'),
      payment = TextEditingController(text: 'pix');
  bool resume = true;
  String confirmation = 'yes';
  String? error;
  @override
  void dispose() {
    for (final c in [score, value, tags, status, city, payment]) {
      c.dispose();
    }
    super.dispose();
  }

  void submit() {
    final s = int.tryParse(score.text),
        v = double.tryParse(value.text.replaceAll(',', '.')),
        t = tags.text
            .split(',')
            .map((x) => x.trim())
            .where((x) => x.isNotEmpty)
            .toList();
    if (s == null ||
        s < 0 ||
        s > 100000 ||
        v == null ||
        !v.isFinite ||
        v < 0 ||
        v > 100000000 ||
        t.length > 20 ||
        t.any((x) => x.length > 80)) {
      setState(() => error = 'Confira as entradas fictícias.');
      return;
    }
    Navigator.pop(context, {
      'score': s,
      'order_value': v,
      'tags': t,
      'status': status.text,
      'city': city.text,
      'payment_method': payment.text,
      'resume_waits': resume,
      'confirmation': confirmation,
    });
  }

  Widget input(
    String label,
    TextEditingController c, {
    bool number = false,
    int max = 80,
  }) => TextField(
    controller: c,
    maxLength: max,
    keyboardType: number
        ? const TextInputType.numberWithOptions(decimal: true)
        : null,
    inputFormatters: number
        ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9,.]'))]
        : null,
    decoration: InputDecoration(
      labelText: label,
      counterText: '',
      isDense: true,
    ),
  );
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Cenário fictício'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Use um contato e pedido simulados. Os dados permanecem no ensaio, sem executar as ações.',
            style: TextStyle(fontSize: 12, color: muted),
          ),
          const SizedBox(height: 12),
          input('Score fictício', score, number: true, max: 8),
          const SizedBox(height: 8),
          input('Valor fictício (R\$)', value, number: true, max: 12),
          const SizedBox(height: 8),
          input('Tags (separadas por vírgula)', tags, max: 350),
          const SizedBox(height: 8),
          input('Status fictício', status),
          const SizedBox(height: 8),
          input('Cidade fictícia', city),
          const SizedBox(height: 8),
          input('Forma de pagamento fictícia', payment),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: resume,
            onChanged: (v) => setState(() => resume = v),
            title: const Text('Simular retomada após espera'),
            subtitle: const Text(
              'Sem enviar ou coletar resposta real.',
              style: TextStyle(fontSize: 11),
            ),
          ),
          DropdownButtonFormField<String>(
            initialValue: confirmation,
            decoration: const InputDecoration(
              labelText: 'Confirmação fictícia',
            ),
            items: const [
              DropdownMenuItem(value: 'yes', child: Text('Sim')),
              DropdownMenuItem(value: 'no', child: Text('Não')),
            ],
            onChanged: (v) => setState(() => confirmation = v ?? 'yes'),
          ),
          if (error != null) Text(error!, style: const TextStyle(color: _warn)),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: submit,
        child: const Text('Executar apenas simulação'),
      ),
    ],
  );
}
