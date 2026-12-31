import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/affiliate_portal/api.dart';
import 'package:leadcapture_flutter/src/affiliate_portal_growth/page.dart';

class GrowthFake implements AffiliatePortalApi {
  final receipts = <Map<String, dynamic>>[];
  final writes = <String>[];
  bool lost = false;
  @override
  Future<dynamic> get(String path, {Map<String, String>? query}) async {
    if (path == '/native-drafts') {
      return {
        'drafts': receipts.where((r) => r['kind'] == query?['kind']).toList(),
      };
    }
    if (path.endsWith('/marketplace')) {
      return {
        'actual_application_allowed': false,
        'opportunities': [
          {
            'id': 'p1',
            'slug': 'aurora',
            'name': 'Aurora Criativa',
            'description':
                'Programa de indicação de soluções digitais para pequenos negócios.',
            'commission_mode': 'percentage',
            'commission_value': 12,
            'payment_days': 15,
            'min_withdrawal': 50,
            'offers': [
              {
                'id': 'o1',
                'title': 'Plataforma Aurora',
                'description': 'Licença mensal',
                'offer_type': 'product',
              },
            ],
            'participation_status': 'not_applied',
            'can_apply': true,
            'can_continue': false,
            'requires_review': true,
          },
          {
            'id': 'p2',
            'name': 'Horizonte Pro',
            'description': 'Aprenda, indique e acompanhe suas conversões.',
            'commission_mode': 'fixed',
            'commission_value': 45,
            'payment_days': 30,
            'min_withdrawal': 100,
            'offers': [],
            'participation_status': 'onboarding',
            'can_apply': false,
            'can_continue': true,
            'enrollment_id': 'en2',
            'requires_review': true,
          },
          {
            'id': 'p3',
            'name': 'Essência Comercial',
            'description': 'Parceria para vendas consultivas.',
            'commission_mode': 'percentage',
            'commission_value': 18,
            'offers': [],
            'participation_status': 'active',
            'can_continue': true,
            'enrollment_id': 'en3',
          },
        ],
      };
    }
    if (path.endsWith('/learning')) {
      return {
        'modules': [
          {
            'id': 'm1',
            'title': 'O que é o programa',
            'module_type': 'programa',
            'is_required': true,
            'content_text': 'Conheça a proposta e os indicadores do programa.',
          },
          {
            'id': 'm2',
            'title': 'Como funciona',
            'module_type': 'como_funciona',
            'is_required': true,
            'content_text':
                'Compartilhe seu link de indicação com responsabilidade.',
          },
          {
            'id': 'm3',
            'title': 'Técnicas de divulgação',
            'module_type': 'vendas',
            'is_required': false,
            'content_text': 'Use materiais publicados pela marca.',
            'media_declared': true,
          },
        ],
        'training': {
          'terms_text': 'Respeite o consentimento e a identidade da marca.',
          'training_text': 'Mantenha seu material atualizado.',
          'commission_rules': 'Apenas resultados confirmados.',
          'commission_mode': 'percentage',
          'commission_value': 12,
          'payment_days': 15,
          'min_withdrawal': 50,
        },
      };
    }
    if (path.endsWith('/ranking')) {
      return {
        'period': query?['period'],
        'snapshot_written': false,
        'timezone': 'America/Fortaleza',
        'me': {
          'rank': 2,
          'of': 26,
          'score': 4320,
          'sales_gmv': 2700,
          'sales_count': 12,
          'clicks': 135,
        },
        'items': [
          {
            'rank': 1,
            'display_name': 'Parceira Gi',
            'score': 4800,
            'is_you': false,
          },
          {'rank': 2, 'display_name': 'Você', 'score': 4320, 'is_you': true},
          {
            'rank': 3,
            'display_name': 'Parceiro Lu',
            'score': 3950,
            'is_you': false,
          },
          {
            'rank': 4,
            'display_name': 'Parceira Dani',
            'score': 3100,
            'is_you': false,
          },
        ],
        'metrics_legend': 'GMV e indicadores do período; não representa saldo.',
      };
    }
    if (path.endsWith('/challenges')) {
      return {
        'actual_acceptance_allowed': false,
        'challenges': [
          {
            'id': 'c1',
            'title': 'Impulso do mês',
            'prize_label': 'Kit de materiais premium',
            'description': 'Compartilhe o programa com novos clientes.',
            'rules_text': 'Vendas confirmadas até o fim do período.',
            'prize_description': 'Kit único por participante.',
            'metric': 'sales_count',
            'target_value': 10,
            'status': 'active',
            'enrollment_status': 'none',
            'progress_pct': null,
            'can_prepare': true,
            'requires_acceptance': true,
            'eligible': true,
            'starts_at': '2026-12-01',
            'ends_at': '2027-01-31',
          },
          {
            'id': 'c2',
            'title': 'Meta de crescimento',
            'prize_label': 'Bônus de reconhecimento',
            'description': 'Acompanhe sua evolução.',
            'rules_text': 'Regulamento publicado.',
            'metric': 'sales_gmv',
            'target_value': 5000,
            'status': 'active',
            'enrollment_status': 'accepted',
            'progress_pct': 66,
            'progress_value': 3300,
            'can_prepare': false,
            'progress_updated_at': '2026-12-31',
            'eligible': true,
          },
        ],
      };
    }
    if (path.contains('/onboarding/')) {
      return {
        'enrollment': {
          'id': 'en2',
          'program_id': 'p2',
          'program_name': 'Horizonte Pro',
          'status': 'onboarding',
          'commission_mode': 'percentage',
          'commission_value': 12,
          'terms_text': 'Leia os termos e preserve a identidade da marca.',
          'policies_text': 'Não envie mensagens sem autorização.',
          'orientation_text': 'Conheça o catálogo.',
        },
        'resources_unlocked': false,
        'actual_completion_allowed': false,
        'draft_allowed': true,
        'steps': [
          {
            'id': 's1',
            'title': 'Termos de participação',
            'description': 'Leia as condições do programa.',
            'step_type': 'terms_accept',
            'is_required': true,
            'status': 'pending',
            'locked': false,
            'trainings': [],
          },
          {
            'id': 's2',
            'title': 'Treinamento',
            'description': 'Conheça os produtos.',
            'step_type': 'training',
            'is_required': true,
            'status': 'pending',
            'locked': true,
            'trainings': [
              {
                'id': 't1',
                'title': 'Aula inicial',
                'description': 'Primeiros passos',
                'content_text': 'Material da aula.',
                'status': 'pending',
                'is_required': true,
              },
            ],
          },
          {
            'id': 's3',
            'title': 'Recursos exclusivos',
            'step_type': 'resource_unlock',
            'status': 'pending',
            'locked': true,
            'is_required': true,
            'trainings': [],
          },
        ],
      };
    }
    throw StateError(path);
  }

