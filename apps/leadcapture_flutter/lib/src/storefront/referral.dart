/// Referral is a property of the public URL, never a global/local cart preference.
/// An invalid or ambiguous indication stays blocked instead of becoming an
/// ordinary native checkout after a redirect or reload.
class StorefrontReferral {
  const StorefrontReferral._(this.parameters, this.invalid);
  const StorefrontReferral() : this._(const {}, false);
  final Map<String, String> parameters;
  final bool invalid;
  static final _allowed = RegExp(r'^[a-zA-Z0-9_-]{1,80}$');

  factory StorefrontReferral.fromUri(Uri uri) {
    try {
      final all = uri.queryParametersAll;
      if (all.containsKey('ref_invalid')) {
        return const StorefrontReferral._({}, true);
      }
      final result = <String, String>{};
      for (final key in ['ref', 'cupom']) {
        if (!all.containsKey(key)) continue;
        final values = all[key]!;
        if (values.length != 1 || !_allowed.hasMatch(values.single)) {
          return const StorefrontReferral._({}, true);
        }
        result[key] = values.single;
      }
      return StorefrontReferral._(Map.unmodifiable(result), false);
    } on FormatException {
      return const StorefrontReferral._({}, true);
    }
  }

  bool get hasContext => invalid || parameters.isNotEmpty;

  /// Query retained in each public in-store navigation, including cold links.
  String publicPath(String path) {
    return Uri(
      path: path,
      queryParameters: invalid
          ? const {'ref_invalid': '1'}
          : parameters.isEmpty
          ? null
          : parameters,
    ).toString();
  }

  /// Do not forward malformed referral or silently start an uncredited order.
  String? legacyPath(String path) => invalid ? null : publicPath(path);
}
