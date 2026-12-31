import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/inbox/ai_controls.dart';

const session = Session('fixture-token', {'id': 'qa-user'});
final revision = List.filled(64, 'a').join();
Map<String, dynamic> stateMap(String mode, {String id = 't1'}) => {
  'conversation_id': id,
  'mode': mode,
  'legacy_mode': mode == 'supervised_legacy'
      ? 'supervised'
      : mode == 'autonomous_legacy'
      ? 'autonomous'
      : 'manual',
  'global_enabled': true,
  'revision': revision,
  'decisions': [
    {
      'type': 'autonomous_reply',
      'mode': 'supervised',
      'created_at': '2026-12-28T18:00:00Z',
    },
  ],
  'capabilities': {
    'manual': true,
    'supervised_review': true,
    'autonomous': false,
    'generation': false,
  },
};

class FakeAiBackend implements NativeAiBackend {
  String mode = 'supervised_legacy';
  int reads = 0, changes = 0;
  bool failChange = false;
  @override
  Future<NativeAiState> read(Session s, String brand, String id) async {
    expect(s.token, 'fixture-token');
    expect(brand, 'brand-a');
    expect(id, 't1');
    reads++;
    return NativeAiState(stateMap(mode));
  }

  @override
  Future<NativeAiState> change(
    Session s,
    String brand,
    String id,
    NativeAiState expected,
    String next,
  ) async {
    expect(brand, 'brand-a');
    expect(id, 't1');
    expect(expected.mode, mode);
    expect(['manual', 'supervised_review'], contains(next));
    changes++;
    if (failChange) {
      throw const ApiFailure(
        'O estado mudou. Atualize antes de tentar novamente.',
        status: 409,
      );
    }
    mode = next;
    return NativeAiState(stateMap(mode));
  }
}

