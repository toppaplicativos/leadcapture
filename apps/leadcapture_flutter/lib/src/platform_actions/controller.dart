import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../backend.dart';
import '../workspace/api.dart';
import '../orders/operations.dart' show OrderOperationMarker;
import 'api.dart';

class SecureTaskMarker implements OrderOperationMarker {
  const SecureTaskMarker();
  static const storage = FlutterSecureStorage();
  String key(Session s, String b) {
    final u = str(s.user['id']);
    if (u.isEmpty || b.isEmpty) throw StateError('Identidade indisponível');
    return 'native-task-op:${Uri.encodeComponent(u)}:${Uri.encodeComponent(b)}';
  }

  @override
  Future<String?> read(Session s, String b) => storage.read(key: key(s, b));
  @override
  Future<void> put(Session s, String b, String id) =>
      storage.write(key: key(s, b), value: id);
  @override
  Future<void> clear(Session s, String b) => storage.delete(key: key(s, b));
}

class TaskController extends ChangeNotifier {
  TaskController(this.session, this.brand, this.api, this.marker);
  final Session session;
  final String brand;
  final PlatformActionsBackend api;
  final OrderOperationMarker marker;
  List<PlatformTask> items = [];
  PlatformTask? selected;
  TaskSnapshot? snapshot;
  String filter = 'open', search = '';
  String? pending, error;
  bool loading = true,
      busy = false,
      blocked = false,
      stale = false,
      dead = false,
      expired = false;
  int _request = 0;
  bool get editable =>
      !loading &&
      !busy &&
      !blocked &&
      !expired &&
      !stale &&
      pending == null &&
      snapshot?.enabled == true;
  void changed() {
    if (!dead) notifyListeners();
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

  Future<void> initialize() async {
    loading = true;
    changed();
    try {
      pending = await marker.read(session, brand);
      if (pending != null && !RegExp(r'^[a-f0-9]{32}$').hasMatch(pending!)) {
        throw StateError('Marcador inválido.');
      }
    } catch (_) {
      blocked = true;
      error =
          'Recuperação segura indisponível. As tarefas ficam somente para consulta.';
    }
    if (dead) return;
    loading = false;
    if (pending != null && !blocked) await recover(refresh: false);
    if (!dead && !expired) await load(clear: true);
  }

  Future<void> load({bool append = false, bool clear = false}) async {
    if (dead || busy || expired || append && loading) return;
    final n = ++_request;
    final offset = append ? items.length : 0;
    loading = true;
    if (clear) {
      items = [];
      selected = null;
      snapshot = null;
    }
    changed();
    try {
      final result = await api.list(
        session,
        brand,
        filter: filter,
        search: search,
        offset: offset,
      );
      if (dead || n != _request) return;
      items = [
        ...{
          if (append)
            for (final t in items) t.id: t,
          for (final t in result.items) t.id: t,
        }.values,
      ];
      selected = selected == null
          ? null
          : items.where((t) => t.id == selected!.id).firstOrNull;
      snapshot = result;
      stale = false;
      if (pending == null && !blocked) error = null;
    } catch (e) {
      if (!dead && n == _request) {
        error = message(e);
        stale = items.isNotEmpty;
      }
    } finally {
      if (!dead && n == _request) {
        loading = false;
        changed();
      }
    }
  }

  void choose(PlatformTask? t) {
    if (!busy) {
      selected = t;
      changed();
    }
  }

  String operation() => List.generate(
    16,
    (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  Future<void> transition(PlatformTask task, String target, String note) async {
    if (!editable ||
        selected?.id != task.id ||
        selected?.revision != task.revision) {
      return;
    }
    busy = true;
    error = null;
    changed();
    try {
      final old = await marker.read(session, brand);
      if (old != null) {
        pending = old;
        throw const ApiFailure('Existe uma tentativa aguardando confirmação.');
      }
      final op = operation();
      try {
        await marker.put(session, brand, op);
      } catch (_) {
        blocked = true;
        throw const ApiFailure(
          'Não foi possível proteger a tentativa. Nenhuma alteração foi enviada.',
        );
      }
      pending = op;
      changed();
      final r = await api.transition(session, brand, task, target, note, op);
      await accept(r);
    } catch (e) {
      error = message(e);
      if (pending != null && !expired) {
        error =
            'Alteração não confirmada. Consulte o recibo antes de continuar.';
      }
      rethrow;
    } finally {
      busy = false;
      changed();
      if (!dead && !expired && pending == null) await load();
    }
  }

  Future<void> accept(TaskReceipt r) async {
    if (r.operationId != pending) throw const ApiFailure('Recibo divergente.');
    if (r.state == 'unknown') {
      error =
          'A operação ainda não apareceu no servidor. Consulte novamente ou encerre a tentativa sem registro.';
      return;
    }
    await marker.clear(session, brand);
    pending = null;
    error = null;
  }

  Future<void> recover({bool retire = false, bool refresh = true}) async {
    final op = pending;
    if (busy || blocked || op == null) return;
    busy = true;
    changed();
    try {
      final r = await api.recover(session, brand, op, retire: retire);
      await accept(r);
    } catch (e) {
      error = message(e);
    } finally {
      busy = false;
      changed();
      if (refresh && !dead && !expired) await load();
    }
  }

  @override
  void dispose() {
    dead = true;
    _request++;
    super.dispose();
  }
}
