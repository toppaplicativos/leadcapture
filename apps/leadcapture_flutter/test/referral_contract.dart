import '../lib/src/storefront/referral.dart';

void check(bool condition, String label) {
  if (!condition) throw StateError(label);
}

void main() {
  final start = StorefrontReferral.fromUri(
    Uri.parse('/vitrine/aurora/?ref=QA_42&cupom=QA10&utm_campaign=foo'),
  );
  check(start.hasContext && !start.invalid, 'valid referral');
  final product = start.publicPath('/vitrine/aurora/produto/kit');
  check(
    product == '/vitrine/aurora/produto/kit?ref=QA_42&cupom=QA10',
    'product URL preserves attribution',
  );
  final reopened = StorefrontReferral.fromUri(Uri.parse(product));
  check(reopened.parameters['ref'] == 'QA_42', 'cold reload ref');
  check(reopened.parameters['cupom'] == 'QA10', 'cold reload coupon');
  check(
    reopened.legacyPath('/catalogo/aurora') ==
        '/catalogo/aurora?ref=QA_42&cupom=QA10',
    'original checkout link',
  );
  final back = reopened.publicPath('/vitrine/aurora/');
  check(back == '/vitrine/aurora/?ref=QA_42&cupom=QA10', 'cold back');
  for (final query in [
    'ref=QA&ref=OTHER',
    'ref=',
    'cupom=bad%20coupon',
    'ref_invalid=1',
    'ref=ok&cupom=Q&cupom=Q',
  ]) {
    final bad = StorefrontReferral.fromUri(
      Uri.parse('/vitrine/aurora/?$query'),
    );
    check(bad.hasContext && bad.invalid, 'blocked invalid referral $query');
    check(bad.legacyPath('/catalogo/aurora') == null, 'cannot handoff invalid');
    final restored = StorefrontReferral.fromUri(
      Uri.parse(bad.publicPath('/vitrine/aurora/produto/kit')),
    );
    check(restored.invalid, 'invalid marker persists on reload');
  }
  final sibling = StorefrontReferral.fromUri(
    Uri.parse('/vitrine/aurora-brisa/'),
  );
  check(
    !sibling.hasContext &&
        sibling.legacyPath('/catalogo/aurora-brisa') ==
            '/catalogo/aurora-brisa',
    'normal buyer / sibling stays uncredited',
  );
  final coupon = StorefrontReferral.fromUri(
    Uri.parse('/vitrine/aurora/?cupom=QA10'),
  );
  check(
    coupon.hasContext && coupon.parameters.length == 1,
    'coupon-only handoff',
  );
  print(
    'Referral route contract passed: valid, cold restore, legacy, malformed, sibling and coupon-only.',
  );
}
