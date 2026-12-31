import 'dart:convert';
import 'dart:math';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

const _bad = ApiFailure('Resposta de fluxos não confirmada.');
const flowTypes = {
  'trigger': [
    'message_received',
    'new_lead',
    'lead_status_change',
    'order_created',
  ],
  'action': [
    'send_message',
    'product_offer',
    'ai_message',
    'send_image',
    'change_status',
    'add_tag',
    'update_score',
    'send_notification',
    'webhook',
    'handoff_agent',
  ],
  'condition': [
    'score_check',
    'tag_check',
    'status_check',
    'value_check',
    'city_check',
    'payment_check',
  ],
  'delay': ['wait_minutes'],
  'wait': ['wait_reply'],
  'collect': [
    'collect_confirm',
    'collect_text',
    'collect_name',
    'collect_email',
    'collect_phone',
  ],
  'end': ['completed', 'cancelled', 'handoff'],
};
const flowTypeLabels = {
  'trigger': 'Gatilho',
  'action': 'Ação',
  'condition': 'Condição',
  'delay': 'Tempo',
  'wait': 'Espera',
  'collect': 'Coleta',
  'end': 'Fim',
};
const flowSubtypeLabels = {
  'message_received': 'Mensagem recebida',
  'new_lead': 'Novo lead',
  'lead_status_change': 'Status do lead alterado',
  'order_created': 'Pedido criado',
  'send_message': 'Enviar mensagem',
  'product_offer': 'Oferecer produtos',
  'ai_message': 'Mensagem com IA',
  'send_image': 'Enviar imagem',
  'change_status': 'Mudar status',
  'add_tag': 'Adicionar tag',
  'update_score': 'Atualizar score',
  'send_notification': 'Notificar equipe',
  'webhook': 'Webhook',
  'handoff_agent': 'Atendente humano',
  'score_check': 'Score mínimo',
  'tag_check': 'Tem tag?',
  'status_check': 'Status igual',
  'value_check': 'Valor mínimo',
  'city_check': 'Cidade igual',
  'payment_check': 'Pagamento igual',
  'wait_minutes': 'Aguardar tempo',
  'wait_reply': 'Aguardar resposta',
  'collect_confirm': 'Confirmar sim/não',
  'collect_text': 'Coletar texto',
  'collect_name': 'Coletar nome',
  'collect_email': 'Coletar e-mail',
  'collect_phone': 'Coletar telefone',
  'completed': 'Encerrado',
  'cancelled': 'Cancelado',
  'handoff': 'Encaminhado',
};
const flowEffects = {
  'route': 'Avançou pelo gatilho',
  'static_condition': 'Condição estática avaliada',
  'action_not_executed': 'Ação apenas planejada',
  'delay_not_elapsed': 'Espera simulada, sem aguardar',
  'would_wait': 'Aguardaria resposta',
  'synthetic_resume': 'Resposta fictícia aplicada',
  'would_handoff': 'Aguardaria atendente humano',
  'end': 'Fim do caminho',
};
const flowOutcomes = {
  'invalid_graph': 'Grafo incompleto',
  'waiting_user': 'Aguardaria resposta',
  'waiting_human': 'Aguardaria atendente',
  'ended': 'Caminho concluído',
  'incomplete': 'Caminho sem continuidade',
};
String freshFlowId() {
  final r = Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

bool flowId(dynamic v) => v is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(v);
bool _id(dynamic v) =>
    v is String && RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(v);
String _txt(dynamic v, int max) {
  if (v is! String || v.length > max) throw _bad;
  return v;
}

int? _n(dynamic v) {
  if (v == null) return null;
  if (v is! int || v < 0) throw _bad;
  return v;
}

List<JsonMap> _rows(dynamic v, int max) {
  final rs = objects(v);
  if (v is! List || v.length != rs.length || rs.length > max) throw _bad;
  return rs;
}

class LabNode {
  LabNode({
    required this.id,
    required this.type,
    required this.subtype,
    required this.label,
    required this.data,
  });
  factory LabNode.from(JsonMap j, {bool legacy = false}) {
    final n = LabNode(
      id: str(j['id']),
      type: _txt(j['type'], 40),
      subtype: _txt(j['subtype'], 80),
      label: _txt(j['label'], 100),
      data: legacy ? {} : object(j['data']),
    );
    if (legacy ? !_id(n.id) : !flowId(n.id) || !n.valid) throw _bad;
    return n;
  }
  factory LabNode.create(String type, String subtype) => LabNode(
    id: freshFlowId(),
    type: type,
    subtype: subtype,
    label: flowSubtypeLabels[subtype] ?? subtype,
    data: defaultData(type, subtype),
  );
  static JsonMap defaultData(String type, String subtype) => switch (subtype) {
    'score_check' => {'threshold': 70},
    'value_check' => {'value': 100},
    'tag_check' => {'tag': 'interessado'},
    'status_check' => {'status': 'novo'},
    'city_check' => {'city': 'Fortaleza'},
    'payment_check' => {'method': 'pix'},
    'wait_minutes' => {'minutes': 5},
    _ => type == 'trigger' || type == 'end' ? {} : {'note': ''},
  };
  final String id, type, subtype, label;
  final JsonMap data;
  bool get branch => type == 'condition' || subtype == 'collect_confirm';
  List<String> get handles => type == 'end' || subtype == 'handoff_agent'
      ? []
      : branch
      ? ['yes', 'no']
      : ['main'];
  bool get known => flowTypes[type]?.contains(subtype) == true;
  bool get valid {
    if (!known || label.trim().isEmpty || label.length > 100) return false;
    final expected = defaultData(type, subtype).keys.toSet();
    if (data.keys.toSet().difference(expected).isNotEmpty ||
        expected.difference(data.keys.toSet()).isNotEmpty) {
      return false;
    }
    if (expected.isEmpty) return true;
    final k = expected.single, v = data[k];
    return switch (k) {
      'threshold' => v is int && v >= 0 && v <= 100000,
      'value' => v is num && v.isFinite && v >= 0 && v <= 100000000,
      'minutes' => v is int && v >= 1 && v <= 43200,
      'note' => v is String && v.length <= 800,
      _ => v is String && v.trim().isNotEmpty && v.length <= 80,
    };
  }

  LabNode copy({String? label, String? subtype, JsonMap? data}) => LabNode(
    id: id,
    type: type,
    subtype: subtype ?? this.subtype,
    label: label ?? this.label,
    data: data ?? this.data,
  );
  JsonMap toJson() => {
    'id': id,
    'type': type,
    'subtype': subtype,
    'label': label.trim(),
    'data': data,
  };
}

class LabEdge {
  const LabEdge(this.id, this.from, this.handle, this.to);
  factory LabEdge.from(JsonMap j, {bool legacy = false}) {
    final e = LabEdge(
      str(j['id']),
      str(j['from']),
      str(j['fromHandle']),
      str(j['to']),
    );
    if (!(legacy ? _id(e.id) : flowId(e.id)) ||
        !_id(e.from) ||
        !_id(e.to) ||
        e.handle.length > 64) {
      throw _bad;
    }
    return e;
  }
  final String id, from, handle, to;
  JsonMap toJson() => {'id': id, 'from': from, 'fromHandle': handle, 'to': to};
}

class FlowGraph {
  const FlowGraph(this.nodes, this.edges);
  factory FlowGraph.from(JsonMap j, {bool legacy = false}) {
    final g = FlowGraph(
      _rows(
        j['nodes'],
        legacy ? 80 : 40,
      ).map((n) => LabNode.from(n, legacy: legacy)).toList(),
      _rows(
        j['connections'],
        legacy ? 160 : 80,
      ).map((e) => LabEdge.from(e, legacy: legacy)).toList(),
    );
    if (!legacy && !g.structural ||
        g.nodes.map((x) => x.id).toSet().length != g.nodes.length ||
        g.edges.map((x) => x.id).toSet().length != g.edges.length) {
      throw _bad;
    }
    return g;
  }
  factory FlowGraph.empty() {
    final a = LabNode.create('trigger', 'message_received'),
        b = LabNode.create('end', 'completed');
    return FlowGraph([a, b], [LabEdge(freshFlowId(), a.id, 'main', b.id)]);
  }
  final List<LabNode> nodes;
  final List<LabEdge> edges;
  LabNode? node(String id) => nodes.where((n) => n.id == id).firstOrNull;
  bool get cycle {
    final active = <String>{}, seen = <String>{};
    bool visit(String id) {
      if (active.contains(id)) return true;
      if (!seen.add(id)) return false;
      active.add(id);
      for (final e in edges.where((e) => e.from == id)) {
        if (visit(e.to)) return true;
      }
      active.remove(id);
      return false;
    }

    return nodes.any((n) => visit(n.id));
  }

  bool get structural =>
      nodes.isNotEmpty &&
      nodes.length <= 40 &&
      edges.length <= 80 &&
      nodes.where((n) => n.type == 'trigger').length == 1 &&
      nodes.every((n) => n.valid) &&
      nodes.map((n) => n.id).toSet().length == nodes.length &&
      edges.map((e) => e.id).toSet().length == edges.length &&
      edges.map((e) => '${e.from}:${e.handle}').toSet().length ==
          edges.length &&
      edges.every(
        (e) =>
            node(e.from)?.handles.contains(e.handle) == true &&
            node(e.to) != null &&
            node(e.to)!.type != 'trigger' &&
            e.from != e.to,
      ) &&
      !cycle;
  List<String> get problems {
    final issues = <String>[];
    if (nodes.where((n) => n.type == 'end').isEmpty) {
      issues.add('Inclua um bloco de encerramento.');
    }
    if (cycle) issues.add('O grafo contém um ciclo.');
    final reached = <String>{},
        start = nodes.where((n) => n.type == 'trigger').firstOrNull;
    void walk(String id) {
      if (!reached.add(id)) return;
      for (final e in edges.where((e) => e.from == id)) {
        walk(e.to);
      }
    }

    if (start != null) walk(start.id);
    for (final n in nodes) {
      if (!n.valid) issues.add('Complete ${n.label}.');
      if (!reached.contains(n.id)) issues.add('Bloco desconectado: ${n.label}');
      for (final h in n.handles) {
        if (!edges.any((e) => e.from == n.id && e.handle == h)) {
          issues.add(
            'Falta saída ${h == 'yes'
                ? 'sim'
                : h == 'no'
                ? 'não'
                : 'principal'} em ${n.label}',
          );
        }
      }
    }
    return issues;
  }

  FlowGraph replace(LabNode n) => FlowGraph(
    [for (final old in nodes) old.id == n.id ? n : old],
    edges.where((e) => e.from != n.id || n.handles.contains(e.handle)).toList(),
  );
  FlowGraph remove(String n) => FlowGraph(
    nodes.where((x) => x.id != n).toList(),
    edges.where((e) => e.from != n && e.to != n).toList(),
  );
  FlowGraph add(LabNode n, {String? after}) {
    final a = after == null ? null : node(after);
    if (a == null || a.handles.length != 1 || a.handles.first != 'main') {
      return FlowGraph([...nodes, n], edges);
    }
    final old = edges
        .where((e) => e.from == a.id && e.handle == 'main')
        .firstOrNull;
    final next = [
      ...edges.where((e) => e != old),
      LabEdge(freshFlowId(), a.id, 'main', n.id),
    ];
    if (old != null && n.handles.isNotEmpty) {
      next.add(LabEdge(freshFlowId(), n.id, n.handles.first, old.to));
    }
    return FlowGraph([...nodes, n], next);
  }

  FlowGraph connect(String from, String handle, String? to) {
    final existing = edges
        .where((e) => e.from != from || e.handle != handle)
        .toList();
    if (to != null) existing.add(LabEdge(freshFlowId(), from, handle, to));
    return FlowGraph(nodes, existing);
  }

  JsonMap toJson() => {
    'nodes': nodes.map((n) => n.toJson()).toList(),
    'connections': edges.map((e) => e.toJson()).toList(),
  };
}

