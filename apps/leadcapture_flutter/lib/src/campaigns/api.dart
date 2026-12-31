import 'dart:convert';
import 'dart:math';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

const campaignChannels = {
  'whatsapp': 'WhatsApp',
  'instagram': 'Instagram',
  'email': 'E-mail',
  'push': 'Push',
};
const campaignTypes = {
  'whatsapp': ['text', 'image', 'video', 'buttons', 'list', 'poll'],
  'instagram': ['direct', 'image', 'video', 'post', 'story', 'reel'],
  'email': ['text', 'image', 'button', 'divider'],
  'push': ['text', 'image', 'deeplink'],
};
const campaignTypeLabels = {
  'text': 'Texto',
  'direct': 'Direct',
  'image': 'Imagem',
  'video': 'Vídeo',
  'buttons': 'Botões',
  'list': 'Lista',
  'poll': 'Enquete',
  'post': 'Post',
  'story': 'Story',
  'reel': 'Reel',
  'button': 'Botão',
  'divider': 'Divisor',
  'deeplink': 'Link interno',
};
const campaignStatuses = {
  'draft': 'Rascunho legado',
  'scheduled': 'Agendada',
  'running': 'Em execução',
  'paused': 'Pausada',
  'completed': 'Concluída',
  'cancelled': 'Cancelada',
  'unknown': 'Não confirmado',
};
const campaignCounters = {
  'target_count': 'Público registrado',
  'sent_count': 'Enviados',
  'delivered_count': 'Entrega legada*',
  'read_count': 'Lidos',
  'replied_count': 'Respostas',
  'failed_count': 'Falhas',
  'interested_count': 'Interessados',
  'neutral_count': 'Neutros',
  'negative_count': 'Negativos',
  'opted_out_count': 'Descadastros',
};
const _bad = ApiFailure('Resposta de campanhas não confirmada.');
bool _id(dynamic v) =>
    v is String && RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(v);
bool campaignId(dynamic v) =>
    v is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(v);
String newCampaignId() {
  final r = Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

int _number(dynamic n) {
  if (n is! int || n < 0) throw _bad;
  return n;
}

String _text(dynamic v, int max, {bool empty = true}) {
  if (v is! String || v.length > max || !empty && v.trim().isEmpty) throw _bad;
  return v;
}

class CampaignRecord {
  CampaignRecord(JsonMap j)
    : id = str(j['id']),
      title = _text(j['title'], 200),
      status = str(j['status']),
      usesAI = j['uses_ai'] == true,
      created = str(j['created_at']),
      scheduled = str(j['scheduled_at']),
      counters = {
        for (final k in campaignCounters.keys)
          k: object(j['counters'])[k] == null
              ? null
              : _number(object(j['counters'])[k]),
      } {
    if (!_id(id) ||
        !campaignStatuses.containsKey(status) ||
        j['uses_ai'] is! bool) {
      throw _bad;
    }
  }
  final String id, title, status, created, scheduled;
  final bool usesAI;
  final Map<String, int?> counters;
  double? rate(String numerator, String denominator) {
    // The legacy engine increments delivered_count when a send succeeds,
    // not on a verified provider delivery receipt. There is no provenance
    // in this history contract, regardless of channel or counter values.
    if (numerator == 'delivered_count' || denominator == 'delivered_count') {
      return null;
    }
    final n = counters[numerator], d = counters[denominator];
    return n == null || d == null || d == 0 || n > d ? null : n / d;
  }
}

class CampaignBlock {
  CampaignBlock({
    required this.id,
    required this.channel,
    required this.type,
    this.content = '',
    this.options = const [],
  });
  factory CampaignBlock.from(JsonMap j) {
    final c = CampaignBlock(
      id: str(j['id']),
      channel: str(j['channel']),
      type: str(j['actionType']),
      content: _text(j['content'], 1600),
      options: List<String>.from(object(j['config'])['options'] ?? []),
    );
    if (!campaignId(c.id) ||
        !c.supported ||
        j['useAi'] != false ||
        c.options.any((x) => x.length > 80)) {
      throw _bad;
    }
    return c;
  }
  final String id, channel, type, content;
  final List<String> options;
  bool get supported => campaignTypes[channel]?.contains(type) == true;
  bool get needsOptions => ['buttons', 'list', 'poll', 'button'].contains(type);
  bool get media => ['image', 'video', 'post', 'story', 'reel'].contains(type);
  int get optionMax => type == 'buttons'
      ? 3
      : type == 'button'
      ? 1
      : 10;
  int get optionMin => type == 'poll'
      ? 2
      : needsOptions
      ? 1
      : 0;
  bool get valid =>
      supported &&
      (type == 'divider' || content.trim().isNotEmpty) &&
      content.length <= 1600 &&
      options.length >= optionMin &&
      options.length <= (needsOptions ? optionMax : 0) &&
      options.toSet().length == options.length &&
      options.every((x) => x.trim().isNotEmpty && x.length <= 80);
  CampaignBlock copy({
    String? channel,
    String? type,
    String? content,
    List<String>? options,
  }) => CampaignBlock(
    id: id,
    channel: channel ?? this.channel,
    type: type ?? this.type,
    content: content ?? this.content,
    options: options ?? this.options,
  );
  JsonMap toJson() => {
    'id': id,
    'channel': channel,
    'actionType': type,
    'content': content.trim(),
    'config': {'options': options.map((x) => x.trim()).toList()},
  };
  String get preview => content
      .replaceAll('{{nome}}', 'Marina (exemplo)')
      .replaceAll('{{cidade}}', 'Fortaleza (exemplo)')
      .replaceAll('{{empresa}}', 'Loja exemplo')
      .replaceAll('{{marca}}', 'Marca exemplo');
}

class PlanSummary {
  PlanSummary(JsonMap j)
    : id = str(j['id']),
      title = _text(j['title'], 120),
      version = _number(j['version']),
      archived = j['archived'] == true,
      updated = str(j['updated_at']),
      blockCount = _number(j['block_count']) {
    if (!campaignId(id) ||
        version < 1 ||
        blockCount < 1 ||
        blockCount > 20 ||
        j['archived'] is! bool) {
      throw _bad;
    }
  }
  final String id, title, updated;
  final int version, blockCount;
  final bool archived;
}

const campaignSegments = {
  'opted_in_customers': 'Clientes com consentimento',
  'opted_in_leads': 'Leads com consentimento',
  'opted_in_subscribers': 'Inscritos com consentimento',
};
const campaignZones = {
  'America/Fortaleza': 'Fortaleza',
  'America/Sao_Paulo': 'Brasília',
  'America/Manaus': 'Manaus',
  'America/Rio_Branco': 'Rio Branco',
};

class CampaignStrategy {
  const CampaignStrategy({
    required this.segment,
    required this.date,
    required this.time,
    required this.timezone,
    required this.audienceCap,
    required this.dailyCap,
  });
  factory CampaignStrategy.from(JsonMap j) {
    if (j.length != 6 ||
        ![
          'segment',
          'date',
          'time',
          'timezone',
          'audience_cap',
          'daily_cap',
        ].every(j.containsKey)) {
      throw _bad;
    }
    final s = CampaignStrategy(
      segment: str(j['segment']),
      date: str(j['date']),
      time: str(j['time']),
      timezone: str(j['timezone']),
      audienceCap: _number(j['audience_cap']),
      dailyCap: _number(j['daily_cap']),
    );
    if (!s.valid) throw _bad;
    return s;
  }
  final String segment, date, time, timezone;
  final int audienceCap, dailyCap;
  bool get valid {
    final parsed = DateTime.tryParse(date);
    return campaignSegments.containsKey(segment) &&
        campaignZones.containsKey(timezone) &&
        RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) &&
        parsed != null &&
        parsed.toIso8601String().substring(0, 10) == date &&
        date.compareTo('2020-01-01') >= 0 &&
        date.compareTo('2100-12-31') <= 0 &&
        RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(time) &&
        audienceCap >= 1 &&
        audienceCap <= 10000 &&
        dailyCap >= 1 &&
        dailyCap <= audienceCap;
  }

  int get minimumDays => (audienceCap + dailyCap - 1) ~/ dailyCap;
  JsonMap toJson() => {
    'segment': segment,
    'date': date,
    'time': time,
    'timezone': timezone,
    'audience_cap': audienceCap,
    'daily_cap': dailyCap,
  };
}

