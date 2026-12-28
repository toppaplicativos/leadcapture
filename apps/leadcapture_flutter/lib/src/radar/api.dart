import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../backend.dart';
import '../workspace/api.dart';

LatLng? coordinates(dynamic lat, dynamic lng) {
  if (lat == null ||
      lng == null ||
      str(lat).trim().isEmpty ||
      str(lng).trim().isEmpty) {
    return null;
  }
  final a = double.tryParse(str(lat)), b = double.tryParse(str(lng));
  if (a == null ||
      b == null ||
      !a.isFinite ||
      !b.isFinite ||
      a.abs() > 90 ||
      b.abs() > 180) {
    return null;
  }
  return LatLng(a, b);
}

int number(dynamic n) => int.tryParse(str(n)) ?? 0;

class RadarPlace {
  const RadarPlace(this.label, this.point);
  final String label;
  final LatLng point;
  static RadarPlace? from(JsonMap j) {
    final p = coordinates(j['latitude'], j['longitude']);
    final label = str(j['label']);
    return p == null || label.isEmpty ? null : RadarPlace(label, p);
  }
}

class RadarFilters {
  const RadarFilters({
    this.radius = 3000,
    this.limit = 20,
    this.rating = 0,
    this.reviews = 0,
    this.newOnly = false,
    this.phone = false,
    this.website = false,
  });
  final int radius, limit, reviews;
  final double rating;
  final bool newOnly, phone, website;
  factory RadarFilters.from(JsonMap j) => RadarFilters(
    radius: (((double.tryParse(str(j['radius'])) ?? 3) * 1000).round()).clamp(
      100,
      50000,
    ),
    limit: (number(j['maxResults']) == 0 ? 20 : number(j['maxResults'])).clamp(
      1,
      40,
    ),
    rating: (double.tryParse(str(j['minRating'])) ?? 0).clamp(0, 5).toDouble(),
    reviews: number(j['minReviews']).clamp(0, 10000),
    newOnly: j['onlyUncaptured'] == true || j['statusFilter'] == 'new',
    phone: j['hasPhoneFilter'] == true,
    website: j['hasWebsiteFilter'] == true,
  );
  JsonMap get params => {
    'radius': radius,
    'maxResults': limit,
    'minRating': rating,
    'minReviews': reviews,
    'onlyUncaptured': newOnly,
    'hasPhone': phone,
    'hasWebsite': website,
  };
  JsonMap get saved => {
    'radius': radius / 1000,
    'maxResults': limit,
    'minRating': rating,
    'minReviews': reviews,
    'onlyUncaptured': newOnly,
    'hasPhoneFilter': phone,
    'hasWebsiteFilter': website,
  };
}

class RadarProspect {
  RadarProspect(JsonMap raw) : data = Map.unmodifiable(raw);
  final JsonMap data;
  String get id => str(data['placeId'] ?? data['id']);
  String get name => str(data['name'], 'Empresa');
  String get address => str(data['address']);
  String get phone => str(data['phone']);
  String get website => str(data['website']);
  String get category => str(data['category']);
  double get rating => double.tryParse(str(data['rating'])) ?? 0;
  int get reviews => number(data['reviews']);
  LatLng? get point => coordinates(
    object(data['location'])['latitude'],
    object(data['location'])['longitude'],
  );
  bool get captured => data['captureStatus'] == 'captured';
  RadarProspect markCaptured() =>
      RadarProspect({...data, 'captureStatus': 'captured'});
}

class RadarResult {
  const RadarResult(this.items, this.filtered, this.stale);
  final List<RadarProspect> items;
  final int filtered;
  final bool stale;
}

class CaptureReceipt {
  const CaptureReceipt(
    this.created,
    this.existing,
    this.unconfirmed,
    this.validation,
    this.confirmedIds,
  );
  final int created, existing, unconfirmed, validation;
  final Set<String> confirmedIds;
}

abstract interface class RadarBackend {
  Future<JsonMap> restore(Session session, String brand);
  Future<List<RadarPlace>> locations(
    Session session,
    String brand,
    String query,
  );
  Future<RadarResult> explore(
    Session session,
    String brand,
    String query,
    LatLng point,
    RadarFilters filters,
  );
  Future<CaptureReceipt> capture(
    Session session,
    String brand,
    String query,
    String location,
    RadarFilters filters,
    List<RadarProspect> selected, {
    required bool validate,
  });
}

abstract interface class RadarPreferenceStore {
  Future<JsonMap?> read(Session s, String brand);
  Future<void> write(Session s, String brand, JsonMap state);
}

class SecureRadarPreferenceStore implements RadarPreferenceStore {
  const SecureRadarPreferenceStore();
  static const _storage = FlutterSecureStorage();
  String _key(Session s, String b) =>
      'lc.radar.v1.${Uri.encodeComponent(str(s.user['id']))}.${Uri.encodeComponent(b)}';
  @override
  Future<JsonMap?> read(Session s, String b) async {
    final v = await _storage.read(key: _key(s, b));
    return v == null ? null : object(v);
  }

  @override
  Future<void> write(Session s, String b, JsonMap state) =>
      _storage.write(key: _key(s, b), value: jsonEncode(state));
}

