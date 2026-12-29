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

class HttpCampaignBackend implements CampaignBackend {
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
}