class FlowRecord {
  FlowRecord(JsonMap j)
    : id = str(j['id']),
      title = _txt(j['title'], 255),
      description = _txt(j['description'], 600),
      status = str(j['status']),
      version = _n(j['published_version']) ?? 0,
      count = _n(j['node_count']),
      updated = str(j['updated_at']) {
    if (!_id(id) ||
        !['draft', 'active', 'paused', 'unknown'].contains(status)) {
      throw _bad;
    }
  }
  final String id, title, description, status, updated;
  final int version;
  final int? count;
}

class FlowPlanSummary {
  FlowPlanSummary(JsonMap j)
    : id = str(j['id']),
      title = _txt(j['title'], 120),
      version = _n(j['version']) ?? 0,
      count = _n(j['node_count']) ?? 0,
      archived = j['archived'] == true {
    if (!flowId(id) ||
        version < 1 ||
        count < 1 ||
        count > 40 ||
        j['archived'] is! bool) {
      throw _bad;
    }
  }
  final String id, title;
  final int version, count;
  final bool archived;
}

class FlowPlan {
  const FlowPlan({
    required this.id,
    required this.title,
    required this.description,
    required this.version,
    required this.archived,
    required this.graph,
  });
  factory FlowPlan.empty() => FlowPlan(
    id: freshFlowId(),
    title: '',
    description: '',
    version: 0,
    archived: false,
    graph: FlowGraph.empty(),
  );
  factory FlowPlan.from(JsonMap j) {
    final p = FlowPlan(
      id: str(j['id']),
      title: _txt(j['title'], 120),
      description: _txt(j['description'], 800),
      version: _n(j['version']) ?? 0,
      archived: j['archived'] == true,
      graph: FlowGraph.from(object(j['graph'])),
    );
    if (!flowId(p.id) ||
        p.version <= 0 ||
        j['archived'] is! bool ||
        j['execution_enabled'] != false) {
      throw _bad;
    }
    return p;
  }
  final String id, title, description;
  final int version;
  final bool archived;
  final FlowGraph graph;
  bool get valid =>
      title.trim().isNotEmpty &&
      title.length <= 120 &&
      description.length <= 800 &&
      graph.structural;
  FlowPlan copy({
    String? title,
    String? description,
    bool? archived,
    FlowGraph? graph,
  }) => FlowPlan(
    id: id,
    title: title ?? this.title,
    description: description ?? this.description,
    version: version,
    archived: archived ?? this.archived,
    graph: graph ?? this.graph,
  );
  JsonMap body(String op) => {
    'id': id,
    'operation_id': op,
    'version': version,
    'title': title,
    'description': description,
    'archived': archived,
    'graph': graph.toJson(),
    'confirm': true,
  };
}

