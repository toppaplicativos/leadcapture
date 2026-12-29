import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../backend.dart';
import '../design.dart';
import '../landing.dart';
import 'api.dart';
import 'navigation.dart';

enum DesktopMenuMode { agentic, icons }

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
      mode = value == DesktopMenuMode.icons.name
          ? DesktopMenuMode.icons
          : DesktopMenuMode.agentic;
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
  static bool icons(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= 1160 &&
      of(context)?.mode == DesktopMenuMode.icons;
}

class DesktopMenuSwitch extends StatelessWidget {
  const DesktopMenuSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = DesktopMenuScope.of(context);
    if (controller == null || MediaQuery.sizeOf(context).width < 1160) {
      return const SizedBox.shrink();
    }
    return Container(
      key: const Key('desktop-menu-switch'),
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0xfff5f6f5),
        border: Border.all(color: line),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final item in const [
            (
              DesktopMenuMode.icons,
              'Ícones',
              Icons.grid_view_rounded,
              'Navegação por ícones',
            ),
            (
              DesktopMenuMode.agentic,
              'Agêntico',
              Icons.auto_awesome_outlined,
              'Navegação agêntica',
            ),
          ])
            Tooltip(
              message: item.$4,
              child: Semantics(
                selected: controller.mode == item.$1,
                child: TextButton.icon(
                  key: ValueKey('desktop-menu-${item.$1.name}'),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    minimumSize: const Size(0, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    backgroundColor: controller.mode == item.$1
                        ? const Color(0xffe1ede5)
                        : Colors.transparent,
                    foregroundColor: controller.mode == item.$1
                        ? emerald
                        : muted,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    textStyle: const TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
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
                  icon: Icon(item.$3, size: 17),
                  label: Text(
                    item.$2,
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: controller.mode == item.$1 ? emerald : muted,
                    ),
                  ),
                ),
              ),
            ),
        ],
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
}) async {
  if (!enabled || path == currentPath || legacyPath(path) == null) return;
  final tools = [...desktopPrimaryTools, ...toolGroups.values.expand((t) => t)];
  final matching = tools.where((tool) => tool.path == path);
  if (matching.isEmpty || !desktopToolAllowed(access, matching.first)) return;
  if (isNativeWorkspacePath(path)) {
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
  if (open == true && context.mounted) await openExisting(context, path);
}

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
    if (MediaQuery.sizeOf(context).width < 1160) return child;
    final icons = DesktopMenuScope.icons(context);
    return Row(
      children: [
        if (icons &&
            access?.brandActive == true &&
            access?.maintenance == false)
          _DesktopRail(
            currentPath: currentPath,
            access: access,
            enabled: enabled,
            onPath: onPath,
          ),
        Expanded(key: const ValueKey('desktop-content'), child: child),
      ],
    );
  }
}

class _DesktopRail extends StatelessWidget {
  const _DesktopRail({
    required this.currentPath,
    required this.access,
    required this.enabled,
    required this.onPath,
  });
  final String currentPath;
  final WorkspaceAccess? access;
  final bool enabled;
  final ValueChanged<String> onPath;

  Future<void> _all(BuildContext context) async {
    final path = await showDialog<String>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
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
                const SizedBox(height: 4),
                Expanded(
                  child: ListView(
                    children: [
                      for (final group in toolGroups.entries)
                        if (group.value.any(
                          (t) => desktopToolAllowed(access, t),
                        )) ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 12, 8, 5),
                            child: Text(
                              group.key,
                              style: const TextStyle(
                                color: muted,
                                fontWeight: FontWeight.w700,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          for (final tool in group.value.where(
                            (t) => desktopToolAllowed(access, t),
                          ))
                            ListTile(
                              dense: true,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              selected: currentPath == tool.path,
                              selectedTileColor: const Color(0xffe8f1eb),
                              leading: Icon(
                                tool.icon,
                                size: 21,
                                color: currentPath == tool.path
                                    ? emerald
                                    : muted,
                              ),
                              title: Text(tool.label),
                              trailing: isNativeWorkspacePath(tool.path)
                                  ? const Icon(Icons.chevron_right, size: 18)
                                  : const Text(
                                      'Web',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: muted,
                                      ),
                                    ),
                              onTap: () =>
                                  Navigator.pop(dialogContext, tool.path),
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
    if (path != null && context.mounted) onPath(path);
  }

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('desktop-icon-rail'),
    width: 76,
    decoration: const BoxDecoration(
      color: Color(0xfff9faf8),
      border: Border(right: BorderSide(color: line)),
    ),
    child: Column(
      children: [
        const SizedBox(height: 12),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            children: [
              for (final tool in desktopPrimaryTools.where(
                (t) => desktopToolAllowed(access, t),
              ))
                _RailButton(
                  label: tool.label,
                  icon: tool.icon,
                  active: tool.path == currentPath,
                  tooltip: isNativeWorkspacePath(tool.path)
                      ? 'Abrir ${tool.label}'
                      : 'Abrir ${tool.label} no web',
                  onTap: enabled ? () => onPath(tool.path) : null,
                ),
            ],
          ),
        ),
        const Divider(height: 1, color: line),
        Padding(
          padding: const EdgeInsets.all(8),
          child: _RailButton(
            label: 'Mais',
            icon: Icons.apps_rounded,
            tooltip: 'Todas as ferramentas',
            onTap: enabled ? () => _all(context) : null,
          ),
        ),
      ],
    ),
  );
}

class _RailButton extends StatelessWidget {
  const _RailButton({
    required this.label,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
  });
  final String label, tooltip;
  final IconData icon;
  final VoidCallback? onTap;
  final bool active;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Tooltip(
      message: tooltip,
      child: Semantics(
        selected: active,
        button: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(11),
          child: Container(
            height: 58,
            decoration: BoxDecoration(
              color: active ? const Color(0xffe5efe8) : Colors.transparent,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 22, color: active ? emerald : muted),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.1,
                    color: active ? emerald : muted,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
