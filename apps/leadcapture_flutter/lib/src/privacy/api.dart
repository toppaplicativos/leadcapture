import 'dart:convert';
import 'dart:math';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

const _bad = ApiFailure('Não foi possível confirmar a solicitação.');
bool privacyOp(dynamic x) =>
    x is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(x);
bool _id(dynamic x) =>
    x is String && RegExp(r'^[a-zA-Z0-9_-]{1,100}$').hasMatch(x);
String privacyOperation() {
  final r = Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

class PrivacyRequest {
  PrivacyRequest(JsonMap j)
    : id = str(j['id']),
      operation = str(j['operation_id']),
      status = str(j['status']),
      revision = j['revision'] as int,
      created = DateTime.tryParse(str(j['created_at'])),
      updated = DateTime.tryParse(str(j['updated_at'])) {
    if (!RegExp(r'^[a-f0-9]{48}$').hasMatch(id) ||
        !privacyOp(operation) ||
        !['pending', 'acknowledged', 'withdrawn', 'retired'].contains(status) ||
        revision < 1 ||
        created == null ||
        updated == null ||
        j['request_type'] != 'delete_account' ||
        j['deletion_completed'] != false) {
      throw _bad;
    }
  }
  final String id, operation, status;
  final int revision;
  final DateTime? created, updated;
  bool get open => status == 'pending' || status == 'acknowledged';
}

class PrivacySnapshot {
  PrivacySnapshot(JsonMap j)
    : enabled = j['intake_enabled'] == true,
      available = j['history_available'] == true,
      more = j['more'] == true,
      requests = objects(j['requests']).map(PrivacyRequest.new).toList() {
    if (j['scope'] != 'account_org' ||
        j['request_not_deletion'] != true ||
        j['automatic_deletion'] != false ||
        j['intake_enabled'] is! bool ||
        j['history_available'] is! bool ||
        j['more'] is! bool ||
        j['requests'] is! List ||
        requests.length != (j['requests'] as List).length ||
        requests.length > 20 ||
        requests.any((r) => r.status == 'retired') ||
        requests.where((r) => r.open).length > 1) {
      throw _bad;
    }
  }
  final bool enabled, available, more;
  final List<PrivacyRequest> requests;
  PrivacyRequest? get active => requests.where((r) => r.open).firstOrNull;
}

class PrivacyResult {
  PrivacyResult(JsonMap j)
    : outcome = str(j['outcome']),
      request = j['request'] == null
          ? null
          : PrivacyRequest(object(j['request'])) {
    if (![
          'recorded',
          'retired',
          'already_open',
          'unconfirmed',
        ].contains(outcome) ||
        (['recorded', 'already_open'].contains(outcome) && request == null) ||
        outcome == 'unconfirmed' && request != null ||
        outcome == 'retired' &&
            request != null &&
            request!.status != 'retired') {
      throw _bad;
    }
  }
  final String outcome;
  final PrivacyRequest? request;
}

abstract interface class PrivacyMarker {
  Future<String?> read(String user);
  Future<void> write(String user, String op);
  Future<void> clear(String user);
}

class SecurePrivacyMarker implements PrivacyMarker {
  const SecurePrivacyMarker();
  static const storage = FlutterSecureStorage();
  String key(String u) {
    if (!_id(u)) throw _bad;
    return 'leadcapture.privacy.pending.v1.$u';
  }

  @override
  Future<String?> read(String user) async {
    final v = await storage.read(key: key(user));
    if (v != null && !privacyOp(v)) throw _bad;
    return v;
  }

  @override
  Future<void> write(String user, String op) {
    if (!privacyOp(op)) throw _bad;
    return storage.write(key: key(user), value: op);
  }

  @override
  Future<void> clear(String user) => storage.delete(key: key(user));
}

abstract interface class PrivacyBackend {
  Future<PrivacySnapshot> read(Session s);
  Future<PrivacyResult> create(Session s, String op, String password);
  Future<PrivacyResult> receipt(Session s, String op, {required bool retire});
  Future<PrivacyResult> withdraw(
    Session s,
    PrivacyRequest request,
    String password,
  );
}

class HttpPrivacyBackend implements PrivacyBackend {
  HttpPrivacyBackend({http.Client? client, String origin = apiOrigin})
    : client = client ?? http.Client(),
      origin = Uri.parse(origin) {
    if (this.origin.userInfo.isNotEmpty ||
        this.origin.hasQuery ||
        this.origin.hasFragment ||
        !['', '/'].contains(this.origin.path) ||
        !(this.origin.scheme == 'https' ||
            this.origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(this.origin.host))) {
      throw ArgumentError('Origem inválida');
    }
  }
  final http.Client client;
  final Uri origin;
  Future<JsonMap> call(Session s, String path, JsonMap body) async {
    final user = str(s.user['id']);
    if (!_id(user) || s.user['radar_only'] == true) throw _bad;
    try {
      final req =
          http.Request(
              'POST',
              origin.resolve('/api/privacy-requests-native/$path'),
            )
            ..followRedirects = false
            ..headers.addAll({
              'Authorization': 'Bearer ${s.token}',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'Cache-Control': 'no-store',
            })
            ..body = jsonEncode(body);
      final r = await http.Response.fromStream(
        await client.send(req).timeout(const Duration(seconds: 25)),
      ).timeout(const Duration(seconds: 12));
      if (r.bodyBytes.length > 200000) throw _bad;
      final j = object(jsonDecode(utf8.decode(r.bodyBytes)));
      if (r.statusCode != 200 ||
          j['success'] != true ||
          j['subject_user_id'] != user) {
        throw ApiFailure(switch (j['error']) {
          'password_invalid' => 'Senha atual incorreta.',
          'password_rate' => 'Limite de tentativas. Aguarde 15 minutos.',
          'revision_conflict' =>
            'O pedido foi atualizado. Confira o estado atual.',
          'pilot_disabled' => 'O registro digital ainda não está habilitado.',
          _ =>
            r.statusCode == 401
                ? 'Sessão expirada.'
                : 'Não foi possível confirmar a solicitação.',
        }, status: r.statusCode);
      }
      return j;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw _bad;
    }
  }

  @override
  Future<PrivacySnapshot> read(Session s) async =>
      PrivacySnapshot(await call(s, 'read', {}));
  @override
  Future<PrivacyResult> create(Session s, String op, String password) async {
    if (!privacyOp(op)) throw _bad;
    final r = PrivacyResult(
      await call(s, 'create', {
        'operation_id': op,
        'request_type': 'delete_account',
        'confirm': true,
        'password': password,
        'phrase': 'SOLICITAR EXCLUSAO',
      }),
    );
    if (r.outcome != 'already_open' &&
            r.request != null &&
            r.request!.operation != op ||
        r.outcome == 'unconfirmed') {
      throw _bad;
    }
    return r;
  }

  @override
  Future<PrivacyResult> receipt(
    Session s,
    String op, {
    required bool retire,
  }) async {
    final r = PrivacyResult(
      await call(s, 'receipt', {'operation_id': op, 'retire': retire}),
    );
    if (r.request != null && r.request!.operation != op ||
        r.outcome == 'already_open') {
      throw _bad;
    }
    return r;
  }

  @override
  Future<PrivacyResult> withdraw(
    Session s,
    PrivacyRequest request,
    String password,
  ) async {
    final r = PrivacyResult(
      await call(s, 'withdraw', {
        'id': request.id,
        'revision': request.revision,
        'confirm': true,
        'password': password,
      }),
    );
    if (r.outcome != 'recorded' ||
        r.request?.id != request.id ||
        r.request?.status != 'withdrawn') {
      throw _bad;
    }
    return r;
  }
}