class FlowSnapshot {
  FlowSnapshot(JsonMap j)
    : history = _rows(j['history'], 50).map(FlowRecord.new).toList(),
      plans = _rows(j['plans'], 50).map(FlowPlanSummary.new).toList(),
      historyAvailable = j['history_available'] == true,
      plansAvailable = j['plans_available'] == true,
      editable = j['mutation_enabled'] == true,
      historyMore = j['history_more'] == true,
      plansMore = j['plans_more'] == true {
    if (j['execution_enabled'] != false ||
        [
          'history_available',
          'plans_available',
          'mutation_enabled',
          'history_more',
          'plans_more',
        ].any((k) => j[k] is! bool) ||
        history.map((n) => n.id).toSet().length != history.length ||
        plans.map((n) => n.id).toSet().length != plans.length) {
      throw _bad;
    }
  }
  final List<FlowRecord> history;
  final List<FlowPlanSummary> plans;
  final bool historyAvailable, plansAvailable, editable, historyMore, plansMore;
}

class HistoricFlow {
  HistoricFlow(JsonMap j)
    : record = FlowRecord(object(j['flow'])),
      graph = FlowGraph.from(object(j['flow']), legacy: true),
      omittedNodes = _n(object(j['flow'])['omitted_nodes']),
      omittedEdges = _n(object(j['flow'])['omitted_connections']),
      runs = _rows(j['runs'], 50),
      runsAvailable = j['runs_available'] == true,
      runsMore = j['runs_more'] == true {
    if (j['runs_available'] is! bool ||
        j['runs_more'] is! bool ||
        runs.any((r) => !_id(r['id']) || r['status'] is! String)) {
      throw _bad;
    }
  }
  final FlowRecord record;
  final FlowGraph graph;
  final int? omittedNodes, omittedEdges;
  final List<JsonMap> runs;
  final bool runsAvailable, runsMore;
}

