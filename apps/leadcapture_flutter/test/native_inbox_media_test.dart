import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/inbox/api.dart';
import 'package:leadcapture_flutter/src/inbox/controller.dart';
import 'package:leadcapture_flutter/src/inbox/media.dart';

import 'inbox_test.dart' as fixture;

final pdf = Uint8List.fromList(ascii.encode('%PDF-1.4\nExample QA\n%%EOF'));
final png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jf6gAAAAASUVORK5CYII=',
);
final draft = NativeMediaDraft('recibo.pdf', pdf);

class MediaFixture implements NativeMediaBackend {
  MediaFixture(this.backend, this.markers);
  final fixture.Backend backend;
  final fixture.Markers markers;
  int sends = 0, files = 0;
  bool uncertain = false, drop = false;
  @override
  Future<ReplyReceipt> send(
    Session s,
    String b,
    String id,
    String op,
    NativeMediaDraft draft,
  ) async {
    expect(markers.data['qa-user:$b:$id'], op);
    sends++;
    final r = ReplyReceipt({
      'operation_id': op,
      'conversation_id': id,
      'state': uncertain ? 'uncertain' : 'confirmed',
      'remote_id': uncertain ? null : 'media-remote',
    });
    backend.ledger[backend.key(b, id, op)] = r;
    if (drop) throw const ApiFailure('Resposta perdida');
    return r;
  }

  @override
  Future<NativeMediaFile> file(
    Session s,
    String b,
    String id,
    String mid,
  ) async {
    files++;
    expect(b, 'brand-a');
    expect(id, 't1');
    expect(mid, 'media-1');
    return NativeMediaFile(
      filename: draft.filename,
      format: draft.format,
      bytes: draft.bytes,
      legacy: true,
    );
  }
}

Future<InboxController> controller(
  fixture.Backend b,
  fixture.Markers m,
  MediaFixture media,
) async {
  final c = InboxController(fixture.session, fixture.Ws(), b, m, media: media);
  await c.initialize();
  await c.select(c.threads.first);
  return c;
}

