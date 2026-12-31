import 'dart:math';
import 'package:flutter/foundation.dart';
import '../backend.dart';
import '../workspace/api.dart';
import '../orders/operations.dart' show OrderOperationMarker;
import 'api.dart';

class InventoryController extends ChangeNotifier {
  InventoryController(this.session, this.workspace, this.api, this.marker);
  final Session session;
  final WorkspaceBackend workspace;
  final InventoryBackend api;
  final OrderOperationMarker marker;
  List<BrandChoice> brands = [];
  BrandChoice? brand;
  WorkspaceAccess? access;
  JsonMap? snapshot, detail, history, expeditions, quote, receipt;
  String? selected, error, detailError, sectionError, pending, notice;
  String search = '', status = '';
  int page = 1,
      historyPage = 1,
      expeditionPage = 1,
      tab = 0,
      _epoch = 0,
      _list = 0,
      _detail = 0,
      _section = 0;
  bool initializing = true,
      loading = false,
      detailLoading = false,
      sectionLoading = false,
      expired = false,
      busy = false,
      storageReady = false,
      _dead = false;
  bool get ready =>
      !initializing &&
      !expired &&
      brand != null &&
      access?.brandActive == true &&
      access?.maintenance == false &&
      access?.modules['catalog'] == true;
  bool get canWrite =>
      ready &&
      storageReady &&
      detail?['editable'] == true &&
      !busy &&
      pending == null &&
      selected != null;
  bool valid(int e) => !_dead && e == _epoch;
  void change() {
    if (!_dead) notifyListeners();
  }

  String message(Object x) {
    if (x is ApiFailure && x.status == 401) {
      expired = true;
      snapshot = null;
      detail = null;
      history = null;
      expeditions = null;
      quote = null;
      selected = null;
    }
    return x is ApiFailure
        ? x.message
        : 'Não foi possível confirmar a operação.';
  }

  Future<void> initialize([BrandChoice? next]) async {
    if (busy) return;
    final e = ++_epoch;
    _list++;
    _detail++;
    _section++;
    initializing = true;
    loading = false;
    detailLoading = false;
    sectionLoading = false;
    storageReady = false;
    brand = null;
    access = null;
    snapshot = null;
    detail = null;
    history = null;
    expeditions = null;
    quote = null;
    receipt = null;
    selected = null;
    error = null;
    detailError = null;
    sectionError = null;
    pending = null;
    notice = null;
    search = '';
    status = '';
    page = 1;
    historyPage = 1;
    expeditionPage = 1;
    tab = 0;
    change();
    try {
      final list = await workspace.brands(session);
      if (!valid(e)) return;
      brands = list.items;
      final b = brands
          .where((x) => x.available && x.id == (next?.id ?? list.activeId))
          .firstOrNull;
      if (b == null) {
        error = 'Selecione uma organização ativa.';
        return;
      }
      if (next != null) await workspace.activateBrand(session, b.id);
      final a = await workspace.access(session, b.id);
      if (!valid(e)) return;
      brand = b;
      access = a;
      try {
        final p = await marker.read(session, b.id);
        if (!valid(e)) return;
        pending = p;
        storageReady = true;
      } catch (_) {
        notice = 'Armazenamento seguro indisponível. Alterações bloqueadas.';
      }
    } catch (x) {
      if (valid(e)) error = message(x);
    } finally {
      if (valid(e)) {
        initializing = false;
        change();
      }
    }
    if (valid(e) && ready) await load();
  }

  Future<void> filter({String? query, String? state, int? next}) async {
    if (busy) return;
    search = query ?? search;
    status = state ?? status;
    page = next ?? 1;
    snapshot = null;
    closeDetail();
    await load();
  }

  void closeDetail() {
    if (busy) return;
    _detail++;
    selected = null;
    detail = null;
    quote = null;
    detailError = null;
    detailLoading = false;
    change();
  }

