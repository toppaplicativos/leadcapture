import 'dart:async';
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../affiliate_portal/api.dart';

typedef PartnerData = Map<String, dynamic>;

abstract interface class PartnersPortalApi {
  Future<PartnerData> login(String email, String password);
  Future<PartnerData> get(
    String token,
    String path, {
    Map<String, String>? query,
  });
  Future<AffiliatePortalSession> enter(String token, String slug);
}

abstract interface class PartnersPortalStore {
  Future<String?> read();
  Future<void> write(String token);
  Future<void> clear();
}

class SecurePartnersPortalStore implements PartnersPortalStore {
  const SecurePartnersPortalStore();
  static const _s = FlutterSecureStorage(),
      _key = 'lead.native.partners.global.v1';
  @override
  Future<String?> read() => _s.read(key: _key);
  @override
  Future<void> write(String token) => _s.write(key: _key, value: token);
  @override
  Future<void> clear() => _s.delete(key: _key);
}

class HttpPartnersPortalApi implements PartnersPortalApi {
  HttpPartnersPortalApi({http.Client? client, String origin = apiOrigin})
    : _client = client ?? http.Client(),
      _origin = Uri.parse(origin) {
    final local = ['localhost', '127.0.0.1'].contains(_origin.host);
    if ((_origin.scheme != 'https' && !(local && _origin.scheme == 'http')) ||
        !_origin.hasAuthority ||
        _origin.userInfo.isNotEmpty ||
        _origin.hasQuery ||
        _origin.hasFragment ||
        !['', '/'].contains(_origin.path)) {
      throw ArgumentError('Origem insegura');
    }
  }
  final http.Client _client;
  final Uri _origin;
  static final _allowed = RegExp(
    r'^/(session|memberships|dashboard|marketplace|alerts|program/[A-Za-z0-9_-]{1,100}|onboarding/[A-Za-z0-9_-]{1,100})$',
  );
  Future<PartnerData> _request(
    String path, {
    String? token,
    Map<String, String>? query,
    PartnerData? body,
  }) async {
    final u = _origin
        .resolve('/api/partners-native$path')
        .replace(queryParameters: query);
    final h = {
      'Accept': 'application/json',
      'Cache-Control': 'no-store',
      if (token != null) 'Authorization': 'Bearer $token',
      if (body != null) 'Content-Type': 'application/json',
    };
    try {
      final r = await portalHttpRequest(_client, u, h, body);
      if (r.statusCode < 200 || r.statusCode >= 300) {
        throw ApiFailure(switch (r.statusCode) {
          401 => 'Sessão ou credenciais inválidas.',
          403 => 'Acesso ou vínculo não disponível.',
          404 => 'Registro indisponível.',
          429 => 'Muitas tentativas. Aguarde antes de tentar novamente.',
          _ => 'Serviço indisponível no momento.',
        }, status: r.statusCode);
      }
      if (r.bodyBytes.length > 2 * 1024 * 1024) {
        throw const ApiFailure('Resposta acima do limite.');
      }
      final x = jsonDecode(utf8.decode(r.bodyBytes));
      if (x is! Map<String, dynamic> || x['success'] != true) {
        throw const ApiFailure('Resposta inválida.');
      }
      return x;
    } on ApiFailure {
      rethrow;
    } on TimeoutException {
      throw const ApiFailure('A consulta demorou demais.');
    } catch (_) {
      throw const ApiFailure('Não foi possível conectar.');
    }
  }

  @override
  Future<PartnerData> login(String email, String password) async {
    final x = await _request(
      '/login',
      body: {'email': email.trim(), 'password': password},
    );
    if (x['credential_type'] != 'parceiro_native' ||
        x['token'] is! String ||
        x['profile'] is! Map) {
      throw const ApiFailure('Credencial global inválida.');
    }
    final verified = await _request('/session', token: x['token'] as String);
    final profile = verified['profile'];
    if (verified['credential_type'] != 'parceiro_native' ||
        profile is! Map ||
        profile['id'] != x['profile']['id']) {
      throw const ApiFailure('Sessão global não confirmada.', status: 403);
    }
    return {...verified, 'token': x['token']};
  }

  @override
  Future<PartnerData> get(
    String token,
    String path, {
    Map<String, String>? query,
  }) {
    if (!_allowed.hasMatch(path)) {
      throw const ApiFailure('Consulta não permitida.');
    }
    return _request(path, token: token, query: query);
  }

  @override
  Future<AffiliatePortalSession> enter(String token, String slug) async {
    if (!RegExp(r'^[a-z0-9_-]{1,100}$').hasMatch(slug)) {
      throw const ApiFailure('Programa inválido.');
    }
    final x = await _request('/enter/$slug', token: token, body: {});
    final b = x['brand'], a = x['affiliate'], t = x['token'];
    if (x['credential_type'] != 'afiliado' ||
        b is! Map ||
        a is! Map ||
        t is! String ||
        t.isEmpty ||
        t == token ||
        b['slug'] != slug ||
        b['id'] is! String) {
      throw const ApiFailure('Credencial do programa não confirmada.');
    }
    return AffiliatePortalSession(
      token: t,
      brandId: b['id'],
      slug: slug,
      brandName: b['name']?.toString() ?? 'Programa',
      displayName: a['display_name']?.toString() ?? 'Afiliado',
    );
  }
}
