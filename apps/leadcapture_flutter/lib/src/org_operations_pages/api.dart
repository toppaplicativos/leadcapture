import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

const mobTabs = {
  'overview': 'Visão geral',
  'dispatch': 'Despacho',
  'settings': 'Configuração',
  'couriers': 'Entregadores',
  'fleet': 'Frota',
  'deliveries': 'Corridas',
  'map': 'Mapa',
  'finance': 'Financeiro',
};
const accessAreas = {'administrative', 'stock'};
String operationId() {
  final r = Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

class AccessChange {
  const AccessChange(this.id, this.revision, this.blocked, this.operation);
  final String id, revision, operation;
  final bool blocked;
  JsonMap get body => {
    'operation_id': operation,
    'revision': revision,
    'blocked': blocked,
    'confirm': true,
  };
}

abstract interface class OrgOperationsBackend {
  Future<JsonMap> read(
    Session s,
    String brand,
    String area, {
    String tab = 'overview',
    int page = 1,
    int days = 14,
  });
  Future<JsonMap> quote(Session s, String brand, double distance, double total);
  Future<JsonMap> changeAccess(
    Session s,
    String brand,
    String area,
    AccessChange change,
  );
}

abstract interface class OrgOperationsSettingsBackend {
  Future<JsonMap> saveSettings(Session s, String brand, JsonMap operation);
}

class HttpOrgOperationsBackend
    implements OrgOperationsBackend, OrgOperationsSettingsBackend {
  HttpOrgOperationsBackend({http.Client? client, String origin = apiOrigin})
    : _client = client ?? http.Client(),
      _origin = Uri.parse(origin) {
    final local = _origin.host == '127.0.0.1' || _origin.host == 'localhost';
    if ((_origin.scheme != 'https' && !(local && _origin.scheme == 'http')) ||
        _origin.userInfo.isNotEmpty ||
        _origin.hasQuery ||
        _origin.hasFragment ||
        (_origin.path != '' && _origin.path != '/')) {
      throw ArgumentError('Origem API inválida.');
    }
  }
  final http.Client _client;
  final Uri _origin;
  Future<JsonMap> request(
    Session s,
    String brand,
    String route, {
    String method = 'GET',
    JsonMap? body,
    Map<String, String> query = const {},
  }) async {
    if (brand.isEmpty || brand.length > 64 || s.user['radar_only'] == true) {
      throw const ApiFailure('Contexto de organização inválido.');
    }
    final req =
        http.Request(
            method,
            _origin
                .resolve('/api/org-operations-native/$route')
                .replace(queryParameters: query.isEmpty ? null : query),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Accept': 'application/json',
            'Content-Type': 'application/json',
            'Authorization': 'Bearer ${s.token}',
            'x-brand-id': brand,
            'Cache-Control': 'no-store',
          });
    if (body != null) req.body = jsonEncode(body);
    try {
      final stream = await _client
          .send(req)
          .timeout(const Duration(seconds: 20));
      final bytes = <int>[];
      await for (final chunk in stream.stream.timeout(
        const Duration(seconds: 20),
      )) {
        bytes.addAll(chunk);
        if (bytes.length > 512 * 1024) {
          throw const ApiFailure('Resposta excedeu o limite.');
        }
      }
      final result = object(jsonDecode(utf8.decode(bytes)));
      if (stream.statusCode != 200) {
        final code = str(result['error']);
        throw ApiFailure(switch (code) {
          'scope_required' || 'brand_scope_required' =>
            'Acesso restrito ao proprietário da organização.',
          'module_unavailable' =>
            'Módulo indisponível para este plano ou organização.',
          'pilot_disabled' =>
            'Alterações ainda não habilitadas para esta organização.',
          'operation_conflict' || 'revision_conflict' =>
            'Acesso alterado por outra operação. Atualize os dados.',
          'principal_protected' => 'Este perfil é protegido.',
          'access_not_found' => 'Este acesso não foi encontrado.',
          _ => 'Não foi possível carregar ou confirmar a operação.',
        }, status: stream.statusCode);
      }
      if (result['success'] != true || result['brand_id'] != brand) {
        throw const ApiFailure(
          'Resposta não confirmada para esta organização.',
        );
      }
      return result;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure(
        'Conexão indisponível. A operação não foi confirmada.',
      );
    }
  }

  @override
  Future<JsonMap> read(
    Session s,
    String brand,
    String area, {
    String tab = 'overview',
    int page = 1,
    int days = 14,
  }) {
    if (!accessAreas.contains(area) &&
        (area != 'mob' || !mobTabs.containsKey(tab))) {
      throw ArgumentError('Área inválida.');
    }
    return request(
      s,
      brand,
      area == 'mob' ? 'mob/$tab' : area,
      query: {'page': '$page', 'days': '$days'},
    );
  }

  @override
  Future<JsonMap> quote(
    Session s,
    String brand,
    double distance,
    double total,
  ) async {
    final r = await request(
      s,
      brand,
      'mob-quote',
      method: 'POST',
      body: {'distance_km': distance, 'products_total': total},
    );
    final q = object(r['quote']);
    if (q['available'] is! bool) throw const ApiFailure('Cotação inválida.');
    return q;
  }

  @override
  Future<JsonMap> saveSettings(
    Session s,
    String brand,
    JsonMap operation,
  ) async {
    final r = await request(
      s,
      brand,
      'mob-settings',
      method: 'PATCH',
      body: operation,
    );
    final result = object(r['result']), cfg = object(result['settings']);
    if (result['operation_id'] != operation['operation_id'] ||
        cfg['revision'] is! String) {
      throw const ApiFailure('Recibo da configuração não confirmado.');
    }
    return cfg;
  }

  @override
  Future<JsonMap> changeAccess(
    Session s,
    String brand,
    String area,
    AccessChange change,
  ) async {
    if (!accessAreas.contains(area) ||
        !RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(change.id)) {
      throw ArgumentError('Acesso inválido.');
    }
    final r = await request(
      s,
      brand,
      '$area/${change.id}',
      method: 'PATCH',
      body: change.body,
    );
    final result = object(r['result']), item = object(result['item']);
    if (result['area'] != area ||
        result['operation_id'] != change.operation ||
        item['id'] != change.id ||
        item['blocked'] != change.blocked) {
      throw const ApiFailure('Recibo de acesso não confirmado.');
    }
    return item;
  }
}
