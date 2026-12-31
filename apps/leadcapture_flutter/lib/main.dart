import 'package:flutter/material.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'src/backend.dart';
import 'src/qa_mode.dart';
import 'src/design.dart';
import 'src/landing.dart';
import 'src/login.dart';
import 'src/workspace/api.dart';
import 'src/crm/api.dart';
import 'src/radar/api.dart';
import 'src/radar/login.dart';
import 'src/inbox/api.dart';
import 'src/connections/api.dart';
import 'src/clients/api.dart';
import 'src/dashboard/api.dart';
import 'src/orders/api.dart';
import 'src/catalog/api.dart';
import 'src/inventory/api.dart';
import 'src/storefront/api.dart';
import 'src/store_settings/api.dart';
import 'src/notifications/api.dart';
import 'src/campaigns/api.dart';
import 'src/automations/api.dart';
import 'src/flows/api.dart';
import 'src/affiliates/api.dart';
import 'src/account_settings/api.dart';
import 'src/gallery/api.dart';
import 'src/instagram/api.dart';
import 'src/creatives/api.dart';
import 'src/privacy/api.dart';
import 'src/privacy/page.dart';
import 'src/notifications/bell.dart';
import 'src/storefront/public_destination.dart';
import 'src/storefront/public_entries.dart';
import 'src/storefront/controller.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'src/workspace/page.dart';
import 'src/workspace/desktop_navigation.dart';
import 'src/workspace/organization_routes.dart';
import 'src/public_entry/api.dart';
import 'src/public_entry/onboarding.dart';
import 'src/public_entry/signup.dart';
import 'src/affiliate_portal/api.dart';
import 'src/affiliate_portal/destination.dart';
import 'src/affiliate_portal/entry.dart';
import 'src/partners_portal/entry.dart';

void main() {
  configureLocalQa(apiOrigin, radarPilotUrl, radarPilotLogin);
  // Capture the bearer fragment before Flutter's path strategy normalizes URL.
  final initialUri = kIsWeb ? Uri.base : null;
  usePathUrlStrategy();
  runApp(
    LeadCaptureApp(
      backend: HttpLeadBackend(),
      store: const SecureSessionStore(),
      workspace: HttpWorkspaceBackend(),
      crm: HttpCrmBackend(),
      notificationSummary: HttpNotificationSummaryBackend(),
      initialTrackingUri: initialUri,
    ),
  );
}

class LeadCaptureApp extends StatelessWidget {
  const LeadCaptureApp({
    super.key,
    required this.backend,
    required this.store,
    required this.workspace,
    this.crm,
    this.radar,
    this.radarStore = const SecureRadarSessionStore(),
    this.inbox,
    this.connections,
    this.clients,
    this.dashboard,
    this.orders,
    this.catalog,
    this.inventory,
    this.storefront,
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
    this.privacy,
    this.privacyMarker = const SecurePrivacyMarker(),
    this.galleryMarker = const SecureGalleryMarker(),
    this.galleryPicker = const PlatformGalleryPicker(),
    this.accountPasswordMarker = const SecurePasswordMarker(),
    this.notificationSummary,
    this.shoppingStore = const SecureShoppingStore(),
    this.desktopMenuStore = const SecureDesktopMenuStore(),
    this.initialTrackingUri,
    this.publicEntry,
    this.affiliatePortalAuth,
    this.affiliatePortalStore = const SecureAffiliatePortalStore(),
    this.intakeMarker = const SecureIntakeMarker(),
  });
  final LeadBackend backend;
  final SessionStore store;
  final WorkspaceBackend workspace;
  final CrmBackend? crm;
  final RadarBackend? radar;
  final SessionStore radarStore;
  final InboxBackend? inbox;
  final ConnectionsBackend? connections;
  final ClientsBackend? clients;
  final DashboardBackend? dashboard;
  final OrdersBackend? orders;
  final CatalogBackend? catalog;
  final InventoryBackend? inventory;
  final StorefrontBackend? storefront;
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
  final PrivacyBackend? privacy;
  final PrivacyMarker privacyMarker;
  final GalleryMarker galleryMarker;
  final GalleryPicker galleryPicker;
  final PasswordMarker accountPasswordMarker;
  final NotificationSummaryBackend? notificationSummary;
  final ShoppingStore shoppingStore;
  final DesktopMenuStore desktopMenuStore;
  final Uri? initialTrackingUri;
  final PublicEntryBackend? publicEntry;
  final AffiliatePortalAuth? affiliatePortalAuth;
  final AffiliatePortalStore affiliatePortalStore;
  final IntakeMarker intakeMarker;
  PublicStoreDestination? _validStoreUri(String? name) =>
      PublicStoreDestination.parse(name);
  Route<dynamic>? _storeRoute(RouteSettings settings, {bool initial = false}) =>
      publicStoreRoute(
        settings,
        backend: storefront ?? HttpStorefrontBackend(),
        shoppingStore: shoppingStore,
        capturedUri: initial ? initialTrackingUri : null,
      );

