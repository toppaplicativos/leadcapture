import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../backend.dart';
import '../crm/api.dart' show leadTags;
import '../workspace/api.dart';

bool flag(dynamic v) => v == true || v == 1 || v == '1' || v == 'true';
int number(dynamic v) => int.tryParse(str(v)) ?? 0;
DateTime? inboxDate(dynamic value) {
  final n = num.tryParse(str(value));
  if (n != null && n > 0) {
    return DateTime.fromMillisecondsSinceEpoch(
      (n > 100000000000 ? n : n * 1000).toInt(),
    ).toLocal();
  }
  return DateTime.tryParse(str(value))?.toLocal();
}

class InboxLaunch {
  const InboxLaunch(this.session, this.brand, this.id, this.phone);
  final Session session;
  final String brand, id, phone;
}

class InboxThread {
  InboxThread(this.raw);
  final JsonMap raw;
  String get id => str(raw['id']);
  String get name {
    final jid = str(raw['remote_jid']);
    final lid = jid.endsWith('@lid') ? jid.split('@').first : '';
    for (final key in ['contact_push_name', 'contact_name']) {
      final n = str(raw[key]).trim();
      if (n.isNotEmpty &&
          (lid.isEmpty || n.replaceAll(RegExp(r'\D'), '') != lid)) {
        return n;
      }
    }
    return phone.isNotEmpty ? phone : 'Contato sem número verificado';
  }

  String get phone {
    final jid = RegExp(
      r'^([1-9][0-9]{9,14})@s\.whatsapp\.net$',
    ).firstMatch(str(raw['remote_jid']));
    if (jid == null || group) return '';
    final digits = jid.group(1)!;
    final stored = str(raw['contact_phone']);
    final normalized = stored.replaceAll(RegExp(r'\D'), '');
    final self = str(raw['instance_phone']).replaceAll(RegExp(r'\D'), '');
    if (self == digits || (normalized.isNotEmpty && normalized != digits)) {
      return '';
    }
    return normalized.isEmpty ? digits : stored;
  }

  String get preview => str(raw['last_message_text'], 'Sem mensagem');
  String get status => str(raw['status'], 'open');
  String get instance => str(raw['instance_name'], 'WhatsApp');
  bool get connected => raw['instance_status'] == 'connected';
  bool get group => flag(raw['is_group']);
  bool get fromMe => flag(raw['last_message_from_me']);
  int get unread => number(raw['unread_count']);
  DateTime? get last => inboxDate(raw['last_message_at']);
  String get notes => str(raw['notes']);
  String get mode => str(raw['ai_mode'], 'manual');
  String get stage => str(raw['pipeline_stage'], 'new');
  List<String> get tags => leadTags(raw['tags']);
}

class InboxMessage {
  InboxMessage(this.raw);
  final JsonMap raw;
  String get id => str(raw['id']);
  String get type => str(raw['message_type'], 'text');
  String get body => str(raw['body'] ?? raw['message_text']);
  bool get outgoing => flag(raw['from_me']);
  String get status => str(raw['status']);
  DateTime? get date =>
      inboxDate(raw['message_timestamp']) ?? inboxDate(raw['created_at']);
  String get filename => str(raw['media_filename']);
}

class ReplyReceipt {
  ReplyReceipt(this.raw);
  final JsonMap raw;
  String get id => str(raw['operation_id']);
  String get thread => str(raw['conversation_id']);
  String get state => str(raw['state']);
  String get remoteId => str(raw['remote_id']);
  String get reason => str(raw['reason']);
  bool get unresolved => state == 'pending' || state == 'uncertain';
  String get label => switch (state) {
    'confirmed' => 'Envio confirmado pelo WhatsApp',
    'cancelled' => 'Solicitação não localizada e cancelada.',
    'reviewed' => 'Envio incerto revisado. Não será repetido.',
    'blocked' =>
      reason == 'recipient_blocked'
          ? 'Envio bloqueado: contato não deseja receber mensagens.'
          : 'Envio bloqueado antes do disparo.',
    'pending' => 'Envio em processamento. Não reenvie.',
    _ => 'Confirmação indisponível. Não reenvie.',
  };
}

class InboxList {
  InboxList(JsonMap j)
    : items = objects(
        j['conversations'],
      ).map(InboxThread.new).where((x) => x.id.isNotEmpty).toList(),
      more = flag(j['more']),
      counts = object(j['counts']);
  final List<InboxThread> items;
  final bool more;
  final JsonMap counts;
}

class InboxHistory {
  InboxHistory(JsonMap j)
    : items = objects(
        j['messages'],
      ).map(InboxMessage.new).where((x) => x.id.isNotEmpty).toList(),
      receipts = objects(j['receipts']).map(ReplyReceipt.new).toList(),
      pending = j['pending'] is Map ? ReplyReceipt(object(j['pending'])) : null,
      cursor = j['cursor'] is Map ? object(j['cursor']) : null,
      canReply = flag(j['can_reply']);
  final List<InboxMessage> items;
  final List<ReplyReceipt> receipts;
  final ReplyReceipt? pending;
  final JsonMap? cursor;
  final bool canReply;
}

abstract interface class InboxBackend {
  Future<InboxList> list(
    Session s,
    String brand, {
    String search = '',
    String filter = 'all',
    int offset = 0,
  });
  Future<InboxHistory> history(
    Session s,
    String brand,
    String id, {
    JsonMap? cursor,
  });
  Future<void> patch(Session s, String brand, String id, JsonMap data);
  Future<ReplyReceipt> reply(
    Session s,
    String brand,
    String id,
    String op,
    String text,
  );
  Future<ReplyReceipt?> receipt(Session s, String brand, String id, String op);
  Future<ReplyReceipt> close(Session s, String brand, String id, String op);
}