  @override
  Future<Map<String, dynamic>> saveDraft(
    String kind,
    Map<String, dynamic> payload, {
    required String operationId,
    String? revision,
  }) async {
    writes.add(operationId);
    final old = receipts
        .where((x) => x['operation_id'] == operationId)
        .firstOrNull;
    final receipt =
        old ??
        {
          'id': 'draft1',
          'kind': kind,
          'payload': payload,
          'revision': 'r1',
          'operation_id': operationId,
          'updated_at': '2026-12-31',
        };
    if (old == null) receipts.add(receipt);
    if (lost) {
      lost = false;
      throw StateError('lost response');
    }
    return {'draft': receipt};
  }
}

final boundary = GlobalKey();
Widget app(GrowthFake api, String route, {String? focus, String? detail}) =>
    MaterialApp(
      theme: ThemeData(
        colorSchemeSeed: const Color(0xff146c53),
        fontFamily: 'Inter',
        useMaterial3: true,
      ),
      home: Scaffold(
        body: RepaintBoundary(
          key: boundary,
          child: AffiliateGrowthPage(
            api: api,
            route: route,
            navigate: (_) {},
            focus: focus,
            detail: detail,
          ),
        ),
      ),
    );
Future<void> snap(WidgetTester t, String name) async {
  final dir = Platform.environment['LC_GROWTH_CAPTURE_DIR'];
  if (dir == null) return;
  await t.runAsync(() async {
    final box =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final im = await box.toImage(pixelRatio: 1.5);
    final bytes = await im.toByteData(format: ui.ImageByteFormat.png);
    Directory(dir).createSync(recursive: true);
    await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    im.dispose();
  });
}

Future<void> tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final path = Platform.environment['LC_MATERIAL_ICONS'];
    if (path != null) {
      await (FontLoader('MaterialIcons')..addFont(
            Future.value(ByteData.sublistView(File(path).readAsBytesSync())),
          ))
          .load();
    }
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
  });
  for (final width in [390.0, 820.0, 1440.0]) {
    testWidgets('growth pages responsive $width', (t) async {
      t.view.physicalSize = Size(
        width,
        width == 390
            ? 844
            : width == 820
            ? 1180
            : 1000,
      );
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = GrowthFake();
      for (final page in <(String, String?, String?, String)>[
        ('mercado', null, null, 'mercado'),
        ('aprendizado', null, null, 'aprendizado'),
        ('ranking', null, null, 'ranking'),
        ('ranking', 'awards', null, 'premiacoes'),
        ('onboarding', null, 'en2', 'onboarding'),
        ('onboarding', null, null, 'primeiro-acesso'),
      ]) {
        await t.pumpWidget(app(api, page.$1, focus: page.$2, detail: page.$3));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: page.$4);
        await snap(t, 'growth-${width.toInt()}-${page.$4}');
      }
      expect(api.writes, isEmpty);
    });
  }
  testWidgets('program proposal explicit and retry same operation', (t) async {
    t.view.physicalSize = const Size(820, 1180);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final api = GrowthFake()..lost = true;
    await t.pumpWidget(app(api, 'mercado', focus: 'p1'));
    await t.pumpAndSettle();
    await tap(t, find.text('Preparar'));
    await tap(t, find.text('Salvar proposta'));
    expect(api.writes.length, 1);
    await tap(t, find.text('Recuperar proposta'));
    expect(api.writes.length, 2);
    expect(api.writes.first, api.writes.last);
    expect(api.receipts.single['payload'], {'program_id': 'p1'});
  });
}
