import 'package:flutter/foundation.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';

class AutomationController extends ChangeNotifier {
  AutomationController(this.session, this.workspace, this.api);
  final Session session;
  final WorkspaceBackend workspace;
  final AutomationBackend api;
  BrandChoice? brand;
  List<BrandChoice> brands = [];
  WorkspaceAccess? access;
  AutomationSnapshot? snapshot;
  List<AutomationDefinition> definitions = [];
  List<AutomationCatalog> catalog = [];
  AutomationDetail? detail;
  AutomationSimulation? simulation;
  AutomationMatrix? matrix;
  bool initializing = true,
      loading = false,
      opening = false,
      simulating = false,
      expired = false,
      stale = false,
      more = false;
  String? error, simulationError;
  int _epoch = 0, _detailEpoch = 0, _simEpoch = 0, offset = 0;
  bool _dead = false;
  bool get ready =>
      !initializing &&
      !expired &&
      brand != null &&
      access?.brandActive == true &&
      access?.maintenance == false &&
      access?.allows('automations') == true;
  void changed() {
    if (!_dead) notifyListeners();
  }

  bool _valid(int e) => !_dead && e == _epoch;
  String message(Object e) {
    if (e is ApiFailure && e.status == 401) {
      expired = true;
      definitions = [];
      catalog = [];
      detail = null;
      simulation = null;
      matrix = null;
      snapshot = null;
    }
    return e is ApiFailure
        ? e.message
        : 'Não foi possível confirmar as automações.';
  }

  Future<void> initialize([BrandChoice? choice]) async {
    final e = ++_epoch;
    _detailEpoch++;
    _simEpoch++;
    initializing = true;
    loading = false;
    opening = false;
    simulating = false;
    brand = null;
    access = null;
    snapshot = null;
    definitions = [];
    catalog = [];
    detail = null;
    simulation = null;
    matrix = null;
    error = null;
    simulationError = null;
    stale = false;
    more = false;
    offset = 0;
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

  Future<void> load({bool append = false}) async {
    if (!ready || loading) return;
    final e = _epoch, b = brand!.id;
    loading = true;
    clearSimulation();
    error = null;
    changed();
    try {
      final out = await api.list(session, b, append ? offset : 0);
      if (!_valid(e)) return;
      definitions = append
          ? [
              ...definitions,
              ...out.definitions.where(
                (r) => !definitions.any((p) => p.id == r.id),
              ),
            ]
          : out.definitions;
      offset = (append ? offset : 0) + out.definitions.length;
      catalog = out.catalog;
      snapshot = out;
      more = out.more;
      stale = false;
    } catch (x) {
      if (_valid(e)) {
        stale = true;
        error = message(x);
      }
    } finally {
      if (_valid(e)) {
        loading = false;
        changed();
      }
    }
  }

  Future<void> open(String source, String id) async {
    if (!ready) return;
    final e = _epoch, d = ++_detailEpoch;
    opening = true;
    detail = null;
    error = null;
    changed();
    try {
      final out = await api.detail(session, brand!.id, source, id);
      if (_valid(e) && d == _detailEpoch) detail = out;
    } catch (x) {
      if (_valid(e) && d == _detailEpoch) error = message(x);
    } finally {
      if (_valid(e) && d == _detailEpoch) {
        opening = false;
        changed();
      }
    }
  }

  void close() {
    _detailEpoch++;
    detail = null;
    opening = false;
    error = null;
    changed();
  }

  void clearSimulation() {
    _simEpoch++;
    simulation = null;
    matrix = null;
    simulating = false;
    simulationError = null;
    changed();
  }

  Future<void> simulate(
    String event,
    String messageText,
    JsonMap stats, {
    bool comparison = false,
  }) async {
    if (!ready || simulating || stale || loading) return;
    final e = _epoch, k = ++_simEpoch;
    simulating = true;
    simulation = null;
    matrix = null;
    simulationError = null;
    changed();
    try {
      if (comparison) {
        final result = await api.compare(
          session,
          brand!.id,
          event,
          messageText,
          stats,
        );
        if (_valid(e) && k == _simEpoch) matrix = result;
      } else {
        final result = await api.simulate(
          session,
          brand!.id,
          event,
          messageText,
          stats,
        );
        if (_valid(e) && k == _simEpoch) simulation = result;
      }
    } catch (x) {
      if (_valid(e) && k == _simEpoch) simulationError = message(x);
    } finally {
      if (_valid(e) && k == _simEpoch) {
        simulating = false;
        changed();
      }
    }
  }

  @override
  void dispose() {
    _dead = true;
    _epoch++;
    super.dispose();
  }
}
