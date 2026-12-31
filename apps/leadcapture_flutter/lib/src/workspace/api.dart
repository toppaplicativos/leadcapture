import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../backend.dart';

typedef JsonMap = Map<String, dynamic>;
JsonMap object(dynamic raw) {
  if (raw is Map) return Map<String, dynamic>.from(raw);
  if (raw is String) {
    try {
      final value = jsonDecode(raw);
      if (value is Map) return Map<String, dynamic>.from(value);
    } catch (_) {}
  }
  return {};
}

List<JsonMap> objects(dynamic raw) => raw is List
    ? raw.whereType<Map>().map((v) => Map<String, dynamic>.from(v)).toList()
    : [];
String str(dynamic v, [String fallback = '']) => v is String
    ? v
    : v == null
    ? fallback
    : v.toString();

class BrandChoice {
  const BrandChoice(
    this.id,
    this.name, {
    this.logo,
    this.status,
    this.secondary,
  });
  final String id, name;
  final String? logo, status, secondary;
  bool get available => status != 'suspended' && status != 'archived';
  factory BrandChoice.from(JsonMap j) => BrandChoice(
    str(j['id']),
    str(j['name'], 'Organização'),
    logo: j['logo_url']?.toString(),
    status: j['status']?.toString(),
    secondary: j['secondary_color']?.toString(),
  );
}

class BrandSet {
  const BrandSet(this.items, this.activeId);
  final List<BrandChoice> items;
  final String? activeId;
}

class WorkspaceAccess {
  const WorkspaceAccess({
    required this.brandActive,
    required this.maintenance,
    required this.agentEnabled,
    required this.modules,
    this.plan,
    this.crmWrite = true,
  });
  final bool brandActive, maintenance, agentEnabled, crmWrite;
  final Map<String, bool> modules;
  final String? plan;
  bool allows(String? module) => module == null || modules[module] != false;
  bool get canChat => brandActive && !maintenance && agentEnabled;
  factory WorkspaceAccess.from(JsonMap raw) {
    final j = object(raw['entitlements']),
        modules = object(j['modules']),
        features = object(j['features']),
        brand = object(j['brand']),
        sub = object(j['subscription']);
    if (j.isEmpty ||
        brand['active'] is! bool ||
        j['maintenance_mode'] is! bool) {
      throw const ApiFailure(
        'Não foi possível verificar as permissões desta organização.',
      );
    }
    final superAdmin = j['is_super_admin'] == true;
    return WorkspaceAccess(
      brandActive: brand['active'] == true,
      maintenance: j['maintenance_mode'] == true,
      agentEnabled:
          superAdmin ||
          (modules['agent_workspace'] != false &&
              features['agent_workspace'] == true),
      modules: modules.entries
          .where((e) => e.value is bool)
          .fold({}, (m, e) => m..[e.key] = e.value as bool),
      plan: sub['plan_name']?.toString(),
      // Older full-service APIs omit this capability. A supplied value must
      // be an explicit boolean true to permit CRM mutations.
      crmWrite:
          !features.containsKey('crm_write') || features['crm_write'] == true,
    );
  }
}

class AgentConversation {
  const AgentConversation(
    this.id,
    this.title, {
    this.summary,
    this.pinned = false,
    this.updated,
    this.pending = const {},
  });
  final String id, title;
  final String? summary, updated;
  final bool pinned;
  final JsonMap pending;
  factory AgentConversation.from(JsonMap j) => AgentConversation(
    str(j['id']),
    str(j['title'], 'Nova conversa'),
    summary: j['summary']?.toString(),
    pinned: j['is_pinned'] == true || j['is_pinned'] == 1,
    updated: j['last_message_at']?.toString() ?? j['updated_at']?.toString(),
    pending: object(j['pending_context']),
  );
}

class AgentComponent {
  const AgentComponent(this.id, this.type, this.props);
  final String id, type;
  final JsonMap props;
  factory AgentComponent.from(JsonMap j) =>
      AgentComponent(str(j['id']), str(j['type']), object(j['props']));
}

class AgentTurn {
  const AgentTurn({
    required this.message,
    this.components = const [],
    this.actions = const [],
    this.pending = const {},
    this.canvasRoute,
    this.presentation,
  });
  final String message;
  final List<AgentComponent> components;
  final List<JsonMap> actions;
  final JsonMap pending;
  final String? canvasRoute, presentation;
  factory AgentTurn.from(JsonMap j) => AgentTurn(
    message: str(j['message']),
    components: objects(j['components']).map(AgentComponent.from).toList(),
    actions: objects(j['actions']),
    pending: str(j['nextSkill']).isEmpty
        ? {}
        : {...object(j['context']), 'nextSkill': j['nextSkill']},
    canvasRoute: j['canvasRoute']?.toString(),
    presentation: j['presentation']?.toString(),
  );
}

