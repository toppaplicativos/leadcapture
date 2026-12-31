import 'dart:convert';
import 'dart:math';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

const managementGroups = <String, List<String>>{
  'Programas': ['programs', 'offers', 'steps', 'training'],
  'Produtos': ['products'],
  'Materiais': ['materials'],
  'Aprendizado': ['learning'],
  'Mensagens': ['messages'],
  'Distribuição': ['distribution'],
  'Domínios': ['domains'],
  'Ranking e prêmios': ['ranking'],
  'Push': ['push_events', 'push_campaigns'],
};
const managementTitles = {
  'programs': 'Programas de afiliados',
  'offers': 'Ofertas',
  'steps': 'Etapas de adesão',
  'training': 'Treinamentos',
  'products': 'Guias de produto',
  'materials': 'Materiais de divulgação',
  'learning': 'Módulos de aprendizado',
  'messages': 'Modelos de mensagem',
  'distribution': 'Distribuição e fila',
  'domains': 'Rastreamento externo',
  'ranking': 'Desafios e ranking',
  'push_events': 'Eventos push',
  'push_campaigns': 'Campanhas push',
};
const _bad = ApiFailure('Resposta não confirmada para esta organização.');
bool managementId(dynamic v) =>
    v is String && RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(v);
bool managementOp(dynamic v) =>
    v is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(v);
bool managementRev(dynamic v) =>
    v is String && RegExp(r'^[a-f0-9]{64}$').hasMatch(v);
