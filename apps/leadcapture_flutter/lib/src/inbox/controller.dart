import 'dart:math';
import 'package:flutter/foundation.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';
import 'media.dart';

class InboxController extends ChangeNotifier {
  InboxController(
    this.session,
    this.workspace,
    this.api,
    this.markers, {
    NativeMediaBackend? media,
  }) : media = media ?? HttpNativeMediaBackend();
  final Session session;
  final WorkspaceBackend workspace;
  final InboxBackend api;
  final ReplyMarkerStore markers;
  final NativeMediaBackend media;
  // The text composer draft is unrelated to an attachment's separate caption.
  // Keep this operation set until terminal receipt; drafts themselves are session-local.
  final _attachmentOps = <String>{};
  List<BrandChoice> brands = [];
  BrandChoice? brand;
  WorkspaceAccess? access;
  List<InboxThread> threads = [];
  List<InboxMessage> messages = [];
  List<ReplyReceipt> receipts = [];
  InboxThread? selected;
  ReplyReceipt? pending, lastReceipt;
  JsonMap counts = {};
  JsonMap? cursor;
  String search = '', filter = 'all';
  String? error, historyError, marker;
  bool initializing = true,
      loading = false,
      loadingHistory = false,
      loadingOlder = false,
      refreshing = false,
      writing = false,
      more = false,
      eligible = false,
      storageReady = false,
      expired = false;
  bool _dead = false;
  int _scope = 0, _list = 0, _history = 0;
  final drafts = <String, String>{};
  bool get ready =>
      !initializing &&
      !expired &&
      brand != null &&
      access?.brandActive == true &&
      access?.maintenance == false &&
      access?.modules['whatsapp'] == true;
  bool get canSend =>
      ready &&
      selected != null &&
      eligible &&
      storageReady &&
      marker == null &&
      pending == null &&
      !writing &&
      !loadingHistory &&
      !refreshing &&
      historyError == null;
  String get draftKey => '${brand?.id}/${selected?.id}';
  String get markerKey =>
      '${str(session.user['id'])}:${brand?.id}:${selected?.id}';
  void changed() {
    if (!_dead) notifyListeners();
  }

  bool _valid(int epoch) => !_dead && epoch == _scope;
  void _failure(Object e, {bool history = false}) {
    if (e is ApiFailure && e.status == 401) expired = true;
    final msg = e is ApiFailure
        ? e.message
        : 'Não foi possível concluir. Tente novamente.';
    if (history) {
      historyError = msg;
    } else {
      error = msg;
    }
  }

  Future<void> initialize([BrandChoice? next]) async {
    if (writing) return;
    final epoch = ++_scope;
    _list++;
    _history++;
    initializing = true;
    brand = null;
    access = null;
    selected = null;
    threads = [];
    messages = [];
    receipts = [];
    pending = null;
    lastReceipt = null;
    marker = null;
    storageReady = false;
    error = null;
    historyError = null;
    counts = {};
    cursor = null;
    more = false;
    eligible = false;
    loading = false;
    loadingHistory = false;
    loadingOlder = false;
    refreshing = false;
    search = '';
    filter = 'all';
    changed();
    try {
      final set = await workspace.brands(session);
      if (!_valid(epoch)) return;
      brands = set.items;
      final chosen = next == null
          ? brands.where((b) => b.id == set.activeId && b.available).firstOrNull
          : brands.where((b) => b.id == next.id && b.available).firstOrNull;
      if (chosen == null) {
        error = 'Selecione uma organização ativa.';
        return;
      }
      if (next != null) await workspace.activateBrand(session, chosen.id);
      final a = await workspace.access(session, chosen.id);
      if (!_valid(epoch)) return;
      brand = chosen;
      access = a;
    } catch (e) {
      if (_valid(epoch)) _failure(e);
    } finally {
      if (_valid(epoch)) {
        initializing = false;
        changed();
      }
    }
    if (_valid(epoch) && ready) await load();
  }