class AgentMessage {
  const AgentMessage(this.id, this.role, this.content, {this.turn});
  final String id, role, content;
  final AgentTurn? turn;
  factory AgentMessage.from(JsonMap j) {
    final raw = object(j['turn_json']);
    final turn = raw.isEmpty ? null : AgentTurn.from(raw);
    return AgentMessage(
      str(j['id']),
      str(j['role']),
      str(j['content']).isEmpty ? (turn?.message ?? '') : str(j['content']),
      turn: turn,
    );
  }
}

class AgentSnapshot {
  const AgentSnapshot({
    this.conversation,
    this.messages = const [],
    this.brandMemory = const {},
  });
  final AgentConversation? conversation;
  final List<AgentMessage> messages;
  final JsonMap brandMemory;
  factory AgentSnapshot.from(JsonMap j) {
    if (j['success'] != true ||
        !j.containsKey('session') ||
        j['messages'] is! List) {
      throw const ApiFailure('Não foi possível recuperar a conversa.');
    }
    final s = object(j['session']);
    return AgentSnapshot(
      conversation: s.isEmpty ? null : AgentConversation.from(s),
      messages: objects(j['messages'])
          .map(AgentMessage.from)
          .where((m) => m.role == 'user' || m.role == 'assistant')
          .toList(),
      brandMemory: object(j['brandMemory']),
    );
  }
}

class AgentReply {
  const AgentReply(this.sessionId, this.turn, this.brandMemory);
  final String sessionId;
  final AgentTurn turn;
  final JsonMap brandMemory;
}

class AgentRequest {
  const AgentRequest({
    this.message = '',
    this.sessionId,
    this.directSkill,
    this.context = const {},
    this.event,
    this.history = const [],
  });
  final String message;
  final String? sessionId, directSkill;
  final JsonMap context;
  final JsonMap? event;
  final List<AgentMessage> history;
  JsonMap toJson() => {
    'message': message,
    'currentPath': '/assistente',
    if (sessionId != null) 'sessionId': sessionId,
    if (directSkill != null) 'directSkill': directSkill,
    if (context.isNotEmpty) 'skillContext': context,
    if (event != null) 'componentEvent': event,
    'history': history
        .map((m) => {'role': m.role, 'content': m.content})
        .toList()
        .reversed
        .take(16)
        .toList()
        .reversed
        .toList(),
  };
}

abstract interface class WorkspaceBackend {
  Future<BrandSet> brands(Session s);
  Future<void> activateBrand(Session s, String brand);
  Future<WorkspaceAccess> access(Session s, String brand);
  Future<AgentSnapshot> active(Session s, String brand);
  Future<List<AgentConversation>> history(
    Session s,
    String brand, {
    String query = '',
  });
  Future<AgentSnapshot> create(Session s, String brand);
  Future<AgentSnapshot> open(Session s, String brand, String id);
  Future<AgentReply> chat(Session s, String brand, AgentRequest request);
  Future<void> rename(Session s, String brand, String id, String title);
  Future<void> pin(Session s, String brand, String id);
  Future<void> delete(Session s, String brand, String id);
}

class HttpWorkspaceBackend implements WorkspaceBackend {
  HttpWorkspaceBackend({http.Client? client, String origin = apiOrigin})
    : _client = client ?? http.Client(),
      _origin = Uri.parse(origin) {
    final local = _origin.host == 'localhost' || _origin.host == '127.0.0.1';
    if ((_origin.scheme != 'https' && !(local && _origin.scheme == 'http')) ||
        _origin.hasQuery ||
        _origin.hasFragment ||
        _origin.userInfo.isNotEmpty ||
        (_origin.path != '' && _origin.path != '/')) {
      throw ArgumentError('Origem API inválida.');
    }
  }
  final http.Client _client;
  final Uri _origin;
  Future<JsonMap> _request(
    Session s,
    String path, {
    String? brand,
    String method = 'GET',
    JsonMap? data,
  }) async {
    final request = http.Request(method, _origin.resolve(path))
      ..followRedirects = false
      ..headers.addAll({
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'Authorization': 'Bearer ${s.token}',
        if (brand != null) 'x-brand-id': brand,
      });
    if (data != null) {
      request.body = jsonEncode(data);
    }
    try {
      final response = await http.Response.fromStream(
        await _client
            .send(request)
            .timeout(Duration(seconds: path.endsWith('/chat') ? 90 : 20)),
      ).timeout(const Duration(seconds: 20));
      JsonMap j = {};
      try {
        j = object(jsonDecode(response.body));
      } catch (_) {}
      if (response.statusCode == 401) {
        throw const ApiFailure(
          'Sua sessão expirou. Entre novamente.',
          status: 401,
        );
      }
      if (response.statusCode == 402 || response.statusCode == 403) {
        throw ApiFailure(
          'Esta ação não está disponível para sua organização ou plano.',
          status: response.statusCode,
        );
      }
      if (response.statusCode == 429) {
        throw const ApiFailure(
          'Limite de solicitações. Aguarde e tente novamente.',
          status: 429,
        );
      }
      if (response.statusCode < 200 ||
          response.statusCode >= 300 ||
          j.isEmpty ||
          j['success'] == false) {
        if (j['error'] == 'ai_not_configured') {
          throw const ApiFailure('Configure um provedor de IA no LeadCapture.');
        }
        throw ApiFailure(
          'Não foi possível concluir esta solicitação.',
          status: response.statusCode,
        );
      }
      return j;
    } on ApiFailure {
      rethrow;
    } on TimeoutException {
      throw const ApiFailure(
        'A solicitação demorou. Confira a conversa antes de tentar novamente.',
      );
    } catch (_) {
      throw const ApiFailure('Não foi possível conectar ao LeadCapture.');
    }
  }