class CampaignPlan {
  CampaignPlan({
    required this.id,
    required this.version,
    required this.title,
    required this.goal,
    required this.audience,
    required this.archived,
    required this.blocks,
    this.strategy,
  });
  factory CampaignPlan.from(JsonMap j) {
    final p = CampaignPlan(
      id: str(j['id']),
      version: _number(j['version']),
      title: _text(j['title'], 120),
      goal: _text(j['goal'], 800),
      audience: _text(j['audience_note'], 800),
      archived: j['archived'] == true,
      blocks: objects(j['blocks']).map(CampaignBlock.from).toList(),
      strategy: j['strategy'] == null
          ? null
          : CampaignStrategy.from(object(j['strategy'])),
    );
    if (!campaignId(p.id) ||
        p.version < 1 ||
        p.blocks.isEmpty ||
        p.blocks.length > 20 ||
        p.blocks.length != (j['blocks'] as List).length ||
        p.blocks.map((b) => b.id).toSet().length != p.blocks.length ||
        j['dispatch_enabled'] != false ||
        j['archived'] is! bool) {
      throw _bad;
    }
    return p;
  }
  factory CampaignPlan.empty() => CampaignPlan(
    id: newCampaignId(),
    version: 0,
    title: '',
    goal: '',
    audience: '',
    archived: false,
    blocks: [
      CampaignBlock(id: newCampaignId(), channel: 'whatsapp', type: 'text'),
    ],
  );
  final String id, title, goal, audience;
  final int version;
  final bool archived;
  final List<CampaignBlock> blocks;
  final CampaignStrategy? strategy;
  int get personTouchBlocks => blocks
      .where((b) => b.channel != 'instagram' || b.type == 'direct')
      .where((b) => b.type != 'divider')
      .length;
  int get socialBlocks => blocks
      .where((b) => b.channel == 'instagram' && b.type != 'direct')
      .length;
  CampaignPlan copy({
    String? title,
    String? goal,
    String? audience,
    bool? archived,
    List<CampaignBlock>? blocks,
    CampaignStrategy? strategy,
  }) => CampaignPlan(
    id: id,
    version: version,
    title: title ?? this.title,
    goal: goal ?? this.goal,
    audience: audience ?? this.audience,
    archived: archived ?? this.archived,
    blocks: blocks ?? this.blocks,
    strategy: strategy ?? this.strategy,
  );
  bool get valid =>
      title.trim().isNotEmpty &&
      title.length <= 120 &&
      goal.trim().isNotEmpty &&
      goal.length <= 800 &&
      audience.length <= 800 &&
      blocks.isNotEmpty &&
      blocks.length <= 20 &&
      blocks.every((b) => b.valid) &&
      (strategy?.valid ?? true);
  JsonMap body(String operation) => {
    'id': id,
    'operation_id': operation,
    'version': version,
    'title': title.trim(),
    'goal': goal.trim(),
    'audience_note': audience.trim(),
    'archived': archived,
    'confirm': true,
    if (strategy != null) 'strategy': strategy!.toJson(),
    'blocks': blocks.map((b) => b.toJson()).toList(),
  };
}

class CampaignSnapshot {
  CampaignSnapshot(JsonMap j)
    : history = objects(j['history']).map(CampaignRecord.new).toList(),
      plans = objects(j['plans']).map(PlanSummary.new).toList(),
      historyAvailable = j['history_available'] == true,
      plansAvailable = j['plans_available'] == true,
      enabled = j['mutation_enabled'] == true,
      historyMore = j['history_more'] == true,
      plansMore = j['plans_more'] == true {
    if (j['dispatch_enabled'] != false ||
        [
          'history_available',
          'plans_available',
          'mutation_enabled',
          'history_more',
          'plans_more',
        ].any((k) => j[k] is! bool) ||
        j['history'] is! List ||
        j['plans'] is! List ||
        history.length != (j['history'] as List).length ||
        plans.length != (j['plans'] as List).length ||
        history.length > 50 ||
        plans.length > 50 ||
        history.map((r) => r.id).toSet().length != history.length ||
        plans.map((r) => r.id).toSet().length != plans.length) {
      throw _bad;
    }
  }
  final List<CampaignRecord> history;
  final List<PlanSummary> plans;
  final bool historyAvailable, plansAvailable, enabled, historyMore, plansMore;
}

class CampaignDetail {
  CampaignDetail(JsonMap j)
    : record = CampaignRecord(j),
      template = _text(j['message_template'], 1600),
      blocks = objects(j['blocks']),
      omitted = _number(j['omitted']) {
    if (j['blocks'] is! List ||
        blocks.length > 20 ||
        blocks.length != (j['blocks'] as List).length ||
        blocks.any(
          (b) =>
              campaignTypes[b['channel']]?.contains(b['actionType']) != true ||
              b['content'] is! String ||
              b['configuration_available'] != false ||
              b['uses_ai'] is! bool,
        )) {
      throw _bad;
    }
  }
  final CampaignRecord record;
  final String template;
  final List<JsonMap> blocks;
  final int omitted;
}

