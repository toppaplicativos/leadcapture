import 'dart:convert';
import 'dart:math';
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../backend.dart';
import '../workspace/api.dart';

const _bad = ApiFailure('Conta não confirmada.');
bool _id(dynamic v) =>
    v is String && RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(v);
bool accountOp(dynamic v) =>
    v is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(v);
String newAccountOp() {
  final r = Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

String _txt(dynamic v, int max) {
  if (v is! String || v.length > max) throw _bad;
  return v;
}

class AccountProfile {
  AccountProfile(JsonMap j)
    : id = str(j['id']),
      name = _txt(j['name'], 120),
      email = _txt(j['email'], 190),
      phone = _txt(j['phone'], 30),
      revision = str(j['revision']),
      role = str(j['role']) {
    if (!_id(id) ||
        !['org', 'admin'].contains(role) ||
        j['account_kind'] != 'org' ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(revision)) {
      throw _bad;
    }
  }
  final String id, name, email, phone, revision, role;
}

class AccountBrand {
  AccountBrand(JsonMap j)
    : id = str(j['id']),
      name = _txt(j['name'], 120),
      status = str(j['status']),
      slug = _txt(j['slug'], 140),
      isDefault = j['is_default'] == true {
    if (!_id(id) ||
        !['active', 'suspended', 'archived', 'unknown'].contains(status) ||
        j['is_default'] is! bool) {
      throw _bad;
    }
  }
  final String id, name, status, slug;
  final bool isDefault;
  bool get active => status == 'active';
}

class AccountSnapshot {
  AccountSnapshot(JsonMap j)
    : profile = AccountProfile(object(j['profile'])),
      editable = j['mutation_enabled'] == true,
      brands = objects(j['brands']).map(AccountBrand.new).toList(),
      activeId = j['active_brand_id'] == null
          ? null
          : str(j['active_brand_id']) {
    if (j['scope'] != 'account_org' ||
        j['mutation_enabled'] is! bool ||
        j['email_editable'] != false ||
        j['legacy_sessions_revoked'] != false ||
        j['brands'] is! List ||
        brands.length != (j['brands'] as List).length ||
        brands.length > 100 ||
        brands.map((x) => x.id).toSet().length != brands.length ||
        activeId != null && !_id(activeId)) {
      throw _bad;
    }
  }
  final AccountProfile profile;
  final bool editable;
  final List<AccountBrand> brands;
  final String? activeId;
}

class PasswordReceipt {
  PasswordReceipt(JsonMap j)
    : outcome = str(j['outcome']),
      operation = str(j['operation_id']) {
    if (!['committed', 'retired', 'unconfirmed'].contains(outcome) ||
        !accountOp(operation) ||
        j['legacy_sessions_revoked'] != false) {
      throw _bad;
    }
  }
  final String outcome, operation;
}

abstract interface class PasswordMarker {
  Future<String?> read(String user);
  Future<void> write(String user, String operation);
  Future<void> clear(String user);
}

class SecurePasswordMarker implements PasswordMarker {
  const SecurePasswordMarker();
  static const storage = FlutterSecureStorage();
  String key(String user) {
    if (!_id(user)) throw _bad;
    return 'leadcapture.account.password.pending.v1.$user';
  }

  @override
  Future<String?> read(String user) async {
    final v = await storage.read(key: key(user));
    if (v != null && !accountOp(v)) throw _bad;
    return v;
  }

  @override
  Future<void> write(String user, String operation) {
    if (!accountOp(operation)) throw _bad;
    return storage.write(key: key(user), value: operation);
  }

  @override
  Future<void> clear(String user) => storage.delete(key: key(user));
}

abstract interface class AccountSettingsBackend {
  Future<AccountSnapshot> read(Session s, String brand);
  Future<AccountProfile> save(
    Session s,
    String brand,
    String revision,
    String name,
    String phone,
  );
  Future<PasswordReceipt> password(
    Session s,
    String brand,
    String revision,
    String operation,
    String current,
    String next,
  );
  Future<PasswordReceipt> receipt(
    Session s,
    String brand,
    String operation, {
    required bool retire,
  });
}

class HttpAccountSettingsBackend implements AccountSettingsBackend {
  HttpAccountSettingsBackend({http.Client? client, String origin = apiOrigin})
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
  Future<JsonMap> request(
    Session s,
    String b,
    String path,
    JsonMap body,
  ) async {
    if (!_id(b) || s.user['radar_only'] == true) {
      throw const ApiFailure('Conta não confirmada.');
    }
    try {
      final req =
          http.Request(
              'POST',
              origin.resolve('/api/account-settings-native/$path'),
            )
            ..followRedirects = false
            ..headers.addAll({
              'Authorization': 'Bearer ${s.token}',
              'x-brand-id': b,
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'Cache-Control': 'no-store',
            })
            ..body = jsonEncode(body);
      final r = await http.Response.fromStream(
        await client.send(req).timeout(const Duration(seconds: 22)),
      ).timeout(const Duration(seconds: 12));
      if (r.bodyBytes.length > 500000) throw _bad;
      final j = object(jsonDecode(utf8.decode(r.bodyBytes)));
      if (r.statusCode != 200 || j['success'] != true || j['brand_id'] != b) {
        throw ApiFailure(switch (j['error']) {
          'revision_conflict' =>
            'A conta mudou. Atualize os dados antes de salvar.',
          'current_password_invalid' => 'Senha atual incorreta.',
          'password_rate' =>
            'Limite de tentativas atingido. Aguarde 15 minutos.',
          'pilot_disabled' => 'Edição ainda não habilitada para esta conta.',
          'invalid_password' => 'Confira os requisitos da nova senha.',
          'invalid_profile' => 'Confira o nome e o telefone.',
          _ =>
            r.statusCode == 401
                ? 'Sessão expirada.'
                : 'Não foi possível confirmar a operação.',
        }, status: r.statusCode);
      }
      return j;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure(
        'Não foi possível confirmar a resposta. Verifique antes de repetir.',
      );
    }
  }

  void own(Session s, AccountProfile p) {
    if (str(s.user['id']) != p.id) throw _bad;
  }

  @override
  Future<AccountSnapshot> read(Session s, String b) async {
    final r = AccountSnapshot(await request(s, b, 'read', {}));
    own(s, r.profile);
    return r;
  }

  @override
  Future<AccountProfile> save(
    Session s,
    String b,
    String revision,
    String name,
    String phone,
  ) async {
    final j = await request(s, b, 'save', {
      'scope': 'account_org',
      'revision': revision,
      'name': name,
      'phone': phone,
      'confirm': true,
    });
    if (j['scope'] != 'account_org' ||
        j['email_editable'] != false ||
        j['legacy_sessions_revoked'] != false) {
      throw _bad;
    }
    final p = AccountProfile(object(j['profile']));
    own(s, p);
    return p;
  }

  @override
  Future<PasswordReceipt> password(
    Session s,
    String b,
    String revision,
    String operation,
    String current,
    String next,
  ) async {
    final p = PasswordReceipt(
      await request(s, b, 'password', {
        'scope': 'account_org',
        'revision': revision,
        'operation_id': operation,
        'current_password': current,
        'new_password': next,
        'confirm': true,
      }),
    );
    if (p.operation != operation || p.outcome == 'unconfirmed') throw _bad;
    return p;
  }

  @override
  Future<PasswordReceipt> receipt(
    Session s,
    String b,
    String operation, {
    required bool retire,
  }) async {
    final p = PasswordReceipt(
      await request(s, b, 'receipt', {
        'operation_id': operation,
        'retire': retire,
      }),
    );
    if (p.operation != operation) throw _bad;
    return p;
  }
}
