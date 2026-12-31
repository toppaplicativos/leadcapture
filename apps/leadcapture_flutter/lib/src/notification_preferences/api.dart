import 'dart:convert';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

const preferenceChannels = ['in_app_enabled', 'push_enabled', 'sound_enabled'];

class PreferenceChannel {
  PreferenceChannel(JsonMap j)
    : supported = j['supported'] == true,
      mandatory = j['mandatory'] == true,
      value = j['value'] == true,
      editable = j['editable'] == true {
    if ([
          'supported',
          'mandatory',
          'value',
          'editable',
        ].any((k) => j[k] is! bool) ||
        !supported && (value || editable || mandatory) ||
        mandatory && value && editable) {
      throw const ApiFailure('Canal não confirmado.');
    }
  }
  final bool supported, mandatory, value, editable;
}

class PreferenceEvent {
  PreferenceEvent(JsonMap j)
    : key = str(j['event_key']),
      title = str(j['title']),
      description = str(j['description']),
      category = str(j['category']),
      priority = str(j['priority']),
      critical = j['critical'] == true,
      inherited = j['inherited'] == true,
      revision = str(j['revision']),
      channels = {
        for (final k in preferenceChannels)
          k: PreferenceChannel(object(object(j['channels'])[k])),
      } {
    if (!RegExp(r'^[a-zA-Z0-9_.-]{1,120}$').hasMatch(key) ||
        title.isEmpty ||
        title.length > 190 ||
        description.length > 300 ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(revision) ||
        !['low', 'normal', 'high', 'critical'].contains(priority) ||
        j['critical'] is! bool ||
        j['inherited'] is! bool) {
      throw const ApiFailure('Evento não confirmado.');
    }
  }
  final String key, title, description, category, priority, revision;
  final bool critical, inherited;
  final Map<String, PreferenceChannel> channels;
}

class PreferenceSnapshot {
  PreferenceSnapshot(JsonMap j)
    : events = objects(j['events']).map(PreferenceEvent.new).toList(),
      editable = j['mutation_enabled'] == true,
      devices = j['registered_admin_devices'] is int
          ? j['registered_admin_devices'] as int
          : null {
    if (j['scope'] != 'account_admin' ||
        j['events'] is! List ||
        events.length != (j['events'] as List).length ||
        events.isEmpty ||
        events.length > 200 ||
        events.map((e) => e.key).toSet().length != events.length ||
        j['mutation_enabled'] is! bool ||
        j['native_device_registration'] != 'pending_brand_isolation' ||
        j['native_push_enabled'] != false ||
        j['registered_admin_devices'] != null &&
            (devices == null || devices! < 0)) {
      throw const ApiFailure('Preferências da conta não confirmadas.');
    }
  }
  final List<PreferenceEvent> events;
  final bool editable;
  final int? devices;
}

abstract interface class NotificationPreferencesBackend {
  Future<PreferenceSnapshot> load(Session s, String brand);
  Future<PreferenceSnapshot> save(
    Session s,
    String brand,
    List<JsonMap> changes,
  );
}

class HttpNotificationPreferencesBackend
    implements NotificationPreferencesBackend {
  HttpNotificationPreferencesBackend({
    http.Client? client,
    String origin = apiOrigin,
  }) : client = client ?? http.Client(),
       origin = Uri.parse(origin) {
    if (this.origin.userInfo.isNotEmpty ||
        this.origin.hasQuery ||
        this.origin.hasFragment ||
        !['', '/'].contains(this.origin.path) ||
        !(this.origin.scheme == 'https' ||
            this.origin.scheme == 'http' &&
                ['127.0.0.1', 'localhost'].contains(this.origin.host))) {
      throw ArgumentError('Origem inválida');
    }
  }
  final http.Client client;
  final Uri origin;
  Future<PreferenceSnapshot> request(
    Session s,
    String b,
    String path,
    JsonMap body,
  ) async {
    if (!RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(b)) {
      throw const ApiFailure('Organização inválida.');
    }
    try {
      final req =
          http.Request(
              'POST',
              origin.resolve('/api/notification-preferences-native$path'),
            )
            ..followRedirects = false
            ..headers.addAll({
              'Accept': 'application/json',
              'Authorization': 'Bearer ${s.token}',
              'x-brand-id': b,
              'Content-Type': 'application/json',
              'Cache-Control': 'no-store',
            })
            ..body = jsonEncode(body);
      final res = await http.Response.fromStream(
        await client.send(req).timeout(const Duration(seconds: 18)),
      ).timeout(const Duration(seconds: 12));
      if (res.bodyBytes.length > 500000) {
        throw const ApiFailure('Resposta muito extensa.');
      }
      final j = object(jsonDecode(utf8.decode(res.bodyBytes)));
      if (res.statusCode != 200 || j['success'] != true || j['brand_id'] != b) {
        throw ApiFailure(switch (j['error']) {
          'revision_conflict' =>
            'A configuração mudou. Revise suas preferências.',
          'mandatory_event' =>
            'Este evento obrigatório não pode ser silenciado neste canal.',
          'unsupported_channel' => 'Canal não suportado pelo evento.',
          'pilot_disabled' => 'Edição ainda não habilitada para esta conta.',
          _ =>
            res.statusCode == 401
                ? 'Sua sessão expirou.'
                : 'Não foi possível confirmar as preferências da conta.',
        }, status: res.statusCode);
      }
      return PreferenceSnapshot(j);
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure('Confira a conexão e atualize as preferências.');
    }
  }

  @override
  Future<PreferenceSnapshot> load(Session s, String brand) =>
      request(s, brand, '/list', {});
  @override
  Future<PreferenceSnapshot> save(
    Session s,
    String brand,
    List<JsonMap> changes,
  ) {
    if (changes.isEmpty || changes.length > 80) {
      throw const ApiFailure('Selecione até 80 eventos para salvar.');
    }
    return request(s, brand, '/save', {
      'scope': 'account_admin',
      'confirm': true,
      'changes': changes,
    });
  }
}
