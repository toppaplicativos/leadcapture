import 'dart:convert';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';
import '../crm/api.dart' show leadTags, leadStatuses;

class ClientRecord {
  ClientRecord(this.raw);
  final JsonMap raw;
  String get id => str(raw['id']);
  String get name => str(raw['name'], 'Sem nome');
  String get phone => str(raw['phone']);
  String get email => str(raw['email']);
  String get status => str(raw['status'], 'new');
  String get statusLabel => leadStatuses[status] ?? status;
  String get type => str(raw['client_type']);
  String get revision => str(raw['revision']);
  String get city => [
    str(raw['city']),
    str(raw['state']),
  ].where((s) => s.isNotEmpty).join(' · ');
  List<String> get tags => leadTags(raw['tags']);
}

class ClientList {
  ClientList(JsonMap j)
    : items = objects(j['clients']).map(ClientRecord.new).toList(),
      types = objects(j['types']),
      cities = objects(j['cities']),
      counts = object(j['counts']),
      filtered = int.tryParse(str(j['filtered'])) ?? 0,
      more = j['more'] == true;
  final List<ClientRecord> items;
  final List<JsonMap> types, cities;
  final JsonMap counts;
  final int filtered;
  final bool more;
}

abstract interface class ClientsBackend {
  Future<ClientList> list(
    Session s,
    String b, {
    String search = '',
    String status = '',
    String type = '',
    String city = '',
    String tag = '',
    int offset = 0,
  });
  Future<ClientRecord> detail(Session s, String b, String id);
  Future<List<JsonMap>> conversations(Session s, String b, String id);
  Future<ClientRecord> save(
    Session s,
    String b,
    JsonMap fields, {
    ClientRecord? existing,
    required String operation,
  });
  Future<void> archive(Session s, String b, ClientRecord client);
  Future<void> saveType(
    Session s,
    String b,
    JsonMap fields, {
    JsonMap? existing,
    required String operation,
  });
}

class HttpClientsBackend implements ClientsBackend {
  HttpClientsBackend({http.Client? client, String origin = apiOrigin})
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
  Future<JsonMap> _call(
    Session s,
    String b,
    String path, {
    String method = 'GET',
    JsonMap? body,
    Map<String, String>? params,
  }) async {
    if (b.isEmpty) throw const ApiFailure('Selecione uma organização.');
    final uri = _origin
        .resolve('/api/clients-native$path')
        .replace(queryParameters: params);
    final req = http.Request(method, uri)
      ..followRedirects = false
      ..headers.addAll({
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'Authorization': 'Bearer ${s.token}',
        'x-brand-id': b,
      });
    if (body != null) req.body = jsonEncode(body);
    try {
      final res = await http.Response.fromStream(
        await _client.send(req).timeout(const Duration(seconds: 20)),
      ).timeout(const Duration(seconds: 10));
      final j = object(jsonDecode(res.body));
      if (res.statusCode != 200 || j['success'] != true || j['brand_id'] != b) {
        throw ApiFailure(switch (str(j['error'])) {
          'duplicate_client' =>
            'Já existe um cliente com esse telefone ou e-mail nesta organização.',
          'recipient_blocked' =>
            'O contato solicitou exclusão ou bloqueio de cadastro.',
          'revision_conflict' =>
            'O cadastro foi alterado. Atualize e confira antes de salvar.',
          'type_exists' => 'Já existe um tipo com esse nome.',
          'type_not_found' =>
            'Este tipo não está disponível nesta organização.',
          'invalid_phone' => 'Confira o telefone.',
          'invalid_email' => 'Confira o e-mail.',
          _ =>
            res.statusCode == 401
                ? 'Sua sessão expirou.'
                : res.statusCode == 403
                ? 'Acesso indisponível nesta organização.'
                : 'Não foi possível confirmar. Atualize antes de tentar novamente.',
        }, status: res.statusCode);
      }
      return j;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure(
        'Não foi possível confirmar. Confira a conexão e atualize.',
      );
    }
  }

  String _id(String id) => Uri.encodeComponent(id);
  @override
  Future<ClientList> list(
    Session s,
    String b, {
    String search = '',
    String status = '',
    String type = '',
    String city = '',
    String tag = '',
    int offset = 0,
  }) async => ClientList(
    await _call(
      s,
      b,
      '',
      params: {
        'search': search,
        'status': status,
        'type': type,
        'city': city,
        'tag': tag,
        'offset': '$offset',
      },
    ),
  );
  @override
  Future<ClientRecord> detail(Session s, String b, String id) async =>
      ClientRecord(object((await _call(s, b, '/${_id(id)}'))['client']));
  @override
  Future<List<JsonMap>> conversations(Session s, String b, String id) async =>
      objects(
        (await _call(s, b, '/${_id(id)}/conversations'))['conversations'],
      );
  @override
  Future<ClientRecord> save(
    Session s,
    String b,
    JsonMap fields, {
    ClientRecord? existing,
    required String operation,
  }) async => ClientRecord(
    object(
      (await _call(
        s,
        b,
        existing == null ? '' : '/${_id(existing.id)}',
        method: existing == null ? 'POST' : 'PATCH',
        body: {
          'client': fields,
          'operationId': operation,
          if (existing != null) 'revision': existing.revision,
        },
      ))['client'],
    ),
  );
  @override
  Future<void> archive(Session s, String b, ClientRecord client) async {
    await _call(
      s,
      b,
      '/${_id(client.id)}/archive',
      method: 'POST',
      body: {'acknowledge': true, 'revision': client.revision},
    );
  }

  @override
  Future<void> saveType(
    Session s,
    String b,
    JsonMap fields, {
    JsonMap? existing,
    required String operation,
  }) async {
    await _call(
      s,
      b,
      existing == null ? '/types' : '/types/${_id(str(existing['id']))}',
      method: existing == null ? 'POST' : 'PATCH',
      body: {
        'type': fields,
        'operationId': operation,
        if (existing != null) 'revision': existing['revision'],
      },
    );
  }
}
