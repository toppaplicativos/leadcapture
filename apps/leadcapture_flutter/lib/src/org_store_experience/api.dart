import 'dart:convert';
import 'dart:math';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart' show JsonMap;

String experienceOperation() {
  final r = Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

String exText(dynamic v, [String fallback = '']) => v is String ? v : fallback;
JsonMap exMap(dynamic v) {
  if (v is! Map) throw const ApiFailure('Dados da loja não confirmados.');
  return Map<String, dynamic>.from(v);
}

List<JsonMap> exList(dynamic v, {int max = 100}) {
  if (v is! List || v.length > max) {
    throw const ApiFailure('Dados da loja não confirmados.');
  }
  return v.map(exMap).toList();
}

JsonMap cloneDocument(JsonMap v) => exMap(jsonDecode(jsonEncode(v)));
bool _rev(dynamic v) => v is String && RegExp(r'^[a-f0-9]{64}$').hasMatch(v);
bool _id(dynamic v) =>
    v is String && RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(v);
const sections = [
  'announcement',
  'trust',
  'conversion',
  'whatsapp',
  'share',
  'pwa',
  'design',
  'seo',
  'client_changes',
];

JsonMap _document(dynamic raw) {
  final doc = exMap(raw);
  if (doc.keys.toSet().length != sections.length ||
      !sections.every(doc.containsKey)) {
    throw const ApiFailure('Proposta não reconhecida.');
  }
  for (final k in sections.where((k) => k != 'client_changes')) {
    doc[k] = exMap(doc[k]);
  }
  doc['whatsapp']['button'] = exMap(doc['whatsapp']['button']);
  doc['client_changes'] = exList(doc['client_changes'], max: 30);
  return doc;
}

class ExperienceStoreList {
  const ExperienceStoreList(this.stores, this.privateEnabled);
  final List<JsonMap> stores;
  final bool privateEnabled;
  factory ExperienceStoreList.from(JsonMap j) {
    final s = exList(j['stores']);
    if (s.any((x) => !_id(x['id'])) ||
        s.map((x) => x['id']).toSet().length != s.length ||
        j['private_enabled'] is! bool) {
      throw const ApiFailure('Lojas não confirmadas.');
    }
    return ExperienceStoreList(s, j['private_enabled'] as bool);
  }
}

class ExperienceDraft {
  const ExperienceDraft(this.revision, this.sourceRevision, this.document);
  final int revision;
  final String sourceRevision;
  final JsonMap document;
  factory ExperienceDraft.from(JsonMap j) {
    final r = j['revision'];
    if (r is! int || r < 1 || !_rev(j['source_revision'])) {
      throw const ApiFailure('Revisão não confirmada.');
    }
    return ExperienceDraft(
      r,
      j['source_revision'] as String,
      _document(j['document']),
    );
  }
}

class ExperienceDetail {
  const ExperienceDetail({
    required this.storeId,
    required this.sourceRevision,
    required this.identity,
    required this.source,
    required this.clientTypes,
    required this.clientsAvailable,
    required this.generalExcluded,
    required this.templates,
    required this.privateEnabled,
    this.applyEnabled,
    this.draft,
  });
  final String storeId, sourceRevision;
  final JsonMap identity, source;
  final List<JsonMap> clientTypes, templates;
  final bool clientsAvailable, privateEnabled;
  final bool? applyEnabled;
  final int generalExcluded;
  final ExperienceDraft? draft;
  factory ExperienceDetail.from(JsonMap j, String store) {
    if (j['store_id'] != store ||
        !_id(store) ||
        !_rev(j['source_revision']) ||
        j['publication_enabled'] != false ||
        j['private_enabled'] is! bool ||
        j['apply_enabled'] is! bool ||
        j['client_types_available'] is! bool ||
        j['general_types_excluded'] is! int) {
      throw const ApiFailure('Detalhe da loja não confirmado.');
    }
    final clients = exList(j['client_types']), tpl = exList(j['templates']);
    if (clients.any((x) => !_id(x['id'])) || tpl.any((x) => !_id(x['id']))) {
      throw const ApiFailure('Configuração não confirmada.');
    }
    return ExperienceDetail(
      storeId: store,
      sourceRevision: j['source_revision'] as String,
      identity: exMap(j['identity']),
      source: _document(j['source']),
      clientTypes: clients,
      clientsAvailable: j['client_types_available'] as bool,
      generalExcluded: j['general_types_excluded'] as int,
      templates: tpl,
      privateEnabled: j['private_enabled'] as bool,
      applyEnabled: j['apply_enabled'] as bool,
      draft: j['draft'] == null
          ? null
          : ExperienceDraft.from(exMap(j['draft'])),
    );
  }
}

class ExperienceApply {
  const ExperienceApply(this.draft, this.applied, this.deferred);
  final ExperienceDraft draft;
  final List<String> applied, deferred;
  factory ExperienceApply.from(JsonMap j) {
    List<String> fields(dynamic v) {
      if (v is! List ||
          v.length > 100 ||
          v.any((x) => x is! String || x.length > 100)) {
        throw const ApiFailure('Aplicação não confirmada.');
      }
      return List<String>.from(v);
    }

    return ExperienceApply(
      ExperienceDraft.from(exMap(j['draft'])),
      fields(j['applied_fields']),
      fields(j['deferred_fields']),
    );
  }
}

abstract interface class StoreExperienceBackend {
  Future<ExperienceApply> apply(
    Session s,
    String brand,
    String store,
    JsonMap body,
  );
  Future<ExperienceStoreList> list(Session s, String brand);
  Future<ExperienceDetail> detail(Session s, String brand, String store);
  Future<ExperienceDraft> save(
    Session s,
    String brand,
    String store,
    JsonMap body,
  );
}

class HttpStoreExperienceBackend implements StoreExperienceBackend {
  HttpStoreExperienceBackend({http.Client? client, String origin = apiOrigin})
    : _client = client ?? http.Client(),
      _origin = Uri.parse(origin);
  final http.Client _client;
  final Uri _origin;
  Future<JsonMap> _request(
    Session s,
    String brand,
    String path, [
    JsonMap? data,
  ]) async {
    if (!_id(brand) ||
        _origin.userInfo.isNotEmpty ||
        _origin.hasQuery ||
        _origin.hasFragment ||
        !['', '/'].contains(_origin.path) ||
        !(_origin.scheme == 'https' ||
            _origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(_origin.host))) {
      throw const ApiFailure('Origem ou marca inválida.');
    }
    final r =
        http.Request(
            data == null ? 'GET' : 'POST',
            _origin.resolve('/api/org-store-experience-native/stores$path'),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer ${s.token}',
            'X-Brand-Id': brand,
            'Accept': 'application/json',
            'Content-Type': 'application/json',
          });
    if (data != null) r.body = jsonEncode(data);
    try {
      final response = await _client
          .send(r)
          .timeout(const Duration(seconds: 15));
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 15),
      )) {
        if (bytes.length + chunk.length > 1200000) {
          throw const ApiFailure('Resposta acima do limite.');
        }
        bytes.addAll(chunk);
      }
      final j = exMap(jsonDecode(utf8.decode(bytes)));
      if (response.statusCode != 200) {
        throw ApiFailure(switch (j['error']) {
          'source_revision_conflict' || 'revision_conflict' =>
            'A configuração mudou. Atualize antes de salvar.',
          'invalid_url' =>
            'Use HTTPS, sem credenciais, parâmetros ou fragmentos na URL.',
          'invalid_color' => 'Use uma cor hexadecimal válida.',
          'invalid_promo_date' =>
            'Informe um término real futuro para a oferta.',
          'invalid_trust_items' =>
            'Faixa de confiança deve ter até três itens distintos, sem contato de WhatsApp.',
          'client_name_conflict' => 'Há nomes de tipos de cliente duplicados.',
          'apply_disabled' =>
            'Aplicação em configurações ainda não habilitada nesta marca.',
          'legacy_settings_reconciliation_required' =>
            'A configuração legada precisa de revisão antes de aplicar.',
          'private_studio_disabled' =>
            'A edição privada ainda não foi homologada para esta marca.',
          _ => 'Não foi possível confirmar nesta organização.',
        }, status: response.statusCode);
      }
      if (j['success'] != true || j['brand_id'] != brand) {
        throw const ApiFailure('Organização não confirmada.');
      }
      return j;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure('Resposta não confirmada. Repita ou atualize.');
    }
  }

  @override
  Future<ExperienceStoreList> list(Session s, String b) async =>
      ExperienceStoreList.from(await _request(s, b, ''));
  @override
  Future<ExperienceDetail> detail(Session s, String b, String store) async {
    if (!_id(store)) throw const ApiFailure('Loja inválida.');
    return ExperienceDetail.from(await _request(s, b, '/$store'), store);
  }

  @override
  Future<ExperienceDraft> save(
    Session s,
    String b,
    String store,
    JsonMap body,
  ) async {
    if (!_id(store)) throw const ApiFailure('Loja inválida.');
    final r = await _request(s, b, '/$store/draft', body),
        draft = ExperienceDraft.from(exMap(r['draft']));
    if (r['store_id'] != store ||
        r['operation_id'] != body['operation_id'] ||
        r['publication_enabled'] != false ||
        draft.revision != (body['revision'] as int) + 1 ||
        draft.sourceRevision != body['source_revision']) {
      throw const ApiFailure('Salvamento não confirmado.');
    }
    return draft;
  }

  @override
  Future<ExperienceApply> apply(
    Session s,
    String b,
    String store,
    JsonMap body,
  ) async {
    if (!_id(store)) throw const ApiFailure('Loja inválida.');
    final result = await _request(s, b, '/$store/apply', body);
    final applied = ExperienceApply.from(result);
    if (result['store_id'] != store ||
        result['operation_id'] != body['operation_id'] ||
        result['publication_enabled'] != false ||
        applied.draft.revision !=
            (body['revision'] as int) + (applied.applied.isEmpty ? 0 : 1)) {
      throw const ApiFailure('Aplicação não confirmada.');
    }
    return applied;
  }
}
