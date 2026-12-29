import 'dart:async';
import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import '../workspace/desktop_navigation.dart';
import 'api.dart';
import 'controller.dart';
import '../platform_actions/api.dart';
import '../platform_actions/view.dart';
import '../platform_actions/controller.dart';
import '../notification_preferences/api.dart';
import '../notification_preferences/view.dart';
import '../orders/operations.dart' show OrderOperationMarker;

const _paper = Color(0xfff5f7f5),
    _line = Color(0xffe1e5e1),
    _soft = Color(0xffe2f3e9);
const _filters = {
  'all': 'Todas',
  'unread': 'Não lidas',
  'critical': 'Críticas',
  'action': 'Ação necessária',
  'archived': 'Arquivadas',
};
const _categories = {
  'orders': 'Pedidos',
  'sales': 'Vendas',
  'whatsapp': 'WhatsApp',
  'leads': 'Captação',
  'clients': 'Clientes',
  'stock': 'Estoque',
  'inventory': 'Estoque',
  'catalog': 'Catálogo',
  'products': 'Produtos',
  'campaigns': 'Campanhas',
  'system': 'Sistema',
  'tasks': 'Tarefas',
  'reports': 'Relatórios',
  'onboarding': 'Relacionamento',
};
const _destinations = {
  '/pedidos': 'Pedidos',
  '/whatsapp': 'WhatsApp',
  '/mensagens': 'Mensagens',
  '/leads': 'Leads',
  '/clientes': 'Clientes',
  '/estoque': 'Estoque',
  '/produtos': 'Produtos',
};
IconData _icon(Notice n) => switch (n.category) {
  'orders' || 'sales' => Icons.receipt_long_outlined,
  'whatsapp' => Icons.phone_in_talk_outlined,
  'leads' => Icons.radar,
  'clients' => Icons.person_outline,
  'stock' || 'inventory' => Icons.inventory_outlined,
  'catalog' || 'products' => Icons.shopping_bag_outlined,
  'campaigns' => Icons.campaign_outlined,
  'tasks' => Icons.task_alt,
  'reports' => Icons.insights_outlined,
  _ => Icons.notifications_none,
};
Color _priority(Notice n) => switch (n.priority) {
  'critical' => const Color(0xffa92f28),
  'high' => const Color(0xff96601e),
  _ => emerald,
};
String _time(Notice n) {
  final d = n.createdAt!.toLocal(), now = DateTime.now();
  final hh =
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  return d.year == now.year && d.month == now.month && d.day == now.day
      ? 'Hoje, $hh'
      : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')} · $hh';
}