class CampaignReceipt {
  CampaignReceipt(JsonMap j)
    : id = str(j['id']),
      operation = str(j['operation_id']),
      version = _number(j['version']) {
    if (!campaignId(id) || !campaignId(operation) || version < 1) throw _bad;
  }
  final String id, operation;
  final int version;
}

const audienceReasons = <String, String>{
  'opted_out': 'Descadastro LGPD',
  'blocked': 'Bloqueios de envio',
  'revoked': 'Consentimento retirado',
  'self': 'Próprio número da conta',
  'no_proof': 'Sem comprovante de opt-in',
};

class AudienceInstance {
  AudienceInstance(JsonMap j)
    : id = str(j['id']),
      name = _text(j['name'], 80),
      available = j['available'] == true,
      status = str(j['status']) {
    if (!_id(id) ||
        j['available'] is! bool ||
        !['connected', 'disconnected'].contains(status) ||
        (available && status != 'connected')) {
      throw _bad;
    }
  }
  final String id, name, status;
  final bool available;
}

class AudienceOptions {
  AudienceOptions(JsonMap j, CampaignPlan p)
    : state = str(j['state']),
      channels = objects(j['channels']),
      instances = objects(j['instances']).map(AudienceInstance.new).toList() {
    if (j['id'] != p.id ||
        j['version'] != p.version ||
        j['dispatch_enabled'] != false ||
        ![
          'ready',
          'pilot_disabled',
          'sources_unavailable',
          'unsupported_channels',
          'instance_limit',
        ].contains(state) ||
        j['channels'] is! List ||
        j['instances'] is! List ||
        channels.length != (j['channels'] as List).length ||
        instances.length != (j['instances'] as List).length ||
        instances.length > 100 ||
        instances.map((i) => i.id).toSet().length != instances.length ||
        channels.map((ch) => ch['channel']).toSet().length != channels.length ||
        channels
            .map((ch) => ch['channel'])
            .toSet()
            .difference(p.blocks.map((b) => b.channel).toSet())
            .isNotEmpty ||
        p.blocks
            .map((b) => b.channel)
            .toSet()
            .difference(channels.map((ch) => ch['channel']).toSet())
            .isNotEmpty ||
        channels.any(
          (ch) =>
              !campaignTypes.containsKey(ch['channel']) ||
              ch['available'] != (ch['channel'] == 'whatsapp'),
        ) ||
        (state != 'ready' && instances.isNotEmpty)) {
      throw _bad;
    }
  }
  final String state;
  final List<JsonMap> channels;
  final List<AudienceInstance> instances;
}

class AudiencePreview {
  AudiencePreview(JsonMap j, CampaignPlan p, String account)
    : counts = {
        for (final key in countKeys) key: _number(object(j['counts'])[key]),
      },
      planned = _number(j['planned']),
      aboveCap = _number(j['above_cap']),
      minimumDays = _number(j['minimum_days']),
      checkedAt = str(j['checked_at']) {
    final s = p.strategy;
    if (s == null ||
        j['id'] != p.id ||
        j['version'] != p.version ||
        j['segment'] != s.segment ||
        j['instance_id'] != account ||
        j['channel'] != 'whatsapp' ||
        j['dispatch_enabled'] != false ||
        j['daily_cap'] != s.dailyCap ||
        j['audience_cap'] != s.audienceCap ||
        counts.values.any((v) => v < 0 || v > 20000) ||
        counts['records'] !=
            counts['invalid_phone']! +
                counts['duplicates']! +
                counts['unique_phones']! ||
        counts['unique_phones'] !=
            counts['eligible']! +
                audienceReasons.keys.fold<int>(0, (a, k) => a + counts[k]!) ||
        planned !=
            (counts['eligible']! < s.audienceCap
                ? counts['eligible']!
                : s.audienceCap) ||
        aboveCap != counts['eligible']! - planned ||
        minimumDays != (planned + s.dailyCap - 1) ~/ s.dailyCap ||
        DateTime.tryParse(checkedAt) == null) {
      throw _bad;
    }
  }
  static const countKeys = [
    'records',
    'invalid_phone',
    'unique_phones',
    'duplicates',
    'eligible',
    'opted_out',
    'blocked',
    'revoked',
    'self',
    'no_proof',
  ];
  final Map<String, int> counts;
  final int planned, aboveCap, minimumDays;
  final String checkedAt;
}

const sandboxStates = {
  'paused': 'Pausada',
  'running': 'Ativa (manual)',
  'completed': 'Concluída',
  'stopped': 'Interrompida',
};
const sandboxTaskStates = {
  'queued': 'Na fila',
  'leased': 'Reservada',
  'uncertain': 'Em confirmação',
  'confirmed': 'Confirmada (QA)',
  'failed': 'Falha comprovada',
  'blocked': 'Sem consentimento',
  'cancelled': 'Cancelada',
};
const sandboxScenarios = {
  'normal': 'Aceite normal',
  'lost_ack': 'Perda de confirmação',
  'not_accepted': 'Falha sem aceite',
  'interrupted': 'Interrupção após reserva',
  'callback_only': 'Aguardar retorno de status',
};
bool _sandboxMode(JsonMap j) =>
    j['synthetic'] == true && j['dispatch_enabled'] == false;

class SandboxListing {
  SandboxListing(JsonMap j, CampaignPlan p)
    : available = j['available'] == true,
      enabled = j['enabled'] == true,
      integratedAvailable = j['integrated_available'] == true,
      runs = objects(j['runs']) {
    if (!_sandboxMode(j) ||
        j['available'] is! bool ||
        j['enabled'] is! bool ||
        j['runs'] is! List ||
        runs.length != (j['runs'] as List).length ||
        runs.length > 20 ||
        (!available && (enabled || runs.isNotEmpty)) ||
        (integratedAvailable && !enabled) ||
        runs.map((x) => x['id']).toSet().length != runs.length ||
        runs.any(
          (x) =>
              !campaignId(str(x['id'])) ||
              x['plan_id'] != p.id ||
              _number(x['plan_version']) < 1 ||
              _number(x['plan_version']) > p.version ||
              !sandboxStates.containsKey(x['state']),
        )) {
      throw _bad;
    }
  }
  final bool available, enabled, integratedAvailable;
  final List<JsonMap> runs;
}