class HttpRadarBackend implements RadarBackend {
  HttpRadarBackend({http.Client? client, String origin = apiOrigin})
    : _client = client ?? http.Client(),
      _origin = Uri.parse(origin) {
    if ((_origin.scheme != 'https' &&
            !(_origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(_origin.host))) ||
        _origin.userInfo.isNotEmpty ||
        _origin.hasQuery ||
        _origin.hasFragment ||
        !['', '/'].contains(_origin.path)) {
      throw ArgumentError('Origem API inválida');
    }
  }
  final http.Client _client;
  final Uri _origin;
  Future<JsonMap> _request(
    Session s,
    String brand,
    String path, {
    JsonMap? body,
    Map<String, String>? query,
    bool scope = true,
  }) async {
    if (brand.isEmpty) throw const ApiFailure('Organização não confirmada.');
    final request =
        http.Request(
            body == null ? 'GET' : 'POST',
            _origin.resolve(path).replace(queryParameters: query),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Accept': 'application/json',
            'Content-Type': 'application/json',
            'Authorization': 'Bearer ${s.token}',
            'x-brand-id': brand,
          });
    if (body != null) request.body = jsonEncode(body);
    try {
      final response = await http.Response.fromStream(
        await _client.send(request).timeout(const Duration(seconds: 40)),
      ).timeout(const Duration(seconds: 40));
      final j = object(jsonDecode(response.body));
      if (response.statusCode < 200 ||
          response.statusCode >= 300 ||
          j['success'] == false) {
        throw ApiFailure(switch (response.statusCode) {
          401 => 'Sessão expirada. Entre novamente.',
          403 => 'Acesso à organização ou ao Radar indisponível.',
          429 => 'Limite atingido. Aguarde ou reduza a seleção.',
          404 => 'Servidor do Radar ainda não atualizado.',
          _ => 'Não foi possível concluir a solicitação.',
        }, status: response.statusCode);
      }
      if (scope && str(j['brand_id']) != brand) {
        throw const ApiFailure('Organização divergente na resposta.');
      }
      return j;
    } on ApiFailure {
      rethrow;
    } on TimeoutException {
      throw const ApiFailure('Tempo de resposta excedido.');
    } catch (_) {
      throw const ApiFailure('Não foi possível conectar ao Radar.');
    }
  }

  @override
  Future<JsonMap> restore(Session s, String b) async => object(
    (await _request(
      s,
      b,
      '/api/brands/${Uri.encodeComponent(b)}/search-state',
      scope: false,
    ))['state'],
  );
  @override
  Future<List<RadarPlace>> locations(Session s, String b, String q) async {
    final j = await _request(
      s,
      b,
      '/api/leads/radar-location',
      query: {'q': q, 'limit': '6'},
    );
    if (j['locations'] is! List) {
      throw const ApiFailure('Locais não confirmados.');
    }
    return objects(
      j['locations'],
    ).map(RadarPlace.from).whereType<RadarPlace>().toList();
  }

  @override
  Future<RadarResult> explore(
    Session s,
    String b,
    String q,
    LatLng p,
    RadarFilters f,
  ) async {
    final j = await _request(
      s,
      b,
      '/api/leads/radar-explore',
      body: {
        'query': q,
        'latitude': p.latitude,
        'longitude': p.longitude,
        ...f.params,
      },
    );
    if (j['success'] != true ||
        j['leads'] is! List ||
        number(j['radius']) != f.radius) {
      throw const ApiFailure('Resultado não confirmado.');
    }
    final c = object(j['center']);
    if (coordinates(c['latitude'], c['longitude']) != p ||
        (j['leads'] as List).length > f.limit) {
      throw const ApiFailure('Área divergente na resposta.');
    }
    final items = <String, RadarProspect>{};
    var outside = 0;
    const distance = Distance(calculator: Haversine());
    for (final row in objects(j['leads'])) {
      final item = RadarProspect(row);
      final position = item.point;
      if (position == null ||
          distance.as(LengthUnit.Meter, p, position) > f.radius + 1) {
        outside++;
        continue;
      }
      if (item.id.isNotEmpty) items[item.id] = item;
    }
    return RadarResult(
      items.values.toList(),
      number(j['filteredOut']) + outside,
      j['stale'] == true,
    );
  }

  @override
  Future<CaptureReceipt> capture(
    Session s,
    String b,
    String q,
    String l,
    RadarFilters f,
    List<RadarProspect> selected, {
    required bool validate,
  }) async {
    final ids = selected.map((x) => x.id).toSet();
    if (ids.length != selected.length || ids.isEmpty || ids.length > 40) {
      throw const ApiFailure('Seleção inválida.');
    }
    final j = await _request(
      s,
      b,
      '/api/leads/radar-capture',
      body: {
        'mode': 'crm_only',
        'validateWhatsApp': validate,
        'query': q,
        'location': l,
        'radius': f.radius,
        'leads': selected.map((e) => e.data).toList(),
      },
    );
    if (j['success'] != true ||
        j['mode'] != 'crm_only' ||
        object(j['automation'])['enabled'] != false ||
        j['distribution_queued'] != 0 ||
        number(j['total']) != ids.length ||
        j['results'] is! List) {
      throw const ApiFailure('Recibo não confirmado.');
    }
    final results = objects(j['results']);
    final seen = <String>{}, confirmed = <String>{};
    var created = 0, existing = 0, unknown = 0;
    for (final r in results) {
      final id = str(r['place_id']);
      if (!ids.contains(id) || !seen.add(id)) {
        throw const ApiFailure('Recibo divergente.');
      }
      switch (r['status']) {
        case 'created':
          created++;
          confirmed.add(id);
        case 'existing':
          existing++;
          confirmed.add(id);
        case 'unconfirmed':
          unknown++;
        default:
          throw const ApiFailure('Estado de captura desconhecido.');
      }
    }
    if (seen.length != ids.length ||
        created != number(j['created']) ||
        (!validate && number(j['validation_queued']) != 0)) {
      throw const ApiFailure('Recibo incompleto.');
    }
    return CaptureReceipt(
      created,
      existing,
      unknown,
      number(j['validation_queued']),
      confirmed,
    );
  }
}
