import 'package:flutter/foundation.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';

class NotificationsController extends ChangeNotifier {
  NotificationsController(this.session, this.workspace, this.api);
  final Session session;
  final WorkspaceBackend workspace;
  final NotificationsBackend api;
  BrandChoice? brand;
  List<BrandChoice> brands = [];
  WorkspaceAccess? access;
  NoticeSnapshot? snapshot;
  List<Notice> items = [];
  Notice? selected;
  String filter = 'all', search = '', category = '';
  String? error;
  bool initializing = true,
      loading = false,
      writing = false,
      expired = false,
      stale = false;
  bool _dead = false;
  int _epoch = 0, _request = 0;
  bool get ready =>
      !initializing &&
      !expired &&
      brand != null &&
      access?.brandActive == true &&
      access?.maintenance == false;
  bool get editable =>
      ready &&
      !loading &&
      !writing &&
      !stale &&
      snapshot?.mutationEnabled == true;
  bool _valid(int e) => !_dead && e == _epoch;
  void changed() {
    if (!_dead) notifyListeners();
  }

  String message(Object e) {
    if (e is ApiFailure && e.status == 401) {
      expired = true;
      items = [];
      selected = null;
      snapshot = null;
    }
    return e is ApiFailure
        ? e.message
        : 'Não foi possível confirmar a operação.';
  }

  Future<void> initialize([BrandChoice? choice]) async {
    if (writing) return;
    final e = ++_epoch;
    _request++;
    initializing = true;
    loading = false;
    stale = false;
    brand = null;
    access = null;
    items = [];
    selected = null;
    snapshot = null;
    error = null;
    search = '';
    filter = 'all';
    category = '';
    changed();
    try {
      final set = await workspace.brands(session);
      if (!_valid(e)) return;
      brands = set.items;
      final b = brands
          .where((x) => x.available && x.id == (choice?.id ?? set.activeId))
          .firstOrNull;
      if (b == null) {
        error = 'Selecione uma organização ativa.';
        return;
      }
      if (choice != null) await workspace.activateBrand(session, b.id);
      final permissions = await workspace.access(session, b.id);
      if (!_valid(e)) return;
      brand = b;
      access = permissions;
    } catch (e2) {
      if (_valid(e)) error = message(e2);
    } finally {
      if (_valid(e)) {
        initializing = false;
        changed();
      }
    }
    if (_valid(e) && ready) await load(clear: true);
  }

  Future<void> load({
    bool append = false,
    bool clear = false,
    bool quiet = false,
  }) async {
    if (!ready || writing || append && loading) return;
    final b = brand!.id, e = _epoch, n = ++_request;
    final old = snapshot;
    if (append && old?.next == null) return;
    loading = true;
    error = null;
    if (clear) {
      items = [];
      selected = null;
      snapshot = null;
      stale = false;
    }
    changed();
    try {
      final result = await api.list(
        session,
        b,
        filter: filter,
        search: search,
        category: category,
        cursor: append ? old!.next : null,
      );
      if (!_valid(e) || n != _request) return;
      final nextItems = <String, Notice>{
        if (append)
          for (final item in items) item.key: item,
        for (final item in result.items) item.key: item,
      };
      items = nextItems.values.toList();
      selected = selected == null ? null : nextItems[selected!.key];
      snapshot = result;
      stale = false;
    } catch (x) {
      if (_valid(e) && n == _request) {
        error = message(x);
        stale = items.isNotEmpty;
      }
    } finally {
      if (_valid(e) && n == _request) {
        loading = false;
        changed();
      }
    }
  }

  void choose(Notice? notice) {
    if (!writing) {
      selected = notice;
      changed();
    }
  }

  Future<void> change(Notice notice, String action) async {
    if (!editable || !items.any((x) => x.key == notice.key)) return;
    final e = _epoch, b = brand!.id;
    writing = true;
    error = null;
    changed();
    try {
      await api.change(session, b, notice, action);
    } catch (x) {
      if (_valid(e)) {
        error = message(x);
        stale = true;
      }
      rethrow;
    } finally {
      if (_valid(e)) {
        writing = false;
        changed();
        if (ready) await load();
      }
    }
  }

  Future<int?> markAll(String brandId, String before) async {
    if (!editable || brand?.id != brandId) return null;
    final e = _epoch;
    writing = true;
    error = null;
    changed();
    try {
      return await api.readAll(session, brandId, before);
    } catch (x) {
      if (_valid(e)) {
        error = message(x);
        stale = true;
      }
      rethrow;
    } finally {
      if (_valid(e)) {
        writing = false;
        changed();
        if (ready) await load();
      }
    }
  }

  @override
  void dispose() {
    _dead = true;
    _epoch++;
    _request++;
    super.dispose();
  }
}
