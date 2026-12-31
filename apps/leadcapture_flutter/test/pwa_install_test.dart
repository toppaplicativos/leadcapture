import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/pwa_install.dart';

void main() {
  testWidgets('native/installed surfaces hide installation action', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MainPwaInstall(readState: () => 'hidden')),
      ),
    );
    expect(find.text('Instalar LeadCapture'), findsNothing);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MainPwaInstall(
            key: const Key('installed'),
            readState: () => 'installed',
          ),
        ),
      ),
    );
    expect(find.text('Instalar LeadCapture'), findsNothing);
  });
  testWidgets(
    'main app prompt called only on tap, then installed hides action',
    (t) async {
      var state = 'prompt';
      int prompts = 0;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MainPwaInstall(
              readState: () => state,
              prompt: () async {
                prompts++;
                state = 'installed';
                return 'accepted';
              },
              isOnline: () => true,
            ),
          ),
        ),
      );
      expect(prompts, 0);
      expect(find.text('Instalar LeadCapture'), findsOneWidget);
      await t.tap(find.text('Instalar LeadCapture'));
      await t.pumpAndSettle();
      expect(prompts, 1);
      expect(find.text('Instalar LeadCapture'), findsNothing);
    },
  );
  testWidgets('iOS and generic browser install help and offline guard', (
    t,
  ) async {
    var online = false;
    int prompts = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MainPwaInstall(
            readState: () => 'ios',
            prompt: () async {
              prompts++;
              return 'unavailable';
            },
            isOnline: () => online,
          ),
        ),
      ),
    );
    await t.tap(find.text('Instalar LeadCapture'));
    await t.pumpAndSettle();
    expect(
      find.text('Conecte-se à internet para instalar o app.'),
      findsOneWidget,
    );
    expect(prompts, 0);
    online = true;
    await t.tap(find.text('Instalar LeadCapture'));
    await t.pumpAndSettle();
    expect(find.textContaining('Adicionar à Tela de Início'), findsOneWidget);
    expect(prompts, 0);
    await t.tap(find.text('Entendi'));
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox.shrink());
  });
}
