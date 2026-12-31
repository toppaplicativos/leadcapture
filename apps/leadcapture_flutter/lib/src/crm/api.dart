import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

const leadStatuses = <String, String>{
  'new': 'Novo',
  'assigned': 'A contatar',
  'contact_attempted': 'Tentativa realizada',
  'phone_only': 'Só telefone',
  'contacted': 'Contatado',
  'replied': 'Respondeu',
  'negotiating': 'Negociando',
  'converted': 'Convertido',
  'lost': 'Perdido',
  'inactive': 'Inativo',
};
const leadCategories = {
  'restaurant': 'Restaurante',
  'pizza_restaurant': 'Pizzaria',
  'bar': 'Bar',
  'food': 'Alimentação',
  'school': 'Escola',
  'manufacturer': 'Fabricante',
  'hamburger_restaurant': 'Hamburgueria',
  'beauty_salon': 'Salão de beleza',
  'tattoo_shop': 'Estúdio de tatuagem',
};
String categoryLabel(String s) => leadCategories[s] ?? s.replaceAll('_', ' ');
int countOf(dynamic v) => int.tryParse(str(v)) ?? 0;
List<String> leadTags(dynamic raw, [int depth = 0]) {
  if (raw == null || depth > 4) return [];
  if (raw is List) {
    return raw.expand((e) => leadTags(e, depth + 1)).toSet().toList();
  }
  if (raw is! String) return [];
  final s = raw.trim();
  if (s.isEmpty) return [];
  if (s.startsWith('[') || s.startsWith('"')) {
    try {
      return leadTags(jsonDecode(s), depth + 1);
    } catch (_) {}
  }
  return s
      .replaceAll(RegExp(r'[{}"]'), '')
      .split(',')
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toSet()
      .toList();
}

class Lead {
  Lead(JsonMap raw) : data = Map.unmodifiable(raw);
  final JsonMap data;
  String get id => str(data['id']);
  String get name => str(data['name'], 'Sem nome');
  String get status => str(data['status'], 'new');
  String get statusLabel => leadStatuses[status] ?? status;
  String get category => categoryLabel(str(data['category']));
  String get location => [
    str(data['city'] ?? data['address_city']),
    str(data['state'] ?? data['address_state']),
  ].where((s) => s.isNotEmpty).join(' · ');
  String get phone => str(data['phone']);
  String get email => str(data['email']);
  double get rating =>
      double.tryParse(str(data['google_rating'] ?? data['rating'])) ?? 0;
  List<String> get tags => leadTags(data['tags']);
  bool? get whatsApp {
    if (str(data['whatsapp_checked_at']).isEmpty) return null;
    final v = data['has_whatsapp'];
    return v == true || v == 1 || v == '1' || v == 'true'
        ? true
        : v == false || v == 0 || v == '0' || v == 'false'
        ? false
        : null;
  }
}

class LeadQuery {
  const LeadQuery({
    this.search = '',
    this.page = 1,
    this.filters = const {},
    this.rating,
    this.whatsapp,
  });
  final String search;
  final int page;
  final Map<String, Set<String>> filters;
  final double? rating;
  final bool? whatsapp;
  static const limit = 50;
  Map<String, String> get parameters => {
    'page': '$page',
    'limit': '$limit',
    if (search.trim().isNotEmpty) 'search': search.trim(),
    for (final entry in filters.entries)
      if (entry.value.isNotEmpty &&
          const {
            'status',
            'category',
            'city',
            'tags',
            'source',
            'state',
          }.contains(entry.key))
        entry.key: entry.value.join(','),
    if (rating != null) 'minRating': '$rating',
    if (whatsapp != null) 'hasWhatsapp': '$whatsapp',
  };
  int get activeCount =>
      filters.values.fold<int>(0, (n, s) => n + s.length) +
      (rating == null ? 0 : 1) +
      (whatsapp == null ? 0 : 1);
  LeadQuery withPage(int n) => LeadQuery(
    search: search,
    page: n,
    filters: filters,
    rating: rating,
    whatsapp: whatsapp,
  );
}

class LeadResult {
  const LeadResult(this.items, this.total, this.page);
  final List<Lead> items;
  final int total, page;
  int get pages =>
      ((total + LeadQuery.limit - 1) ~/ LeadQuery.limit).clamp(1, 1 << 30);
}