  Future<void> load({bool append = false, bool quiet = false}) async {
    if (!ready || append && (!more || loading)) return;
    final epoch = _scope, seq = ++_list, b = brand!.id;
    if (!quiet) {
      loading = true;
      error = null;
      changed();
    }
    try {
      final r = await api.list(
        session,
        b,
        search: search,
        filter: filter,
        offset: append ? threads.length : 0,
      );
      if (!_valid(epoch) || seq != _list) return;
      final set = <String, InboxThread>{
        if (append)
          for (final t in threads) t.id: t,
        for (final t in r.items) t.id: t,
      };
      threads = set.values.toList();
      more = r.more;
      counts = r.counts;
      if (selected != null && set.containsKey(selected!.id)) {
        selected = set[selected!.id];
      }
      error = null;
    } catch (e) {
      if (_valid(epoch) && seq == _list) _failure(e);
    } finally {
      if (_valid(epoch) && seq == _list) {
        loading = false;
        changed();
      }
    }
  }

  Future<void> select(InboxThread? t) async {
    if (writing) return;
    _history++;
    selected = t;
    messages = [];
    receipts = [];
    pending = null;
    lastReceipt = null;
    marker = null;
    storageReady = false;
    eligible = false;
    cursor = null;
    historyError = null;
    loadingHistory = false;
    loadingOlder = false;
    refreshing = false;
    changed();
    if (t != null) await refresh();
  }

  Future<void> refresh({bool older = false, bool quiet = false}) async {
    if (!ready ||
        selected == null ||
        older && cursor == null ||
        loadingOlder ||
        loadingHistory ||
        refreshing) {
      return;
    }
    final epoch = _scope,
        seq = ++_history,
        b = brand!.id,
        id = selected!.id,
        key = markerKey;
    bool valid() => _valid(epoch) && seq == _history && selected?.id == id;
    refreshing = true;
    if (older) {
      loadingOlder = true;
    } else if (!quiet) {
      loadingHistory = true;
    }
    if (!quiet) historyError = null;
    changed();
    try {
      final h = await api.history(
        session,
        b,
        id,
        cursor: older ? cursor : null,
      );
      if (!valid()) return;
      final unique = <String, InboxMessage>{
        if (older)
          for (final m in h.items) m.id: m,
        for (final m in messages) m.id: m,
        if (!older)
          for (final m in h.items) m.id: m,
      };
      messages = unique.values.toList()
        ..sort((a, b) {
          final d = (a.date ?? DateTime(1970)).compareTo(
            b.date ?? DateTime(1970),
          );
          return d != 0 ? d : a.id.compareTo(b.id);
        });
      if (older || messages.length <= 50) cursor = h.cursor;
      receipts = h.receipts;
      pending = h.pending;
      eligible = h.canReply;
      if (!older) {
        try {
          final storedMarker = await markers.read(key);
          if (!valid()) return;
          marker = storedMarker;
          if (marker != null) {
            final found = await api.receipt(session, b, id, marker!);
            if (!valid()) return;
            if (found != null) {
              lastReceipt = found;
              if (found.state == 'confirmed' &&
                  !_attachmentOps.contains(found.id)) {
                drafts.remove(draftKey);
              }
              if (!found.unresolved) {
                await markers.clear(key);
                if (!valid()) return;
                marker = null;
                _attachmentOps.remove(found.id);
              } else {
                pending = found;
              }
            }
          }
          storageReady = true;
        } catch (_) {
          if (!valid()) return;
          storageReady = false;
        }
      }
      historyError = null;
    } catch (e) {
      if (valid()) {
        _failure(e, history: true);
        eligible = false;
      }
    } finally {
      if (valid()) {
        loadingHistory = false;
        loadingOlder = false;
        refreshing = false;
        changed();
      }
    }
  }

  Future<void> patch(JsonMap data) async {
    if (writing || selected == null || !ready) return;
    // Explicit edits supersede a quiet background refresh.
    _history++;
    refreshing = false;
    loadingHistory = false;
    loadingOlder = false;
    final epoch = _scope, id = selected!.id, b = brand!.id;
    writing = true;
    changed();
    try {
      await api.patch(session, b, id, data);
      if (!_valid(epoch) || selected?.id != id) return;
      selected = InboxThread({
        ...selected!.raw,
        if (data.containsKey('status')) 'status': data['status'],
        if (data.containsKey('notes')) 'notes': data['notes'],
        if (data.containsKey('stage')) 'pipeline_stage': data['stage'],
        if (data.containsKey('tags')) 'tags': data['tags'],
        if (data['markRead'] == true) 'unread_count': 0,
      });
      await load(quiet: true);
      await refresh(quiet: true);
    } catch (e) {
      if (_valid(epoch)) _failure(e, history: true);
    } finally {
      if (_valid(epoch)) {
        writing = false;
        changed();
      }
    }
  }

