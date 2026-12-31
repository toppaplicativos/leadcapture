import 'dart:async';
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import '../backend.dart';

/// A bounded same-origin response. No bearer/password is forwarded on redirect.
Future<http.Response> portalHttpRequest(
  http.Client client,
  Uri uri,
  Map<String, String> headers,
  Map<String, dynamic>? body,
) async {
  final request = http.Request(body == null ? 'GET' : 'POST', uri)
    ..headers.addAll(headers)
    ..followRedirects = false;
  if (body != null) request.body = jsonEncode(body);
  final streamed = await client
      .send(request)
      .timeout(const Duration(seconds: 20));
  if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
    await streamed.stream.listen((_) {}).cancel();
    return http.Response('', streamed.statusCode, headers: streamed.headers);
  }
  final bytes = <int>[];
  await for (final part in streamed.stream.timeout(
    const Duration(seconds: 20),
  )) {
    if (bytes.length + part.length > 2097152) {
      throw const ApiFailure('Resposta acima do limite.');
    }
    bytes.addAll(part);
  }
  return http.Response.bytes(
    bytes,
    streamed.statusCode,
    headers: streamed.headers,
  );
}

/// Independent affiliate credential. Never use the organization session here.
abstract interface class AffiliatePortalApi {
  Future<dynamic> get(String path, {Map<String, String>? query});
  Future<Map<String, dynamic>> saveDraft(
    String kind,
    Map<String, dynamic> payload, {
    required String operationId,
    String? revision,
  });
}

class AffiliatePortalSession {
  const AffiliatePortalSession({
    required this.token,
    required this.brandId,
    required this.slug,
    required this.brandName,
    required this.displayName,
  });
  final String token, brandId, slug, brandName, displayName;
}

abstract interface class AffiliatePortalAuth {
  Future<Map<String, dynamic>> brand(String slug);
  Future<AffiliatePortalSession> login(
    String slug,
    String email,
    String password,
  );
  Future<AffiliatePortalSession> verify(
    String slug,
    String token,
    String brandId,
  );
  Future<Map<String, dynamic>> referral(String code);
  AffiliatePortalApi scoped(AffiliatePortalSession session);
}

abstract interface class AffiliatePortalStore {
  Future<Map<String, dynamic>?> read(String slug);
  Future<void> write(AffiliatePortalSession session);
  Future<void> clear(String slug);
}

class SecureAffiliatePortalStore implements AffiliatePortalStore {
  const SecureAffiliatePortalStore();
  static const _secure = FlutterSecureStorage();
  String _key(String slug) => 'lead.native.affiliate.portal.v1.$slug';
  @override
  Future<Map<String, dynamic>?> read(String slug) async {
    final raw = await _secure.read(key: _key(slug));
    if (raw == null) return null;
    try {
      final m = jsonDecode(raw);
      if (m is Map<String, dynamic> &&
          m['slug'] == slug &&
          m['token'] is String &&
          m['brand_id'] is String) {
        return m;
      }
    } catch (_) {}
    await clear(slug);
    return null;
  }

  @override
  Future<void> write(AffiliatePortalSession s) => _secure.write(
    key: _key(s.slug),
    value: jsonEncode({
      'slug': s.slug,
      'token': s.token,
      'brand_id': s.brandId,
    }),
  );
  @override
  Future<void> clear(String slug) => _secure.delete(key: _key(slug));
}

class HttpAffiliatePortalAuth implements AffiliatePortalAuth {
  HttpAffiliatePortalAuth({http.Client? client, String origin = apiOrigin})
    : _client = client ?? http.Client(),
      _origin = Uri.parse(origin) {
    final local = ['localhost', '127.0.0.1'].contains(_origin.host);
    if ((_origin.scheme != 'https' && !(local && _origin.scheme == 'http')) ||
        _origin.hasAuthority == false ||
        _origin.userInfo.isNotEmpty ||
        _origin.hasQuery ||
        _origin.hasFragment ||
        !['', '/'].contains(_origin.path)) {
      throw ArgumentError('Origem insegura');
    }
  }
  final http.Client _client;
  final Uri _origin;
  Future<dynamic> _request(
    String path, {
    Map<String, String>? query,
    Map<String, dynamic>? body,
    String? token,
    String? brandId,
  }) async {
    final uri = _origin.resolve(path).replace(queryParameters: query);
    final h = {
      'Accept': 'application/json',
      'Cache-Control': 'no-store',
      if (body != null) 'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
      if (brandId != null) 'x-brand-id': brandId,
    };
    try {
      final r = await portalHttpRequest(_client, uri, h, body);
      if (r.statusCode < 200 || r.statusCode >= 300) {
        throw ApiFailure(switch (r.statusCode) {
          401 => 'Sessão ou credenciais inválidas.',
          403 => 'Acesso ao programa não disponível.',
          404 => 'Registro não encontrado.',
          409 => 'Dados alterados. Atualize antes de continuar.',
          429 => 'Muitas tentativas. Aguarde e tente novamente.',
          _ => 'Serviço temporariamente indisponível.',
        }, status: r.statusCode);
      }
      if (r.bodyBytes.length > 2097152) {
        throw const ApiFailure('Resposta acima do limite.');
      }
      return jsonDecode(utf8.decode(r.bodyBytes));
    } on ApiFailure {
      rethrow;
    } on TimeoutException {
      throw const ApiFailure('Tempo esgotado. Tente novamente.');
    } catch (_) {
      throw const ApiFailure('Não foi possível conectar. Tente novamente.');
    }
  }

