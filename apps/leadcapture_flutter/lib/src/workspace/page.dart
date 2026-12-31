import 'dart:async';
import 'package:flutter/material.dart';
import '../backend.dart';
import '../crm/api.dart';
import '../crm/page.dart';
import '../radar/api.dart';
import '../radar/page.dart';
import '../inbox/api.dart';
import '../inbox/page.dart';
import '../connections/api.dart';
import '../connections/page.dart';
import '../clients/api.dart';
import '../clients/page.dart';
import '../dashboard/api.dart';
import '../dashboard/page.dart';
import '../orders/api.dart';
import '../orders/page.dart';
import '../catalog/api.dart';
import '../catalog/page.dart';
import '../inventory/api.dart';
import '../inventory/page.dart';
import '../store_settings/api.dart';
import '../store_settings/page.dart';
import '../notifications/api.dart';
import '../campaigns/api.dart';
import '../automations/api.dart';
import '../flows/api.dart';
import '../affiliates/api.dart';
import '../account_settings/api.dart';
import '../gallery/api.dart';
import '../gallery/page.dart';
import '../instagram/api.dart';
import '../creatives/api.dart';
import '../creatives/page.dart';
import '../instagram/page.dart';
import '../account_settings/page.dart';
import '../affiliates/page.dart';
import '../flows/page.dart';
import '../automations/page.dart';
import '../campaigns/page.dart';
import '../notifications/page.dart';
import '../notifications/bell.dart';
import '../design.dart';
import '../landing.dart';
import 'api.dart';
import 'controller.dart';
import 'components.dart';
import 'navigation.dart';
import 'desktop_navigation.dart';
import 'organization_routes.dart';
import '../org_agent_tools/page.dart';
import '../org_social_pages/page.dart';
import '../org_club_reviews/page.dart';
import '../org_operations_pages/page.dart';
import '../org_infra_pages/page.dart';
import '../org_generator_pages/page.dart';
import '../org_account_management/page.dart';
import '../org_affiliate_management/page.dart';
import '../org_store_experience/page.dart';

class WorkspaceEntry extends StatefulWidget {
  const WorkspaceEntry({
    super.key,
    required this.auth,
    required this.store,
    required this.backend,
    this.verified,
    this.organizationToolPath,
    this.crm,
    this.radar,
    this.inbox,
    this.connections,
    this.clients,
    this.dashboard,
    this.orders,
    this.catalog,
    this.inventory,
    this.storeSettings,
    this.notifications,
    this.campaigns,
    this.automations,
    this.flows,
    this.affiliates,
    this.accountSettings,
    this.gallery,
    this.instagramStudio,
    this.creatives,
    this.galleryMarker = const SecureGalleryMarker(),
    this.galleryPicker = const PlatformGalleryPicker(),
    this.accountPasswordMarker = const SecurePasswordMarker(),
    this.notificationSummary,
    this.storeSettingsTab = 0,
    this.openPos = false,
    this.analysisLaunch,
    this.inboxLaunch,
  });
  final LeadBackend auth;
  final SessionStore store;
  final WorkspaceBackend backend;
  final Session? verified;
  final String? organizationToolPath;
  final CrmBackend? crm;
  final RadarBackend? radar;
  final InboxBackend? inbox;
  final ConnectionsBackend? connections;
  final ClientsBackend? clients;
  final DashboardBackend? dashboard;
  final OrdersBackend? orders;
  final CatalogBackend? catalog;
  final InventoryBackend? inventory;
  final StoreSettingsBackend? storeSettings;
  final NotificationsBackend? notifications;
  final CampaignBackend? campaigns;
  final AutomationBackend? automations;
  final FlowBackend? flows;
  final AffiliateBackend? affiliates;
  final AccountSettingsBackend? accountSettings;
  final GalleryBackend? gallery;
  final InstagramStudioBackend? instagramStudio;
  final CreativeBackend? creatives;
  final GalleryMarker galleryMarker;
  final GalleryPicker galleryPicker;
  final PasswordMarker accountPasswordMarker;
  final NotificationSummaryBackend? notificationSummary;
  final int storeSettingsTab;
  final bool openPos;
  final DashboardAnalysisLaunch? analysisLaunch;
  final InboxLaunch? inboxLaunch;
  @override
  State<WorkspaceEntry> createState() => _WorkspaceEntryState();
}