class SandboxRun {
  SandboxRun(JsonMap j, String planId, {String? runId})
    : data = object(j['run']) {
    if (!_sandboxMode(j) ||
        id.isEmpty ||
        !campaignId(id) ||
        data['plan_id'] != planId ||
        (runId != null && id != runId) ||
        version < 1 ||
        revision < 1 ||
        data['account'] != 'sandbox-whatsapp' ||
        !sandboxStates.containsKey(state) ||
        data['source_current'] is! bool ||
        data['mutation_enabled'] is! bool ||
        (data.containsKey('status_enabled') &&
            data['status_enabled'] is! bool) ||
        data['actors'] is! List ||
        data['tasks'] is! List ||
        data['events'] is! List ||
        actors.length != (data['actors'] as List).length ||
        tasks.length != (data['tasks'] as List).length ||
        events.length != (data['events'] as List).length ||
        actorCount < 1 ||
        actorCount > 3 ||
        blockCount < 1 ||
        blockCount > 20 ||
        _number(data['omitted_count']) > 19 ||
        actors.length != actorCount ||
        tasks.length != actorCount * blockCount ||
        events.length > tasks.length * 3 ||
        actors.any((a) => a['consent'] is! bool) ||
        actors.map((a) => _number(a['actor'])).toSet().length != actorCount ||
        actors.any(
          (a) => _number(a['actor']) < 1 || _number(a['actor']) > actorCount,
        ) ||
        tasks.map((t) => _number(t['seq'])).toSet().length != tasks.length ||
        tasks.any(
          (t) =>
              !sandboxTaskStates.containsKey(t['state']) ||
              !campaignTypes['whatsapp']!.contains(t['block_type']) ||
              _number(t['seq']) < 1 ||
              _number(t['seq']) > tasks.length ||
              _number(t['actor']) < 1 ||
              _number(t['actor']) > actorCount ||
              _number(t['block_order']) < 1 ||
              _number(t['block_order']) > 20 ||
              _number(t['attempts']) > 3 ||
              t.containsKey('lease_token'),
        ) ||
        events.any(
          (e) =>
              !['accepted', 'not_accepted'].contains(e['outcome']) ||
              !RegExp(
                r'^fake-[a-f0-9]{20}$',
              ).hasMatch(str(e['fake_receipt'])) ||
              _number(e['seq']) < 1 ||
              _number(e['seq']) > tasks.length ||
              _number(e['attempt']) < 1 ||
              _number(e['attempt']) > 3,
        )) {
      throw _bad;
    }
    if ((data.containsKey('integrated') && data['integrated'] is! bool) ||
        (!integrated && data['gates'] != null)) {
      throw _bad;
    }
    if (integrated) {
      final g = gates;
      final decisions = gateDecisions;
      if (g['active'] is! bool ||
          g['channel'] is! bool ||
          g['review'] is! bool ||
          (g['review'] == true && g['channel'] != true) ||
          (g['active'] == true &&
              g['reason'] !=
                  (!current
                      ? 'source_changed'
                      : g['channel'] != true
                      ? 'channel_blocked'
                      : g['review'] != true
                      ? 'review_required'
                      : null)) ||
          (g['active'] != true && g['reason'] != 'gate_unavailable') ||
          g['decisions'] is! List ||
          (g['active'] == true &&
              (decisions.length != actorCount ||
                  decisions.map((d) => d['actor']).toSet().length !=
                      actorCount ||
                  decisions.any(
                    (d) =>
                        ![
                          'pending',
                          'granted',
                          'withdrawn',
                        ].contains(d['decision']) ||
                        !actors.any(
                          (a) =>
                              a['actor'] == d['actor'] &&
                              a['consent'] == (d['decision'] == 'granted'),
                        ),
                  ))) ||
          (g['active'] != true &&
              (decisions.isNotEmpty ||
                  g['channel'] == true ||
                  g['review'] == true)) ||
          ![
            null,
            'source_changed',
            'channel_blocked',
            'review_required',
            'gate_unavailable',
          ].contains(g['reason'])) {
        throw _bad;
      }
    }
    if (tasks.asMap().entries.any((e) => e.value['seq'] != e.key + 1) ||
        tasks
                .where(
                  (t) => ['leased', 'uncertain', 'failed'].contains(t['state']),
                )
                .length >
            1 ||
        events.map((e) => "${e['seq']}:${e['attempt']}").toSet().length !=
            events.length ||
        events
                .where((e) => e['outcome'] == 'accepted')
                .map((e) => e['seq'])
                .toSet()
                .length !=
            events.where((e) => e['outcome'] == 'accepted').length ||
        events.any(
          (e) =>
              _number(e['attempt']) >
              _number(tasks[_number(e['seq']) - 1]['attempts']),
        ) ||
        tasks.any(
          (t) =>
              t['state'] == 'confirmed' &&
              !events.any(
                (e) => e['seq'] == t['seq'] && e['outcome'] == 'accepted',
              ),
        ) ||
        tasks.any(
          (t) =>
              t['state'] == 'failed' &&
              !events.any(
                (e) =>
                    e['seq'] == t['seq'] &&
                    e['attempt'] == t['attempts'] &&
                    e['outcome'] == 'not_accepted',
              ),
        ) ||
        (state == 'completed' &&
            tasks.any(
              (t) =>
                  !['confirmed', 'blocked', 'cancelled'].contains(t['state']),
            )) ||
        (state == 'stopped' &&
            tasks.any((t) => ['queued', 'failed'].contains(t['state'])))) {
      throw _bad;
    }
  }
  final JsonMap data;
  String get id => str(data['id']);
  String get state => str(data['state']);
  String get title => str(data['title']);
  int get version => _number(data['plan_version']);
  int get revision => _number(data['revision']);
  int get actorCount => _number(data['actor_count']);
  int get blockCount => _number(data['block_count']);
  int get omitted => _number(data['omitted_count']);
  bool get current => data['source_current'] == true;
  bool get enabled => data['mutation_enabled'] == true;
  bool get statusEnabled => data['status_enabled'] == true;
  bool get integrated => data['integrated'] == true;
  JsonMap get gates => object(data['gates']);
  List<JsonMap> get gateDecisions => objects(gates['decisions']);
  bool get gateReady =>
      !integrated ||
      gates['active'] == true &&
          gates['channel'] == true &&
          gates['review'] == true &&
          gates['reason'] == null;
  bool get nextConsent {
    if (!integrated) return true;
    final actor = (pending?['state'] == 'failed'
        ? pending
        : tasks.where((t) => t['state'] == 'queued').firstOrNull)?['actor'];
    return actor == null ||
        gateDecisions.any(
          (d) => d['actor'] == actor && d['decision'] == 'granted',
        );
  }

  List<JsonMap> get actors => objects(data['actors']);
  List<JsonMap> get tasks => objects(data['tasks']);
  List<JsonMap> get events => objects(data['events']);
  JsonMap? get pending => tasks
      .where((t) => ['leased', 'uncertain', 'failed'].contains(t['state']))
      .firstOrNull;
  int count(String state) => tasks.where((t) => t['state'] == state).length;
  bool get terminal => ['completed', 'stopped'].contains(state);
}

