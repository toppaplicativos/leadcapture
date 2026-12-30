import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/instagram/api.dart';
import 'package:leadcapture_flutter/src/instagram/composer_api.dart';
import 'package:leadcapture_flutter/src/instagram/performance.dart';
import 'package:leadcapture_flutter/src/instagram/inbox.dart';
import 'package:leadcapture_flutter/src/instagram/assistant_panel.dart';
import 'package:leadcapture_flutter/src/instagram/video.dart';
import 'package:leadcapture_flutter/src/instagram/publish_lab.dart';
import 'package:leadcapture_flutter/src/instagram/connection.dart';
import 'package:leadcapture_flutter/src/gallery/api.dart';
import 'package:leadcapture_flutter/src/instagram/page.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';
import 'package:leadcapture_flutter/src/workspace/desktop_navigation.dart';

const session = Session('fixture', {'name': 'Equipe Aurora'});

class StudioWorkspaceFake implements WorkspaceBackend {
  String activeBrand = 'aurora';
  @override
  Future<BrandSet> brands(Session s) async => BrandSet(const [
    BrandChoice('aurora', 'Aurora Studio'),
    BrandChoice('brisa', 'Brisa Studio'),
  ], activeBrand);
  @override
  Future<void> activateBrand(Session s, String brand) async {
    activeBrand = brand;
  }

  @override
  Future<WorkspaceAccess> access(Session s, String brand) async =>
      const WorkspaceAccess(
        brandActive: true,
        maintenance: false,
        agentEnabled: true,
        modules: {
          'instagram': true,
          'catalog': true,
          'whatsapp': true,
          'prospect_radar': true,
          'affiliates': true,
          'campaigns': true,
          'automations': true,
          'flow_builder': true,
        },
      );
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class StudioFake implements InstagramStudioBackend {
  Completer<StudioSnapshot>? delayed;
  @override
  Future<StudioSnapshot> load(Session s, String brand) async {
    if (brand == 'aurora' && delayed != null) return delayed!.future;
    return fixture(brand);
  }
}

StudioSnapshot fixture(String brand) => brand == 'brisa'
    ? const StudioSnapshot(
        brandId: 'brisa',
        connection: 'disconnected',
        handle: '',
        name: 'Brisa Studio',
        posts: [],
      )
    : StudioSnapshot(
        brandId: 'aurora',
        connection: 'registered',
        handle: 'aurorastudio',
        name: 'Aurora Studio',
        followers: 12480,
        media: 86,
        reach: 38240,
        impressions: 60230,
        metricAt: DateTime(2027, 1, 3),
        posts: [
          StudioPost(
            id: 'p1',
            caption: 'Conheça a nova coleção Aurora',
            type: 'CAROUSEL',
            status: 'scheduled',
            date: DateTime(2027, 1, 4, 18),
          ),
          StudioPost(
            id: 'p2',
            caption: 'Bastidores: rotina criativa no Studio',
            type: 'REELS',
            status: 'scheduled',
            date: DateTime(2027, 1, 6, 12),
          ),
          StudioPost(
            id: 'p3',
            caption: 'Dicas para cuidar dos seus produtos',
            type: 'IMAGE',
            status: 'draft',
          ),
          StudioPost(
            id: 'p4',
            caption: 'Um ano de novas histórias',
            type: 'STORY',
            status: 'published',
            date: DateTime(2027, 1, 2, 10),
            likes: 124,
            comments: 8,
          ),
        ],
      );

class MenuMemory implements DesktopMenuStore {
  @override
  Future<String?> read() async => 'icons';
  @override
  Future<void> write(String mode) async {}
}

final captureKey = GlobalKey();
Widget app(
  StudioWorkspaceFake workspace,
  StudioFake api, {
  InstagramComposerBackend? composer,
  GalleryBackend? gallery,
  InstagramPerformanceBackend? performance,
  InstagramInboxBackend? inbox,
  InstagramAssistantBackend? assistant,
  InstagramVideoBackend? videos,
  StudioVideoPicker? videoPicker,
  InstagramPublishLabBackend? publishLab,
  InstagramConnectBackend? connect,
  InstagramBrowserLauncher? browser,
}) => DesktopMenuHost(
  store: MenuMemory(),
  child: RepaintBoundary(
    key: captureKey,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: leadTheme(),
      home: InstagramStudioPage(
        session: session,
        workspace: workspace,
        api: api,
        onLogout: () async {},
        qa: true,
        composerBackend: composer,
        galleryBackend: gallery,
        performanceBackend: performance,
        inboxBackend: inbox,
        assistantBackend: assistant,
        videoBackend: videos,
        videoPicker: videoPicker,
        publishLabBackend: publishLab,
        connectBackend: connect,
        browserLauncher: browser,
      ),
    ),
  ),
);
Future<void> settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
  await t.pumpAndSettle();
}

