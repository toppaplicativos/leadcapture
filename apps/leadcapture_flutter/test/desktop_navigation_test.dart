import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/main.dart';
import 'package:leadcapture_flutter/src/crm/page.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/workspace/desktop_navigation.dart';
import 'package:leadcapture_flutter/src/workspace/navigation.dart';
import 'entry_test.dart' show FakeBackend, MemoryStore;
import 'crm_test.dart' show FakeCrm, CrmWorkspace;

class MemoryDesktopMenuStore implements DesktopMenuStore {
  MemoryDesktopMenuStore([this.value]);
  String? value;
  bool fail = false;
  int writes = 0;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String mode) async {
    writes++;
    if (fail) throw StateError('local storage unavailable');
    value = mode;
  }
}

void main() {
  const iconMode = ValueKey('desktop-menu-icons');
  const agentMode = ValueKey('desktop-menu-agentic');
  const rail = Key('desktop-icon-rail');

  test(
    'mode restores, persists, ignores unsupported value and remains local',
    () async {
      final store = MemoryDesktopMenuStore('invalid');
      final c = DesktopMenuController(store);
      await c.restore();
      expect(c.mode, DesktopMenuMode.agentic);
      await c.select(DesktopMenuMode.icons);
      expect(c.mode, DesktopMenuMode.icons);
      expect(store.value, 'icons');
      expect(store.writes, 1);
      await c.select(DesktopMenuMode.icons);
      expect(store.writes, 1);
      c.dispose();
      final restored = DesktopMenuController(store);
      await restored.restore();
      expect(restored.mode, DesktopMenuMode.icons);
      await restored.select(DesktopMenuMode.agentic);
      expect(store.value, 'agentic');
      store.fail = true;
      await restored.select(DesktopMenuMode.icons);
      expect(restored.mode, DesktopMenuMode.icons);
      expect(restored.error, isNotNull);
      expect(store.value, 'agentic');
      restored.dispose();
    },
  );

  test(
    'icon rail respects tenant and enabled modules, and native paths are allowlisted',
    () {
      const access = WorkspaceAccess(
        brandActive: true,
        maintenance: false,
        agentEnabled: true,
        modules: {'prospect_radar': false, 'catalog': true},
      );
      expect(
        desktopToolAllowed(
          access,
          desktopPrimaryTools.firstWhere((t) => t.path == '/leads'),
        ),
        isFalse,
      );
      expect(
        desktopToolAllowed(
          access,
          desktopPrimaryTools.firstWhere((t) => t.path == '/produtos'),
        ),
        isTrue,
      );
      expect(desktopToolAllowed(null, desktopPrimaryTools.first), isFalse);
      expect(isNativeWorkspacePath('/assistente'), isTrue);
      expect(isNativeWorkspacePath('/leads'), isTrue);
      expect(isNativeWorkspacePath('/mensagens'), isTrue);
      expect(isNativeWorkspacePath('/whatsapp'), isTrue);
      expect(isNativeWorkspacePath('/dashboard'), isTrue);
      expect(isNativeWorkspacePath('/produtos'), isTrue);
      expect(isNativeWorkspacePath('/notificacoes'), isTrue);
      expect(legacyPath('https://external.invalid/leads'), isNull);
    },
  );

  testWidgets(
    'desktop toggle preserves chat draft, direct navigation and CRM state, no AI send',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final nav = MemoryDesktopMenuStore(),
          w = CrmWorkspace()..chatEnabled = true,
          crm = FakeCrm();
      final store = MemoryStore()..value = 'fixture-token';
      await tester.pumpWidget(
        LeadCaptureApp(
          backend: FakeBackend(),
          store: store,
          workspace: w,
          crm: crm,
          desktopMenuStore: nav,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Entrar').first);
      await tester.pumpAndSettle();
      expect(find.byKey(agentMode), findsOneWidget);
      expect(find.byKey(rail), findsNothing);
      expect(find.text('Área de trabalho'), findsOneWidget);
      final composer = find.byWidgetPredicate(
        (x) =>
            x is TextField && x.decoration?.hintText == 'O que você precisa?',
      );
      await tester.enterText(composer, 'rascunho preservado');
      await tester.tap(find.byKey(iconMode));
      await tester.pumpAndSettle();
      expect(find.byKey(rail), findsOneWidget);
      expect(find.text('Área de trabalho'), findsNothing);
      expect(find.text('rascunho preservado'), findsOneWidget);
      expect(nav.value, 'icons');
      expect(w.chatCalls, 0);
      await tester.tap(find.byTooltip('Abrir Leads'));
      await tester.pumpAndSettle();
      expect(find.byType(CrmPage), findsOneWidget);
      expect(find.byKey(rail), findsOneWidget);
      expect(find.text('Café Aurora'), findsOneWidget);
      expect(w.chatCalls, 0);
      await tester.enterText(find.byKey(const Key('crm-search')), 'Café');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Café Aurora'));
      await tester.pumpAndSettle();
      expect(find.text('Ficha do contato'), findsOneWidget);
      final reads = crm.calls
          .where((c) => c.startsWith('list:') || c.startsWith('detail:'))
          .length;
      await tester.tap(find.byKey(agentMode));
      await tester.pumpAndSettle();
      expect(find.byKey(rail), findsNothing);
      expect(find.text('Ficha do contato'), findsOneWidget);
      expect(find.text('Café'), findsOneWidget);
      expect(
        crm.calls
            .where((c) => c.startsWith('list:') || c.startsWith('detail:'))
            .length,
        reads,
      );
      await tester.tap(find.byKey(iconMode));
      await tester.pumpAndSettle();
      expect(find.byKey(rail), findsOneWidget);
      expect(find.text('Ficha do contato'), findsOneWidget);
      await tester.tap(find.byTooltip('Todas as ferramentas'));
      await tester.pumpAndSettle();
      expect(find.text('Todas as ferramentas'), findsOneWidget);
      if (find.text('Galeria').evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          find.text('Galeria'),
          260,
          scrollable: find.byType(Scrollable).last,
        );
      }
      await tester.ensureVisible(find.text('Galeria').last);
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('Galeria').last,
            matching: find.byType(ListTile),
          ),
          matching: find.text('Web'),
        ),
        findsNothing,
      );
      if (find.text('Criativos IA').evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          find.text('Criativos IA'),
          260,
          scrollable: find.byType(Scrollable).last,
        );
      }
      await tester.ensureVisible(find.text('Criativos IA').last);
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('Criativos IA').last,
            matching: find.byType(ListTile),
          ),
          matching: find.text('Web'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Criativos IA').last);
      await tester.pumpAndSettle();
      expect(find.text('Abrir Criativos IA?'), findsOneWidget);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(find.byType(CrmPage), findsOneWidget);
      expect(w.chatCalls, 0);
      expect(tester.takeException(), isNull);
      // Simulate a fresh launch with the same persisted preference and session.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        LeadCaptureApp(
          backend: FakeBackend(),
          store: store,
          workspace: w,
          crm: crm,
          desktopMenuStore: nav,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Entrar').first);
      await tester.pumpAndSettle();
      expect(find.byKey(rail), findsOneWidget);
      expect(nav.value, 'icons');
    },
  );

  for (final size in [const Size(390, 844), const Size(820, 1180)]) {
    testWidgets(
      'desktop preference never exposes rail or toggle at ${size.width}',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final nav = MemoryDesktopMenuStore('icons');
        await tester.pumpWidget(
          LeadCaptureApp(
            backend: FakeBackend(),
            store: MemoryStore()..value = 'fixture-token',
            workspace: CrmWorkspace()..chatEnabled = true,
            crm: FakeCrm(),
            desktopMenuStore: nav,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Entrar').first);
        await tester.pumpAndSettle();
        expect(find.byKey(rail), findsNothing);
        expect(find.byKey(iconMode), findsNothing);
        expect(find.text('Conversas'), findsOneWidget);
        expect(nav.value, 'icons');
        expect(nav.writes, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