class HttpInboxBackend implements InboxBackend {
  HttpInboxBackend({http.Client? client, String origin = apiOrigin})
    : _client = client ?? http.Client(),
      _origin = Uri.parse(origin) {
    if ((_origin.scheme != 'https' &&
            !(_origin.scheme == 'http' &&
                ['127.0.0.1', 'localhost'].contains(_origin.host))) ||
        _origin.userInfo.isNotEmpty ||
        _origin.hasQuery ||
        _origin.hasFragment ||
        !['', '/'].contains(_origin.path)) {
      throw ArgumentError('Origem inválida');
    }
  }
  final http.Client _client;
  final Uri _origin;
  Future<JsonMap> _call(
    Session s,
    String brand,
    String path, {
    String method = 'GET',
    JsonMap? body,
    Map<String, String>? query,
  }) async {
    if (brand.isEmpty) throw const ApiFailure('Organização não confirmada.');
    final request =
        http.Request(
            method,
            _origin
                .resolve('/api/inbox-native$path')
                .replace(queryParameters: query),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Accept': 'application/json',
            'Content-Type': 'application/json',
            'Authorization': 'Bearer ${s.token}',
            'x-brand-id': brand,
          });
    if (body != null) request.body = jsonEncode(body);
    try {
      final res = await http.Response.fromStream(
        await _client.send(request).timeout(const Duration(seconds: 45)),
      ).timeout(const Duration(seconds: 45));
      final j = object(jsonDecode(res.body));
      if (res.statusCode != 200 ||
          j['success'] != true ||
          j['brand_id'] != brand) {
        throw ApiFailure(
          res.statusCode == 401
              ? 'Sua sessão expirou.'
              : res.statusCode == 403
              ? 'Mensagens indisponíveis para esta organização.'
              : 'Não foi possível confirmar a operação.',
          status: res.statusCode,
        );
      }
      return j;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure('Não foi possível confirmar a conexão.');
    }
  }

  String _thread(String id) => '/conversations/${Uri.encodeComponent(id)}';
  @override
  Future<InboxList> list(
    Session s,
    String brand, {
    String search = '',
    String filter = 'all',
    int offset = 0,
  }) async => InboxList(
    await _call(
      s,
      brand,
      '/conversations',
      query: {'search': search, 'filter': filter, 'offset': '$offset'},
    ),
  );
  @override
  Future<InboxHistory> history(
    Session s,
    String brand,
    String id, {
    JsonMap? cursor,
  }) async => InboxHistory(
    await _call(
      s,
      brand,
      '${_thread(id)}/messages',
      query: cursor == null
          ? null
          : {'before_at': str(cursor['at']), 'before_id': str(cursor['id'])},
    ),
  );
  @override
  Future<void> patch(Session s, String brand, String id, JsonMap data) async {
    await _call(s, brand, _thread(id), method: 'PATCH', body: data);
  }

  @override
  Future<ReplyReceipt> reply(
    Session s,
    String brand,
    String id,
    String op,
    String text,
  ) async {
    final j = await _call(
      s,
      brand,
      '${_thread(id)}/reply',
      method: 'POST',
      body: {'operationId': op, 'message': text},
    );
    final r = ReplyReceipt(object(j['receipt']));
    if (r.id != op ||
        r.thread != id ||
        ![
          'confirmed',
          'blocked',
          'uncertain',
          'pending',
          'cancelled',
          'reviewed',
        ].contains(r.state)) {
      throw const ApiFailure('Recibo inválido.');
    }
    return r;
  }

  @override
  Future<ReplyReceipt> close(
    Session s,
    String brand,
    String id,
    String op,
  ) async {
    final j = await _call(
      s,
      brand,
      '${_thread(id)}/replies/${Uri.encodeComponent(op)}/close',
      method: 'POST',
      body: {'acknowledge': true},
    );
    final r = ReplyReceipt(object(j['receipt']));
    if (r.id != op || r.thread != id) {
      throw const ApiFailure('Recibo inválido.');
    }
    return r;
  }

  @override
  Future<ReplyReceipt?> receipt(
    Session s,
    String brand,
    String id,
    String op,
  ) async {
    final j = await _call(
      s,
      brand,
      '${_thread(id)}/replies/${Uri.encodeComponent(op)}',
    );
    if (j['receipt'] == null) return null;
    final r = ReplyReceipt(object(j['receipt']));
    if (r.id != op || r.thread != id) {
      throw const ApiFailure('Recibo inválido.');
    }
    return r;
  }
}

abstract interface class ReplyMarkerStore {
  Future<String?> read(String scope);
  Future<void> write(String scope, String operation);
  Future<void> clear(String scope);
}

class SecureReplyMarkerStore implements ReplyMarkerStore {
  const SecureReplyMarkerStore();
  static const store = FlutterSecureStorage();
  String key(String scope) => 'leadcapture.inbox.reply.v1.$scope';
  @override
  Future<String?> read(String scope) => store.read(key: key(scope));
  @override
  Future<void> write(String scope, String operation) =>
      store.write(key: key(scope), value: operation);
  @override
  Future<void> clear(String scope) => store.delete(key: key(scope));
}
