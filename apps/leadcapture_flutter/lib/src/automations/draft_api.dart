import 'dart:convert';
import 'dart:math';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';

const draftEvents = <String, Map<String, String>>{
  'instagram': {
    'novo_seguidor': 'Novo seguidor',
    'dm_keyword': 'Direct com palavra-chave',
    'comentario_keyword': 'Comentário com palavra-chave',
    'mencao_story': 'Menção em story',
    'resposta_padrao_dm': 'Resposta padrão em Direct',
  },
  'whatsapp': {
    'dm_recebida': 'Mensagem recebida',
    'dm_keyword': 'Mensagem com palavra-chave',
    'lead_recebido': 'Lead recebido',
  },
  'leads': {
    'lead_criado': 'Novo lead',
    'lead_status_alterado': 'Status do lead alterado',
    'pedido_criado': 'Novo pedido',
  },
  'email': {'formulario_contato': 'Formulário de contato'},
};
const draftChannels = {
  'instagram': 'Instagram',
  'whatsapp': 'WhatsApp',
  'leads': 'Leads e pedidos',
  'email': 'E-mail',
};
const draftActionTypes = <String, List<String>>{
  'instagram': ['enviar_dm_ig', 'comentar_ig', 'publicar_conteudo'],
  'whatsapp': ['enviar_dm_wa', 'iniciar_fluxo', 'notificar_equipe'],
  'leads': ['notificar_equipe', 'enviar_dm_wa', 'iniciar_fluxo'],
  'email': ['enviar_email'],
};
const draftFrequencies = {
  'diario': 'Diária',
  'semanal': 'Semanal',
  'mensal': 'Mensal',
  'uma_vez': 'Uma vez',
  'intervalo': 'Intervalo',
};
const draftZones = {
  'America/Fortaleza': 'Fortaleza',
  'America/Sao_Paulo': 'Brasília',
  'America/Manaus': 'Manaus',
  'America/Rio_Branco': 'Rio Branco',
};
const targets = {
  'event_actor': 'Pessoa do gatilho',
  'reviewed_audience': 'Público a revisar',
  'team': 'Equipe interna',
  'content_review': 'Conteúdo a revisar',
  'flow_review': 'Fluxo a vincular',
};
const draftLeadStatus = {
  'any': 'Qualquer status',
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
const draftResultLabels = {
  'archived': 'Projeto arquivado',
  'schedule_not_evaluated': 'Agenda não executada',
  'keyword_mismatch': 'Palavra-chave não coincide',
  'status_mismatch': 'Status não coincide',
  'tag_mismatch': 'Etiqueta não coincide',
  'opted_out': 'Descadastro bloqueia',
  'consent_missing': 'Consentimento ausente',
  'outside_hours': 'Fora do horário',
  'daily_limit': 'Limite diário atingido',
  'review_required': 'Aguardaria revisão humana',
};
const draftCaseLabels = {
  'first_contact': 'Primeiro contato · opt-in fictício',
  'missing_consent': 'Sem consentimento',
  'withdrawn': 'Consentimento retirado',
  'saturation': 'Limite diário atingido',
};
const draftSections = {
  'title': 'Nome',
  'description': 'Objetivo',
  'trigger': 'Gatilho',
  'conditions': 'Condições',
  'pipeline': 'Sequência',
  'limits': 'Limites',
  'priority': 'Prioridade',
  'archived': 'Arquivamento',
};
const _bad = ApiFailure('Resposta do editor não confirmada.');
bool ruleId(dynamic v) => v is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(v);
String newRuleId() {
  final r = Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

JsonMap cloneMap(JsonMap value) => object(jsonDecode(jsonEncode(value)));
bool _strictKeys(JsonMap v, List<String> keys) =>
    v.length == keys.length && keys.every(v.containsKey);
bool _int(dynamic v, int min, int max) => v is int && v >= min && v <= max;
bool _text(dynamic v, int max, [int min = 0]) =>
    v is String &&
    v.length <= max &&
    v.trim().length >= min &&
    !RegExp(r'[\x00-\x08\x0b-\x1f\x7f]').hasMatch(v);
String _normalize(String s) {
  const from = 'áàâãäéèêëíìîïóòôõöúùûüç', to = 'aaaaaeeeeiiiiooooouuuuc';
  s = s.toLowerCase().replaceAll(RegExp(r'[\u0300-\u036f]'), '').trim();
  for (var i = 0; i < from.length; i++) {
    s = s.replaceAll(from[i], to[i]);
  }
  return s;
}

bool _clock(dynamic v) =>
    v is String && RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(v);
bool _date(dynamic v) {
  if (v is! String ||
      !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v) ||
      v.compareTo('2020-01-01') < 0 ||
      v.compareTo('2100-12-31') > 0) {
    return false;
  }
  final d = DateTime.tryParse(v);
  return d != null && d.toIso8601String().substring(0, 10) == v;
}

bool _days(dynamic v, int min, int max) =>
    v is List &&
    v.length <= max - min + 1 &&
    v.every((x) => _int(x, min, max)) &&
    v.toSet().length == v.length;
List<String> allowedDraftActions(JsonMap t) => t['kind'] == 'schedule'
    ? draftActionTypes.values.expand((x) => x).toSet().toList()
    : draftActionTypes[t['platform']] ?? [];
String draftTarget(String type, JsonMap t) => switch (type) {
  'notificar_equipe' => 'team',
  'publicar_conteudo' => 'content_review',
  'iniciar_fluxo' => 'flow_review',
  _ => t['kind'] == 'event' ? 'event_actor' : 'reviewed_audience',
};
JsonMap eventTrigger([String platform = 'instagram']) => {
  'kind': 'event',
  'platform': platform,
  'event': platform == 'instagram'
      ? 'dm_keyword'
      : draftEvents[platform]!.keys.first,
  'keywords': <String>[],
  'keyword_mode': 'any',
};
JsonMap scheduleTrigger([String frequency = 'diario']) => {
  'kind': 'schedule',
  'frequency': frequency,
  'timezone': 'America/Fortaleza',
  'time': frequency == 'intervalo' ? null : '09:00',
  'weekdays': frequency == 'semanal' ? [1] : <int>[],
  'monthdays': frequency == 'mensal' ? [1] : <int>[],
  'date': frequency == 'uma_vez'
      ? DateTime.now()
            .add(const Duration(days: 1))
            .toIso8601String()
            .substring(0, 10)
      : null,
  'interval_minutes': frequency == 'intervalo' ? 60 : null,
};
JsonMap newRuleStep(JsonMap trigger, [String? type]) {
  type ??= allowedDraftActions(trigger).first;
  return {
    'id': newRuleId(),
    'type': type,
    'content': '',
    'subject': '',
    'delay_seconds': 0,
    'target': draftTarget(type, trigger),
  };
}

class RuleDraft {
  RuleDraft({
    required this.id,
    required this.version,
    required this.definition,
  });
  factory RuleDraft.empty() {
    final tr = eventTrigger();
    return RuleDraft(
      id: newRuleId(),
      version: 0,
      definition: {
        'title': '',
        'description': '',
        'trigger': tr,
        'conditions': {
          'consent_required': true,
          'exclude_opt_out': true,
          'review_required': true,
          'lead_status': 'any',
          'required_tag': '',
        },
        'pipeline': [newRuleStep(tr)],
        'limits': {
          'per_actor': 1,
          'cooldown_seconds': 3600,
          'per_hour': 20,
          'per_day': 100,
          'window_seconds': 86400,
          'hours': null,
        },
        'priority': 100,
        'archived': false,
      },
    );
  }
  factory RuleDraft.from(JsonMap j) {
    final d = RuleDraft(
      id: str(j['id']),
      version: j['version'] is int ? j['version'] : -1,
      definition: cloneMap(object(j['definition'])),
    );
    if (!ruleId(d.id) ||
        !_int(d.version, 1, 100) ||
        j['execution_enabled'] != false ||
        d.issues.isNotEmpty) {
      throw _bad;
    }
    return d;
  }
  final String id;
  final int version;
  final JsonMap definition;
  JsonMap get trigger => object(definition['trigger']);
  JsonMap get conditions => object(definition['conditions']);
  JsonMap get limits => object(definition['limits']);
  List<JsonMap> get steps => objects(definition['pipeline']);
  String get title => str(definition['title']);
  bool get archived => definition['archived'] == true;
  RuleDraft withField(String key, dynamic value) => RuleDraft(
    id: id,
    version: version,
    definition: cloneMap({...definition, key: value}),
  );
  RuleDraft atVersion(int v) =>
      RuleDraft(id: id, version: v, definition: cloneMap(definition));
  JsonMap payload(String operation) => {
    'id': id,
    'operation_id': operation,
    'version': version,
    'definition': cloneMap(definition),
    'confirm': true,
  };
  List<String> get issues {
    final d = definition, t = trigger, c = conditions, l = limits;
    final out = <String>[];
    if (!_strictKeys(d, draftSections.keys.toList()) ||
        !_text(d['title'], 120, 1) ||
        !_text(d['description'], 800) ||
        !_int(d['priority'], 1, 1000) ||
        d['archived'] is! bool) {
      out.add('Preencha nome, objetivo e prioridade válidos.');
    }
    if (t['kind'] == 'event') {
      final kws = t['keywords'];
      if (!_strictKeys(t, [
            'kind',
            'platform',
            'event',
            'keywords',
            'keyword_mode',
          ]) ||
          draftEvents[t['platform']]?.containsKey(t['event']) != true ||
          !['any', 'all'].contains(t['keyword_mode']) ||
          kws is! List ||
          kws.length > 20 ||
          kws.any((x) => !_text(x, 80, 1)) ||
          kws.whereType<String>().any((x) => _normalize(x).isEmpty) ||
          kws.whereType<String>().map(_normalize).toSet().length !=
              kws.length ||
          (['dm_keyword', 'comentario_keyword'].contains(t['event']) &&
              kws.isEmpty)) {
        out.add(
          'Gatilho: escolha evento e palavras-chave válidas, sem repetição.',
        );
      }
    } else if (t['kind'] == 'schedule') {
      final f = t['frequency'], wd = t['weekdays'], md = t['monthdays'];
      if (!_strictKeys(t, [
            'kind',
            'frequency',
            'timezone',
            'time',
            'weekdays',
            'monthdays',
            'date',
            'interval_minutes',
          ]) ||
          !draftFrequencies.containsKey(f) ||
          !draftZones.containsKey(t['timezone']) ||
          !_days(wd, 0, 6) ||
          !_days(md, 1, 31) ||
          ((f == 'semanal') != (wd is List && wd.isNotEmpty)) ||
          ((f == 'mensal') != (md is List && md.isNotEmpty)) ||
          (f == 'intervalo'
              ? (t['time'] != null ||
                    t['date'] != null ||
                    !_int(t['interval_minutes'], 1, 43200))
              : (!_clock(t['time']) ||
                    t['interval_minutes'] != null ||
                    (f == 'uma_vez'
                        ? !_date(t['date'])
                        : t['date'] != null)))) {
        out.add('Agenda: confira a frequência, data, hora e dias.');
      }
    } else {
      out.add('Escolha um gatilho.');
    }
    if (!_strictKeys(c, [
          'consent_required',
          'exclude_opt_out',
          'review_required',
          'lead_status',
          'required_tag',
        ]) ||
        c['consent_required'] != true ||
        c['exclude_opt_out'] != true ||
        c['review_required'] != true ||
        !draftLeadStatus.containsKey(c['lead_status']) ||
        !_text(c['required_tag'], 60)) {
      out.add('Condições de consentimento e filtros inválidos.');
    }
    final h = l['hours'];
    if (!_strictKeys(l, [
          'per_actor',
          'cooldown_seconds',
          'per_hour',
          'per_day',
          'window_seconds',
          'hours',
        ]) ||
        !_int(l['per_actor'], 1, 1000) ||
        !_int(l['cooldown_seconds'], 0, 2592000) ||
        !_int(l['per_hour'], 1, 1000) ||
        !_int(l['per_day'], 1, 10000) ||
        !_int(l['window_seconds'], 60, 2592000) ||
        (l['per_hour'] is int &&
            l['per_day'] is int &&
            l['per_hour'] > l['per_day']) ||
        (l['per_actor'] is int &&
            l['per_day'] is int &&
            l['per_actor'] > l['per_day']) ||
        (h != null &&
            (h is! Map ||
                !_strictKeys(object(h), ['start', 'end', 'timezone']) ||
                !_int(h['start'], 0, 23) ||
                !_int(h['end'], 0, 24) ||
                h['start'] == h['end'] ||
                !draftZones.containsKey(h['timezone'])))) {
      out.add('Limites: números, janela e tetos precisam ser coerentes.');
    }
    final p = steps, allowed = allowedDraftActions(t);
    if (d['pipeline'] is! List ||
        p.length != (d['pipeline'] as List).length ||
        p.isEmpty ||
        p.length > 12 ||
        p.map((x) => x['id']).toSet().length != p.length ||
        p.any(
          (x) =>
              !_strictKeys(x, [
                'id',
                'type',
                'content',
                'subject',
                'delay_seconds',
                'target',
              ]) ||
              !ruleId(x['id']) ||
              !allowed.contains(x['type']) ||
              !_text(x['content'], 1600, 1) ||
              !_text(x['subject'], 140, x['type'] == 'enviar_email' ? 1 : 0) ||
              (x['type'] != 'enviar_email' && x['subject'] != '') ||
              !_int(x['delay_seconds'], 0, 86400) ||
              x['target'] != draftTarget(str(x['type']), t),
        )) {
      out.add(
        'Sequência: complete as etapas compatíveis, conteúdo e intervalos.',
      );
    }
    return out;
  }

  String get triggerLabel => trigger['kind'] == 'schedule'
      ? 'Agenda · ${draftFrequencies[trigger['frequency']] ?? '—'}'
      : '${draftChannels[trigger['platform']] ?? '—'} · ${draftEvents[trigger['platform']]?[trigger['event']] ?? '—'}';
  List<String> changesFrom(RuleDraft previous) => draftSections.keys
      .where(
        (k) => jsonEncode(definition[k]) != jsonEncode(previous.definition[k]),
      )
      .toList();
}

class RuleSummary {
  RuleSummary(JsonMap j)
    : id = str(j['id']),
      version = j['version'] is int ? j['version'] : -1,
      title = str(j['title']),
      kind = str(j['trigger_kind']),
      stepCount = j['step_count'] is int ? j['step_count'] : -1,
      archived = j['archived'] == true,
      savedAt = str(j['saved_at']) {
    if (!ruleId(id) ||
        !_int(version, 1, 100) ||
        !_text(title, 120, 1) ||
        !['event', 'schedule'].contains(kind) ||
        !_int(stepCount, 1, 12) ||
        j['archived'] is! bool ||
        DateTime.tryParse(savedAt) == null) {
      throw _bad;
    }
  }
  final String id, title, kind, savedAt;
  final int version, stepCount;
  final bool archived;
}

class RuleSnapshot {
  RuleSnapshot(JsonMap j)
    : available = j['available'] == true,
      enabled = j['mutation_enabled'] == true,
      more = j['more'] == true,
      drafts = objects(j['drafts']).map(RuleSummary.new).toList() {
    if (j['execution_enabled'] != false ||
        j['available'] is! bool ||
        j['mutation_enabled'] is! bool ||
        j['more'] is! bool ||
        j['drafts'] is! List ||
        drafts.length != (j['drafts'] as List).length ||
        drafts.length > 30 ||
        drafts.map((x) => x.id).toSet().length != drafts.length ||
        (!available && (enabled || drafts.isNotEmpty))) {
      throw _bad;
    }
  }
  final bool available, enabled, more;
  final List<RuleSummary> drafts;
}

class RuleDetail {
  RuleDetail(JsonMap j)
    : draft = RuleDraft.from(object(j['draft'])),
      latest = j['latest_version'] is int ? j['latest_version'] : -1,
      revisions = objects(j['revisions']).map(RuleSummary.new).toList() {
    if (j['execution_enabled'] != false ||
        !_int(latest, 1, 100) ||
        revisions.length != latest ||
        revisions.any((r) => r.id != draft.id) ||
        List.generate(latest, (i) => latest - i).join(',') !=
            revisions.map((r) => r.version).join(',') ||
        draft.version > latest ||
        j['revisions'] is! List ||
        (j['revisions'] as List).length != revisions.length) {
      throw _bad;
    }
  }
  final RuleDraft draft;
  final int latest;
  final List<RuleSummary> revisions;
}

class RuleReceipt {
  RuleReceipt(JsonMap j)
    : id = str(j['id']),
      operation = str(j['operation_id']),
      version = j['version'] is int ? j['version'] : -1 {
    if (!ruleId(id) || !ruleId(operation) || !_int(version, 1, 100)) throw _bad;
  }
  final String id, operation;
  final int version;
}

class RuleSimulation {
  RuleSimulation(JsonMap j)
    : at = str(j['scenario_at']),
      results = objects(j['results']) {
    if (j['mode'] != 'synthetic_draft_review' ||
        j['execution_enabled'] != false ||
        DateTime.tryParse(at) == null ||
        results.length != 4 ||
        j['results'] is! List ||
        (j['results'] as List).length != 4 ||
        results.map((x) => x['key']).join(',') !=
            draftCaseLabels.keys.join(',') ||
        results.any((x) => !draftResultLabels.containsKey(x['outcome']))) {
      throw _bad;
    }
  }
  final String at;
  final List<JsonMap> results;
}

abstract interface class AutomationDraftBackend {
  Future<RuleSnapshot> list(Session session, String brand, int offset);
  Future<RuleDetail> detail(
    Session session,
    String brand,
    String id,
    int? version,
  );
  Future<RuleReceipt> save(Session session, String brand, JsonMap body);
  Future<RuleReceipt?> receipt(Session session, String brand, String operation);
  Future<RuleSimulation> simulate(
    Session session,
    String brand,
    RuleDraft rule,
    String message,
    String status,
    String tag,
  );
}

abstract interface class AutomationLabBackend {
  Future<RuleLabReport> laboratory(
    Session s,
    String brand,
    RuleDraft rule,
    JsonMap inputs,
  );
}

const labScenarios = {
  'single': 'Primeiro contato',
  'repeat': 'Mesmo ator · 4 eventos',
  'burst': 'Rajada · atores distintos',
  'duplicate': 'Evento repetido',
  'no_consent': 'Sem consentimento',
  'withdraw': 'Revogação após 1 segundo',
  'wrong_event': 'Evento incompatível',
};
const labOutcomes = {
  ...draftResultLabels,
  'admitted': 'Sequência admitida (QA)',
  'duplicate_event': 'Evento repetido ignorado',
  'event_mismatch': 'Gatilho incompatível',
  'actor_limit': 'Limite por ator',
  'cooldown': 'Intervalo mínimo',
  'hourly_limit': 'Limite da última hora',
  'withdrawn': 'Consentimento retirado (QA)',
  'pending_clock': 'Além do relógio simulado',
  'prior_step_blocked': 'Etapa anterior bloqueada',
};
const labCountKeys = [
  'triggers',
  'admitted',
  'excluded',
  'review',
  'blocked',
  'pending',
  'duplicates',
];

class RuleLabReport {
  RuleLabReport(JsonMap j, RuleDraft rule, JsonMap input)
    : start = str(j['start_at']),
      end = str(j['end_at']),
      zone = str(j['timezone']),
      truncated = j['truncated'] == true,
      counts = object(j['counts']),
      rows = objects(j['rows']),
      occurrences = j['occurrence_count'] is int ? j['occurrence_count'] : -1 {
    final a = DateTime.tryParse(start), b = DateTime.tryParse(end);
    if (j['mode'] != 'synthetic_sequence_lab' ||
        j['execution_enabled'] != false ||
        j['id'] != rule.id ||
        j['version'] != rule.version ||
        j['scenario'] != input['scenario'] ||
        start != input['start_at'] ||
        a == null ||
        b == null ||
        b.difference(a) != Duration(hours: input['hours'] as int) ||
        !draftZones.containsKey(zone) ||
        j['truncated'] is! bool ||
        !_int(occurrences, 0, 24) ||
        !_strictKeys(counts, labCountKeys) ||
        counts.values.any((x) => !_int(x, 0, 300)) ||
        counts['admitted'] + counts['excluded'] != counts['triggers'] ||
        j['rows'] is! List ||
        rows.length != (j['rows'] as List).length ||
        rows.length > 330 ||
        rows.any(
          (r) =>
              DateTime.tryParse(str(r['at'])) == null ||
              r['actor'] is! String ||
              !RegExp(r'^QA-[0-9]{1,2}$').hasMatch(r['actor']) ||
              !['trigger', 'withdrawal', 'step'].contains(r['kind']) ||
              !labOutcomes.containsKey(r['outcome']) ||
              (r['kind'] == 'step' &&
                  (!_int(r['step'], 1, rule.steps.length) ||
                      r['action'] !=
                          rule.steps[(r['step'] as int) - 1]['type'] ||
                      r['target'] !=
                          rule.steps[(r['step'] as int) - 1]['target'])),
        )) {
      throw _bad;
    }
    final triggerRows = rows.where((r) => r['kind'] == 'trigger').toList();
    final steps = rows.where((r) => r['kind'] == 'step').toList();
    final reviews = steps
        .where((r) => r['outcome'] == 'review_required')
        .length;
    final waiting = steps.where((r) => r['outcome'] == 'pending_clock').length;
    if (triggerRows.length != counts['triggers'] ||
        triggerRows.where((r) => r['outcome'] == 'admitted').length !=
            counts['admitted'] ||
        triggerRows.where((r) => r['outcome'] == 'duplicate_event').length !=
            counts['duplicates'] ||
        reviews != counts['review'] ||
        waiting != counts['pending'] ||
        steps.length - reviews - waiting != counts['blocked'] ||
        steps.length != (counts['admitted'] as int) * rule.steps.length ||
        rows.any(
          (r) =>
              DateTime.parse(str(r['at'])).isBefore(a) ||
              (DateTime.parse(str(r['at'])).isAfter(b) &&
                  !(r['kind'] == 'step' &&
                      [
                        'pending_clock',
                        'prior_step_blocked',
                      ].contains(r['outcome']))),
        )) {
      throw _bad;
    }
  }
  final String start, end, zone;
  final bool truncated;
  final int occurrences;
  final JsonMap counts;
  final List<JsonMap> rows;
}

class HttpAutomationDraftBackend
    implements AutomationDraftBackend, AutomationLabBackend {
  HttpAutomationDraftBackend(this.http);
  final HttpAutomationBackend http;
  Future<JsonMap> request(Session s, String b, String path, JsonMap raw) =>
      http.request(s, b, 'drafts/$path', raw);
  @override
  Future<RuleSnapshot> list(Session s, String b, int offset) async =>
      RuleSnapshot(await request(s, b, 'list', {'offset': offset}));
  @override
  Future<RuleDetail> detail(
    Session s,
    String b,
    String id,
    int? version,
  ) async {
    final r = RuleDetail(
      await request(s, b, 'detail', {'id': id, 'version': version}),
    );
    if (r.draft.id != id ||
        (version == null
            ? r.draft.version != r.latest
            : r.draft.version != version)) {
      throw _bad;
    }
    return r;
  }

  @override
  Future<RuleReceipt> save(Session s, String b, JsonMap body) async {
    final r = await request(s, b, 'save', body);
    if (r['execution_enabled'] != false) throw _bad;
    return RuleReceipt(object(r['receipt']));
  }

  @override
  Future<RuleReceipt?> receipt(Session s, String b, String operation) async {
    final r = await request(s, b, 'receipt', {'operation_id': operation});
    if (r['execution_enabled'] != false) throw _bad;
    final receipt = r['receipt'] == null
        ? null
        : RuleReceipt(object(r['receipt']));
    if (receipt != null && receipt.operation != operation) throw _bad;
    return receipt;
  }

  @override
  Future<RuleSimulation> simulate(
    Session s,
    String b,
    RuleDraft rule,
    String message,
    String status,
    String tag,
  ) async => RuleSimulation(
    await request(s, b, 'simulate', {
      'definition': rule.definition,
      'synthetic': true,
      'message': message,
      'lead_status': status,
      'tag': tag,
    }),
  );
  @override
  Future<RuleLabReport> laboratory(
    Session s,
    String b,
    RuleDraft rule,
    JsonMap inputs,
  ) async => RuleLabReport(
    await request(s, b, 'laboratory', {
      'id': rule.id,
      'version': rule.version,
      'synthetic': true,
      ...inputs,
    }),
    rule,
    inputs,
  );
}
