import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import '../backend.dart';

typedef EntryMap = Map<String, dynamic>;
String entryOperation() {
  final r = Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

class IntakeReceipt {
  const IntakeReceipt(this.operation, this.receipt);
  final String operation, receipt;
}

class IntakeLookup {
  const IntakeLookup(this.status, this.receipt);
  final String status;
  final IntakeReceipt? receipt;
}

abstract interface class IntakeMarker {
  Future<String?> read();
  Future<void> write(String operation);
  Future<void> clear();
}

class SecureIntakeMarker implements IntakeMarker {
  const SecureIntakeMarker();
  static const storage = FlutterSecureStorage();
  static const key = 'lc-public-intake-operation-v1';
  @override
  Future<String?> read() => storage.read(key: key);
  @override
  Future<void> write(String operation) =>
      storage.write(key: key, value: operation);
  @override
  Future<void> clear() => storage.delete(key: key);
}

class EntryAvailability {
  const EntryAvailability({
    required this.signup,
    required this.maintenance,
    required this.intake,
    this.signupTest = false,
  });
  final bool signup, maintenance, intake, signupTest;
}

class SignupCheckout {
  const SignupCheckout(this.url, this.operation);
  final Uri url;
  final String operation;
}

class SignupStatus {
  const SignupStatus({required this.paid, required this.ready});
  final bool paid, ready;
}

abstract interface class PublicEntryBackend {
  Future<EntryAvailability> availability();
  Future<IntakeReceipt> submitIntake(EntryMap body);
  Future<IntakeLookup> lookupIntake(String operation, {bool retire = false});
  Future<SignupCheckout> startSignup(EntryMap body);
  Future<SignupStatus> signupStatus(String sessionId);
}

class HttpPublicEntryBackend implements PublicEntryBackend {
  HttpPublicEntryBackend({http.Client? client, String origin = apiOrigin})
    : client = client ?? http.Client(),
      origin = Uri.parse(origin) {
    if (this.origin.userInfo.isNotEmpty ||
        this.origin.hasQuery ||
        this.origin.hasFragment ||
        !['', '/'].contains(this.origin.path) ||
        !(this.origin.scheme == 'https' ||
            this.origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(this.origin.host))) {
      throw ArgumentError('Origem inválida.');
    }
  }
  final http.Client client;
  final Uri origin;
  Future<EntryMap> call(String path, [EntryMap? data]) async {
    final req =
        http.Request(data == null ? 'GET' : 'POST', origin.resolve(path))
          ..followRedirects = false
          ..headers.addAll({
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            'Cache-Control': 'no-store',
          });
    if (data != null) req.body = jsonEncode(data);
    final stream = await client.send(req).timeout(const Duration(seconds: 18));
    final collected = BytesBuilder(copy: false);
    await for (final chunk in stream.stream.timeout(
      const Duration(seconds: 18),
    )) {
      if (collected.length + chunk.length > 65536) {
        throw const ApiFailure('Resposta inválida.');
      }
      collected.add(chunk);
    }
    final r = http.Response.bytes(
      collected.takeBytes(),
      stream.statusCode,
      headers: stream.headers,
    );
    EntryMap j;
    try {
      j = EntryMap.from(jsonDecode(utf8.decode(r.bodyBytes)) as Map);
    } catch (_) {
      throw const ApiFailure('Serviço indisponível.');
    }
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw ApiFailure(switch (j['error']) {
        'required_fields' => 'Preencha os dados obrigatórios.',
        'invalid_phone' => 'Confira o telefone.',
        'invalid_email' => 'Confira o e-mail.',
        'operation_conflict' =>
          'A tentativa anterior possui outros dados. Não reenvie automaticamente.',
        'intake_disabled' => 'O cadastro de marcas ainda não está disponível.',
        'signup_disabled' => 'Ativação de plano indisponível no momento.',
        'signup_test_disabled' => 'Checkout nativo ainda em homologação.',
        'quote_changed' => 'O plano mudou. Revise o valor antes de continuar.',
        _ => 'Não foi possível confirmar a operação.',
      }, status: r.statusCode);
    }
    return j;
  }

  @override
  Future<EntryAvailability> availability() async {
    final status = await call('/api/public/platform-status');
    final s = status['status'];
    if (s is! Map ||
        s['maintenance_mode'] is! bool ||
        s['signup_enabled'] is! bool ||
        s['public_signup'] is! bool) {
      throw const ApiFailure('Disponibilidade não confirmada.');
    }
    var intake = false, signupTest = false;
    try {
      intake =
          (await call(
            '/api/public/native-brand-onboarding/availability',
          ))['enabled'] ==
          true;
    } catch (_) {}
    try {
      final x = await call('/api/public/native-signup/availability');
      signupTest = x['enabled'] == true && x['mode'] == 'test';
    } catch (_) {}
    return EntryAvailability(
      signup: s['signup_enabled'] == true && s['public_signup'] == true,
      maintenance: s['maintenance_mode'] == true,
      intake: intake,
      signupTest: signupTest,
    );
  }

  @override
  Future<IntakeReceipt> submitIntake(EntryMap body) async {
    final j = await call('/api/public/native-brand-onboarding', body);
    final receipt = j['receipt'];
    if (j['success'] != true ||
        j['status'] != 'received' ||
        j['operation_id'] != body['operation_id'] ||
        receipt is! String ||
        !RegExp(r'^[0-9a-f-]{36}$').hasMatch(receipt)) {
      throw const ApiFailure('Recebimento não confirmado.');
    }
    return IntakeReceipt(j['operation_id'] as String, receipt);
  }

  @override
  Future<IntakeLookup> lookupIntake(
    String operation, {
    bool retire = false,
  }) async {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(operation)) {
      throw const ApiFailure('Tentativa inválida.');
    }
    final j = await call('/api/public/native-brand-onboarding/receipt', {
      'operation_id': operation,
      'retire': retire,
    });
    final status = j['status'];
    if (j['success'] != true ||
        j['operation_id'] != operation ||
        !['received', 'retired', 'unknown'].contains(status)) {
      throw const ApiFailure('Recibo não confirmado.');
    }
    if (status == 'received') {
      final r = j['receipt'];
      if (r is! String || !RegExp(r'^[a-f0-9-]{36}$').hasMatch(r)) {
        throw const ApiFailure('Recibo inválido.');
      }
      return IntakeLookup(status, IntakeReceipt(operation, r));
    }
    if (j['receipt'] != null) throw const ApiFailure('Recibo inválido.');
    return IntakeLookup(status as String, null);
  }

  @override
  Future<SignupCheckout> startSignup(EntryMap body) async {
    final j = await call('/api/public/native-signup/start', body);
    if (j['operation_id'] != body['operation_id'] ||
        j['mode'] != 'test' ||
        j['checkout_url'] is! String) {
      throw const ApiFailure('Checkout não confirmado.');
    }
    final u = Uri.tryParse(j['checkout_url'] as String);
    // Only hosted Stripe checkout, not supplied redirect, not embedded card.
    if (u == null ||
        u.scheme != 'https' ||
        u.host != 'checkout.stripe.com' ||
        u.userInfo.isNotEmpty ||
        u.hasPort && u.port != 443 ||
        !u.path.startsWith('/c/pay/')) {
      throw const ApiFailure('Endereço do checkout não confirmado.');
    }
    return SignupCheckout(u, j['operation_id'] as String);
  }

  @override
  Future<SignupStatus> signupStatus(String id) async {
    if (!RegExp(r'^cs_[a-zA-Z0-9_]{10,255}$').hasMatch(id)) {
      throw const ApiFailure('Identificador inválido.');
    }
    final j = await call(
      '/api/public/native-signup/status/${Uri.encodeComponent(id)}',
    );
    if (j['mode'] != 'test' ||
        j['paid'] is! bool ||
        j['ready'] is! bool ||
        j.containsKey('token') ||
        j.containsKey('user')) {
      throw const ApiFailure('Confirmação não verificada.');
    }
    return SignupStatus(paid: j['paid'] as bool, ready: j['ready'] as bool);
  }
}
