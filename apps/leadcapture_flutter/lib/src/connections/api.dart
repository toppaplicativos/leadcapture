import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

class WhatsAppConnection {
  const WhatsAppConnection(this.raw);
  final JsonMap raw;
  String get id => str(raw['id']);
  String get name => str(raw['name'], 'WhatsApp');
  String get phone => str(raw['phone']);
  String get status => str(raw['status'], 'disconnected');
  bool get connected => status == 'connected';
  bool get manuallyStopped => raw['manuallyStopped'] == true;
  bool get connecting => ['connecting', 'qr_ready', 'pairing'].contains(status);
  bool get everConnected =>
      raw['lastConnectedAt'] != null && str(raw['lastConnectedAt']).isNotEmpty;
  DateTime? get lastConnected =>
      DateTime.tryParse(str(raw['lastConnectedAt']))?.toLocal();
  String get label => switch (status) {
    'connected' => 'Conectado',
    'connecting' => 'Conectando',
    'qr_ready' => 'Aguardando QR',
    'pairing' => 'Aguardando código',
    'error' => 'Precisa de atenção',
    _ => manuallyStopped ? 'Interrompida' : 'Desconectado',
  };
}

class LinkConnectionResult {
  LinkConnectionResult(JsonMap raw)
    : connection = WhatsAppConnection(object(raw['instance'])),
      qr = decodeConnectionQr(raw['qr']),
      code = RegExp(r'^[A-Z0-9]{8}$').hasMatch(str(raw['code']))
          ? str(raw['code'])
          : null;
  final WhatsAppConnection connection;
  final Uint8List? qr;
  final String? code;
}

Uint8List? decodeConnectionQr(dynamic value) {
  if (value is! String ||
      value.length > 250000 ||
      !value.startsWith('data:image/png;base64,')) {
    return null;
  }
  try {
    final bytes = base64Decode(value.substring(22));
    const png = [137, 80, 78, 71, 13, 10, 26, 10];
    if (bytes.length < 24 ||
        List.generate(8, (i) => bytes[i] == png[i]).contains(false)) {
      return null;
    }
    return bytes;
  } catch (_) {
    return null;
  }
}

abstract interface class ConnectionsBackend {
  Future<List<WhatsAppConnection>> list(Session session, String brand);
  Future<WhatsAppConnection> create(
    Session session,
    String brand,
    String name,
    String operationId,
  );
  Future<LinkConnectionResult> connect(
    Session session,
    String brand,
    String id,
  );
  Future<LinkConnectionResult> pairing(
    Session session,
    String brand,
    String id,
    String phone,
  );
  Future<LinkConnectionResult> qr(Session session, String brand, String id);
  Future<WhatsAppConnection> disconnect(
    Session session,
    String brand,
    String id,
  );
}

class HttpConnectionsBackend implements ConnectionsBackend {
  HttpConnectionsBackend({http.Client? client, String origin = apiOrigin})
    : _client = client ?? http.Client(),
      _origin = Uri.parse(origin) {
    if ((_origin.scheme != 'https' &&
            !(_origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(_origin.host))) ||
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
  }) async {
    if (brand.isEmpty) throw const ApiFailure('Selecione uma organização.');
    final req =
        http.Request(method, _origin.resolve('/api/whatsapp-native$path'))
          ..followRedirects = false
          ..headers.addAll({
            'Accept': 'application/json',
            'Content-Type': 'application/json',
            'Authorization': 'Bearer ${s.token}',
            'x-brand-id': brand,
          });
    if (body != null) req.body = jsonEncode(body);
    try {
      final res = await http.Response.fromStream(
        await _client.send(req).timeout(const Duration(seconds: 90)),
      ).timeout(const Duration(seconds: 12));
      final j = object(jsonDecode(res.body));
      if (res.statusCode != 200 ||
          j['success'] != true ||
          j['brand_id'] != brand) {
        final code = str(j['error']);
        throw ApiFailure(switch (code) {
          'name_exists' => 'Já existe uma seção com este nome.',
          'plan_instance_limit' =>
            'O limite de conexões do seu plano foi atingido.',
          'invalid_phone' =>
            'Informe o telefone com o código do país, como +55.',
          'pairing_unavailable' =>
            'Use o QR nesta seção. Um código pode já estar ativo.',
          'connection_busy' =>
            'Há uma conexão em andamento. Atualize o status.',
          'disconnect_unconfirmed' =>
            'A desconexão não foi confirmada. Atualize o status.',
          _ =>
            res.statusCode == 401
                ? 'Sua sessão expirou.'
                : res.statusCode == 403
                ? 'WhatsApp indisponível nesta organização.'
                : 'Não foi possível confirmar a operação. Atualize antes de tentar novamente.',
        }, status: res.statusCode);
      }
      return j;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure('Sem confirmação da conexão. Atualize o status.');
    }
  }

  String _path(String id) => '/${Uri.encodeComponent(id)}';
  @override
  Future<List<WhatsAppConnection>> list(Session s, String b) async => objects(
    (await _call(s, b, '/'))['instances'],
  ).map(WhatsAppConnection.new).where((c) => c.id.isNotEmpty).toList();
  @override
  Future<WhatsAppConnection> create(
    Session s,
    String b,
    String name,
    String operationId,
  ) async => WhatsAppConnection(
    object(
      (await _call(
        s,
        b,
        '/',
        method: 'POST',
        body: {'name': name, 'operationId': operationId},
      ))['instance'],
    ),
  );
  @override
  Future<LinkConnectionResult> connect(Session s, String b, String id) async =>
      LinkConnectionResult(
        await _call(
          s,
          b,
          '${_path(id)}/connect',
          method: 'POST',
          body: {'confirm': true},
        ),
      );
  @override
  Future<LinkConnectionResult> pairing(
    Session s,
    String b,
    String id,
    String phone,
  ) async => LinkConnectionResult(
    await _call(
      s,
      b,
      '${_path(id)}/pairing-code',
      method: 'POST',
      body: {'confirm': true, 'phoneNumber': phone},
    ),
  );
  @override
  Future<LinkConnectionResult> qr(Session s, String b, String id) async =>
      LinkConnectionResult(await _call(s, b, '${_path(id)}/qr'));
  @override
  Future<WhatsAppConnection> disconnect(Session s, String b, String id) async =>
      WhatsAppConnection(
        object(
          (await _call(
            s,
            b,
            '${_path(id)}/disconnect',
            method: 'POST',
            body: {'confirm': true},
          ))['instance'],
        ),
      );
}
