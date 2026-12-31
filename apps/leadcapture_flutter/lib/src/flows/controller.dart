import 'package:flutter/foundation.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';

class FlowController extends ChangeNotifier {
  FlowController(this.session, this.workspace, this.api);
  final Session session;
  final WorkspaceBackend workspace;
  final FlowBackend api;
  BrandChoice? brand;
  List<BrandChoice> brands = [];
  WorkspaceAccess? access;
  FlowSnapshot? snapshot;
  List<FlowRecord> history = [];
  List<FlowPlanSummary> plans = [];
  HistoricFlow? historical;
  FlowPlan? draft;
  FlowSimulation? simulation;
  List<String>? serverProblems;
  String? nodeId, error, info;
  JsonMap? pending;
  bool initializing = true,
      loading = false,
      opening = false,
      writing = false,
      validating = false,
      simulating = false,
      dirty = false,
      expired = false,
      stale = false,
      historyMore = false,
      plansMore = false;
  int _epoch = 0, _detail = 0, _check = 0, historyOffset = 0, planOffset = 0;
  bool _dead = false;
  bool get ready =>
      !initializing &&
      !expired &&
      brand != null &&
      access?.brandActive == true &&
      access?.maintenance == false &&
      access?.allows('flow_builder') == true;
  bool get editable =>
      ready &&
      !stale &&
      snapshot?.editable == true &&
      !writing &&
      !opening &&
      pending == null;
  bool get blocked => dirty || writing || pending != null;
  LabNode? get selected => draft?.graph.node(nodeId ?? '');
  void changed() {
    if (!_dead) notifyListeners();
  }

  bool _valid(int e) => !_dead && _epoch == e;
  String message(Object e) {
    if (e is ApiFailure && e.status == 401) {
      expired = true;
      history = [];
      plans = [];
      historical = null;
      draft = null;
      simulation = null;
      snapshot = null;
    }
    return e is ApiFailure ? e.message : 'Não foi possível confirmar o fluxo.';
  }

  void invalidate() {
    _check++;
    simulation = null;
    serverProblems = null;
    validating = false;
    simulating = false;
  }

