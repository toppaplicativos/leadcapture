import 'package:flutter/foundation.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';

class CrmController extends ChangeNotifier {
  CrmController(this.session, this.workspace, this.api);
  final Session session;
  final WorkspaceBackend workspace;
  final CrmBackend api;
  List<BrandChoice> brands = [];
  BrandChoice? brand;
  WorkspaceAccess? access;
  LeadQuery query = const LeadQuery();
  LeadResult? result;
  LeadFacets? facets;
  JsonMap? stats;
  Lead? detail;
  String? detailId, error, detailError, notice;
  bool connecting = true,
      loading = false,
      detailLoading = false,
      writing = false,
      expired = false,
      uncertain = false;
  final selected = <String>{};
  int _scope = 0, _list = 0, _detail = 0, _metrics = 0;
  bool metricsLoading = false;
  bool _disposed = false;
  bool get allowed =>
      brand != null &&
      access?.brandActive == true &&
      access?.maintenance == false &&
      access?.modules['prospect_radar'] == true;
  bool get readOnly => access?.crmWrite == false;
  bool get canWrite =>
      allowed &&
      !readOnly &&
      !connecting &&
      !writing &&
      !uncertain &&
      !expired &&
      !loading &&
      !detailLoading &&
      !metricsLoading;
  bool get canSwitchBrand =>
      !connecting &&
      !writing &&
      !loading &&
      !detailLoading &&
      !metricsLoading &&
      !expired;
  bool get canImport => canWrite && access?.modules['lead_import'] == true;
  bool get canValidate => canWrite && access?.modules['whatsapp'] == true;
  void _emit() {
    if (!_disposed) notifyListeners();
  }

  bool _same(int g) => !_disposed && g == _scope;
  void _failure(Object e, {bool forDetail = false, bool mutation = false}) {
    if (e is ApiFailure &&
        (e.status == 401 || e.status == 403 || e.status == 402)) {
      expired = e.status == 401;
      access = null;
      result = null;
      detail = null;
      detailId = null;
      facets = null;
      stats = null;
      selected.clear();
      _scope++;
      _list++;
      _detail++;
      _metrics++;
      metricsLoading = false;
      connecting = false;
      loading = false;
      detailLoading = false;
      writing = false;
    }
    final message = e is ApiFailure
        ? e.message
        : 'Não foi possível concluir a solicitação.';
    if (!allowed || !forDetail) error = message;
    if (forDetail) {
      detailError = message;
    } else {
      error = message;
    }
    if (mutation) {
      uncertain = true;
      notice = 'Confira os dados atualizados antes de repetir uma alteração.';
    }
  }

  Future<void> initialize([BrandChoice? choice]) async {
    if (_disposed || writing) return;
    final g = ++_scope;
    _list++;
    _detail++;
    _metrics++;
    metricsLoading = false;
    connecting = true;
    loading = false;
    detailLoading = false;
    brand = null;
    access = null;
    query = const LeadQuery();
    result = null;
    facets = null;
    stats = null;
    detail = null;
    detailId = null;
    selected.clear();
    error = null;
    detailError = null;
    notice = null;
    uncertain = false;
    _emit();
    try {
      if (choice != null) {
        if (!choice.available || !brands.any((b) => b.id == choice.id)) {
          throw const ApiFailure('Organização indisponível.');
        }
        await workspace.activateBrand(session, choice.id);
      }
      final set = await workspace.brands(session);
      if (!_same(g)) return;
      brands = set.items;
      final found = brands
          .where(
            (b) =>
                b.available &&
                b.id == set.activeId &&
                (choice == null || b.id == choice.id),
          )
          .toList();
      if (found.length != 1) {
        if (choice != null) {
          throw const ApiFailure('Não foi possível confirmar a organização.');
        }
        return;
      }
      brand = found.single;
      final permissions = await workspace.access(session, brand!.id);
      if (!_same(g)) return;
      access = permissions;
      if (allowed) {
        await Future.wait([load(), metrics()]);
      }
    } catch (e) {
      if (_same(g)) _failure(e);
    } finally {
      if (_same(g)) {
        connecting = false;
        _emit();
      }
    }
  }

