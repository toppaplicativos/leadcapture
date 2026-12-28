import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';

class RadarController extends ChangeNotifier {
  RadarController(this.session, this.workspace, this.api, this.store);
  final Session session;
  final WorkspaceBackend workspace;
  final RadarBackend api;
  final RadarPreferenceStore store;
  List<BrandChoice> brands = [];
  BrandChoice? brand;
  WorkspaceAccess? access;
  String query = '', location = '';
  RadarPlace? place;
  LatLng? center, searchedCenter;
  RadarFilters filters = const RadarFilters();
  List<RadarPlace> choices = [];
  List<RadarProspect> items = [];
  final selected = <String>{};
  CaptureReceipt? receipt;
  String? error, locationError, notice;
  bool connecting = true,
      loading = false,
      locating = false,
      writing = false,
      uncertain = false,
      expired = false,
      searched = false,
      stale = false;
  int filtered = 0, _scope = 0, _search = 0, _location = 0;
  bool _disposed = false;
  bool get allowed =>
      brand != null &&
      access?.brandActive == true &&
      access?.maintenance == false &&
      access?.modules['prospect_radar'] == true &&
      !expired;
  bool get changed => searchedCenter != center;
  bool get canCapture =>
      allowed &&
      !connecting &&
      !loading &&
      !writing &&
      !uncertain &&
      !stale &&
      !changed &&
      selected.isNotEmpty;
  bool get canSearch =>
      allowed &&
      !connecting &&
      !writing &&
      !loading &&
      query.trim().length >= 2 &&
      center != null;
  int get newCount => items.where((i) => !i.captured).length;
  List<RadarProspect> get selection =>
      items.where((i) => selected.contains(i.id) && !i.captured).toList();
  bool _same(int g) => !_disposed && g == _scope;
  void _emit() {
    if (!_disposed) notifyListeners();
  }

  void _fail(Object e) {
    error = e is ApiFailure ? e.message : 'Falha ao acessar o Radar.';
    if (e is ApiFailure && [401, 403, 402].contains(e.status)) {
      expired = e.status == 401;
      access = null;
      items = [];
      choices = [];
      selected.clear();
      _scope++;
      _search++;
      _location++;
      connecting = false;
      loading = false;
      locating = false;
      writing = false;
    }
  }

