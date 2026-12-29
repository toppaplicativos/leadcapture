import 'dart:convert';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

const _bad = ApiFailure('Resposta de automações não confirmada.');
const automationStatus = {
  'rascunho': 'Rascunho',
  'live': 'Ativa',
  'pausado': 'Pausada',
  'erro': 'Com erro',
  'active': 'Ativa',
  'paused': 'Pausada',
  'disabled': 'Desativada',
  'error': 'Com erro',
  'unknown': 'Não confirmado',
};
const autoAction = {
  'enviar_dm_wa': 'Mensagem WhatsApp',
  'enviar_dm_ig': 'Direct Instagram',
  'comentar_ig': 'Comentário Instagram',
  'publicar_conteudo': 'Publicar conteúdo',
  'enviar_email': 'E-mail',
  'notificar_equipe': 'Notificar equipe',
  'iniciar_fluxo': 'Iniciar fluxo',
  'unknown': 'Etapa não reconhecida',
};
const autoOutcomes = {
  'inactive': 'Regra inativa',
  'keyword_mismatch': 'Palavra-chave não coincide',
  'surface_conflict': 'Outra regra tem prioridade',
  'cooldown': 'Intervalo mínimo não atingido',
  'max_por_usuario': 'Limite por pessoa',
  'max_por_hora': 'Limite por hora',
  'max_por_dia': 'Limite diário',
  'janela': 'Fora da janela de funcionamento',
  'would_pass_definition_gate': 'Passaria pelas regras simuladas',
};
const autoSurfaces = {
  'dm': 'Direct',
  'public_comment': 'Comentário público',
  'other': 'Outro canal',
};
const runStatuses = {
  'running': 'Em execução',
  'success': 'Sucesso registrado',
  'error': 'Erro registrado',
  'skipped': 'Ignorada',
  'unknown': 'Não confirmado',
};
bool _id(dynamic v) =>
    v is String && RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(v);
String _text(dynamic v, int max) {
  if (v is! String || v.length > max) throw _bad;
  return v;
}

int? _count(dynamic v) {
  if (v == null) return null;
  if (v is! int || v < 0) throw _bad;
  return v;
}

Map<String, int?> _metrics(dynamic v) => {
  for (final k in ['runs', 'sucessos', 'falhas']) k: _count(object(v)[k]),
};
List<JsonMap> _rows(dynamic v, int max) {
  final rs = objects(v);
  if (v is! List || v.length != rs.length || v.length > max) throw _bad;
  return rs;
}

class AutomationDefinition {
  AutomationDefinition(JsonMap j)
    : id = str(j['id']),
      title = _text(j['title'], 200),
      description = _text(j['description'], 600),
      active = j['active'] == true,
      status = str(j['status']),
      trigger = object(j['trigger']),
      stepCount = _count(j['step_count']),
      metrics = _metrics(j['metrics']),
      next = str(j['next_run_at']),
      last = str(j['last_run_at']) {
    if (!_id(id) ||
        j['active'] is! bool ||
        !automationStatus.containsKey(status) ||
        !['event', 'schedule', 'unknown'].contains(trigger['kind'])) {
      throw _bad;
    }
  }
  final String id, title, description, status, next, last;
  final bool active;
  final JsonMap trigger;
  final int? stepCount;
  final Map<String, int?> metrics;
  bool get instagramEvent =>
      trigger['kind'] == 'event' &&
      trigger['platform'] == 'instagram' &&
      _id(trigger['event']);
  String get triggerLabel => trigger['kind'] == 'event'
      ? '${str(trigger['platform'])} • ${str(trigger['event'])}'
      : trigger['kind'] == 'schedule'
      ? 'Agenda • ${str(trigger['frequency'])}'
      : 'Gatilho não confirmado';
}

class AutomationCatalog {
  AutomationCatalog(JsonMap j)
    : slug = str(j['slug']),
      title = _text(j['title'], 140),
      description = _text(j['description'], 600),
      category = str(j['category']),
      frequency = str(j['frequency']),
      cron = str(j['cron']),
      state = j['state'] == null ? null : object(j['state']) {
    if (!_id(slug) ||
        state != null &&
            (!_id(state!['id']) ||
                !automationStatus.containsKey(state!['status']))) {
      throw _bad;
    }
    if (state != null) _metrics(state!['metrics']);
  }
  final String slug, title, description, category, frequency, cron;
  final JsonMap? state;
  String get status => state == null
      ? 'Sem registro neste escopo'
      : automationStatus[state!['status']]!;
  Map<String, int?> get metrics => _metrics(state?['metrics']);
}