class _WorkspaceEntryState extends State<WorkspaceEntry> {
  Session? _session;
  String? _error;
  bool _checking = true;
  bool _loggingOut = false;
  @override
  void initState() {
    super.initState();
    if (widget.verified != null &&
        widget.verified!.user['radar_only'] == true &&
        !(widget.radar is HttpRadarBackend &&
            (widget.radar as HttpRadarBackend).canPilotLogin)) {
      // Never forward a restricted Radar token to the organization backend.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _login();
      });
    } else if (widget.verified != null) {
      _session = widget.verified;
      _checking = false;
    } else {
      _verify();
    }
  }

  Future<void> _verify() async {
    if (mounted) {
      setState(() {
        _checking = true;
        _error = null;
      });
    }
    try {
      final token = await widget.store.read();
      if (!mounted) return;
      if (token == null || token.isEmpty) {
        _login();
        return;
      }
      final radar = widget.radar;
      final session = radar is HttpRadarBackend && radar.independent
          ? await radar.verifyPilot(token)
          : await widget.auth.verify(token);
      if (mounted) setState(() => _session = session);
    } on ApiFailure catch (e) {
      if (!mounted) return;
      if (e.status == 401) {
        await _logout();
        return;
      }
      setState(
        () => _error =
            'Não foi possível verificar sua sessão. Confira a conexão.',
      );
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível recuperar sua sessão.');
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  bool get _radarLogin =>
      widget.radar is HttpRadarBackend &&
      (widget.radar as HttpRadarBackend).canPilotLogin;
  void _login({bool radarWarning = false}) {
    if (_radarLogin) {
      Navigator.of(context).pushNamedAndRemoveUntil(
        '/radar-login',
        (r) => false,
        arguments: radarWarning,
      );
      return;
    }
    Navigator.of(context).pushNamedAndRemoveUntil(
      '/login',
      (r) => false,
      arguments: widget.organizationToolPath != null
          ? (canonicalOrganizationPath(widget.organizationToolPath!) ??
                "/assistente")
          : widget.creatives != null
          ? "/criativos"
          : widget.instagramStudio != null
          ? "/instagram"
          : widget.gallery != null
          ? "/galeria"
          : widget.accountSettings != null
          ? "/configuracoes"
          : widget.affiliates != null
          ? "/afiliados"
          : widget.flows != null
          ? "/fluxos"
          : widget.automations != null
          ? "/automacoes"
          : widget.campaigns != null
          ? "/campanhas"
          : widget.notifications != null
          ? '/notificacoes'
          : widget.storeSettings != null
          ? (widget.storeSettingsTab == 2
                ? '/pagamentos'
                : widget.storeSettingsTab == 3
                ? '/frete'
                : widget.storeSettingsTab == 4
                ? '/cupons'
                : '/loja')
          : widget.inventory != null
          ? '/estoque'
          : widget.catalog != null
          ? '/produtos'
          : widget.orders != null
          ? (widget.openPos ? '/tirar-pedido' : '/pedidos')
          : widget.dashboard != null
          ? '/dashboard'
          : widget.clients != null
          ? '/clientes'
          : widget.connections != null
          ? '/whatsapp'
          : widget.inbox != null
          ? '/mensagens'
          : widget.radar != null
          ? '/busca'
          : widget.crm != null
          ? '/leads'
          : '/assistente',
    );
  }

  Future<void> _logout() async {
    if (_loggingOut) return;
    _loggingOut = true;
    try {
      var warning = false;
      final current = _session;
      if (_radarLogin && current?.user['radar_only'] == true) {
        try {
          await (widget.radar as HttpRadarBackend).logoutPilot(current!);
        } catch (_) {
          warning = true;
        }
      } else if (current?.user['recovery_session'] == true) {
        try {
          await (widget.auth as HttpLeadBackend).logoutRecovery(current!);
        } catch (_) {
          warning = true;
        }
      }
      await widget.store.clear();
      if (mounted) {
        final messenger = ScaffoldMessenger.of(context);
        _login(radarWarning: warning);
        if (warning && !_radarLogin) {
          messenger.showSnackBar(
            const SnackBar(
              content: Text(
                'Sessão removida deste aparelho. Encerramento no servidor não confirmado.',
              ),
            ),
          );
        }
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Não foi possível remover a sessão local.'),
          ),
        );
      }
    } finally {
      _loggingOut = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_session != null) {
      final path = canonicalOrganizationPath(widget.organizationToolPath ?? '');
      if (path != null && organizationTools.containsKey(path)) {
        final session = _session!;
        return switch (organizationTools[path]!) {
          OrganizationArea.agent => OrgAgentToolsPage(
            session: session,
            workspace: widget.backend,
            toolPath: path,
            onLogout: _logout,
          ),
          OrganizationArea.social => OrgSocialPagesPage(
            session: session,
            workspace: widget.backend,
            toolPath: path,
            onLogout: _logout,
          ),
          OrganizationArea.club => OrgClubReviewsPage(
            session: session,
            workspace: widget.backend,
            toolPath: path,
            onLogout: _logout,
          ),
          OrganizationArea.operations => OrgOperationsPagesPage(
            session: session,
            workspace: widget.backend,
            toolPath: path,
            onLogout: _logout,
          ),
          OrganizationArea.infrastructure => OrgInfraPagesPage(
            session: session,
            workspace: widget.backend,
            toolPath: path,
            onLogout: _logout,
          ),
          OrganizationArea.generators => OrgGeneratorPagesPage(
            session: session,
            workspace: widget.backend,
            toolPath: path,
            onLogout: _logout,
          ),
          OrganizationArea.accountManagement => OrgAccountManagementPage(
            session: session,
            workspace: widget.backend,
            toolPath: path,
            onLogout: _logout,
          ),
          OrganizationArea.affiliateManagement => OrgAffiliateManagementPage(
            session: session,
            workspace: widget.backend,
            toolPath: path,
            onLogout: _logout,
          ),
          OrganizationArea.storeExperience => OrgStoreExperiencePage(
            session: session,
            workspace: widget.backend,
            toolPath: path,
            onLogout: _logout,
          ),
        };
      }
      if (widget.creatives != null) {
        return CreativePage(
          session: _session!,
          workspace: widget.backend,
          api: widget.creatives!,
          onLogout: _logout,
        );
      }
      if (widget.instagramStudio != null) {
        return InstagramStudioPage(
          session: _session!,
          workspace: widget.backend,
          api: widget.instagramStudio!,
          onLogout: _logout,
        );
      }
      if (widget.gallery != null) {
        return GalleryPage(
          session: _session!,
          workspace: widget.backend,
          api: widget.gallery!,
          marker: widget.galleryMarker,
          picker: widget.galleryPicker,
          onLogout: _logout,
        );
      }
      if (widget.accountSettings != null) {
        return AccountSettingsPage(
          session: _session!,
          workspace: widget.backend,
          api: widget.accountSettings!,
          marker: widget.accountPasswordMarker,
          onLogout: _logout,
        );
      }
      if (widget.affiliates != null) {
        return AffiliatesPage(
          session: _session!,
          workspace: widget.backend,
          api: widget.affiliates!,
          onLogout: _logout,
        );
      }
      if (widget.flows != null) {
        return FlowsPage(
          session: _session!,
          workspace: widget.backend,
          api: widget.flows!,
          onLogout: _logout,
        );
      }
      if (widget.automations != null) {
        return AutomationsPage(
          session: _session!,
          workspace: widget.backend,
          api: widget.automations!,
          onLogout: _logout,
        );
      }
      if (widget.campaigns != null) {
        return CampaignsPage(
          session: _session!,
          workspace: widget.backend,
          api: widget.campaigns!,
          onLogout: _logout,
        );
      }
      if (widget.notifications != null) {
        return NotificationsPage(
          session: _session!,
          workspace: widget.backend,
          backend: widget.notifications!,
          onLogout: _logout,
        );
      }
      if (widget.storeSettings != null) {
        return StoreSettingsPage(
          session: _session!,
          workspace: widget.backend,
          backend: widget.storeSettings!,
          onLogout: _logout,
          initialTab: widget.storeSettingsTab,
        );
      }
      if (widget.inventory != null) {
        return InventoryPage(
          session: _session!,
          workspace: widget.backend,
          backend: widget.inventory!,
          onLogout: _logout,
        );
      }
      if (widget.catalog != null) {
        return CatalogPage(
          session: _session!,
          workspace: widget.backend,
          backend: widget.catalog!,
          onLogout: _logout,
        );
      }
      if (widget.orders != null) {
        return OrdersPage(
          session: _session!,
          workspace: widget.backend,
          backend: widget.orders!,
          onLogout: _logout,
          openPos: widget.openPos,
        );
      }
      if (widget.dashboard != null) {
        return DashboardPage(
          session: _session!,
          workspace: widget.backend,
          backend: widget.dashboard!,
          onLogout: _logout,
        );
      }
      if (widget.clients != null) {
        return ClientsPage(
          session: _session!,
          workspace: widget.backend,
          backend: widget.clients!,
          onLogout: _logout,
        );
      }
      if (widget.connections != null) {
        return ConnectionsPage(
          session: _session!,
          workspace: widget.backend,
          backend: widget.connections!,
          onLogout: _logout,
        );
      }
      if (widget.inbox != null) {
        return InboxPage(
          session: _session!,
          workspace: widget.backend,
          backend: widget.inbox!,
          launch: widget.inboxLaunch,
          onLogout: _logout,
        );
      }
      if (widget.radar != null) {
        return RadarPage(
          session: _session!,
          workspace: widget.backend,
          backend: widget.radar!,
          onLogout: _logout,
        );
      }
      if (widget.crm != null) {
        return CrmPage(
          session: _session!,
          workspace: widget.backend,
          backend: widget.crm!,
          onLogout: _logout,
        );
      }
      return WorkspacePage(
        key: ValueKey(_session!.user['id']),
        analysisLaunch: widget.analysisLaunch,
        notificationSummary: widget.notificationSummary,
        session: _session!,
        backend: widget.backend,
        onLogout: _logout,
      );
    }
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(25),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Wordmark(),
                  const SizedBox(height: 24),
                  if (_checking) ...[
                    const CircularProgressIndicator(),
                    const SizedBox(height: 15),
                    const Text('Verificando sessão…'),
                  ] else ...[
                    Text(
                      _error ?? 'Entre para acessar sua organização.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 18),
                    FilledButton(
                      onPressed: _verify,
                      child: const Text('Tentar novamente'),
                    ),
                    TextButton(
                      onPressed: _logout,
                      child: const Text('Voltar ao login'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class WorkspacePage extends StatefulWidget {
  const WorkspacePage({
    super.key,
    required this.session,
    required this.backend,
    required this.onLogout,
    this.analysisLaunch,
    this.notificationSummary,
  });
  final DashboardAnalysisLaunch? analysisLaunch;
  final NotificationSummaryBackend? notificationSummary;
  final Session session;
  final WorkspaceBackend backend;
  final Future<void> Function() onLogout;
  @override
  State<WorkspacePage> createState() => _WorkspacePageState();
}

class _WorkspacePageState extends State<WorkspacePage> {
  late final WorkspaceController state;
  final draft = TextEditingController(), scroll = ScrollController();
  bool _canvas = false;
  @override
  void initState() {
    super.initState();
    state = WorkspaceController(widget.session, widget.backend);
    _initialize();
  }

  Future<void> _initialize() async {
    await state.initialize();
    final launch = widget.analysisLaunch;
    if (mounted &&
        launch != null &&
        state.brand?.id == launch.brand &&
        state.ready) {
      draft.text = launch.prompt;
      setState(() {});
    }
  }

  @override
  void dispose() {
    state.dispose();
    draft.dispose();
    scroll.dispose();
    super.dispose();
  }

  void _bottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && scroll.hasClients) {
        scroll.animateTo(
          scroll.position.maxScrollExtent,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _sendText() async {
    final text = draft.text.trim();
    if (text.isEmpty || !state.ready) return;
    final result = state.send(text: text);
    draft.clear();
    _bottom();
    final ok = await result;
    if (!mounted) return;
    if (!ok && draft.text.isEmpty) draft.text = text;
    _bottom();
  }

  Future<void> _skill(WorkspaceTool tool) async {
    if (!state.ready) return;
    if (isNativeWorkspacePath(tool.path) || tool.skill == null) {
      _path(tool.path);
      return;
    }
    final result = state.send(
      skill: tool.skill,
      context: {'label': tool.label},
      label: tool.label,
    );
    _bottom();
    await result;
    _bottom();
  }

  Future<void> _event(JsonMap event, JsonMap context, String label) async {
    final result = state.send(event: event, context: context, label: label);
    _bottom();
    await result;
    _bottom();
  }

  void _desktopPath(String path) {
    openDesktopDestination(
      context,
      path: path,
      currentPath: '/assistente',
      session: widget.session,
      access: state.access,
      enabled: !state.busy && !state.sending && !state.expired,
    );
  }

  Future<void> _path(String path) async {
    final safe = legacyPath(path);
    if (safe == null) return;
    final allowed = toolGroups.values
        .expand((g) => g)
        .where((t) => t.path == safe);
    if (allowed.isNotEmpty &&
        state.access?.allows(allowed.first.module) == false) {
      return;
    }
    if (safe != '/assistente' &&
        isNativeWorkspacePath(safe) &&
        state.access?.brandActive == true &&
        state.access?.maintenance == false &&
        !state.busy &&
        !state.sending) {
      Navigator.pushReplacementNamed(context, safe, arguments: widget.session);
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Abrir sistema atual?'),
        content: const Text(
          'Esta página ainda está sendo migrada. O ambiente web pode solicitar sua sessão.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Abrir'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await openExisting(context, safe);
  }

  Future<void> _chooseBrand() async {
    if (state.busy || state.sending) return;
    final brand = await showModalBottomSheet<BrandChoice>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            const Text(
              'Organizações',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            ...state.brands.map(
              (b) => ListTile(
                leading: _BrandAvatar(brand: b),
                title: Text(b.name),
                enabled: b.available,
                subtitle: !b.available ? const Text('Indisponível') : null,
                trailing: state.brand?.id == b.id
                    ? const Icon(Icons.check, color: emerald)
                    : null,
                onTap: () => Navigator.pop(c, b),
              ),
            ),
          ],
        ),
      ),
    );
    if (brand != null && mounted) {
      draft.clear();
      await state.switchBrand(brand);
    }
  }

  void _new() {
    draft.clear();
    state.newConversation();
  }

  Future<void> _historySheet() async {
    unawaited(state.search(''));
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      builder: (context) => FractionallySizedBox(
        heightFactor: .8,
        child: _HistoryPanel(
          state: state,
          onNew: () {
            Navigator.pop(context);
            _new();
          },
          onOpen: (id) {
            Navigator.pop(context);
            draft.clear();
            state.openConversation(id);
          },
          onModify: _modify,
          modal: true,
        ),
      ),
    );
    if (mounted) unawaited(state.search(''));
  }

  Future<void> _toolSheet() async => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    backgroundColor: Colors.white,
    builder: (context) => FractionallySizedBox(
      heightFactor: .82,
      child: _ToolPanel(
        access: state.access,
        onTool: (tool) {
          Navigator.pop(context);
          _skill(tool);
        },
        onWeb: (path) {
          Navigator.pop(context);
          _path(path);
        },
      ),
    ),
  );
  Future<void> _account() async => showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Sua conta'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.session.name,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 5),
          if (state.brand != null) Text(state.brand!.name),
          if (state.access?.plan != null) Text('Plano: ${state.access!.plan}'),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text('Fechar'),
        ),
        FilledButton(
          onPressed: () {
            Navigator.pop(c);
            widget.onLogout();
          },
          child: const Text('Sair'),
        ),
      ],
    ),
  );
  Future<void> _modify(String action, AgentConversation conversation) async {
    if (action == 'rename') {
      final text = TextEditingController(text: conversation.title);
      final result = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Renomear conversa'),
          content: TextField(
            controller: text,
            maxLength: 80,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Nome'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, text.text),
              child: const Text('Salvar'),
            ),
          ],
        ),
      );
      text.dispose();
      if (result != null && mounted) {
        await state.modify('rename', conversation.id, title: result);
      }
    } else if (action == 'delete') {
      final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Excluir conversa?'),
          content: Text(
            'A conversa “${conversation.title}” será removida desta organização.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Excluir'),
            ),
          ],
        ),
      );
      if (yes == true && mounted) await state.modify('delete', conversation.id);
    } else if (action == 'pin') {
      await state.modify('pin', conversation.id);
    }
  }

  AgentTurn? get lastTurn {
    for (final m in state.messages.reversed) {
      if (m.role == 'assistant' && m.turn != null) return m.turn;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      final width = MediaQuery.sizeOf(context).width,
          desktop = width >= 1160,
          tablet = width >= 700 && !desktop;
      final contentWidth = DesktopMenuScope.contentWidth(context);
      final roomy = desktop && contentWidth >= 1100;
      final canvasToggle = tablet || (desktop && !roomy);
      final classic = desktop && DesktopMenuScope.classic(context);
      final turn = lastTurn;
      final resultsPanel =
          roomy &&
          (!classic ||
              (turn != null &&
                  (turn.components.isNotEmpty || turn.canvasRoute != null)));
      final title = state.brand?.name ?? 'LeadCapture';
      if (state.expired) {
        return Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: widget.onLogout,
              child: const Text('Entrar novamente'),
            ),
          ),
        );
      }
      final body = state.brand == null || state.access?.canChat != true
          ? _unavailableBody()
          : Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (roomy)
                  SizedBox(
                    width: 244,
                    child: _HistoryPanel(
                      state: state,
                      onNew: _new,
                      onOpen: (id) {
                        draft.clear();
                        state.openConversation(id);
                      },
                      onModify: _modify,
                    ),
                  ),
                if (roomy) const VerticalDivider(width: 1, color: line),
                Expanded(
                  child: Column(
                    children: [
                      if (canvasToggle)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
                          child: SegmentedButton<bool>(
                            segments: const [
                              ButtonSegment(
                                value: false,
                                label: Text('Conversa'),
                                icon: Icon(Icons.chat_bubble_outline, size: 16),
                              ),
                              ButtonSegment(
                                value: true,
                                label: Text('Área de trabalho'),
                                icon: Icon(
                                  Icons.space_dashboard_outlined,
                                  size: 16,
                                ),
                              ),
                            ],
                            selected: {_canvas},
                            onSelectionChanged: (value) =>
                                setState(() => _canvas = value.first),
                          ),
                        ),
                      Expanded(
                        child: canvasToggle && _canvas
                            ? _rightPanel()
                            : _conversation(resultsPanel),
                      ),
                      if (!canvasToggle || !_canvas) _composer(),
                    ],
                  ),
                ),
                if (resultsPanel) ...[
                  const VerticalDivider(width: 1, color: line),
                  SizedBox(
                    width: (contentWidth * .27).clamp(300, 410),
                    child: _rightPanel(),
                  ),
                ],
              ],
            );
      return Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Column(
            children: [
              Material(
                color: Colors.white,
                child: Container(
                  height: 62,
                  padding: EdgeInsets.symmetric(
                    horizontal: width < 600 ? 15 : 25,
                  ),
                  decoration: const BoxDecoration(
                    border: Border(bottom: BorderSide(color: line)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: state.brands.length > 1 ? _chooseBrand : null,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _BrandAvatar(brand: state.brand),
                              const SizedBox(width: 10),
                              Flexible(
                                child: Text(
                                  title,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 17,
                                  ),
                                ),
                              ),
                              if (state.brands.length > 1) ...[
                                const SizedBox(width: 5),
                                const Icon(Icons.expand_more, size: 19),
                              ],
                              if (desktop) ...[
                                const SizedBox(width: 16),
                                const Text(
                                  ' /  Assistente',
                                  style: TextStyle(color: muted, fontSize: 14),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      if (desktop && !roomy)
                        IconButton(
                          tooltip: 'Conversas',
                          onPressed: state.ready ? _historySheet : null,
                          icon: const Icon(Icons.history_outlined),
                        ),
                      if (!roomy)
                        IconButton(
                          tooltip: 'Nova conversa',
                          onPressed: state.ready ? _new : null,
                          icon: const Icon(Icons.add_comment_outlined),
                        ),
                      NotificationBell(
                        session: widget.session,
                        brand: state.brand?.id,
                        backend: widget.notificationSummary,
                        enabled: state.ready && !state.sending,
                        onTap: () => _path('/notificacoes'),
                      ),
                      if (desktop)
                        TextButton.icon(
                          onPressed: _account,
                          icon: const Icon(
                            Icons.account_circle_outlined,
                            size: 20,
                          ),
                          label: const Text('Conta'),
                        )
                      else
                        IconButton(
                          tooltip: 'Conta',
                          onPressed: _account,
                          icon: const Icon(Icons.account_circle_outlined),
                        ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: DesktopMenuFrame(
                  currentPath: '/assistente',
                  access: state.access,
                  enabled: !state.busy && !state.sending && !state.expired,
                  onPath: _desktopPath,
                  child: body,
                ),
              ),
              if (!desktop && state.access?.canChat == true)
                Container(
                  decoration: const BoxDecoration(
                    border: Border(top: BorderSide(color: line)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _BottomAction(
                        'Assistente',
                        Icons.chat_bubble_outline,
                        selected: !tablet || !_canvas,
                        onTap: () {
                          setState(() => _canvas = false);
                        },
                      ),
                      _BottomAction(
                        'Conversas',
                        Icons.history_outlined,
                        onTap: _historySheet,
                      ),
                      _BottomAction(
                        'Ferramentas',
                        Icons.grid_view_rounded,
                        selected: tablet && _canvas,
                        onTap: tablet
                            ? () => setState(() => _canvas = true)
                            : _toolSheet,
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
  Widget _unavailableBody() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(26),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 430),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (state.busy) ...[
              const CircularProgressIndicator(),
              const SizedBox(height: 18),
              const Text('Carregando organização…'),
            ] else ...[
              Icon(
                state.brand == null
                    ? Icons.business_outlined
                    : Icons.lock_outline,
                size: 48,
                color: emerald,
              ),
              const SizedBox(height: 18),
              Text(
                state.error ??
                    (state.brand == null
                        ? 'Escolha uma organização'
                        : state.access == null
                        ? 'Não foi possível verificar acesso'
                        : state.access!.maintenance
                        ? 'Plataforma em manutenção'
                        : 'Assistente indisponível para esta organização'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 16),
              if (state.brands.any((b) => b.available))
                FilledButton(
                  onPressed: _chooseBrand,
                  child: const Text('Selecionar organização'),
                ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: state.reload,
                child: const Text('Tentar novamente'),
              ),
              if (state.brands.isEmpty)
                TextButton(
                  onPressed: () => openExisting(context, '/configuracoes'),
                  child: const Text('Gerenciar organizações no sistema atual'),
                ),
            ],
          ],
        ),
      ),
    ),
  );
  Widget _conversation(bool desktop) {
    if (state.busy && state.messages.isEmpty) return const _ChatSkeleton();
    final empty = state.messages.isEmpty;
    return Column(
      children: [
        if (state.error != null || state.uncertain || state.unavailable)
          Container(
            width: double.infinity,
            color: const Color(0xfffff4e4),
            padding: const EdgeInsets.fromLTRB(15, 8, 15, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    state.error ?? 'Atualize a conversa.',
                    style: const TextStyle(
                      color: Color(0xff81501b),
                      fontSize: 13,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: state.busy || state.sending ? null : state.reload,
                  child: const Text('Atualizar'),
                ),
              ],
            ),
          ),
        Expanded(
          child: empty
              ? LayoutBuilder(
                  builder: (c, b) => SingleChildScrollView(
                    padding: const EdgeInsets.all(22),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: (b.maxHeight - 44)
                            .clamp(0, double.infinity)
                            .toDouble(),
                      ),
                      child: Center(
                        child: _Welcome(
                          brand: state.brand!,
                          access: state.access!,
                          onTool: state.ready ? _skill : null,
                          onAll: _toolSheet,
                        ),
                      ),
                    ),
                  ),
                )
              : ListView.builder(
                  controller: scroll,
                  padding: EdgeInsets.symmetric(
                    horizontal: MediaQuery.sizeOf(context).width < 600
                        ? 17
                        : 26,
                    vertical: 18,
                  ),
                  itemCount: state.messages.length + (state.sending ? 1 : 0),
                  itemBuilder: (context, i) {
                    if (i >= state.messages.length) return const _Thinking();
                    final m = state.messages[i],
                        isLatest = i == state.messages.length - 1,
                        showComponents = !desktop || !isLatest;
                    return _MessageBubble(
                      message: m,
                      showComponents: showComponents,
                      enabled: isLatest && state.ready,
                      onEvent: _event,
                      onPath: _path,
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _composer() => Container(
    color: Colors.white,
    padding: const EdgeInsets.fromLTRB(15, 9, 15, 13),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: line),
                borderRadius: BorderRadius.circular(19),
              ),
              padding: const EdgeInsets.fromLTRB(15, 8, 8, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: draft,
                      enabled: state.ready || state.sending,
                      maxLines: 4,
                      minLines: 1,
                      maxLength: 2000,
                      decoration: const InputDecoration(
                        hintText: 'O que você precisa?',
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        contentPadding: EdgeInsets.symmetric(vertical: 12),
                        counterText: '',
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  IconButton.filled(
                    tooltip: 'Enviar mensagem',
                    onPressed: state.ready && draft.text.trim().isNotEmpty
                        ? _sendText
                        : null,
                    style: IconButton.styleFrom(
                      backgroundColor: ink,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(46, 46),
                    ),
                    icon: const Icon(Icons.arrow_upward_rounded),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Assistente da sua organização',
              style: TextStyle(color: muted, fontSize: 11),
            ),
          ],
        ),
      ),
    ),
  );
  Widget _rightPanel() {
    final turn = lastTurn;
    return Container(
      color: const Color(0xfff9faf8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(19, 18, 19, 12),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Área de trabalho',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  tooltip: 'Ferramentas',
                  onPressed: _toolSheet,
                  icon: const Icon(Icons.grid_view_rounded, size: 19),
                ),
              ],
            ),
          ),
          Expanded(
            child:
                turn != null &&
                    (turn.components.isNotEmpty || turn.canvasRoute != null)
                ? SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
                    child: AgentComponents(
                      turn: turn,
                      enabled: state.ready,
                      onEvent: _event,
                      onPath: _path,
                    ),
                  )
                : _ToolPanel(
                    access: state.access,
                    onTool: _skill,
                    onWeb: _path,
                    inline: true,
                  ),
          ),
        ],
      ),
    );
  }
}

