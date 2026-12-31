import 'dart:math';
import 'package:flutter/foundation.dart';
import '../backend.dart';
import '../workspace/api.dart';
import '../orders/operations.dart' show OrderOperationMarker;
import 'api.dart';

class CatalogController extends ChangeNotifier {
  CatalogController(this.session, this.workspace, this.api, this.marker);
  final Session session;
  final WorkspaceBackend workspace;
  final CatalogBackend api;
  final OrderOperationMarker marker;
  List<BrandChoice> brands = [];
  BrandChoice? brand;
  WorkspaceAccess? access;
  JsonMap? snapshot, detail;
  String? selected, error, detailError, pending, notice, receiptState;
  String search = '', status = '', type = '', category = '';
  int page = 1, _epoch = 0, _list = 0, _detail = 0;
  bool initializing = true,
      loading = false,
      detailLoading = false,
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
      snapshot?['mutation_enabled'] == true &&
      !busy &&
      pending == null;
  bool valid(int e) => !_dead && e == _epoch;
  void change() {
    if (!_dead) notifyListeners();
  }

  String message(Object e) {
    if (e is ApiFailure && e.status == 401) {
      expired = true;
      snapshot = null;
      detail = null;
      selected = null;
    }
    return e is ApiFailure
        ? e.message
        : 'Não foi possível confirmar a operação.';
  }

  Future<void> initialize([BrandChoice? next]) async {
    if (busy) return;
    final e = ++_epoch;
    _list++;
    _detail++;
    initializing = true;
    loading = false;
    detailLoading = false;
    storageReady = false;
    brand = null;
    access = null;
    snapshot = null;
    detail = null;
    selected = null;
    error = null;
    detailError = null;
    pending = null;
    notice = null;
    search = '';
    status = '';
    type = '';
    category = '';
    page = 1;
    change();
    try {
      final list = await workspace.brands(session);
      if (!valid(e)) return;
      brands = list.items;
      final b = brands
          .where((b) => b.available && b.id == (next?.id ?? list.activeId))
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
        notice = 'Armazenamento seguro indisponível. Edição bloqueada.';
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

  Future<void> filter({
    String? query,
    String? state,
    String? offer,
    String? group,
    int? next,
  }) async {
    search = query ?? search;
    status = state ?? status;
    type = offer ?? type;
    category = group ?? category;
    page = next ?? 1;
    snapshot = null;
    closeDetail();
    await load();
  }

  void closeDetail() {
    _detail++;
    selected = null;
    detail = null;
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
        'type': type,
        'category': category,
        'page': '$page',
      });
      if (!valid(e) || n != _list) return;
      if (d['brand_id'] != b ||
          str(d['page']) != '$page' ||
          d['products'] is! List ||
          d['categories'] is! List) {
        throw const ApiFailure('Consulta não confirmada.');
      }
      snapshot = d;
    } catch (x) {
      if (valid(e) && n == _list) {
        snapshot = null;
        closeDetail();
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
            !objects(snapshot?['products']).any((p) => p['id'] == id))) {
      return;
    }
    if (!RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(id)) return;
    final e = _epoch, n = ++_detail, b = brand!.id;
    selected = id;
    detail = null;
    detailError = null;
    detailLoading = true;
    change();
    try {
      final d = await api.get(session, b, '/$id');
      if (!valid(e) || n != _detail) return;
      if (d['brand_id'] != b || object(d['product'])['id'] != id) {
        throw const ApiFailure('Produto não confirmado.');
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

  Future<void> refresh() async {
    final id = selected;
    await load();
    if (id != null && ready) await select(id, recovered: true);
  }

  Future<void> save(JsonMap draft, {String? id, String? revision}) async {
    receiptState = null;
    if (!canWrite ||
        id != null &&
            (selected != id ||
                detail?['editable'] != true ||
                detail?['revision'] != revision)) {
      return;
    }
    final e = _epoch, b = brand!.id;
    busy = true;
    notice = null;
    receiptState = null;
    change();
    try {
      pending = await marker.read(session, b);
      if (pending != null) {
        notice = 'Verifique o rascunho anterior antes de salvar outro.';
        return;
      }
      final r = Random.secure(),
          op = List.generate(
            16,
            (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
          ).join();
      await marker.put(session, b, op);
      pending = op;
      final d = await api.post(session, b, '/drafts', {
        'operation_id': op,
        'product_id': id,
        'revision': revision,
        'draft': draft,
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
    receiptState = null;
    if (!ready || busy || pending == null) return;
    final e = _epoch, b = brand!.id, op = pending!;
    busy = true;
    notice = null;
    receiptState = null;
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
      notice =
          'Ainda sem confirmação. Não salve de novo; consulte ou encerre a tentativa.';
      return;
    }
    final receipt = object(d['receipt']), pid = str(receipt['product_id']);
    if (receipt['operation_id'] != op ||
        !['saved', 'retired'].contains(receipt['state']) ||
        (receipt['state'] == 'saved' &&
            !RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(pid))) {
      throw const ApiFailure('Recibo não confirmado.');
    }
    if (await marker.read(session, b) != op) {
      throw const ApiFailure('A confirmação local mudou.');
    }
    await marker.clear(session, b);
    pending = null;
    receiptState = str(receipt['state']);
    notice = receipt['state'] == 'saved'
        ? 'Rascunho salvo. Nenhuma publicação realizada.'
        : 'Tentativa encerrada sem novo produto.';
    await load();
    if (receipt['state'] == 'saved' && ready) {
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
