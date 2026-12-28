import 'package:flutter/material.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'src/backend.dart';
import 'src/design.dart';
import 'src/landing.dart';
import 'src/login.dart';
import 'src/workspace/api.dart';
import 'src/crm/api.dart';
import 'src/radar/api.dart';
import 'src/inbox/api.dart';
import 'src/connections/api.dart';
import 'src/workspace/page.dart';
import 'src/workspace/desktop_navigation.dart';

void main() {
  usePathUrlStrategy();
  runApp(
    LeadCaptureApp(
      backend: HttpLeadBackend(),
      store: const SecureSessionStore(),
      workspace: HttpWorkspaceBackend(),
      crm: HttpCrmBackend(),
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
    this.inbox,
    this.connections,
    this.desktopMenuStore = const SecureDesktopMenuStore(),
  });
  final LeadBackend backend;
  final SessionStore store;
  final WorkspaceBackend workspace;
  final CrmBackend? crm;
  final RadarBackend? radar;
  final InboxBackend? inbox;
  final ConnectionsBackend? connections;
  final DesktopMenuStore desktopMenuStore;
  @override
  Widget build(BuildContext context) => DesktopMenuHost(
    store: desktopMenuStore,
    child: MaterialApp(
      title: 'LeadCapture',
      debugShowCheckedModeBanner: false,
      theme: leadTheme(),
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
        '/login': (c) => LoginPage(
          backend: backend,
          store: store,
          returnPath:
              [
                '/leads',
                '/busca',
                '/mensagens',
                '/whatsapp',
              ].contains(ModalRoute.of(c)?.settings.arguments)
              ? ModalRoute.of(c)!.settings.arguments as String
              : '/assistente',
        ),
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
        '/busca': (c) {
          final args = ModalRoute.of(c)?.settings.arguments;
          return WorkspaceEntry(
            auth: backend,
            store: store,
            backend: workspace,
            radar: radar ?? HttpRadarBackend(),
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
            verified: args is Session ? args : null,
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
            verified: args is Session ? args : null,
          );
        },
      },
    ),
  );
}