void main() {
  test(
    'attachment validation matches server allowlist and rejects oversized raster dimensions',
    () {
      expect(draft.format.mime, 'application/pdf');
      expect(NativeMediaDraft('Recepção.png', png).filename, 'Recepcao.png');
      expect(
        () => NativeMediaDraft('wrong.pdf', png),
        throwsA(isA<ApiFailure>()),
      );
      expect(
        () => NativeMediaDraft('payload.svg', pdf),
        throwsA(isA<ApiFailure>()),
      );
      final bomb = Uint8List.fromList(png);
      ByteData.sublistView(bomb).setUint32(16, 100000);
      expect(
        () => NativeMediaDraft('bomb.png', bomb),
        throwsA(isA<ApiFailure>()),
      );
      expect(
        () => NativeMediaDraft(
          'x.mp3',
          Uint8List.fromList(ascii.encode('ID3....................')),
          caption: 'não',
        ),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
  test(
    'authenticated media routes send explicit multipart and only accept exact scoped receipt',
    () async {
      var calls = 0;
      final api = HttpNativeMediaBackend(
        client: MockClient((r) async {
          calls++;
          expect(r.followRedirects, false);
          expect(r.headers['Authorization'], 'Bearer fixture-token');
          expect(r.headers['x-brand-id'], 'brand-a');
          expect(r.url.path, '/api/inbox-native-media/conversations/t1/send');
          expect(r.headers['content-type'], startsWith('multipart/form-data'));
          final body = latin1.decode(r.bodyBytes);
          expect(body, contains('name="operationId"'));
          expect(body, contains('name="file"; filename="recibo.pdf"'));
          expect(body, contains('%PDF-1.4'));
          expect(body, contains('legenda QA'));
          return http.Response(
            jsonEncode({
              'success': true,
              'brand_id': calls == 1 ? 'brand-a' : 'wrong',
              'receipt': {
                'operation_id': 'op',
                'conversation_id': 't1',
                'state': 'confirmed',
              },
            }),
            200,
          );
        }),
      );
      expect(
        (await api.send(
          fixture.session,
          'brand-a',
          't1',
          'op',
          draft.withCaption('legenda QA'),
        )).state,
        'confirmed',
      );
      await expectLater(
        api.send(
          fixture.session,
          'brand-a',
          't1',
          'op',
          draft.withCaption('legenda QA'),
        ),
        throwsA(isA<ApiFailure>()),
      );
    },
  );
  test(
    'media retrieval direct endpoint, no redirect or arbitrary URL, strict type and scope headers',
    () async {
      var calls = 0;
      final api = HttpNativeMediaBackend(
        client: MockClient((r) async {
          calls++;
          expect(r.followRedirects, false);
          expect(
            r.url.path,
            '/api/inbox-native-media/conversations/t1/messages/media-1/file',
          );
          expect(r.headers['Authorization'], 'Bearer fixture-token');
          expect(r.headers['Cache-Control'], 'no-store');
          if (calls == 3) {
            return http.Response(
              '',
              302,
              headers: {'location': 'https://example.invalid/file'},
            );
          }
          return http.Response.bytes(
            pdf,
            200,
            headers: {
              'content-type': 'application/pdf',
              'x-media-name': 'recibo.pdf',
              'x-media-id': 'media-1',
              'x-brand-id': calls == 1 ? 'brand-a' : 'wrong',
              'x-media-legacy': '1',
            },
          );
        }),
      );
      final f = await api.file(fixture.session, 'brand-a', 't1', 'media-1');
      expect(f.bytes, pdf);
      expect(f.legacy, true);
      await expectLater(
        api.file(fixture.session, 'brand-a', 't1', 'media-1'),
        throwsA(isA<ApiFailure>()),
      );
      await expectLater(
        api.file(fixture.session, 'brand-a', 't1', 'media-1'),
        throwsA(isA<ApiFailure>()),
      );
      expect(calls, 3);
    },
  );
  test(
    'media uses common marker and blocks text until explicit review; preserves unrelated composer text',
    () async {
      final b = fixture.Backend(),
          markers = fixture.Markers(),
          media = MediaFixture(b, markers),
          c = await controller(b, markers, media);
      c.drafts[c.draftKey] = 'Texto separado';
      expect(
        await c.sendAttachment(
          draft,
          expectedBrand: 'brand-a',
          expectedConversation: 't2',
        ),
        false,
      );
      expect(media.sends, 0);
      media.uncertain = true;
      expect(
        await c.sendAttachment(
          draft,
          expectedBrand: 'brand-a',
          expectedConversation: 't1',
        ),
        false,
      );
      expect(markers.data.length, 1);
      expect(c.canSend, false);
      expect(await c.send('Texto'), false);
      expect(b.sends, 0);
      expect(
        await c.sendAttachment(
          draft,
          expectedBrand: 'brand-a',
          expectedConversation: 't1',
        ),
        false,
      );
      expect(media.sends, 1);
      await c.review();
      expect(c.canSend, true);
      expect(c.drafts[c.draftKey], 'Texto separado');
      media.uncertain = false;
      media.drop = true;
      expect(
        await c.sendAttachment(
          draft,
          expectedBrand: 'brand-a',
          expectedConversation: 't1',
        ),
        true,
      );
      expect(c.lastReceipt?.state, 'confirmed');
      expect(c.drafts[c.draftKey], 'Texto separado');
      expect(markers.data, isEmpty);
      expect(media.sends, 2);
      expect(b.sends, 0);
      c.dispose();
    },
  );
  testWidgets(
    'attachment review: picker does not send before confirm; layout on all 3 formats',
    (tester) async {
      var sends = 0;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      for (final size in const [
        Size(390, 844),
        Size(820, 1180),
        Size(1440, 900),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpWidget(
          MaterialApp(
            theme: leadTheme(),
            home: Scaffold(
              body: NativeAttachmentButton(
                enabled: true,
                recipient: 'Café Aurora',
                organization: 'Organização QA',
                picker: () async => draft,
                onConfirm: (d) async {
                  sends++;
                  expect(d.caption, 'Legenda de QA');
                  return true;
                },
              ),
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('inbox-attachment')));
        await tester.pumpAndSettle();
        expect(find.text('Revisar anexo'), findsOneWidget);
        expect(find.text('Café Aurora'), findsOneWidget);
        expect(find.text('recibo.pdf'), findsOneWidget);
        expect(sends, 0);
        await tester.tap(find.text('Cancelar'));
        await tester.pumpAndSettle();
        expect(sends, 0);
        expect(tester.takeException(), isNull);
      }
      await tester.tap(find.byKey(const Key('inbox-attachment')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Legenda de QA');
      await tester.tap(find.byKey(const Key('confirm-inbox-attachment')));
      await tester.pumpAndSettle();
      expect(sends, 1);
    },
  );
  testWidgets(
    'media tile never fetches public legacy URL or opens attachment until selected',
    (tester) async {
      final media = MediaFixture(fixture.Backend(), fixture.Markers());
      var saves = 0;
      final message = InboxMessage({
        'id': 'media-1',
        'message_type': 'document',
        'media_filename': 'recibo.pdf',
        'body': '[media:document] https://example.invalid/private.pdf\nRecibo',
      });
      expect(nativeMediaCaption(message), 'Recibo');
      await tester.pumpWidget(
        MaterialApp(
          theme: leadTheme(),
          home: Scaffold(
            body: NativeMediaTile(
              session: fixture.session,
              brand: 'brand-a',
              conversationId: 't1',
              message: message,
              backend: media,
              save: (f) async {
                saves++;
                expect(f.bytes, pdf);
                expect(f.legacy, true);
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(media.files, 0);
      await tester.tap(find.text('Ver anexo'));
      await tester.pumpAndSettle();
      expect(media.files, 1);
      expect(find.text('Anexo da conversa'), findsOneWidget);
      expect(
        find.text('Arquivo histórico do armazenamento legado.'),
        findsOneWidget,
      );
      expect(saves, 0);
      await tester.tap(find.text('Salvar arquivo'));
      await tester.pumpAndSettle();
      expect(saves, 1);
      await tester.tap(find.text('Fechar'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