  Future<void> metrics() async {
    if (!allowed) return;
    final g = _scope, m = ++_metrics, b = brand!.id;
    metricsLoading = true;
    _emit();
    bool current() => _same(g) && m == _metrics;
    void readFailure(Object e) {
      if (current() && e is ApiFailure && [401, 402, 403].contains(e.status)) {
        _failure(e);
        _emit();
      }
    }

    Future<void> readFacets() async {
      try {
        final v = await api.facets(session, b);
        if (current()) {
          facets = v;
          _emit();
        }
      } catch (e) {
        readFailure(e);
      }
    }

    Future<void> readStats() async {
      try {
        final v = await api.stats(session, b);
        if (current()) {
          stats = v;
          _emit();
        }
      } catch (e) {
        readFailure(e);
      }
    }

    try {
      await Future.wait([readFacets(), readStats()]);
    } finally {
      if (current()) {
        metricsLoading = false;
        _emit();
      }
    }
  }

  Future<void> load([LeadQuery? next]) async {
    if (!allowed || writing || expired) return;
    if (next != null) {
      query = next;
      result = null;
    }
    final g = _scope, l = ++_list, b = brand!.id, q = query;
    loading = true;
    error = null;
    _emit();
    try {
      final v = await api.list(session, b, q);
      if (!_same(g) || l != _list) return;
      if (v.page > v.pages) {
        await load(q.withPage(v.pages));
        return;
      }
      result = v;
    } catch (e) {
      if (_same(g) && l == _list) _failure(e);
    } finally {
      if (_same(g) && l == _list) {
        loading = false;
        _emit();
      }
    }
  }

  Future<void> refresh() async {
    if (writing || !allowed) return;
    notice = null;
    await Future.wait([load(), metrics()]);
    if (detailId != null && allowed) await open(detailId!);
    if (error == null && detailError == null && result != null) {
      uncertain = false;
    }
    _emit();
  }

  Future<void> open(String id) async {
    if (!allowed || writing || id.isEmpty) return;
    final g = _scope, d = ++_detail, b = brand!.id;
    detailId = id;
    detail = null;
    detailError = null;
    detailLoading = true;
    _emit();
    try {
      final v = await api.detail(session, b, id);
      if (_same(g) && d == _detail) detail = v;
    } catch (e) {
      if (_same(g) && d == _detail) _failure(e, forDetail: true);
    } finally {
      if (_same(g) && d == _detail) {
        detailLoading = false;
        _emit();
      }
    }
  }

  void closeDetail() {
    if (writing) return;
    _detail++;
    detail = null;
    detailId = null;
    detailError = null;
    detailLoading = false;
    _emit();
  }

  void toggle(String id) {
    if (writing || !allowed || readOnly) return;
    if (!selected.remove(id)) {
      if (selected.length >= 500) {
        notice = 'Limite de 500 contatos por operação.';
      } else {
        selected.add(id);
      }
    }
    _emit();
  }

  void togglePage() {
    if (writing || !allowed || readOnly) return;
    final ids = result?.items.map((l) => l.id).toList() ?? [];
    if (ids.every(selected.contains)) {
      selected.removeAll(ids);
    } else {
      for (final id in ids) {
        if (selected.length >= 500 && !selected.contains(id)) {
          notice = 'Limite de 500 contatos por operação.';
          break;
        }
        selected.add(id);
      }
    }
    _emit();
  }

  void clearSelection() {
    if (!writing) {
      selected.clear();
      _emit();
    }
  }