class FlowSimulation {
  FlowSimulation(JsonMap j)
    : valid = j['valid'] == true,
      errors = List<String>.from(j['errors'] as List),
      trace = _rows(j['trace'], 40),
      outcome = str(j['outcome']) {
    if (j['valid'] is! bool ||
        j['execution_enabled'] != false ||
        j['actions_executed'] != 0 ||
        errors.length > 100 ||
        !flowOutcomes.containsKey(outcome) ||
        trace.any(
          (r) =>
              !flowId(r['node_id']) ||
              !flowEffects.containsKey(r['effect']) ||
              r['label'] is! String,
        )) {
      throw _bad;
    }
  }
  final bool valid;
  final List<String> errors;
  final List<JsonMap> trace;
  final String outcome;
}

class FlowReceipt {
  FlowReceipt(JsonMap j)
    : id = str(j['id']),
      operation = str(j['operation_id']),
      version = _n(j['version']) ?? 0 {
    if (!flowId(id) || !flowId(operation) || version <= 0) throw _bad;
  }
  final String id, operation;
  final int version;
}

abstract interface class FlowBackend {
  Future<FlowSnapshot> list(
    Session s,
    String brand, {
    int historyOffset = 0,
    int planOffset = 0,
  });
  Future<HistoricFlow> detail(Session s, String brand, String id);
  Future<FlowPlan> plan(Session s, String brand, String id);
  Future<List<String>> validate(Session s, String brand, FlowGraph graph);
  Future<FlowSimulation> simulate(
    Session s,
    String brand,
    FlowGraph graph,
    JsonMap scenario,
  );
  Future<FlowReceipt> save(Session s, String brand, JsonMap body);
  Future<FlowReceipt?> receipt(Session s, String brand, String op);
}

