import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';

class RadarController extends ChangeNotifier {
  RadarController(
    this.session,
    this.workspace,
    this.api,
    this.store, {
    RadarOperationStore? operationStore,
  }) : operationStore = operationStore ?? const SecureRadarOperationStore();
  final Session session;
  final WorkspaceBackend workspace;
  final RadarBackend api;
  final RadarPreferenceStore store;
  final RadarOperationStore operationStore;
  String? pendingId;
  RadarOperation? operation;
  bool operationsReady = false, recovering = false;
  bool pilotJobsEnabled = false;
  bool autoArmed = false, autoValidate = false;
  String? runId, autoNote, autoDraftTemplate;
  final drafts = <String, RadarDraft>{};
  int autoLimit = 10, autoProcessed = 0, autoCreated = 0, autoValidation = 0;
  DateTime? autoExpires;
  final _attempted = <String>{};
  String _id() => List.generate(
    16,
    (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  int get autoRemaining => autoLimit - autoProcessed;
  bool get canArm =>
      allowed &&
      operationsReady &&
      !uncertain &&
      !connecting &&
      !loading &&
      !writing &&
      center != null &&
      query.trim().length >= 2;
  void pauseAuto([String? reason]) {
    if (!autoArmed) return;
    autoArmed = false;
    autoNote = reason ?? 'Pausado. Nenhuma nova captura será iniciada.';
    _emit();
  }

  Future<void> armAuto(
    int limit, {
    required bool validate,
    String? draftTemplate,
  }) async {
    if (!canArm ||
        ![10, 25, 50].contains(limit) ||
        validate && access?.modules['whatsapp'] != true) {
      return;
    }
    runId = _id();
    autoLimit = limit;
    autoValidate = validate;
    autoDraftTemplate = draftTemplate;
    autoProcessed = 0;
    autoCreated = 0;
    autoValidation = 0;
    autoExpires = DateTime.now().add(const Duration(minutes: 15));
    _attempted.clear();
    autoNote = null;
    autoArmed = true;
    _emit();
    await search();
  }

  void expireAuto() {
    if (autoArmed &&
        autoExpires != null &&
        DateTime.now().isAfter(autoExpires!)) {
      pauseAuto('Tempo de 15 minutos concluído.');
    }
  }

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
      operationsReady &&
      !autoArmed &&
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
    if (_disposed || writing || recovering) return;
    pauseAuto("Organização alterada.");
    runId = null;
    autoNote = null;
    autoProcessed = autoCreated = autoValidation = 0;
    _attempted.clear();
    pendingId = null;
    operation = null;
    drafts.clear();
    uncertain = false;
    operationsReady = false;
    pilotJobsEnabled = false;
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
      final pilot = api;
      final independent = pilot is HttpRadarBackend && pilot.independent;
      if (choice != null && !independent) {
        if (!choice.available || !brands.any((b) => b.id == choice.id)) {
          throw const ApiFailure('Organização indisponível.');
        }
        await workspace.activateBrand(session, choice.id);
      }
      final pilotData = independent ? await pilot.pilotContext(session) : null;
      final set = pilotData == null
          ? await workspace.brands(session)
          : BrandSet([
              BrandChoice.from(object(pilotData['brand'])),
            ], str(pilotData['brand_id']));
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
      final permissions = pilotData == null
          ? await workspace.access(session, brand!.id)
          : WorkspaceAccess.from(pilotData);
      if (!_same(g)) return;
      access = permissions;
      pilotJobsEnabled = pilotData?['jobs_enabled'] == true;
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
      await _recover(g, brand!.id);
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
    pauseAuto("Segmento alterado. Inicie uma nova sessão.");
    query = v;
    _invalidate();
    _emit();
  }

  void updateLocation(String v) {
    if (writing || uncertain || location == v) return;
    pauseAuto("Local alterado. Inicie uma nova sessão.");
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
    pauseAuto("Local alterado. Inicie uma nova sessão.");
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
    pauseAuto("Filtros alterados. Inicie uma nova sessão.");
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
    final armedRun = autoArmed ? runId : null;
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
      if (_same(g) && i == _search) {
        pauseAuto("Busca interrompida. Confira a conexão ou limite.");
        _fail(e);
      }
    } finally {
      if (_same(g) && i == _search) {
        loading = false;
        _emit();
      }
    }
    if (_same(g) &&
        i == _search &&
        armedRun != null &&
        runId == armedRun &&
        autoArmed) {
      await _autoCapture();
    }
  }

