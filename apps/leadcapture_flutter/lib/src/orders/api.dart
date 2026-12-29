import 'dart:convert';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

abstract interface class OrdersBackend {
  Future<JsonMap> list(Session s, String brand, Map<String, String> filters);
  Future<JsonMap> detail(Session s, String brand, String id);
}

class HttpOrdersBackend implements OrdersBackend {
  HttpOrdersBackend({http.Client? client, String origin = apiOrigin})
    : client = client ?? http.Client(),
      origin = Uri.parse(origin) {
    if ((this.origin.scheme != 'https' &&
            !(this.origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(this.origin.host))) ||
        this.origin.userInfo.isNotEmpty ||
        this.origin.hasQuery ||
        this.origin.hasFragment ||
        !['', '/'].contains(this.origin.path)) {
      throw ArgumentError('Origem inválida');
    }
  }
  final http.Client client;
  final Uri origin;
  Future<JsonMap> get(
    Session s,
    String b,
    String path, [
    Map<String, String>? filters,
  ]) async {
    if (b.isEmpty) throw const ApiFailure('Selecione uma organização.');
    try {
      final req =
          http.Request(
              'GET',
              origin.resolve(path).replace(queryParameters: filters),
            )
            ..followRedirects = false
            ..headers.addAll({
              'Accept': 'application/json',
              'Authorization': 'Bearer ${s.token}',
              'x-brand-id': b,
            });
      final r = await http.Response.fromStream(
        await client.send(req).timeout(const Duration(seconds: 20)),
      ).timeout(const Duration(seconds: 10));
      final j = object(jsonDecode(r.body));
      if (r.statusCode != 200 || j['success'] != true || j['brand_id'] != b) {
        throw ApiFailure(
          r.statusCode == 401
              ? 'Sua sessão expirou.'
              : r.statusCode == 403
              ? 'Acesso indisponível nesta organização.'
              : r.statusCode == 404
              ? 'Pedido não encontrado.'
              : 'Não foi possível carregar os pedidos.',
          status: r.statusCode,
        );
      }
      return j;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure('Confira sua conexão e tente novamente.');
    }
  }

  @override
  Future<JsonMap> list(
    Session s,
    String brand,
    Map<String, String> filters,
  ) async {
    final j = await get(s, brand, '/api/orders-native', filters);
    if (j['page'].toString() != filters['page'] ||
        object(j['period'])['days'].toString() != filters['days'] ||
        object(j['period'])['zone'] != filters['zone'] ||
        j['orders'] is! List) {
      throw const ApiFailure('A consulta não foi confirmada.');
    }
    return j;
  }

  @override
  Future<JsonMap> detail(Session s, String brand, String id) async {
    if (!RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(id)) {
      throw const ApiFailure('Identificador inválido.');
    }
    final j = await get(s, brand, '/api/orders-native/$id');
    if (object(j['order'])['id'] != id) {
      throw const ApiFailure('O pedido não foi confirmado.');
    }
    return j;
  }
}
