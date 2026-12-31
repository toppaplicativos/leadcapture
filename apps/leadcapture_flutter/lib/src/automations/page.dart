import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../backend.dart';
import '../design.dart';
import '../operations/readiness.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';
import 'controller.dart';
import 'draft_api.dart';
import 'draft_studio.dart';

const _paper = Color(0xfff4f7f4),
    _border = Color(0xffdfe7df),
    _mint = Color(0xffe4f4e9),
    _warning = Color(0xffa06120);
String _date(dynamic raw) {
  final d = DateTime.tryParse(str(raw))?.toLocal();
  return d == null
      ? '—'
      : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

String _dur(dynamic raw) {
  if (raw is! int || raw < 0) return '—';
  return raw < 1000 ? '$raw ms' : '${(raw / 1000).toStringAsFixed(1)} s';
}

class AutomationsPage extends StatefulWidget {
  const AutomationsPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.api,
    required this.onLogout,
    this.readinessApi,
    this.draftApi,
  });
  final Session session;
  final WorkspaceBackend workspace;
  final AutomationBackend api;
  final AutomationDraftBackend? draftApi;
  final Future<void> Function() onLogout;
  final ReadinessBackend? readinessApi;
  @override
  State<AutomationsPage> createState() => _AutomationsPageState();
}

class _AutomationsPageState extends State<AutomationsPage> {
  late final c = AutomationController(
    widget.session,
    widget.workspace,
    widget.api,
  )..initialize();
  late final ReadinessBackend? readinessApi =
      widget.readinessApi ??
      (widget.api is HttpAutomationBackend
          ? HttpReadinessBackend(
              client: (widget.api as HttpAutomationBackend).client,
              origin: (widget.api as HttpAutomationBackend).origin,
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
      originArea: 'automations',
    );
    if (!mounted || c.brand?.id != brand.id || action == null) return;
    if (action == 'automations' || action == 'automation_history') {
      await changeTab(
        action == 'automation_history' || draftApi == null ? 0 : 3,
      );
    } else if (action == 'campaigns' || action == 'campaign_history') {
      await navigate('/campanhas');
    }
  }

  final search = TextEditingController(),
      message = TextEditingController(text: 'Olá, gostaria de saber mais.'),
      window = TextEditingController(text: '0'),
      hour = TextEditingController(text: '0'),
      day = TextEditingController(text: '0'),
      ago = TextEditingController(text: '');
  final editorKey = GlobalKey<RuleStudioState>();
  late final AutomationDraftBackend? draftApi =
      widget.draftApi ??
      (widget.api is HttpAutomationBackend
          ? HttpAutomationDraftBackend(widget.api as HttpAutomationBackend)
          : null);
  Future<bool> leaveEditor() async =>
      await (editorKey.currentState?.canLeave() ?? Future.value(true));
  int tab = 0;
  String? event;
  String status = 'all';
  @override
  void initState() {
    super.initState();
    search.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    for (final x in [search, message, window, hour, day, ago]) {
      x.dispose();
    }
    c.dispose();
    super.dispose();
  }

  Future<void> changeTab(int i) async {
    if (tab == i || !await leaveEditor() || !mounted) return;
    c.close();
    setState(() {
      tab = i;
      status = 'all';
      search.clear();
    });
  }

