import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../backend.dart';
import '../design.dart';
import '../landing.dart';
import 'api.dart';
import 'navigation.dart';

enum DesktopMenuMode { agentic, icons, expanded }

const desktopMenuBreakpoint = 1160.0;
const desktopRailWidth = 68.0;
const desktopPanelWidth = 244.0;

abstract interface class DesktopMenuStore {
  Future<String?> read();
  Future<void> write(String mode);
}

/// A presentation preference for this installation, independent of credentials.
class SecureDesktopMenuStore implements DesktopMenuStore {
  const SecureDesktopMenuStore();
  static const _storage = FlutterSecureStorage();
  static const _key = 'leadcapture.flutter.desktop-menu.v1';
  @override
  Future<String?> read() => _storage.read(key: _key);
  @override
  Future<void> write(String mode) => _storage.write(key: _key, value: mode);
}

class DesktopMenuController extends ChangeNotifier {
  DesktopMenuController(this.store);
  final DesktopMenuStore store;
  DesktopMenuMode mode = DesktopMenuMode.agentic;
  bool loading = true, saving = false;
  bool _disposed = false;
  String? error;

  Future<void> restore() async {
    try {
      final value = await store.read();
      if (_disposed) return;
      mode = DesktopMenuMode.values.firstWhere(
        (m) => m.name == value,
        orElse: () => DesktopMenuMode.agentic,
      );
    } catch (_) {
      // Storage may be unavailable on an unsecured or restricted browser.
      // A preference must never prevent access to the app.
    } finally {
      if (!_disposed) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> select(DesktopMenuMode value) async {
    if (_disposed || loading || saving || (mode == value && error == null)) {
      return;
    }
    mode = value;
    saving = true;
    error = null;
    notifyListeners();
    try {
      await store.write(value.name);
    } catch (_) {
      if (!_disposed) {
        error =
            'Menu alterado nesta sessão, mas a preferência não pôde ser salva.';
      }
    } finally {
      if (!_disposed) {
        saving = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class DesktopMenuHost extends StatefulWidget {
  const DesktopMenuHost({super.key, required this.store, required this.child});
  final DesktopMenuStore store;
  final Widget child;
  @override
  State<DesktopMenuHost> createState() => _DesktopMenuHostState();
}

class _DesktopMenuHostState extends State<DesktopMenuHost> {
  late final DesktopMenuController controller;
  @override
  void initState() {
    super.initState();
    controller = DesktopMenuController(widget.store)..restore();
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      DesktopMenuScope(controller: controller, child: widget.child);
}

class DesktopMenuScope extends InheritedNotifier<DesktopMenuController> {
  const DesktopMenuScope({
    super.key,
    required DesktopMenuController controller,
    required super.child,
  }) : super(notifier: controller);
  static DesktopMenuController? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DesktopMenuScope>()?.notifier;
  static bool desktop(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= desktopMenuBreakpoint;
  static DesktopMenuMode mode(BuildContext context) =>
      of(context)?.mode ?? DesktopMenuMode.agentic;
  static bool classic(BuildContext context) =>
      desktop(context) && mode(context) != DesktopMenuMode.agentic;
  static double contentWidth(BuildContext context) =>
      MediaQuery.sizeOf(context).width -
      (desktop(context) && of(context) != null
          ? mode(context) == DesktopMenuMode.icons
                ? desktopRailWidth
                : desktopPanelWidth
          : 0);
}

/// The mode switch lives inside the same sidebar on every internal screen.
class DesktopMenuSwitch extends StatelessWidget {
  const DesktopMenuSwitch({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final controller = DesktopMenuScope.of(context);
    if (controller == null || !DesktopMenuScope.desktop(context)) {
      return const SizedBox.shrink();
    }
    final children = [
      for (final item in const [
        (
          DesktopMenuMode.icons,
          Icons.view_sidebar_outlined,
          'Recolher: somente ícones',
        ),
        (
          DesktopMenuMode.expanded,
          Icons.list_alt_rounded,
          'Expandir: lista de ferramentas',
        ),
        (
          DesktopMenuMode.agentic,
          Icons.auto_awesome_outlined,
          'Navegação conversacional',
        ),
      ])
        Semantics(
          selected: controller.mode == item.$1,
          child: IconButton(
            key: ValueKey('desktop-menu-${item.$1.name}'),
            tooltip: item.$3,
            isSelected: controller.mode == item.$1,
            style: IconButton.styleFrom(
              backgroundColor: controller.mode == item.$1
                  ? const Color(0xffe1ede5)
                  : Colors.transparent,
              foregroundColor: controller.mode == item.$1 ? emerald : muted,
            ),
            onPressed: controller.loading || controller.saving
                ? null
                : () async {
                    await controller.select(item.$1);
                    if (context.mounted && controller.error != null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(controller.error!)),
                      );
                    }
                  },
            icon: Icon(item.$2, size: 20),
          ),
        ),
    ];
    return Container(
      key: const Key('desktop-menu-switch'),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0xfff5f6f5),
        border: Border.all(color: line),
        borderRadius: BorderRadius.circular(12),
      ),
      child: compact
          ? Column(mainAxisSize: MainAxisSize.min, children: children)
          : Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: children,
            ),
    );
  }
}

const _agent = WorkspaceTool(
  'Assistente',
  Icons.auto_awesome_outlined,
  '/assistente',
  module: 'agent_workspace',
);
const desktopPrimaryTools = [
  _agent,
  WorkspaceTool('Painel', Icons.dashboard_outlined, '/dashboard'),
  WorkspaceTool(
    'Leads',
    Icons.people_outline,
    '/leads',
    module: 'prospect_radar',
  ),
  WorkspaceTool('Radar', Icons.radar, '/busca', module: 'prospect_radar'),
  WorkspaceTool('Clientes', Icons.contacts_outlined, '/clientes'),
  WorkspaceTool(
    'Mensagens',
    Icons.chat_bubble_outline,
    '/mensagens',
    module: 'whatsapp',
  ),
  WorkspaceTool(
    'Conexões',
    Icons.link_rounded,
    '/whatsapp',
    module: 'whatsapp',
  ),
  WorkspaceTool(
    'Produtos',
    Icons.inventory_2_outlined,
    '/produtos',
    module: 'catalog',
  ),
  WorkspaceTool(
    'Estoque',
    Icons.inventory_outlined,
    '/estoque',
    module: 'catalog',
  ),
  WorkspaceTool(
    'Pedidos',
    Icons.receipt_long_outlined,
    '/pedidos',
    module: 'catalog',
  ),
  WorkspaceTool(
    'Campanhas',
    Icons.campaign_outlined,
    '/campanhas',
    module: 'campaigns',
  ),
  WorkspaceTool(
    'Automações',
    Icons.bolt_outlined,
    '/automacoes',
    module: 'automations',
  ),
  WorkspaceTool('Notificações', Icons.notifications_none, '/notificacoes'),
];

bool desktopToolAllowed(WorkspaceAccess? access, WorkspaceTool tool) {
  if (access == null || !access.brandActive || access.maintenance) return false;
  // Keep the Assistant available as the entry point even when its plan is
  // disabled: it presents the actual unavailable state, not fake features.
  if (tool.path == '/assistente') return true;
  return access.allows(tool.module);
}

bool isNativeWorkspacePath(String path) =>
    path == '/assistente' ||
    path == '/leads' ||
    path == '/busca' ||
    path == '/mensagens' ||
    path == '/whatsapp' ||
    path == '/clientes' ||
    path == '/dashboard' ||
    path == '/produtos' ||
    path == '/estoque' ||
    path == '/pedidos' ||
    path == '/tirar-pedido' ||
    path == '/loja' ||
    path == '/pagamentos' ||
    path == '/frete' ||
    path == '/cupons' ||
    path == '/notificacoes' ||
    path == '/campanhas' ||
    path == '/automacoes' ||
    path == '/fluxos' ||
    path == '/afiliados' ||
    path == '/criativos' ||
    path == '/instagram' ||
    path == '/configuracoes' ||
    path == '/galeria' ||
    path == '/privacidade/solicitacoes';

/// Direct navigation never sends an AI command, and an unmigrated route
/// always opens the existing web app only after an explicit click.
Future<void> openDesktopDestination(
  BuildContext context, {
  required String path,
  required String currentPath,
  required Session session,
  required WorkspaceAccess? access,
  required bool enabled,
  Future<bool> Function()? confirmLeave,
}) async {
  if (!enabled ||
      session.user['radar_only'] == true ||
      path == currentPath ||
      (!isNativeWorkspacePath(path) && legacyPath(path) == null)) {
    return;
  }
  final tools = desktopAllTools;
  final matching = tools.where((tool) => tool.path == path);
  if (matching.isEmpty || !desktopToolAllowed(access, matching.first)) return;
  if (isNativeWorkspacePath(path)) {
    if (confirmLeave != null && !await confirmLeave()) return;
    if (!context.mounted) return;
    Navigator.of(context).pushReplacementNamed(path, arguments: session);
    return;
  }
  final open = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Abrir ${matching.first.label}?'),
      content: const Text(
        'Esta função continua no sistema web enquanto é migrada para Flutter.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(c, true),
          child: const Text('Abrir web'),
        ),
      ],
    ),
  );
  if (open != true || !context.mounted) return;
  if (confirmLeave != null && !await confirmLeave()) return;
  if (context.mounted) await openExisting(context, path);
}

/// Canonical navigation catalogue; every presented target is checked again
/// through openDesktopDestination before changing routes.
final desktopAllTools = <WorkspaceTool>[
  _agent,
  ...toolGroups.values.expand((group) => group),
];

class DesktopMenuFrame extends StatelessWidget {
  const DesktopMenuFrame({
    super.key,
    required this.currentPath,
    required this.access,
    required this.enabled,
    required this.onPath,
    required this.child,
  });
  final String currentPath;
  final WorkspaceAccess? access;
  final bool enabled;
  final ValueChanged<String> onPath;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final controller = DesktopMenuScope.of(context);
    // Public pages and isolated widget previews have no workspace frame.
    if (!DesktopMenuScope.desktop(context) || controller == null) return child;
    return Row(
      children: [
        _DesktopSidebar(
          key: const ValueKey('desktop-sidebar'),
          mode: controller.mode,
          currentPath: currentPath,
          access: access,
          enabled: enabled,
          onPath: onPath,
        ),
        // Stable key keeps the page's own controllers and drafts mounted
        // across presentation changes, without reloading its API.
        Expanded(key: const ValueKey('desktop-content'), child: child),
      ],
    );
  }
}