class HttpFlowBackend implements FlowBackend {
  HttpFlowBackend({http.Client? client, String origin = apiOrigin})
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
          http.Request('POST', origin.resolve('/api/flows-native/$path'))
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
          'graph_cycle' => 'A ligação criaria um ciclo.',
          'revision_conflict' =>
            'O planejamento mudou. Abra a versão atual antes de editar.',
          'pilot_disabled' => 'Edição não habilitada para esta organização.',
          'invalid_number' => 'Confira os números do cenário.',
          _ =>
            res.statusCode == 401
                ? 'Sua sessão expirou.'
                : 'Não foi possível confirmar o fluxo.',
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
  Future<FlowSnapshot> list(
    Session s,
    String b, {
    int historyOffset = 0,
    int planOffset = 0,
  }) async => FlowSnapshot(
    await request(s, b, 'list', {
      'history_offset': historyOffset,
      'plan_offset': planOffset,
    }),
  );
  @override
  Future<HistoricFlow> detail(Session s, String b, String id) async {
    final d = HistoricFlow(await request(s, b, 'detail', {'id': id}));
    if (d.record.id != id) throw _bad;
    return d;
  }

  @override
  Future<FlowPlan> plan(Session s, String b, String id) async {
    final d = FlowPlan.from(
      object((await request(s, b, 'plan', {'id': id}))['plan']),
    );
    if (d.id != id) throw _bad;
    return d;
  }

  @override
  Future<List<String>> validate(Session s, String b, FlowGraph graph) async {
    final j = await request(s, b, 'validate', {'graph': graph.toJson()});
    final errors = List<String>.from(j['errors'] as List);
    if (j['valid'] is! bool ||
        j['execution_enabled'] != false ||
        errors.length > 100 ||
        (j['valid'] == true) != errors.isEmpty) {
      throw _bad;
    }
    return errors;
  }

  @override
  Future<FlowSimulation> simulate(
    Session s,
    String b,
    FlowGraph graph,
    JsonMap scenario,
  ) async => FlowSimulation(
    await request(s, b, 'simulate', {
      'graph': graph.toJson(),
      'scenario': scenario,
      'synthetic': true,
    }),
  );
  @override
  Future<FlowReceipt> save(Session s, String b, JsonMap body) async {
    final r = FlowReceipt(
      object((await request(s, b, 'save', body))['receipt']),
    );
    if (r.id != body['id'] ||
        r.operation != body['operation_id'] ||
        r.version != (body['version'] as int) + 1) {
      throw _bad;
    }
    return r;
  }

  @override
  Future<FlowReceipt?> receipt(Session s, String b, String op) async {
    final j = (await request(s, b, 'receipt', {'operation_id': op}))['receipt'];
    if (j == null) return null;
    final r = FlowReceipt(object(j));
    if (r.operation != op) throw _bad;
    return r;
  }
}
