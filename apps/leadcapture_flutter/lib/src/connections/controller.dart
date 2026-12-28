import 'dart:math';
import 'package:flutter/foundation.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';

class ConnectionsController extends ChangeNotifier {
  ConnectionsController(this.session, this.workspace, this.backend);
  final Session session;
  final WorkspaceBackend workspace;
  final ConnectionsBackend backend;
  List<BrandChoice> brands = [];
  BrandChoice? brand;
  WorkspaceAccess? access;
  List<WhatsAppConnection> items = [];
  String? selectedId, error, actionError, unlinkWarning;
  Uint8List? qr;
  String? code;
  bool initializing = true, loading = false, writing = false, expired = false;
  bool _dead = false, _pollingLink = false;
  int _epoch = 0, _request = 0, _link = 0;

  WhatsAppConnection? get selected =>
      items.where((i) => i.id == selectedId).firstOrNull;
  bool get ready =>
      !initializing &&
      !expired &&
      brand != null &&
      access?.brandActive == true &&
      access?.maintenance == false &&
      access?.modules['whatsapp'] == true;
  int get online => items.where((i) => i.connected).length;
  int get waiting => items.where((i) => i.connecting).length;
  int get offline => items.length - online - waiting;
  bool _valid(int v) => !_dead && _epoch == v;
  bool _linkValid(int v, int l, String id) =>
      _valid(v) && l == _link && selectedId == id;
  void changed() {
    if (!_dead) notifyListeners();
  }

  String _message(Object e) {
    if (e is ApiFailure && e.status == 401) expired = true;
    return e is ApiFailure
        ? e.message
        : 'Não foi possível confirmar. Atualize antes de tentar novamente.';
  }

  void suspendLink() {
    _link++;
    qr = null;
    code = null;
    _pollingLink = false;
    changed();
  }

  void hideLink() {
    _link++;
    selectedId = null;
    qr = null;
    code = null;
    actionError = null;
    _pollingLink = false;
    changed();
  }

  Future<void> initialize([BrandChoice? next]) async {
    if (writing) return;
    final epoch = ++_epoch;
    _request++;
    hideLink();
    initializing = true;
    loading = false;
    brand = null;
    access = null;
    items = [];
    error = null;
    unlinkWarning = null;
    changed();
    try {
      final set = await workspace.brands(session);
      if (!_valid(epoch)) return;
      brands = set.items;
      final chosen = brands
          .where((b) => b.id == (next?.id ?? set.activeId) && b.available)
          .firstOrNull;
      if (chosen == null) {
        error = 'Selecione uma organização ativa.';
        return;
      }
      if (next != null) await workspace.activateBrand(session, chosen.id);
      final a = await workspace.access(session, chosen.id);
      if (!_valid(epoch)) return;
      brand = chosen;
      access = a;
    } catch (e) {
      if (_valid(epoch)) error = _message(e);
    } finally {
      if (_valid(epoch)) {
        initializing = false;
        changed();
      }
    }
    if (_valid(epoch) && ready) await load();
  }

  Future<void> load({bool quiet = false}) async {
    if (!ready || writing || loading) return;
    final epoch = _epoch, n = ++_request, b = brand!.id;
    loading = true;
    if (!quiet) {
      error = null;
      changed();
    }
    try {
      final result = await backend.list(session, b);
      if (!_valid(epoch) || n != _request) return;
      items = result;
      error = null;
      if (selectedId != null && selected == null) {
        hideLink();
      }
      if (selected?.connected == true) {
        qr = null;
        code = null;
      }
    } catch (e) {
      if (_valid(epoch) && n == _request) error = _message(e);
    } finally {
      if (_valid(epoch) && n == _request) {
        loading = false;
        changed();
      }
    }
  }

  void _replace(WhatsAppConnection c) {
    if (c.id.isEmpty) {
      throw const ApiFailure('Identificador da seção inválido.');
    }
    final index = items.indexWhere((i) => i.id == c.id);
    if (index < 0) {
      items = [c, ...items];
    } else {
      items = [...items]..[index] = c;
    }
  }