  Future<void> load() async {
    if (!ready) return;
    final e = _epoch, n = ++_list, b = brand!.id;
    loading = true;
    error = null;
    change();
    try {
      final d = await api.get(session, b, '', {
        'q': search,
        'status': status,
        'page': '$page',
      });
      if (!valid(e) || n != _list) return;
      if (d['brand_id'] != b ||
          str(d['page']) != '$page' ||
          d['items'] is! List) {
        throw const ApiFailure('Consulta não confirmada.');
      }
      snapshot = d;
    } catch (x) {
      if (valid(e) && n == _list) {
        snapshot = null;
        detail = null;
        selected = null;
        quote = null;
        error = message(x);
      }
    } finally {
      if (valid(e) && n == _list) {
        loading = false;
        change();
      }
    }
  }

  Future<void> select(String id, {bool recovered = false}) async {
    if (!ready ||
        (!recovered &&
            !objects(snapshot?['items']).any((x) => x['id'] == id)) ||
        !RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(id)) {
      return;
    }
    final e = _epoch, n = ++_detail, b = brand!.id;
    selected = id;
    detail = null;
    quote = null;
    detailError = null;
    detailLoading = true;
    change();
    try {
      final d = await api.get(session, b, '/products/$id');
      if (!valid(e) || n != _detail) return;
      if (d['brand_id'] != b ||
          object(d['product'])['id'] != id ||
          d['movements'] is! List ||
          d['reservations'] is! List) {
        throw const ApiFailure('Ficha não confirmada.');
      }
      detail = d;
    } catch (x) {
      if (valid(e) && n == _detail) detailError = message(x);
    } finally {
      if (valid(e) && n == _detail) {
        detailLoading = false;
        change();
      }
    }
  }

  Future<void> switchTab(int t) async {
    if (busy || t < 0 || t > 2) return;
    tab = t;
    closeDetail();
    change();
    if (t > 0) await loadSection(t);
  }

  Future<void> loadSection(int t, {int? next}) async {
    if (!ready || t < 1 || t > 2) return;
    if (t == 1) {
      historyPage = next ?? historyPage;
    } else {
      expeditionPage = next ?? expeditionPage;
    }
    final p = t == 1 ? historyPage : expeditionPage,
        e = _epoch,
        n = ++_section,
        b = brand!.id;
    sectionLoading = true;
    sectionError = null;
    if (t == 1) {
      history = null;
    } else {
      expeditions = null;
    }
    change();
    try {
      final d = await api.get(
        session,
        b,
        t == 1 ? '/movements' : '/expeditions',
        {'page': '$p'},
      );
      if (!valid(e) || n != _section || tab != t) return;
      if (d['brand_id'] != b || str(d['page']) != '$p' || d['items'] is! List) {
        throw const ApiFailure('Consulta não confirmada.');
      }
      if (t == 1) {
        history = d;
      } else {
        expeditions = d;
      }
    } catch (x) {
      if (valid(e) && n == _section && tab == t) sectionError = message(x);
    } finally {
      if (valid(e) && n == _section) {
        sectionLoading = false;
        change();
      }
    }
  }

  Future<void> refresh() async {
    if (tab != 0) {
      await loadSection(tab);
      return;
    }
    final id = selected;
    await load();
    if (id != null && ready) await select(id, recovered: true);
  }

