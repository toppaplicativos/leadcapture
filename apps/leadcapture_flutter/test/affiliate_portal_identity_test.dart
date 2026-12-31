import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/affiliate_portal/api.dart';
import 'package:leadcapture_flutter/src/affiliate_portal_identity/page.dart';
import 'package:leadcapture_flutter/src/affiliate_portal_identity/models.dart';

class FakeIdentity implements AffiliatePortalApi {
  final reads = <String>[], operations = <String>[];
  Obj? draft;
  bool lose = false;
  static const _time = '2026-12-31T08:10:00Z';
  static final profile = {
    'display_name': 'Luna Almeida · QA',
    'email': 'luna@example.invalid',
    'phone': '5585999990000',
    'document': '•••• 8900',
    'city': 'Fortaleza',
    'region': 'CE',
    'bio': 'Atendimento próximo, com orientação e carinho em cada pedido.',
    'social_instagram': 'luna_qa',
    'social_whatsapp': '5585999991111',
    'avatar_registered': true,
    'status': 'active',
    'brand_name': 'Aurora',
  };
  static final sessions = [
    {
      'id': 'session-a',
      'name': 'Aurora-WA-001',
      'phone': '•••• 1111',
      'status': 'connected',
      'last_connected_at': _time,
    },
    {
      'id': 'session-b',
      'name': 'Aurora-WA-002',
      'phone': '•••• 3333',
      'status': 'disconnected',
      'last_connected_at': _time,
    },
  ];
  static final conv = [
    {
      'id': 'conv-a',
      'contact_name': 'Cliente QA 01',
      'status': 'open',
      'phone': '•••• 2345',
      'last_message': 'Gostaria de conhecer o catálogo!',
      'last_message_at': _time,
      'unread_count': 2,
      'instance_id': 'session-a',
      'instance_name': 'Aurora-WA-001',
    },
    {
      'id': 'conv-b',
      'contact_name': 'Cliente QA 02',
      'last_message': 'Obrigada pelo atendimento.',
      'last_message_at': _time,
      'unread_count': 0,
      'instance_id': 'session-a',
      'instance_name': 'Aurora-WA-001',
    },
    {
      'id': 'conv-c',
      'contact_name': 'Grupo de teste',
      'last_message': 'Material recebido',
      'last_message_at': _time,
      'unread_count': 1,
      'is_group': true,
      'instance_id': 'session-b',
      'instance_name': 'Aurora-WA-002',
    },
  ];
  static final messages = [
    {
      'id': 'm1',
      'from_me': false,
      'type': 'text',
      'text': 'Olá! Gostaria de conhecer o catálogo da Aurora.',
      'timestamp': _time,
      'status': 'received',
    },
    {
      'id': 'm2',
      'from_me': true,
      'type': 'text',
      'text':
          'Olá! Posso te mostrar as opções assim que conferirmos a disponibilidade.',
      'timestamp': _time,
      'status': 'delivered',
    },
    {
      'id': 'm3',
      'from_me': false,
      'type': 'image',
      'text': 'Esta referência seria possível?',
      'timestamp': _time,
      'status': 'received',
    },
  ];
  static final alerts = [
    {
      'id': 'a1',
      'source': 'app',
      'title': 'Nova oportunidade atribuída',
      'body': 'Uma oportunidade de teste chegou à sua fila.',
      'priority': 'high',
      'category': 'leads',
      'is_read': false,
      'created_at': _time,
      'action_required': true,
    },
    {
      'id': 'a2',
      'source': 'distribution',
      'title': 'Atendimento registrado',
      'body': 'Sua atividade de teste foi registrada.',
      'priority': 'normal',
      'category': 'leads',
      'is_read': true,
      'created_at': _time,
    },
  ];
  static List<Obj> get events => [
    {
      'key': 'whatsapp_disconnected',
      'label': 'WhatsApp desconectado',
      'category': 'whatsapp',
      'mandatory': true,
      'priority': 'critical',
      'push_allowed': true,
      'sound_allowed': true,
      'push': true,
      'in_app': true,
      'sound': true,
      'quiet': true,
    },
    {
      'key': 'new_contact',
      'label': 'Novo contato recebido',
      'category': 'leads',
      'mandatory': false,
      'priority': 'high',
      'push_allowed': true,
      'sound_allowed': true,
      'push': true,
      'in_app': true,
      'sound': true,
      'quiet': true,
    },
    {
      'key': 'commission_approved',
      'label': 'Comissão aprovada',
      'category': 'commissions',
      'mandatory': false,
      'priority': 'high',
      'push_allowed': true,
      'sound_allowed': true,
      'push': true,
      'in_app': true,
      'sound': false,
      'quiet': true,
    },
  ];
  @override
  Future<dynamic> get(String path, {Map<String, String>? query}) async {
    reads.add(path);
    const prefix = '/native-identity/';
    if (path == '/native-drafts') {
      return {
        'drafts': draft == null ? [] : [draft],
      };
    }
    if (!path.startsWith(prefix)) throw StateError('Unexpected $path');
    final endpoint = path.substring(prefix.length);
    return {
      'success': true,
      'brand_id': 'qa-brand',
      ...switch (endpoint) {
        'profile' => {'profile': profile},
        'connections' => {
          'registered_number': '•••• 1111',
          'number_registered': true,
          'source': 'database_snapshot',
          'instances': sessions,
        },
        'conversations' => {
          'conversations': conv
              .where(
                (e) =>
                    query?['instance_id'] == null ||
                    e['instance_id'] == query?['instance_id'],
              )
              .toList(),
          'has_more': false,
        },
        'conversations/conv-a' => {
          'conversation': conv.first,
          'messages': messages,
          'has_more': false,
        },
        'conversations/conv-b' => {
          'conversation': conv[1],
          'messages': [],
          'has_more': false,
        },
        'alerts' => {
          'alerts': query?['archived'] == 'true' ? [] : alerts,
          'sources': {'app': true, 'distribution': true},
          'has_more': false,
        },
        'preferences' => {
          'events': events,
          'account_preferences_available': true,
          'catalog_available': true,
          'push_permission': 'not_checked',
        },
        _ => throw StateError('Unexpected $endpoint'),
      },
    };
  }