class LeadFacets {
  const LeadFacets(this.raw);
  final JsonMap raw;
  List<JsonMap> options(String key) => key == 'tags'
      ? leadTags(raw[key]).map((t) => <String, dynamic>{'value': t}).toList()
      : objects(raw[key]);
  int? get total => raw['total'] == null ? null : countOf(raw['total']);
  int status(String name) => options('statuses')
      .where((j) => str(j['value']) == name)
      .fold(0, (n, j) => n + countOf(j['count']));
}

abstract interface class CrmBackend {
  Future<LeadResult> list(Session s, String brand, LeadQuery query);
  Future<LeadFacets> facets(Session s, String brand);
  Future<JsonMap> stats(Session s, String brand);
  Future<Lead> detail(Session s, String brand, String id);
  Future<Lead> save(Session s, String brand, String id, JsonMap patch);
  Future<void> remove(Session s, String brand, String id);
  Future<bool> validateWhatsApp(Session s, String brand, String id);
  Future<JsonMap> validateSelected(Session s, String brand, List<String> ids);
  Future<int> bulk(Session s, String brand, List<String> ids, {JsonMap? patch});
}

class HttpCrmBackend implements CrmBackend {
  HttpCrmBackend({http.Client? client, String origin = apiOrigin})
    : _client = client ?? http.Client(),
      _origin = Uri.parse(origin) {
    final local = ['localhost', '127.0.0.1'].contains(_origin.host);
    if ((_origin.scheme != 'https' && !(local && _origin.scheme == 'http')) ||
        _origin.userInfo.isNotEmpty ||
        _origin.hasQuery ||
        _origin.hasFragment ||
        !['', '/'].contains(_origin.path)) {
      throw ArgumentError('Origem API inválida.');
    }
  }
  final http.Client _client;
  final Uri _origin;
  Future<JsonMap> _request(
    Session s,
    String brand,
    String path, {
    String method = 'GET',
    JsonMap? body,
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    if (brand.isEmpty) throw const ApiFailure('Organização não confirmada.');
    final uri = _origin.resolve(path).replace(queryParameters: query);
    final request = http.Request(method, uri)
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
        await _client.send(request).timeout(timeout),
      ).timeout(timeout);
      if (response.statusCode == 401) {
        throw const ApiFailure(
          'Sua sessão expirou. Entre novamente.',
          status: 401,
        );
      }
      if (response.statusCode == 403 || response.statusCode == 402) {
        throw ApiFailure(
          'Ação indisponível para esta organização.',
          status: response.statusCode,
        );
      }
      JsonMap result = {};
      try {
        result = object(jsonDecode(response.body));
      } catch (_) {}
      if (response.statusCode < 200 ||
          response.statusCode >= 300 ||
          result['success'] != true) {
        throw ApiFailure(
          response.statusCode == 404
              ? 'Registro não encontrado.'
              : 'Não foi possível concluir a solicitação.',
          status: response.statusCode,
        );
      }
      if (result['brand_id'] != null && str(result['brand_id']) != brand) {
        throw const ApiFailure('Organização divergente na resposta.');
      }
      return result;
    } on ApiFailure {
      rethrow;
    } on TimeoutException {
      throw const ApiFailure(
        'Tempo de resposta excedido. Atualize antes de repetir uma alteração.',
      );
    } catch (_) {
      throw const ApiFailure('Não foi possível conectar ao LeadCapture.');
    }
  }

  String _id(String id) => '/api/customers/${Uri.encodeComponent(id)}';
  Lead _lead(JsonMap j, String id, String brand) {
    final item = Lead(object(j['customer']));
    if (item.id.isEmpty ||
        item.id != id ||
        (item.data.containsKey('brand_id') &&
            str(item.data['brand_id']) != brand)) {
      throw const ApiFailure('Registro não confirmado pelo servidor.');
    }
    return item;
  }

  @override
  Future<LeadResult> list(Session s, String b, LeadQuery q) async {
    // Recovery search terms can contain private names, phones, emails or tags.
    // Keep them out of both hosting layers' request URLs.
    final r = s.user['recovery_session'] == true
        ? await _request(
            s,
            b,
            '/api/customers/search',
            method: 'POST',
            body: q.parameters,
          )
        : await _request(s, b, '/api/customers', query: q.parameters);
    if (r['customers'] is! List ||
        r['total'] == null ||
        countOf(r['page']) != q.page) {
      throw const ApiFailure('Lista não confirmada pelo servidor.');
    }
    final leads = objects(
      r['customers'],
    ).map(Lead.new).where((l) => l.id.isNotEmpty).toList();
    if (leads.any(
      (lead) =>
          lead.data.containsKey('brand_id') && str(lead.data['brand_id']) != b,
    )) {
      throw const ApiFailure('Organização divergente na lista.', status: 403);
    }
    return LeadResult(leads, countOf(r['total']), q.page);
  }

  @override
  Future<LeadFacets> facets(Session s, String b) async =>
      LeadFacets(await _request(s, b, '/api/customers/filter-options'));
  @override
  Future<JsonMap> stats(Session s, String b) async =>
      object((await _request(s, b, '/api/leads/stats'))['stats']);
  @override
  Future<Lead> detail(Session s, String b, String id) async =>
      _lead(await _request(s, b, _id(id)), id, b);
  @override
  Future<Lead> save(Session s, String b, String id, JsonMap patch) async =>
      _lead(await _request(s, b, _id(id), method: 'PUT', body: patch), id, b);
  @override
  Future<void> remove(Session s, String b, String id) async {
    await _request(s, b, _id(id), method: 'DELETE');
  }

  @override
  Future<bool> validateWhatsApp(Session s, String b, String id) async {
    final r = await _request(
      s,
      b,
      '/api/leads/${Uri.encodeComponent(id)}/validate-whatsapp',
      method: 'POST',
      body: {},
      timeout: const Duration(seconds: 60),
    );
    final validation = object(r['validation']);
    if (validation['has_whatsapp'] is! bool ||
        str(validation['checked_at']).isEmpty ||
        str(object(r['lead'])['id']) != id) {
      throw const ApiFailure('O servidor não confirmou a validação.');
    }
    return validation['has_whatsapp'] as bool;
  }

  @override
  Future<JsonMap> validateSelected(
    Session s,
    String b,
    List<String> ids,
  ) async {
    if (ids.isEmpty || ids.length > 300 || ids.toSet().length != ids.length) {
      throw const ApiFailure('Selecione entre 1 e 300 contatos.');
    }
    final r = await _request(
      s,
      b,
      '/api/leads/validate-whatsapp-batch',
      method: 'POST',
      body: {'leadIds': ids, 'limit': ids.length, 'onlyUnvalidated': true},
      timeout: const Duration(seconds: 120),
    );
    final summary = object(r['summary']);
    if (str(r['brand_id']) != b ||
        [
          'processed',
          'valid',
          'invalid',
          'errors',
          'skipped_no_phone',
          'skipped_already_validated',
        ].any((k) => int.tryParse(str(summary[k])) == null)) {
      throw const ApiFailure('O servidor não confirmou o resumo da validação.');
    }
    return summary;
  }

  @override
  Future<int> bulk(
    Session s,
    String b,
    List<String> ids, {
    JsonMap? patch,
  }) async {
    if (ids.isEmpty || ids.length > 500 || ids.toSet().length != ids.length) {
      throw const ApiFailure('Selecione entre 1 e 500 registros.');
    }
    if (patch != null &&
        (patch.isEmpty ||
            patch.keys.any(
              (k) => ![
                'status',
                'category',
                'subcategory',
                'tags',
                'notes',
              ].contains(k),
            ))) {
      throw const ApiFailure('Alteração em lote inválida.');
    }
    final r = await _request(
      s,
      b,
      patch == null
          ? '/api/customers/bulk-delete'
          : '/api/customers/bulk-update',
      method: patch == null ? 'POST' : 'PATCH',
      body: {'ids': ids, if (patch != null) 'patch': patch},
    );
    final n = int.tryParse(str(r['affected']));
    if (n == null || n < 0 || n > ids.length) {
      throw const ApiFailure(
        'Quantidade de registros alterados não confirmada.',
      );
    }
    return n;
  }
}