const qaDeliveryStatuses = {
  'uncertain': 'Em confirmação',
  'accepted': 'Aceite QA',
  'sent': 'Enviado (evento)',
  'delivered': 'Entregue QA',
  'read': 'Lido QA',
  'failed': 'Falha pós-aceite',
  'conflict': 'Conflito de evidência',
};
const qaCallbackTypes = {
  'sent': 'Enviado',
  'delivered': 'Entregue',
  'read': 'Lido',
  'failed': 'Falha de entrega',
};
const qaCallbackScenarios = {
  'valid': 'Retorno válido',
  'silence': 'Nenhum retorno',
  'wrong_sender': 'Remetente incorreto',
  'wrong_account': 'Outra conta',
  'wrong_actor': 'Ator incorreto',
  'wrong_message': 'Mensagem divergente',
  'wrong_correlation': 'Correlação divergente',
  'bad_signature': 'Assinatura inválida',
};
const qaCallbackOutcomes = {
  'matched': 'Evidência correlacionada',
  'duplicate_event': 'Retorno duplicado ignorado',
  'no_event': 'Sem retorno · incerteza mantida',
  'scope_mismatch': 'Negócio, conta ou remetente divergente',
  'actor_mismatch': 'Ator divergente',
  'message_mismatch': 'Identificador de mensagem divergente',
  'correlation_mismatch': 'Correlação divergente',
  'signature_invalid': 'Assinatura inválida',
};
const qaStatusCountKeys = [
  'attempts',
  'accepted',
  'uncertain',
  'sent',
  'delivered',
  'read',
  'failed',
  'conflict',
  'quarantined',
  'duplicates',
];
bool _qaDate(dynamic x) => x is String && DateTime.tryParse(x) != null;
bool _qaRef(dynamic x, String prefix) =>
    x is String && RegExp('^$prefix[a-f0-9]{32}\$').hasMatch(x);

class SandboxStatusReport {
  SandboxStatusReport(JsonMap j, SandboxRun run) : data = j {
    if (!_sandboxMode(j) ||
        j['run_id'] != run.id ||
        j['plan_id'] != run.data['plan_id'] ||
        j['plan_version'] != run.version ||
        j['revision'] is! int ||
        revision < run.revision ||
        j['available'] is! bool ||
        j['enabled'] is! bool ||
        j['source_current'] is! bool ||
        !sandboxStates.containsKey(j['queue_state']) ||
        (!available && enabled) ||
        j['attempts'] is! List ||
        j['events'] is! List ||
        attempts.length != (j['attempts'] as List).length ||
        events.length != (j['events'] as List).length ||
        attempts.length > 60 ||
        events.length > 300 ||
        (!available && (attempts.isNotEmpty || events.isNotEmpty)) ||
        counts.length != qaStatusCountKeys.length ||
        !qaStatusCountKeys.every(
          (k) => counts[k] is int && (counts[k] as int) >= 0,
        ) ||
        attempts.any(
          (a) =>
              a['seq'] is! int ||
              (a['seq'] as int) < 1 ||
              (a['seq'] as int) > run.tasks.length ||
              a['attempt'] is! int ||
              (a['attempt'] as int) < 1 ||
              (a['attempt'] as int) > 3 ||
              a['actor'] is! int ||
              (a['actor'] as int) < 1 ||
              (a['actor'] as int) > run.actorCount ||
              a['actor'] != run.tasks[(a['seq'] as int) - 1]['actor'] ||
              !_qaRef(a['correlation'], 'qa-') ||
              !_qaRef(a['message_id'], 'qa-msg-') ||
              !_qaDate(a['created_at']) ||
              a.containsKey('qa_key') ||
              !qaDeliveryStatuses.containsKey(a['status']) ||
              !sandboxTaskStates.containsKey(a['task_state']) ||
              [
                'accepted',
                'consent',
                'conflict',
                'delivery_implied',
                'delivered',
                'read',
                'failed',
              ].any((k) => a[k] is! bool) ||
              [
                'sent_at',
                'delivered_at',
                'read_at',
                'failed_at',
              ].any((k) => a[k] != null && !_qaDate(a[k])),
        ) ||
        attempts.map((a) => "${a['seq']}:${a['attempt']}").toSet().length !=
            attempts.length ||
        events.any(
          (e) =>
              !qaCallbackTypes.containsKey(e['status']) ||
              !qaCallbackScenarios.containsKey(e['scenario']) ||
              !qaCallbackOutcomes.containsKey(e['outcome']) ||
              e['run_revision'] is! int ||
              (e['run_revision'] as int) > revision ||
              (e['run_revision'] as int) < 2 ||
              !_qaDate(e['received_at']) ||
              (e['outcome'] == 'no_event'
                  ? (e['event_id'] != null || e['occurred_at'] != null)
                  : (!_qaRef(e['event_id'], 'qa-evt-') ||
                        !_qaDate(e['occurred_at']))) ||
              !attempts.any(
                (a) => a['seq'] == e['seq'] && a['attempt'] == e['attempt'],
              ),
        ) ||
        events.map((e) => e['run_revision']).toSet().length != events.length) {
      throw _bad;
    }
    final matched = events.where((e) => e['outcome'] == 'matched').toList();
    if (matched.map((e) => e['event_id']).toSet().length != matched.length) {
      throw _bad;
    }
    for (final a in attempts) {
      String? when(String type) {
        final times =
            matched
                .where(
                  (e) =>
                      e['seq'] == a['seq'] &&
                      e['attempt'] == a['attempt'] &&
                      e['status'] == type,
                )
                .map((e) => str(e['occurred_at']))
                .toList()
              ..sort();
        return times.firstOrNull;
      }

      final sent = when('sent'),
          delivered = when('delivered'),
          read = when('read'),
          failed = when('failed');
      final conflict = failed != null && (delivered != null || read != null);
      final state = conflict
          ? 'conflict'
          : read != null
          ? 'read'
          : delivered != null
          ? 'delivered'
          : failed != null
          ? 'failed'
          : sent != null
          ? 'sent'
          : a['accepted'] == true
          ? 'accepted'
          : 'uncertain';
      bool equalDate(dynamic x, String? y) =>
          x == null && y == null ||
          x is String && y != null && DateTime.parse(x) == DateTime.parse(y);
      if (!equalDate(a['sent_at'], sent) ||
          !equalDate(a['delivered_at'], delivered) ||
          !equalDate(a['read_at'], read) ||
          !equalDate(a['failed_at'], failed) ||
          a['status'] != state ||
          a['conflict'] != conflict ||
          a['delivered'] !=
              (!conflict && (delivered != null || read != null)) ||
          a['read'] != (!conflict && read != null) ||
          a['failed'] != (!conflict && failed != null) ||
          a['delivery_implied'] !=
              (!conflict && read != null && delivered == null) ||
          ((sent != null ||
                  delivered != null ||
                  read != null ||
                  failed != null) &&
              a['accepted'] != true)) {
        throw _bad;
      }
    }
    final expected = {
      'attempts': attempts.length,
      'accepted': attempts.where((a) => a['accepted'] == true).length,
      'uncertain': attempts.where((a) => a['status'] == 'uncertain').length,
      'sent': attempts
          .where((a) => a['sent_at'] != null && a['conflict'] == false)
          .length,
      'delivered': attempts.where((a) => a['delivered'] == true).length,
      'read': attempts.where((a) => a['read'] == true).length,
      'failed': attempts.where((a) => a['failed'] == true).length,
      'conflict': attempts.where((a) => a['conflict'] == true).length,
      'quarantined': events
          .where(
            (e) => ![
              'matched',
              'duplicate_event',
              'no_event',
            ].contains(e['outcome']),
          )
          .length,
      'duplicates': events
          .where((e) => e['outcome'] == 'duplicate_event')
          .length,
    };
    if (expected.entries.any((e) => counts[e.key] != e.value)) throw _bad;
  }
  final JsonMap data;
  int get revision => data['revision'] is int ? data['revision'] as int : 0;
  bool get available => data['available'] == true;
  bool get enabled => data['enabled'] == true;
  List<JsonMap> get attempts => objects(data['attempts']);
  List<JsonMap> get events => objects(data['events']);
  JsonMap get counts => object(data['counts']);
}