void main() {
  test(
    'HTTP backend requires exact brand/thread/revision and safe mode',
    () async {
      int requests = 0;
      final client = MockClient((r) async {
        requests++;
        expect(r.headers['Authorization'], 'Bearer fixture-token');
        expect(r.headers['x-brand-id'], 'brand-a');
        expect(r.url.path, '/api/inbox-native-ai/conversations/t1');
        expect(r.followRedirects, isFalse);
        final m = r.method == 'GET' ? 'supervised_legacy' : 'supervised_review';
        if (r.method == 'PATCH') {
          final body = jsonDecode(r.body);
          expect(body['mode'], 'supervised_review');
          expect(body['acknowledge'], true);
          expect(body['expected_mode'], 'supervised_legacy');
          expect(body['expected_revision'], revision);
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'brand_id': 'brand-a',
            'ai': stateMap(m),
          }),
          200,
        );
      });
      final api = HttpNativeAiBackend(
        client: client,
        origin: 'https://fixture.invalid',
      );
      final old = await api.read(session, 'brand-a', 't1');
      expect(old.legacyAutomatic, true);
      expect(old.reviewOnly, false);
      final next = await api.change(
        session,
        'brand-a',
        't1',
        old,
        'supervised_review',
      );
      expect(next.reviewOnly, true);
      expect(next.legacyMode, 'manual');
      expect(
        () => api.change(session, 'brand-a', 't1', old, 'autonomous'),
        throwsA(isA<ApiFailure>()),
      );
      expect(requests, 2);
    },
  );
  test(
    'mismatched organization/thread, stale/unconfirmed mode fail closed',
    () async {
      for (final pair in [('brand-b', 't1'), ('brand-a', 't2')]) {
        final api = HttpNativeAiBackend(
          client: MockClient(
            (_) async => http.Response(
              jsonEncode({
                'success': true,
                'brand_id': pair.$1,
                'ai': stateMap('manual', id: pair.$2),
              }),
              200,
            ),
          ),
          origin: 'https://fixture.invalid',
        );
        await expectLater(
          api.read(session, 'brand-a', 't1'),
          throwsA(isA<ApiFailure>()),
        );
      }
      expect(
        () => NativeAiState({
          ...stateMap('supervised_review'),
          'legacy_mode': 'supervised',
        }),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
  for (final size in const [Size(390, 844), Size(820, 1180), Size(1440, 900)]) {
    testWidgets(
      'responsive AI state and no autonomous activation at ${size.width}',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final api = FakeAiBackend();
        var changed = 0;
        String? draft;
        await tester.pumpWidget(
          MaterialApp(
            theme: leadTheme(),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showNativeAiControls(
                    context,
                    session: session,
                    brandId: 'brand-a',
                    conversationId: 't1',
                    displayName: 'Café Aurora',
                    backend: api,
                    onChanged: () => changed++,
                    onUseDraft: (value) {
                      draft = value;
                      return true;
                    },
                  ),
                  child: const Text('Abrir controles'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Abrir controles'));
        await tester.pumpAndSettle();
        expect(find.text('Supervisionado legado'), findsOneWidget);
        expect(
          find.textContaining('Pode enviar automaticamente'),
          findsOneWidget,
        );
        await tester.scrollUntilVisible(
          find.text('Autônomo'),
          100,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Autônomo'));
        await tester.pumpAndSettle();
        expect(api.changes, 0);
        await tester.scrollUntilVisible(
          find.text('Revisão humana'),
          -100,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Revisão humana'));
        await tester.pumpAndSettle();
        expect(find.text('Ativar revisão humana?'), findsOneWidget);
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(api.changes, 0);
        await tester.scrollUntilVisible(
          find.text('Revisão humana'),
          -100,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Revisão humana'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ativar revisão'));
        await tester.pumpAndSettle();
        expect(api.changes, 1);
        expect(changed, 1);
        await tester.scrollUntilVisible(
          find.textContaining('IA legada em manual'),
          -100,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.textContaining('IA legada em manual'), findsOneWidget);
        // Scroll to manual draft composer; selecting a template is not an outbound send.
        await tester.scrollUntilVisible(
          find.text('Preparar rascunho'),
          160,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Saudação'),
          100,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Saudação'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Usar rascunho no editor'),
          160,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Usar rascunho no editor'));
        await tester.pumpAndSettle();
        expect(draft, 'Olá! Como posso ajudar você?');
        expect(api.changes, 1);
        expect(find.text('Abrir controles'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('editor refusal preserves manual draft and modal', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = FakeAiBackend()..mode = 'supervised_review';
    await tester.pumpWidget(
      MaterialApp(
        theme: leadTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showNativeAiControls(
                context,
                session: session,
                brandId: 'brand-a',
                conversationId: 't1',
                displayName: 'Lead fixture',
                backend: api,
                onChanged: () {},
                onUseDraft: (_) => false,
              ),
              child: const Text('Abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Saudação'),
      140,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Saudação'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Usar rascunho no editor'),
      140,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Usar rascunho no editor'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.textContaining('Seu rascunho permanece aqui'),
      80,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Controle do atendimento'), findsOneWidget);
    expect(find.textContaining('Seu rascunho permanece aqui'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Olá! Como posso ajudar você?',
    );
  });
  testWidgets('ambiguous mutation never retries; re-read required', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = FakeAiBackend()..failChange = true;
    await tester.pumpWidget(
      MaterialApp(
        theme: leadTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showNativeAiControls(
                context,
                session: session,
                brandId: 'brand-a',
                conversationId: 't1',
                displayName: 'Lead fixture',
                backend: api,
                onChanged: () => fail('unconfirmed callback'),
              ),
              child: const Text('Abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manual'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Assumir'));
    await tester.pumpAndSettle();
    expect(find.text('Estado a confirmar'), findsOneWidget);
    expect(api.changes, 1);
    await tester.tap(find.text('Manual'));
    await tester.pumpAndSettle();
    expect(api.changes, 1);
    await tester.tap(find.text('Atualizar estado').first);
    await tester.pumpAndSettle();
    expect(api.reads, 2);
    expect(api.changes, 1);
    expect(find.text('Supervisionado legado'), findsOneWidget);
  });
}