  Future<JsonMap?> review(JsonMap movement) async {
    if (!canWrite) return null;
    final e = _epoch, b = brand!.id, id = selected!;
    busy = true;
    notice = null;
    quote = null;
    change();
    try {
      final d = await api.post(session, b, '/products/$id/quote', movement);
      if (!valid(e) || selected != id) return null;
      final q = object(d['quote']);
      if (d['brand_id'] != b ||
          q['product_id'] != id ||
          q['action'] != movement['action'] ||
          q['quantity'] != movement['quantity'] ||
          q['reason'] != movement['reason'] ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(str(q['revision']))) {
        throw const ApiFailure('Cotação não confirmada.');
      }
      final before = object(q['before']), after = object(q['after']);
      if (![before, after].every(
            (v) =>
                v['current'] is int &&
                v['reserved'] is int &&
                v['available'] is int &&
                v['current'] >= 0 &&
                v['reserved'] >= 0 &&
                v['available'] >= 0 &&
                v['current'] - v['reserved'] == v['available'],
          ) ||
          before['reserved'] != after['reserved']) {
        throw const ApiFailure('Saldo não confirmado.');
      }
      final expected = switch (str(movement['action'])) {
        'entry' => (before['current'] as int) + (movement['quantity'] as int),
        'exit' => (before['current'] as int) - (movement['quantity'] as int),
        'count' => movement['quantity'],
        _ => null,
      };
      if (after['current'] != expected) {
        throw const ApiFailure('Movimento divergente da revisão.');
      }
      quote = q;
      return q;
    } catch (x) {
      if (valid(e)) notice = message(x);
      return null;
    } finally {
      if (valid(e)) {
        busy = false;
        change();
      }
    }
  }

  Future<void> apply(JsonMap movement, JsonMap reviewed) async {
    if (!canWrite ||
        selected != reviewed['product_id'] ||
        quote == null ||
        quote!['revision'] != reviewed['revision'] ||
        quote!['action'] != movement['action'] ||
        quote!['quantity'] != movement['quantity'] ||
        quote!['reason'] != movement['reason']) {
      return;
    }
    final e = _epoch, b = brand!.id, id = selected!;
    busy = true;
    notice = null;
    receipt = null;
    change();
    try {
      pending = await marker.read(session, b);
      if (pending != null) {
        notice = 'Verifique a tentativa anterior.';
        return;
      }
      final r = Random.secure(),
          op = List.generate(
            16,
            (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
          ).join();
      await marker.put(session, b, op);
      pending = op;
      final d = await api.post(session, b, '/products/$id/move', {
        'operation_id': op,
        'revision': reviewed['revision'],
        'movement': movement,
        'confirm': true,
      });
      if (valid(e)) await finish(d, b, op);
    } catch (x) {
      if (valid(e)) notice = message(x);
    } finally {
      if (valid(e)) {
        busy = false;
        change();
      }
    }
  }

  Future<void> recover({bool retire = false}) async {
    if (!ready || busy || pending == null) return;
    final e = _epoch, b = brand!.id, op = pending!;
    busy = true;
    notice = null;
    receipt = null;
    change();
    try {
      final d = retire
          ? await api.post(session, b, '/receipts/$op/retire', {
              'confirm': true,
            })
          : await api.get(session, b, '/receipts/$op');
      if (valid(e)) await finish(d, b, op);
    } catch (x) {
      if (valid(e)) notice = message(x);
    } finally {
      if (valid(e)) {
        busy = false;
        change();
      }
    }
  }

  Future<void> finish(JsonMap d, String b, String op) async {
    if (d['brand_id'] != b) {
      throw const ApiFailure('Organização não confirmada.');
    }
    if (d['receipt'] == null) {
      notice = 'Ainda sem confirmação. Consulte ou encerre a tentativa.';
      return;
    }
    final r = object(d['receipt']), pid = str(r['product_id']);
    if (r['operation_id'] != op ||
        !['confirmed', 'retired'].contains(r['state']) ||
        (r['state'] == 'confirmed' &&
            !RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(pid))) {
      throw const ApiFailure('Recibo não confirmado.');
    }
    if (await marker.read(session, b) != op) {
      throw const ApiFailure('A confirmação local mudou.');
    }
    await marker.clear(session, b);
    pending = null;
    receipt = r;
    quote = null;
    notice = r['state'] == 'confirmed'
        ? 'Movimentação confirmada. Reservas preservadas.'
        : 'Tentativa encerrada sem movimento novo.';
    await load();
    if (r['state'] == 'confirmed' && ready) {
      tab = 0;
      await select(pid, recovered: true);
    }
  }

  @override
  void dispose() {
    _dead = true;
    _epoch++;
    super.dispose();
  }
}