abstract interface class SandboxIntegratedBackend {
  Future<SandboxRun> sandboxCreateIntegrated(
    Session s,
    String brand,
    CampaignPlan p,
  );
}

abstract interface class SandboxStatusBackend {
  Future<SandboxStatusReport> sandboxStatus(
    Session s,
    String brand,
    SandboxRun run,
  );
  Future<SandboxStatusReport> sandboxStatusCommand(
    Session s,
    String brand,
    SandboxRun run,
    JsonMap command,
  );
}

const consentLabActions = {
  'authorize': 'Autorizar canal QA',
  'first_accept': 'Registrar aceite inicial QA',
  'confirm': 'Confirmar desafio QA',
  'replay': 'Repetir confirmação',
  'advance': 'Avançar 10 min',
  'withdraw': 'Retirar consentimento QA',
  'rotate_alias': 'Trocar identidade QA',
  'revoke_channel': 'Revogar canal QA',
};
const consentLabScenarios = {
  'valid': 'Resposta válida',
  'wrong_account': 'Outro remetente',
  'wrong_actor': 'Identidade incorreta',
  'wrong_notice': 'Aviso divergente',
  'wrong_token': 'Desafio incorreto',
  'bad_signature': 'Assinatura inválida',
};
const consentLabOutcomes = {
  'state_blocked': 'Estado não permite a operação',
  'channel_verified': 'Canal QA verificado',
  'challenge_issued': 'Primeiro aceite e desafio emitido',
  'proof_verified': 'Segundo aceite validado',
  'channel_unverified': 'Canal sem autorização',
  'suppressed': 'Descadastro impede confirmação',
  'challenge_expired': 'Desafio expirado',
  'actor_mismatch': 'Identidade divergente',
  'challenge_mismatch': 'Desafio divergente',
  'signature_invalid': 'Assinatura inválida',
  'channel_mismatch': 'Remetente ou negócio divergente',
  'notice_mismatch': 'Aviso ou finalidade divergente',
  'event_mismatch': 'Evento incompatível',
  'duplicate_event': 'Evento repetido ignorado',
  'clock_advanced': 'Relógio de teste avançado',
  'suppression_recorded': 'Descadastro registrado',
  'suppression_preserved': 'Bloqueio preservado na nova identidade',
  'identity_recheck': 'Nova identidade exige novo aceite',
  'channel_revoked': 'Autorização do canal retirada',
};
const consentLabStatuses = {
  'absent': 'Sem aceite',
  'pending': 'Aguardando segundo aceite',
  'verified': 'Duplo aceite QA',
  'expired': 'Desafio expirado',
  'withdrawn': 'Consentimento retirado',
  'identity_changed': 'Identidade a reconfirmar',
};
bool _labEnvelope(JsonMap j) =>
    j['synthetic'] == true && j['dispatch_enabled'] == false;

class ConsentLabListing {
  ConsentLabListing(JsonMap j, CampaignPlan p)
    : available = j['available'] == true,
      enabled = j['enabled'] == true,
      runs = objects(j['runs']) {
    if (!_labEnvelope(j) ||
        j['plan_id'] != p.id ||
        j['version'] != p.version ||
        j['available'] is! bool ||
        j['enabled'] is! bool ||
        j['runs'] is! List ||
        runs.length != (j['runs'] as List).length ||
        runs.length > 20 ||
        (!available && (enabled || runs.isNotEmpty)) ||
        runs.any(
          (r) =>
              !campaignId(r['id']) ||
              r['revision'] is! int ||
              (r['revision'] as int) < 1 ||
              DateTime.tryParse(str(r['created_at'])) == null,
        ) ||
        runs.map((r) => r['id']).toSet().length != runs.length) {
      throw _bad;
    }
  }
  final bool available, enabled;
  final List<JsonMap> runs;
}