String managementOperation() {
  final r = Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

JsonMap _map(dynamic raw) {
  if (raw is! Map) throw _bad;
  return Map<String, dynamic>.from(raw);
}

List<JsonMap> _list(dynamic raw, int max) {
  if (raw is! List || raw.length > max || raw.any((e) => e is! Map)) throw _bad;
  return raw.map(_map).toList();
}

bool _bool(dynamic raw) {
  if (raw is! bool) throw _bad;
  return raw;
}

Map<String, String> stringValues(dynamic raw) {
  final m = _map(raw);
  if (m.length > 60 || m.values.any((v) => v is! String)) throw _bad;
  return m.map((k, v) => MapEntry(k, v as String));
}

class ManagementField {
  ManagementField(JsonMap j)
    : key = str(j['key']),
      label = str(j['label']),
      type = str(j['type']),
      initial = str(j['initial']),
      required = j['required'] == true,
      max = (j['max'] as num?)?.toDouble(),
      min = (j['min'] as num?)?.toDouble(),
      options = j['options'] == null ? {} : stringValues(j['options']) {
    if (!managementId(key) ||
        label.isEmpty ||
        ![
          'text',
          'long',
          'integer',
          'decimal',
          'choice',
          'boolean',
          'program',
          'product',
          'domain',
          'path',
          'url',
          'date',
        ].contains(type)) {
      throw _bad;
    }
  }
  final String key, label, type, initial;
  final bool required;
  final double? max, min;
  final Map<String, String> options;
}

class ManagementSnapshot {
  ManagementSnapshot(JsonMap j)
    : kind = str(j['kind']),
      fields = _list(j['fields'], 60).map(ManagementField.new).toList(),
      sources = _list(j['sources'], 50),
      drafts = _list(j['drafts'], 50),
      sourceAvailable = _bool(j['source_available']),
      more = _bool(j['more']),
      draftsMore = _bool(j['drafts_more']),
      storageAvailable = _bool(j['storage_available']),
      mutationEnabled = _bool(j['mutation_enabled']),
      canonicalEnabled = _bool(j['canonical_enabled']),
      refs = _map(j['refs']),
      statistics = _map(j['statistics']) {
    if (!managementTitles.containsKey(kind) ||
        j['private_only'] != true ||
        j['execution_enabled'] != false ||
        fields.isEmpty ||
        fields.map((f) => f.key).toSet().length != fields.length) {
      throw _bad;
    }
    for (final row in sources) {
      if (!managementId(row['id']) ||
          !managementRev(row['revision']) ||
          row['title'] is! String) {
        throw _bad;
      }
      stringValues(row['values']);
    }
    for (final row in drafts) {
      validateDraft(row, kind);
    }
    for (final k in ['programs', 'products']) {
      for (final row in _list(refs[k], 200)) {
        if (!managementId(row['id']) || row['name'] is! String) throw _bad;
      }
    }
  }
  final String kind;
  final List<ManagementField> fields;
  final List<JsonMap> sources, drafts;
  final bool sourceAvailable,
      more,
      draftsMore,
      storageAvailable,
      mutationEnabled,
      canonicalEnabled;
  final JsonMap refs, statistics;
}

void validateDraft(JsonMap draft, String kind) {
  if (!managementOp(draft['id']) ||
      draft['kind'] != kind ||
      draft['revision'] is! int ||
      (draft['revision'] as int) < 1 ||
      !['draft', 'archived'].contains(draft['status']) ||
      (draft['source_id'] == null
          ? draft['source_revision'] != null
          : !managementId(draft['source_id']) ||
                !managementRev(draft['source_revision']))) {
    throw _bad;
  }
  stringValues(draft['values']);
}

class ManagementReceipt {
  ManagementReceipt(JsonMap j, String op, {String? kind})
    : operation = str(j['operation_id']),
      retired = j['retired'] == true,
      canonicalApplied = j['canonical_applied'] == true,
      draft = j['retired'] == true ? {} : _map(j['draft']) {
    if (operation != op ||
        j['private_only'] != !canonicalApplied ||
        j['execution_enabled'] != false ||
        (canonicalApplied &&
            !['programs', 'materials'].contains(draft['kind'])) ||
        (!retired && !managementTitles.containsKey(draft['kind']))) {
      throw _bad;
    }
    if (!retired) validateDraft(draft, kind ?? str(draft['kind']));
  }
  final String operation;
  final JsonMap draft;
  final bool retired, canonicalApplied;
}

abstract interface class AffiliateManagementBackend {
  Future<ManagementSnapshot> list(
    Session s,
    String brand,
    String kind,
    int offset,
  );
  Future<ManagementReceipt> save(Session s, String brand, JsonMap payload);
  Future<ManagementReceipt?> receipt(Session s, String brand, String op);
  Future<ManagementReceipt> retire(Session s, String brand, String op);
  Future<ManagementReceipt> applyMetadata(
    Session s,
    String brand,
    JsonMap payload,
  );
}

class HttpAffiliateManagementBackend implements AffiliateManagementBackend {
  HttpAffiliateManagementBackend({
    http.Client? client,
    String origin = apiOrigin,
  }) : _client = client ?? http.Client(),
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
  Future<JsonMap> _request(Session s, String b, String p, JsonMap body) async {
    if (!managementId(b)) throw _bad;
    try {
      final req =
          http.Request(
              'POST',
              _origin.resolve('/api/affiliate-management-native/$p'),
            )
            ..followRedirects = false
            ..headers.addAll({
              'Authorization': 'Bearer ${s.token}',
              'x-brand-id': b,
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              'Cache-Control': 'no-store',
            })
            ..body = jsonEncode(body);
      final res = await http.Response.fromStream(
        await _client.send(req).timeout(const Duration(seconds: 20)),
      ).timeout(const Duration(seconds: 20));
      if (res.bodyBytes.length > 2000000) throw _bad;
      final j = _map(jsonDecode(utf8.decode(res.bodyBytes)));
      if (res.statusCode != 200 || j['success'] != true || j['brand_id'] != b) {
        throw ApiFailure(switch (j['error']) {
          'source_changed' =>
            'A origem mudou; reabra o registro e revise a proposta.',
          'revision_conflict' => 'O rascunho mudou. Reabra a versão atual.',
          'canonical_unsafe' =>
            'O registro original não é um rascunho oculto e elegível. Mantenha a proposta privada.',
          'canonical_disabled' =>
            'Alteração de metadados originais não habilitada.',
          'pilot_disabled' => 'Rascunhos ainda não habilitados.',
          'operation_conflict' => 'Operação não corresponde ao recibo salvo.',
          'invalid_reference' =>
            'Vínculo de programa, produto ou etapa não confirmado.',
          'invalid_field' => 'Confira os campos e limites.',
          'invalid_commission' =>
            'Comissão percentual deve ficar entre 0 e 100%.',
          'invalid_limits' => 'Revise os limites por minuto, hora e dia.',
          'invalid_dates' => 'O término deve ser posterior ao início.',
          'invalid_domain' => 'Domínio inválido. Use apenas o nome do host.',
          'invalid_path' => 'Caminho deve conter {{code}} e começar com /.',
          'invalid_json' => 'Revise o formato da lista JSON.',
          'invalid_trigger' => 'Informe a data ou o evento proposto.',
          _ =>
            res.statusCode == 401
                ? 'Sua sessão expirou.'
                : 'Não foi possível confirmar a operação.',
        }, status: res.statusCode);
      }
      return j;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure(
        'Confira a conexão. Não repita uma operação sem recuperar o recibo.',
      );
    }
  }

  @override
  Future<ManagementSnapshot> list(
    Session s,
    String b,
    String kind,
    int offset,
  ) async {
    final j = ManagementSnapshot(
      await _request(s, b, 'list', {'kind': kind, 'offset': offset}),
    );
    if (j.kind != kind) throw _bad;
    return j;
  }

  @override
  Future<ManagementReceipt> save(Session s, String b, JsonMap p) async =>
      ManagementReceipt(
        await _request(s, b, 'save', p),
        str(p['operation_id']),
        kind: str(p['kind']),
      );
  @override
  Future<ManagementReceipt?> receipt(Session s, String b, String op) async {
    final j = await _request(s, b, 'receipt', {'operation_id': op});
    if (j['storage_available'] != true || j['found'] is! bool) throw _bad;
    return j['found'] == true ? ManagementReceipt(j, op) : null;
  }

  @override
  Future<ManagementReceipt> retire(Session s, String b, String op) async =>
      ManagementReceipt(
        await _request(s, b, 'retire', {'operation_id': op, 'confirm': true}),
        op,
      );
  @override
  Future<ManagementReceipt> applyMetadata(
    Session s,
    String b,
    JsonMap payload,
  ) async => ManagementReceipt(
    await _request(s, b, 'apply-metadata', payload),
    str(payload['operation_id']),
    kind: str(payload['kind']),
  );
}

abstract interface class ManagementMarker {
  Future<String?> read(String brand);
  Future<void> write(String brand, String op);
  Future<void> clear(String brand);
}

class SecureManagementMarker implements ManagementMarker {
  const SecureManagementMarker();
  static const _storage = FlutterSecureStorage();
  String _key(String brand) {
    if (!managementId(brand)) throw _bad;
    return 'lc_affiliate_planning_v1_$brand';
  }

  @override
  Future<String?> read(String b) => _storage.read(key: _key(b));
  @override
  Future<void> write(String b, String op) =>
      _storage.write(key: _key(b), value: op);
  @override
  Future<void> clear(String b) => _storage.delete(key: _key(b));
}
