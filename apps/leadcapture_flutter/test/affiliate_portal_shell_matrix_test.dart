import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:leadcapture_flutter/src/design.dart';
import 'package:leadcapture_flutter/src/affiliate_portal/api.dart';
import 'package:leadcapture_flutter/src/affiliate_portal/entry.dart';
import 'package:leadcapture_flutter/src/affiliate_portal/destination.dart';
import 'affiliate_portal_commerce_test.dart' show FakeCommerce;
import 'affiliate_portal_opportunities_test.dart' as opp;
import 'affiliate_attendance_page_test.dart' show FakeAttendance;
import 'affiliate_portal_promotion_test.dart' as promo;
import 'affiliate_portal_growth_test.dart' show GrowthFake;
import 'affiliate_portal_identity_test.dart' show FakeIdentity;

class MatrixApi implements AffiliatePortalApi {
  final commerce = FakeCommerce(),
      opportunity = opp.Fake(),
      attend = FakeAttendance(),
      promotion = promo.Fake(),
      growth = GrowthFake(),
      identity = FakeIdentity();
  AffiliatePortalApi forKind(String kind) {
    if (kind == 'commerce_order') return commerce;
    if (kind.startsWith('growth_')) return growth;
    if (kind == 'promotion') return promotion;
    if (kind == 'identity_preferences') return identity;
    if (kind == 'attendance_assist' || kind == 'attendance_automation')
      return attend;
    return opportunity;
  }

  @override
  Future<dynamic> get(String path, {Map<String, String>? query}) {
    if (path == '/native-drafts')
      return forKind(query?['kind'] ?? '').get(path, query: query);
    if (path.startsWith('/native-commerce'))
      return commerce.get(path, query: query);
    if (path.startsWith('/native-opportunities'))
      return opportunity.get(path, query: query);
    if (path.startsWith('/attendance-native'))
      return attend.get(path, query: query);
    if (path.startsWith('/native-promotion'))
      return promotion.get(path, query: query);
    if (path.startsWith('/growth-native'))
      return growth.get(path, query: query);
    if (path.startsWith('/native-identity'))
      return identity.get(path, query: query);
    throw StateError(path);
  }

  @override
  Future<Map<String, dynamic>> saveDraft(
    String kind,
    Map<String, dynamic> payload, {
    required String operationId,
    String? revision,
  }) => forKind(
    kind,
  ).saveDraft(kind, payload, operationId: operationId, revision: revision);
}

final screen = GlobalKey();
Future<void> snap(WidgetTester t, String name) async {
  final dir = Platform.environment['LC_AFFILIATE_SHELL_CAPTURES'];
  if (dir == null) return;
  await t.runAsync(() async {
    final rb =
        screen.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final im = await rb.toImage(pixelRatio: 1.25);
    final bytes = await im.toByteData(format: ui.ImageByteFormat.png);
    Directory(dir).createSync(recursive: true);
    await File('$dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    im.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await (FontLoader(
      'Inter',
    )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
    final icon = Platform.environment['LC_MATERIAL_ICONS'];
    if (icon != null)
      await (FontLoader('MaterialIcons')..addFont(
            Future.value(ByteData.sublistView(File(icon).readAsBytesSync())),
          ))
          .load();
  });
  for (final dims in <String, Size>{
    'mobile': const Size(390, 844),
    'tablet': const Size(820, 1180),
    'desktop': const Size(1440, 960),
  }.entries) {
    for (final r in affiliatePortalTabs) {
      testWidgets('integrated affiliate $r ${dims.key}', (t) async {
        t.view.physicalSize = dims.value;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final d = AffiliatePortalDestination(
          slug: 'aurora',
          panel: true,
          route: r,
          detail: r == 'onboarding' ? 'en2' : null,
        );
        await t.pumpWidget(
          RepaintBoundary(
            key: screen,
            child: MaterialApp(
              theme: leadTheme(),
              debugShowCheckedModeBanner: false,
              home: Column(
                children: [
                  const Material(
                    color: Color(0xfff8e4b6),
                    child: SizedBox(
                      width: double.infinity,
                      child: Text(
                        'HOMOLOGAÇÃO • dados fictícios',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: AffiliatePortalShell(
                      key: ValueKey(r),
                      destination: d,
                      session: const AffiliatePortalSession(
                        token: 'fixture',
                        brandId: 'brand-qa',
                        slug: 'aurora',
                        brandName: 'Aurora · Programa QA',
                        displayName: 'Marina QA',
                      ),
                      api: MatrixApi(),
                      logout: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        await snap(t, '$r-${dims.key}');
      });
    }
  }
}
