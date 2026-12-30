import 'dart:convert';
import 'package:http/http.dart' as http;
import '../backend.dart';
import 'composer_api.dart';

class StudioPost {
  const StudioPost({
    required this.id,
    required this.caption,
    required this.type,
    required this.status,
    this.date,
    this.likes,
    this.comments,
    this.local = false,
    this.proposal,
  });
  final String id, caption, type, status;
  final DateTime? date;
  final int? likes, comments;
  final bool local;
  final InstagramDraft? proposal;
  factory StudioPost.draft(InstagramDraft d) => StudioPost(
    id: 'proposal:${d.id}',
    caption: d.caption,
    type: d.type,
    status: d.date == null ? 'draft' : 'proposal',
    date: d.date,
    proposal: d,
  );
  factory StudioPost.from(Map<String, dynamic> j) => StudioPost(
    id: j['id'] as String,
    caption: j['caption'] as String,
    type: j['type'] as String,
    status: j['status'] as String,
    date: DateTime.tryParse(
      j['date']?.toString() ?? '',
    )?.toUtc().subtract(const Duration(hours: 3)),
    likes: j['likes'] is int ? j['likes'] as int : null,
    comments: j['comments'] is int ? j['comments'] as int : null,
  );
}

class StudioSnapshot {
  const StudioSnapshot({
    required this.brandId,
    required this.connection,
    required this.handle,
    required this.name,
    required this.posts,
    this.followers,
    this.media,
    this.reach,
    this.impressions,
    this.metricAt,
  });
  final String brandId, connection, handle, name;
  final List<StudioPost> posts;
  final int? followers, media, reach, impressions;
  final DateTime? metricAt;
  factory StudioSnapshot.from(Map<String, dynamic> j, String expected) {
    if (j['brand_id'] != expected ||
        j['success'] != true ||
        !['registered', 'disconnected', 'review'].contains(j['connection']) ||
        j['posts'] is! List ||
        (j['posts'] as List).length > 100) {
      throw const ApiFailure('Resposta do Studio não confirmada.');
    }
    final posts = (j['posts'] as List)
        .map((e) => StudioPost.from(Map<String, dynamic>.from(e as Map)))
        .toList(growable: false);
    if (posts.map((e) => e.id).toSet().length != posts.length)
      throw const ApiFailure('Conteúdo duplicado.');
    int? n(String k) => j[k] is int && (j[k] as int) >= 0 ? j[k] as int : null;
    return StudioSnapshot(
      brandId: expected,
      connection: j['connection'] as String,
      handle: j['handle']?.toString() ?? '',
      name: j['name']?.toString() ?? '',
      posts: posts,
      followers: n('followers'),
      media: n('media'),
      reach: n('reach'),
      impressions: n('impressions'),
      metricAt: DateTime.tryParse(j['metric_at']?.toString() ?? ''),
    );
  }
}

abstract interface class InstagramStudioBackend {
  Future<StudioSnapshot> load(Session session, String brand);
}

class HttpInstagramStudioBackend implements InstagramStudioBackend {
  HttpInstagramStudioBackend({http.Client? client, String origin = apiOrigin})
    : _client = client ?? http.Client(),
      _origin = Uri.parse(origin);
  final http.Client _client;
  final Uri _origin;
  @override
  Future<StudioSnapshot> load(Session session, String brand) async {
    if (!RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(brand))
      throw const ApiFailure('Organização inválida.');
    if (_origin.userInfo.isNotEmpty ||
        _origin.hasQuery ||
        _origin.hasFragment ||
        !['', '/'].contains(_origin.path) ||
        !(_origin.scheme == 'https' ||
            _origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(_origin.host)))
      throw const ApiFailure('Origem do Studio inválida.');
    final request =
        http.Request(
            'GET',
            _origin.resolve('/api/instagram-studio-native/summary'),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer ${session.token}',
            'X-Brand-Id': brand,
            'Accept': 'application/json',
          });
    final response = await http.Response.fromStream(
      await _client.send(request),
    ).timeout(const Duration(seconds: 12));
    if (response.statusCode != 200)
      throw ApiFailure(
        'Studio indisponível nesta organização.',
        status: response.statusCode,
      );
    return StudioSnapshot.from(
      Map<String, dynamic>.from(jsonDecode(response.body) as Map),
      brand,
    );
  }
}