class AutomationSnapshot {
  AutomationSnapshot(JsonMap j)
    : definitions = _rows(
        j['definitions'],
        50,
      ).map(AutomationDefinition.new).toList(),
      catalog = _rows(j['catalog'], 100).map(AutomationCatalog.new).toList(),
      definitionsAvailable = j['definitions_available'] == true,
      catalogAvailable = j['catalog_available'] == true,
      more = j['definitions_more'] == true {
    if (j['execution_enabled'] != false ||
        [
          'definitions_available',
          'catalog_available',
          'definitions_more',
        ].any((k) => j[k] is! bool) ||
        definitions.map((r) => r.id).toSet().length != definitions.length ||
        catalog.map((r) => r.slug).toSet().length != catalog.length) {
      throw _bad;
    }
  }
  final List<AutomationDefinition> definitions;
  final List<AutomationCatalog> catalog;
  final bool definitionsAvailable, catalogAvailable, more;
}

class AutomationDetail {
  AutomationDetail(JsonMap j)
    : source = str(j['source']),
      definition = j['source'] == 'definition'
          ? AutomationDefinition(object(j['definition']))
          : null,
      catalog = j['source'] == 'catalog'
          ? AutomationCatalog(object(j['catalog']))
          : null,
      steps = j['source'] == 'definition'
          ? _rows(object(j['definition'])['steps'], 50)
          : [],
      limits = object(object(j['definition'])['limits']),
      omitted = _count(object(j['definition'])['omitted_steps']),
      runs = _rows(j['runs'], 50),
      runsAvailable = j['runs_available'] == true,
      runsMore = j['runs_more'] == true {
    if (!['definition', 'catalog'].contains(source) ||
        j['runs_available'] is! bool ||
        j['runs_more'] is! bool ||
        steps.any(
          (x) =>
              !autoAction.containsKey(x['type']) ||
              x['configuration_hidden'] != true,
        ) ||
        runs.any(
          (x) => !_id(x['id']) || !runStatuses.containsKey(x['status']),
        )) {
      throw _bad;
    }
  }
  final String source;
  final AutomationDefinition? definition;
  final AutomationCatalog? catalog;
  final List<JsonMap> steps, runs;
  final JsonMap limits;
  final int? omitted;
  final bool runsAvailable, runsMore;
}

class AutomationSimulation {
  AutomationSimulation(JsonMap j)
    : event = str(j['event']),
      timezone = _text(j['host_timezone'], 120),
      at = str(j['scenario_at']),
      results = _rows(j['results'], 100) {
    if (j['mode'] != 'synthetic_definition_gate' ||
        j['platform'] != 'instagram' ||
        j['execution_enabled'] != false ||
        j['actual_dispatch_unverified'] != true ||
        !_id(event) ||
        DateTime.tryParse(at) == null ||
        results.any(
          (x) =>
              !_id(x['id']) ||
              x['title'] is! String ||
              !autoSurfaces.containsKey(x['surface']) ||
              !autoOutcomes.containsKey(x['outcome']) ||
              x['keyword_match'] is! bool ||
              x['selected'] is! bool,
        )) {
      throw _bad;
    }
  }
  final String event, timezone, at;
  final List<JsonMap> results;
}

const automationCases = {
  'custom': 'Seu cenário',
  'first_contact': 'Primeiro contato',
  'repeat_recent': 'Repetição em 1 min',
  'saturation': 'Contadores em 10 mil',
};

class AutomationMatrix {
  AutomationMatrix(JsonMap j)
    : event = str(j['event']),
      timezone = _text(j['host_timezone'], 120),
      at = str(j['scenario_at']) {
    if (j['mode'] != 'synthetic_definition_matrix' ||
        j['execution_enabled'] != false ||
        j['actual_dispatch_unverified'] != true ||
        j['platform'] != 'instagram' ||
        !_id(event) ||
        DateTime.tryParse(at) == null) {
      throw _bad;
    }
    final rows = _rows(j['scenarios'], 4);
    if (rows.length != 4 ||
        rows.map((r) => r['key']).join(',') != automationCases.keys.join(',')) {
      throw _bad;
    }
    for (final row in rows) {
      final result = AutomationSimulation({
        ...j,
        'mode': 'synthetic_definition_gate',
        'results': row['results'],
      });
      cases[row['key'] as String] = result;
    }
    final base = cases['custom']!.results;
    if (base.map((r) => r['id']).toSet().length != base.length) throw _bad;
    for (final c in cases.values) {
      if (c.results.length != base.length) throw _bad;
      for (var i = 0; i < base.length; i++) {
        for (final k in [
          'id',
          'title',
          'surface',
          'keyword_match',
          'selected',
        ]) {
          if (c.results[i][k] != base[i][k]) throw _bad;
        }
      }
    }
  }
  final String event, timezone, at;
  final Map<String, AutomationSimulation> cases = {};
  int passes(String key) => cases[key]!.results
      .where((x) => x['outcome'] == 'would_pass_definition_gate')
      .length;
}

