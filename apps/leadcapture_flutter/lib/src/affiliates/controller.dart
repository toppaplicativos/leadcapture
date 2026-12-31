import 'package:flutter/foundation.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';

class AffiliateController extends ChangeNotifier {
  AffiliateController(this.session, this.workspace, this.api);
  final Session session;
  final WorkspaceBackend workspace;
  final AffiliateBackend api;
  BrandChoice? brand;
  List<BrandChoice> brands = [];
  WorkspaceAccess? access;
  AffiliateSummary? summary;
  AffiliatePageData? snapshot;
  List<AffiliateItem> items = [];
  AffiliateDetail? detail;
  String kind = 'network', disposition = 'needs_review', note = '';
  String? error, info;
  JsonMap? pending;
  bool initializing = true,
      loading = false,
      opening = false,
      writing = false,
      dirty = false,
      expired = false,
      stale = false;
  int offset = 0, _epoch = 0, _request = 0, _detail = 0;
  bool _dead = false;
  bool get ready =>
      !initializing &&
      !expired &&
      brand != null &&
      access?.brandActive == true &&
      access?.maintenance == false &&
      access?.allows('affiliates') == true;
  bool get editable =>
      ready &&
      !stale &&
      !opening &&
      !writing &&
      pending == null &&
      detail?.reviewEnabled == true;
  bool get blocked => dirty || writing || pending != null;
  bool valid(int e) => !_dead && _epoch == e;
  void changed() {
    if (!_dead) notifyListeners();
  }

  String message(Object e) {
    if (e is ApiFailure && e.status == 401) {
      expired = true;
      items = [];
      detail = null;
      summary = null;
      snapshot = null;
    }
    return e is ApiFailure ? e.message : 'Não foi possível confirmar os dados.';
  }

