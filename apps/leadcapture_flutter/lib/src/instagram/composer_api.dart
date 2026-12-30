import 'dart:convert';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../gallery/api.dart' show galleryOperation;

typedef ComposerMap = Map<String, dynamic>;
String composerOperation() => galleryOperation();

class InstagramDraft {
  InstagramDraft.from(ComposerMap j)
    : id = j['id'] as String,
      revision = j['revision'] as int,
      type = j['type'] as String,
      caption = j['caption'] as String,
      media = List<String>.from(j['media'] as List),
      altText = j['alt_text'] as String,
      location = j['location'] as String,
      tags = List<String>.from(j['tags'] as List),
      collaborators = List<String>.from(j['collaborators'] as List),
      shareToFeed = j['share_to_feed'] as bool,
      audioName = j['audio_name'] as String,
      proposedWall = j['proposed_wall'] as String?,
      proposedUtc = j['proposed_utc'] as String? {
    if (!RegExp(r'^[0-9a-f-]{36}$').hasMatch(id) ||
        revision < 1 ||
        !['IMAGE', 'CAROUSEL', 'REELS', 'VIDEO', 'STORY'].contains(type) ||
        media.length > 10 ||
        media.toSet().length != media.length ||
        media.any((m) => !RegExp(r'^private:[a-f0-9]{40}$').hasMatch(m)) ||
        j['zone'] != 'America/Fortaleza' ||
        (proposedWall == null) != (proposedUtc == null) ||
        proposedWall != null &&
            (DateTime.tryParse('${proposedWall!}Z') == null ||
                DateTime.tryParse(proposedUtc!) == null)) {
      throw const ApiFailure('Rascunho não confirmado.');
    }
  }
  final String id, type, caption, altText, location, audioName;
  final int revision;
  final List<String> media, tags, collaborators;
  final bool shareToFeed;
  final String? proposedWall, proposedUtc;
  // Wall clock is stored independently of the device timezone.
  DateTime? get date =>
      proposedWall == null ? null : DateTime.parse('${proposedWall!}Z');
}

abstract interface class InstagramComposerBackend {
  Future<List<InstagramDraft>> drafts(Session session, String brand);
  Future<InstagramDraft> saveDraft(
    Session session,
    String brand,
    ComposerMap payload,
  );
}

class HttpInstagramComposerBackend implements InstagramComposerBackend {
  HttpInstagramComposerBackend({http.Client? client, String origin = apiOrigin})
    : client = client ?? http.Client(),
      origin = Uri.parse(origin) {
    if (this.origin.userInfo.isNotEmpty ||
        this.origin.hasQuery ||
        this.origin.hasFragment ||
        !['', '/'].contains(this.origin.path) ||
        !(this.origin.scheme == 'https' ||
            this.origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(this.origin.host))) {
      throw ArgumentError('Origem inválida');
    }
  }
  final http.Client client;
  final Uri origin;
  Future<ComposerMap> request(
    Session s,
    String brand,
    String path, [
    ComposerMap? body,
  ]) async {
    final r =
        http.Request(
            body == null ? 'GET' : 'POST',
            origin.resolve('/api/instagram-studio-native/drafts$path'),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer ${s.token}',
            'X-Brand-Id': brand,
            'Accept': 'application/json',
            'Content-Type': 'application/json',
            'Cache-Control': 'no-store',
          });
    if (body != null) r.body = jsonEncode(body);
    final response = await http.Response.fromStream(
      await client.send(r).timeout(const Duration(seconds: 15)),
    ).timeout(const Duration(seconds: 15));
    if (response.bodyBytes.length > 1000000)
      throw const ApiFailure('Resposta excedeu o limite.');
    final j = Map<String, dynamic>.from(
      jsonDecode(utf8.decode(response.bodyBytes)) as Map,
    );
    if (response.statusCode != 200 ||
        j['brand_id'] != brand ||
        j['success'] != true) {
      throw ApiFailure(switch (j['error']) {
        'composer_disabled' => 'Rascunhos persistentes ainda não habilitados.',
        'revision_conflict' =>
          'O rascunho foi alterado. Reabra a versão salva.',
        'media_unavailable' =>
          'Uma imagem não está mais disponível nesta biblioteca.',
        _ => 'Não foi possível confirmar o rascunho.',
      }, status: response.statusCode);
    }
    return j;
  }

  @override
  Future<List<InstagramDraft>> drafts(Session s, String b) async {
    final r = await request(s, b, '');
    final raw = r['drafts'];
    if (raw is! List || raw.length > 100)
      throw const ApiFailure('Rascunhos não confirmados.');
    final drafts = raw
        .map((x) => InstagramDraft.from(Map<String, dynamic>.from(x as Map)))
        .toList();
    if (drafts.map((x) => x.id).toSet().length != drafts.length)
      throw const ApiFailure('Rascunhos duplicados.');
    return drafts;
  }

  @override
  Future<InstagramDraft> saveDraft(
    Session s,
    String b,
    ComposerMap payload,
  ) async {
    final r = await request(s, b, '/save', payload);
    if (r['operation_id'] != payload['operation_id'])
      throw const ApiFailure('Recibo não confirmado.');
    final d = InstagramDraft.from(Map<String, dynamic>.from(r['draft'] as Map));
    if (payload['id'] != null && d.id != payload['id'] ||
        d.revision != (payload['revision'] as int) + 1)
      throw const ApiFailure('Revisão não confirmada.');
    return d;
  }
}
