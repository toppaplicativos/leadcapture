import 'package:leadcapture_flutter/src/backend.dart';
import 'package:leadcapture_flutter/src/workspace/api.dart';

class FakeWorkspace implements WorkspaceBackend {
  String brand = 'brand-a';
  final List<String> calls = [];
  int chatCalls = 0;
  bool failChat = false, deny = false;
  AgentRequest? lastRequest;
  final Map<String, AgentSnapshot> records = {};
  final List<AgentConversation> items = [
    const AgentConversation('conversation-a', 'Conversa QA'),
  ];
  @override
  Future<BrandSet> brands(Session s) async => BrandSet(const [
    BrandChoice('brand-a', 'Organização QA'),
    BrandChoice('brand-b', 'Outra organização QA'),
  ], brand);
  @override
  Future<void> activateBrand(Session s, String id) async {
    calls.add('activate:$id');
    brand = id;
  }

  @override
  Future<WorkspaceAccess> access(Session s, String id) async => WorkspaceAccess(
    brandActive: true,
    maintenance: false,
    agentEnabled: !deny,
    modules: const {},
    plan: 'Fixture',
  );
  @override
  Future<AgentSnapshot> active(Session s, String id) async {
    calls.add('active:$id');
    return records[id] ?? const AgentSnapshot();
  }

  @override
  Future<List<AgentConversation>> history(
    Session s,
    String id, {
    String query = '',
  }) async => query.isEmpty
      ? items
      : items
            .where((c) => c.title.toLowerCase().contains(query.toLowerCase()))
            .toList();
  @override
  Future<AgentSnapshot> create(Session s, String id) async {
    calls.add('new:$id');
    final snap = AgentSnapshot(
      conversation: AgentConversation('new-$id', 'Nova conversa'),
    );
    records[id] = snap;
    return snap;
  }

  @override
  Future<AgentSnapshot> open(Session s, String id, String conversation) async {
    final snap = AgentSnapshot(
      conversation: AgentConversation(conversation, 'Conversa QA'),
      messages: [const AgentMessage('m-old', 'assistant', 'Mensagem anterior')],
    );
    records[id] = snap;
    return snap;
  }

  @override
  Future<AgentReply> chat(Session s, String id, AgentRequest request) async {
    chatCalls++;
    lastRequest = request;
    calls.add('chat:$id');
    if (failChat) throw const ApiFailure('Rede indisponível');
    final turn = AgentTurn(
      message: 'Aqui está a resposta de teste.',
      components: const [
        AgentComponent('kpi', 'kpi_row', {
          'items': [
            {'label': 'Leads', 'value': 3},
          ],
        }),
      ],
      pending: {'nextSkill': 'lead.prospect'},
    );
    final sessionId = request.sessionId ?? 'new-$id';
    records[id] = AgentSnapshot(
      conversation: AgentConversation(
        sessionId,
        'Conversa QA',
        pending: turn.pending,
      ),
      messages: [
        ...request.history,
        AgentMessage('u', 'user', request.message),
        AgentMessage('a', 'assistant', turn.message, turn: turn),
      ],
    );
    return AgentReply(sessionId, turn, {});
  }

  @override
  Future<void> rename(
    Session s,
    String id,
    String conversation,
    String title,
  ) async {
    calls.add('rename:$conversation');
  }

  @override
  Future<void> pin(Session s, String id, String conversation) async {
    calls.add('pin:$conversation');
  }

  @override
  Future<void> delete(Session s, String id, String conversation) async {
    calls.add('delete:$conversation');
  }
}
