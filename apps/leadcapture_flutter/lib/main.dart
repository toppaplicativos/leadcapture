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
import 'src/storefront/page.dart';
import 'src/storefront/referral.dart';
import 'src/storefront/tracking.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'src/storefront/controller.dart';
import 'src/workspace/page.dart';
import 'src/workspace/desktop_navigation.dart';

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
  Uri? _validStoreUri(String? name) {
    var uri = Uri.tryParse(name ?? '');
    if (uri == null) return null;
    // Canonical installed store root uses /vitrine/slug/ so its manifest
    // scope cannot bleed into another slug with the same prefix.
    if (uri.path.startsWith('/vitrine/') && uri.path.endsWith('/')) {
      uri = uri.replace(path: uri.path.substring(0, uri.path.length - 1));
    }
    final parts = uri.pathSegments;
    if (parts.length != 2 && parts.length != 3 && parts.length != 4 ||
        parts.firstOrNull != 'vitrine' ||
        !validStoreSlug(parts[1]) ||
        parts.length == 3 && parts[2] != 'pedido' ||
        parts.length == 4 &&
            (parts[2] != 'produto' || !validStoreSlug(parts[3]))) {
      return null;
    }
    return uri;
  }

  Route<dynamic>? _storeRoute(RouteSettings settings, {bool initial = false}) {
    final uri = _validStoreUri(settings.name);
    if (uri == null) return null;
    final parts = uri.pathSegments;
    final args = settings.arguments;
    if (parts.length == 3 && parts[2] == 'pedido') {
      final captured =
          initial &&
              initialTrackingUri?.path.replaceFirst(RegExp(r'/$'), '') ==
                  uri.path
          ? initialTrackingUri!.fragment
          : '';
      final supplied = uri.fragment.isNotEmpty ? uri.fragment : captured;
      return MaterialPageRoute(
        // Never pass a bearer code through a route name/query.
        settings: RouteSettings(name: uri.path),
        builder: (_) => PublicTrackingEntry(
          slug: parts[1],
          backend: storefront ?? HttpStorefrontBackend(),
          initialCode: validTrackingCode(supplied) ? supplied : null,
        ),
      );
    }
    final referral = StorefrontReferral.fromUri(uri);
    return MaterialPageRoute(
      settings: settings,
      builder: (_) => StorefrontPage(
        slug: parts[1],
        productSlug: parts.length == 4 ? parts[3] : null,
        backend: storefront ?? HttpStorefrontBackend(),
        storage: shoppingStore,
        shared: args is StorefrontLaunch && args.shop.slug == parts[1]
            ? args.shop
            : null,
        referral: referral,
      ),
    );
  }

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
      onGenerateRoute: _storeRoute,
      onGenerateInitialRoutes:
          _isInitialRadarRoute(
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
        '/inicio': (c) => LandingPage(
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
        '/dashboard': (c) {
          final args = ModalRoute.of(c)?.settings.arguments;
          return WorkspaceEntry(
            auth: backend,
            store: store,
            backend: workspace,
            dashboard: dashboard ?? HttpDashboardBackend(),
            verified: args is Session ? args : null,
          );
        },
        '/privacidade': (c) => const PublicPrivacyPage(),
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
        '/criativos': (c) {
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
        '/campanhas': (c) {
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