  void toggle(RadarProspect item) {
    if (!allowed ||
        autoArmed ||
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
    if (!allowed ||
        autoArmed ||
        changed ||
        loading ||
        writing ||
        uncertain ||
        stale) {
      return;
    }
    final ids = items.where((i) => !i.captured).map((i) => i.id).toSet();
    if (selected.length == ids.length) {
      selected.clear();
    } else {
      selected.addAll(ids);
    }
    _emit();
  }

  Future<void> _autoCapture() async {
    expireAuto();
    if (!autoArmed ||
        !operationsReady ||
        uncertain ||
        writing ||
        loading ||
        !allowed ||
        changed ||
        !searched) {
      return;
    }
    if (stale || error != null) {
      pauseAuto(
        'Resultados desatualizados. Explore novamente antes de iniciar.',
      );
      return;
    }
    if (autoRemaining <= 0) {
      pauseAuto('Limite da sessão atingido.');
      return;
    }
    final chosen = items
        .where((x) => !x.captured && !_attempted.contains(x.id))
        .take(autoRemaining < 40 ? autoRemaining : 40)
        .toList();
    if (chosen.isEmpty) {
      autoNote = 'Sem novos contatos nesta área. Mova o mapa para continuar.';
      _emit();
      return;
    }
    await _perform(
      chosen,
      validate: autoValidate,
      policy: RadarAutoPolicy(runId!, autoLimit),
      draftTemplate: autoDraftTemplate,
    );
    if (autoRemaining <= 0 && autoArmed) {
      pauseAuto('Limite da sessão atingido.');
    }
  }

  Future<void> capture({required bool validate}) async {
    if (!canCapture || validate && access?.modules['whatsapp'] != true) return;
    await _perform(selection, validate: validate);
  }

  Future<void> _perform(
    List<RadarProspect> chosen, {
    required bool validate,
    RadarAutoPolicy? policy,
    String? draftTemplate,
  }) async {
    if (chosen.isEmpty || !operationsReady || uncertain || writing || changed) {
      return;
    }
    final g = _scope,
        b = brand!.id,
        opId = _id(),
        q = query,
        l = location,
        f = filters;
    writing = true;
    error = null;
    notice = null;
    receipt = null;
    operation = null;
    _emit();
    var markerSaved = false;
    try {
      final pilot = api;
      final independent = pilot is HttpRadarBackend && pilot.independent;
      final pilotData = independent ? await pilot.pilotContext(session) : null;
      final set = pilotData == null
          ? await workspace.brands(session)
          : BrandSet([
              BrandChoice.from(object(pilotData['brand'])),
            ], str(pilotData['brand_id']));
      if (!_same(g)) return;
      if (set.activeId != b ||
          !set.items.any((x) => x.id == b && x.available)) {
        throw const ApiFailure(
          'Organização alterada. Reabra o Radar.',
          status: 403,
        );
      }
      final a = pilotData == null
          ? await workspace.access(session, b)
          : WorkspaceAccess.from(pilotData);
      if (!_same(g)) return;
      if (!a.brandActive ||
          a.maintenance ||
          a.modules['prospect_radar'] != true ||
          validate && a.modules['whatsapp'] != true) {
        throw const ApiFailure('Captura indisponível.', status: 403);
      }
      // Pausing or backgrounding during preflight prevents a not-yet-dispatched automatic write.
      if (policy != null &&
          (!autoArmed ||
              runId != policy.runId ||
              DateTime.now().isAfter(autoExpires!))) {
        return;
      }
      pendingId = opId;
      await operationStore.put(session, b, opId);
      markerSaved = true;
      if (!_same(g)) return;
      if (policy != null &&
          (!autoArmed ||
              runId != policy.runId ||
              DateTime.now().isAfter(autoExpires!))) {
        // No request was dispatched. Clear our local marker safely.
        await operationStore.clear(session, b);
        pendingId = null;
        return;
      }
      if (policy != null) {
        autoProcessed += chosen.length;
        _attempted.addAll(chosen.map((x) => x.id));
        _emit();
      }
      final op = await api.capture(
        session,
        b,
        q,
        l,
        f,
        chosen,
        validate: validate,
        operationId: opId,
        auto: policy,
        draftTemplate: draftTemplate,
      );
      if (!_same(g)) return;
      await _accept(op, b, g, auto: policy != null);
    } catch (e) {
      if (_same(g)) {
        pauseAuto('Captura interrompida.');
        error = e is ApiFailure ? e.message : 'Falha ao proteger a captura.';
        if (markerSaved || pendingId != null) {
          uncertain = true;
          notice =
              'Recibo ainda não confirmado. Consulte o servidor; a captura não será repetida.';
        } else {
          operationsReady = false;
          if (e is ApiFailure && [401, 403, 402].contains(e.status)) {
            access = null;
            expired = e.status == 401;
          }
          notice = 'Verifique a organização antes de tentar novamente.';
        }
      }
    } finally {
      if (!_disposed) {
        writing = false;
        _emit();
      }
    }
  }

  Future<void> _accept(
    RadarOperation op,
    String b,
    int g, {
    bool auto = false,
  }) async {
    if (!_same(g)) return;
    operation = op;
    receipt = op.receipt;
    final r = op.receipt;
    if (r != null) {
      for (final d in r.drafts) {
        drafts[d.placeId] = d;
      }
      items = items
          .map((x) => r.confirmedIds.contains(x.id) ? x.markCaptured() : x)
          .toList();
      selected.clear();
      if (auto) {
        autoCreated += r.created;
        autoValidation += r.validation;
      }
    }
    if (op.blocking) {
      pendingId = op.id;
      uncertain = true;
      pauseAuto('Recibo requer conferência.');
      notice = op.status == 'running'
          ? 'Operação registrada no servidor. Aguarde o recibo; não repita.'
          : 'Há resultados sem confirmação. Confira no CRM antes de liberar uma nova captura.';
      return;
    }
    if (pendingId == op.id) {
      await operationStore.clear(session, b);
      if (!_same(g)) return;
      pendingId = null;
    }
    uncertain = false;
    notice = op.status == 'cancelled'
        ? 'Tentativa encerrada sem repetir captura.'
        : null;
    if (auto && op.status != 'completed') pauseAuto('Captura encerrada.');
  }

  Future<void> _recover(int g, String b) async {
    recovering = true;
    operationsReady = false;
    _emit();
    try {
      final local = await operationStore.read(session, b);
      if (!_same(g)) return;
      pendingId = local;
      final snap = await api.operations(session, b, operationId: local);
      if (!_same(g)) return;
      for (final item in snap.recent.reversed) {
        for (final d in item.receipt?.drafts ?? <RadarDraft>[]) {
          drafts[d.placeId] = d;
        }
      }
      if (local != null && snap.operation == null) {
        uncertain = true;
        operation = null;
        notice =
            'Tentativa local não encontrada. Encerre-a no servidor para impedir uma chegada tardia.';
      } else {
        if (snap.operation != null) await _accept(snap.operation!, b, g);
        if (!_same(g)) return;
        if (snap.unresolved != null && pendingId != snap.unresolved!.id) {
          pendingId = snap.unresolved!.id;
          await operationStore.put(session, b, pendingId!);
          if (!_same(g)) return;
          await _accept(snap.unresolved!, b, g);
        }
        if (pendingId == null) {
          uncertain = false;
        }
      }
      operationsReady = true;
      error = null;
    } catch (e) {
      if (_same(g)) {
        operationsReady = false;
        uncertain = true;
        notice =
            'Não foi possível verificar os recibos. Captura protegida até nova consulta.';
      }
    } finally {
      if (_same(g)) {
        recovering = false;
        _emit();
      }
    }
  }

  Future<void> recover() async {
    if (brand == null || writing || recovering || !allowed) return;
    pauseAuto('Recibo em conferência.');
    await _recover(_scope, brand!.id);
  }

  Future<void> closePending({required bool acknowledge}) async {
    if (brand == null ||
        pendingId == null ||
        writing ||
        recovering ||
        !allowed) {
      return;
    }
    if (operation?.status == 'running') return;
    final g = _scope, b = brand!.id, id = pendingId!;
    recovering = true;
    _emit();
    try {
      final op = await api.closeOperation(
        session,
        b,
        id,
        acknowledge: acknowledge,
      );
      if (!_same(g)) return;
      await _accept(op, b, g);
    } catch (_) {
      if (_same(g)) {
        notice =
            'Não foi possível confirmar o encerramento. Consulte novamente.';
        uncertain = true;
      }
    } finally {
      if (_same(g)) {
        recovering = false;
        _emit();
      }
    }
    if (_same(g)) await recover();
  }

  @override
  void dispose() {
    _disposed = true;
    autoArmed = false;
    super.dispose();
  }
}
