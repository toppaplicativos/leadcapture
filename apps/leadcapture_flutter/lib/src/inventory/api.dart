import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../backend.dart';
import '../workspace/api.dart';
import '../orders/operations.dart' show OrderOperationMarker;

abstract interface class InventoryBackend {
  Future<JsonMap> get(
    Session s,
    String brand,
    String path, [
    Map<String, String>? params,
  ]);
  Future<JsonMap> post(Session s, String brand, String path, JsonMap body);
}

class HttpInventoryBackend implements InventoryBackend {
  HttpInventoryBackend({http.Client? client, String origin = apiOrigin})
    : client = client ?? http.Client(),
      origin = Uri.parse(origin) {
    if ((this.origin.scheme != 'https' &&
            !(this.origin.scheme == 'http' &&
                ['127.0.0.1', 'localhost'].contains(this.origin.host))) ||
        this.origin.userInfo.isNotEmpty ||
        this.origin.hasQuery ||
        this.origin.hasFragment ||
        !['', '/'].contains(this.origin.path)) {
      throw ArgumentError('Origem inválida');
    }
  }
  final http.Client client;
  final Uri origin;
  Future<JsonMap> request(
    Session s,
    String b,
    String path,
    String method, {
    Map<String, String>? params,
    JsonMap? body,
  }) async {
    if (b.isEmpty || !RegExp(r'^(/[a-zA-Z0-9_-]+)*$').hasMatch(path)) {
      throw const ApiFailure('Consulta inválida.');
    }
    try {
      final req =
          http.Request(
              method,
              origin
                  .resolve('/api/inventory-native$path')
                  .replace(queryParameters: params),
            )
            ..followRedirects = false
            ..headers.addAll({
              'Accept': 'application/json',
              'Authorization': 'Bearer ${s.token}',
              'x-brand-id': b,
            });
      if (body != null) {
        req.headers['Content-Type'] = 'application/json';
        req.body = jsonEncode(body);
      }
      final r = await http.Response.fromStream(
        await client.send(req).timeout(const Duration(seconds: 20)),
      ).timeout(const Duration(seconds: 10));
      final j = object(jsonDecode(r.body));
      if (r.statusCode != 200 || j['success'] != true || j['brand_id'] != b) {
        throw ApiFailure(switch (j['error']) {
          'revision_conflict' => 'O saldo mudou. Consulte e revise novamente.',
          'reconciliation_required' =>
            'As fontes de estoque precisam de conferência.',
          'stock_reconciliation_required' =>
            'As fontes de estoque precisam de conferência.',
          'reserved_or_unchanged' =>
            'A quantidade viola uma reserva ou não altera o saldo.',
          'specialized_product' =>
            'Esta oferta exige a gestão especializada do estoque.',
          'pilot_disabled' => 'Movimentação não habilitada para este produto.',
          'invalid_movement' => 'Confira a quantidade e o motivo.',
          'operation_conflict' => 'Tentativa já encerrada; consulte o recibo.',
          _ =>
            r.statusCode == 401
                ? 'Sua sessão expirou.'
                : r.statusCode == 403
                ? 'Acesso indisponível nesta organização.'
                : 'Estoque indisponível. Tente novamente.',
        }, status: r.statusCode);
      }
      return j;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure(
        'Não foi possível confirmar a consulta. Confira sua conexão.',
      );
    }
  }

  @override
  Future<JsonMap> get(
    Session s,
    String b,
    String path, [
    Map<String, String>? params,
  ]) => request(s, b, path, 'GET', params: params);
  @override
  Future<JsonMap> post(Session s, String b, String path, JsonMap body) =>
      request(s, b, path, 'POST', body: body);
}

class InventoryMarker implements OrderOperationMarker {
  const InventoryMarker();
  static const storage = FlutterSecureStorage();
  String key(Session s, String b) {
    final u = str(s.user['id']);
    if (u.isEmpty || b.isEmpty) throw StateError('Identidade indisponível');
    return 'native-inventory-op:${Uri.encodeComponent(u)}:${Uri.encodeComponent(b)}';
  }

  @override
  Future<String?> read(Session s, String b) => storage.read(key: key(s, b));
  @override
  Future<void> put(Session s, String b, String id) =>
      storage.write(key: key(s, b), value: id);
  @override
  Future<void> clear(Session s, String b) => storage.delete(key: key(s, b));
}