  Future<void> initialize([BrandChoice? choice]) async {
    if (blocked) return;
    final e = ++_epoch;
    _request++;
    _detail++;
    initializing = true;
    loading = false;
    opening = false;
    summary = null;
    snapshot = null;
    items = [];
    detail = null;
    kind = 'network';
    offset = 0;
    brand = null;
    access = null;
    error = null;
    info = null;
    stale = false;
    changed();
    try {
      final set = await workspace.brands(session);
      if (!valid(e)) return;
      brands = set.items;
      final b = brands
          .where((x) => x.available && x.id == (choice?.id ?? set.activeId))
          .firstOrNull;
      if (b == null) {
        error = 'Selecione uma organização ativa.';
        return;
      }
      if (choice != null) await workspace.activateBrand(session, b.id);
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
    if (valid(e) && ready) {
      await refresh();
    }
  }

  Future<void> refresh() async {
    if (!ready || loading || writing) return;
    final e = _epoch, b = brand!.id;
    loading = true;
    error = null;
    changed();
    try {
      final out = await api.summary(session, b);
      if (valid(e)) summary = out;
    } catch (x) {
      if (valid(e)) {
        summary = null;
        error = message(x);
      }
    } finally {
      if (valid(e)) {
        loading = false;
        changed();
      }
    }
    if (valid(e) && ready) await load();
  }

  Future<void> load({bool append = false}) async {
    if (!ready || loading || writing) return;
    final e = _epoch, r = ++_request, k = kind, b = brand!.id;
    loading = true;
    error = null;
    changed();
    try {
      final out = await api.list(session, b, k, append ? offset : 0);
      if (!valid(e) || r != _request) return;
      items = append
          ? [
              ...items,
              ...out.items.where((i) => !items.any((x) => x.id == i.id)),
            ]
          : out.items;
      offset = (append ? offset : 0) + out.items.length;
      snapshot = out;
      stale = false;
    } catch (x) {
      if (valid(e) && r == _request) {
        stale = true;
        error = message(x);
      }
    } finally {
      if (valid(e) && r == _request) {
        loading = false;
        changed();
      }
    }
  }

  Future<void> selectKind(String k) async {
    if (blocked || k == kind || !affiliateKinds.containsKey(k)) return;
    _request++;
    _detail++;
    kind = k;
    loading = false;
    opening = false;
    items = [];
    snapshot = null;
    detail = null;
    offset = 0;
    error = null;
    info = null;
    changed();
    await load();
  }

  Future<void> open(AffiliateItem item) async {
    if (!ready || blocked) return;
    final e = _epoch, d = ++_detail;
    opening = true;
    detail = null;
    error = null;
    info = null;
    changed();
    try {
      final out = await api.detail(session, brand!.id, item.kind, item.id);
      if (valid(e) && d == _detail) {
        detail = out;
        disposition = out.review?.disposition ?? 'needs_review';
        note = out.review?.note ?? '';
        dirty = false;
      }
    } catch (x) {
      if (valid(e) && d == _detail) error = message(x);
    } finally {
      if (valid(e) && d == _detail) {
        opening = false;
        changed();
      }
    }
  }

  void edit({String? disposition, String? note}) {
    if (!editable) return;
    if (disposition != null && reviewDispositions.containsKey(disposition)) {
      this.disposition = disposition;
    }
    if (note != null) this.note = note;
    dirty = true;
    info = null;
    changed();
  }

  void close({bool discard = false}) {
    if (writing || pending != null || dirty && !discard) return;
    _detail++;
    detail = null;
    opening = false;
    dirty = false;
    error = null;
    info = null;
    changed();
  }

  Future<void> save() async {
    final d = detail;
    if (!editable ||
        !dirty ||
        d == null ||
        note.trim().isEmpty ||
        note.length > 400) {
      return;
    }
    pending = {
      'kind': d.entityKind,
      'id': d.item.id,
      'entity_revision': d.entityRevision,
      'revision': d.review?.revision ?? 0,
      'operation_id': affiliateOperation(),
      'confirm': true,
      'disposition': disposition,
      'note': note.trim(),
    };
    await _submit();
  }

  Future<void> _submit({bool check = false}) async {
    final body = pending, d = detail;
    if (body == null || d == null || writing || !ready) return;
    final e = _epoch, b = brand!.id;
    writing = true;
    error = null;
    info = null;
    changed();
    try {
      AffiliateReviewReceipt? result;
      if (check) {
        result = await api.receipt(session, b, body['operation_id'] as String);
        if (result == null) {
          if (valid(e)) {
            info =
                'Nenhum recibo confirmado. Repita a mesma operação se necessário.';
          }
          return;
        }
      } else {
        try {
          result = await api.save(session, b, body);
        } on ApiFailure catch (x) {
          if (x.status != null && x.status! >= 400 && x.status! < 500) {
            if (valid(e)) {
              pending = null;
              error = message(x);
            }
            return;
          }
          rethrow;
        }
      }
      if (!valid(e)) return;
      if (result.operation != body['operation_id'] ||
          result.kind != body['kind'] ||
          result.id != body['id'] ||
          result.revision != (body['revision'] as int) + 1) {
        throw const ApiFailure('Recibo incompatível.');
      }
      final current = await api.detail(session, b, d.item.kind, d.item.id);
      if (!valid(e)) return;
      if ((current.review?.revision ?? 0) < result.revision) {
        throw const ApiFailure('Versão não confirmada.');
      }
      detail = current;
      note = current.review!.note;
      disposition = current.review!.disposition;
      dirty = false;
      pending = null;
      info =
          'Anotação interna salva. Nenhuma aprovação, pagamento ou mensagem foi executada.';
    } catch (x) {
      if (valid(e)) {
        error = message(x);
        if (!expired) {
          info = 'Registro ainda não confirmado. Consulte o recibo.';
        }
      }
    } finally {
      if (valid(e)) {
        writing = false;
        changed();
      }
    }
  }

  Future<void> reconcile() => _submit(check: true);
  Future<void> retry() => _submit();
  @override
  void dispose() {
    _dead = true;
    _epoch++;
    super.dispose();
  }
}
