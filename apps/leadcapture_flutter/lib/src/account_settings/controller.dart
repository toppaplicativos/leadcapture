import 'package:flutter/foundation.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';

class AccountSettingsController extends ChangeNotifier {
  AccountSettingsController(
    this.session,
    this.workspace,
    this.api,
    this.marker,
  );
  final Session session;
  final WorkspaceBackend workspace;
  final AccountSettingsBackend api;
  final PasswordMarker marker;
  BrandChoice? brand;
  List<BrandChoice> choices = [];
  WorkspaceAccess? access;
  AccountSnapshot? snapshot;
  AccountProfile? profile;
  String name = '', phone = '';
  String? pending, error, info;
  bool initial = true,
      loading = false,
      writing = false,
      dirty = false,
      expired = false,
      stale = false,
      markerReady = false,
      passwordCommitted = false;
  int _epoch = 0;
  bool _dead = false;
  bool get ready =>
      !initial &&
      !expired &&
      brand != null &&
      access?.brandActive == true &&
      access?.maintenance == false;
  bool get editable =>
      ready &&
      !stale &&
      !loading &&
      !writing &&
      snapshot?.editable == true &&
      pending == null &&
      !passwordCommitted;
  bool get blocked => dirty || writing || pending != null;
  String get userId => str(session.user['id']);
  void changed() {
    if (!_dead) notifyListeners();
  }

  bool valid(int e) => !_dead && e == _epoch;
  String message(Object e) {
    if (e is ApiFailure && e.status == 401) {
      expired = true;
      profile = null;
      snapshot = null;
    }
    return e is ApiFailure
        ? e.message
        : 'Não foi possível confirmar a operação.';
  }

  Future<void> initialize([BrandChoice? selection]) async {
    if (blocked) return;
    final e = ++_epoch;
    initial = true;
    loading = false;
    brand = null;
    access = null;
    snapshot = null;
    profile = null;
    error = null;
    info = null;
    stale = false;
    markerReady = false;
    passwordCommitted = false;
    changed();
    try {
      final set = await workspace.brands(session);
      if (!valid(e)) return;
      choices = set.items;
      final b = choices
          .where((x) => x.available && x.id == (selection?.id ?? set.activeId))
          .firstOrNull;
      if (b == null) {
        error = 'Selecione uma organização ativa.';
        return;
      }
      if (selection != null) await workspace.activateBrand(session, b.id);
      final a = await workspace.access(session, b.id);
      if (!valid(e)) return;
      brand = b;
      access = a;
      pending = await marker.read(userId);
      markerReady = true;
    } catch (x) {
      if (valid(e)) error = message(x);
    } finally {
      if (valid(e)) {
        initial = false;
        changed();
      }
    }
    if (valid(e) && ready) await load();
  }

  Future<void> load() async {
    if (!ready || loading || writing) return;
    final e = _epoch;
    loading = true;
    error = null;
    changed();
    try {
      final out = await api.read(session, brand!.id);
      if (!valid(e)) return;
      snapshot = out;
      profile = out.profile;
      if (!dirty) {
        name = profile!.name;
        phone = profile!.phone;
      }
      if (stale) {
        dirty = false;
        name = profile!.name;
        phone = profile!.phone;
      }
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

  void edit({String? name, String? phone}) {
    if (!editable) return;
    if (name != null) this.name = name;
    if (phone != null) this.phone = phone;
    dirty = this.name != profile?.name || this.phone != profile?.phone;
    info = null;
    changed();
  }

  void discard() {
    if (writing) return;
    name = profile?.name ?? '';
    phone = profile?.phone ?? '';
    dirty = false;
    info = null;
    changed();
  }

  Future<void> saveProfile() async {
    final p = profile;
    if (!editable || !dirty || p == null || name.trim().isEmpty) return;
    final e = _epoch,
        b = brand!.id,
        wantName = name.trim(),
        wantPhone = phone.trim();
    writing = true;
    error = null;
    info = null;
    changed();
    try {
      final saved = await api.save(session, b, p.revision, wantName, wantPhone);
      if (!valid(e)) return;
      if (saved.name != wantName || saved.phone != wantPhone) {
        throw const ApiFailure('Resposta de perfil divergente.');
      }
      profile = saved;
      name = saved.name;
      phone = saved.phone;
      dirty = false;
      info = 'Dados da conta atualizados.';
    } catch (x) {
      if (!valid(e)) return;
      error = message(x);
      if (x is ApiFailure && x.status == 409) {
        stale = true;
      }
      if (!expired &&
          (x is! ApiFailure || x.status == null || x.status! >= 500)) {
        try {
          final out = await api.read(session, b);
          if (!valid(e)) return;
          snapshot = out;
          profile = out.profile;
          if (out.profile.name == wantName && out.profile.phone == wantPhone) {
            dirty = false;
            name = wantName;
            phone = wantPhone;
            error = null;
            info = 'Dados confirmados após recuperar a conexão.';
          } else {
            stale = true;
            info = 'Alteração não confirmada. Revise os dados atuais.';
          }
        } catch (_) {
          if (valid(e)) {
            stale = true;
            info = 'Não foi possível recuperar o estado da conta.';
          }
        }
      }
    } finally {
      if (valid(e)) {
        writing = false;
        changed();
      }
    }
  }

  Future<bool> changePassword(String current, String next) async {
    final p = profile;
    if (!editable || !markerReady || p == null) return false;
    final e = _epoch, b = brand!.id, op = newAccountOp();
    writing = true;
    error = null;
    info = null;
    changed();
    try {
      await marker.write(userId, op);
      if (!valid(e)) return false;
      pending = op;
      changed();
      final out = await api.password(session, b, p.revision, op, current, next);
      if (!valid(e)) return false;
      return await finish(out);
    } catch (x) {
      if (!valid(e)) return false;
      error = message(x);
      if (pending != null) {
        info =
            'Resultado não confirmado. Consulte ou encerre a tentativa antes de alterar novamente.';
      }
      return false;
    } finally {
      if (valid(e)) {
        writing = false;
        changed();
      }
    }
  }

  Future<bool> finish(PasswordReceipt out) async {
    if (out.operation != pending) {
      throw const ApiFailure('Recibo não corresponde à tentativa.');
    }
    if (out.outcome == 'unconfirmed') {
      info =
          'Nenhum recibo encontrado. Você pode cancelar a tentativa para impedir alteração tardia.';
      return false;
    }
    if (out.outcome == 'committed') passwordCommitted = true;
    try {
      await marker.clear(userId);
      pending = null;
    } catch (_) {
      markerReady = false;
      if (!passwordCommitted) {
        info = 'Tentativa encerrada; não foi possível limpar o marcador local.';
        return false;
      }
    }
    info = passwordCommitted
        ? 'Senha atualizada. Entre novamente.'
        : 'Tentativa cancelada, nenhuma alteração tardia será aceita.';
    return passwordCommitted;
  }

  Future<bool> check({bool retire = false}) async {
    final op = pending;
    if (!ready || writing || op == null) return false;
    final e = _epoch, b = brand!.id;
    writing = true;
    error = null;
    info = null;
    changed();
    try {
      final out = await api.receipt(session, b, op, retire: retire);
      if (!valid(e)) return false;
      return await finish(out);
    } catch (x) {
      if (valid(e)) error = message(x);
      return false;
    } finally {
      if (valid(e)) {
        writing = false;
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
