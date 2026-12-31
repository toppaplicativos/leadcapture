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

class RadarDraft {
  const RadarDraft(this.placeId, this.name, this.text);
  final String placeId, name, text;
}

class CaptureReceipt {
  const CaptureReceipt(
    this.created,
    this.existing,
    this.unconfirmed,
    this.validation,
    this.confirmedIds, {
    this.drafts = const [],
  });
  final int created, existing, unconfirmed, validation;
  final Set<String> confirmedIds;
  final List<RadarDraft> drafts;
}

class RadarOperation {
  const RadarOperation(
    this.id,
    this.status,
    this.placeIds,
    this.receipt, {
    this.validationUncertain = false,
  });
  final String id, status;
  final Set<String> placeIds;
  final CaptureReceipt? receipt;
  final bool validationUncertain;
  bool get blocking => status == 'running' || status == 'review';
}

class RadarOperationsSnapshot {
  const RadarOperationsSnapshot(
    this.operation,
    this.unresolved, {
    this.recent = const [],
  });
  final RadarOperation? operation, unresolved;
  final List<RadarOperation> recent;
}

class RadarAutoPolicy {
  const RadarAutoPolicy(this.runId, this.limit);
  final String runId;
  final int limit;
  JsonMap get data => {'runId': runId, 'limit': limit};
}

abstract interface class RadarOperationStore {
  Future<String?> read(Session s, String brand);
  Future<void> put(Session s, String brand, String operationId);
  Future<void> clear(Session s, String brand);
}

class SecureRadarOperationStore implements RadarOperationStore {
  const SecureRadarOperationStore();
  static const _storage = FlutterSecureStorage();
  String _key(Session s, String brand) {
    final account = str(s.user['id']).trim();
    if (account.isEmpty || brand.trim().isEmpty) {
      throw const ApiFailure('Identidade da organização não confirmada.');
    }
    return 'lc.radar.operation.v2.${Uri.encodeComponent(account)}.${Uri.encodeComponent(brand)}';
  }

  @override
  Future<String?> read(Session s, String brand) =>
      _storage.read(key: _key(s, brand));
  @override
  Future<void> put(Session s, String brand, String operationId) =>
      _storage.write(key: _key(s, brand), value: operationId);
  @override
  Future<void> clear(Session s, String brand) =>
      _storage.delete(key: _key(s, brand));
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
  Future<RadarOperation> capture(
    Session session,
    String brand,
    String query,
    String location,
    RadarFilters filters,
    List<RadarProspect> selected, {
    required bool validate,
    required String operationId,
    RadarAutoPolicy? auto,
    String? draftTemplate,
  });
  Future<RadarOperationsSnapshot> operations(
    Session s,
    String brand, {
    String? operationId,
  });
  Future<RadarOperation> closeOperation(
    Session s,
    String brand,
    String operationId, {
    required bool acknowledge,
  });
}

abstract interface class RadarPreferenceStore {
  Future<JsonMap?> read(Session s, String brand);
  Future<void> write(Session s, String brand, JsonMap state);
}

class SecureRadarPreferenceStore implements RadarPreferenceStore {
  const SecureRadarPreferenceStore();
  static const _storage = FlutterSecureStorage();
  String _key(Session s, String b) {
    final account = str(s.user['id']).trim();
    if (account.isEmpty || b.isEmpty) {
      throw const ApiFailure('Identidade não confirmada.');
    }
    return 'lc.radar.v1.${Uri.encodeComponent(account)}.${Uri.encodeComponent(b)}';
  }

  @override
  Future<JsonMap?> read(Session s, String b) async {
    final v = await _storage.read(key: _key(s, b));
    return v == null ? null : object(v);
  }

  @override
  Future<void> write(Session s, String b, JsonMap state) =>
      _storage.write(key: _key(s, b), value: jsonEncode(state));
}

// Empty by default. A staging build explicitly selects the independent engine.
const radarPilotUrl = String.fromEnvironment('RADAR_PILOT_URL');
const radarPilotLogin = bool.fromEnvironment(
  'RADAR_PILOT_LOGIN',
  defaultValue: false,
);

