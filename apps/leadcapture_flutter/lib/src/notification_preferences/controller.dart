import 'package:flutter/foundation.dart';
import '../backend.dart';
import '../workspace/api.dart';
import 'api.dart';

class PreferenceController extends ChangeNotifier {
  PreferenceController(this.session, this.brand, this.api);
  final Session session;
  final String brand;
  final NotificationPreferencesBackend api;
  PreferenceSnapshot? snapshot;
  final draft = <String, Map<String, bool>>{};
  bool loading = true,
      saving = false,
      stale = false,
      dead = false,
      expired = false;
  String? error;
  int _request = 0;
  bool get editable =>
      !loading && !saving && !stale && !expired && snapshot?.editable == true;
  int get dirtyCount => draft.values.fold(0, (sum, p) => sum + p.length);
  void changed() {
    if (!dead) notifyListeners();
  }

  String message(Object e) {
    if (e is ApiFailure && e.status == 401) {
      expired = true;
      snapshot = null;
      draft.clear();
    }
    return e is ApiFailure
        ? e.message
        : 'Não foi possível confirmar as preferências.';
  }

  Future<void> load({bool discard = false}) async {
    if (saving || dead || expired) return;
    if (discard) draft.clear();
    final n = ++_request;
    loading = true;
    error = null;
    changed();
    try {
      final fresh = await api.load(session, brand);
      if (dead || n != _request) return;
      reconcile(fresh);
      stale = false;
    } catch (e) {
      if (!dead && n == _request) {
        error = message(e);
        stale = snapshot != null;
      }
    } finally {
      if (!dead && n == _request) {
        loading = false;
        changed();
      }
    }
  }

  bool value(PreferenceEvent e, String key) =>
      draft[e.key]?[key] ?? e.channels[key]!.value;
  void set(PreferenceEvent event, String key, bool value) {
    if (!editable || !event.channels.containsKey(key)) return;
    final current = snapshot!.events
        .where((x) => x.key == event.key)
        .firstOrNull;
    if (current == null || current.revision != event.revision) return;
    final channel = current.channels[key]!;
    if (!channel.editable) return;
    if (value == channel.value) {
      draft[event.key]?.remove(key);
      if (draft[event.key]?.isEmpty == true) draft.remove(event.key);
    } else {
      if (channel.mandatory && !value) return;
      draft.putIfAbsent(event.key, () => {})[key] = value;
    }
    changed();
  }

  void discard() {
    draft.clear();
    changed();
  }

  void reconcile(PreferenceSnapshot fresh) {
    final retained = <String, Map<String, bool>>{};
    for (final e in fresh.events) {
      for (final entry in (draft[e.key] ?? {}).entries) {
        final channel = e.channels[entry.key];
        if (channel != null &&
            channel.editable &&
            (!channel.mandatory || entry.value) &&
            channel.value != entry.value) {
          retained.putIfAbsent(e.key, () => {})[entry.key] = entry.value;
        }
      }
    }
    draft
      ..clear()
      ..addAll(retained);
    snapshot = fresh;
  }

  bool matches(
    PreferenceSnapshot fresh,
    Map<String, Map<String, bool>> requested,
  ) {
    for (final row in requested.entries) {
      final e = fresh.events.where((x) => x.key == row.key).firstOrNull;
      if (e == null) return false;
      for (final p in row.value.entries) {
        if (e.channels[p.key]?.value != p.value) return false;
      }
    }
    return true;
  }

  Future<bool> save() async {
    if (!editable || draft.isEmpty || draft.length > 80) return false;
    final requested = {
      for (final row in draft.entries) row.key: Map<String, bool>.of(row.value),
    };
    final changes = <JsonMap>[
      for (final e in snapshot!.events)
        if (requested.containsKey(e.key))
          {
            'event_key': e.key,
            'revision': e.revision,
            'patch': requested[e.key],
          },
    ];
    saving = true;
    error = null;
    changed();
    try {
      final fresh = await api.save(session, brand, changes);
      if (dead) return false;
      final confirmed = matches(fresh, requested);
      reconcile(fresh);
      stale = false;
      if (!confirmed) {
        error =
            'Algumas configurações não coincidem com o pedido. Confira os valores atuais.';
        return false;
      }
      draft.clear();
      return true;
    } catch (e) {
      if (dead) return false;
      error = message(e);
      if (expired) return false;
      // Read back only; never resend a settings mutation after an ambiguous reply.
      try {
        final fresh = await api.load(session, brand);
        if (dead) return false;
        final confirmed = matches(fresh, requested);
        reconcile(fresh);
        stale = false;
        if (confirmed) {
          draft.clear();
          error = null;
          return true;
        }
        error =
            'Alteração não confirmada. Valores atuais recuperados; revise as mudanças restantes.';
      } catch (_) {
        stale = true;
        error =
            'Não foi possível confirmar o estado. Atualize antes de salvar novamente.';
      }
      return false;
    } finally {
      if (!dead) {
        saving = false;
        changed();
      }
    }
  }

  @override
  void dispose() {
    dead = true;
    _request++;
    super.dispose();
  }
}