  Future<void> brand() async {
    if (!await leaveEditor() || !mounted) return;
    final selection = await showModalBottomSheet<BrandChoice>(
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
                enabled: b.available,
                leading: const Icon(Icons.business_outlined),
                trailing: b.id == c.brand?.id
                    ? const Icon(Icons.check, color: emerald)
                    : null,
                onTap: b.available ? () => Navigator.pop(ctx, b) : null,
              ),
          ],
        ),
      ),
    );
    if (mounted && selection != null && selection.id != c.brand?.id) {
      setState(() {
        tab = 0;
        event = null;
        status = 'all';
        search.clear();
      });
      await c.initialize(selection);
    }
  }

  Future<void> navigate(String path) async {
    if (path == '/automacoes') return;
    if (editorKey.currentState?.pending != null ||
        editorKey.currentState?.writing == true) {
      await leaveEditor();
      return;
    }
    await openDesktopDestination(
      context,
      path: path,
      currentPath: '/automacoes',
      session: widget.session,
      access: c.access,
      enabled: c.ready,
      confirmLeave: () async => await leaveEditor() && mounted && c.ready,
    );
  }

  Future<void> logout() async {
    if (await leaveEditor() && mounted) await widget.onLogout();
  }

  Widget panel(
    Widget child, {
    Color color = Colors.white,
    EdgeInsets padding = const EdgeInsets.all(15),
  }) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: color,
      border: Border.all(color: _border),
      borderRadius: BorderRadius.circular(16),
    ),
    child: child,
  );
  Widget heading(String a, [String? b]) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        a,
        style: const TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w800,
          height: 1.18,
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
    IconData icon = Icons.info_outline,
    Color color = _mint,
  }) => panel(
    Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: emerald, size: 20),
        const SizedBox(width: 9),
        Expanded(
          child: Text(msg, style: const TextStyle(fontSize: 12, height: 1.4)),
        ),
      ],
    ),
    color: color,
    padding: const EdgeInsets.all(12),
  );
  Widget badge(String text, {Color color = _mint}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Text(
      text,
      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
    ),
  );
  Widget metric(String label, String value, IconData icon) => panel(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: emerald),
        const SizedBox(height: 7),
        Text(
          value,
          style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w800),
        ),
        Text(label, style: const TextStyle(fontSize: 11, color: muted)),
      ],
    ),
    padding: const EdgeInsets.all(12),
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
        const Icon(Icons.bolt_outlined, color: emerald),
        const SizedBox(width: 7),
        const Expanded(
          child: Text(
            'Automações',
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
          ),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: compact ? 143 : 270),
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
            onPressed: logout,
            icon: const Icon(Icons.logout),
          ),
      ],
    ),
  );
  Widget tabs() => Container(
    color: Colors.white,
    padding: const EdgeInsets.fromLTRB(14, 7, 14, 9),
    child: Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: SizedBox(
          width: double.infinity,
          child: SegmentedButton<int>(
            showSelectedIcon: false,
            style: MediaQuery.sizeOf(context).width < 600
                ? SegmentedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 6,
                    ),
                  )
                : null,
            segments: [
              ButtonSegment(
                value: 0,
                label: const Text('Regras', maxLines: 1, softWrap: false),
                icon: MediaQuery.sizeOf(context).width < 600
                    ? null
                    : const Icon(Icons.bolt),
              ),
              ButtonSegment(
                value: 1,
                label: const Text('Catálogo', maxLines: 1, softWrap: false),
                icon: MediaQuery.sizeOf(context).width < 600
                    ? null
                    : const Icon(Icons.grid_view),
              ),
              ButtonSegment(
                value: 2,
                label: const Text('Simulador', maxLines: 1, softWrap: false),
                icon: MediaQuery.sizeOf(context).width < 600
                    ? null
                    : const Icon(Icons.science_outlined),
              ),
              if (draftApi != null)
                ButtonSegment(
                  value: 3,
                  label: const Text('Editor', maxLines: 1, softWrap: false),
                  icon: MediaQuery.sizeOf(context).width < 600
                      ? null
                      : const Icon(Icons.edit_note),
                ),
            ],
            selected: {tab},
            onSelectionChanged: (v) => changeTab(v.first),
          ),
        ),
      ),
    ),
  );
  Widget skeleton() => ListView(
    padding: const EdgeInsets.all(18),
    children: [
      for (var i = 0; i < 6; i++)
        Container(
          height: i == 0 ? 48 : 90,
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: i == 0 ? _border : Colors.white,
            borderRadius: BorderRadius.circular(14),
          ),
          padding: const EdgeInsets.all(16),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(width: 170, height: 15, color: _border),
          ),
        ),
    ],
  );
  Widget list() {
    final q = search.text.trim().toLowerCase(),
        defs = c.definitions
            .where(
              (d) =>
                  (status == 'all' ||
                      status == 'active' && d.active ||
                      status == 'inactive' && !d.active) &&
                  '${d.title} ${d.description}'.toLowerCase().contains(q),
            )
            .toList(),
        cat = c.catalog
            .where(
              (d) => '${d.title} ${d.category} ${d.description}'
                  .toLowerCase()
                  .contains(q),
            )
            .toList();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        heading(
          tab == 0 ? 'Regras compostas' : 'Biblioteca de automações',
          tab == 0
              ? 'Gatilhos, limites e execuções registradas'
              : 'Modelos disponíveis e configuração registrada na marca',
        ),
        if (readinessApi != null) ...[
          const SizedBox(height: 12),
          ReadinessEntry(onTap: showReadiness),
        ],
        const SizedBox(height: 13),
        Row(
          children: [
            Expanded(
              child: metric(
                'Regras carregadas',
                c.snapshot?.definitionsAvailable == true
                    ? '${c.definitions.length}${c.more ? '+' : ''}'
                    : '—',
                Icons.account_tree_outlined,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: metric(
                'Ativas carregadas',
                c.snapshot?.definitionsAvailable == true
                    ? '${c.definitions.where((x) => x.active).length}'
                    : '—',
                Icons.bolt_outlined,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        notice(
          'Consulta sem executar. Ativar, pausar e disparar continuam no motor de origem e não são acionados por esta tela.',
          icon: Icons.shield_outlined,
        ),
        const SizedBox(height: 12),
        TextField(
          controller: search,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Buscar registros carregados',
          ),
        ),
        if (tab == 0) ...[
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: status,
            key: ValueKey('auto-filter-$tab'),
            decoration: const InputDecoration(
              labelText: 'Estado',
              isDense: true,
            ),
            items: const [
              DropdownMenuItem(value: 'all', child: Text('Todas')),
              DropdownMenuItem(value: 'active', child: Text('Ativas')),
              DropdownMenuItem(value: 'inactive', child: Text('Inativas')),
            ],
            onChanged: (v) => setState(() => status = v ?? 'all'),
          ),
        ],
        const SizedBox(height: 12),
        if (c.loading) const LinearProgressIndicator(),
        if (c.error != null) ...[
          notice(c.error!, color: Colors.white, icon: Icons.error_outline),
          const SizedBox(height: 9),
        ],
        if (tab == 0 && c.snapshot?.definitionsAvailable != true)
          notice(
            'Regras indisponíveis; não foi possível confirmar os registros.',
          ),
        if (tab == 1 && c.snapshot?.catalogAvailable != true)
          notice('Catálogo indisponível.'),
        if (tab == 0 &&
            c.snapshot?.definitionsAvailable == true &&
            defs.isEmpty)
          notice('Nenhuma regra nesta seleção.'),
        if (tab == 1 && c.snapshot?.catalogAvailable == true && cat.isEmpty)
          notice('Nenhum modelo nesta seleção.'),
        for (final d in tab == 0 ? defs : <AutomationDefinition>[]) ...[
          panel(
            InkWell(
              onTap: () => c.open('definition', d.id),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 37,
                        height: 37,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: _mint,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          d.trigger['kind'] == 'schedule'
                              ? Icons.schedule
                              : Icons.bolt,
                          color: emerald,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          d.title,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                      const Icon(Icons.chevron_right, color: muted),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 5,
                    children: [
                      badge(
                        automationStatus[d.status]!,
                        color: d.active ? _mint : const Color(0xffecefeb),
                      ),
                      Text(
                        d.triggerLabel,
                        style: const TextStyle(fontSize: 11, color: muted),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${d.stepCount ?? '—'} etapas • ${d.metrics['runs'] ?? '—'} execuções registradas',
                    style: const TextStyle(fontSize: 12, color: muted),
                  ),
                ],
              ),
            ),
            color: c.detail?.definition?.id == d.id ? _mint : Colors.white,
          ),
          const SizedBox(height: 9),
        ],
        for (final x in tab == 1 ? cat : <AutomationCatalog>[]) ...[
          panel(
            InkWell(
              onTap: () => c.open('catalog', x.slug),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.auto_awesome_outlined, color: emerald),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          x.title,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                      const Icon(Icons.chevron_right, color: muted),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    x.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: muted),
                  ),
                  const SizedBox(height: 8),
                  badge(x.status),
                ],
              ),
            ),
            color: c.detail?.catalog?.slug == x.slug ? _mint : Colors.white,
          ),
          const SizedBox(height: 9),
        ],
        if (tab == 0 && c.more)
          OutlinedButton(
            onPressed: c.loading ? null : () => c.load(append: true),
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

  Widget metrics(Map<String, int?> m) => LayoutBuilder(
    builder: (context, b) => Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final e in {
          'runs': 'Execuções',
          'sucessos': 'Sucessos',
          'falhas': 'Falhas',
        }.entries)
          SizedBox(
            width: (b.maxWidth - 16) / 3,
            child: metric(
              e.value,
              '${m[e.key] ?? '—'}',
              e.key == 'falhas' ? Icons.error_outline : Icons.insights_outlined,
            ),
          ),
      ],
    ),
  );
  Widget detail(AutomationDetail d, bool compact) {
    final definition = d.definition, cat = d.catalog;
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        if (compact)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: c.close,
              icon: const Icon(Icons.arrow_back),
              label: const Text('Voltar às automações'),
            ),
          ),
        heading(
          definition?.title ?? cat!.title,
          definition == null
              ? cat!.status
              : automationStatus[definition.status],
        ),
        const SizedBox(height: 12),
        notice(
          'Histórico do motor de origem. Nenhuma execução é iniciada; configuração sensível, atores e resultados privados não são expostos.',
        ),
        const SizedBox(height: 13),
        metrics(definition?.metrics ?? cat!.metrics),
        const SizedBox(height: 16),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading('Configuração registrada'),
              const SizedBox(height: 8),
              Text(definition?.description ?? cat!.description),
              const SizedBox(height: 12),
              if (definition != null) ...[
                Text(
                  definition.triggerLabel,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                if (definition.trigger['kind'] == 'event')
                  Text(
                    'Palavras-chave: ${(definition.trigger['keywords'] as List? ?? []).join(', ')}',
                    style: const TextStyle(color: muted, fontSize: 12),
                  ),
                if (definition.trigger['kind'] == 'schedule')
                  Text(
                    'Cron: ${str(definition.trigger['cron'])} • ${str(definition.trigger['timezone'])}',
                    style: const TextStyle(color: muted, fontSize: 12),
                  ),
                Text('Próxima registrada: ${_date(definition.next)}'),
                Text('Última registrada: ${_date(definition.last)}'),
              ] else ...[
                Text('Frequência: ${cat!.frequency} • ${cat.cron}'),
                Text('Próxima registrada: ${_date(cat.state?['next_run_at'])}'),
                Text('Última registrada: ${_date(cat.state?['last_run_at'])}'),
              ],
            ],
          ),
        ),
        if (definition != null) ...[
          const SizedBox(height: 16),
          heading('Pipeline', 'Etapas na configuração registrada'),
          const SizedBox(height: 8),
          for (final x in d.steps) ...[
            panel(
              Row(
                children: [
                  CircleAvatar(
                    radius: 17,
                    backgroundColor: _mint,
                    foregroundColor: emerald,
                    child: Text('${x['order'] ?? '—'}'),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      autoAction[x['type']]!,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  const Icon(Icons.lock_outline, size: 18, color: muted),
                ],
              ),
            ),
            const SizedBox(height: 7),
          ],
          if ((d.omitted ?? 0) > 0) Text('${d.omitted} etapas não exibidas.'),
          const SizedBox(height: 15),
          heading(
            'Limites registrados',
            'Zero pode representar ilimitado no motor de origem.',
          ),
          const SizedBox(height: 8),
          panel(
            Column(
              children: [
                for (final e in {
                  'per_actor': 'Por pessoa',
                  'cooldown_seconds': 'Intervalo mínimo (s)',
                  'per_hour': 'Por hora',
                  'per_day': 'Por dia',
                  'window_seconds': 'Janela de contagem (s)',
                }.entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Expanded(child: Text(e.value)),
                        Text(
                          '${d.limits[e.key] ?? '—'}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  ),
                if (d.limits['hours'] != null)
                  Text(
                    'Janela: ${object(d.limits['hours'])['start']}h – ${object(d.limits['hours'])['end']}h',
                  ),
              ],
            ),
          ),
          if (definition.instagramEvent) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () {
                c.clearSimulation();
                setState(() {
                  event = str(definition.trigger['event']);
                  tab = 2;
                });
              },
              icon: const Icon(Icons.science_outlined),
              label: const Text('Simular regras deste evento'),
            ),
          ],
        ],
        const SizedBox(height: 18),
        heading(
          'Histórico recente',
          'Até 50 registros • sem logs de conteúdo ou atores',
        ),
        const SizedBox(height: 8),
        if (!d.runsAvailable)
          notice('Histórico não disponível neste escopo.')
        else if (d.runs.isEmpty)
          notice('Nenhuma execução registrada.'),
        for (final r in d.runs) ...[
          panel(
            Row(
              children: [
                Icon(
                  r['status'] == 'success'
                      ? Icons.check_circle_outline
                      : r['status'] == 'error'
                      ? Icons.error_outline
                      : Icons.schedule,
                  color: r['status'] == 'error' ? _warning : emerald,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        runStatuses[r['status']]!,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        '${_date(r['started_at'])} • ${str(r['triggered_by'])}',
                        style: const TextStyle(fontSize: 11, color: muted),
                      ),
                    ],
                  ),
                ),
                Text(_dur(r['duration_ms'])),
              ],
            ),
          ),
          const SizedBox(height: 7),
        ],
        if (d.runsMore) notice('Há mais registros no motor de origem.'),
      ],
    );
  }

  Widget intField(String label, TextEditingController text, {String? hint}) =>
      TextField(
        controller: text,
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(9),
        ],
        onChanged: (_) => c.clearSimulation(),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          isDense: true,
        ),
      );
  void run(String selected, {bool comparison = false}) {
    final w = int.tryParse(window.text),
        h = int.tryParse(hour.text),
        d = int.tryParse(day.text),
        a = ago.text.isEmpty ? null : int.tryParse(ago.text);
    if (w == null ||
        h == null ||
        d == null ||
        w > 10000 ||
        h > 10000 ||
        d > 10000 ||
        h > d ||
        ago.text.isNotEmpty && (a == null || a > 366 * 86400) ||
        message.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Confira o cenário e os totais simulados.'),
        ),
      );
      return;
    }
    c.simulate(selected, message.text, {
      'count_window': w,
      'count_hour': h,
      'count_day': d,
      'seconds_since_success': a,
    }, comparison: comparison);
  }

  Widget simForm() {
    final events = {
      for (final d in c.definitions)
        if (d.instagramEvent) str(d.trigger['event']),
      if (event != null) event!,
    }.toList()..sort();
    final selected = events.contains(event) ? event : events.firstOrNull;
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        heading(
          'Laboratório de regras',
          'Teste o filtro de palavras-chave, prioridade e limites sem executar ações.',
        ),
        const SizedBox(height: 12),
        notice(
          'Simulação de regras compostas Instagram deste proprietário e marca. O modo de despacho, pausa global, consentimento, canais e credenciais reais não são verificados.',
          icon: Icons.science_outlined,
        ),
        const SizedBox(height: 14),
        if (events.isEmpty)
          notice(
            'Nenhum evento Instagram entre as regras carregadas. Abra uma regra existente para simular.',
          )
        else
          panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                heading('Cenário fictício'),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: ValueKey('${c.brand?.id}-${events.join(',')}-$selected'),
                  initialValue: selected,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Evento Instagram',
                  ),
                  items: [
                    for (final e in events)
                      DropdownMenuItem(
                        value: e,
                        child: Text(
                          e,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (v) {
                    setState(() => event = v);
                    c.clearSimulation();
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: message,
                  maxLength: 400,
                  maxLines: 3,
                  onChanged: (_) => c.clearSimulation(),
                  decoration: const InputDecoration(
                    labelText: 'Mensagem fictícia',
                    hintText: 'Ex.: Olá, gostaria de saber mais.',
                    alignLabelWithHint: true,
                  ),
                ),
                const SizedBox(height: 8),
                heading(
                  'Contadores simulados',
                  'Sem consultar mensagens ou histórico de pessoas reais.',
                ),
                const SizedBox(height: 12),
                intField('Na janela por pessoa', window),
                const SizedBox(height: 9),
                Row(
                  children: [
                    Expanded(child: intField('Última hora', hour)),
                    const SizedBox(width: 9),
                    Expanded(child: intField('Último dia', day)),
                  ],
                ),
                const SizedBox(height: 9),
                intField(
                  'Segundos desde último sucesso',
                  ago,
                  hint: 'Vazio = nenhum sucesso anterior',
                ),
                const SizedBox(height: 15),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed:
                        c.simulating || c.stale || c.loading || selected == null
                        ? null
                        : () => run(selected),
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Simular sem executar'),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed:
                        c.simulating || c.stale || c.loading || selected == null
                        ? null
                        : () => run(selected, comparison: true),
                    icon: const Icon(Icons.compare_arrows),
                    label: const Text('Comparar 4 cenários'),
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Primeiro contato, repetição recente, saturação e seu cenário. Mesma mensagem, regras e instante.',
                  style: TextStyle(color: muted, fontSize: 11),
                ),
              ],
            ),
          ),
        if (c.simulationError != null) ...[
          const SizedBox(height: 12),
          notice(
            c.simulationError!,
            color: Colors.white,
            icon: Icons.error_outline,
          ),
        ],
        if (c.simulating)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: LinearProgressIndicator(),
          ),
      ],
    );
  }

  Widget matrixResults(AutomationMatrix m) {
    final base = m.cases['custom']!.results;
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        heading(
          'Comparação de cenários',
          'Teste de resistência • mesma revisão das regras',
        ),
        const SizedBox(height: 12),
        notice(
          'Resultados hipotéticos. A mesma mensagem foi avaliada contra quatro situações fictícias. Não confirma consentimento, conta, capacidade real ou autorização de despacho.',
          icon: Icons.shield_outlined,
        ),
        const SizedBox(height: 12),
        Text(
          '${m.event} • ${m.timezone} • ${DateTime.parse(m.at).toUtc().toIso8601String().substring(0, 16).replaceFirst('T', ' ')} UTC',
          style: const TextStyle(fontSize: 11, color: muted),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, box) => Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final e in automationCases.entries)
                SizedBox(
                  width: (box.maxWidth - 8) / 2,
                  child: metric(
                    '${e.value} • passariam',
                    '${m.passes(e.key)}/${base.length}',
                    Icons.rule_outlined,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        heading(
          'Decisão por regra',
          'Bloqueios e conflitos de prioridade detalhados',
        ),
        const SizedBox(height: 10),
        if (base.isEmpty) notice('Nenhuma regra para o evento escolhido.'),
        for (int i = 0; i < base.length; i++) ...[
          panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        str(base[i]['title']),
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                    badge(autoSurfaces[base[i]['surface']]!),
                  ],
                ),
                const SizedBox(height: 8),
                for (final e in automationCases.entries) ...[
                  const Divider(height: 12),
                  Builder(
                    builder: (context) {
                      final outcome = str(
                        m.cases[e.key]!.results[i]['outcome'],
                      );
                      final passed = outcome == 'would_pass_definition_gate';
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            passed
                                ? Icons.check_circle_outline
                                : Icons.info_outline,
                            color: passed ? emerald : _warning,
                            size: 18,
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  e.value,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: muted,
                                  ),
                                ),
                                Text(
                                  autoOutcomes[outcome]!,
                                  style: TextStyle(
                                    color: passed ? emerald : _warning,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        notice(
          'Nenhuma alteração no banco ou ação real. Uma regra que vence a prioridade mas é bloqueada por limite não libera outra regra da mesma superfície.',
          icon: Icons.info_outline,
        ),
      ],
    );
  }

  Widget simResults() {
    final matrix = c.matrix;
    if (matrix != null) return matrixResults(matrix);
    final s = c.simulation;
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        heading(
          'Resultado da simulação',
          'A decisão é hipotética, não autorização de disparo.',
        ),
        const SizedBox(height: 12),
        if (s == null)
          notice(
            c.simulating
                ? 'Comparando regras...'
                : 'Execute um cenário para ver correspondências, prioridades e bloqueios.',
          )
        else ...[
          panel(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.event,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                Text(
                  'Fuso da avaliação: ${s.timezone} • instante UTC: ${DateTime.parse(s.at).toUtc().toIso8601String().substring(0, 16).replaceFirst('T', ' ')}',
                  style: const TextStyle(fontSize: 11, color: muted),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: metric(
                        'Regras avaliadas',
                        '${s.results.length}',
                        Icons.rule,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: metric(
                        'Passariam',
                        '${s.results.where((r) => r['outcome'] == 'would_pass_definition_gate').length}',
                        Icons.check_circle_outline,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (s.results.isEmpty)
            notice('Nenhuma regra deste evento no escopo escolhido.'),
          for (final r in s.results) ...[
            panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        r['outcome'] == 'would_pass_definition_gate'
                            ? Icons.check_circle_outline
                            : Icons.info_outline,
                        color: r['outcome'] == 'would_pass_definition_gate'
                            ? emerald
                            : _warning,
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          str(r['title']),
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  badge(autoSurfaces[r['surface']]!),
                  const SizedBox(height: 8),
                  Text(
                    autoOutcomes[r['outcome']]!,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: r['outcome'] == 'would_pass_definition_gate'
                          ? emerald
                          : _warning,
                    ),
                  ),
                  Text(
                    'Palavra-chave: ${r['keyword_match'] == true ? 'coincide' : 'não coincide'} • prioridade: ${r['selected'] == true ? 'selecionada' : 'não selecionada'}',
                    style: const TextStyle(fontSize: 11, color: muted),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
          notice(
            'Nenhuma mensagem enviada, nenhuma automação ativada, nenhuma alteração no banco.',
            icon: Icons.shield_outlined,
          ),
        ],
      ],
    );
  }

  Widget simulator() => LayoutBuilder(
    builder: (context, b) {
      if (b.maxWidth >= 720) {
        return Row(
          children: [
            Expanded(child: simForm()),
            const VerticalDivider(width: 1),
            Expanded(child: simResults()),
          ],
        );
      }
      return Column(
        children: [
          Expanded(child: simForm()),
          if (c.simulation != null || c.matrix != null)
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    useSafeArea: true,
                    showDragHandle: true,
                    builder: (_) => FractionallySizedBox(
                      heightFactor: .92,
                      child: simResults(),
                    ),
                  ),
                  icon: const Icon(Icons.insights_outlined),
                  label: Text(
                    c.matrix != null
                        ? 'Ver comparação de cenários'
                        : 'Ver resultado • ${c.simulation!.results.length} regras',
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) {
      final compact = MediaQuery.sizeOf(context).width < 720;
      return PopScope(
        canPop: tab != 3 && c.detail == null && !c.opening,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            if (tab == 3) {
              changeTab(0);
            } else {
              c.close();
            }
          }
        },
        child: Scaffold(
          backgroundColor: _paper,
          body: SafeArea(
            child: Column(
              children: [
                top(compact),
                const Divider(height: 1),
                if (c.ready) tabs(),
                Expanded(
                  child: DesktopMenuFrame(
                    currentPath: '/automacoes',
                    access: c.access,
                    enabled: true,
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
                                    Icons.bolt_outlined,
                                    size: 48,
                                    color: muted,
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    c.error ?? 'Automações indisponíveis.',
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
                        : tab == 3 && draftApi != null
                        ? RuleStudio(
                            key: editorKey,
                            session: widget.session,
                            brand: c.brand!.id,
                            api: draftApi!,
                          )
                        : tab == 2
                        ? simulator()
                        : LayoutBuilder(
                            builder: (context, b) {
                              final split = b.maxWidth >= 950,
                                  hasDetail = c.detail != null || c.opening;
                              final body = c.opening
                                  ? skeleton()
                                  : c.detail != null
                                  ? detail(c.detail!, !split)
                                  : Center(
                                      child: Padding(
                                        padding: const EdgeInsets.all(24),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(
                                              Icons.bolt_outlined,
                                              size: 52,
                                              color: emerald,
                                            ),
                                            const SizedBox(height: 12),
                                            const Text(
                                              'Selecione uma automação',
                                              style: TextStyle(
                                                fontSize: 19,
                                                fontWeight: FontWeight.w800,
                                              ),
                                              textAlign: TextAlign.center,
                                            ),
                                            const SizedBox(height: 8),
                                            const Text(
                                              'Confira regras, limites e histórico. Ou simule um evento em segurança.',
                                              textAlign: TextAlign.center,
                                              style: TextStyle(color: muted),
                                            ),
                                            const SizedBox(height: 16),
                                            FilledButton.icon(
                                              onPressed: () => changeTab(2),
                                              icon: const Icon(
                                                Icons.science_outlined,
                                              ),
                                              label: const Text(
                                                'Abrir simulador',
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                              if (!split) return hasDetail ? body : list();
                              return Row(
                                children: [
                                  SizedBox(width: 380, child: list()),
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
