import 'api.dart';
import 'referral.dart';
import 'tracking.dart' show validTrackingCode;

enum PublicStoreKind {
  catalog,
  product,
  cart,
  checkout,
  tracking,
  history,
  club,
}

/// A strict, public-only route projection. Never pass raw URLs, PII, tokens,
/// unknown query keys, or arbitrary fragments to Navigator route metadata.
class PublicStoreDestination {
  const PublicStoreDestination._(
    this.slug,
    this.kind,
    this.productSlug,
    this.referral,
    this.trackingCode,
  );
  final String slug;
  final PublicStoreKind kind;
  final String? productSlug;
  final StorefrontReferral referral;
  final String? trackingCode;

  static PublicStoreDestination? parse(String? name, {Uri? capturedUri}) {
    if (name == null ||
        name.length > 4096 ||
        !name.startsWith('/') ||
        name.startsWith('//')) {
      return null;
    }
    final rawPath = name.split(RegExp(r'[?#]')).first;
    // Decode once only via Uri; canonical slugs and segments are plain ASCII.
    // Reject encoded separators, normalized traversal and duplicate slashes.
    if (rawPath.contains('%') ||
        rawPath.contains('\\') ||
        rawPath.contains('//') ||
        rawPath.split('/').any((x) => x == '.' || x == '..')) {
      return null;
    }
    final u = Uri.tryParse(name);
    if (u == null || u.hasAuthority || u.hasScheme) return null;
    final path = rawPath.endsWith('/') && rawPath.length > 1
        ? rawPath.substring(0, rawPath.length - 1)
        : rawPath;
    if (path != u.path.replaceFirst(RegExp(r'/$'), '')) return null;
    final parts = path.substring(1).split('/');
    if (parts.length < 2 ||
        parts.length > 4 ||
        !['vitrine', 'loja', 'catalogo'].contains(parts.first) ||
        !validStoreSlug(parts[1])) {
      return null;
    }
    PublicStoreKind kind;
    String? product;
    if (parts.length == 2) {
      kind = PublicStoreKind.catalog;
    } else if (parts.length == 4 &&
        parts[2] == 'produto' &&
        validStoreSlug(parts[3])) {
      kind = PublicStoreKind.product;
      product = parts[3];
    } else if (parts.length == 3) {
      final current = switch (parts[2]) {
        'checkout' => PublicStoreKind.checkout,
        'sacola' || 'cart' => PublicStoreKind.cart,
        'pedido' => PublicStoreKind.tracking,
        'historico' => PublicStoreKind.history,
        'clube' => PublicStoreKind.club,
        _ => null,
      };
      if (current == null) return null;
      kind = current;
    } else {
      return null;
    }
    final tracking =
        kind == PublicStoreKind.tracking || kind == PublicStoreKind.history;
    // Old pedido?phone=...&order_number=... and legacy email history are
    // intentionally not accepted. Only the native 256-bit bearer fragment.
    String? code;
    if (kind == PublicStoreKind.tracking) {
      final supplied = u.fragment.isNotEmpty
          ? u.fragment
          : capturedUri != null &&
                capturedUri.path.replaceFirst(RegExp(r'/$'), '') == path
          ? capturedUri.fragment
          : '';
      if (validTrackingCode(supplied)) code = supplied;
    }
    final referral = tracking
        ? const StorefrontReferral()
        : StorefrontReferral.fromUri(u);
    return PublicStoreDestination._(parts[1], kind, product, referral, code);
  }

  String get root => '/vitrine/$slug/';
  String get canonicalPath => switch (kind) {
    PublicStoreKind.catalog => root,
    PublicStoreKind.product => '/vitrine/$slug/produto/$productSlug',
    PublicStoreKind.cart => '/vitrine/$slug/sacola',
    PublicStoreKind.checkout => '/vitrine/$slug/checkout',
    PublicStoreKind.tracking ||
    PublicStoreKind.history => '/vitrine/$slug/pedido',
    PublicStoreKind.club => '/vitrine/$slug/clube',
  };

  /// Never contains tracking bearer, legacy personal identifiers or unknown
  /// marketing fields. The invalid referral marker is preserved intentionally.
  String get routeName => referral.publicPath(canonicalPath);
}