class ConsentLabRun {
  ConsentLabRun(JsonMap j, CampaignPlan p, String expectedId)
    : data = object(j['run']) {
    if (!_labEnvelope(j) ||
        !campaignId(expectedId) ||
        data['id'] != expectedId ||
        data['plan_id'] != p.id ||
        data['plan_version'] != p.version ||
        data['revision'] is! int ||
        revision < 1 ||
        revision > 101 ||
        data['source_current'] is! bool ||
        data['mutation_enabled'] is! bool ||
        data['would_eligible'] is! bool ||
        data['suppressed'] is! bool ||
        !['unverified', 'authorized', 'revoked'].contains(channel) ||
        !consentLabStatuses.containsKey(consent) ||
        data['account'] != 'QA-CONTA' ||
        data['sender'] != 'QA-REMETENTE' ||
        data['portfolio'] != 'QA-NEGOCIO' ||
        data['actor'] != 'QA-1' ||
        !RegExp(r'^QA\.BSUID-[0-9]{1,3}$').hasMatch(alias) ||
        data['notice'] != 'qa-marketing-v1' ||
        data['purpose'] != 'marketing' ||
        str(data['notice_text']).isEmpty ||
        str(data['notice_text']).length > 400 ||
        data['clock'] is! int ||
        clock < 0 ||
        clock > 60100 ||
        (data['challenge_expires_at'] != null &&
            data['challenge_expires_at'] is! int) ||
        (data['proof_ref'] != null &&
            !RegExp(r'^[a-f0-9]{24}$').hasMatch(str(data['proof_ref']))) ||
        (eligible !=
            (sourceCurrent &&
                channel == 'authorized' &&
                consent == 'verified' &&
                !suppressed &&
                data['proof_alias'] == alias &&
                data['proof_ref'] != null)) ||
        (suppressed && consent != 'withdrawn') ||
        (data['mutation_enabled'] == true && !sourceCurrent) ||
        data['events'] is! List ||
        events.length != (data['events'] as List).length ||
        events.length != revision - 1 ||
        events.asMap().entries.any(
          (e) =>
              e.value['revision'] != e.key + 2 ||
              !consentLabActions.containsKey(e.value['action']) ||
              !consentLabOutcomes.containsKey(e.value['outcome']) ||
              !RegExp(r'^[a-f0-9]{24}$').hasMatch(str(e.value['event_ref'])) ||
              e.value['clock_seconds'] is! int ||
              (e.value['clock_seconds'] as int) < 0 ||
              (e.value['clock_seconds'] as int) > clock,
        )) {
      throw _bad;
    }
  }
  final JsonMap data;
  String get id => str(data['id']);
  String get channel => str(data['channel']);
  String get consent => str(data['consent']);
  String get alias => str(data['alias']);
  int get revision => data['revision'] is int ? data['revision'] as int : 0;
  int get clock => data['clock'] is int ? data['clock'] as int : -1;
  bool get sourceCurrent => data['source_current'] == true;
  bool get enabled => data['mutation_enabled'] == true;
  bool get eligible => data['would_eligible'] == true;
  bool get suppressed => data['suppressed'] == true;
  List<JsonMap> get events => objects(data['events']);
}

abstract interface class ConsentLabBackend {
  Future<ConsentLabListing> consentLabList(
    Session s,
    String brand,
    CampaignPlan p,
  );
  Future<ConsentLabRun> consentLabDetail(
    Session s,
    String brand,
    CampaignPlan p,
    String id,
  );
  Future<ConsentLabRun> consentLabCreate(
    Session s,
    String brand,
    CampaignPlan p,
    String id,
  );
  Future<ConsentLabRun> consentLabCommand(
    Session s,
    String brand,
    CampaignPlan p,
    JsonMap command,
  );
}

abstract interface class CampaignBackend {
  Future<CampaignSnapshot> list(
    Session s,
    String brand, {
    int historyOffset = 0,
    int planOffset = 0,
  });
  Future<CampaignDetail> detail(Session s, String brand, String id);
  Future<CampaignPlan> plan(Session s, String brand, String id);
  Future<CampaignReceipt> save(Session s, String brand, JsonMap body);
  Future<CampaignReceipt?> receipt(Session s, String brand, String operation);
  Future<SandboxListing> sandboxList(Session s, String brand, CampaignPlan p);
  Future<SandboxRun> sandboxDetail(
    Session s,
    String brand,
    CampaignPlan p,
    String id,
  );
  Future<SandboxRun> sandboxCreate(Session s, String brand, CampaignPlan p);
  Future<SandboxRun> sandboxCommand(
    Session s,
    String brand,
    CampaignPlan p,
    JsonMap command,
  );
  Future<AudienceOptions> audienceOptions(
    Session s,
    String brand,
    CampaignPlan p,
  );
  Future<AudiencePreview> audiencePreview(
    Session s,
    String brand,
    CampaignPlan p,
    String instance,
  );
}