  Map<String, dynamic> _map(dynamic x) => x is Map<String, dynamic>
      ? x
      : throw const ApiFailure('Resposta inválida.');
  AffiliatePortalSession _session(
    Map<String, dynamic> x,
    String token,
    String slug, {
    String? expectedBrand,
  }) {
    final b = _map(x['brand']);
    final u = _map(x['affiliate']);
    final brandId = b['id']?.toString() ?? '';
    if (token.isEmpty ||
        brandId.isEmpty ||
        b['slug'] != slug ||
        (expectedBrand != null && brandId != expectedBrand) ||
        x['credential_type'] != 'afiliado') {
      throw const ApiFailure('Sessão não pertence a esta marca.', status: 403);
    }
    return AffiliatePortalSession(
      token: token,
      brandId: brandId,
      slug: slug,
      brandName: b['name']?.toString() ?? 'Programa',
      displayName: u['display_name']?.toString() ?? 'Afiliado',
    );
  }

  @override
  Future<Map<String, dynamic>> brand(String slug) async => _map(
    await _request('/api/affiliate-native/brand', query: {'slug': slug}),
  );
  @override
  Future<AffiliatePortalSession> login(
    String slug,
    String email,
    String password,
  ) async {
    final x = _map(
      await _request(
        '/api/affiliate-native/login',
        body: {'slug': slug, 'email': email.trim(), 'password': password},
      ),
    );
    final issued = _session(x, x['token']?.toString() ?? '', slug);
    return verify(slug, issued.token, issued.brandId);
  }

  @override
  Future<AffiliatePortalSession> verify(
    String slug,
    String token,
    String brandId,
  ) async => _session(
    _map(
      await _request(
        '/api/affiliate-app/native-session',
        token: token,
        brandId: brandId,
      ),
    ),
    token,
    slug,
    expectedBrand: brandId,
  );
  @override
  Future<Map<String, dynamic>> referral(String code) async => _map(
    await _request('/api/affiliate-native/referral', query: {'code': code}),
  );
  @override
  AffiliatePortalApi scoped(AffiliatePortalSession session) =>
      _HttpScopedPortal(this, session);
}

class _HttpScopedPortal implements AffiliatePortalApi {
  const _HttpScopedPortal(this.auth, this.session);
  final HttpAffiliatePortalAuth auth;
  final AffiliatePortalSession session;
  static final _allowed = RegExp(
    r'^/(?:native-commerce/(?:overview|orders|finance|catalog)|native-opportunities|attendance-native/snapshot|growth-native/(?:marketplace|learning|ranking|challenges|onboarding/[A-Za-z0-9_-]{1,80})|native-identity/(?:profile|connections|conversations(?:/[A-Za-z0-9_-]{1,80})?|alerts|preferences)|native-promotion/(?:context|materials|products(?:/[A-Za-z0-9_-]{1,80}/guide)?|analytics|qr)|native-drafts(?:/receipt/[A-Za-z0-9_-]{16,100})?)$',
  );
  @override
  Future<dynamic> get(String path, {Map<String, String>? query}) {
    if (!_allowed.hasMatch(path)) {
      throw const ApiFailure('Consulta não permitida.');
    }
    return auth._request(
      '/api/affiliate-app$path',
      query: query,
      token: session.token,
      brandId: session.brandId,
    );
  }

  @override
  Future<Map<String, dynamic>> saveDraft(
    String kind,
    Map<String, dynamic> payload, {
    required String operationId,
    String? revision,
  }) async => auth._map(
    await auth._request(
      '/api/affiliate-app/native-drafts',
      body: {
        'kind': kind,
        'payload': payload,
        'operation_id': operationId,
        if (revision != null) 'revision': revision,
      },
      token: session.token,
      brandId: session.brandId,
    ),
  );
}
