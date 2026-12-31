import 'dart:convert';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

const _invalid = ApiFailure('Resposta não confirmada para a organização.');
const memberStatuses = {
  'all': 'Todos',
  'active': 'Ativos',
  'paused': 'Pausados',
  'cancelled': 'Cancelados',
};
const reviewStatuses = {
  'pending': 'Pendentes',
  'approved': 'Aprovadas',
  'rejected': 'Rejeitadas',
  'all': 'Todas',
};
const memberStatusLabel = {
  'active': 'Ativo',
  'paused': 'Pausado',
  'cancelled': 'Cancelado',
};
const reviewStatusLabel = {
  'pending': 'Pendente',
  'approved': 'Aprovada',
  'rejected': 'Rejeitada',
};
bool validClubId(dynamic value) =>
    value is String && RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(value);
bool _revision(dynamic value) =>
    value is String && RegExp(r'^[a-f0-9]{64}$').hasMatch(value);
JsonMap _map(dynamic value) {
  if (value is! Map) throw _invalid;
  return Map<String, dynamic>.from(value);
}

String _string(dynamic value, int max) {
  if (value is! String || value.length > max) throw _invalid;
  return value;
}

int _number(dynamic value) {
  if (value is! int || value < 0 || value > 9007199254740991) throw _invalid;
  return value;
}

List<JsonMap> _list(dynamic value, int max) {
  if (value is! List || value.length > max || value.any((v) => v is! Map)) {
    throw _invalid;
  }
  return value.map(_map).toList();
}

bool _bool(dynamic v) {
  if (v is! bool) throw _invalid;
  return v;
}

const clubSections = [
  'banner',
  'benefits',
  'discount',
  'shipping',
  'frequency',
  'guarantees',
  'special_conditions',
  'affiliate',
  'form_fields',
];

class ClubSnapshot {
  ClubSnapshot(JsonMap j)
    : config = _map(j['config']),
      stats = _map(j['stats']),
      revision = _string(j['revision'], 64),
      exists = _bool(j['exists']),
      editable = _bool(j['editable']),
      mutationEnabled = _bool(j['mutation_enabled']) {
    if (!_revision(revision) || config['enabled'] is! bool) throw _invalid;
    for (final key in ['name', 'tagline', 'description']) {
      _string(config[key], 3000);
    }
    for (final key in ['total', 'active', 'with_affiliate', 'joined_7d']) {
      _number(stats[key]);
    }
    for (final key in clubSections) {
      if (['benefits', 'guarantees', 'special_conditions'].contains(key)) {
        for (final item in _list(config[key], 100)) {
          if (!validClubId(item['id'])) throw _invalid;
          _string(item['title'], 500);
          if (item['description'] != null) _string(item['description'], 3000);
        }
      } else {
        _map(config[key]);
      }
    }
  }
  final JsonMap config, stats;
  final String revision;
  final bool exists, editable, mutationEnabled;
}

class ClubPageData {
  ClubPageData(JsonMap j, {required bool reviews})
    : rows = _list(j[reviews ? 'reviews' : 'members'], 50),
      more = _bool(j['more']),
      mutationEnabled = _bool(j['mutation_enabled']),
      stats = reviews ? _map(j['stats']) : {'total': _number(j['total'])} {
    for (final row in rows) {
      if (!validClubId(row['id']) ||
          !_revision(row['revision']) ||
          !(reviews ? reviewStatusLabel : memberStatusLabel).containsKey(
            row['status'],
          )) {
        throw _invalid;
      }
      _string(row[reviews ? 'customer_name' : 'name'], 300);
      if (reviews) {
        if (row['rating'] is! int ||
            (row['rating'] as int) < 1 ||
            (row['rating'] as int) > 5 ||
            row['verified_purchase'] is! bool ||
            !validClubId(row['product_id'])) {
          throw _invalid;
        }
        _string(row['product_name'], 500);
      }
    }
    if (reviews) {
      for (final k in ['total', 'pending', 'approved', 'rejected']) {
        _number(stats[k]);
      }
      final avg = stats['average'];
      if (avg != null && (avg is! num || avg < 1 || avg > 5)) throw _invalid;
    }
  }
  final List<JsonMap> rows;
  final JsonMap stats;
  final bool more, mutationEnabled;
}

abstract interface class ClubReviewsBackend {
  Future<ClubSnapshot> club(Session session, String brand);
  Future<ClubSnapshot> saveClub(
    Session session,
    String brand,
    String revision,
    JsonMap config,
  );
  Future<ClubPageData> members(
    Session session,
    String brand,
    String status,
    int offset,
    String search,
  );
  Future<ClubPageData> reviews(
    Session session,
    String brand,
    String status,
    int offset,
    String search,
  );
  Future<void> changeMember(
    Session session,
    String brand,
    JsonMap row,
    String status,
  );
  Future<void> moderate(
    Session session,
    String brand,
    JsonMap row,
    String status,
  );
}

