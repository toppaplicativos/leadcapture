import 'dart:math';
import 'package:flutter/foundation.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';

class ClientsController extends ChangeNotifier {
  ClientsController(this.session, this.workspace, this.api);
  final Session session;
  final WorkspaceBackend workspace;
  final ClientsBackend api;
  BrandChoice? brand;
  List<BrandChoice> brands = [];
  WorkspaceAccess? access;
  List<ClientRecord> items = [];
  List<JsonMap> types = [], cities = [], conversations = [];
  ClientRecord? selected;
  JsonMap counts = {};
  int filtered = 0;
  String search = '', status = '', type = '', city = '', tag = '';
  String? error, detailError, conversationError;
  bool initializing = true,
      loading = false,
      detailLoading = false,
      conversationLoading = false,
      writing = false,
      more = false,
      expired = false;
  bool _dead = false;
  int _epoch = 0, _list = 0, _detail = 0;
  bool get ready =>
      !initializing &&
      !expired &&
      brand != null &&
      access?.brandActive == true &&
      access?.maintenance == false;
  bool get whatsapp => access?.modules['whatsapp'] == true;
  bool _valid(int e) => !_dead && e == _epoch;
  void changed() {
    if (!_dead) notifyListeners();
  }

  String message(Object e) {
    if (e is ApiFailure && e.status == 401) expired = true;
    return e is ApiFailure
        ? e.message
        : 'Não foi possível confirmar a operação.';
  }

  String operation() => List.generate(
    16,
    (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  Future<void> initialize([BrandChoice? next]) async {
    if (writing) return;
    final e = ++_epoch;
    _detail++;
    _list++;
    initializing = true;
    brand = null;
    access = null;
    items = [];
    selected = null;
    types = [];
    cities = [];
    conversations = [];
    counts = {};
    error = null;
    detailError = null;
    conversationError = null;
    loading = false;
    detailLoading = false;
    conversationLoading = false;
    search = '';
    status = '';
    type = '';
    city = '';
    tag = '';
    filtered = 0;
    more = false;
    changed();
    try {
      final set = await workspace.brands(session);
      if (!_valid(e)) return;
      brands = set.items;
      final chosen = brands
          .where((x) => x.available && x.id == (next?.id ?? set.activeId))
          .firstOrNull;
      if (chosen == null) {
        error = 'Selecione uma organização ativa.';
        return;
      }
      if (next != null) await workspace.activateBrand(session, chosen.id);
      final a = await workspace.access(session, chosen.id);
      if (!_valid(e)) return;
      brand = chosen;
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
    if (!ready || writing || append && (!more || loading)) return;
    final e = _epoch, n = ++_list, b = brand!.id;
    loading = true;
    error = null;
    if (!append) {
      items = [];
      more = false;
    }
    changed();
    try {
      final r = await api.list(
        session,
        b,
        search: search,
        status: status,
        type: type,
        city: city,
        tag: tag,
        offset: append ? items.length : 0,
      );
      if (!_valid(e) || n != _list) return;
      items = [
        ...{
          if (append)
            for (final i in items) i.id: i,
          for (final i in r.items) i.id: i,
        }.values,
      ];
      types = r.types;
      cities = r.cities;
      counts = r.counts;
      filtered = r.filtered;
      more = r.more;
    } catch (x) {
      if (_valid(e) && n == _list) error = message(x);
    } finally {
      if (_valid(e) && n == _list) {
        loading = false;
        changed();
      }
    }
  }

  Future<void> select(ClientRecord? item) async {
    if (writing) return;
    final e = _epoch, n = ++_detail;
    selected = item;
    conversations = [];
    detailError = null;
    conversationError = null;
    detailLoading = item != null;
    conversationLoading = false;
    changed();
    if (item == null || !ready) return;
    final b = brand!.id;
    bool valid() => _valid(e) && n == _detail && selected?.id == item.id;
    try {
      final fresh = await api.detail(session, b, item.id);
      if (!valid()) return;
      selected = fresh;
    } catch (x) {
      if (valid()) {
        detailError = message(x);
      }
    } finally {
      if (valid()) {
        detailLoading = false;
        changed();
      }
    }
    if (valid() && detailError == null && whatsapp) {
      conversationLoading = true;
      changed();
      try {
        final list = await api.conversations(session, b, item.id);
        if (valid()) conversations = list;
      } catch (x) {
        if (valid()) conversationError = message(x);
      } finally {
        if (valid()) {
          conversationLoading = false;
          changed();
        }
      }
    }
  }

  Future<void> save(JsonMap fields, String op, {ClientRecord? existing}) async {
    if (!ready || writing) throw const ApiFailure('Ação indisponível.');
    final e = _epoch, b = brand!.id;
    writing = true;
    changed();
    ClientRecord? result;
    try {
      result = await api.save(
        session,
        b,
        fields,
        existing: existing,
        operation: op,
      );
    } finally {
      if (_valid(e)) {
        writing = false;
        changed();
      }
    }
    if (!_valid(e)) return;
    await load();
    if (_valid(e)) await select(result);
  }

  Future<void> archive(ClientRecord c) async {
    if (!ready || writing) throw const ApiFailure('Ação indisponível.');
    final e = _epoch, b = brand!.id;
    writing = true;
    changed();
    try {
      await api.archive(session, b, c);
    } finally {
      if (_valid(e)) {
        writing = false;
        changed();
      }
    }
    if (_valid(e)) {
      await select(null);
      await load();
    }
  }

  Future<void> saveType(JsonMap fields, String op, {JsonMap? existing}) async {
    if (!ready || writing) throw const ApiFailure('Ação indisponível.');
    final e = _epoch, b = brand!.id;
    writing = true;
    changed();
    try {
      await api.saveType(session, b, fields, existing: existing, operation: op);
    } finally {
      if (_valid(e)) {
        writing = false;
        changed();
      }
    }
    if (_valid(e)) await load();
  }

  @override
  void dispose() {
    _dead = true;
    super.dispose();
  }
}
