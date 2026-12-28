import 'package:flutter/material.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'src/backend.dart';
import 'src/design.dart';
import 'src/landing.dart';
import 'src/login.dart';

void main() {
  usePathUrlStrategy();
  runApp(
    LeadCaptureApp(
      backend: HttpLeadBackend(),
      store: const SecureSessionStore(),
    ),
  );
}

class LeadCaptureApp extends StatelessWidget {
  const LeadCaptureApp({super.key, required this.backend, required this.store});
  final LeadBackend backend;
  final SessionStore store;
  @override
  Widget build(BuildContext context) => MaterialApp(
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
      '/login': (c) => LoginPage(backend: backend, store: store),
    },
  );
}