  @override
  Future<Obj> saveDraft(
    String kind,
    Obj payload, {
    required String operationId,
    String? revision,
  }) async {
    expect(kind, 'identity_preferences');
    expect(payload.keys.toSet(), {'events', 'quiet_hours'});
    expect(payload['events'][0]['push'], true);
    expect(payload['events'][0]['in_app'], true);
    operations.add(operationId);
    draft ??= {
      'id': 'draft-1',
      'kind': kind,
      'operation_id': operationId,
      'revision': 'revision-private-1',
      'payload': payload,
    };
    if (lose) {
      lose = false;
      throw StateError('lost receipt');
    }
    return {'draft': draft};
  }
}

Future<void> settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 250));
  await t.pumpAndSettle();
}

Future<void> reach(WidgetTester t, Finder f) async {
  if (f.evaluate().isEmpty) {
    final list = find.byType(ListView).first;
    await t.scrollUntilVisible(
      f,
      180,
      scrollable: find
          .descendant(of: list, matching: find.byType(Scrollable))
          .first,
      maxScrolls: 35,
    );
  }
  await Scrollable.ensureVisible(t.element(f.first), alignment: .4);
  await t.pumpAndSettle();
}

Future<void> tap(WidgetTester t, Finder f) async {
  await reach(t, f);
  await t.tap(f.first);
  await settle(t);
}

Future<void> capture(WidgetTester t, GlobalKey key, String name) async {
  final path = Platform.environment['LC_ORG_CAPTURE_DIR'];
  if (path == null) return;
  await t.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.5);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(path).create(recursive: true);
    await File('$path/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Widget app(GlobalKey key, FakeIdentity api, String route, {String? detail}) =>
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: leadTheme(),
      home: Scaffold(
        body: SafeArea(
          child: RepaintBoundary(
            key: key,
            child: AffiliateIdentityPage(
              api: api,
              route: route,
              detail: detail,
              navigate: (_) {},
            ),
          ),
        ),
      ),
    );
