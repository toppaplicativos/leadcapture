import 'dart:convert';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

abstract interface class StoreSettingsBackend {
  Future<JsonMap> get(Session session, String brand, String path);
  Future<JsonMap> save(
    Session session,
    String brand,
    String path,
    JsonMap body,
  );
}

class HttpStoreSettingsBackend implements StoreSettingsBackend {
  HttpStoreSettingsBackend({http.Client? client, String origin = apiOrigin})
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
  Future<JsonMap> _request(
    Session session,
    String brand,
    String path,
    String method, [
    JsonMap? body,
  ]) async {
    if (brand.isEmpty ||
        !RegExp(
          r'^/(stores(/[a-zA-Z0-9_-]+(/(identity|preferences))?)?|payments)$',
        ).hasMatch(path)) {
      throw const ApiFailure('Consulta inválida.');
    }
    try {
      final request =
          http.Request(
              method,
              origin.resolve('/api/store-settings-native$path'),
            )
            ..followRedirects = false
            ..headers.addAll({
              'Accept': 'application/json',
              'Authorization': 'Bearer ${session.token}',
              'x-brand-id': brand,
              'Cache-Control': 'no-store',
            });
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      final r = await http.Response.fromStream(
        await client.send(request).timeout(const Duration(seconds: 20)),
      ).timeout(const Duration(seconds: 10));
      final j = object(jsonDecode(r.body));
      if (r.statusCode != 200 ||
          j['success'] != true ||
          j['brand_id'] != brand) {
        throw ApiFailure(switch (j['error']) {
          'revision_conflict' =>
            'As configurações mudaram em outra sessão. Recarregue antes de salvar.',
          'pilot_disabled' => 'Edição ainda não habilitada nesta organização.',
          'invalid_image' =>
            'Use uma URL pública HTTPS ou uma imagem pública da loja.',
          'invalid_color' => 'Use uma cor hexadecimal, por exemplo #315443.',
          'invalid_phone' => 'Informe um telefone válido com DDD.',
          'invalid_field' ||
          'invalid_input' => 'Confira os campos preenchidos.',
          'brand_reconciliation_required' =>
            'A identidade legada precisa de conferência.',
          'payment_schema_unavailable' =>
            'O módulo de pagamentos precisa de configuração.',
          _ =>
            r.statusCode == 401
                ? 'Sua sessão expirou.'
                : r.statusCode == 403
                ? 'Acesso indisponível nesta organização.'
                : 'Não foi possível confirmar a configuração.',
        }, status: r.statusCode);
      }
      return j;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure(
        'Conexão interrompida. Consulte a configuração antes de tentar novamente.',
      );
    }
  }

  @override
  Future<JsonMap> get(Session s, String b, String p) =>
      _request(s, b, p, 'GET');
  @override
  Future<JsonMap> save(Session s, String b, String p, JsonMap body) =>
      _request(s, b, p, 'POST', body);
}
