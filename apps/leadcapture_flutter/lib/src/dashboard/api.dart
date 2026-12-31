import 'dart:convert';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

class DashboardModule {
  DashboardModule(JsonMap raw)
    : state = str(raw['state'], 'unavailable'),
      data = object(raw['data']);
  final String state;
  final JsonMap data;
  bool get available => state == 'available';
  int? count(String key) {
    if (!available) return null;
    final v = data[key];
    final n = int.tryParse(str(v));
    return n != null && n >= 0 && n <= 9007199254740991 ? n : null;
  }

  List<JsonMap> rows(String key) => available ? objects(data[key]) : [];
  String get reason => state == 'disabled'
      ? 'Módulo indisponível no plano'
      : 'Dados indisponíveis';
}

class DashboardSnapshot {
  DashboardSnapshot(JsonMap raw)
    : brand = str(raw['brand_id']),
      period = object(raw['period']),
      asOf = str(raw['as_of']),
      modules = object(raw['modules']);
  final String brand, asOf;
  final JsonMap period, modules;
  DashboardModule module(String k) => DashboardModule(object(modules[k]));
  bool get partial =>
      modules.values.any((v) => object(v)['state'] == 'unavailable');
}

abstract interface class DashboardBackend {
  Future<DashboardSnapshot> snapshot(
    Session s,
    String brand,
    int days,
    String zone,
  );
}

class HttpDashboardBackend implements DashboardBackend {
  HttpDashboardBackend({http.Client? client, String origin = apiOrigin})
    : _client = client ?? http.Client(),
      _origin = Uri.parse(origin) {
    if ((_origin.scheme != 'https' &&
            !(_origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(_origin.host))) ||
        _origin.userInfo.isNotEmpty ||
        _origin.hasQuery ||
        _origin.hasFragment ||
        !['', '/'].contains(_origin.path)) {
      throw ArgumentError('Origem inválida');
    }
  }
  final http.Client _client;
  final Uri _origin;
  @override
  Future<DashboardSnapshot> snapshot(
    Session s,
    String brand,
    int days,
    String zone,
  ) async {
    if (brand.isEmpty) throw const ApiFailure('Selecione uma organização.');
    final req =
        http.Request(
            'GET',
            _origin
                .resolve('/api/dashboard-native')
                .replace(queryParameters: {'days': '$days', 'zone': zone}),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Accept': 'application/json',
            'Authorization': 'Bearer ${s.token}',
            'x-brand-id': brand,
          });
    try {
      final response = await http.Response.fromStream(
        await _client.send(req).timeout(const Duration(seconds: 20)),
      ).timeout(const Duration(seconds: 10));
      final j = object(jsonDecode(response.body)), p = object(j['period']);
      if (response.statusCode != 200 ||
          j['success'] != true ||
          j['brand_id'] != brand ||
          p['days'] != days ||
          p['zone'] != zone) {
        throw ApiFailure(
          response.statusCode == 401
              ? 'Sua sessão expirou.'
              : response.statusCode == 403
              ? 'Acesso indisponível nesta organização.'
              : 'Não foi possível verificar os indicadores.',
          status: response.statusCode,
        );
      }
      return DashboardSnapshot(j);
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure(
        'Não foi possível carregar o painel. Confira a conexão.',
      );
    }
  }
}

class DashboardAnalysisLaunch {
  const DashboardAnalysisLaunch(this.session, this.brand, this.prompt);
  final Session session;
  final String brand, prompt;
}