String _normalize(String value) {
  const from = 'áàâãäéèêëíìîïóòôõöúùûüç';
  const to = 'aaaaaeeeeiiiiooooouuuuc';
  value = value.toLowerCase();
  for (var i = 0; i < from.length; i++) {
    value = value.replaceAll(from[i], to[i]);
  }
  return value;
}

/// A conversational navigation intent is a local search, not an AI command.
/// No network requests, sends, or mutations happen while composing it.
List<WorkspaceTool> desktopNavigationMatches(
  String query,
  WorkspaceAccess? access,
) {
  final terms = _normalize(query)
      .split(RegExp(r'\s+'))
      .where(
        (t) =>
            t.isNotEmpty &&
            !const {
              'quero',
              'ir',
              'para',
              'abrir',
              'ver',
              'a',
              'o',
              'os',
              'as',
              'meus',
              'minhas',
              'de',
              'na',
              'no',
              'um',
              'uma',
              'mostrar',
            }.contains(t),
      );
  if (terms.isEmpty) return const [];
  return desktopAllTools
      .where((tool) {
        if (!desktopToolAllowed(access, tool)) return false;
        final group = toolGroups.entries
            .where((e) => e.value.contains(tool))
            .map((e) => e.key)
            .join(' ');
        final aliases = desktopPrimaryTools
            .where((t) => t.path == tool.path)
            .map((t) => t.label)
            .join(' ');
        final haystack = _normalize(
          '${tool.label} ${tool.path} $group $aliases',
        );
        return terms.every(haystack.contains);
      })
      .toList(growable: false);
}

