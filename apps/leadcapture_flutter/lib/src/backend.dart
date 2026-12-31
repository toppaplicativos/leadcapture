import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const commercialOrigin = 'https://app.leadcapture.online';
const marketingOrigin = 'https://leadcapture.online';
const apiOrigin = String.fromEnvironment(
  'LEADCAPTURE_API_ORIGIN',
  defaultValue: commercialOrigin,
);

class ApiFailure implements Exception {
  const ApiFailure(this.message, {this.status});
  final String message;
  final int? status;
  bool get invalidSession => status == 401 || status == 403;
  @override
  String toString() => message;
}

class PublicPlan {
  const PublicPlan({
    required this.slug,
    required this.name,
    required this.tagline,
    required this.priceCents,
    required this.interval,
    required this.billingType,
    required this.features,
    required this.featured,
    required this.limits,
  });
  final String slug, name, tagline, interval, billingType;
  final int priceCents;
  final List<String> features;
  final bool featured;
  final Map<String, dynamic> limits;
  factory PublicPlan.fromJson(Map<String, dynamic> j) {
    dynamic decoded(dynamic v) {
      if (v is String) {
        try {
          return jsonDecode(v);
        } catch (_) {
          return null;
        }
      }
      return v;
    }

    final f = decoded(j['features']);
    final l = decoded(j['limits']);
    return PublicPlan(
      slug: j['slug'] as String,
      name: j['name'] as String,
      tagline: j['tagline']?.toString() ?? '',
      priceCents: num.tryParse(j['price_cents'].toString())?.round() ?? 0,
      interval: j['interval']?.toString() ?? 'monthly',
      billingType: j['billing_type']?.toString() ?? '',
      features: f is List
          ? f.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
          : [],
      featured: j['is_featured'] == true || j['is_featured'] == 1,
      limits: l is Map ? Map<String, dynamic>.from(l) : {},
    );
  }
  bool get consultation => priceCents <= 0 || slug == 'custom';
  String get price {
    if (consultation) return 'Sob consulta';
    final whole = (priceCents ~/ 100).toString().replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (_) => '.',
    );
    return 'R\$ $whole,${(priceCents % 100).toString().padLeft(2, '0')}';
  }

  String get period => consultation || billingType == 'one_time'
      ? ''
      : switch (interval.toLowerCase()) {
          'yearly' || 'year' || 'annual' => '/ano',
          'weekly' || 'week' => '/semana',
          _ => '/mês',
        };
  String limit(String key) {
    final n = num.tryParse(limits[key]?.toString() ?? '');
    return n == null
        ? 'Consultar'
        : n < 0
        ? 'Ilimitado'
        : n.toInt().toString();
  }
}

class Session {
  const Session(this.token, this.user);
  final String token;
  final Map<String, dynamic> user;
  String get name =>
      user['name']?.toString() ?? user['email']?.toString() ?? 'Organização';
}

abstract interface class SessionStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

class SecureSessionStore implements SessionStore {
  const SecureSessionStore();
  static const _store = FlutterSecureStorage();
  static const _key = 'leadcapture.flutter.session.v1';
  @override
  Future<String?> read() => _store.read(key: _key);
  @override
  Future<void> write(String value) => _store.write(key: _key, value: value);
  @override
  Future<void> clear() => _store.delete(key: _key);
}

abstract interface class LeadBackend {
  Future<List<PublicPlan>> plans();
  Future<Session> login(String email, String password);
  Future<Session> verify(String token);
}

