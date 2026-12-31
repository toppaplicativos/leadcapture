import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

abstract interface class OrgAccountManagementBackend {
  Future<JsonMap> snapshot(Session session, String brand);
  Future<JsonMap> save(Session session, String brand, JsonMap proposal);
}

abstract interface class OrgClientTypeQaBackend {
  Future<JsonMap> applyType(
    Session session,
    String brand,
    String proposalId,
    int revision,
    String proposalReceipt,
  );
}

class HttpOrgAccountManagementBackend
    implements OrgAccountManagementBackend, OrgClientTypeQaBackend {
  HttpOrgAccountManagementBackend({
    http.Client? client,
    String origin = apiOrigin,
  }) : _client = client ?? http.Client(),
       _base = Uri.parse(origin) {
    if (_base.userInfo.isNotEmpty ||
        _base.hasQuery ||
        _base.hasFragment ||
        !['', '/'].contains(_base.path) ||
        !(_base.scheme == 'https' ||
            _base.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(_base.host))) {
      throw ArgumentError('Origem inválida');
    }
  }
  final http.Client _client;
  final Uri _base;
  Future<JsonMap> _request(
    Session s,
    String brand, [
    JsonMap? body,
    bool apply = false,
  ]) async {
    if (s.user['radar_only'] == true ||
        !RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(brand)) {
      throw const ApiFailure('Contexto de organização inválido.');
    }
    final req =
        http.Request(
            apply
                ? 'POST'
                : body == null
                ? 'GET'
                : 'PUT',
            _base.resolve(
              '/api/org-account-management-native${apply
                  ? '/apply-type'
                  : body == null
                  ? ''
                  : '/proposal'}',
            ),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer ${s.token}',
            'X-Brand-Id': brand,
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          });
    if (body != null) req.body = jsonEncode(body);
    try {
      final resp = await _client.send(req).timeout(const Duration(seconds: 20));
      final bytes = <int>[];
      final end = DateTime.now().add(const Duration(seconds: 20));
      await for (final chunk in resp.stream.timeout(
        const Duration(seconds: 20),
      )) {
        if (DateTime.now().isAfter(end) ||
            bytes.length + chunk.length > 3 * 1024 * 1024) {
          throw const ApiFailure('Resposta excede o limite seguro.');
        }
        bytes.addAll(chunk);
      }
      final j = object(jsonDecode(utf8.decode(bytes)));
      if (resp.statusCode != 200) {
        throw ApiFailure(switch (j['error']) {
          'source_changed' =>
            'A estrutura de origem mudou. Atualize a base da proposta.',
          'revision_conflict' || 'proposal_conflict' =>
            'A proposta mudou. Atualize antes de tentar novamente.',
          'slug_in_use' =>
            'O endereço derivado já está em uso. Escolha outro nome.',
          'name_in_use' => 'Já existe registro com esse nome nesta marca.',
          'archive_protected' =>
            'Marca protegida: ativa no contexto, padrão ou última marca.',
          'proposal_limit' => 'Limite de propostas privadas atingido.',
          'type_mutation_disabled' =>
            'Aplicação QA não autorizada neste ambiente.',
          'already_applied' =>
            'Esta proposta já foi aplicada; prepare outra revisão.',
          'invalid_color' => 'Informe uma cor hexadecimal válida (#RRGGBB).',
          'invalid_permissions' => 'Selecione somente permissões reconhecidas.',
          'invalid_name' ||
          'invalid_text' => 'Confira os campos obrigatórios e limites.',
          _ =>
            resp.statusCode == 401
                ? 'Sua sessão expirou.'
                : resp.statusCode == 403
                ? 'Piloto indisponível para esta organização.'
                : 'Não foi possível confirmar a operação.',
        }, status: resp.statusCode);
      }
      if (j['success'] != true ||
          j['brand_id'] != brand ||
          j['mode'] != 'private_proposal' ||
          j['execution_enabled'] != false) {
        throw const ApiFailure('Escopo da resposta não confirmado.');
      }
      return j;
    } on ApiFailure {
      rethrow;
    } on TimeoutException {
      throw const ApiFailure(
        'Sem confirmação. Repita a mesma proposta ou confira o recibo.',
      );
    } catch (_) {
      throw const ApiFailure('Não foi possível conectar ao LeadCapture.');
    }
  }

  @override
  Future<JsonMap> snapshot(Session s, String b) => _request(s, b);
  @override
  Future<JsonMap> save(Session s, String b, JsonMap proposal) async {
    final j = await _request(s, b, proposal), p = object(j['proposal']);
    final expected = proposal['revision'];
    final doc = object(proposal['document']), received = object(p['document']);
    final k = str(proposal['kind']);
    for (final e in doc.entries.toList()) {
      if (e.key == 'permission_ids' && e.value is List) {
        doc[e.key] = (e.value as List).map((v) => str(v)).toList()..sort();
      } else if (e.value is String) {
        doc[e.key] = e.key == 'color'
            ? str(e.value).toLowerCase()
            : str(e.value).trim();
      }
    }
    bool same(dynamic a, dynamic b) =>
        a is List && b is List ? jsonEncode(a) == jsonEncode(b) : a == b;
    if (received.length != doc.length ||
        doc.entries.any((e) => !same(received[e.key], e.value)) ||
        (!k.startsWith('brand_') && p['scope_brand_id'] != b)) {
      throw const ApiFailure('Conteúdo do recibo não confirmado.');
    }

    if (p['id'] != proposal['id'] ||
        p['kind'] != proposal['kind'] ||
        p['target_id'] != proposal['target_id'] ||
        p['base_revision'] != proposal['base_revision'] ||
        expected is! int ||
        p['revision'] != expected + 1 ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(str(p['receipt']))) {
      throw const ApiFailure('Recibo privado não confirmado.');
    }
    return p;
  }

  @override
  Future<JsonMap> applyType(
    Session s,
    String b,
    String proposalId,
    int revision,
    String proposalReceipt,
  ) async {
    final r = await _request(s, b, {
      'proposal_id': proposalId,
      'revision': revision,
      'proposal_receipt': proposalReceipt,
      'confirm_qa': true,
    }, true);
    final a = object(r['applied']), result = object(a['result']);
    if (a['proposal_id'] != proposalId ||
        a['proposal_revision'] != revision ||
        a['type_mutation'] != 'qa_only' ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(str(a['receipt'])) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(str(result['revision'])) ||
        !RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(str(result['id'])) ||
        str(result['name']).isEmpty) {
      throw const ApiFailure('Recibo de aplicação QA não confirmado.');
    }
    return a;
  }
}

/// Indicative public slug, never a reservation. Backend rechecks the exact
/// normalized slug across the canonical brand/store data before saving.
String proposedSlug(String input) {
  const map = {
    'á': 'a',
    'à': 'a',
    'ã': 'a',
    'â': 'a',
    'ä': 'a',
    'é': 'e',
    'è': 'e',
    'ê': 'e',
    'ë': 'e',
    'í': 'i',
    'ì': 'i',
    'î': 'i',
    'ï': 'i',
    'ó': 'o',
    'ò': 'o',
    'õ': 'o',
    'ô': 'o',
    'ö': 'o',
    'ú': 'u',
    'ù': 'u',
    'û': 'u',
    'ü': 'u',
    'ç': 'c',
    'ñ': 'n',
  };
  final s = input
      .toLowerCase()
      .split('')
      .map((c) => map[c] ?? c)
      .join()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return s.length > 120 ? s.substring(0, 120) : s;
}
