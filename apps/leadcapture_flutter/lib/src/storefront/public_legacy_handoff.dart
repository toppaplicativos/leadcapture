import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../backend.dart';
import '../qa_mode.dart';
import 'public_destination.dart';

const _legacyOrigin = String.fromEnvironment(
  'LEADCAPTURE_LEGACY_PUBLIC_ORIGIN',
  defaultValue: commercialOrigin,
);

/// Only a configured HTTPS origin distinct from the current Flutter host may
/// receive an explicit legacy handoff; never send native tracking codes,
/// personal identifiers, arbitrary query fields, or malformed referrals.
Uri? legacyPublicStoreUri(
  String path, {
  String origin = _legacyOrigin,
  Uri? currentUri,
}) {
  final d = PublicStoreDestination.parse(path);
  if (d == null || d.referral.invalid) return null;
  final u = Uri.tryParse(origin);
  if (u == null ||
      u.scheme != 'https' ||
      u.host.isEmpty ||
      u.userInfo.isNotEmpty ||
      u.hasQuery ||
      u.hasFragment ||
      !['', '/'].contains(u.path)) {
    return null;
  }
  final current = currentUri ?? (kIsWeb ? Uri.base : null);
  if (current != null &&
      current.hasAuthority &&
      current.host.toLowerCase() == u.host.toLowerCase()) {
    return null;
  }
  final legacyPath = switch (d.kind) {
    PublicStoreKind.catalog => '/catalogo/${d.slug}',
    PublicStoreKind.product => '/catalogo/${d.slug}/produto/${d.productSlug}',
    PublicStoreKind.cart ||
    PublicStoreKind.checkout => '/catalogo/${d.slug}/checkout',
    PublicStoreKind.history ||
    PublicStoreKind.tracking => '/catalogo/${d.slug}/historico',
    PublicStoreKind.club => '/catalogo/${d.slug}/clube',
  };
  return u.resolve(d.referral.publicPath(legacyPath));
}

Future<void> openLegacyPublicStore(BuildContext context, String path) async {
  final uri = legacyPublicStoreUri(path);
  if (uri == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'A loja original não está disponível em um endereço distinto. Não foi iniciada nenhuma operação.',
        ),
      ),
    );
    return;
  }
  if (!permitsQaNavigation(context)) return;
  bool opened = false;
  try {
    opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {}
  if (!opened && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Não foi possível abrir a loja original.')),
    );
  }
}