class HttpLeadBackend implements LeadBackend {
  HttpLeadBackend({http.Client? client, String origin = apiOrigin})
    : _client = client ?? http.Client(),
      _origin = Uri.parse(origin) {
    final local = _origin.host == '127.0.0.1' || _origin.host == 'localhost';
    if (_origin.scheme != 'https' && !(local && _origin.scheme == 'http')) {
      throw ArgumentError('A API deve usar HTTPS.');
    }
    if (_origin.userInfo.isNotEmpty ||
        _origin.hasFragment ||
        _origin.hasQuery ||
        (_origin.path != '' && _origin.path != '/')) {
      throw ArgumentError('Origem da API inválida.');
    }
  }
  final http.Client _client;
  final Uri _origin;
  Future<Map<String, dynamic>> _call(
    String path, {
    Map<String, dynamic>? body,
    String? token,
    String? method,
  }) async {
    final uri = _origin.resolve(path);
    final headers = {
      'Accept': 'application/json',
      'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
    try {
      // Do not follow a redirect carrying credentials or authorization across origins.
      final request =
          http.Request(method ?? (body == null ? 'GET' : 'POST'), uri)
            ..headers.addAll(headers)
            ..followRedirects = false;
      if (body != null) request.body = jsonEncode(body);
      final streamed = await _client
          .send(request)
          .timeout(const Duration(seconds: 15));
      final response = await http.Response.fromStream(
        streamed,
      ).timeout(const Duration(seconds: 15));
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw ApiFailure(
          'E-mail ou senha inválidos, ou sessão expirada.',
          status: response.statusCode,
        );
      }
      if (response.statusCode == 429) {
        String? code;
        try {
          final result = jsonDecode(response.body);
          if (result is Map) code = result['error'] as String?;
        } catch (_) {}
        if (code == 'session_limit_or_changed') {
          throw const ApiFailure(
            'Não foi possível abrir outra sessão. Confira as sessões abertas ou as permissões desta conta.',
            status: 429,
          );
        }
        throw const ApiFailure(
          'Muitas tentativas. Aguarde um pouco e tente novamente.',
          status: 429,
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ApiFailure(
          'Serviço indisponível. Tente novamente.',
          status: response.statusCode,
        );
      }
      final result = jsonDecode(response.body);
      if (result is! Map<String, dynamic>) {
        throw const ApiFailure('Resposta inesperada do servidor.');
      }
      return result;
    } on ApiFailure {
      rethrow;
    } on TimeoutException {
      throw const ApiFailure(
        'O servidor demorou para responder. Tente novamente.',
      );
    } catch (_) {
      throw const ApiFailure(
        'Não foi possível conectar ao LeadCapture. Confira a conexão e tente novamente.',
      );
    }
  }

  @override
  Future<List<PublicPlan>> plans() async {
    final data = await _call('/api/public/plans');
    final list = data['plans'];
    if (list is! List) {
      throw const ApiFailure('Não foi possível carregar os planos.');
    }
    return list
        .whereType<Map<String, dynamic>>()
        .where((p) => p['is_active'] != false && p['is_active'] != 0)
        .map(PublicPlan.fromJson)
        .toList();
  }

  @override
  Future<Session> login(String email, String password) async {
    Map<String, dynamic> data;
    try {
      // Never replay the password POST after an ambiguous response.
      data = await _call(
        '/api/auth/login',
        body: {'email': email.trim(), 'password': password},
      );
    } on ApiFailure catch (e) {
      if (e.status == null || e.status == 408 || e.status! >= 500) {
        throw ApiFailure(
          'Não foi possível confirmar o resultado do login. Confira a conexão; a senha não foi reenviada.',
          status: e.status,
        );
      }
      rethrow;
    }
    final token = data['token'];
    if (token is! String || token.isEmpty || data['success'] != true) {
      throw const ApiFailure('Credenciais não validadas.');
    }
    final issuedUser = data['user'];
    if (issuedUser is! Map<String, dynamic> ||
        issuedUser['recovery_session'] != true) {
      return verify(token);
    }
    final issued = Session(token, issuedUser);
    try {
      Session verified;
      try {
        verified = await verify(token);
      } on ApiFailure catch (e) {
        if (e.status != null && e.status != 408 && e.status! < 500) rethrow;
        // Retry only the read, once, using the already issued bearer.
        verified = await verify(token);
      }
      if (issuedUser['id'] == null ||
          verified.user['id'] != issuedUser['id'] ||
          verified.user['recovery_session'] != true) {
        throw const ApiFailure('Identidade da sessão não confirmada.');
      }
      return verified;
    } catch (_) {
      try {
        await logoutRecovery(issued);
      } catch (_) {
        throw const ApiFailure(
          'A sessão não foi confirmada. O encerramento no servidor também não foi confirmado.',
        );
      }
      throw const ApiFailure(
        'A sessão não foi confirmada e foi encerrada no servidor. Entre novamente.',
      );
    }
  }

  Future<void> logoutRecovery(Session session) async {
    if (session.user['recovery_session'] != true ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(session.token)) {
      throw const ApiFailure('Sessão de recuperação inválida.');
    }
    final data = await _call(
      '/api/auth/logout',
      token: session.token,
      method: 'POST',
    );
    if (data['success'] != true || data['revoked'] != true) {
      throw const ApiFailure('Encerramento remoto não confirmado.');
    }
  }

  @override
  Future<Session> verify(String token) async {
    final data = await _call('/api/auth/me', token: token);
    final user = data['user'];
    if (data['success'] != true ||
        user is! Map<String, dynamic> ||
        user['id'] == null) {
      throw const ApiFailure('Não foi possível verificar sua sessão.');
    }
    return Session(token, user);
  }
}