class _DesktopSidebar extends StatefulWidget {
  const _DesktopSidebar({
    super.key,
    required this.mode,
    required this.currentPath,
    required this.access,
    required this.enabled,
    required this.onPath,
  });
  final DesktopMenuMode mode;
  final String currentPath;
  final WorkspaceAccess? access;
  final bool enabled;
  final ValueChanged<String> onPath;

  @override
  State<_DesktopSidebar> createState() => _DesktopSidebarState();
}

class _DesktopSidebarState extends State<_DesktopSidebar> {
  final query = TextEditingController();
  final activeDestination = GlobalKey();

  @override
  void initState() {
    super.initState();
    revealActive();
  }

  @override
  void didUpdateWidget(covariant _DesktopSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mode != widget.mode ||
        oldWidget.currentPath != widget.currentPath ||
        oldWidget.access != widget.access) {
      revealActive();
    }
  }

  void revealActive() {
    if (widget.mode == DesktopMenuMode.agentic) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = activeDestination.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(
          target,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
      }
    });
  }

  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  bool allowed(WorkspaceTool t) => desktopToolAllowed(widget.access, t);
  bool get available =>
      widget.access?.brandActive == true && widget.access?.maintenance == false;

  void open(WorkspaceTool t) {
    if (widget.enabled && allowed(t)) widget.onPath(t.path);
  }

  Widget destination(WorkspaceTool tool, {bool compact = false}) {
    final selected = tool.path == widget.currentPath;
    final usable = widget.enabled && allowed(tool);
    return Padding(
      key: selected && widget.mode != DesktopMenuMode.agentic
          ? activeDestination
          : null,
      padding: const EdgeInsets.only(bottom: 4),
      child: Tooltip(
        message: isNativeWorkspacePath(tool.path)
            ? 'Abrir ${tool.label}'
            : 'Abrir ${tool.label} no web',
        child: Semantics(
          label: tool.label,
          selected: selected,
          button: true,
          child: InkWell(
            key: ValueKey('desktop-tool-${tool.path}'),
            onTap: usable ? () => open(tool) : null,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              height: compact ? 48 : 42,
              padding: EdgeInsets.symmetric(horizontal: compact ? 0 : 10),
              decoration: BoxDecoration(
                color: selected ? const Color(0xffe1ede5) : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisAlignment: compact
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                children: [
                  Icon(tool.icon, size: 21, color: selected ? emerald : muted),
                  if (!compact) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        tool.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: selected ? emerald : const Color(0xff28352f),
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                    if (!isNativeWorkspacePath(tool.path))
                      const Icon(Icons.open_in_new, size: 13, color: muted),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget groupLabel(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 14, 10, 5),
    child: Text(
      text,
      style: const TextStyle(
        color: muted,
        fontSize: 11,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  Future<void> all() async {
    final selected = await showDialog<String>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.white,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600, maxHeight: 680),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 14, 22, 20),
            child: Column(
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Todas as ferramentas',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Fechar menu',
                      onPressed: () => Navigator.pop(dialogContext),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                Expanded(
                  child: ListView(
                    children: [
                      for (final group in toolGroups.entries)
                        if (group.value.any(allowed)) ...[
                          groupLabel(group.key),
                          for (final t in group.value.where(allowed))
                            ListTile(
                              dense: true,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              selected: widget.currentPath == t.path,
                              selectedTileColor: const Color(0xffe8f1eb),
                              leading: Icon(t.icon, size: 21, color: muted),
                              title: Text(t.label),
                              trailing: isNativeWorkspacePath(t.path)
                                  ? const Icon(Icons.chevron_right, size: 18)
                                  : const Text(
                                      'Web',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: muted,
                                      ),
                                    ),
                              onTap: () => Navigator.pop(dialogContext, t.path),
                            ),
                        ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (selected != null && mounted && widget.enabled) {
      final matches = desktopAllTools.where((t) => t.path == selected);
      if (matches.isNotEmpty) open(matches.first);
    }
  }

  Widget allButton(bool compact) => Tooltip(
    message: 'Todas as ferramentas',
    child: InkWell(
      onTap: widget.enabled && available ? all : null,
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        height: 45,
        child: Row(
          mainAxisAlignment: compact
              ? MainAxisAlignment.center
              : MainAxisAlignment.start,
          children: [
            const Icon(Icons.apps_rounded, color: muted, size: 22),
            if (!compact) ...[
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Todas as ferramentas',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );

  List<WorkspaceTool> get compactTools {
    final current = desktopAllTools.where((t) => t.path == widget.currentPath);
    final primary = desktopPrimaryTools.where(allowed).toList();
    if (current.isNotEmpty &&
        allowed(current.first) &&
        !primary.any((t) => t.path == widget.currentPath)) {
      primary.insert(primary.isEmpty ? 0 : 1, current.first);
    }
    return primary;
  }

  List<Widget> get conversational {
    final current = desktopAllTools.where((t) => t.path == widget.currentPath);
    final matches = desktopNavigationMatches(query.text, widget.access);
    final typing = query.text.trim().isNotEmpty;
    return [
      const SizedBox(height: 5),
      const Text(
        'Navegação conversacional',
        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 5),
      const Text(
        'Onde você quer ir?',
        style: TextStyle(fontSize: 12, color: muted),
      ),
      const SizedBox(height: 12),
      TextField(
        key: const Key('desktop-navigation-query'),
        controller: query,
        enabled: widget.enabled,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          hintText: 'Ex.: abrir campanhas',
          hintStyle: const TextStyle(fontSize: 12),
          prefixIcon: const Icon(Icons.search, size: 19),
          suffixIcon: typing
              ? IconButton(
                  tooltip: 'Limpar busca de ferramentas',
                  onPressed: () {
                    query.clear();
                    setState(() {});
                  },
                  icon: const Icon(Icons.close, size: 17),
                )
              : null,
          isDense: true,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      const SizedBox(height: 11),
      if (typing) ...[
        groupLabel('Resultados de navegação'),
        if (matches.isEmpty)
          const Padding(
            padding: EdgeInsets.all(9),
            child: Text(
              'Nenhuma ferramenta disponível com esse nome.',
              style: TextStyle(fontSize: 12, color: muted),
            ),
          ),
        for (final t in matches) destination(t),
      ] else ...[
        if (current.isNotEmpty) ...[
          groupLabel('Você está aqui'),
          destination(current.first),
        ],
        groupLabel('Ir para'),
        for (final t in desktopPrimaryTools.where(
          (t) =>
              allowed(t) &&
              t.path != widget.currentPath &&
              const [
                '/assistente',
                '/dashboard',
                '/leads',
                '/mensagens',
                '/campanhas',
                '/automacoes',
              ].contains(t.path),
        ))
          destination(t),
      ],
      const SizedBox(height: 10),
      const Divider(color: line),
      const Text(
        'Busca local de ferramentas. Para conversar com a IA, abra o Assistente.',
        style: TextStyle(color: muted, fontSize: 11, height: 1.4),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final compact = widget.mode == DesktopMenuMode.icons;
    return Container(
      key: Key(
        compact
            ? 'desktop-icon-rail'
            : widget.mode == DesktopMenuMode.expanded
            ? 'desktop-expanded-rail'
            : 'desktop-agentic-rail',
      ),
      width: compact ? desktopRailWidth : desktopPanelWidth,
      decoration: const BoxDecoration(
        color: Color(0xfff9faf8),
        border: Border(right: BorderSide(color: line)),
      ),
      padding: EdgeInsets.fromLTRB(8, 12, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DesktopMenuSwitch(compact: compact),
          const SizedBox(height: 10),
          const Divider(height: 1, color: line),
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 0 : 5,
                vertical: 8,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!available)
                    compact
                        ? const Tooltip(
                            message: 'Aguardando acesso à organização',
                            child: Icon(Icons.lock_outline, color: muted),
                          )
                        : const Padding(
                            padding: EdgeInsets.all(8),
                            child: Text(
                              'Navegação indisponível nesta sessão.',
                              style: TextStyle(color: muted, fontSize: 12),
                            ),
                          ),
                  if (available && compact)
                    for (final t in compactTools) destination(t, compact: true),
                  if (available && widget.mode == DesktopMenuMode.expanded) ...[
                    groupLabel('Organização'),
                    destination(_agent),
                    for (final group in toolGroups.entries)
                      if (group.value.any(allowed)) ...[
                        groupLabel(group.key),
                        for (final t in group.value.where(allowed))
                          destination(t),
                      ],
                  ],
                  if (available && widget.mode == DesktopMenuMode.agentic)
                    ...conversational,
                ],
              ),
            ),
          ),
          const Divider(height: 1, color: line),
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 0 : 6,
              vertical: 4,
            ),
            child: allButton(compact),
          ),
        ],
      ),
    );
  }
}