/// A restricted Edge token never enters the full organization session store.
class SecureRadarSessionStore implements SessionStore {
  const SecureRadarSessionStore();
  static const _storage = FlutterSecureStorage();
  static const _key = 'leadcapture.flutter.radar-only.session.v1';
  @override
  Future<String?> read() => _storage.read(key: _key);
  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);
  @override
  Future<void> clear() => _storage.delete(key: _key);
}

class RadarJob {
  RadarJob(JsonMap raw)
    : id = str(raw['job_id']),
      status = str(raw['status']),
      query = str(raw['query']),
      location = str(raw['location_label']),
      runAt = DateTime.tryParse(str(raw['run_at']))?.toLocal(),
      limit = number(raw['max_results']),
      result = object(raw['result']),
      errorCode = str(raw['error_code']) {
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(id) ||
        ![
          'scheduled',
          'running',
          'completed',
          'review',
          'failed',
          'cancelled',
          'expired',
        ].contains(status) ||
        query.isEmpty ||
        location.isEmpty ||
        runAt == null ||
        limit < 1 ||
        limit > 20) {
      throw const ApiFailure('Agendamento não confirmado.');
    }
  }
  final String id, status, query, location, errorCode;
  final DateTime? runAt;
  final int limit;
  final JsonMap result;
  bool get cancellable => status == 'scheduled';
  int get created => number(result['created']);
}

