import 'package:flutter/foundation.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';

class DashboardController extends ChangeNotifier {
  DashboardController(this.session, this.workspace, this.api);
  final Session session;
  final WorkspaceBackend workspace;
  final DashboardBackend api;
  BrandChoice? brand;
  List<BrandChoice> brands = [];
  WorkspaceAccess? access;
  DashboardSnapshot? snapshot;
  int days = 30;
  String zone = 'America/Sao_Paulo';
  String? error;
  bool initializing = true, loading = false, expired = false;
  bool _dead = false;
  int _epoch = 0, _request = 0;
  bool get ready =>
      !initializing &&
      !expired &&
      brand != null &&
      access?.brandActive == true &&
      access?.maintenance == false;
  bool get stale => snapshot != null && error != null;
  bool valid(int epoch) => !_dead && epoch == _epoch;
  void changed() {
    if (!_dead) notifyListeners();
  }

  String message(Object e) {
    if (e is ApiFailure && e.status == 401) {
      expired = true;
      snapshot = null;
    }
    return e is ApiFailure ? e.message : 'Não foi possível carregar o painel.';
  }

  Future<void> initialize([BrandChoice? next]) async {
    final epoch = ++_epoch;
    _request++;
    initializing = true;
    loading = false;
    brand = null;
    access = null;
    snapshot = null;
    error = null;
    changed();
    try {
      final list = await workspace.brands(session);
      if (!valid(epoch)) return;
      brands = list.items;
      final chosen = brands
          .where((b) => b.available && b.id == (next?.id ?? list.activeId))
          .firstOrNull;
      if (chosen == null) {
        error = 'Selecione uma organização ativa.';
        return;
      }
      if (next != null) await workspace.activateBrand(session, chosen.id);
      final a = await workspace.access(session, chosen.id);
      if (!valid(epoch)) return;
      brand = chosen;
      access = a;
    } catch (e) {
      if (valid(epoch)) error = message(e);
    } finally {
      if (valid(epoch)) {
        initializing = false;
        changed();
      }
    }
    if (valid(epoch) && ready) await load();
  }

  Future<void> changePeriod({int? days, String? zone}) async {
    if (this.days == (days ?? this.days) && this.zone == (zone ?? this.zone)) {
      return;
    }
    this.days = days ?? this.days;
    this.zone = zone ?? this.zone;
    snapshot = null;
    error = null;
    await load();
  }

  Future<void> load() async {
    if (!ready) return;
    final e = _epoch, n = ++_request, b = brand!.id, d = days, z = zone;
    loading = true;
    error = null;
    changed();
    try {
      final data = await api.snapshot(session, b, d, z);
      if (!valid(e) || n != _request) return;
      if (data.brand != b ||
          data.period['days'] != d ||
          data.period['zone'] != z) {
        throw const ApiFailure('Escopo do painel não confirmado.');
      }
      snapshot = data;
    } catch (x) {
      if (valid(e) && n == _request) error = message(x);
    } finally {
      if (valid(e) && n == _request) {
        loading = false;
        changed();
      }
    }
  }

  @override
  void dispose() {
    _dead = true;
    super.dispose();
  }
}