  Future<void> review() async {
    if (writing ||
        refreshing ||
        !ready ||
        selected == null ||
        pending?.state == 'pending') {
      return;
    }
    final op = pending?.id ?? marker;
    if (op == null) return;
    final epoch = _scope, b = brand!.id, id = selected!.id, key = markerKey;
    writing = true;
    changed();
    try {
      final r = await api.close(session, b, id, op);
      if (!_valid(epoch) || selected?.id != id) return;
      lastReceipt = r;
      if (!r.unresolved) {
        if (marker == op) {
          await markers.clear(key);
          if (!_valid(epoch)) return;
          marker = null;
        }
        pending = null;
        // Never leave potentially transmitted text ready for accidental resend.
        if (!_attachmentOps.remove(op)) drafts.remove(draftKey);
      }
    } catch (e) {
      if (_valid(epoch)) _failure(e, history: true);
    } finally {
      if (_valid(epoch)) {
        writing = false;
        changed();
      }
    }
    if (_valid(epoch) && selected?.id == id) await refresh();
  }

  Future<bool> send(String text) async {
    text = text.trim();
    if (text.isEmpty || text.length > 4096) return false;
    return _sendOperation((b, id, op) => api.reply(session, b, id, op, text));
  }

  /// Uses the identical per-thread marker, writing gate and receipt review as
  /// text. Scope captured at picker time; if switched while choosing the file,
  /// the former recipient cannot silently become the new destination.
  Future<bool> sendAttachment(
    NativeMediaDraft draft, {
    required String expectedBrand,
    required String expectedConversation,
  }) async {
    if (brand?.id != expectedBrand || selected?.id != expectedConversation) {
      return false;
    }
    return _sendOperation(
      (b, id, op) => media.send(session, b, id, op, draft),
      attachment: true,
    );
  }

  Future<bool> _sendOperation(
    Future<ReplyReceipt> Function(String brand, String id, String op)
    dispatch, {
    bool attachment = false,
  }) async {
    if (!canSend) return false;
    final epoch = _scope, id = selected!.id, b = brand!.id, key = markerKey;
    final rng = Random.secure(),
        op = List.generate(
          16,
          (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
    if (attachment) _attachmentOps.add(op);
    writing = true;
    lastReceipt = null;
    changed();
    var confirmed = false;
    try {
      await markers.write(key, op);
      if (!_valid(epoch) || selected?.id != id) return false;
      marker = op;
      final r = await dispatch(b, id, op);
      if (!_valid(epoch) || selected?.id != id) return false;
      lastReceipt = r;
      if (r.unresolved) {
        pending = r;
      } else {
        await markers.clear(key);
        if (!_valid(epoch)) return false;
        marker = null;
        _attachmentOps.remove(op);
      }
      confirmed = r.state == 'confirmed';
      if (confirmed && !attachment) drafts.remove(draftKey);
    } catch (e) {
      if (_valid(epoch)) {
        _failure(e, history: true);
        storageReady = false;
      }
      // A marker that was written remains authoritative until receipt/review.
      if (marker != op) _attachmentOps.remove(op);
    } finally {
      if (_valid(epoch)) {
        writing = false;
        changed();
      }
    }
    if (_valid(epoch) && selected?.id == id) {
      await refresh(quiet: true);
      await load(quiet: true);
    }
    return confirmed ||
        (attachment &&
            _valid(epoch) &&
            selected?.id == id &&
            lastReceipt?.id == op &&
            lastReceipt?.state == 'confirmed');
  }

  @override
  void dispose() {
    _dead = true;
    _scope++;
    super.dispose();
  }
}