  Future<void> initialize([BrandChoice? choice]) async {
    if (blocked) return;
    final e = ++_epoch;
    _detail++;
    invalidate();
    initializing = true;
    loading = false;
    opening = false;
    brand = null;
    access = null;
    snapshot = null;
    history = [];
    plans = [];
    historical = null;
    draft = null;
    nodeId = null;
    error = null;
    info = null;
    stale = false;
    historyMore = false;
    plansMore = false;
    historyOffset = 0;
    planOffset = 0;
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
      final a = await workspace.access(session, b.id);
      if (!_valid(e)) return;
      brand = b;
      access = a;
    } catch (x) {
      if (_valid(e)) error = message(x);
    } finally {
      if (_valid(e)) {
        initializing = false;
        changed();
      }
    }
    if (_valid(e) && ready) await load();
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
      if (!_valid(e)) return;
      if (!appendPlans) {
        history = appendHistory
            ? [
                ...history,
                ...out.history.where((r) => !history.any((x) => x.id == r.id)),
              ]
            : out.history;
        historyOffset =
            (appendHistory ? historyOffset : 0) + out.history.length;
        historyMore = out.historyMore;
      }
      if (!appendHistory) {
        plans = appendPlans
            ? [
                ...plans,
                ...out.plans.where((r) => !plans.any((x) => x.id == r.id)),
              ]
            : out.plans;
        planOffset = (appendPlans ? planOffset : 0) + out.plans.length;
        plansMore = out.plansMore;
      }
      snapshot = out;
      stale = false;
    } catch (x) {
      if (_valid(e)) {
        error = message(x);
        stale = true;
      }
    } finally {
      if (_valid(e)) {
        loading = false;
        changed();
      }
    }
  }

  Future<void> openHistory(String id) async {
    if (!ready || blocked) return;
    final e = _epoch, d = ++_detail;
    invalidate();
    opening = true;
    draft = null;
    historical = null;
    nodeId = null;
    error = null;
    info = null;
    changed();
    try {
      final out = await api.detail(session, brand!.id, id);
      if (_valid(e) && d == _detail) historical = out;
    } catch (x) {
      if (_valid(e) && d == _detail) error = message(x);
    } finally {
      if (_valid(e) && d == _detail) {
        opening = false;
        changed();
      }
    }
  }

  Future<void> openPlan(String id) async {
    if (!ready || blocked) return;
    final e = _epoch, d = ++_detail;
    invalidate();
    opening = true;
    draft = null;
    historical = null;
    nodeId = null;
    error = null;
    info = null;
    changed();
    try {
      final out = await api.plan(session, brand!.id, id);
      if (_valid(e) && d == _detail) {
        draft = out;
        nodeId = out.graph.nodes.first.id;
      }
    } catch (x) {
      if (_valid(e) && d == _detail) error = message(x);
    } finally {
      if (_valid(e) && d == _detail) {
        opening = false;
        changed();
      }
    }
  }

  void create() {
    if (!editable || blocked) return;
    _detail++;
    invalidate();
    historical = null;
    draft = FlowPlan.empty();
    nodeId = draft!.graph.nodes.first.id;
    dirty = true;
    error = null;
    info = null;
    changed();
  }

  void select(String? id) {
    nodeId = id;
    changed();
  }

  void edit(FlowPlan p) {
    if (!editable || draft?.id != p.id || draft?.version != p.version) return;
    draft = p;
    dirty = true;
    invalidate();
    info = null;
    changed();
  }

  bool connect(String from, String handle, String? to) {
    final p = draft;
    if (!editable || p == null || p.archived) return false;
    final g = p.graph.connect(from, handle, to);
    if (g.cycle) return false;
    edit(p.copy(graph: g));
    return true;
  }

  void add(LabNode n) {
    final p = draft;
    if (!editable ||
        p == null ||
        p.archived ||
        p.graph.nodes.length >= 40 ||
        n.type == 'trigger') {
      return;
    }
    final g = p.graph.add(n, after: nodeId);
    if (g.cycle) return;
    edit(p.copy(graph: g));
    select(n.id);
  }

  void remove(String id) {
    final p = draft;
    if (!editable ||
        p == null ||
        p.archived ||
        p.graph.node(id)?.type == 'trigger') {
      return;
    }
    edit(p.copy(graph: p.graph.remove(id)));
    select(p.graph.nodes.first.id);
  }

  void close({bool discard = false}) {
    if (writing || pending != null || dirty && !discard) return;
    _detail++;
    invalidate();
    historical = null;
    draft = null;
    nodeId = null;
    dirty = false;
    opening = false;
    error = null;
    info = null;
    changed();
  }

  Future<void> validate() async {
    final p = draft;
    if (!ready ||
        p == null ||
        !p.graph.structural ||
        validating ||
        writing ||
        pending != null) {
      return;
    }
    final e = _epoch, d = ++_check;
    validating = true;
    serverProblems = null;
    simulation = null;
    error = null;
    changed();
    try {
      final out = await api.validate(session, brand!.id, p.graph);
      if (_valid(e) && d == _check) serverProblems = out;
    } catch (x) {
      if (_valid(e) && d == _check) error = message(x);
    } finally {
      if (_valid(e) && d == _check) {
        validating = false;
        changed();
      }
    }
  }

  Future<void> simulate(JsonMap scenario) async {
    final p = draft;
    if (!ready ||
        p == null ||
        !p.graph.structural ||
        simulating ||
        writing ||
        pending != null) {
      return;
    }
    final e = _epoch, d = ++_check;
    simulating = true;
    validating = false;
    simulation = null;
    serverProblems = null;
    error = null;
    changed();
    try {
      final out = await api.simulate(session, brand!.id, p.graph, scenario);
      if (_valid(e) && d == _check) simulation = out;
    } catch (x) {
      if (_valid(e) && d == _check) error = message(x);
    } finally {
      if (_valid(e) && d == _check) {
        simulating = false;
        changed();
      }
    }
  }

  Future<void> save() async {
    if (!editable || !dirty || draft?.valid != true) return;
    pending = draft!.body(freshFlowId());
    await _submit();
  }

  Future<void> _submit({bool check = false}) async {
    final body = pending;
    if (body == null || writing || !ready) return;
    final e = _epoch, b = brand!.id;
    writing = true;
    error = null;
    info = null;
    changed();
    try {
      FlowReceipt? r;
      if (check) {
        r = await api.receipt(session, b, body['operation_id'] as String);
        if (r == null) {
          if (_valid(e)) {
            info =
                'Sem recibo confirmado. A mesma operação pode ser repetida sem duplicar.';
          }
          return;
        }
      } else {
        try {
          r = await api.save(session, b, body);
        } on ApiFailure catch (x) {
          if (x.status != null && x.status! >= 400 && x.status! < 500) {
            if (_valid(e)) {
              pending = null;
              error = message(x);
            }
            return;
          }
          rethrow;
        }
      }
      if (!_valid(e)) return;
      if (r.id != body['id'] ||
          r.operation != body['operation_id'] ||
          r.version != (body['version'] as int) + 1) {
        throw const ApiFailure('Recibo incompatível.');
      }
      final latest = await api.plan(session, b, r.id);
      if (!_valid(e)) return;
      if (latest.version < r.version) {
        throw const ApiFailure('Versão não confirmada.');
      }
      draft = latest;
      dirty = false;
      pending = null;
      invalidate();
      nodeId =
          latest.graph.node(nodeId ?? '')?.id ?? latest.graph.nodes.first.id;
      info = 'Planejamento salvo. Nenhum fluxo publicado ou executado.';
    } catch (x) {
      if (_valid(e)) {
        error = message(x);
        if (!expired) info = 'Salvamento não confirmado. Consulte o recibo.';
      }
    } finally {
      if (_valid(e)) {
        writing = false;
        changed();
        if (pending == null && !dirty && !expired) await load();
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