class HttpClubReviewsBackend implements ClubReviewsBackend {
  HttpClubReviewsBackend({http.Client? client, String origin = apiOrigin})
    : _client = client ?? http.Client(),
      _origin = Uri.parse(origin) {
    if (_origin.userInfo.isNotEmpty ||
        _origin.hasQuery ||
        _origin.hasFragment ||
        !['', '/'].contains(_origin.path) ||
        !(_origin.scheme == 'https' ||
            _origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(_origin.host))) {
      throw ArgumentError('Origem inválida.');
    }
  }
  final http.Client _client;
  final Uri _origin;
  Future<JsonMap> _request(
    Session session,
    String brand,
    String path,
    String method, [
    JsonMap? body,
  ]) async {
    if (!validClubId(brand)) throw _invalid;
    try {
      final req =
          http.Request(
              method,
              _origin.resolve('/api/club-reviews-native/$path'),
            )
            ..followRedirects = false
            ..headers.addAll({
              'Authorization': 'Bearer ${session.token}',
              'x-brand-id': brand,
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              'Cache-Control': 'no-store',
            });
      if (body != null) req.body = jsonEncode(body);
      final res = await http.Response.fromStream(
        await _client.send(req).timeout(const Duration(seconds: 18)),
      ).timeout(const Duration(seconds: 18));
      if (res.bodyBytes.length > 600000) throw _invalid;
      final j = _map(jsonDecode(utf8.decode(res.bodyBytes)));
      if (res.statusCode != 200 ||
          j['success'] != true ||
          j['brand_id'] != brand) {
        throw ApiFailure(switch (j['error']) {
          'revision_conflict' =>
            'O registro mudou. Atualize e revise antes de repetir.',
          'legacy_config_read_only' =>
            'Configuração histórica requer revisão antes da alteração.',
          'pilot_disabled' =>
            'Alterações ainda não habilitadas nesta organização.',
          'invalid_value' => 'Confira os valores de benefícios e comissões.',
          'invalid_benefits' => 'Mantenha pelo menos um benefício.',
          'not_found' => 'Registro indisponível nesta organização.',
          _ =>
            res.statusCode == 401
                ? 'Sua sessão expirou.'
                : 'Não foi possível confirmar os dados da organização.',
        }, status: res.statusCode);
      }
      return j;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure('Confira a conexão e tente novamente.');
    }
  }

  @override
  Future<ClubSnapshot> club(Session s, String b) async =>
      ClubSnapshot(await _request(s, b, 'club', 'GET'));
  @override
  Future<ClubSnapshot> saveClub(
    Session s,
    String b,
    String revision,
    JsonMap config,
  ) async => ClubSnapshot(
    await _request(s, b, 'club', 'PUT', {
      'revision': revision,
      'config': config,
      'confirm': true,
    }),
  );
  @override
  Future<ClubPageData> members(
    Session s,
    String b,
    String status,
    int offset,
    String search,
  ) async => ClubPageData(
    await _request(s, b, 'members', 'POST', {
      'status': status,
      'offset': offset,
      'search': search,
    }),
    reviews: false,
  );
  @override
  Future<ClubPageData> reviews(
    Session s,
    String b,
    String status,
    int offset,
    String search,
  ) async => ClubPageData(
    await _request(s, b, 'reviews', 'POST', {
      'status': status,
      'offset': offset,
      'search': search,
    }),
    reviews: true,
  );
  Future<void> _change(
    Session s,
    String b,
    JsonMap row,
    String status, {
    required bool reviews,
  }) async {
    if (!validClubId(row['id']) ||
        !_revision(row['revision']) ||
        !(reviews ? reviewStatusLabel : memberStatusLabel).containsKey(
          status,
        )) {
      throw _invalid;
    }
    final result = await _request(
      s,
      b,
      reviews ? 'reviews/moderate' : 'members/status',
      'PATCH',
      {
        'id': row['id'],
        'revision': row['revision'],
        'status': status,
        'confirm': true,
      },
    );
    final updated = _map(result[reviews ? 'review' : 'member']);
    if (updated['id'] != row['id'] ||
        updated['status'] != status ||
        !_revision(updated['revision'])) {
      throw _invalid;
    }
  }

  @override
  Future<void> changeMember(Session s, String b, JsonMap row, String status) =>
      _change(s, b, row, status, reviews: false);
  @override
  Future<void> moderate(Session s, String b, JsonMap row, String status) =>
      _change(s, b, row, status, reviews: true);
}