  Future<void> initialize([BrandChoice? choice]) async {
    if (_disposed || writing || uncertain) return;
    final g = ++_scope;
    _search++;
    _location++;
    connecting = true;
    loading = false;
    locating = false;
    brand = null;
    access = null;
    query = '';
    location = '';
    place = null;
    center = null;
    searchedCenter = null;
    filters = const RadarFilters();
    items = [];
    choices = [];
    selected.clear();
    receipt = null;
    error = null;
    locationError = null;
    notice = null;
    searched = false;
    stale = false;
    filtered = 0;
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
      final match = brands
          .where(
            (b) =>
                b.available &&
                b.id == set.activeId &&
                (choice == null || choice.id == b.id),
          )
          .toList();
      if (match.length != 1) return;
      brand = match.single;
      final permissions = await workspace.access(session, brand!.id);
      if (!_same(g)) return;
      access = permissions;
      if (!allowed) return;
      JsonMap? saved;
      try {
        saved = await store.read(session, brand!.id);
      } catch (_) {}
      if (!_same(g)) return;
      if (saved == null) {
        try {
          saved = await api.restore(session, brand!.id);
        } catch (e) {
          if (e is ApiFailure && e.invalidSession) rethrow;
        }
      }
      if (!_same(g)) return;
      if (saved != null) {
        query = str(saved['query']);
        location = str(saved['location']);
        filters = RadarFilters.from(saved);
        final sc = object(saved['searchCenter']);
        final p =
            coordinates(sc['lat'], sc['lng']) ??
            coordinates(saved['placeLat'], saved['placeLng']);
        if (p != null && location.isNotEmpty) {
          place = RadarPlace(location, p);
          center = p;
        }
        // Restoration never arms automation or performs provider queries.
      }
    } catch (e) {
      if (_same(g)) _fail(e);
    } finally {
      if (_same(g)) {
        connecting = false;
        _emit();
      }
    }
  }

  void _invalidate() {
    _search++;
    loading = false;
    items = [];
    selected.clear();
    searched = false;
    searchedCenter = null;
    receipt = null;
    stale = false;
    filtered = 0;
    error = null;
    notice = null;
  }

  void updateQuery(String v) {
    if (writing || uncertain || query == v) return;
    query = v;
    _invalidate();
    _emit();
  }

  void updateLocation(String v) {
    if (writing || uncertain || location == v) return;
    location = v;
    place = null;
    center = null;
    _location++;
    choices = [];
    locating = false;
    locationError = null;
    _invalidate();
    _emit();
  }

  void cancelLookup() {
    _location++;
    choices = [];
    locating = false;
    locationError = null;
    _emit();
  }

  Future<void> lookup(String input) async {
    if (!allowed || writing || uncertain || input.trim().length < 2) return;
    final g = _scope, i = ++_location, b = brand!.id, q = input.trim();
    locating = true;
    locationError = null;
    choices = [];
    _emit();
    try {
      final found = await api.locations(session, b, q);
      if (_same(g) && i == _location) choices = found;
    } catch (e) {
      if (_same(g) && i == _location) {
        if (e is ApiFailure && e.invalidSession) {
          _fail(e);
        } else {
          locationError = e is ApiFailure
              ? e.message
              : 'Não foi possível buscar locais.';
        }
      }
    } finally {
      if (_same(g) && i == _location) {
        locating = false;
        _emit();
      }
    }
  }

  void choose(RadarPlace p) {
    if (writing || uncertain) return;
    _location++;
    locating = false;
    choices = [];
    locationError = null;
    place = p;
    location = p.label;
    center = p.point;
    _invalidate();
    _emit();
  }

  void adjustFilters(RadarFilters f) {
    if (writing || uncertain) return;
    filters = f;
    _invalidate();
    _emit();
  }

  void move(LatLng p) {
    if (writing || uncertain || center == null || p == center) return;
    center = p;
    _search++;
    loading = false;
    selected.clear();
    receipt = null;
    error = null;
    _emit();
  }

  Future<void> search() async {
    if (!canSearch) return;
    final g = _scope,
        i = ++_search,
        b = brand!.id,
        p = center!,
        q = query.trim(),
        f = filters;
    loading = true;
    error = null;
    selected.clear();
    receipt = null;
    notice = null;
    items = [];
    searched = false;
    stale = false;
    _emit();
    try {
      final result = await api.explore(session, b, q, p, f);
      if (!_same(g) || i != _search) return;
      items = result.items;
      filtered = result.filtered;
      stale = result.stale;
      searchedCenter = p;
      searched = true;
      if (!uncertain) {
        try {
          await store.write(session, b, {
            'query': q,
            'location': location,
            'placeLat': p.latitude,
            'placeLng': p.longitude,
            ...f.saved,
          });
        } catch (_) {}
      } else {
        notice =
            'Área atualizada. Confira os contatos já captados no CRM antes de liberar outra captura.';
      }
    } catch (e) {
      if (_same(g) && i == _search) _fail(e);
    } finally {
      if (_same(g) && i == _search) {
        loading = false;
        _emit();
      }
    }
  }

  void toggle(RadarProspect item) {
    if (!allowed ||
        changed ||
        loading ||
        writing ||
        uncertain ||
        stale ||
        item.captured) {
      return;
    }
    if (!selected.add(item.id)) selected.remove(item.id);
    _emit();
  }

  void selectAll() {
    if (!allowed || changed || loading || writing || uncertain || stale) return;
    final ids = items.where((i) => !i.captured).map((i) => i.id).toSet();
    if (selected.length == ids.length) {
      selected.clear();
    } else {
      selected.addAll(ids);
    }
    _emit();
  }

  Future<void> capture({required bool validate}) async {
    if (!canCapture || validate && access?.modules['whatsapp'] != true) return;
    final g = _scope, b = brand!.id, chosen = selection;
    writing = true;
    error = null;
    notice = null;
    receipt = null;
    _emit();
    var dispatched = false;
    try {
      final set = await workspace.brands(session);
      if (!_same(g)) return;
      if (set.activeId != b ||
          !set.items.any((x) => x.id == b && x.available)) {
        throw const ApiFailure(
          'Organização alterada. Reabra o Radar.',
          status: 403,
        );
      }
      final a = await workspace.access(session, b);
      if (!_same(g)) return;
      if (!a.brandActive ||
          a.maintenance ||
          a.modules['prospect_radar'] != true ||
          validate && a.modules['whatsapp'] != true) {
        throw const ApiFailure('Captura indisponível.', status: 403);
      }
      dispatched = true;
      final r = await api.capture(
        session,
        b,
        query,
        location,
        filters,
        chosen,
        validate: validate,
      );
      if (!_same(g)) return;
      receipt = r;
      items = items
          .map((x) => r.confirmedIds.contains(x.id) ? x.markCaptured() : x)
          .toList();
      selected.clear();
      if (r.unconfirmed > 0) {
        uncertain = true;
        notice =
            'Há registros sem confirmação. Atualize a busca e confira no CRM.';
      }
    } catch (e) {
      if (_same(g)) {
        _fail(e);
        if (dispatched) {
          uncertain = true;
          notice =
              'Não recebemos um recibo conclusivo. Não repita a captura antes de conferir no CRM.';
        }
      }
    } finally {
      if (!_disposed) {
        writing = false;
        _emit();
      }
    }
  }

  void reconciled() {
    if (uncertain && searched && !loading && error == null && !stale) {
      uncertain = false;
      notice = null;
      _emit();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
