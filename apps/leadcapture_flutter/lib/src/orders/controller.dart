import 'package:flutter/foundation.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';

class OrdersController extends ChangeNotifier {
  OrdersController(this.session, this.workspace, this.api);
  final Session session;
  final WorkspaceBackend workspace;
  final OrdersBackend api;
  List<BrandChoice> brands = [];
  BrandChoice? brand;
  WorkspaceAccess? access;
  JsonMap? snapshot, detail;
  String? selected, error, detailError;
  String search = '', status = '', payment = '', paymentState = '';
  int days = 30, page = 1;
  bool initializing = true,
      loading = false,
      detailLoading = false,
      expired = false;
  int _epoch = 0, _list = 0, _detail = 0;
  bool _dead = false;
  bool get ready =>
      !initializing &&
      !expired &&
      brand != null &&
      access?.brandActive == true &&
      access?.maintenance == false &&
      access?.modules['catalog'] == true;
  bool valid(int e) => !_dead && e == _epoch;
  void changed() {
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
        : 'Não foi possível carregar os pedidos.';
  }

  Future<void> initialize([BrandChoice? next]) async {
    final e = ++_epoch;
    _list++;
    _detail++;
    initializing = true;
    brand = null;
    access = null;
    snapshot = null;
    detail = null;
    selected = null;
    error = null;
    detailError = null;
    loading = false;
    detailLoading = false;
    page = 1;
    search = '';
    status = '';
    payment = '';
    paymentState = '';
    changed();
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
    } catch (x) {
      if (valid(e)) error = message(x);
    } finally {
      if (valid(e)) {
        initializing = false;
        changed();
      }
    }
    if (valid(e) && ready) await load();
  }

  Future<void> filter({
    String? query,
    String? state,
    String? method,
    String? financial,
    int? period,
    int? nextPage,
  }) async {
    search = query ?? search;
    status = state ?? status;
    payment = method ?? payment;
    paymentState = financial ?? paymentState;
    days = period ?? days;
    page = nextPage ?? 1;
    snapshot = null;
    closeDetail();
    await load();
  }

  Future<void> load() async {
    if (!ready) return;
    final e = _epoch, n = ++_list, b = brand!.id;
    loading = true;
    error = null;
    changed();
    final q = {
      'search': search,
      'status': status,
      'payment': payment,
      'payment_state': paymentState,
      'days': '$days',
      'zone': 'America/Sao_Paulo',
      'page': '$page',
    };
    try {
      final d = await api.list(session, b, q);
      if (!valid(e) || n != _list) return;
      if (d['brand_id'] != b || d['page'].toString() != q['page']) {
        throw const ApiFailure('Consulta fora da organização.');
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
        changed();
      }
    }
  }

  Future<void> select(String id) async {
    if (!ready || !objects(snapshot?['orders']).any((o) => o['id'] == id)) {
      return;
    }
    final e = _epoch, n = ++_detail, b = brand!.id;
    selected = id;
    detail = null;
    detailError = null;
    detailLoading = true;
    changed();
    try {
      final d = await api.detail(session, b, id);
      if (!valid(e) || n != _detail) return;
      if (d['brand_id'] != b || object(d['order'])['id'] != id) {
        throw const ApiFailure('Pedido fora da organização.');
      }
      detail = d;
    } catch (x) {
      if (valid(e) && n == _detail) detailError = message(x);
    } finally {
      if (valid(e) && n == _detail) {
        detailLoading = false;
        changed();
      }
    }
  }

  void closeDetail() {
    _detail++;
    selected = null;
    detail = null;
    detailError = null;
    detailLoading = false;
    changed();
  }

  Future<void> refresh() async {
    final id = selected;
    closeDetail();
    await load();
    if (id != null) await select(id);
  }

  @override
  void dispose() {
    _dead = true;
    super.dispose();
  }
}
