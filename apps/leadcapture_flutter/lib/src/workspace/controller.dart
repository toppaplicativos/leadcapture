import 'package:flutter/foundation.dart';
import '../backend.dart';
import 'api.dart';

class WorkspaceController extends ChangeNotifier {
  WorkspaceController(this.session, this.backend);
  final Session session;
  final WorkspaceBackend backend;
  List<BrandChoice> brands = [];
  BrandChoice? brand;
  WorkspaceAccess? access;
  AgentConversation? conversation;
  List<AgentMessage> messages = [];
  List<AgentConversation> conversations = [];
  JsonMap brandMemory = {};
  JsonMap pending = {};
  bool busy = true,
      sending = false,
      historyBusy = false,
      unavailable = false,
      uncertain = false,
      expired = false;
  bool _disposed = false;
  String? error, historyError;
  int _generation = 0, _searchGeneration = 0, _localId = 0;
  bool get ready =>
      brand != null &&
      access?.canChat == true &&
      !busy &&
      !sending &&
      !uncertain &&
      !unavailable &&
      !expired;
  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _searchGeneration++;
    super.dispose();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  bool _same(int generation, String? brandId) =>
      !_disposed && generation == _generation && brand?.id == brandId;
  void _issue(Object issue, {bool hydration = false}) {
    if (issue is ApiFailure && issue.status == 401) {
      expired = true;
      messages = [];
      conversations = [];
      brandMemory = {};
      conversation = null;
      pending = {};
    }
    error = issue is ApiFailure
        ? issue.message
        : 'Não foi possível concluir esta solicitação.';
    if (hydration) unavailable = true;
  }

  void _clearConversation() {
    conversation = null;
    messages = [];
    conversations = [];
    brandMemory = {};
    pending = {};
    access = null;
    error = null;
    historyError = null;
    historyBusy = false;
    uncertain = false;
    unavailable = false;
    _searchGeneration++;
  }

  Future<void> initialize() async {
    if (_disposed || sending) return;
    final generation = ++_generation;
    busy = true;
    brand = null;
    _clearConversation();
    _changed();
    try {
      final set = await backend.brands(session);
      if (_disposed || generation != _generation) return;
      brands = set.items;
      final matches = brands.where((b) => b.id == set.activeId).toList();
      if (matches.length == 1 && matches.first.available) {
        brand = matches.first;
        await _hydrate(generation, brand!.id);
      }
    } catch (e) {
      if (!_disposed && generation == _generation) _issue(e, hydration: true);
    } finally {
      if (!_disposed && generation == _generation) {
        busy = false;
        _changed();
      }
    }
  }

  Future<void> _hydrate(int generation, String brandId) async {
    final a = await backend.access(session, brandId);
    if (!_same(generation, brandId)) return;
    access = a;
    _changed();
    if (!a.canChat) return;
    final data = await backend.active(session, brandId);
    if (!_same(generation, brandId)) return;
    _apply(data);
    unavailable = false;
    uncertain = false;
    _changed();
    await _loadHistory();
  }

  Future<void> switchBrand(BrandChoice choice) async {
    if (busy ||
        sending ||
        expired ||
        !choice.available ||
        !brands.any((b) => b.id == choice.id) ||
        brand?.id == choice.id) {
      return;
    }
    // Hide old organization data immediately; late responses cannot cross scopes.
    final generation = ++_generation;
    busy = true;
    brand = null;
    _clearConversation();
    _changed();
    try {
      await backend.activateBrand(session, choice.id);
      final set = await backend.brands(session);
      if (_disposed || generation != _generation) return;
      brands = set.items;
      final matches = brands
          .where(
            (b) => b.id == choice.id && b.id == set.activeId && b.available,
          )
          .toList();
      if (matches.length != 1) {
        throw const ApiFailure(
          'Não foi possível confirmar a organização ativa.',
        );
      }
      brand = matches.first;
      await _hydrate(generation, choice.id);
    } catch (e) {
      if (!_disposed && generation == _generation) _issue(e, hydration: true);
    } finally {
      if (!_disposed && generation == _generation) {
        busy = false;
        _changed();
      }
    }
  }

  void _apply(AgentSnapshot data) {
    conversation = data.conversation;
    messages = List.of(data.messages);
    pending = data.conversation?.pending ?? {};
    if (data.brandMemory.isNotEmpty) brandMemory = data.brandMemory;
  }

  Future<void> _loadHistory({String query = ''}) async {
    final scope = brand?.id;
    if (scope == null || expired) return;
    final generation = _generation, search = ++_searchGeneration;
    historyBusy = true;
    historyError = null;
    _changed();
    try {
      final list = await backend.history(session, scope, query: query);
      if (_same(generation, scope) && search == _searchGeneration) {
        conversations = list;
      }
    } catch (e) {
      if (_same(generation, scope) && search == _searchGeneration) {
        if (e is ApiFailure && e.status == 401) {
          _issue(e);
        } else {
          historyError = 'Não foi possível carregar as conversas.';
        }
      }
    } finally {
      if (_same(generation, scope) && search == _searchGeneration) {
        historyBusy = false;
        _changed();
      }
    }
  }