Future<void> tap(WidgetTester t, Finder f) async {
  await Scrollable.ensureVisible(t.element(f), alignment: .5);
  await t.pumpAndSettle();
  await t.tap(f);
  await settle(t);
}

Future<void> capture(WidgetTester t, String name) async {
  final dir = Platform.environment['LC_IG_CAPTURE_DIR'];
  if (dir == null) return;
  // Let real image decoding complete before capturing the visual board.
  await t.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 180));
  });
  await t.pumpAndSettle();
  await t.runAsync(() async {
    final boundary =
        captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.5);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(dir).create(recursive: true);
    await File('$dir/$name.png').writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

final sampleIds = [
  'private:${List.filled(40, 'a').join()}',
  'private:${List.filled(40, 'b').join()}',
];

class ComposerFake
    implements InstagramComposerBackend, InstagramTemplateBackend {
  final Map<String, InstagramDraft> receipts = {}, saved = {};
  bool lose = true;
  @override
  Future<List<InstagramDraft>> drafts(Session s, String b) async =>
      saved.values.toList();
  @override
  Future<InstagramDraft> saveDraft(
    Session s,
    String b,
    ComposerMap payload,
  ) async {
    final op = payload['operation_id'] as String;
    if (receipts.containsKey(op)) return receipts[op]!;
    final data = Map<String, dynamic>.from(payload['draft'] as Map),
        draft = InstagramDraft.from({
          ...data,
          'id': payload['id'] ?? '12345678-1234-1234-1234-123456789abc',
          'revision': (payload['revision'] as int) + 1,
          'zone': 'America/Fortaleza',
          'proposed_utc': data['proposed_wall'] == null
              ? null
              : DateTime.parse(
                  '${data['proposed_wall']}Z',
                ).add(const Duration(hours: 3)).toIso8601String(),
        });
    saved[draft.id] = draft;
    receipts[op] = draft;
    if (lose) {
      lose = false;
      throw Exception('fixture response lost');
    }
    return draft;
  }

  final List<CaptionTemplate> custom = [];
  @override
  Future<List<CaptionTemplate>> templates(Session s, String b) async =>
      List.of(custom);
  @override
  Future<CaptionTemplate> saveTemplate(
    Session s,
    String b,
    ComposerMap data,
  ) async {
    final t = CaptionTemplate(
      '12345678-1234-1234-1234-123456789abc',
      data['label'] as String,
      data['body'] as String,
      custom: true,
    );
    custom.add(t);
    return t;
  }

  @override
  Future<void> deleteTemplate(Session s, String b, CaptionTemplate t) async {
    custom.removeWhere((v) => v.id == t.id);
  }
}

class ComposerGalleryFake implements GalleryBackend {
  @override
  Future<GalleryList> list(
    Session s,
    String b,
    Map<String, dynamic> filter,
  ) async => GalleryList({
    'items': [
      for (var i = 0; i < sampleIds.length; i++)
        {
          'id': sampleIds[i],
          'name': i == 0 ? 'Mesa criativa' : 'Rede Aurora',
          'folder': 'posts',
          'kind': 'image',
          'source': 'private',
          'tags': <String>[],
          'preview': true,
          'editable': true,
          'archived': false,
          'revision': 1,
          'size': 150000,
          'width': 1200,
          'height': 800,
          'created_at': null,
        },
    ],
    'folders': [
      {
        'slug': 'all',
        'name': 'Todos',
        'count': 2,
        'private_destination': false,
      },
    ],
    'tags': <String>[],
    'source_states': {
      'media': 'unavailable',
      'creative': 'unavailable',
      'catalog': 'unavailable',
      'private': 'available',
    },
    'more': false,
    'matched': 2,
    'limited': false,
    'mutation_enabled': true,
    'private_only_upload': true,
  });
  @override
  Future<Uint8List> preview(
    Session s,
    String b,
    GalleryItem i, {
    bool full = false,
  }) async => (await rootBundle.load(
    i.id == sampleIds[0]
        ? 'assets/commerce-desk.jpg'
        : 'assets/affiliate-network.jpg',
  )).buffer.asUint8List();
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class PerformanceFake implements InstagramPerformanceBackend {
  @override
  Future<InstagramPerformanceData> load(Session s, String b, int days) async =>
      InstagramPerformanceData.from(
        {
          'success': true,
          'brand_id': b,
          'days': days,
          'source': 'recorded',
          'metrics_available': true,
          'posts_available': true,
          'published_count': days == 7 ? 2 : 5,
          'metrics': [
            for (var i = 0; i < (days == 7 ? 5 : 12); i++)
              {
                'day': '2027-01-${(i + 1).toString().padLeft(2, '0')}',
                'followers': 12400 + i * 12,
                'media': 80 + i,
                'impressions': 2200 + i * 90,
                'reach': 1800 + i * 55,
                'profile_views': 300 + i * 5,
                'accounts_engaged': i == 11 ? null : 210 + i * 3,
              },
          ],
          'ranking': [
            {
              'id': 'pa',
              'caption': 'Coleção Aurora',
              'type': 'CAROUSEL',
              'likes': 248,
              'comments': 31,
              'saved': 20,
              'reach': 4500,
              'impressions': 5800,
            },
            {
              'id': 'pb',
              'caption': 'Bastidores do Studio',
              'type': 'IMAGE',
              'likes': 132,
              'comments': 12,
              'saved': 9,
              'reach': 2100,
              'impressions': 3000,
            },
          ],
        },
        b,
        days,
      );
}

class InboxFake implements InstagramInboxBackend {
  final a = List.filled(64, 'a').join(), b = List.filled(64, 'b').join();
  String body = '';
  int revision = 0;
  bool lose = true;
  final receipts = <String, ComposerMap>{};
  @override
  Future<InboxListing> list(Session s, String brand) async =>
      InboxListing.from({
        'source': 'recorded',
        'limited': false,
        'threads': [
          {
            'id': a,
            'label': 'Contato 1234',
            'last': 'Gostaria de saber mais sobre a coleção.',
            'date': '2027-01-02T18:00:00Z',
            'count': 4,
            'has_draft': body.isNotEmpty,
          },
          {
            'id': b,
            'label': 'Contato 4321',
            'last': 'Obrigada pelo atendimento!',
            'date': '2027-01-02T16:00:00Z',
            'count': 1,
            'has_draft': false,
          },
        ],
      });
  @override
  Future<InboxConversation> thread(Session s, String brand, String id) async =>
      InboxConversation.from({
        'id': id,
        'label': id == a ? 'Contato 1234' : 'Contato 4321',
        'limited': false,
        'messages': [
          if (id == a) ...[
            {
              'id': 'm1',
              'direction': 'incoming',
              'text': 'Oi! Vi a nova coleção da Aurora.',
              'date': '2027-01-02T15:30:00Z',
            },
            {
              'id': 'm2',
              'direction': 'outgoing',
              'text': 'Olá! Que bom ter você aqui.',
              'date': '2027-01-02T15:40:00Z',
            },
            {
              'id': 'm3',
              'direction': 'incoming',
              'text': 'Gostaria de saber mais sobre a coleção.',
              'date': '2027-01-02T18:00:00Z',
            },
            {
              'id': 'm-share',
              'direction': 'incoming',
              'text': 'Publicação compartilhada',
              'date': '2027-01-02T18:01:00Z',
            },
          ] else
            {
              'id': 'm4',
              'direction': 'incoming',
              'text': 'Obrigada pelo atendimento!',
              'date': '2027-01-02T16:00:00Z',
            },
        ],
        'reply': {
          'revision': id == a ? revision : 0,
          'body': id == a ? body : '',
        },
      }, id);
  @override
  Future<ComposerMap> save(Session s, String brand, ComposerMap p) async {
    final op = p['operation_id'] as String;
    if (receipts.containsKey(op)) return receipts[op]!;
    body = p['body'] as String;
    revision++;
    final r = {'revision': revision, 'body': body};
    receipts[op] = r;
    if (lose) {
      lose = false;
      throw Exception('mock lost response');
    }
    return r;
  }
}

class AssistantFake implements InstagramAssistantBackend {
  int revision = 0;
  ComposerMap? saved;
  final receipts = <String, ComposerMap>{};
  final proposal = <String, dynamic>{
    'persona': 'Atendimento e vendas consultivas da Aurora',
    'tone': 'Acolhedor e direto',
    'guidelines': 'Não inventar preços. Respeitar os limites de atendimento.',
    'max_chars': 500,
    'faq': [
      {'q': 'Qual o horário?', 'a': 'Atendemos das 9 às 18.'},
    ],
    'rules': ['Consultar disponibilidade antes de confirmar.'],
    'automations': [
      for (final slug in [
        'weekly-performance-report',
        'profile-health-23h',
        'auto-reply-comments-4h',
        'mention-monitor-3h',
        'ig-webhook-dm-reply',
        'ig-webhook-comment-keyword',
        'ig-webhook-mention-thanks',
      ])
        {
          'slug': slug,
          'planned': slug == 'ig-webhook-comment-keyword',
          'keyword': slug == 'ig-webhook-comment-keyword' ? 'quero' : '',
          'response': slug == 'ig-webhook-comment-keyword'
              ? 'Posso ajudar!'
              : '',
          'limit': 10,
        },
    ],
  };
  @override
  Future<ComposerMap> load(Session s, String b) async => {
    'revision': revision,
    'proposal': saved ?? proposal,
    'legacy': {
      'settings_recorded': true,
      'dm': false,
      'comments': false,
      'notify_whatsapp': false,
      'states': [
        {
          'slug': 'ig-webhook-dm-reply',
          'status': 'paused',
          'frequency': 'event',
          'runs': 2,
          'successes': 1,
        },
      ],
    },
    'live_enabled': false,
  };
  @override
  Future<ComposerMap> save(Session s, String b, ComposerMap data) async {
    final op = data['operation_id'] as String;
    if (receipts.containsKey(op)) return receipts[op]!;
    revision++;
    saved = Map<String, dynamic>.from(data['proposal'] as Map);
    return receipts[op] = {
      'revision': revision,
      'proposal': saved,
      'operation_id': op,
      'live_enabled': false,
    };
  }

  @override
  Future<ComposerMap> simulate(Session s, String b, ComposerMap data) async {
    final e = data['event'] as Map;
    if (e['kind'] == 'faq')
      return {
        'reason': 'approved_faq_exact',
        'response': 'Atendemos das 9 às 18.',
        'external_actions': 0,
        'mode': 'synthetic',
      };
    return {
      'reason': e['consent'] == true ? 'matched_proposal' : 'consent_missing',
      'response': e['consent'] == true ? 'Posso ajudar!' : null,
      'external_actions': 0,
      'mode': 'synthetic',
    };
  }
}

class VideoFake implements InstagramVideoBackend {
  final id = 'video:${List.filled(40, 'd').join()}';
  StudioVideo? asset;
  String? operation;
  @override
  Future<List<StudioVideo>> list(Session s, String b) async =>
      asset == null ? [] : [asset!];
  @override
  Future<StudioVideo> upload(
    Session s,
    String b,
    String kind,
    StudioVideoPick f,
    String op,
  ) async {
    if (asset != null && operation == op) return asset!;
    operation = op;
    asset = StudioVideo.from({
      'id': id,
      'name': f.name,
      'kind': kind,
      'status': 'ready',
      'size': f.bytes.length,
      'width': 320,
      'height': 568,
      'duration_ms': 4000,
    });
    return asset!;
  }

  @override
  Future<StudioVideo> finalize(Session s, String b, String id) async => asset!;
  @override
  Future<Uint8List> poster(Session s, String b, String id) async =>
      File('test/fixtures/instagram_qa.webp').readAsBytesSync();
  @override
  Future<Uri> preview(Session s, String b, String id) async =>
      Uri.parse('https://example.invalid/private-qa.mp4');
}

class VideoPickerFake implements StudioVideoPicker {
  @override
  Future<StudioVideoPick?> pick() async => StudioVideoPick(
    'Reel Aurora.mp4',
    File('test/fixtures/instagram_qa.mp4').readAsBytesSync(),
  );
}

class PublishFake implements InstagramPublishLabBackend {
  PublishLabJob? job;
  @override
  Future<List<PublishLabJob>> list(Session s, String b) async =>
      job == null ? [] : [job!];
  @override
  Future<PublishLabJob> prepare(Session s, String b, InstagramDraft d) async {
    job ??= PublishLabJob.from({
      'id': List.filled(40, 'e').join(),
      'draft_id': d.id,
      'draft_revision': d.revision,
      'caption': d.caption,
      'status': 'queued',
      'attempts': 0,
      'receipt': null,
      'mode': 'synthetic',
      'external_actions': 0,
    });
    return job!;
  }

  @override
  Future<PublishLabJob> run(
    Session s,
    String b,
    String id,
    String scenario,
  ) async {
    final j = job!;
    job = PublishLabJob.from({
      'id': j.id,
      'draft_id': j.draftId,
      'draft_revision': j.revision,
      'caption': j.caption,
      'status': scenario == 'lost_ack' ? 'accepted' : 'confirmed',
      'attempts': 1,
      'receipt': scenario == 'lost_ack' ? null : 'qa-receipt-fixture',
      'mode': 'synthetic',
      'external_actions': 0,
    });
    return job!;
  }
}

class ConnectFake implements InstagramConnectBackend {
  int requests = 0;
  @override
  Future<Uri> launch(Session s, String brand) async {
    requests++;
    return Uri.parse(
      'https://qa.example.invalid/api/meta/oauth/launch#${List.filled(64, 'a').join()}',
    );
  }
}

void main() {
  test(
    'connection client rejects foreign browser handoff and never forwards app token in URL',
    () async {
      final ticket = List.filled(64, 'a').join();
      var calls = 0;
      final good = HttpInstagramConnectBackend(
        origin: 'https://qa.example.invalid',
        client: MockClient((req) async {
          calls++;
          expect(req.method, 'POST');
          expect(req.url.path, '/api/meta/oauth/launch/prepare');
          expect(req.headers['authorization'], 'Bearer fixture');
          return http.Response(
            jsonEncode({
              'success': true,
              'brand_id': 'aurora',
              'expires_in': 120,
              'launch_url':
                  'https://qa.example.invalid/api/meta/oauth/launch#$ticket',
            }),
            200,
          );
        }),
      );
      final u = await good.launch(session, 'aurora');
      expect(u.query, '');
      expect(u.fragment, ticket);
      expect(calls, 1);
      final invalid = HttpInstagramConnectBackend(
        origin: 'https://qa.example.invalid',
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'success': true,
              'brand_id': 'aurora',
              'expires_in': 120,
              'launch_url':
                  'https://other.example.invalid/api/meta/oauth/launch#$ticket',
            }),
            200,
          ),
        ),
      );
      await expectLater(
        invalid.launch(session, 'aurora'),
        throwsA(isA<ApiFailure>()),
      );
    },
  );

  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
    final icons = Platform.environment['LC_MATERIAL_ICONS'];
    if (icons != null) {
      final bytes = await File(icons).readAsBytes();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('Studio layouts and local draft workflow ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = StudioFake();
      await t.pumpWidget(app(StudioWorkspaceFake(), api));
      await settle(t);
      expect(find.text('Aurora Studio'), findsWidgets);
      expect(find.text('@aurorastudio'), findsOneWidget);
      // All four destinations stay visible, outside the scrolling content.
      final navigation = find.byKey(const Key('ig-navigation'));
      final navRect = t.getRect(navigation);
      final bodyRect = t.getRect(find.byKey(const ValueKey('ig-body-0')));
      if (size.width < 600) {
        expect(navRect.top, greaterThanOrEqualTo(bodyRect.bottom));
        expect(navRect.bottom, closeTo(size.height, 1));
      } else {
        expect(navRect.bottom, lessThanOrEqualTo(bodyRect.top));
      }
      for (var i = 0; i < 4; i++) {
        expect(find.byKey(ValueKey('ig-tab-$i')).hitTestable(), findsOneWidget);
      }
      await capture(t, '${size.width.toInt()}-01-visao-geral');
      await tap(t, find.byKey(const ValueKey('ig-tab-1')));
      await t.ensureVisible(find.byKey(const Key('ig-caption')));
      await t.enterText(
        find.byKey(const Key('ig-caption')),
        'Um novo olhar para a sua rotina. Descubra a coleção Aurora e escolha seus favoritos.',
      );
      await settle(t);
      await capture(t, '${size.width.toInt()}-02-criacao');
      if (size.width == 390) {
        await t.scrollUntilVisible(
          find.text('Prévia do post'),
          240,
          scrollable: find.byType(Scrollable).last,
        );
        await settle(t);
        await capture(t, '390-02b-previa');
      }
      await tap(t, find.text('Guardar rascunho'));
      expect(find.text('Publicações'), findsWidgets);
      expect(
        find.text(
          'Um novo olhar para a sua rotina. Descubra a coleção Aurora e escolha seus favoritos.',
        ),
        findsOneWidget,
      );
      await capture(t, '${size.width.toInt()}-03-publicacoes');
      await tap(t, find.byKey(const ValueKey('ig-tab-3')));
      expect(find.text('Calendário editorial'), findsOneWidget);
      await capture(t, '${size.width.toInt()}-04-calendario');
      expect(t.takeException(), isNull);
    });
  }
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('Private carousel draft recovery and reopen ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final composer = ComposerFake(), gallery = ComposerGalleryFake();
      await t.pumpWidget(
        app(
          StudioWorkspaceFake(),
          StudioFake(),
          composer: composer,
          gallery: gallery,
        ),
      );
      await settle(t);
      await tap(t, find.byKey(const ValueKey('ig-tab-1')));
      await tap(t, find.text('Carrossel'));
      await tap(t, find.text('Escolher da galeria'));
      await tap(t, find.byKey(ValueKey('ig-gallery-${sampleIds[0]}')));
      await tap(t, find.byKey(ValueKey('ig-gallery-${sampleIds[1]}')));
      await capture(t, '${size.width.toInt()}-05-galeria');
      await tap(t, find.text('Usar seleção'));
      await tap(t, find.byTooltip('Mover depois').first);
      expect(find.text('1. Rede Aurora'), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('ig-caption')));
      await t.enterText(
        find.byKey(const Key('ig-caption')),
        'Coleção Aurora em dois momentos.',
      );
      await settle(t);
      await capture(t, '${size.width.toInt()}-06-carrossel');
      await t.ensureVisible(find.text('Criar publicação'));
      await settle(t);
      await capture(t, '${size.width.toInt()}-06a-ordenacao');
      if (size.width == 390) {
        await t.scrollUntilVisible(
          find.text('Prévia do post'),
          250,
          scrollable: find.byType(Scrollable).last,
        );
        await settle(t);
        await capture(t, '390-06b-previa-carrossel');
      }
      await tap(t, find.text('Guardar rascunho'));
      expect(composer.saved.length, 1);
      await tap(t, find.text('Recuperar recibo'));
      expect(composer.receipts.length, 1);
      expect(find.text('Coleção Aurora em dois momentos.'), findsOneWidget);
      await capture(t, '${size.width.toInt()}-07-fila-duravel');
      await t.pumpWidget(const SizedBox());
      await settle(t);
      await t.pumpWidget(
        app(
          StudioWorkspaceFake(),
          StudioFake(),
          composer: composer,
          gallery: gallery,
        ),
      );
      await settle(t);
      await tap(t, find.byKey(const ValueKey('ig-tab-2')));
      await tap(t, find.text('Coleção Aurora em dois momentos.'));
      expect(find.text('1. Rede Aurora'), findsOneWidget);
      expect(composer.saved.values.single.media, [sampleIds[1], sampleIds[0]]);
      expect(t.takeException(), isNull);
    });
  }
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('Caption models use append save reuse ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final composer = ComposerFake();
      await t.pumpWidget(
        app(
          StudioWorkspaceFake(),
          StudioFake(),
          composer: composer,
          gallery: ComposerGalleryFake(),
        ),
      );
      await settle(t);
      await tap(t, find.byKey(const ValueKey('ig-tab-1')));
      await tap(t, find.text('Modelos de legenda'));
      await capture(t, '${size.width.toInt()}-08-modelos');
      await tap(t, find.text('Usar').first);
      final field = find.byKey(const Key('ig-caption'));
      expect(
        t.widget<TextField>(field).controller!.text,
        startsWith('Oferta especial'),
      );
      await tap(t, find.text('Modelos de legenda'));
      await t.enterText(
        find.widgetWithText(TextField, 'Nome do modelo'),
        'Oferta Aurora',
      );
      await tap(t, find.text('Salvar legenda atual'));
      expect(composer.custom.single.label, 'Oferta Aurora');
      await capture(t, '${size.width.toInt()}-09-modelo-salvo');
      await tap(t, find.text('Anexar').first);
      expect(
        t.widget<TextField>(field).controller!.text,
        contains('Oferta especial'),
      );
      expect(t.takeException(), isNull);
    });
  }
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('Monthly calendar and same Fortaleza proposal ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final composer = ComposerFake()..lose = false;
      await t.pumpWidget(
        app(
          StudioWorkspaceFake(),
          StudioFake(),
          composer: composer,
          gallery: ComposerGalleryFake(),
        ),
      );
      await settle(t);
      await tap(t, find.byKey(const ValueKey('ig-tab-3')));
      await tap(t, find.text('Mês'));
      expect(find.text('Janeiro 2027'), findsOneWidget);
      await capture(t, '${size.width.toInt()}-10-calendario-mensal');
      await tap(t, find.byKey(const ValueKey('ig-month-2027-1-6')));
      expect(
        find.text('Bastidores: rotina criativa no Studio'),
        findsOneWidget,
      );
      await capture(t, '${size.width.toInt()}-11-calendario-dia');
      await tap(t, find.text('Planejar conteúdo'));
      await t.ensureVisible(find.byKey(const Key('ig-caption')));
      await t.enterText(
        find.byKey(const Key('ig-caption')),
        'Proposta editorial Janeiro',
      );
      await settle(t);
      await tap(t, find.text('Planejar'));
      expect(composer.saved.values.single.proposedWall, '2027-01-06T18:00');
      expect(
        composer.saved.values.single.proposedUtc,
        '2027-01-06T21:00:00.000Z',
      );
      await tap(t, find.byKey(const ValueKey('ig-tab-3')));
      expect(find.text('Calendário editorial'), findsOneWidget);
      expect(find.text('Proposta editorial Janeiro'), findsOneWidget);
      await capture(t, '${size.width.toInt()}-12-proposta-no-dia');
      expect(t.takeException(), isNull);
    });
  }
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('Recorded performance periods and ranking ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        app(
          StudioWorkspaceFake(),
          StudioFake(),
          performance: PerformanceFake(),
        ),
      );
      await settle(t);
      await tap(t, find.text('Ver performance detalhada'));
      expect(find.text('Performance'), findsOneWidget);
      await capture(t, '${size.width.toInt()}-13-performance');
      await tap(t, find.text('7 dias'));
      expect(find.text('2'), findsOneWidget);
      await t.ensureVisible(find.text('Ranking de publicações'));
      await settle(t);
      await capture(t, '${size.width.toInt()}-14-performance-ranking');
      await tap(t, find.text('Coleção Aurora'));
      expect(find.text('Curtidas: 248'), findsOneWidget);
      await capture(t, '${size.width.toInt()}-15-performance-detalhe');
      await tap(t, find.text('Fechar'));
      expect(t.takeException(), isNull);
    });
  }
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('Inbox private reply recovery and no send ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final inbox = InboxFake();
      await t.pumpWidget(
        app(StudioWorkspaceFake(), StudioFake(), inbox: inbox),
      );
      await settle(t);
      await tap(t, find.text('Abrir'));
      expect(find.text('Mensagens'), findsOneWidget);
      await capture(t, '${size.width.toInt()}-16-inbox');
      await tap(t, find.byKey(ValueKey('ig-thread-${inbox.a}')));
      expect(find.text('Oi! Vi a nova coleção da Aurora.'), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('ig-reply')));
      await t.enterText(
        find.byKey(const Key('ig-reply')),
        'Posso te mostrar as opções da coleção.',
      );
      await settle(t);
      await capture(t, '${size.width.toInt()}-17-resposta');
      await tap(t, find.text('Salvar resposta'));
      expect(inbox.receipts.length, 1);
      await tap(t, find.text('Recuperar recibo'));
      expect(inbox.receipts.length, 1);
      expect(
        find.text('Resposta salva como rascunho. Nenhuma mensagem enviada.'),
        findsOneWidget,
      );
      expect(
        t
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Enviar (não habilitado)'),
            )
            .onPressed,
        isNull,
      );
      await capture(t, '${size.width.toInt()}-18-resposta-salva');
      expect(t.takeException(), isNull);
    });
  }
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'Instagram assistant proposal and synthetic consent guard ${size.width}',
      (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final assistant = AssistantFake();
        await t.pumpWidget(
          app(StudioWorkspaceFake(), StudioFake(), assistant: assistant),
        );
        await settle(t);
        await tap(t, find.text('Configurar'));
        expect(find.text('Automações e IA'), findsOneWidget);
        await capture(t, '${size.width.toInt()}-19-automacoes');
        await tap(t, find.text('Comentário com palavra-chave'));
        expect(find.text('Incluir na proposta'), findsOneWidget);
        await capture(t, '${size.width.toInt()}-20-regra');
        await tap(t, find.text('Aplicar proposta'));
        await t.ensureVisible(find.byKey(const Key('ig-assistant-sample')));
        await t.enterText(
          find.byKey(const Key('ig-assistant-sample')),
          'quero',
        );
        await settle(t);
        await tap(t, find.text('Simular'));
        expect(
          find.text('Sem consentimento no cenário de teste.'),
          findsOneWidget,
        );
        await tap(t, find.text('Consentimento no teste'));
        await tap(t, find.text('Simular'));
        expect(find.text('Posso ajudar!'), findsOneWidget);
        expect(find.text('0 ações externas'), findsOneWidget);
        await capture(t, '${size.width.toInt()}-21-simulacao');
        await tap(t, find.text('Salvar proposta'));
        expect(assistant.revision, 1);
        await t.ensureVisible(find.text('Assistente IA'));
        await tap(t, find.text('Assistente IA'));
        await capture(t, '${size.width.toInt()}-22-assistente');
        await t.ensureVisible(find.byKey(const Key('ig-assistant-sample')));
        await t.enterText(
          find.byKey(const Key('ig-assistant-sample')),
          'Qual o horário?',
        );
        await settle(t);
        await tap(t, find.text('Simular'));
        expect(find.text('Resposta aprovada encontrada.'), findsOneWidget);
        await capture(t, '${size.width.toInt()}-23-faq-teste');
        expect(t.takeException(), isNull);
      },
    );
  }
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('Private MP4 Reel import and confirmed draft ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final composer = ComposerFake()..lose = false, videos = VideoFake();
      await t.pumpWidget(
        app(
          StudioWorkspaceFake(),
          StudioFake(),
          composer: composer,
          gallery: ComposerGalleryFake(),
          videos: videos,
          videoPicker: VideoPickerFake(),
        ),
      );
      await settle(t);
      await tap(t, find.byKey(const ValueKey('ig-tab-1')));
      await tap(t, find.widgetWithText(ChoiceChip, 'Reel'));
      await tap(t, find.text('Escolher vídeo'));
      await capture(t, '${size.width.toInt()}-24-video-biblioteca');
      await tap(t, find.text('Importar vídeo'));
      expect(find.text('1. Reel Aurora.mp4'), findsOneWidget);
      expect(find.text('4.0 s · 320×568 · MP4'), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('ig-caption')));
      await t.enterText(
        find.byKey(const Key('ig-caption')),
        'Reel Aurora em homologação.',
      );
      await settle(t);
      await Scrollable.ensureVisible(
        t.element(find.text('Criar publicação')),
        alignment: .5,
      );
      await settle(t);
      await capture(t, '${size.width.toInt()}-25-video-compositor');
      if (size.width == 390) {
        await t.scrollUntilVisible(
          find.text('Prévia do post'),
          240,
          scrollable: find.byType(Scrollable).last,
        );
        await settle(t);
      }
      expect(find.byTooltip('Reproduzir prévia privada'), findsOneWidget);
      await capture(t, '${size.width.toInt()}-26-video-previa');
      await tap(t, find.text('Guardar rascunho'));
      expect(composer.saved.values.single.media, [videos.id]);
      expect(composer.saved.values.single.type, 'REELS');
      await capture(t, '${size.width.toInt()}-27-video-salvo');
      expect(t.takeException(), isNull);
    });
  }
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'Publication laboratory recovers single synthetic receipt ${size.width}',
      (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final composer = ComposerFake()..lose = false, lab = PublishFake();
        final saved = InstagramDraft.from({
          'id': '12345678-1234-1234-1234-123456789abc',
          'revision': 1,
          'type': 'CAROUSEL',
          'caption': 'Aurora: coleção editorial',
          'media': sampleIds,
          'alt_text': '',
          'location': '',
          'tags': <String>[],
          'collaborators': <String>[],
          'share_to_feed': true,
          'audio_name': '',
          'proposed_wall': '2027-01-02T18:00',
          'proposed_utc': '2027-01-02T21:00:00.000Z',
          'zone': 'America/Fortaleza',
        });
        composer.saved[saved.id] = saved;
        await t.pumpWidget(
          app(
            StudioWorkspaceFake(),
            StudioFake(),
            composer: composer,
            gallery: ComposerGalleryFake(),
            publishLab: lab,
          ),
        );
        await settle(t);
        await tap(t, find.byKey(const ValueKey('ig-tab-2')));
        await tap(t, find.text('Laboratório de publicação'));
        await tap(t, find.byType(DropdownButtonFormField<String>));
        await tap(t, find.text('Aurora: coleção editorial · rev. 1').last);
        await tap(t, find.text('Preparar fila de teste'));
        await tap(t, find.text('Preparar teste'));
        await capture(t, '${size.width.toInt()}-28-fila-teste');
        await tap(t, find.text('Simular perda de confirmação'));
        expect(find.text('Recuperar mesmo recibo'), findsOneWidget);
        await capture(t, '${size.width.toInt()}-29-aceite-incerto');
        await tap(t, find.text('Recuperar mesmo recibo'));
        expect(find.text('qa-receipt-fixture'), findsOneWidget);
        expect(lab.job!.attempts, 1);
        await capture(t, '${size.width.toInt()}-30-recibo');
        expect(t.takeException(), isNull);
      },
    );
  }
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets(
      'Native Instagram browser handoff explicit consent ${size.width}',
      (t) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final connect = ConnectFake();
        Uri? opened;
        await t.pumpWidget(
          app(
            StudioWorkspaceFake(),
            StudioFake(),
            connect: connect,
            browser: (u) async {
              opened = u;
              return true;
            },
          ),
        );
        await settle(t);
        await tap(t, find.text('Revisar'));
        await capture(t, '${size.width.toInt()}-31-conexao');
        await tap(t, find.text('Cancelar'));
        expect(connect.requests, 0);
        await tap(t, find.text('Revisar'));
        await tap(t, find.text('Abrir autorização'));
        expect(connect.requests, 1);
        expect(opened!.path, '/api/meta/oauth/launch');
        expect(opened!.query, '');
        expect(
          find.text(
            'Autorize no navegador e retorne ao Studio. Depois toque em atualizar.',
          ),
          findsOneWidget,
        );
        await capture(t, '${size.width.toInt()}-32-navegador');
        expect(t.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'late brand A cannot leak its handle/posts into disconnected brand B',
    (t) async {
      final fake = StudioFake()..delayed = Completer<StudioSnapshot>();
      final ws = StudioWorkspaceFake();
      await t.pumpWidget(app(ws, fake));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      await tap(t, find.byKey(const Key('ig-brand-selector')));
      await tap(t, find.text('Brisa Studio').last);
      fake.delayed!.complete(fixture('aurora'));
      await settle(t);
      expect(find.text('@aurorastudio'), findsNothing);
      expect(find.text('Conheça a nova coleção Aurora'), findsNothing);
      expect(find.text('Brisa Studio'), findsWidgets);
      expect(find.text('Não conectado'), findsOneWidget);
    },
  );
}
