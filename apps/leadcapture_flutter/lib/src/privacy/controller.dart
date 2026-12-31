import 'package:flutter/foundation.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';

class PrivacyController extends ChangeNotifier {
  PrivacyController(this.session, this.api, this.marker);
  final Session session;
  final PrivacyBackend api;
  final PrivacyMarker marker;
  PrivacySnapshot? snapshot;
  String? pending, error, info;
  bool loading = true,
      writing = false,
      expired = false,
      markerReady = false,
      _dead = false;
  String get user => str(session.user['id']);
  bool get canCreate =>
      !loading &&
      !writing &&
      !expired &&
      markerReady &&
      pending == null &&
      snapshot?.enabled == true &&
      snapshot?.active == null;
  bool get canWithdraw =>
      !loading &&
      !writing &&
      !expired &&
      pending == null &&
      snapshot?.active != null;
  bool get blocked => writing || pending != null;
  void changed() {
    if (!_dead) notifyListeners();
  }

  String message(Object e) {
    if (e is ApiFailure && e.status == 401) {
      expired = true;
      snapshot = null;
    }
    return e is ApiFailure
        ? e.message
        : 'Não foi possível confirmar a solicitação.';
  }

  Future<void> initialize() async {
    loading = true;
    error = null;
    changed();
    try {
      pending = await marker.read(user);
      markerReady = true;
    } catch (_) {
      markerReady = false;
      error = 'Recuperação local indisponível; novo pedido bloqueado.';
    }
    await load();
  }

  Future<void> load() async {
    if (writing || expired) return;
    loading = true;
    changed();
    try {
      final r = await api.read(session);
      if (!_dead) snapshot = r;
    } catch (e) {
      if (!_dead) {
        snapshot = null;
        error = message(e);
      }
    } finally {
      if (!_dead) {
        loading = false;
        changed();
      }
    }
  }

  Future<void> create(String password) async {
    if (!canCreate) return;
    final op = privacyOperation();
    writing = true;
    error = null;
    info = null;
    changed();
    try {
      await marker.write(user, op);
      if (_dead) return;
      pending = op;
      changed();
      final r = await api.create(session, op, password);
      if (!_dead) await finish(r);
    } catch (e) {
      if (!_dead) {
        error = message(e);
        if (pending != null) {
          info = 'Confira o protocolo antes de tentar novamente.';
        }
      }
    } finally {
      if (!_dead) {
        writing = false;
        changed();
        if (pending == null) await load();
      }
    }
  }

  Future<void> finish(PrivacyResult r) async {
    if (r.outcome == 'unconfirmed') {
      info =
          'Protocolo ainda não localizado. Você pode encerrar esta tentativa antes de repetir.';
      return;
    }
    if (r.request != null &&
        r.request!.operation != pending &&
        r.outcome != 'already_open') {
      throw const ApiFailure('Protocolo divergente.');
    }
    try {
      await marker.clear(user);
      pending = null;
    } catch (_) {
      markerReady = false;
      info =
          'Operação confirmada; armazenamento local não foi limpo. Confira novamente.';
      return;
    }
    info = switch (r.outcome) {
      'recorded' =>
        'Solicitação registrada para análise. Nenhum dado foi excluído.',
      'already_open' =>
        'Já existe uma solicitação em andamento. Nenhuma duplicata foi criada.',
      _ => 'Tentativa encerrada sem novo pedido.',
    };
  }

  Future<void> check({bool retire = false}) async {
    final op = pending;
    if (op == null || writing || expired) return;
    writing = true;
    error = null;
    info = null;
    changed();
    try {
      final r = await api.receipt(session, op, retire: retire);
      if (!_dead) await finish(r);
    } catch (e) {
      if (!_dead) error = message(e);
    } finally {
      if (!_dead) {
        writing = false;
        changed();
        if (pending == null) await load();
      }
    }
  }

  Future<void> withdraw(String password) async {
    final request = snapshot?.active;
    if (!canWithdraw || request == null) return;
    writing = true;
    error = null;
    info = null;
    changed();
    try {
      final r = await api.withdraw(session, request, password);
      if (!_dead && r.request?.status == 'withdrawn') {
        info = 'Solicitação retirada. Nenhum dado foi excluído.';
      }
    } catch (e) {
      if (!_dead) {
        error = message(e);
        info = 'Confira o estado do pedido antes de repetir.';
      }
    } finally {
      if (!_dead) {
        writing = false;
        changed();
        await load();
      }
    }
  }

  @override
  void dispose() {
    _dead = true;
    super.dispose();
  }
}
