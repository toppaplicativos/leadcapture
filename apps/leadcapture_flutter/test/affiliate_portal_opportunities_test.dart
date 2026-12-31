import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/affiliate_portal/api.dart';
import 'package:leadcapture_flutter/src/affiliate_portal_opportunities/page.dart';

class Fake implements AffiliatePortalApi {
  Map<String, dynamic>? receipt;
  int effects = 0;
  bool lost = false;
  @override
  Future<dynamic> get(String path, {Map<String, String>? query}) async {
    if (path == '/native-drafts') {
      return {
        'drafts': receipt == null ? [] : [receipt],
      };
    }
    if (path.startsWith('/native-drafts/receipt/')) return {'draft': receipt};
    final view = query!['view'];
    final r = {
      'id': 'item-1',
      'ref_id': view == 'tasks' ? 'contact-1' : 'item-1',
      'ref_type': view == 'pool' ? 'pool' : 'assignment',
      'label': view == 'pool'
          ? 'Oportunidade A12F3B'
          : view == 'tasks'
          ? 'Tarefa A12F3B'
          : view == 'history'
          ? 'Registro A12F3B'
          : view == 'customers'
          ? 'Cliente A12F3B'
          : 'Contato A12F3B',
      'status': view == 'tasks'
          ? 'pending'
          : view == 'contacts'
          ? 'assigned'
          : 'converted',
      'has_channel': true,
      'has_order': true,
      'source': 'capture',
      'at': '2026-12-30T13:00:00Z',
      'due_at': '2026-12-30T12:00:00Z',
      'task_type': 'follow_up',
      'channel': 'whatsapp',
      'action': 'contacted',
      'contact_exists': true,
    };
    return {
      'view': view,
      'items': [r],
      'focus_item': query['focus'] == r['ref_id'] ? r : null,
      'total': 1,
      'execution_enabled': false,
      'as_of': '2026-12-31T12:00:00Z',
      'pool_enabled': true,
      'sales_summary': view == 'customers'
          ? {
              'recorded_sales': 1,
              'recorded_order_total': '100.00',
              'recorded_commission': '12.00',
            }
          : null,
    };
  }

  @override
  Future<Map<String, dynamic>> saveDraft(
    String kind,
    Map<String, dynamic> payload, {
    required String operationId,
    String? revision,
  }) async {
    effects++;
    receipt = {
      'operation_id': operationId,
      'kind': kind,
      'payload': payload,
      'revision': 'fixture',
    };
    if (lost) throw StateError('network interrupted');
    return {'draft': receipt};
  }
}

final boundary = GlobalKey();
Widget app(
  Fake api,
  String route, {
  String? detail,
  String? focus,
  void Function(String)? navigate,
}) => RepaintBoundary(
  key: boundary,
  child: MaterialApp(
    theme: leadTheme(),
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      body: AffiliateOpportunityPage(
        api: api,
        route: route,
        detail: detail,
        focus: focus,
        navigate: navigate ?? (_) {},
      ),
    ),
  ),
);
Future<void> cap(WidgetTester t, String name) async {
  final dir = Platform.environment['LC_AFF_OPP_CAPTURES'];
  if (dir == null) return;
  await t.runAsync(() async {
    final image =
        await (boundary.currentContext!.findRenderObject()
                as RenderRepaintBoundary)
            .toImage(pixelRatio: 1.4);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(dir).create(recursive: true);
    await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
    final path = Platform.environment['LC_MATERIAL_ICONS'];
    if (path != null) {
      final bytes = await File(path).readAsBytes();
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
    testWidgets('pool tasks history contacts and customers ${size.width}', (
      t,
    ) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = Fake();
      await t.pumpWidget(app(api, 'oportunidades'));
      await t.pumpAndSettle();
      expect(find.text('Oportunidade A12F3B'), findsOneWidget);
      await cap(t, 'affiliate-new-${size.width.toInt()}');
      await tap(t, find.text('Oportunidade A12F3B'));
      await cap(t, 'affiliate-new-detail-${size.width.toInt()}');
      await tap(t, find.text('Preparar revisão'));
      expect(find.text('Revisão privada'), findsOneWidget);
      await cap(t, 'affiliate-review-${size.width.toInt()}');
      await tap(t, find.text('Fechar'));
      await tap(t, find.text('Recebidas'));
      await cap(t, 'affiliate-received-${size.width.toInt()}');
      await tap(t, find.text('Tarefas'));
      expect(find.text('Tarefa A12F3B'), findsOneWidget);
      await cap(t, 'affiliate-tasks-${size.width.toInt()}');
      await tap(t, find.text('Histórico'));
      expect(find.text('Registro A12F3B'), findsOneWidget);
      await cap(t, 'affiliate-history-${size.width.toInt()}');
      await t.pumpWidget(app(api, 'contatos'));
      await t.pumpAndSettle();
      await cap(t, 'affiliate-contacts-${size.width.toInt()}');
      await t.pumpWidget(app(api, 'clientes'));
      await t.pumpAndSettle();
      expect(find.text('Carteira de clientes'), findsOneWidget);
      await cap(t, 'affiliate-customers-${size.width.toInt()}');
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('focus, private draft receipt recovery, no second effect', (
    t,
  ) async {
    t.view.physicalSize = const Size(820, 1180);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final api = Fake()..lost = true;
    String? destination;
    await t.pumpWidget(
      app(
        api,
        'oportunidades',
        detail: 'tarefas',
        focus: 'contact-1',
        navigate: (v) => destination = v,
      ),
    );
    await t.pumpAndSettle();
    expect(
      find.text('Tarefa devida conforme relógio do servidor.'),
      findsOneWidget,
    );
    await tap(t, find.text('Abrir contato'));
    expect(destination, 'contatos?focus=contact-1');
    await tap(t, find.text('Planejar tarefa'));
    await tap(t, find.text('Salvar proposta'));
    expect(api.effects, 1);
    await tap(t, find.text('Recuperar proposta'));
    expect(api.effects, 1);
    expect(find.textContaining('Proposta privada salva.'), findsOneWidget);
    expect(api.receipt!['payload'], {
      'ref_id': 'item-1',
      'ref_type': 'task',
      'decision': 'review',
    });
  });
}