abstract interface class AutomationBackend {
  Future<AutomationSnapshot> list(Session s, String brand, int offset);
  Future<AutomationDetail> detail(
    Session s,
    String brand,
    String source,
    String id,
  );
  Future<AutomationSimulation> simulate(
    Session s,
    String brand,
    String event,
    String message,
    JsonMap stats,
  );
  Future<AutomationMatrix> compare(
    Session s,
    String brand,
    String event,
    String message,
    JsonMap stats,
  );
}

class HttpAutomationBackend implements AutomationBackend {
  HttpAutomationBackend({http.Client? client, String origin = apiOrigin})
    : client = client ?? http.Client(),
      origin = Uri.parse(origin) {
    if (this.origin.userInfo.isNotEmpty ||
        this.origin.hasQuery ||
        this.origin.hasFragment ||
        !['', '/'].contains(this.origin.path) ||
        !(this.origin.scheme == 'https' ||
            this.origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(this.origin.host))) {
      throw ArgumentError('Origem inválida');
    }
  }
  final http.Client client;
  final Uri origin;
  Future<JsonMap> request(
    Session s,
    String b,
    String path,
    JsonMap body,
  ) async {
    if (!_id(b)) throw const ApiFailure('Organização inválida.');
    try {
      final req =
          http.Request('POST', origin.resolve('/api/automations-native/$path'))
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
        await client.send(req).timeout(const Duration(seconds: 18)),
      ).timeout(const Duration(seconds: 12));
      if (res.bodyBytes.length > 500000) throw _bad;
      final j = object(jsonDecode(utf8.decode(res.bodyBytes)));
      if (res.statusCode != 200 || j['success'] != true || j['brand_id'] != b) {
        throw ApiFailure(switch (j['error']) {
          'simulation_configuration_unconfirmed' =>
            'Uma configuração existente não pôde ser simulada com segurança.',
          'simulation_limit' =>
            'Há mais de 100 regras neste evento. Simulação não confirmada.',
          'revision_conflict' =>
            'Outra revisão já foi salva. Confira o histórico antes de editar.',
          'idempotency_conflict' =>
            'Operação incompatível com o recibo anterior.',
          'pilot_disabled' =>
            'A gravação de projetos ainda não está habilitada nesta organização.',
          'mandatory_draft_guards' =>
            'Consentimento, descadastro e revisão são obrigatórios.',
          'inconsistent_simulation_stats' =>
            'O total da última hora não pode superar o total do dia.',
          _ =>
            res.statusCode == 401
                ? 'Sua sessão expirou.'
                : 'Não foi possível confirmar as automações.',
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
  Future<AutomationSnapshot> list(Session s, String b, int offset) async =>
      AutomationSnapshot(await request(s, b, 'list', {'offset': offset}));
  @override
  Future<AutomationDetail> detail(
    Session s,
    String b,
    String source,
    String id,
  ) async {
    final d = AutomationDetail(
      await request(s, b, 'detail', {'source': source, 'id': id}),
    );
    if (d.source != source || (d.definition?.id ?? d.catalog?.slug) != id) {
      throw _bad;
    }
    return d;
  }

  @override
  Future<AutomationSimulation> simulate(
    Session s,
    String b,
    String event,
    String message,
    JsonMap stats,
  ) async {
    final r = AutomationSimulation(
      await request(s, b, 'simulate', {
        'event': event,
        'message': message,
        'synthetic': true,
        'stats': stats,
      }),
    );
    if (r.event != event) throw _bad;
    return r;
  }

  @override
  Future<AutomationMatrix> compare(
    Session s,
    String b,
    String event,
    String message,
    JsonMap stats,
  ) async {
    final r = AutomationMatrix(
      await request(s, b, 'simulate-matrix', {
        'event': event,
        'message': message,
        'synthetic': true,
        'stats': stats,
      }),
    );
    if (r.event != event) throw _bad;
    return r;
  }
}
