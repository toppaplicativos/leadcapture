import 'package:flutter/foundation.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';

class CampaignController extends ChangeNotifier {
  CampaignController(this.session, this.workspace, this.api);
  final Session session;
  final WorkspaceBackend workspace;
  final CampaignBackend api;
  BrandChoice? brand;
  List<BrandChoice> brands = [];
  WorkspaceAccess? access;
  CampaignSnapshot? snapshot;
  List<CampaignRecord> history = [];
  List<PlanSummary> plans = [];
  CampaignDetail? selected;
  CampaignPlan? draft;
  bool initializing = true,
      loading = false,
      opening = false,
      writing = false,
      dirty = false,
      expired = false,
      stale = false;
  int historyOffset = 0, planOffset = 0;
  bool historyMore = false, plansMore = false;
  String? error, info;
  JsonMap? pending;
  bool _dead = false;
  int _epoch = 0, _detail = 0;
  bool get ready =>
      !initializing &&
      !expired &&
      brand != null &&
      access?.brandActive == true &&
      access?.maintenance == false &&
      access?.allows('campaigns') == true;
  bool get editable =>
      ready &&
      snapshot?.enabled == true &&
      !stale &&
      !writing &&
      !opening &&
      pending == null;
  bool get blocked => dirty || writing || pending != null;
  void changed() {
    if (!_dead) notifyListeners();
  }

  bool valid(int e) => !_dead && e == _epoch;
  String message(Object e) {
    if (e is ApiFailure && e.status == 401) {
      expired = true;
      history = [];
      plans = [];
      snapshot = null;
      selected = null;
      draft = null;
    }
    return e is ApiFailure
        ? e.message
        : 'Não foi possível confirmar a operação.';
  }

  Future<void> initialize([BrandChoice? choice]) async {
    if (blocked) return;
    final e = ++_epoch;
    _detail++;
    initializing = true;
    loading = false;
    opening = false;
    brand = null;
    access = null;
    snapshot = null;
    history = [];
    plans = [];
    historyOffset = 0;
    planOffset = 0;
    historyMore = false;
    plansMore = false;
    selected = null;
    draft = null;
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
    if (valid(e) && ready) await load();
  }

  Future<void> load({
    bool appendHistory = false,
    bool appendPlans = false,
  }) async {
    if (!ready || loading || writing || appendHistory && appendPlans) return;
    final e = _epoch, b = brand!.id;
    loading = true;
    error = null;
    changed();
    try {
      final out = await api.list(
        session,
        b,
        historyOffset: appendHistory ? historyOffset : 0,
        planOffset: appendPlans ? planOffset : 0,
      );
      if (!valid(e)) return;
      if (appendHistory) {
        history = [
          ...history,
          ...out.history.where((r) => !history.any((x) => x.id == r.id)),
        ];
      } else if (!appendPlans) {
        history = out.history;
      }
      if (appendPlans) {
        plans = [
          ...plans,
          ...out.plans.where((r) => !plans.any((x) => x.id == r.id)),
        ];
      } else if (!appendHistory) {
        plans = out.plans;
      }
      if (!appendPlans) {
        historyOffset =
            (appendHistory ? historyOffset : 0) + out.history.length;
        historyMore = out.historyMore;
      }
      if (!appendHistory) {
        planOffset = (appendPlans ? planOffset : 0) + out.plans.length;
        plansMore = out.plansMore;
      }
      snapshot = out;
      stale = false;
    } catch (x) {
      if (valid(e)) {
        error = message(x);
        stale = true;
      }
    } finally {
      if (valid(e)) {
        loading = false;
        changed();
      }
    }
  }

  Future<void> selectHistory(CampaignRecord item) async {
    if (blocked || !ready) return;
    final e = _epoch, d = ++_detail;
    opening = true;
    selected = null;
    draft = null;
    error = null;
    info = null;
    changed();
    try {
      final out = await api.detail(session, brand!.id, item.id);
      if (valid(e) && d == _detail) selected = out;
    } catch (x) {
      if (valid(e) && d == _detail) error = message(x);
    } finally {
      if (valid(e) && d == _detail) {
        opening = false;
        changed();
      }
    }
  }

  Future<void> selectPlan(PlanSummary item) async {
    if (blocked || !ready) return;
    final e = _epoch, d = ++_detail;
    opening = true;
    selected = null;
    draft = null;
    error = null;
    info = null;
    changed();
    try {
      final out = await api.plan(session, brand!.id, item.id);
      if (valid(e) && d == _detail) draft = out;
    } catch (x) {
      if (valid(e) && d == _detail) error = message(x);
    } finally {
      if (valid(e) && d == _detail) {
        opening = false;
        changed();
      }
    }
  }

  void create() {
    if (!editable || blocked) return;
    _detail++;
    selected = null;
    draft = CampaignPlan.empty();
    dirty = true;
    error = null;
    info = null;
    changed();
  }

  void edit(CampaignPlan p) {
    if (!editable || draft?.id != p.id || draft?.version != p.version) return;
    draft = p;
    dirty = true;
    info = null;
    changed();
  }

  void close({bool discard = false}) {
    if (writing || pending != null || dirty && !discard) return;
    _detail++;
    selected = null;
    draft = null;
    dirty = false;
    opening = false;
    error = null;
    info = null;
    changed();
  }

  Future<void> save() async {
    if (!editable || !dirty || draft?.valid != true) return;
    pending = draft!.body(newCampaignId());
    await _submit();
  }

  Future<void> _submit({bool checkOnly = false}) async {
    final body = pending;
    if (body == null || writing || !ready) return;
    final e = _epoch, b = brand!.id;
    writing = true;
    error = null;
    info = null;
    changed();
    try {
      CampaignReceipt? result;
      if (checkOnly) {
        result = await api.receipt(session, b, body['operation_id'] as String);
        if (result == null) {
          if (valid(e)) {
            info =
                'Nenhum recibo confirmado. Você pode tentar salvar a mesma operação sem duplicar.';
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
      if (result.id != body['id'] ||
          result.operation != body['operation_id'] ||
          result.version != (body['version'] as int) + 1) {
        throw const ApiFailure('Recibo incompatível.');
      }
      final current = await api.plan(session, b, result.id);
      if (!valid(e)) return;
      if (current.version < result.version) {
        throw const ApiFailure('Versão ainda não confirmada.');
      }
      draft = current;
      dirty = false;
      pending = null;
      info = current.version == result.version
          ? 'Planejamento salvo. Nenhum envio foi ativado.'
          : 'Salvamento confirmado; exibindo a versão mais recente.';
    } catch (x) {
      if (valid(e)) {
        error = message(x);
        if (!expired) {
          info =
              'Salvamento ainda não confirmado. Verifique o recibo antes de editar.';
        }
      }
    } finally {
      if (valid(e)) {
        writing = false;
        changed();
        if (pending == null && !dirty && !expired) await load();
      }
    }
  }

  Future<void> reconcile() => _submit(checkOnly: true);
  Future<void> retry() => _submit();
  @override
  void dispose() {
    _dead = true;
    _epoch++;
    super.dispose();
  }
}