  Future<WhatsAppConnection?> create(String name, String operationId) async {
    if (!ready || writing) return null;
    final epoch = _epoch, b = brand!.id;
    _request++;
    loading = false;
    writing = true;
    error = null;
    changed();
    try {
      final c = await backend.create(session, b, name, operationId);
      if (!_valid(epoch)) return null;
      _replace(c);
      return c;
    } catch (e) {
      if (_valid(epoch)) error = _message(e);
      return null;
    } finally {
      if (_valid(epoch)) {
        writing = false;
        changed();
      }
    }
  }

  String newOperation() {
    final r = Random.secure();
    return List.generate(
      16,
      (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  void openLink(WhatsAppConnection c) {
    if (!ready || writing || !items.any((i) => i.id == c.id)) return;
    _request++;
    loading = false;
    _link++;
    selectedId = c.id;
    qr = null;
    code = null;
    actionError = null;
    _pollingLink = false;
    changed();
  }

  Future<void> requestLink({String? phone}) async {
    final c = selected;
    if (!ready ||
        writing ||
        c == null ||
        c.connected ||
        c.status == 'pairing') {
      return;
    }
    if (phone != null && (c.everConnected || c.connecting)) return;
    final epoch = _epoch, l = ++_link, id = c.id, b = brand!.id;
    _request++;
    loading = false;
    _pollingLink = false;
    writing = true;
    actionError = null;
    qr = null;
    code = null;
    changed();
    try {
      final result = phone == null
          ? await backend.connect(session, b, id)
          : await backend.pairing(session, b, id, phone);
      if (!_valid(epoch)) return;
      if (result.connection.id != id) {
        throw const ApiFailure('Resposta de seção inválida.');
      }
      _replace(result.connection);
      if (_linkValid(epoch, l, id)) {
        qr = result.qr;
        code = result.code;
      }
    } catch (e) {
      if (_linkValid(epoch, l, id)) actionError = _message(e);
    } finally {
      if (_valid(epoch)) {
        writing = false;
        changed();
      }
    }
  }

  Future<void> pollLink() async {
    final c = selected;
    if (!ready || c == null || writing || _pollingLink || c.connected) return;
    final epoch = _epoch, l = _link, id = c.id, b = brand!.id;
    _pollingLink = true;
    try {
      final result = await backend.qr(session, b, id);
      if (!_linkValid(epoch, l, id)) return;
      if (result.connection.id != id) {
        throw const ApiFailure('Resposta de seção inválida.');
      }
      _replace(result.connection);
      qr = result.qr;
      if (result.connection.connected ||
          result.connection.status != 'pairing') {
        code = null;
      }
      if (result.connection.connecting || result.connection.connected) {
        actionError = null;
      }
    } catch (e) {
      if (_linkValid(epoch, l, id)) {
        qr = null;
        code = null;
        actionError = _message(e);
      }
    } finally {
      if (_linkValid(epoch, l, id)) {
        _pollingLink = false;
        changed();
      }
    }
  }

  Future<void> disconnect(WhatsAppConnection c) async {
    if (!ready ||
        writing ||
        !items.any((i) => i.id == c.id && (i.connected || i.connecting))) {
      return;
    }
    final epoch = _epoch, b = brand!.id;
    _request++;
    loading = false;
    _link++;
    _pollingLink = false;
    qr = null;
    code = null;
    writing = true;
    error = null;
    changed();
    try {
      final next = await backend.disconnect(session, b, c.id);
      if (!_valid(epoch)) return;
      if (next.id != c.id) {
        throw const ApiFailure('Resposta de seção inválida.');
      }
      _replace(next);
      if (next.raw['localStopped'] == true &&
          next.raw['remoteLogoutConfirmed'] != true) {
        unlinkWarning =
            'Seção interrompida neste sistema. Remova o aparelho também no WhatsApp do telefone para confirmar a desvinculação.';
        if (selectedId == c.id) actionError = unlinkWarning;
      }
    } catch (e) {
      if (_valid(epoch)) error = _message(e);
    } finally {
      if (_valid(epoch)) {
        writing = false;
        changed();
      }
    }
  }

  @override
  void dispose() {
    _dead = true;
    _epoch++;
    _link++;
    qr = null;
    code = null;
    super.dispose();
  }
}