class _BrandAvatar extends StatelessWidget {
  const _BrandAvatar({required this.brand, this.large = false});
  final BrandChoice? brand;
  final bool large;
  @override
  Widget build(BuildContext context) {
    final logo = brand?.logo,
        uri = logo == null ? null : Uri.tryParse(logo),
        origin = Uri.parse(apiOrigin);
    String? safe;
    if (uri != null) {
      if (!uri.hasAuthority &&
          !uri.hasScheme &&
          logo!.startsWith('/uploads/')) {
        safe = origin.resolve(logo).toString();
      } else if (uri.scheme == 'https' &&
          uri.host == origin.host &&
          uri.userInfo.isEmpty) {
        safe = uri.toString();
      }
    }
    final label = brand?.name.trim() ?? 'LeadCapture';
    final size = large ? 60.0 : 34.0;
    Widget fallback() => Center(
      child: Text(
        label.isEmpty ? 'L' : label.characters.first.toUpperCase(),
        style: TextStyle(
          color: emerald,
          fontSize: large ? 28 : 17,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xffedf5ef),
        border: Border.all(color: const Color(0xffdce8df)),
        borderRadius: BorderRadius.circular(large ? 20 : 11),
      ),
      child: safe == null
          ? fallback()
          : Image.network(
              safe,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback(),
            ),
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome({
    required this.brand,
    required this.access,
    required this.onTool,
    required this.onAll,
  });
  final BrandChoice brand;
  final WorkspaceAccess access;
  final void Function(WorkspaceTool)? onTool;
  final VoidCallback onAll;
  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 520),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _BrandAvatar(brand: brand, large: true),
        const SizedBox(height: 20),
        Text(
          'Olá, ${brand.name}',
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 17,
            color: emerald,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'O que vamos fazer hoje?',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: MediaQuery.sizeOf(context).width < 600 ? 31 : 38,
            fontWeight: FontWeight.w700,
            letterSpacing: -1.6,
            height: 1.13,
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'Sua operação começa por aqui.',
          textAlign: TextAlign.center,
          style: TextStyle(color: muted, fontSize: 15),
        ),
        const SizedBox(height: 25),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 9,
          runSpacing: 9,
          children: [
            for (final t in quickTools.where((t) => access.allows(t.module)))
              OutlinedButton.icon(
                onPressed: onTool == null ? null : () => onTool!(t),
                icon: Icon(t.icon, size: 19, color: emerald),
                label: Text(t.label),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 15),
                  minimumSize: const Size(0, 48),
                ),
              ),
          ],
        ),
        const SizedBox(height: 18),
        TextButton.icon(
          onPressed: onAll,
          icon: const Icon(Icons.grid_view_rounded, size: 18),
          label: const Text('Todas as ferramentas'),
        ),
      ],
    ),
  );
}

