import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';
import 'jobs_page.dart';
import 'controller.dart';
import 'map.dart';
part 'panels.dart';

class RadarPage extends StatefulWidget {
  const RadarPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.backend,
    required this.onLogout,
    this.preferences = const SecureRadarPreferenceStore(),
    this.operationStore = const SecureRadarOperationStore(),
  });
  final Session session;
  final WorkspaceBackend workspace;
  final RadarBackend backend;
  final Future<void> Function() onLogout;
  final RadarPreferenceStore preferences;
  final RadarOperationStore operationStore;
  @override
  State<RadarPage> createState() => _RadarPageState();
}

class _RadarPageState extends State<RadarPage> with WidgetsBindingObserver {
  late final RadarController state;
  bool get independentPilot {
    final backend = widget.backend;
    return backend is HttpRadarBackend && backend.independent;
  }

  bool get limitedSession => widget.session.user["radar_only"] == true;
  final queryField = TextEditingController();
  bool dark = true, listOnly = false, immersive = false;
  double? mapZoom;
  bool continuous = false;
  Timer? autoExplore, sessionClock;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    state = RadarController(
      widget.session,
      widget.workspace,
      widget.backend,
      widget.preferences,
      operationStore: widget.operationStore,
    );
    sessionClock = Timer.periodic(
      const Duration(seconds: 5),
      (_) => state.expireAuto(),
    );
    _initialize();
  }

  Future<void> _initialize([BrandChoice? b]) async {
    mapZoom = null;
    continuous = false;
    autoExplore?.cancel();
    await state.initialize(b);
    if (mounted) {
      queryField.text = state.query;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    sessionClock?.cancel();
    autoExplore?.cancel();
    state.dispose();
    queryField.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    if (lifecycle != AppLifecycleState.resumed) {
      autoExplore?.cancel();
      state.pauseAuto('Sessão pausada ao sair da tela ativa.');
      if (mounted && continuous) setState(() => continuous = false);
    }
  }

  Future<void> openScheduledJobs() async {
    final backend = widget.backend;
    final brand = state.brand;
    if (backend is! HttpRadarBackend ||
        brand == null ||
        !state.pilotJobsEnabled) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RadarJobsPage(
          backend: backend,
          session: widget.session,
          brand: brand,
          initialQuery: state.query,
          location: state.location,
          point: state.center,
          radius: state.filters.radius,
        ),
      ),
    );
  }

  Future<void> auto() async {
    if (state.autoArmed) {
      autoExplore?.cancel();
      state.pauseAuto();
      setState(() => continuous = false);
      return;
    }
    if (!state.canArm) return;
    final selected =
        await showDialog<({int limit, bool validate, String? template})>(
          context: context,
          builder: (c) => _AutoDialog(
            canValidate:
                !independentPilot && state.access?.modules['whatsapp'] == true,
            brand: state.brand!.name,
            onHub: state.access?.modules['automations'] == true
                ? () {
                    Navigator.pop(c);
                    path('/automacoes');
                  }
                : null,
          ),
        );
    if (selected == null || !mounted || !state.canArm) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => continuous = false);
    await state.armAuto(
      selected.limit,
      validate: selected.validate,
      draftTemplate: selected.template,
    );
  }

  Future<void> showDrafts() async {
    if (state.drafts.isEmpty) return;
    final drafts = state.drafts.values.toList().reversed.take(100).toList();
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Rascunhos de abordagem (${drafts.length})'),
        backgroundColor: Colors.white,
        constraints: const BoxConstraints(maxWidth: 580),
        content: SizedBox(
          width: 500,
          height: MediaQuery.sizeOf(c).height < 700 ? 280 : 420,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Prontos para revisão. Nenhuma mensagem foi enviada.',
                style: TextStyle(fontSize: 12, color: muted),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: ListView.separated(
                  itemCount: drafts.length,
                  separatorBuilder: (_, __) => const Divider(),
                  itemBuilder: (context, i) {
                    final d = drafts[i];
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                d.name,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Copiar rascunho',
                              icon: const Icon(Icons.copy, size: 18),
                              onPressed: () async {
                                await Clipboard.setData(
                                  ClipboardData(text: d.text),
                                );
                                if (c.mounted) {
                                  ScaffoldMessenger.of(c).showSnackBar(
                                    const SnackBar(
                                      content: Text('Rascunho copiado.'),
                                    ),
                                  );
                                }
                              },
                            ),
                          ],
                        ),
                        SelectableText(
                          d.text,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ],
                    );
                  },
                ),
              ),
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
  }

  void _move(LatLng center) {
    state.move(center);
    autoExplore?.cancel();
    if ((continuous || state.autoArmed) && !state.writing && !state.uncertain) {
      autoExplore = Timer(const Duration(milliseconds: 1000), () {
        if (mounted &&
            (continuous || state.autoArmed) &&
            state.changed &&
            state.canSearch) {
          state.search();
        }
      });
    }
  }

  void _toggleContinuous() {
    autoExplore?.cancel();
    if (state.autoArmed) state.pauseAuto("Exploração sem captura selecionada.");
    setState(() => continuous = !continuous);
  }

  void path(String p) {
    if (limitedSession) return;
    autoExplore?.cancel();
    state.pauseAuto("Sessão pausada ao abrir outra ferramenta.");
    openDesktopDestination(
      context,
      path: p,
      currentPath: '/busca',
      session: widget.session,
      access: state.access,
      enabled: !state.writing && !state.connecting && !state.expired,
    );
  }

  Future<void> brand() async {
    if (state.writing || state.connecting || state.recovering) return;
    final b = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Organizações',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20),
              ),
            ),
            for (final b in state.brands)
              ListTile(
                title: Text(b.name),
                enabled: b.available,
                trailing: b.id == state.brand?.id
                    ? const Icon(Icons.check)
                    : null,
                onTap: b.available ? () => Navigator.pop(c, b) : null,
              ),
          ],
        ),
      ),
    );
    if (b != null && mounted && b.id != state.brand?.id) await _initialize(b);
  }

  Future<void> location() async {
    if (state.writing || state.uncertain) return;
    final picked = await showDialog<RadarPlace>(
      context: context,
      builder: (c) => _LocationPicker(state: state),
    );
    if (mounted) {
      state.cancelLookup();
      if (picked != null) {
        mapZoom = null;
        state.choose(picked);
      }
    }
  }

  Future<void> filters() async {
    if (state.writing || state.uncertain) return;
    final f = await showDialog<RadarFilters>(
      context: context,
      builder: (c) => _FiltersDialog(initial: state.filters),
    );
    if (f != null && mounted) state.adjustFilters(f);
  }

  Future<void> detail(RadarProspect item) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (c) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Status(item: item),
            const SizedBox(height: 10),
            Text(
              item.name,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            if (item.address.isNotEmpty)
              Text(item.address, style: const TextStyle(color: muted)),
            const SizedBox(height: 14),
            Row(
              children: [
                const Icon(Icons.star, color: Colors.amber, size: 19),
                const SizedBox(width: 4),
                Text(
                  '${item.rating.toStringAsFixed(1)} · ${item.reviews} avaliações',
                ),
              ],
            ),
            if (item.phone.isNotEmpty)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.phone_outlined),
                title: Text(item.phone),
              ),
            if (item.website.isNotEmpty)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.language),
                title: Text(item.website, overflow: TextOverflow.ellipsis),
              ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed:
                    !item.captured &&
                        !state.changed &&
                        !state.uncertain &&
                        !state.writing &&
                        !state.loading &&
                        !state.stale
                    ? () {
                        state.toggle(item);
                        Navigator.pop(c);
                      }
                    : null,
                child: Text(
                  item.captured
                      ? 'Já está no CRM'
                      : state.selected.contains(item.id)
                      ? 'Remover da seleção'
                      : 'Selecionar para captura',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> capture() async {
    if (!state.canCapture) return;
    final count = state.selection.length;
    final result = await showDialog<bool>(
      context: context,
      builder: (c) => _CaptureDialog(
        count: count,
        brand: state.brand!.name,
        canValidate:
            !independentPilot && state.access?.modules['whatsapp'] == true,
      ),
    );
    if (result != null && mounted) {
      await state.capture(validate: result);
    }
  }

  Future<void> reconcile() async => state.recover();

  Future<void> closeOperation() async {
    final review = state.operation?.status == 'review';
    if (state.pendingId == null || state.operation?.status == 'running') return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: Colors.white,
        constraints: const BoxConstraints(maxWidth: 480),
        title: Text(
          review ? 'Conferiu os contatos no CRM?' : 'Encerrar tentativa?',
        ),
        content: Text(
          review
              ? 'Só confirme após conferir os registros. A operação anterior não será repetida.'
              : 'A tentativa não foi encontrada. Vamos encerrá-la no servidor para impedir uma captura tardia.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(review ? 'Conferi' : 'Encerrar'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await state.closePending(acknowledge: review);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      final width = MediaQuery.sizeOf(context).width, desktop = width >= 1160;
      final mobile = width < 600;
      return PopScope(
        canPop: !state.writing,
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          body: SafeArea(
            child: Column(
              children: [
                Container(
                  color: Colors.white,
                  padding: EdgeInsets.symmetric(
                    horizontal: mobile ? 12 : 22,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: limitedSession
                            ? 'Sair do Radar'
                            : 'Assistente',
                        onPressed: state.writing
                            ? null
                            : limitedSession
                            ? widget.onLogout
                            : () => Navigator.pushReplacementNamed(
                                context,
                                '/assistente',
                                arguments: widget.session,
                              ),
                        icon: Icon(
                          limitedSession
                              ? Icons.logout
                              : Icons.arrow_back_ios_new,
                          size: 19,
                        ),
                      ),
                      const Icon(Icons.radar, color: emerald, size: 28),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Radar',
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            if (!mobile || independentPilot)
                              Text(
                                limitedSession
                                    ? 'Sessão exclusiva do Radar'
                                    : independentPilot
                                    ? 'Piloto independente'
                                    : 'Prospecção inteligente',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: muted,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const DesktopMenuSwitch(),
                      if (desktop) const SizedBox(width: 14),
                      TextButton.icon(
                        onPressed:
                            state.writing ||
                                state.connecting ||
                                state.recovering
                            ? null
                            : brand,
                        icon: const Icon(Icons.business_outlined, size: 17),
                        label: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: mobile ? 112 : 210,
                          ),
                          child: Text(
                            state.brand?.name ?? 'Organização',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      if (!mobile && !limitedSession)
                        IconButton(
                          tooltip: 'Sair',
                          onPressed: state.writing ? null : widget.onLogout,
                          icon: const Icon(Icons.logout, size: 18),
                        ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: line),
                Expanded(
                  child: DesktopMenuFrame(
                    currentPath: '/busca',
                    access: limitedSession ? null : state.access,
                    enabled:
                        !limitedSession &&
                        !state.writing &&
                        !state.connecting &&
                        !state.expired,
                    onPath: path,
                    child: state.connecting
                        ? const Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                CircularProgressIndicator(),
                                SizedBox(height: 14),
                                Text('Carregando organização…'),
                              ],
                            ),
                          )
                        : !state.allowed
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.lock_outline,
                                    size: 40,
                                    color: muted,
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    state.error ??
                                        'Radar indisponível nesta organização.',
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 12),
                                  FilledButton(
                                    onPressed: state.expired
                                        ? widget.onLogout
                                        : brand,
                                    child: Text(
                                      state.expired
                                          ? 'Entrar novamente'
                                          : 'Escolher organização',
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: () => _initialize(),
                                    child: const Text('Tentar novamente'),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : LayoutBuilder(
                            builder: (c, box) {
                              final wide = box.maxWidth >= 1000;
                              final compact = box.maxWidth < 600;
                              final controls = _Controls(
                                state: state,
                                queryField: queryField,
                                onLocation: location,
                                onFilters: filters,
                                continuous: continuous,
                                onContinuous: _toggleContinuous,
                              );
                              final map = RadarMap(
                                key: ValueKey(state.brand!.id),
                                initialZoom: mapZoom,
                                onZoom: (z) => mapZoom = z,
                                center: state.center,
                                radius: state.filters.radius,
                                items: state.changed ? [] : state.items,
                                selected: state.selected,
                                onMove: _move,
                                onPickCenter: (p) => state.choose(
                                  RadarPlace("Área selecionada no mapa", p),
                                ),
                                onTap: detail,
                                dark: dark,
                                onTheme: () => setState(() => dark = !dark),
                                dirty: state.changed,
                                loading: state.loading,
                                locked: state.writing || state.uncertain,
                                onSearch: state.canSearch ? state.search : null,
                              );
                              final results = _Results(
                                state: state,
                                onDetail: detail,
                                onCapture: capture,
                                onReconcile: reconcile,
                                onCloseOperation: closeOperation,
                              );
                              final toggle = Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      state.searched
                                          ? '${state.items.length} empresas na área'
                                          : 'Explore empresas próximas',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                  if (state.drafts.isNotEmpty)
                                    IconButton(
                                      tooltip: 'Rascunhos de abordagem',
                                      onPressed: showDrafts,
                                      icon: Badge(
                                        label: Text('${state.drafts.length}'),
                                        child: const Icon(Icons.edit_note),
                                      ),
                                    ),
                                  IconButton(
                                    tooltip: listOnly
                                        ? 'Mostrar mapa'
                                        : 'Mostrar lista',
                                    onPressed: () => setState(() {
                                      listOnly = !listOnly;
                                      immersive = false;
                                    }),
                                    icon: Icon(
                                      listOnly
                                          ? Icons.map_outlined
                                          : Icons.view_list_outlined,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: immersive
                                        ? 'Sair da tela cheia'
                                        : 'Mapa em tela cheia',
                                    onPressed: () => setState(() {
                                      immersive = !immersive;
                                      listOnly = false;
                                    }),
                                    icon: Icon(
                                      immersive
                                          ? Icons.fullscreen_exit
                                          : Icons.fullscreen,
                                    ),
                                  ),
                                ],
                              );
                              return Padding(
                                padding: EdgeInsets.fromLTRB(
                                  compact ? 10 : 18,
                                  compact ? 8 : 16,
                                  compact ? 10 : 18,
                                  compact ? 8 : 16,
                                ),
                                child: Column(
                                  children: [
                                    if (!immersive) controls,
                                    _AutoBar(
                                      state: state,
                                      onAuto: auto,
                                      onRecover: reconcile,
                                    ),
                                    if (state.pilotJobsEnabled && !immersive)
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: TextButton.icon(
                                          onPressed: state.writing
                                              ? null
                                              : openScheduledJobs,
                                          icon: const Icon(
                                            Icons.event_available_outlined,
                                            size: 19,
                                          ),
                                          label: const Text(
                                            'Captação agendada',
                                          ),
                                        ),
                                      ),
                                    if (state.error != null)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 5),
                                        child: Text(
                                          state.error!,
                                          style: const TextStyle(
                                            color: Colors.red,
                                            fontSize: 12,
                                          ),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    toggle,
                                    Expanded(
                                      child: LayoutBuilder(
                                        builder: (context, available) {
                                          if (immersive) return map;
                                          if (wide && !listOnly) {
                                            return Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.stretch,
                                              children: [
                                                Expanded(flex: 7, child: map),
                                                const SizedBox(width: 14),
                                                SizedBox(
                                                  width: 350,
                                                  child: results,
                                                ),
                                              ],
                                            );
                                          }
                                          if (listOnly) return results;
                                          // On short mobile workspaces, avoid compressing the result card
                                          // below its readable height. The existing map/list toggle
                                          // still exposes the complete results and capture controls.
                                          if (compact &&
                                              available.maxHeight < 330) {
                                            return map;
                                          }
                                          return Column(
                                            children: [
                                              Expanded(
                                                flex: compact ? 6 : 7,
                                                child: map,
                                              ),
                                              const SizedBox(height: 10),
                                              Expanded(flex: 4, child: results),
                                            ],
                                          );
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                ),
                if (!desktop && !limitedSession)
                  Container(
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      border: Border(top: BorderSide(color: line)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _Nav(
                          icon: Icons.auto_awesome_outlined,
                          label: 'Assistente',
                          tap: () => path('/assistente'),
                        ),
                        _Nav(
                          icon: Icons.people_outline,
                          label: 'Leads',
                          tap: () => path('/leads'),
                        ),
                        const _Nav(
                          icon: Icons.radar,
                          label: 'Radar',
                          active: true,
                        ),
                      ],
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

class _Nav extends StatelessWidget {
  const _Nav({
    required this.icon,
    required this.label,
    this.active = false,
    this.tap,
  });
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback? tap;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: tap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: active ? emerald : muted, size: 22),
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: active ? FontWeight.w700 : FontWeight.w400,
              color: active ? emerald : muted,
            ),
          ),
        ],
      ),
    ),
  );
}