class HttpCampaignBackend
    implements
        CampaignBackend,
        ConsentLabBackend,
        SandboxStatusBackend,
        SandboxIntegratedBackend {
  HttpCampaignBackend({http.Client? client, String origin = apiOrigin})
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
          http.Request('POST', origin.resolve('/api/campaigns-native/$path'))
            ..followRedirects = false
            ..headers.addAll({
              'Authorization': 'Bearer ${s.token}',
              'x-brand-id': b,
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              'Cache-Control': 'no-store',
            })
            ..body = jsonEncode(body);
      final response = await http.Response.fromStream(
        await client.send(req).timeout(const Duration(seconds: 18)),
      ).timeout(const Duration(seconds: 12));
      if (response.bodyBytes.length > 500000) throw _bad;
      final data = object(jsonDecode(utf8.decode(response.bodyBytes)));
      if (response.statusCode != 200 ||
          data['success'] != true ||
          data['brand_id'] != b) {
        throw ApiFailure(switch (data['error']) {
          'revision_conflict' =>
            'O planejamento mudou. Abra a versão atual antes de editar.',
          'pilot_disabled' => 'Edição ainda não habilitada.',
          'plan_limit' => 'Limite de 200 planejamentos por organização.',
          'invalid_options' => 'Confira as opções dos blocos.',
          'invalid_strategy' =>
            'Confira público, agenda e limites do planejamento.',
          'invalid_text' => 'Confira os campos obrigatórios.',
          'consent_lab_disabled' =>
            'Laboratório de consentimento ainda não habilitado.',
          'consent_lab_plan_required' =>
            'Salve a versão atual com um bloco WhatsApp.',
          'consent_lab_limit' => 'Limite de ensaios ou eventos atingido.',
          'sandbox_gate_unavailable' =>
            'Proteções integradas indisponíveis. Nenhuma nova tentativa liberada.',
          'sandbox_gate_channel' => 'Canal QA não autorizado.',
          'sandbox_gate_review' => 'A revisão exata precisa ser aprovada.',
          'qa_quota_exhausted' =>
            'Orçamento QA compartilhado esgotado. Nenhuma tentativa.',
          'qa_quota_unavailable' =>
            'Reserva compartilhada indisponível. Nenhuma nova tentativa.',
          'sandbox_gate_consent' => 'A próxima etapa não tem consentimento QA.',
          'sandbox_gate_state' =>
            'A proteção mudou. Atualize a fila antes de continuar.',
          'sandbox_status_disabled' =>
            'Recebimento de status QA não habilitado.',
          'sandbox_status_attempt_required' =>
            'Nenhuma tentativa correlacionável nesta etapa.',
          'sandbox_status_inconsistent' =>
            'Recibos inconsistentes. Nenhuma nova ação liberada.',
          'sandbox_disabled' =>
            'Laboratório não habilitado para esta organização.',
          'sandbox_pending_confirmation' =>
            'Há uma etapa pendente ou a fila não está ativa. Confira o estado antes de avançar.',
          'sandbox_lease_active' =>
            'A reserva ainda está vigente. Atualize o estado após o prazo.',
          'sandbox_state_conflict' =>
            'A fila mudou de estado. Atualize antes de continuar.',
          'sandbox_channel_unavailable' =>
            'O planejamento não possui bloco WhatsApp para simulação.',
          'sandbox_plan_required' =>
            'Salve um planejamento ativo com alcance definido.',
          'sandbox_limit' => 'Limite de filas de laboratório atingido.',

          'audience_sources_unavailable' =>
            'Fontes de elegibilidade indisponíveis. Nenhuma lista liberada.',
          'audience_scan_limit' =>
            'Segmento excede o limite de conferência. Nenhuma contagem parcial foi liberada.',
          'instance_unavailable' =>
            'A conta não está disponível. Reabra a revisão.',
          'audience_plan_required' =>
            'Salve um planejamento ativo com alcance definido.',
          _ =>
            response.statusCode == 401
                ? 'Sua sessão expirou.'
                : 'Não foi possível confirmar a operação.',
        }, status: response.statusCode);
      }
      return data;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure(
        'Conexão interrompida. Confira o estado antes de continuar.',
      );
    }
  }

  @override
  Future<SandboxStatusReport> sandboxStatus(
    Session s,
    String b,
    SandboxRun run,
  ) async => SandboxStatusReport(
    await request(s, b, 'sandbox-status', {'run_id': run.id}),
    run,
  );
  @override
  Future<SandboxStatusReport> sandboxStatusCommand(
    Session s,
    String b,
    SandboxRun run,
    JsonMap command,
  ) async => SandboxStatusReport(
    await request(s, b, 'sandbox-status-command', command),
    run,
  );
  @override
  Future<ConsentLabListing> consentLabList(
    Session s,
    String b,
    CampaignPlan p,
  ) async => ConsentLabListing(
    await request(s, b, 'consent-lab-list', {
      'plan_id': p.id,
      'version': p.version,
    }),
    p,
  );
  @override
  Future<ConsentLabRun> consentLabDetail(
    Session s,
    String b,
    CampaignPlan p,
    String id,
  ) async => ConsentLabRun(
    await request(s, b, 'consent-lab-detail', {'run_id': id}),
    p,
    id,
  );
  @override
  Future<ConsentLabRun> consentLabCreate(
    Session s,
    String b,
    CampaignPlan p,
    String id,
  ) async => ConsentLabRun(
    await request(s, b, 'consent-lab-create', {
      'id': id,
      'plan_id': p.id,
      'version': p.version,
      'synthetic': true,
      'confirm': true,
    }),
    p,
    id,
  );
  @override
  Future<ConsentLabRun> consentLabCommand(
    Session s,
    String b,
    CampaignPlan p,
    JsonMap command,
  ) async => ConsentLabRun(
    await request(s, b, 'consent-lab-command', command),
    p,
    str(command['run_id']),
  );
  @override
  Future<CampaignSnapshot> list(
    Session s,
    String b, {
    int historyOffset = 0,
    int planOffset = 0,
  }) async => CampaignSnapshot(
    await request(s, b, 'list', {
      'history_offset': historyOffset,
      'plan_offset': planOffset,
    }),
  );
  @override
  Future<CampaignDetail> detail(Session s, String b, String id) async {
    final out = CampaignDetail(
      object((await request(s, b, 'detail', {'id': id}))['campaign']),
    );
    if (out.record.id != id) throw _bad;
    return out;
  }

  @override
  Future<CampaignPlan> plan(Session s, String b, String id) async {
    final out = CampaignPlan.from(
      object((await request(s, b, 'plan', {'id': id}))['plan']),
    );
    if (out.id != id) throw _bad;
    return out;
  }

  @override
  Future<CampaignReceipt> save(Session s, String b, JsonMap body) async {
    final out = CampaignReceipt(
      object((await request(s, b, 'save', body))['receipt']),
    );
    if (out.id != body['id'] ||
        out.operation != body['operation_id'] ||
        out.version != (body['version'] as int) + 1) {
      throw _bad;
    }
    return out;
  }

  @override
  Future<CampaignReceipt?> receipt(
    Session s,
    String b,
    String operation,
  ) async {
    final result = (await request(s, b, 'receipt', {
      'operation_id': operation,
    }))['receipt'];
    if (result == null) return null;
    final out = CampaignReceipt(object(result));
    if (out.operation != operation) throw _bad;
    return out;
  }

  @override
  Future<AudienceOptions> audienceOptions(
    Session s,
    String brand,
    CampaignPlan p,
  ) async => AudienceOptions(
    await request(s, brand, 'audience-options', {
      'id': p.id,
      'version': p.version,
    }),
    p,
  );
  @override
  Future<AudiencePreview> audiencePreview(
    Session s,
    String brand,
    CampaignPlan p,
    String instance,
  ) async => AudiencePreview(
    await request(s, brand, 'audience-preview', {
      'id': p.id,
      'version': p.version,
      'instance_id': instance,
    }),
    p,
    instance,
  );
  @override
  Future<SandboxListing> sandboxList(
    Session s,
    String brand,
    CampaignPlan p,
  ) async => SandboxListing(
    await request(s, brand, 'sandbox-list', {
      'plan_id': p.id,
      'version': p.version,
    }),
    p,
  );
  @override
  Future<SandboxRun> sandboxDetail(
    Session s,
    String brand,
    CampaignPlan p,
    String id,
  ) async => SandboxRun(
    await request(s, brand, 'sandbox-detail', {'run_id': id}),
    p.id,
    runId: id,
  );
  @override
  Future<SandboxRun> sandboxCreate(
    Session s,
    String brand,
    CampaignPlan p,
  ) async {
    final r = SandboxRun(
      await request(s, brand, 'sandbox-create', {
        'plan_id': p.id,
        'version': p.version,
        'synthetic': true,
        'confirm': true,
      }),
      p.id,
    );
    if (r.version != p.version) throw _bad;
    return r;
  }

  @override
  Future<SandboxRun> sandboxCreateIntegrated(
    Session s,
    String brand,
    CampaignPlan p,
  ) async {
    final r = SandboxRun(
      await request(s, brand, 'sandbox-create', {
        'plan_id': p.id,
        'version': p.version,
        'synthetic': true,
        'confirm': true,
        'integrated': true,
      }),
      p.id,
    );
    if (r.version != p.version || !r.integrated) throw _bad;
    return r;
  }

  @override
  Future<SandboxRun> sandboxCommand(
    Session s,
    String brand,
    CampaignPlan p,
    JsonMap command,
  ) async => SandboxRun(
    await request(s, brand, 'sandbox-command', command),
    p.id,
    runId: str(command['run_id']),
  );
}
