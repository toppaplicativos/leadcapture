import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import '../backend.dart';

abstract interface class InstagramConnectBackend {
  Future<Uri> launch(Session s, String brand);
}

class HttpInstagramConnectBackend implements InstagramConnectBackend {
  HttpInstagramConnectBackend({http.Client? client, String origin = apiOrigin})
    : client = client ?? http.Client(),
      origin = Uri.parse(origin) {
    if (this.origin.scheme != 'https' ||
        this.origin.userInfo.isNotEmpty ||
        this.origin.hasQuery ||
        this.origin.hasFragment ||
        !['', '/'].contains(this.origin.path))
      throw ArgumentError('Origem inválida');
  }
  final http.Client client;
  final Uri origin;
  @override
  Future<Uri> launch(Session s, String b) async {
    final req =
        http.Request('POST', origin.resolve('/api/meta/oauth/launch/prepare'))
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer ${s.token}',
            'X-Brand-Id': b,
            'Accept': 'application/json',
            'Cache-Control': 'no-store',
          });
    final r = await http.Response.fromStream(
      await client.send(req).timeout(const Duration(seconds: 12)),
    ).timeout(const Duration(seconds: 12));
    if (r.statusCode != 200 || r.bodyBytes.length > 8000)
      throw const ApiFailure(
        'A autorização do Instagram ainda não está disponível.',
      );
    final j = Map<String, dynamic>.from(
      jsonDecode(utf8.decode(r.bodyBytes)) as Map,
    );
    if (j['success'] != true || j['brand_id'] != b || j['expires_in'] != 120)
      throw const ApiFailure('Autorização não confirmada.');
    final u = Uri.parse(j['launch_url'] as String);
    if (u.origin != origin.origin ||
        u.userInfo.isNotEmpty ||
        u.path != '/api/meta/oauth/launch' ||
        u.hasQuery ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(u.fragment))
      throw const ApiFailure('Link de conexão inválido.');
    return u;
  }
}

typedef InstagramBrowserLauncher = Future<bool> Function(Uri url);
Future<bool> openInstagramBrowser(Uri u) =>
    launchUrl(u, mode: LaunchMode.externalApplication);