  String _path(String id, [String suffix = '']) =>
      '/api/admin-agent/sessions/${Uri.encodeComponent(id)}$suffix';
  @override
  Future<BrandSet> brands(Session s) async {
    final j = await _request(s, '/api/brands');
    if (j['brands'] is! List || j['success'] != true) {
      throw const ApiFailure('Não foi possível carregar suas organizações.');
    }
    return BrandSet(
      objects(
        j['brands'],
      ).map(BrandChoice.from).where((b) => b.id.isNotEmpty).toList(),
      j['active_brand_id']?.toString(),
    );
  }

  @override
  Future<void> activateBrand(Session s, String brand) async {
    final j = await _request(
      s,
      '/api/brands/${Uri.encodeComponent(brand)}/activate',
      brand: brand,
      method: 'POST',
      data: {},
    );
    if (j['active_brand_id']?.toString() != brand || j['success'] != true) {
      throw const ApiFailure(
        'Não foi possível confirmar a troca de organização.',
      );
    }
  }

  @override
  Future<WorkspaceAccess> access(Session s, String brand) async {
    final data = await _request(s, '/api/entitlements', brand: brand);
    if (str(object(object(data['entitlements'])['brand'])['id']) != brand) {
      throw const ApiFailure('O contexto da organização não foi confirmado.');
    }
    return WorkspaceAccess.from(data);
  }

  @override
  Future<AgentSnapshot> active(Session s, String brand) async =>
      AgentSnapshot.from(
        await _request(
          s,
          '/api/admin-agent/sessions/active?currentPath=%2Fassistente',
          brand: brand,
        ),
      );
  @override
  Future<List<AgentConversation>> history(
    Session s,
    String brand, {
    String query = '',
  }) async {
    final q = query.trim();
    final j = await _request(
      s,
      q.length >= 2
          ? '/api/admin-agent/sessions/search?q=${Uri.encodeQueryComponent(q)}&limit=12'
          : '/api/admin-agent/sessions',
      brand: brand,
    );
    return (q.length >= 2
            ? objects(j['results']).map((r) => object(r['session']))
            : objects(j['sessions']))
        .map(AgentConversation.from)
        .where((c) => c.id.isNotEmpty)
        .toList();
  }

  @override
  Future<AgentSnapshot> create(Session s, String brand) async =>
      AgentSnapshot.from(
        await _request(
          s,
          '/api/admin-agent/sessions',
          brand: brand,
          method: 'POST',
          data: {'currentPath': '/assistente'},
        ),
      );
  @override
  Future<AgentSnapshot> open(Session s, String brand, String id) async =>
      AgentSnapshot.from(
        await _request(
          s,
          _path(id, '/activate'),
          brand: brand,
          method: 'POST',
          data: {},
        ),
      );
  @override
  Future<AgentReply> chat(Session s, String brand, AgentRequest request) async {
    final data = await _request(
      s,
      '/api/admin-agent/chat',
      brand: brand,
      method: 'POST',
      data: request.toJson(),
    );
    final id = str(data['sessionId']);
    final turn = object(data['turn']);
    if (id.isEmpty || turn.isEmpty || data['success'] != true) {
      throw const ApiFailure(
        'Resposta do assistente não confirmada. Confira o histórico.',
      );
    }
    return AgentReply(id, AgentTurn.from(turn), object(data['brandMemory']));
  }

  @override
  Future<void> rename(Session s, String brand, String id, String title) async {
    await _request(
      s,
      _path(id),
      brand: brand,
      method: 'PATCH',
      data: {'title': title},
    );
  }

  @override
  Future<void> pin(Session s, String brand, String id) async {
    await _request(
      s,
      _path(id, '/pin'),
      brand: brand,
      method: 'POST',
      data: {},
    );
  }

  @override
  Future<void> delete(Session s, String brand, String id) async {
    await _request(s, _path(id), brand: brand, method: 'DELETE');
  }
}
