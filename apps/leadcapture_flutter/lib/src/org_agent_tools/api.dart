import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

abstract interface class OrgAgentToolsBackend {
  Future<JsonMap> snapshot(Session session, String brand);
  Future<JsonMap> save(
    Session session,
    String brand,
    String section,
    int revision,
    JsonMap document,
  );
}

class HttpOrgAgentToolsBackend implements OrgAgentToolsBackend {
  HttpOrgAgentToolsBackend({http.Client? client, String origin = apiOrigin})
    : _client = client ?? http.Client(),
      _base = Uri.parse(origin) {
    if (_base.userInfo.isNotEmpty ||
        _base.hasQuery ||
        _base.hasFragment ||
        !['', '/'].contains(_base.path) ||
        !(_base.scheme == 'https' ||
            (_base.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(_base.host)))) {
      throw ArgumentError('Origem inválida');
    }
  }
  final http.Client _client;
  final Uri _base;
  Future<JsonMap> _request(Session s, String brand, [JsonMap? payload]) async {
    if (!RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(brand) ||
        s.user['radar_only'] == true) {
      throw const ApiFailure('Selecione uma organização válida.');
    }
    final request =
        http.Request(
            payload == null ? 'GET' : 'PUT',
            _base.resolve(
              '/api/ai/native-agent-tools${payload == null ? '' : '/draft'}',
            ),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Accept': 'application/json',
            'Content-Type': 'application/json',
            'Authorization': 'Bearer ${s.token}',
            'x-brand-id': brand,
          });
    if (payload != null) request.body = jsonEncode(payload);
    try {
      final response = await _client
          .send(request)
          .timeout(const Duration(seconds: 20));
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 20),
      )) {
        if (bytes.length + chunk.length > 4 * 1024 * 1024) {
          throw const ApiFailure('O resultado ultrapassou o limite seguro.');
        }
        bytes.addAll(chunk);
      }
      final j = object(jsonDecode(utf8.decode(bytes)));
      if (response.statusCode == 409) {
        if (j['error'] == 'storage_limit' || j['error'] == 'limit_reached') {
          throw const ApiFailure(
            'Limite de rascunhos privados atingido.',
            status: 409,
          );
        }
        throw const ApiFailure(
          'O rascunho mudou. Atualize antes de salvar novamente.',
          status: 409,
        );
      }
      if (response.statusCode == 401) {
        throw const ApiFailure('Sua sessão expirou.', status: 401);
      }
      if (response.statusCode == 403) {
        throw const ApiFailure(
          'Piloto indisponível para esta organização.',
          status: 403,
        );
      }
      if (response.statusCode == 400) {
        throw ApiFailure(
          j['error'] == 'invalid_pairs'
              ? 'Use pergunta => resposta, uma por linha.'
              : 'Confira os campos e limites do rascunho.',
          status: 400,
        );
      }
      if (response.statusCode != 200 ||
          j['success'] != true ||
          j['brand_id'] != brand ||
          j['mode'] != 'private_draft' ||
          j['execution_enabled'] != false) {
        throw ApiFailure(
          'Não foi possível confirmar a operação.',
          status: response.statusCode,
        );
      }
      return j;
    } on ApiFailure {
      rethrow;
    } on TimeoutException {
      throw const ApiFailure(
        'Sem resposta. Repita o mesmo rascunho ou atualize.',
      );
    } catch (_) {
      throw const ApiFailure('Não foi possível conectar ao LeadCapture.');
    }
  }

  @override
  Future<JsonMap> snapshot(Session s, String brand) => _request(s, brand);
  @override
  Future<JsonMap> save(
    Session s,
    String brand,
    String section,
    int revision,
    JsonMap document,
  ) async {
    final j = await _request(s, brand, {
      'section': section,
      'revision': revision,
      'document': document,
    });
    final d = object(j['draft']);
    if (d['section'] != section ||
        d['revision'] != revision + 1 ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(str(d['receipt'])) ||
        object(d['document']).length != document.length ||
        document.entries.any((e) => object(d['document'])[e.key] != e.value)) {
      throw const ApiFailure('Recibo privado não confirmado.');
    }
    return d;
  }
}

/// No generation or sends: manually provided text is split and truncated
/// deterministically, counting Unicode scalars instead of UTF-16 code units.
class AgentTextPreview {
  const AgentTextPreview(this.bubbles, this.truncated);
  final List<String> bubbles;
  final bool truncated;
}

AgentTextPreview previewAgentText(
  String input,
  int maxChars,
  bool split,
  int maxBubbles,
) {
  final cap = maxChars.clamp(50, 4096).toInt();
  final limit = split ? maxBubbles.clamp(1, 5).toInt() : 1;
  final source = input.trim().runes.toList();
  final bubbles = <String>[];
  var start = 0;
  while (start < source.length && bubbles.length < limit) {
    var end = (start + cap).clamp(0, source.length).toInt();
    if (split && end < source.length) {
      final minBreak = start + (cap * .6).floor();
      for (var i = end - 1; i >= minBreak; i--) {
        if (source[i] == 32 || source[i] == 10) {
          end = i + 1;
          break;
        }
      }
    }
    final chunk = String.fromCharCodes(source.sublist(start, end)).trim();
    if (chunk.isNotEmpty) bubbles.add(chunk);
    start = end;
  }
  return AgentTextPreview(bubbles, start < source.length);
}