  Future<bool> save(JsonMap patch) async {
    final id = detail?.id;
    if (!canWrite || id == null || patch.isEmpty) return false;
    return _mutation(() async {
      final updated = await api.save(session, brand!.id, id, patch);
      if (!_disposed) detail = updated;
      return 'Alterações salvas.';
    }, forDetail: true);
  }

  Future<bool> remove() async {
    final id = detail?.id;
    if (!canWrite || id == null) return false;
    return _mutation(() async {
      await api.remove(session, brand!.id, id);
      if (!_disposed) {
        selected.remove(id);
        detail = null;
        detailId = null;
      }
      return 'Registro removido.';
    }, forDetail: true);
  }

  Future<bool> bulk({JsonMap? patch}) async {
    if (!canWrite || selected.isEmpty) return false;
    final ids = selected.toList(growable: false);
    return _mutation(() async {
      final n = await api.bulk(session, brand!.id, ids, patch: patch);
      if (!_disposed) {
        selected.clear();
        if (ids.contains(detailId)) {
          detail = null;
          detailId = null;
        }
      }
      return '$n de ${ids.length} registros ${patch == null ? 'removidos' : 'atualizados'}.';
    });
  }

  Future<bool> validateWhatsApp() async {
    final id = detail?.id;
    if (!canValidate ||
        id == null ||
        detail!.phone.replaceAll(RegExp(r'\D'), '').length < 8) {
      return false;
    }
    return _mutation(
      () async {
        final b = brand!.id;
        final valid = await api.validateWhatsApp(session, b, id);
        final updated = await api.detail(session, b, id);
        if (!_disposed) detail = updated;
        return valid ? 'WhatsApp confirmado.' : 'Número sem WhatsApp.';
      },
      forDetail: true,
      whatsapp: true,
    );
  }

  Future<bool> validateSelected() async {
    if (!canValidate || selected.isEmpty || selected.length > 300) return false;
    final ids = selected.toList(growable: false);
    return _mutation(() async {
      final summary = await api.validateSelected(session, brand!.id, ids);
      if (!_disposed) selected.clear();
      return '${countOf(summary['valid'])} com WhatsApp · ${countOf(summary['invalid'])} sem · ${countOf(summary['errors'])} erros · ${countOf(summary['skipped_no_phone']) + countOf(summary['skipped_already_validated'])} ignorados.';
    }, whatsapp: true);
  }

  Future<bool> _mutation(
    Future<String> Function() action, {
    bool forDetail = false,
    bool whatsapp = false,
  }) async {
    final g = _scope;
    writing = true;
    error = null;
    detailError = null;
    notice = null;
    _list++;
    loading = false;
    _detail++;
    detailLoading = false;
    _emit();
    try {
      // Reconfirm membership and plan immediately before every mutation.
      final b = brand!.id;
      final brandsNow = await workspace.brands(session);
      if (!_same(g)) return false;
      if (brandsNow.activeId != b ||
          !brandsNow.items.any((item) => item.id == b && item.available)) {
        throw const ApiFailure(
          'A organização ativa mudou. Atualize antes de alterar.',
          status: 403,
        );
      }
      final accessNow = await workspace.access(session, b);
      if (!_same(g)) return false;
      if (!accessNow.brandActive ||
          accessNow.maintenance ||
          accessNow.modules['prospect_radar'] != true ||
          (whatsapp && accessNow.modules['whatsapp'] != true)) {
        throw const ApiFailure(
          'Permissões alteradas. Atualize antes de alterar.',
          status: 403,
        );
      }
      final message = await action();
      if (!_same(g)) return false;
      notice = message;
      writing = false;
      _emit();
      await Future.wait([load(), metrics()]);
      return _same(g);
    } catch (e) {
      if (_same(g)) {
        _failure(e, forDetail: forDetail, mutation: true);
        _emit();
      }
      return false;
    } finally {
      if (_same(g)) {
        writing = false;
        _emit();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _scope++;
    _list++;
    _detail++;
    super.dispose();
  }
}