  Future<void> search(String query) => _loadHistory(query: query);
  Future<void> reload() async {
    if (busy || sending || expired) return;
    final scope = brand?.id;
    if (scope == null) {
      await initialize();
      return;
    }
    busy = true;
    error = null;
    _changed();
    final generation = _generation;
    try {
      await _hydrate(generation, scope);
    } catch (e) {
      if (_same(generation, scope)) _issue(e, hydration: true);
    } finally {
      if (_same(generation, scope)) {
        busy = false;
        _changed();
      }
    }
  }

  Future<void> newConversation() => _changeConversation(null);
  Future<void> openConversation(String id) => _changeConversation(id);
  Future<void> _changeConversation(String? id) async {
    if (!ready) return;
    final scope = brand!.id, generation = _generation;
    busy = true;
    error = null;
    _changed();
    try {
      final data = id == null
          ? await backend.create(session, scope)
          : await backend.open(session, scope, id);
      if (!_same(generation, scope)) return;
      if (data.conversation == null ||
          (id != null && data.conversation!.id != id)) {
        throw const ApiFailure('A conversa não foi confirmada.');
      }
      _apply(data);
      await _loadHistory();
    } catch (e) {
      if (_same(generation, scope)) {
        _issue(e);
        uncertain = true;
      }
    } finally {
      if (_same(generation, scope)) {
        busy = false;
        _changed();
      }
    }
  }

  Future<bool> send({
    String text = '',
    String? skill,
    JsonMap context = const {},
    JsonMap? event,
    String? label,
  }) async {
    final trimmed = text.trim();
    if (!ready ||
        (trimmed.isEmpty && skill == null && event == null) ||
        trimmed.length > 2000) {
      return false;
    }
    final scope = brand!.id, generation = _generation;
    final req = AgentRequest(
      message: trimmed,
      sessionId: conversation?.id,
      directSkill: skill,
      context: {...pending, ...context},
      event: event,
      history: messages,
    );
    final visible = trimmed.isNotEmpty ? trimmed : (label ?? 'Selecionar');
    final optimistic = AgentMessage('local-${++_localId}', 'user', visible);
    final before = List<AgentMessage>.of(messages);
    messages = [...messages, optimistic];
    sending = true;
    error = null;
    _changed();
    try {
      final response = await backend.chat(session, scope, req);
      if (!_same(generation, scope)) return false;
      // A reply belongs only to the verified scope and active session; no automatic execution of returned actions.
      if (conversation != null && conversation!.id != response.sessionId) {
        throw const ApiFailure(
          'O servidor mudou a conversa. Confira o histórico.',
        );
      }
      conversation = AgentConversation(
        response.sessionId,
        conversation?.title ?? visible,
        pending: response.turn.pending,
      );
      pending = response.turn.pending;
      brandMemory = response.brandMemory.isEmpty
          ? brandMemory
          : response.brandMemory;
      messages = [
        ...messages,
        AgentMessage(
          'local-${++_localId}',
          'assistant',
          response.turn.message,
          turn: response.turn,
        ),
      ];
      await _loadHistory();
      return true;
    } catch (e) {
      if (_same(generation, scope)) {
        messages = before;
        _issue(e);
        if (!expired) {
          uncertain = true;
          error =
              'Não foi possível confirmar o envio. Atualize a conversa antes de reenviar.';
        }
      }
      return false;
    } finally {
      if (_same(generation, scope)) {
        sending = false;
        _changed();
      }
    }
  }

  Future<void> modify(String action, String id, {String? title}) async {
    if (!ready || !conversations.any((c) => c.id == id)) return;
    final scope = brand!.id, generation = _generation;
    busy = true;
    error = null;
    _changed();
    try {
      switch (action) {
        case 'rename':
          if (title == null || title.trim().isEmpty) return;
          await backend.rename(session, scope, id, title.trim());
          break;
        case 'pin':
          await backend.pin(session, scope, id);
          break;
        case 'delete':
          await backend.delete(session, scope, id);
          break;
        default:
          return;
      }
      if (!_same(generation, scope)) return;
      final data = await backend.active(session, scope);
      if (!_same(generation, scope)) return;
      _apply(data);
      await _loadHistory();
    } catch (e) {
      if (_same(generation, scope)) {
        _issue(e);
        uncertain = true;
      }
    } finally {
      if (_same(generation, scope)) {
        busy = false;
        _changed();
      }
    }
  }
}