  bool _isPublicEntryUri(String? name) {
    final u = Uri.tryParse(name ?? '');
    return u != null &&
        !u.hasScheme &&
        !u.hasAuthority &&
        [
          '/cadastro',
          '/cadastro/sucesso',
          '/brand-onboarding',
        ].contains(u.path);
  }

  Route<dynamic>? _publicEntryRoute(RouteSettings settings) {
    if (!_isPublicEntryUri(settings.name)) return null;
    final u = Uri.parse(settings.name!);
    final api = publicEntry ?? HttpPublicEntryBackend();
    // Do not retain the checkout-session bearer-like identifier in route metadata.
    return MaterialPageRoute(
      settings: RouteSettings(name: u.path),
      builder: (_) => switch (u.path) {
        '/cadastro' => SignupPage(
          plansApi: backend,
          api: api,
          initialPlan: u.queryParameters['plano'],
          cancelled: u.queryParameters['canceled'] == '1',
        ),
        '/cadastro/sucesso' => SignupStatusPage(
          api: api,
          sessionId: u.queryParameters['session'],
        ),
        _ => BrandOnboardingPage(api: api, marker: intakeMarker),
      },
    );
  }

  Route<dynamic>? _affiliatePortalRoute(RouteSettings settings) =>
      AffiliatePortalDestination.parse(settings.name) == null
      ? null
      : affiliatePortalRoute(
          settings,
          auth: affiliatePortalAuth ?? HttpAffiliatePortalAuth(),
          store: affiliatePortalStore,
        );

  Route<dynamic>? _partnersPortalRoute(RouteSettings settings) =>
      partnersPortalRoute(settings, affiliateStore: affiliatePortalStore);

  Route<dynamic>? _generatedRoute(RouteSettings settings) =>
      _partnersPortalRoute(settings) ??
      _affiliatePortalRoute(settings) ??
      _publicEntryRoute(settings) ??
      _storeRoute(settings);

  bool _isInitialRadarRoute(String name) {
    final engine = radar;
    return Uri.tryParse(name)?.path == '/busca' &&
        (engine == null
            ? radarPilotUrl.isNotEmpty
            : engine is HttpRadarBackend && engine.independent);
  }

  bool get _pilotLoginAvailable {
    final engine = radar;
    return engine is HttpRadarBackend
        ? engine.canPilotLogin
        : engine == null && radarPilotUrl.isNotEmpty && radarPilotLogin;
  }

  RadarBackend _radarEngine() => radar ?? HttpRadarBackend();
  Route<dynamic> _initialRadarRoute() => MaterialPageRoute(
    settings: const RouteSettings(name: '/busca'),
    builder: (_) => WorkspaceEntry(
      auth: backend,
      store: _pilotLoginAvailable ? radarStore : store,
      backend: workspace,
      radar: _radarEngine(),
    ),
  );
  Route<dynamic> _initialRadarLoginRoute() => MaterialPageRoute(
    settings: const RouteSettings(name: '/radar-login'),
    builder: (_) {
      final engine = _radarEngine();
      return RadarPilotLoginPage(
        api: engine is HttpRadarBackend
            ? engine
            : HttpRadarBackend(pilotLogin: false),
        store: radarStore,
      );
    },
  );