void main() {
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
  test('local format validation only', () {
    expect(phoneValid('+55 85 99999-0000'), true);
    expect(phoneValid('123'), false);
    expect(passwordError('abc', '12345678', '12345678'), '');
    expect(passwordError('abc', 'abc', 'abc'), isNotEmpty);
    expect(
      passwordError('password1', 'password1', 'password1'),
      contains('diferente'),
    );
  });
  for (final size in [
    const Size(390, 844),
    const Size(820, 1180),
    const Size(1440, 900),
  ]) {
    testWidgets('identity journeys ${size.width}', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final key = GlobalKey(), api = FakeIdentity();
      final label = size.width.toInt();
      Future<void> open(String route, {String? detail}) async {
        await t.pumpWidget(app(key, api, route, detail: detail));
        await settle(t);
      }

      await open('perfil');
      expect(find.text('Minha conta'), findsOneWidget);
      await capture(t, key, 'affiliate-$label-profile');
      await tap(t, find.text('Segurança'));
      await reach(t, find.text('Senha e acesso'));
      await capture(t, key, 'affiliate-$label-security');
      expect(api.operations, isEmpty);
      await open('conexoes');
      expect(find.text('Conexões'), findsOneWidget);
      await capture(t, key, 'affiliate-$label-connections');
      await reach(t, find.text('Sessões WhatsApp'));
      await capture(t, key, 'affiliate-$label-sessions');
      expect(find.textContaining('Aurora-WA-001'), findsWidgets);
      await open('mensagens');
      expect(find.text('Conversas'), findsOneWidget);
      await capture(t, key, 'affiliate-$label-inbox');
      await tap(t, find.text('Não lidas'));
      expect(find.text('Cliente QA 02'), findsNothing);
      await tap(t, find.text('Cliente QA 01'));
      expect(find.textContaining('Esta referência'), findsOneWidget);
      await capture(t, key, 'affiliate-$label-thread');
      final field = find.widgetWithText(
        TextField,
        'Escreva uma resposta para revisar…',
      );
      await t.enterText(field, 'Resposta fictícia');
      await tap(t, find.byTooltip('Conferir resposta local'));
      expect(
        find.textContaining('Prévia local: Resposta fictícia'),
        findsOneWidget,
      );
      await open('notificacoes');
      expect(find.text('Notificações'), findsOneWidget);
      await capture(t, key, 'affiliate-$label-alerts');
      await reach(t, find.text('Nova oportunidade atribuída'));
      await capture(t, key, 'affiliate-$label-alert-detail');
      await tap(t, find.text('Marcar localmente'));
      expect(api.operations, isEmpty);
      await open('notificacoes', detail: 'preferencias');
      expect(find.text('Preferências'), findsWidgets);
      await capture(t, key, 'affiliate-$label-preferences');
      await reach(t, find.text('WhatsApp desconectado'));
      await capture(t, key, 'affiliate-$label-event-settings');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
      await settle(t);
    });
  }
  testWidgets(
    'preference receipt retry recovers identical operation and reopens saved draft',
    (t) async {
      t.view.physicalSize = const Size(1440, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = FakeIdentity()..lose = true;
      final key = GlobalKey();
      await t.pumpWidget(app(key, api, 'notificacoes', detail: 'preferencias'));
      await settle(t);
      final quiet = find.widgetWithText(SwitchListTile, 'Horário silencioso');
      await tap(t, quiet);
      await tap(t, find.byKey(const Key('identity-save-prefs')));
      expect(api.operations.length, 1);
      await tap(t, find.byKey(const Key('identity-save-prefs')));
      expect(api.operations.length, 2);
      expect(api.operations.toSet().length, 1);
      expect(
        find.textContaining('Preferências privadas registradas'),
        findsOneWidget,
      );
      expect(api.draft!['payload']['quiet_hours']['enabled'], true);
      expect(api.draft!['payload']['events'][0]['push'], true);
      await t.pumpWidget(const SizedBox.shrink());
      await settle(t);
      await t.pumpWidget(app(key, api, 'notificacoes', detail: 'preferencias'));
      await settle(t);
      expect(find.text('Proposta privada recuperada.'), findsOneWidget);
    },
  );
}
