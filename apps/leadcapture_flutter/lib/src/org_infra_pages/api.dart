import 'dart:convert';
import 'dart:math';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

abstract interface class OrgInfraBackend {
  Future<JsonMap> domains(Session session, String brand);
  Future<JsonMap> providers(Session session, String brand);
  Future<JsonMap> diagnoseDomain(
    Session session,
    String brand,
    String storeId,
    String domain,
  );
  Future<JsonMap> saveDraft(
    Session session,
    String brand,
    JsonMap draft,
    String operation,
  );
  Future<JsonMap> cancelDraft(Session session, String brand, String id);
}

String infraOperation() {
  final r = Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

String? validInfraDomain(String raw) {
  final d = raw.trim().toLowerCase();
  if (d.length > 253 ||
      !RegExp(
        r'^([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?$',
      ).hasMatch(d) ||
      RegExp(
        r'\.(localhost|local|test|invalid|example|onion|internal|arpa)$',
      ).hasMatch(d)) {
    return null;
  }
  return d;
}

class HttpOrgInfraBackend implements OrgInfraBackend {
  HttpOrgInfraBackend({http.Client? client, String origin = apiOrigin})
    : _client = client ?? http.Client(),
      _origin = Uri.parse(origin) {
    final local = ['localhost', '127.0.0.1'].contains(_origin.host);
    if ((!local && _origin.scheme != 'https') ||
        (local && !['http', 'https'].contains(_origin.scheme)) ||
        _origin.userInfo.isNotEmpty ||
        _origin.hasFragment ||
        _origin.hasQuery ||
        !['', '/'].contains(_origin.path)) {
      throw ArgumentError('Origem inválida');
    }
  }
  final http.Client _client;
  final Uri _origin;
  Future<JsonMap> _request(
    Session s,
    String b,
    String path, {
    JsonMap? body,
  }) async {
    if (b.isEmpty) throw const ApiFailure('Selecione uma organização.');
    final uri = _origin.resolve('/api/org-infra-native$path');
    final req = http.Request(body == null ? 'GET' : 'POST', uri)
      ..followRedirects = false
      ..headers.addAll({
        'authorization': 'Bearer ${s.token}',
        'x-brand-id': b,
        'accept': 'application/json',
        'content-type': 'application/json',
      });
    if (body != null) req.body = jsonEncode(body);
    try {
      final res = await _client.send(req).timeout(const Duration(seconds: 15));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        // Keep server details, URLs and potential credentials out of the UI.
        throw ApiFailure(switch (res.statusCode) {
          401 => 'Sessão expirada. Entre novamente.',
          403 => 'Acesso não disponível nesta organização.',
          404 => 'Registro não encontrado nesta organização.',
          409 => 'A proposta já existe ou precisa de revisão.',
          _ => 'Não foi possível confirmar a operação. Tente novamente.',
        }, status: res.statusCode);
      }
      final bytes = <int>[];
      await for (final chunk in res.stream.timeout(
        const Duration(seconds: 15),
      )) {
        bytes.addAll(chunk);
        if (bytes.length > 800000) {
          throw const ApiFailure('Resposta fora do limite.');
        }
      }
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map ||
          decoded['success'] != true ||
          decoded['brand_id'] != b) {
        throw const ApiFailure('Resposta sem confirmação desta organização.');
      }
      return object(decoded);
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure('Sem confirmação do servidor. Tente novamente.');
    }
  }

  @override
  Future<JsonMap> domains(Session session, String brand) async {
    final r = await _request(session, brand, '/domains');
    if (r['stores'] is! List ||
        r['domains'] is! List ||
        r['drafts'] is! List ||
        r['drafts_enabled'] is! bool ||
        r['dns_live_checked'] != false ||
        r['native_activation_allowed'] != false) {
      throw const ApiFailure('Inventário de domínios sem confirmação.');
    }
    return r;
  }

  @override
  Future<JsonMap> providers(Session session, String brand) async {
    final r = await _request(session, brand, '/providers');
    if (r['providers'] is! List ||
        r['algorithms'] is! List ||
        r['models'] is! Map ||
        r['drafts'] is! List ||
        r['drafts_enabled'] is! bool ||
        r['execution_allowed'] != false) {
      throw const ApiFailure('Inventário de provedores sem confirmação.');
    }
    return r;
  }

  @override
  Future<JsonMap> diagnoseDomain(
    Session session,
    String brand,
    String storeId,
    String domain,
  ) async {
    final d = validInfraDomain(domain);
    if (d == null || storeId.isEmpty) {
      throw const ApiFailure('Domínio inválido.');
    }
    final r = await _request(
      session,
      brand,
      '/domains/diagnostic',
      body: {'store_id': storeId, 'domain': d},
    );
    if (r['store_id'] != storeId ||
        r['domain'] != d ||
        r['mutation_performed'] != false) {
      throw const ApiFailure('Diagnóstico sem confirmação.');
    }
    return r;
  }

  @override
  Future<JsonMap> saveDraft(
    Session session,
    String brand,
    JsonMap draft,
    String operation,
  ) => _request(
    session,
    brand,
    '/drafts',
    body: {'draft': draft, 'operation_id': operation, 'confirm': true},
  );
  @override
  Future<JsonMap> cancelDraft(Session session, String brand, String id) {
    if (!RegExp(r'^[a-f0-9]{40}$').hasMatch(id)) {
      throw const ApiFailure('Proposta inválida.');
    }
    return _request(
      session,
      brand,
      '/drafts/$id/cancel',
      body: {'confirm': true},
    );
  }
}