class NotificationsPage extends StatefulWidget {
  const NotificationsPage({
    super.key,
    required this.session,
    required this.workspace,
    required this.backend,
    required this.onLogout,
    this.actionsBackend,
    this.preferencesBackend,
    this.taskMarker = const SecureTaskMarker(),
  });
  final Session session;
  final WorkspaceBackend workspace;
  final NotificationsBackend backend;
  final PlatformActionsBackend? actionsBackend;
  final NotificationPreferencesBackend? preferencesBackend;
  final OrderOperationMarker taskMarker;
  final Future<void> Function() onLogout;
  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage>
    with WidgetsBindingObserver {
  late final NotificationsController c;
  final search = TextEditingController();
  final listScroll = ScrollController(keepScrollOffset: false);
  Timer? debounce, poll;
  bool foreground = true,
      confirming = false,
      actionBusy = false,
      prefDirty = false;
  int currentTab = 0;
  bool get actionsMode => currentTab == 1;
  bool get prefsMode => currentTab == 2;
  late final actionsApi = widget.actionsBackend ?? HttpPlatformActionsBackend();
  late final preferencesApi =
      widget.preferencesBackend ?? HttpNotificationPreferencesBackend();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    c = NotificationsController(
      widget.session,
      widget.workspace,
      widget.backend,
    )..initialize();
    poll = Timer.periodic(const Duration(seconds: 25), (_) {
      if (foreground &&
          !confirming &&
          currentTab == 0 &&
          c.ready &&
          !c.loading &&
          !c.writing &&
          !c.stale &&
          debounce?.isActive != true) {
        c.load(quiet: true);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground && currentTab == 0 && c.ready && !c.loading && !c.writing) {
      c.load(quiet: true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    debounce?.cancel();
    poll?.cancel();
    search.dispose();
    listScroll.dispose();
    c.dispose();
    super.dispose();
  }

  void navigate(String route) {
    if (prefDirty) {
      snack('Salve ou descarte as preferências antes de sair.');
      return;
    }
    openDesktopDestination(
      context,
      path: route,
      currentPath: '/notificacoes',
      session: widget.session,
      access: c.access,
      enabled: c.ready && !c.writing && !actionBusy,
    );
  }

  void snack(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> brand() async {
    if (actionBusy || prefDirty) return;
    final choice = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
              title: Text(
                'Organização',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            for (final item in c.brands)
              ListTile(
                leading: const Icon(Icons.business_outlined),
                title: Text(item.name),
                enabled: item.available,
                trailing: item.id == c.brand?.id
                    ? const Icon(Icons.check, color: emerald)
                    : null,
                onTap: item.available ? () => Navigator.pop(ctx, item) : null,
              ),
          ],
        ),
      ),
    );
    if (mounted && choice != null && choice.id != c.brand?.id && !c.writing) {
      debounce?.cancel();
      search.clear();
      await c.initialize(choice);
    }
  }

  Future<void> change(Notice n, String action) async {
    try {
      await c.change(n, action);
      snack(switch (action) {
        'read' => 'Marcada como lida.',
        'unread' => 'Marcada como não lida.',
        'archive' => 'Notificação arquivada.',
        'restore' => 'Notificação restaurada.',
        _ => 'Atualizada.',
      });
    } catch (e) {
      snack('Não foi possível confirmar. Confira a lista atualizada.');
    }
  }

  Future<void> readAll() async {
    final snapshot = c.snapshot, b = c.brand;
    if (!c.editable || snapshot == null || b == null) return;
    confirming = true;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Marcar todas como lidas?'),
        content: Text(
          'Apenas as notificações não arquivadas de ${b.name}, existentes nesta consulta. Novas notificações serão preservadas.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirmar leitura'),
          ),
        ],
      ),
    );
    confirming = false;
    if (yes == true && mounted) {
      try {
        final n = await c.markAll(b.id, snapshot.asOf);
        if (n != null) snack('$n notificações marcadas como lidas.');
      } catch (_) {
        snack('Leitura não confirmada. Atualize a lista.');
      }
    }
  }

  Widget heading(bool compact) => Container(
    color: Colors.white,
    padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 24, vertical: 9),
    child: Row(
      children: [
        if (compact && c.selected != null && currentTab == 0)
          IconButton(
            tooltip: 'Voltar à lista',
            onPressed: c.writing ? null : () => c.choose(null),
            icon: const Icon(Icons.arrow_back),
          ),
        Expanded(
          flex: compact ? 4 : 2,
          child: Wordmark(size: compact ? 26 : 30),
        ),
        if (!compact) const Spacer(),
        if (!compact) const DesktopMenuSwitch(),
        Expanded(
          flex: compact ? 3 : 1,
          child: TextButton.icon(
            onPressed: c.writing || actionBusy || prefDirty ? null : brand,
            icon: const Icon(Icons.business_outlined, size: 17),
            label: Text(
              c.brand?.name ?? 'Organização',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        if (currentTab == 0)
          IconButton(
            tooltip: 'Atualizar',
            onPressed: c.writing
                ? null
                : () => c.ready ? c.load() : c.initialize(),
            icon: const Icon(Icons.refresh),
          ),
        if (!compact)
          IconButton(
            tooltip: 'Sair',
            onPressed: c.writing || actionBusy || prefDirty
                ? null
                : widget.onLogout,
            icon: const Icon(Icons.logout),
          ),
      ],
    ),
  );
  Widget skeleton() => ListView(
    padding: const EdgeInsets.all(18),
    children: [
      Container(
        height: 32,
        width: 180,
        decoration: BoxDecoration(
          color: _line,
          borderRadius: BorderRadius.circular(8),
        ),
      ),
      const SizedBox(height: 16),
      for (int i = 0; i < 6; i++)
        Container(
          height: 83,
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              const SizedBox(width: 14),
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: _line,
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(height: 13, width: 160, color: _line),
                    const SizedBox(height: 9),
                    Container(height: 9, width: 110, color: _line),
                  ],
                ),
              ),
            ],
          ),
        ),
    ],
  );
  Widget status(
    String title,
    String description, {
    IconData icon = Icons.info_outline,
  }) => Container(
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: _line),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: emerald, size: 21),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
              Text(
                description,
                style: const TextStyle(
                  color: muted,
                  fontSize: 12,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
  Widget metric(String key, String label, IconData icon, Color color) =>
      Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: () => setFilter(key),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: c.filter == key ? color : _line),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 19, color: color),
                const SizedBox(height: 9),
                Text(
                  c.snapshot?.counts[key]?.toString() ?? '—',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    color: color,
                  ),
                ),
                Text(
                  label,
                  style: const TextStyle(fontSize: 11, color: muted),
                  maxLines: 2,
                ),
              ],
            ),
          ),
        ),
      );
  void resetScroll() {
    if (listScroll.hasClients) listScroll.jumpTo(0);
  }

  void setFilter(String filter) {
    if (c.writing || c.filter == filter) return;
    debounce?.cancel();
    resetScroll();
    c.filter = filter;
    c.search = search.text.trim();
    c.load(clear: true);
  }

  Widget list(bool split) => RefreshIndicator(
    onRefresh: () => c.load(),
    child: ListView(
      controller: listScroll,
      padding: EdgeInsets.all(split ? 22 : 16),
      children: [
        Row(
          children: [
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Notificações',
                    style: TextStyle(
                      fontSize: 27,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.9,
                    ),
                  ),
                  Text(
                    'O que precisa da sua atenção.',
                    style: TextStyle(color: muted, fontSize: 13),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Marcar todas como lidas',
              onPressed: c.editable && (c.snapshot?.counts['unread'] ?? 0) > 0
                  ? readAll
                  : null,
              icon: const Icon(Icons.done_all_rounded, color: emerald),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            metric(
              'unread',
              'Não lidas',
              Icons.mark_email_unread_outlined,
              emerald,
            ),
            const SizedBox(width: 8),
            metric(
              'action',
              'Ações',
              Icons.fact_check_outlined,
              const Color(0xff96601e),
            ),
            const SizedBox(width: 8),
            metric(
              'critical',
              'Críticas',
              Icons.warning_amber_rounded,
              const Color(0xffa92f28),
            ),
          ],
        ),
        const SizedBox(height: 14),
        TextField(
          controller: search,
          enabled: !c.writing,
          maxLength: 120,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: 'Buscar notificações',
            counterText: '',
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(13),
              borderSide: BorderSide.none,
            ),
          ),
          onChanged: (v) {
            debounce?.cancel();
            debounce = Timer(const Duration(milliseconds: 350), () {
              resetScroll();
              c.search = v.trim();
              c.load(clear: true);
            });
          },
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: _line),
            borderRadius: BorderRadius.circular(12),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: c.category,
              isExpanded: true,
              icon: const Icon(Icons.tune_outlined, size: 19),
              items: [
                for (final e in noticeCategories.entries)
                  DropdownMenuItem(
                    value: e.key,
                    child: Text(e.value, style: const TextStyle(fontSize: 13)),
                  ),
              ],
              onChanged: c.writing
                  ? null
                  : (v) {
                      if (v != null && v != c.category) {
                        debounce?.cancel();
                        c.search = search.text.trim();
                        resetScroll();
                        c.category = v;
                        c.load(clear: true);
                      }
                    },
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final e in _filters.entries)
              ChoiceChip(
                label: Text(e.value, style: const TextStyle(fontSize: 11)),
                selected: c.filter == e.key,
                onSelected: c.writing ? null : (_) => setFilter(e.key),
                showCheckmark: false,
                selectedColor: _soft,
                side: BorderSide(color: c.filter == e.key ? emerald : _line),
              ),
          ],
        ),
        const SizedBox(height: 14),
        if (c.snapshot?.partial == true)
          status(
            'Dados parciais',
            'Uma fonte não respondeu. Os contadores mostram apenas registros confirmados.',
          ),
        if (c.snapshot != null && !c.snapshot!.mutationEnabled)
          status(
            'Modo consulta',
            'Alterações ainda não habilitadas nesta organização.',
          ),
        if (c.error != null)
          status(
            c.stale
                ? 'Exibindo consulta anterior'
                : 'Não foi possível atualizar',
            c.error!,
            icon: Icons.info_outline,
          ),
        if (c.loading && c.items.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: LinearProgressIndicator(minHeight: 3),
          ),
        if (c.items.isEmpty && !c.loading && c.error == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 42),
            child: Column(
              children: [
                Icon(Icons.notifications_off_outlined, size: 46, color: muted),
                SizedBox(height: 12),
                Text(
                  'Tudo em dia',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                ),
                Text(
                  'Nenhuma notificação neste filtro.',
                  style: TextStyle(color: muted),
                ),
              ],
            ),
          ),
        for (final n in c.items) tile(n),
        if (c.snapshot?.next != null)
          TextButton.icon(
            onPressed: c.loading || c.writing
                ? null
                : () => c.load(append: true),
            icon: const Icon(Icons.expand_more),
            label: const Text('Carregar mais'),
          ),
        const SizedBox(height: 10),
        const Text(
          'Somente desta organização · Notificações sem marca continuam no sistema atual.',
          style: TextStyle(color: muted, fontSize: 11, height: 1.4),
        ),
      ],
    ),
  );
  Widget tile(Notice n) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: Material(
      color: c.selected?.key == n.key ? _soft : Colors.white,
      borderRadius: BorderRadius.circular(15),
      child: InkWell(
        borderRadius: BorderRadius.circular(15),
        onTap: c.writing ? null : () => c.choose(n),
        child: Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            border: Border.all(
              color: c.selected?.key == n.key ? emerald : _line,
            ),
            borderRadius: BorderRadius.circular(15),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 43,
                height: 43,
                decoration: BoxDecoration(
                  color: _priority(n).withValues(alpha: .1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(_icon(n), color: _priority(n), size: 21),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            n.title,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: n.read
                                  ? FontWeight.w600
                                  : FontWeight.w800,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (!n.read && !n.archived)
                          Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              color: emerald,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      n.message,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: muted,
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        Text(
                          _categories[n.category] ?? 'Central',
                          style: TextStyle(
                            color: _priority(n),
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          _time(n),
                          style: const TextStyle(color: muted, fontSize: 10),
                        ),
                        if (n.actionRequired && !n.archived)
                          const Text(
                            'Ação necessária',
                            style: TextStyle(
                              color: Color(0xff96601e),
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right, color: muted, size: 18),
            ],
          ),
        ),
      ),
    ),
  );
  Widget detail() {
    final n = c.selected;
    if (n == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(25),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.notifications_outlined, size: 54, color: muted),
              SizedBox(height: 14),
              Text(
                'Selecione uma notificação',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
              SizedBox(height: 6),
              Text(
                'Veja detalhes e acompanhe a operação.',
                textAlign: TextAlign.center,
                style: TextStyle(color: muted),
              ),
            ],
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: _line),
            borderRadius: BorderRadius.circular(19),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  color: _priority(n).withValues(alpha: .1),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(_icon(n), color: _priority(n), size: 29),
              ),
              const SizedBox(height: 17),
              Text(
                n.title,
                style: const TextStyle(
                  fontSize: 25,
                  fontWeight: FontWeight.w800,
                  height: 1.2,
                  letterSpacing: -.7,
                ),
              ),
              const SizedBox(height: 9),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  Text(
                    _categories[n.category] ?? 'Central',
                    style: TextStyle(
                      color: _priority(n),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    _time(n),
                    style: const TextStyle(color: muted, fontSize: 12),
                  ),
                  Text(
                    n.archived
                        ? 'Arquivada'
                        : n.read
                        ? 'Lida'
                        : 'Não lida',
                    style: const TextStyle(color: muted, fontSize: 12),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              SelectableText(
                n.message,
                style: const TextStyle(fontSize: 15, height: 1.65),
              ),
              if (n.actionRequired && !n.archived) ...[
                const SizedBox(height: 20),
                status(
                  'Ação necessária',
                  'Confira a situação na área responsável antes de agir.',
                  icon: Icons.fact_check_outlined,
                ),
              ],
              if (n.route != null) ...[
                const SizedBox(height: 22),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: c.writing ? null : () => navigate(n.route!),
                    icon: const Icon(Icons.arrow_forward),
                    label: Text('Abrir ${_destinations[n.route]}'),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              const Divider(),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: c.editable
                        ? () => change(n, n.read ? 'unread' : 'read')
                        : null,
                    icon: Icon(
                      n.read ? Icons.mark_email_unread_outlined : Icons.done,
                    ),
                    label: Text(n.read ? 'Marcar não lida' : 'Marcar lida'),
                  ),
                  OutlinedButton.icon(
                    onPressed: c.editable
                        ? () => change(n, n.archived ? 'restore' : 'archive')
                        : null,
                    icon: Icon(
                      n.archived
                          ? Icons.unarchive_outlined
                          : Icons.archive_outlined,
                    ),
                    label: Text(n.archived ? 'Restaurar' : 'Arquivar'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                n.source == 'order'
                    ? 'Origem: operação de pedidos · Sem envio automático.'
                    : 'Origem: central da organização.',
                style: const TextStyle(color: muted, fontSize: 11),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        status(
          'Notificações in-app',
          'Atualizadas enquanto a tela está aberta. Push em segundo plano depende de homologação no dispositivo.',
          icon: Icons.notifications_active_outlined,
        ),
      ],
    );
  }

  Widget nav(String label, IconData icon, String route) => Expanded(
    child: InkWell(
      onTap: route == '/notificacoes' ? null : () => navigate(route),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: route == '/notificacoes' ? emerald : muted),
            Text(
              label,
              style: TextStyle(
                fontSize: 10,
                color: route == '/notificacoes' ? emerald : muted,
              ),
            ),
          ],
        ),
      ),
    ),
  );
  Future<void> changeTab(int value) async {
    if (value == currentTab || c.writing || actionBusy) return;
    if (prefDirty) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Descartar alterações não salvas?'),
          content: const Text(
            'Você ainda não salvou as preferências da conta.',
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
      );
      if (discard != true || !mounted) return;
    }
    if (mounted) {
      setState(() {
        currentTab = value;
        prefDirty = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (context, _) {
      final compact = MediaQuery.sizeOf(context).width < 720;
      return PopScope(
        canPop:
            !prefDirty && (!compact || c.selected == null || currentTab != 0),
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && prefDirty) {
            snack("Salve ou descarte as preferências antes de sair.");
          } else if (!didPop && !c.writing) {
            c.choose(null);
          }
        },
        child: Scaffold(
          backgroundColor: _paper,
          body: SafeArea(
            child: Column(
              children: [
                heading(compact),
                const Divider(height: 1),
                Expanded(
                  child: DesktopMenuFrame(
                    currentPath: '/notificacoes',
                    access: c.access,
                    enabled: !c.writing && !actionBusy,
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
                                    Icons.notifications_none,
                                    size: 46,
                                    color: muted,
                                  ),
                                  const SizedBox(height: 14),
                                  Text(
                                    c.error ??
                                        'Selecione uma organização ativa.',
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
                        : Column(
                            children: [
                              Container(
                                color: Colors.white,
                                width: double.infinity,
                                padding: const EdgeInsets.fromLTRB(
                                  14,
                                  8,
                                  14,
                                  7,
                                ),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 510,
                                    ),
                                    child: SizedBox(
                                      width: double.infinity,
                                      child: SegmentedButton<int>(
                                        style: ButtonStyle(
                                          backgroundColor:
                                              WidgetStateProperty.resolveWith(
                                                (states) =>
                                                    states.contains(
                                                      WidgetState.selected,
                                                    )
                                                    ? _soft
                                                    : Colors.white,
                                              ),
                                          foregroundColor:
                                              WidgetStateProperty.resolveWith(
                                                (states) =>
                                                    states.contains(
                                                      WidgetState.selected,
                                                    )
                                                    ? emerald
                                                    : ink,
                                              ),
                                          padding: WidgetStatePropertyAll(
                                            EdgeInsets.symmetric(
                                              horizontal: compact ? 7 : 14,
                                            ),
                                          ),
                                        ),
                                        segments: [
                                          ButtonSegment(
                                            value: 0,
                                            label: const Text('Avisos'),
                                            icon: compact
                                                ? null
                                                : const Icon(
                                                    Icons.notifications_none,
                                                    size: 17,
                                                  ),
                                          ),
                                          ButtonSegment(
                                            value: 1,
                                            label: const Text('Tarefas'),
                                            icon: compact
                                                ? null
                                                : const Icon(
                                                    Icons.fact_check_outlined,
                                                    size: 17,
                                                  ),
                                          ),
                                          ButtonSegment(
                                            value: 2,
                                            label: const Text('Preferências'),
                                            icon: compact
                                                ? null
                                                : const Icon(
                                                    Icons.tune,
                                                    size: 17,
                                                  ),
                                          ),
                                        ],
                                        selected: {currentTab},
                                        showSelectedIcon: false,
                                        onSelectionChanged:
                                            c.writing || actionBusy
                                            ? null
                                            : (v) => changeTab(v.first),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const Divider(height: 1),
                              Expanded(
                                child: actionsMode
                                    ? PlatformActionsView(
                                        key: ValueKey(c.brand!.id),
                                        session: widget.session,
                                        brand: c.brand!.id,
                                        brandName: c.brand!.name,
                                        api: actionsApi,
                                        marker: widget.taskMarker,
                                        onNavigate: navigate,
                                        onLogout: widget.onLogout,
                                        onBusy: (v) {
                                          if (mounted && actionBusy != v) {
                                            setState(() => actionBusy = v);
                                          }
                                        },
                                      )
                                    : prefsMode
                                    ? NotificationPreferencesView(
                                        key: ValueKey('prefs-${c.brand!.id}'),
                                        session: widget.session,
                                        brand: c.brand!.id,
                                        api: preferencesApi,
                                        onLogout: widget.onLogout,
                                        onBusy: (v) {
                                          if (mounted && actionBusy != v) {
                                            setState(() => actionBusy = v);
                                          }
                                        },
                                        onDirty: (v) {
                                          if (mounted && prefDirty != v) {
                                            setState(() => prefDirty = v);
                                          }
                                        },
                                      )
                                    : LayoutBuilder(
                                        builder: (_, box) {
                                          final split = box.maxWidth >= 700;
                                          if (!split && c.selected != null) {
                                            return detail();
                                          }
                                          return Row(
                                            children: [
                                              Expanded(
                                                flex: split ? 5 : 1,
                                                child: list(split),
                                              ),
                                              if (split) ...[
                                                const VerticalDivider(width: 1),
                                                Expanded(
                                                  flex: 5,
                                                  child: detail(),
                                                ),
                                              ],
                                            ],
                                          );
                                        },
                                      ),
                              ),
                            ],
                          ),
                  ),
                ),
                if (compact &&
                    (currentTab != 0 || c.selected == null) &&
                    c.ready &&
                    !prefsMode)
                  Container(
                    color: Colors.white,
                    child: Row(
                      children: [
                        nav('Assistente', Icons.auto_awesome, '/assistente'),
                        nav(
                          'Mensagens',
                          Icons.chat_bubble_outline,
                          '/mensagens',
                        ),
                        nav('Pedidos', Icons.receipt_long_outlined, '/pedidos'),
                        nav(
                          'Notificações',
                          Icons.notifications_none,
                          '/notificacoes',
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