class HttpRadarBackend implements RadarBackend {
  HttpRadarBackend({
    http.Client? client,
    String origin = apiOrigin,
    String pilotUrl = radarPilotUrl,
    bool pilotLogin = radarPilotLogin,
  }) : _client = client ?? http.Client(),
       _origin = Uri.parse(origin),
       _pilot = pilotUrl.isEmpty ? null : Uri.parse(pilotUrl),
       _pilotLogin = pilotLogin {
    if ((_origin.scheme != 'https' &&
            !(_origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(_origin.host))) ||
        _origin.userInfo.isNotEmpty ||
        _origin.hasQuery ||
        _origin.hasFragment ||
        !['', '/'].contains(_origin.path)) {
      throw ArgumentError('Origem API inválida');
    }
    final pilot = _pilot;
    if (pilot != null &&
        ((pilot.scheme != 'https' ||
                    !RegExp(
                      r'^[a-z0-9]+\.supabase\.co$',
                    ).hasMatch(pilot.host)) &&
                !(pilot.scheme == 'http' &&
                    ['127.0.0.1', 'localhost'].contains(pilot.host)) ||
            pilot.userInfo.isNotEmpty ||
            pilot.hasQuery ||
            pilot.hasFragment ||
            pilot.path != '/functions/v1/radar-pilot')) {
      throw ArgumentError('Endpoint do piloto Radar inválido');
    }
  }
  final Uri? _pilot;
  bool get independent => _pilot != null;
  final bool _pilotLogin;
  bool get canPilotLogin => independent && _pilotLogin;
  Uri _target(String path, Map<String, String>? query) {
    final pilot = _pilot;
    if (pilot == null) {
      return _origin.resolve(path).replace(queryParameters: query);
    }
    final suffix = path.endsWith('/search-state')
        ? 'radar-state'
        : path.replaceFirst('/api/leads/', '');
    // Fixed route mapping. No fallback to the VPS, including receipt recovery.
    return pilot.replace(path: '${pilot.path}/$suffix', queryParameters: query);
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
    if (brand.isEmpty && !(independent && path == '/api/leads/radar-context')) {
      throw const ApiFailure('Organização não confirmada.');
    }
    final request =
        http.Request(body == null ? 'GET' : 'POST', _target(path, query))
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
        throw ApiFailure(switch (j['error']) {
          'validation_unavailable' =>
            independent
                ? 'Na captação independente, valide o WhatsApp depois, no CRM.'
                : 'Conecte um WhatsApp desta organização ou desative a validação.',
          'radar_pilot_not_enrolled' =>
            'Organização não habilitada para o piloto.',
          'provider_rights_unverified' =>
            'Captação externa pausada até confirmar licença e limite de custos. Seu histórico continua disponível.',
          'provider_budget' =>
            'Limite de consultas do piloto atingido. Aguarde.',
          'invalid_prospect_ticket' =>
            'Resultado expirado. Pesquise novamente.',
          'invalid_job_time' => 'Escolha um horário nas próximas 24 horas.',
          'job_limit' => 'Você já tem três captações na fila.',
          'job_duplicate' => 'Já existe um agendamento igual. Confira a fila.',
          'job_not_cancellable' => 'A captação já começou ou foi encerrada.',
          'radar_jobs_disabled' => 'Captação agendada ainda não habilitada.',
          'radar_operation_unresolved' =>
            'Existe uma captura sem recibo. Consulte o histórico.',
          'radar_run_limit' => 'Limite da sessão atingido.',
          _ => switch (response.statusCode) {
            401 => 'Sessão expirada. Entre novamente.',
            403 => 'Acesso à organização ou ao Radar indisponível.',
            429 => 'Limite atingido. Aguarde ou reduza a seleção.',
            404 => 'Servidor do Radar ainda não atualizado.',
            _ => 'Não foi possível concluir a solicitação.',
          },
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

  Future<List<RadarJob>> scheduledJobs(Session s, String brand) async {
    if (!independent) throw const ApiFailure('Piloto não habilitado.');
    final data = await _request(s, brand, '/api/leads/radar-jobs');
    if (data['success'] != true || data['jobs'] is! List) {
      throw const ApiFailure('Fila de captação indisponível.');
    }
    return objects(data['jobs']).map(RadarJob.new).toList();
  }

  Future<RadarJob> scheduleJob(Session s, String brand, JsonMap payload) async {
    if (!independent) throw const ApiFailure('Piloto não habilitado.');
    final data = await _request(
      s,
      brand,
      '/api/leads/radar-jobs-create',
      body: payload,
    );
    final job = RadarJob(object(data['job']));
    if (job.id != payload['jobId']) {
      throw const ApiFailure('Agendamento divergente.');
    }
    return job;
  }

  Future<RadarJob> cancelJob(Session s, String brand, String id) async {
    if (!independent) throw const ApiFailure('Piloto não habilitado.');
    final data = await _request(
      s,
      brand,
      '/api/leads/radar-jobs-cancel',
      body: {'jobId': id, 'confirm': true},
    );
    final job = RadarJob(object(data['job']));
    if (job.id != id || job.status != 'cancelled') {
      throw const ApiFailure('Cancelamento não confirmado.');
    }
    return job;
  }

  /// Explicit opt-in fresh sign-in to the dedicated Edge service, never the
  /// legacy auth API. The password is sent once over the configured HTTPS
  /// origin and is not persisted. No fallback or redirect is followed.
  Future<Session> loginPilot(String email, String password) async {
    if (!canPilotLogin) {
      throw const ApiFailure('Acesso independente ainda não habilitado.');
    }
    final normalized = email.trim().toLowerCase(), secret = password.trim();
    if (normalized.length > 190 ||
        !RegExp(r'^\S+@\S+\.\S+$').hasMatch(normalized) ||
        secret.isEmpty ||
        utf8.encode(secret).length > 72) {
      throw const ApiFailure('Confira o e-mail e a senha.');
    }
    try {
      final req = http.Request('POST', _target('/api/leads/radar-login', null))
        ..followRedirects = false
        ..headers.addAll({
          'Accept': 'application/json',
          'Content-Type': 'application/json',
          'Cache-Control': 'no-store',
        })
        ..body = jsonEncode({
          'email': normalized,
          'password': secret,
          'confirm': true,
        });
      final response = await http.Response.fromStream(
        await _client.send(req).timeout(const Duration(seconds: 22)),
      ).timeout(const Duration(seconds: 12));
      if (response.bodyBytes.length > 16000) {
        throw const ApiFailure('Resposta de acesso inválida.');
      }
      final data = object(jsonDecode(utf8.decode(response.bodyBytes)));
      if (response.statusCode != 200 || data['success'] != true) {
        throw ApiFailure(switch (response.statusCode) {
          401 => 'E-mail ou senha inválidos, ou acesso Radar não habilitado.',
          403 => 'Radar indisponível para esta organização.',
          429 => 'Limite de tentativas ou sessões atingido. Aguarde.',
          _ => 'Acesso independente temporariamente indisponível.',
        }, status: response.statusCode);
      }
      final user = object(data['user']),
          token = data['token'],
          brand = str(data['brand_id']);
      if (data['scope'] != 'radar_only' ||
          token is! String ||
          token.length > 4096 ||
          !RegExp(
            r'^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$',
          ).hasMatch(token) ||
          brand.isEmpty ||
          user['radar_only'] != true ||
          user['account_kind'] != 'org' ||
          user['brand_id'] != brand ||
          str(user['id']).isEmpty ||
          DateTime.tryParse(str(data['expires_at'])) == null) {
        throw const ApiFailure('Sessão Radar não confirmada.');
      }
      final session = Session(token, user);
      try {
        final current = await pilotContext(session);
        if (object(current['user'])['radar_only'] != true ||
            current['brand_id'] != brand) {
          throw const ApiFailure('Escopo de sessão divergente.');
        }
      } catch (_) {
        await logoutPilot(session).catchError((_) {});
        rethrow;
      }
      return session;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure(
        'Não foi possível conectar ao acesso Radar. Tente novamente.',
      );
    }
  }

  Future<void> logoutPilot(Session session) async {
    if (!canPilotLogin || session.user['radar_only'] != true) {
      throw const ApiFailure('Sessão Radar não confirmada.');
    }
    final brand = str(session.user['brand_id']);
    final data = await _request(
      session,
      brand,
      '/api/leads/radar-logout',
      body: {},
    );
    if (data['success'] != true || data['revoked'] != true) {
      throw const ApiFailure('Revogação não confirmada.');
    }
  }

  Future<JsonMap> pilotContext(Session session) async {
    if (!independent) throw const ApiFailure('Piloto não habilitado.');
    final j = await _request(
      session,
      '',
      '/api/leads/radar-context',
      scope: false,
    );
    final user = object(j['user']), brand = object(j['brand']);
    if (j['success'] != true ||
        str(user['id']).isEmpty ||
        str(brand['id']).isEmpty ||
        j['brand_id'] != brand['id'] ||
        user['account_kind'] != 'org' ||
        (session.user['radar_only'] == true &&
            (user['radar_only'] != true ||
                j['brand_id'] != session.user['brand_id'])) ||
        (session.user['id'] != null && session.user['id'] != user['id'])) {
      throw const ApiFailure('Identidade do Radar não confirmada.');
    }
    return j;
  }

  Future<Session> verifyPilot(String token) async {
    final context = await pilotContext(Session(token, {}));
    return Session(token, object(context['user']));
  }

  @override
  Future<JsonMap> restore(Session s, String b) async => object(
    (await _request(
      s,
      b,
      '/api/brands/${Uri.encodeComponent(b)}/search-state',
      scope: independent,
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

  RadarOperation? _operation(dynamic raw, String brand) {
    if (raw == null) return null;
    final op = object(raw);
    final id = str(op['operation_id']), status = str(op['status']);
    final rawIds = op['place_ids'];
    if (!RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(id) ||
        ![
          'running',
          'completed',
          'review',
          'acknowledged',
          'cancelled',
        ].contains(status) ||
        rawIds is! List ||
        rawIds.any((x) => x is! String || x.isEmpty)) {
      throw const ApiFailure('Estado de captura desconhecido.');
    }
    final ids = rawIds.cast<String>().toSet();
    if (ids.length != rawIds.length) {
      throw const ApiFailure('Recibo divergente.');
    }
    final j = object(op['receipt']);
    if (j.isEmpty) {
      if (['completed', 'review', 'acknowledged'].contains(status)) {
        throw const ApiFailure('Recibo não confirmado.');
      }
      return RadarOperation(id, status, ids, null);
    }
    if (j['success'] != true ||
        j['mode'] != 'crm_only' ||
        j['brand_id'] != brand ||
        j['operation_id'] != id ||
        object(j['automation'])['enabled'] != false ||
        object(j['automation'])['queued_jobs'] != 0 ||
        j['distribution_queued'] != 0 ||
        number(j['total']) != ids.length ||
        j['results'] is! List) {
      throw const ApiFailure('Recibo não confirmado.');
    }
    final seen = <String>{}, confirmed = <String>{}, createdIds = <String>{};
    var created = 0, existing = 0, unknown = 0;
    for (final r in objects(j['results'])) {
      final p = str(r['place_id']);
      if (!ids.contains(p) || !seen.add(p)) {
        throw const ApiFailure('Recibo divergente.');
      }
      switch (r['status']) {
        case 'created':
          created++;
          createdIds.add(p);
          confirmed.add(p);
        case 'existing':
          existing++;
          confirmed.add(p);
        case 'unconfirmed':
          unknown++;
        default:
          throw const ApiFailure('Estado de captura desconhecido.');
      }
    }
    final queued = number(j['validation_queued']);
    if (seen.length != ids.length ||
        created != number(j['created']) ||
        queued < 0 ||
        queued > created ||
        status == 'completed' &&
            (unknown > 0 || j['validation_uncertain'] == true)) {
      throw const ApiFailure('Recibo incompleto.');
    }
    final drafts = <RadarDraft>[], draftIds = <String>{};
    if (j['drafts'] != null && j['drafts'] is! List) {
      throw const ApiFailure('Rascunhos inválidos.');
    }
    for (final d in objects(j['drafts'])) {
      final place = str(d['place_id']),
          name = str(d['name']),
          text = str(d['text']);
      if (!createdIds.contains(place) ||
          !draftIds.add(place) ||
          name.isEmpty ||
          text.isEmpty ||
          text.length > 480) {
        throw const ApiFailure('Rascunho divergente.');
      }
      drafts.add(RadarDraft(place, name, text));
    }
    return RadarOperation(
      id,
      status,
      ids,
      CaptureReceipt(
        created,
        existing,
        unknown,
        queued,
        confirmed,
        drafts: drafts,
      ),
      validationUncertain: j['validation_uncertain'] == true,
    );
  }

  @override
  Future<RadarOperationsSnapshot> operations(
    Session s,
    String brand, {
    String? operationId,
  }) async {
    final j = await _request(
      s,
      brand,
      '/api/leads/radar-operations',
      query: operationId == null ? null : {'operationId': operationId},
    );
    if (j['success'] != true ||
        !j.containsKey('operation') ||
        !j.containsKey('unresolved')) {
      throw const ApiFailure('Histórico de captura indisponível.');
    }
    final op = _operation(j['operation'], brand),
        unresolved = _operation(j['unresolved'], brand);
    if (op != null && op.id != operationId ||
        unresolved != null && !unresolved.blocking) {
      throw const ApiFailure('Operação divergente.');
    }
    final recent = (j['recent'] is List
        ? (j['recent'] as List)
              .map((e) => _operation(e, brand))
              .whereType<RadarOperation>()
              .take(10)
              .toList()
        : <RadarOperation>[]);
    return RadarOperationsSnapshot(op, unresolved, recent: recent);
  }

  @override
  Future<RadarOperation> closeOperation(
    Session s,
    String brand,
    String operationId, {
    required bool acknowledge,
  }) async {
    final j = await _request(
      s,
      brand,
      '/api/leads/radar-operations/close',
      body: {'operationId': operationId, 'acknowledge': acknowledge},
    );
    final op = _operation(j['operation'], brand);
    if (op == null || op.id != operationId) {
      throw const ApiFailure('Operação divergente.');
    }
    return op;
  }

  @override
  Future<RadarOperation> capture(
    Session s,
    String b,
    String q,
    String l,
    RadarFilters f,
    List<RadarProspect> selected, {
    required bool validate,
    required String operationId,
    RadarAutoPolicy? auto,
    String? draftTemplate,
  }) async {
    if (independent && validate) {
      throw const ApiFailure('Valide o WhatsApp depois, no CRM.');
    }
    final ids = selected.map((e) => e.id).toSet();
    if (ids.isEmpty || ids.length != selected.length || ids.length > 40) {
      throw const ApiFailure('Seleção inválida.');
    }
    final j = await _request(
      s,
      b,
      '/api/leads/radar-capture-v2',
      body: {
        'operationId': operationId,
        'mode': 'crm_only',
        'validateWhatsApp': validate,
        'query': q,
        'location': l,
        'radius': f.radius,
        'leads': selected.map((e) => e.data).toList(),
        if (auto != null) 'auto': auto.data,
        if (draftTemplate != null) 'draftTemplate': draftTemplate,
      },
    );
    final op = _operation(j['operation'], b);
    if (op == null ||
        op.id != operationId ||
        op.status != 'cancelled' &&
            (op.placeIds.length != ids.length ||
                !op.placeIds.containsAll(ids)) ||
        !validate && (op.receipt?.validation ?? 0) != 0) {
      throw const ApiFailure('Operação divergente.');
    }
    return op;
  }
}