class _Thinking extends StatelessWidget {
  const _Thinking();
  @override
  Widget build(BuildContext c) => const Padding(
    padding: EdgeInsets.symmetric(vertical: 18),
    child: Row(
      children: [
        SizedBox(
          width: 19,
          height: 19,
          child: CircularProgressIndicator(strokeWidth: 2, color: emerald),
        ),
        SizedBox(width: 10),
        Text(
          'Assistente trabalhando…',
          style: TextStyle(color: muted, fontSize: 13),
        ),
      ],
    ),
  );
}

class _ChatSkeleton extends StatelessWidget {
  const _ChatSkeleton();
  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Carregando conversa',
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final w in [.65, .9, .53])
              Padding(
                padding: const EdgeInsets.only(bottom: 17),
                child: FractionallySizedBox(
                  widthFactor: w,
                  child: Container(
                    height: 21,
                    decoration: BoxDecoration(
                      color: canvas,
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.showComponents,
    required this.enabled,
    required this.onEvent,
    required this.onPath,
  });
  final AgentMessage message;
  final bool showComponents, enabled;
  final AgentEvent onEvent;
  final void Function(String) onPath;
  @override
  Widget build(BuildContext context) {
    final who = message.role == 'user';
    return Align(
      alignment: who ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Column(
            crossAxisAlignment: who
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              if (!who)
                const Padding(
                  padding: EdgeInsets.only(bottom: 7),
                  child: Row(
                    children: [
                      Icon(
                        Icons.auto_awesome_outlined,
                        color: emerald,
                        size: 16,
                      ),
                      SizedBox(width: 7),
                      Text(
                        'Assistente',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                          color: emerald,
                        ),
                      ),
                    ],
                  ),
                ),
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: who ? 16 : 0,
                  vertical: who ? 13 : 2,
                ),
                decoration: who
                    ? BoxDecoration(
                        color: const Color(0xfff0f3ef),
                        borderRadius: BorderRadius.circular(17),
                      )
                    : null,
                child: SelectableText(
                  message.content,
                  style: const TextStyle(fontSize: 15, height: 1.6, color: ink),
                ),
              ),
              if (showComponents && message.turn != null)
                AgentComponents(
                  turn: message.turn!,
                  enabled: enabled,
                  onEvent: onEvent,
                  onPath: onPath,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BottomAction extends StatelessWidget {
  const _BottomAction(
    this.label,
    this.icon, {
    required this.onTap,
    this.selected = false,
  });
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool selected;
  @override
  Widget build(BuildContext c) => Expanded(
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 23, color: selected ? emerald : muted),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                color: selected ? emerald : muted,
                fontSize: 11,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _HistoryPanel extends StatefulWidget {
  const _HistoryPanel({
    required this.state,
    required this.onNew,
    required this.onOpen,
    required this.onModify,
    this.modal = false,
  });
  final WorkspaceController state;
  final VoidCallback onNew;
  final void Function(String) onOpen;
  final void Function(String, AgentConversation) onModify;
  final bool modal;
  @override
  State<_HistoryPanel> createState() => _HistoryPanelState();
}

class _HistoryPanelState extends State<_HistoryPanel> {
  Timer? _debounce;
  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.state,
    builder: (context, _) {
      final s = widget.state;
      return Container(
        color: widget.modal ? Colors.white : const Color(0xfff7f8f6),
        padding: EdgeInsets.fromLTRB(15, widget.modal ? 0 : 16, 15, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Conversas',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                ),
                if (widget.modal)
                  IconButton(
                    tooltip: 'Fechar conversas',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: s.ready ? widget.onNew : null,
              icon: const Icon(Icons.add),
              label: const Text('Nova conversa'),
            ),
            const SizedBox(height: 15),
            TextField(
              decoration: const InputDecoration(
                hintText: 'Buscar conversas',
                prefixIcon: Icon(Icons.search, size: 19),
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 12,
                ),
              ),
              onChanged: (q) {
                _debounce?.cancel();
                _debounce = Timer(
                  const Duration(milliseconds: 350),
                  () => s.search(q),
                );
              },
            ),
            const SizedBox(height: 12),
            if (s.historyBusy) const LinearProgressIndicator(color: emerald),
            if (s.historyError != null)
              TextButton(
                onPressed: () => s.search(''),
                child: const Text('Recarregar conversas'),
              ),
            Expanded(
              child: s.conversations.isEmpty
                  ? const Center(
                      child: Text(
                        'Nenhuma conversa nesta lista.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: muted, fontSize: 12),
                      ),
                    )
                  : ListView(
                      children: [
                        for (final c in s.conversations)
                          ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.only(left: 8),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            selected: c.id == s.conversation?.id,
                            selectedTileColor: const Color(0xffe7f0e8),
                            leading: Icon(
                              c.pinned
                                  ? Icons.push_pin_outlined
                                  : Icons.chat_bubble_outline,
                              size: 17,
                              color: muted,
                            ),
                            title: Text(
                              c.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            onTap: s.ready ? () => widget.onOpen(c.id) : null,
                            trailing: PopupMenuButton<String>(
                              tooltip: 'Opções da conversa',
                              enabled: s.ready,
                              onSelected: (a) => widget.onModify(a, c),
                              itemBuilder: (_) => [
                                const PopupMenuItem(
                                  value: 'rename',
                                  child: Text('Renomear'),
                                ),
                                PopupMenuItem(
                                  value: 'pin',
                                  child: Text(c.pinned ? 'Desafixar' : 'Fixar'),
                                ),
                                const PopupMenuItem(
                                  value: 'delete',
                                  child: Text('Excluir'),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      );
    },
  );
}

class _ToolPanel extends StatelessWidget {
  const _ToolPanel({
    required this.access,
    required this.onTool,
    required this.onWeb,
    this.inline = false,
  });
  final WorkspaceAccess? access;
  final void Function(WorkspaceTool) onTool;
  final void Function(String) onWeb;
  final bool inline;
  @override
  Widget build(BuildContext c) => ListView(
    padding: const EdgeInsets.fromLTRB(17, 0, 17, 20),
    children: [
      if (!inline) ...[
        Row(
          children: [
            const Expanded(
              child: Text(
                'Ferramentas',
                style: TextStyle(fontSize: 25, fontWeight: FontWeight.w700),
              ),
            ),
            IconButton(
              tooltip: 'Fechar ferramentas',
              onPressed: () => Navigator.pop(c),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
        const SizedBox(height: 8),
      ],
      const Text(
        'Comande pelo chat ou abra uma área da operação.',
        style: TextStyle(color: muted, fontSize: 13, height: 1.5),
      ),
      const SizedBox(height: 15),
      for (final group in toolGroups.entries)
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            border: Border.all(color: line),
            borderRadius: BorderRadius.circular(13),
            color: Colors.white,
          ),
          child: ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 14),
            title: Text(
              group.key,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
            ),
            children: [
              for (final tool in group.value.where(
                (t) => access?.allows(t.module) != false,
              ))
                ListTile(
                  dense: true,
                  leading: Icon(tool.icon, color: emerald, size: 19),
                  title: Text(tool.label, style: const TextStyle(fontSize: 13)),
                  trailing: Icon(
                    isNativeWorkspacePath(tool.path)
                        ? Icons.chevron_right
                        : tool.skill != null
                        ? Icons.chat_bubble_outline
                        : Icons.open_in_new,
                    size: 15,
                    color: muted,
                  ),
                  onTap: () =>
                      tool.skill != null ? onTool(tool) : onWeb(tool.path),
                ),
            ],
          ),
        ),
    ],
  );
}
