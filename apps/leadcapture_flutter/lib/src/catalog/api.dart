import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../backend.dart';
import '../workspace/api.dart';
import '../orders/operations.dart' show OrderOperationMarker;

abstract interface class CatalogBackend {
  Future<JsonMap> get(
    Session s,
    String brand,
    String path, [
    Map<String, String>? params,
  ]);
  Future<JsonMap> post(Session s, String brand, String path, JsonMap body);
}

class HttpCatalogBackend implements CatalogBackend {
  HttpCatalogBackend({http.Client? client, String origin = apiOrigin})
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
                  .resolve('/api/catalog-native$path')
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
          'revision_conflict' => 'O rascunho mudou. Atualize antes de editar.',
          'category_unavailable' =>
            'A categoria não está disponível nesta organização.',
          'specialized_product' =>
            'Este produto tem vínculos ou estoque. Use a gestão especializada.',
          'pilot_disabled' =>
            'Edição nativa ainda não habilitada nesta organização.',
          'invalid_input' => 'Confira os campos e valores.',
          'invalid_presentation' =>
            'Confira apresentação, formato e preços por quantidade.',
          'invalid_media' =>
            'Uma foto não pôde ser processada. Use JPEG, PNG ou WebP.',
          'media_unavailable' => 'A galeria mudou. Atualize antes de editar.',
          'operation_conflict' =>
            'Operação já encerrada; consulte o resultado.',
          _ =>
            r.statusCode == 401
                ? 'Sua sessão expirou.'
                : r.statusCode == 403
                ? 'Acesso indisponível nesta organização.'
                : 'Catálogo indisponível. Tente novamente.',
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

class CatalogMarker implements OrderOperationMarker {
  const CatalogMarker();
  static const storage = FlutterSecureStorage();
  String key(Session s, String b) {
    final u = str(s.user['id']);
    if (u.isEmpty || b.isEmpty) throw StateError('Identidade indisponível');
    return 'native-catalog-op:${Uri.encodeComponent(u)}:${Uri.encodeComponent(b)}';
  }

  @override
  Future<String?> read(Session s, String b) => storage.read(key: key(s, b));
  @override
  Future<void> put(Session s, String b, String id) =>
      storage.write(key: key(s, b), value: id);
  @override
  Future<void> clear(Session s, String b) => storage.delete(key: key(s, b));
}