  @override
  Widget build(BuildContext context) => DesktopMenuHost(
    store: desktopMenuStore,
    child: MaterialApp(
      title: localQa ? 'LeadCapture QA' : 'LeadCapture',
      builder: qaFrame,
      debugShowCheckedModeBanner: false,
      theme: leadTheme(),
      onGenerateRoute: _generatedRoute,
      onGenerateInitialRoutes:
          PartnersDestination.parse(
                WidgetsBinding.instance.platformDispatcher.defaultRouteName,
              ) !=
              null
          ? (name) => [_partnersPortalRoute(RouteSettings(name: name))!]
          : AffiliatePortalDestination.parse(
                  WidgetsBinding.instance.platformDispatcher.defaultRouteName,
                ) !=
                null
          ? (name) => [_affiliatePortalRoute(RouteSettings(name: name))!]
          : _isPublicEntryUri(
              WidgetsBinding.instance.platformDispatcher.defaultRouteName,
            )
          ? (name) => [_publicEntryRoute(RouteSettings(name: name))!]
          : _isInitialRadarRoute(
              WidgetsBinding.instance.platformDispatcher.defaultRouteName,
            )
          ? (name) => [_initialRadarRoute()]
          : _pilotLoginAvailable &&
                Uri.tryParse(
                      WidgetsBinding
                          .instance
                          .platformDispatcher
                          .defaultRouteName,
                    )?.path ==
                    '/radar-login'
          ? (name) => [_initialRadarLoginRoute()]
          : _validStoreUri(
                  WidgetsBinding.instance.platformDispatcher.defaultRouteName,
                ) !=
                null
          ? (name) => [_storeRoute(RouteSettings(name: name), initial: true)!]
          : null,
      routes: {
        '/': (c) => LandingPage(
          backend: backend,
          onLogin: () => Navigator.pushNamed(c, '/login'),
        ),
        for (final path in ['/inicio', '/lp'])
          path: (c) => LandingPage(
            backend: backend,
            onLogin: () => Navigator.pushNamed(c, '/login'),
          ),
        '/planos': (c) => LandingPage(
          backend: backend,
          showPlans: true,
          onLogin: () => Navigator.pushNamed(c, '/login'),
        ),
        '/login': (c) {
          final args = ModalRoute.of(c)?.settings.arguments;
          return LoginPage(
            backend: backend,
            store: store,
            returnPath: args is String && isNativeWorkspacePath(args)
                ? args
                : '/assistente',
          );
        },
        '/notificacoes': (c) {
          final args = ModalRoute.of(c)?.settings.arguments;
          return WorkspaceEntry(
            auth: backend,
            store: store,
            backend: workspace,
            notifications: notifications ?? HttpNotificationsBackend(),
            verified: args is Session ? args : null,
          );
        },
        '/leads': (c) {
          final args = ModalRoute.of(c)?.settings.arguments;
          return WorkspaceEntry(
            auth: backend,
            store: store,
            backend: workspace,
            crm: crm ?? HttpCrmBackend(),
            verified: args is Session ? args : null,
          );
        },
        '/radar-login': (c) {
          final args = ModalRoute.of(c)?.settings.arguments,
              engine = _radarEngine();
          return RadarPilotLoginPage(
            api: engine is HttpRadarBackend
                ? engine
                : HttpRadarBackend(pilotLogin: false),
            store: radarStore,
            warning: args == true,
          );
        },
        '/busca': (c) {
          final args = ModalRoute.of(c)?.settings.arguments;
          return WorkspaceEntry(
            auth: backend,
            store: _pilotLoginAvailable ? radarStore : store,
            backend: workspace,
            radar: _radarEngine(),
            verified:
                args is Session &&
                    (!_pilotLoginAvailable || args.user['radar_only'] == true)
                ? args
                : null,
          );
        },
        for (final entry in {
          '/loja': 0,
          '/design': 0,
          '/pagamentos': 2,
          '/frete': 3,
          '/cupons': 4,
        }.entries)
          entry.key: (c) {
            final args = ModalRoute.of(c)?.settings.arguments;
            return WorkspaceEntry(
              auth: backend,
              store: store,
              backend: workspace,
              storeSettings: storeSettings ?? HttpStoreSettingsBackend(),
              storeSettingsTab: entry.value,
              verified: args is Session ? args : null,
            );
          },
        '/estoque': (c) {
          final args = ModalRoute.of(c)?.settings.arguments;
          return WorkspaceEntry(
            auth: backend,
            store: store,
            backend: workspace,
            inventory: inventory ?? HttpInventoryBackend(),
            verified: args is Session ? args : null,
          );
        },
        '/produtos': (c) {
          final args = ModalRoute.of(c)?.settings.arguments;
          return WorkspaceEntry(
            auth: backend,
            store: store,
            backend: workspace,
            catalog: catalog ?? HttpCatalogBackend(),
            verified: args is Session ? args : null,
          );
        },
        '/tirar-pedido': (c) {
          final args = ModalRoute.of(c)?.settings.arguments;
          return WorkspaceEntry(
            auth: backend,
            store: store,
            backend: workspace,
            orders: orders ?? HttpOrdersBackend(),
            verified: args is Session ? args : null,
            openPos: true,
          );
        },
        '/pedidos': (c) {
          final args = ModalRoute.of(c)?.settings.arguments;
          return WorkspaceEntry(
            auth: backend,
            store: store,
            backend: workspace,
            orders: orders ?? HttpOrdersBackend(),
            verified: args is Session ? args : null,
          );
        },
        for (final path in ['/dashboard', '/admin'])
          path: (c) {
            final args = ModalRoute.of(c)?.settings.arguments;
            return WorkspaceEntry(
              auth: backend,
              store: store,
              backend: workspace,
              dashboard: dashboard ?? HttpDashboardBackend(),
              verified: args is Session ? args : null,
            );
          },
        for (final path in ['/privacidade', '/privacy', '/privacy/policy'])
          path: (c) => const PublicPrivacyPage(),
        '/privacidade/solicitacoes': (c) {
          final args = ModalRoute.of(c)?.settings.arguments;
          return PrivacyEntry(
            auth: backend,
            workspace: workspace,
            store: store,
            api: privacy ?? HttpPrivacyBackend(),
            marker: privacyMarker,
            verified: args is Session ? args : null,
          );
        },
        '/galeria': (c) {
          final args = ModalRoute.of(c)?.settings.arguments;
          return WorkspaceEntry(
            auth: backend,
            store: store,
            backend: workspace,
            gallery: gallery ?? HttpGalleryBackend(),
            galleryMarker: galleryMarker,
            galleryPicker: galleryPicker,
            verified: args is Session ? args : null,
          );
        },
        '/configuracoes': (c) {
          final args = ModalRoute.of(c)?.settings.arguments;
          return WorkspaceEntry(
            auth: backend,
            store: store,
            backend: workspace,
            accountSettings: accountSettings ?? HttpAccountSettingsBackend(),
            accountPasswordMarker: accountPasswordMarker,
            verified: args is Session ? args : null,
          );
        },
        for (final path in ['/criativos', '/creative'])
          path: (c) {
            final args = ModalRoute.of(c)?.settings.arguments;
            return WorkspaceEntry(
              auth: backend,
              store: store,
              backend: workspace,
              creatives: creatives ?? HttpCreativeBackend(),
              verified: args is Session ? args : null,
            );
          },
        '/instagram': (c) {
          final args = ModalRoute.of(c)?.settings.arguments;
          return WorkspaceEntry(
            auth: backend,
            store: store,
            backend: workspace,
            instagramStudio: instagramStudio ?? HttpInstagramStudioBackend(),
            verified: args is Session ? args : null,
          );
        },
        '/afiliados': (c) {
          final args = ModalRoute.of(c)?.settings.arguments;
          return WorkspaceEntry(
            auth: backend,
            store: store,
            backend: workspace,
            affiliates: affiliates ?? HttpAffiliateBackend(),
            verified: args is Session ? args : null,
          );
        },
        '/fluxos': (c) {
          final args = ModalRoute.of(c)?.settings.arguments;
          return WorkspaceEntry(
            auth: backend,
            store: store,
            backend: workspace,
            flows: flows ?? HttpFlowBackend(),
            verified: args is Session ? args : null,
          );
        },
        '/automacoes': (c) {
          final args = ModalRoute.of(c)?.settings.arguments;
          return WorkspaceEntry(
            auth: backend,
            store: store,
            backend: workspace,
            automations: automations ?? HttpAutomationBackend(),
            verified: args is Session ? args : null,
          );
        },
        for (final path in ['/campanhas', '/campanha'])
          path: (c) {
            final args = ModalRoute.of(c)?.settings.arguments;
            return WorkspaceEntry(
              auth: backend,
              store: store,
              backend: workspace,
              campaigns: campaigns ?? HttpCampaignBackend(),
              verified: args is Session ? args : null,
            );
          },
        '/clientes': (c) {
          final args = ModalRoute.of(c)?.settings.arguments;
          return WorkspaceEntry(
            auth: backend,
            store: store,
            backend: workspace,
            clients: clients ?? HttpClientsBackend(),
            verified: args is Session ? args : null,
          );
        },
        '/mensagens': (c) {
          final args = ModalRoute.of(c)?.settings.arguments;
          return WorkspaceEntry(
            auth: backend,
            store: store,
            backend: workspace,
            inbox: inbox ?? HttpInboxBackend(),
            inboxLaunch: args is InboxLaunch ? args : null,
            verified: args is InboxLaunch
                ? args.session
                : args is Session
                ? args
                : null,
          );
        },
        '/whatsapp': (c) {
          final args = ModalRoute.of(c)?.settings.arguments;
          return WorkspaceEntry(
            auth: backend,
            store: store,
            backend: workspace,
            connections: connections ?? HttpConnectionsBackend(),
            verified: args is Session ? args : null,
          );
        },
        for (final path in [
          ...organizationTools.keys,
          ...organizationAliases.entries
              .where((e) => organizationTools.containsKey(e.value))
              .map((e) => e.key),
        ])
          path: (c) {
            final args = ModalRoute.of(c)?.settings.arguments;
            return WorkspaceEntry(
              auth: backend,
              store: store,
              backend: workspace,
              organizationToolPath: canonicalOrganizationPath(path),
              verified: args is Session ? args : null,
            );
          },
        '/assistente': (c) {
          final args = ModalRoute.of(c)?.settings.arguments;
          return WorkspaceEntry(
            auth: backend,
            store: store,
            backend: workspace,
            notificationSummary: notificationSummary,
            verified: args is DashboardAnalysisLaunch
                ? args.session
                : args is Session
                ? args
                : null,
            analysisLaunch: args is DashboardAnalysisLaunch ? args : null,
          );
        },
      },
    ),
  );
}
