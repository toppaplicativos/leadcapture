import 'dart:convert';
import 'dart:math';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart' show JsonMap;

String socialOperationId() {
  final r = Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

const socialKinds = {
  'facebook_post',
  'facebook_automation',
  'facebook_reply',
  'email_template',
};
final _uuid = RegExp(
  r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
);
final _slug = RegExp(r'^[a-z0-9][a-z0-9_-]{0,99}$');
JsonMap _obj(dynamic v) {
  if (v is! Map) throw const ApiFailure('Resposta do Studio não confirmada.');
  return Map<String, dynamic>.from(v);
}

List<JsonMap> socialItems(dynamic v, {int max = 100}) {
  if (v is! List || v.length > max) {
    throw const ApiFailure('Resposta do Studio não confirmada.');
  }
  return v.map(_obj).toList(growable: false);
}

String _str(dynamic v, int max) {
  if (v is! String || v.length > max) {
    throw const ApiFailure('Resposta do Studio não confirmada.');
  }
  return v;
}

String socialText(dynamic v) => v is String ? v : '';
int? socialCount(dynamic v) => v is int && v >= 0 ? v : null;

class SocialDraftInfo {
  const SocialDraftInfo({
    required this.id,
    required this.kind,
    required this.revision,
    required this.title,
    required this.slug,
    this.proposedWall,
    this.updatedAt,
  });
  final String id, kind, title, slug;
  final int revision;
  final String? proposedWall, updatedAt;
  factory SocialDraftInfo.from(JsonMap j, String area) {
    final id = _str(j['id'], 36),
        kind = _str(j['kind'], 40),
        rev = j['revision'];
    if (!_uuid.hasMatch(id) ||
        !socialKinds.contains(kind) ||
        (kind == 'email_template') != (area == 'emails') ||
        rev is! int ||
        rev < 1) {
      throw const ApiFailure('Rascunho não confirmado.');
    }
    return SocialDraftInfo(
      id: id,
      kind: kind,
      revision: rev,
      title: _str(j['title'], 500),
      slug: _str(j['slug'], 100),
      proposedWall: j['proposed_wall'] as String?,
      updatedAt: j['updated_at'] as String?,
    );
  }
}

class SocialDraft {
  const SocialDraft(this.id, this.kind, this.revision, this.payload);
  final String id, kind;
  final int revision;
  final JsonMap payload;
  factory SocialDraft.from(JsonMap v, String area) {
    final p = _obj(v['payload']);
    final info = SocialDraftInfo.from({
      ...v,
      'title': socialText(p['title'] ?? p['subject']),
      'slug': socialText(p['slug']),
      'proposed_wall': p['proposed_wall'],
    }, area);
    if (area == 'emails') {
      if (!_slug.hasMatch(socialText(p['slug'])) ||
          !RegExp(
            r'^[a-f0-9]{64}$',
          ).hasMatch(socialText(p['source_revision'])) ||
          p['proposed_active'] is! bool) {
        throw const ApiFailure('Rascunho não confirmado.');
      }
      _str(p['subject'], 500);
      _str(p['html'], 100000);
      _str(p['body'], 30000);
    } else {
      _str(p['title'], 120);
      _str(p['body'], info.kind == 'facebook_post' ? 6000 : 3000);
      if (info.kind == 'facebook_post') {
        _str(p['link'], 1000);
      } else {
        _str(p['trigger'], 200);
      }
    }
    return SocialDraft(info.id, info.kind, info.revision, p);
  }
}

class SocialSnapshot {
  const SocialSnapshot({
    required this.area,
    required this.brand,
    required this.privateEnabled,
    required this.drafts,
    required this.data,
  });
  final String area, brand;
  final bool privateEnabled;
  final List<SocialDraftInfo> drafts;
  final JsonMap data;
  factory SocialSnapshot.from(JsonMap j, String area, String brand) {
    if (j['success'] != true ||
        j['brand_id'] != brand ||
        j['external_actions_enabled'] != false ||
        j['private_enabled'] is! bool ||
        !['facebook', 'emails'].contains(area)) {
      throw const ApiFailure('Organização não confirmada.');
    }
    final drafts = socialItems(
      j['drafts'],
    ).map((d) => SocialDraftInfo.from(d, area)).toList();
    if (drafts.map((d) => d.id).toSet().length != drafts.length ||
        (j['private_enabled'] == false && drafts.isNotEmpty)) {
      throw const ApiFailure('Rascunhos não confirmados.');
    }
    if (area == 'facebook') {
      final c = _obj(j['connection']);
      if (![
            'registered',
            'review',
            'disconnected',
            'unavailable',
          ].contains(c['status']) ||
          j['posts_available'] is! bool ||
          j['metrics_scope'] != 'local_recorded') {
        throw const ApiFailure('Estado de conexão não confirmado.');
      }
      _str(c['name'], 255);
      _str(c['category'], 255);
      for (final p in socialItems(j['posts'])) {
        _str(p['id'], 64);
        _str(p['type'], 30);
        _str(p['status'], 40);
        _str(p['body'], 6000);
      }
    } else {
      if (j['templates_available'] is! bool || j['logs_available'] is! bool) {
        throw const ApiFailure('Catálogo não confirmado.');
      }
      for (final t in socialItems(j['templates'])) {
        if (!_slug.hasMatch(socialText(t['slug'])) ||
            t['active'] is! bool ||
            t['overridden'] is! bool) {
          throw const ApiFailure('Modelo não confirmado.');
        }
        _str(t['subject'], 500);
        _str(t['description'], 1000);
      }
      for (final l in socialItems(j['logs'])) {
        _str(l['slug'], 100);
        _str(l['status'], 40);
      }
    }
    return SocialSnapshot(
      area: area,
      brand: brand,
      privateEnabled: j['private_enabled'] as bool,
      drafts: drafts,
      data: j,
    );
  }
}

class EmailSource {
  const EmailSource({
    required this.slug,
    required this.subject,
    required this.html,
    required this.body,
    required this.revision,
    required this.active,
    required this.variables,
  });
  final String slug, subject, html, body, revision;
  final bool active;
  final List<String> variables;
  factory EmailSource.from(JsonMap j, String expected) {
    if (j['slug'] != expected ||
        !_slug.hasMatch(expected) ||
        j['active'] is! bool ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(socialText(j['source_revision'])) ||
        j['variables'] is! List ||
        (j['variables'] as List).length > 80 ||
        (j['variables'] as List).any((v) => v is! String || v.length > 80)) {
      throw const ApiFailure('Modelo não confirmado.');
    }
    return EmailSource(
      slug: expected,
      subject: _str(j['subject'], 500),
      html: _str(j['html'], 100000),
      body: _str(j['body'], 30000),
      revision: j['source_revision'] as String,
      active: j['active'] as bool,
      variables: List<String>.from(j['variables'] as List),
    );
  }
}

class EmailDetail {
  const EmailDetail(this.current, this.baseline);
  final EmailSource current, baseline;
  factory EmailDetail.from(JsonMap j, String slug) => EmailDetail(
    EmailSource.from(_obj(j['template']), slug),
    EmailSource.from(_obj(j['default_template']), slug),
  );
}

abstract interface class OrgSocialBackend {
  Future<SocialSnapshot> load(Session s, String brand, String area);
  Future<EmailDetail> template(Session s, String brand, String slug);
  Future<SocialDraft> draft(Session s, String brand, String area, String id);
  Future<SocialDraft> save(
    Session s,
    String brand,
    String area,
    JsonMap payload,
  );
  Future<void> archive(Session s, String brand, String area, JsonMap payload);
}

class HttpOrgSocialBackend implements OrgSocialBackend {
  HttpOrgSocialBackend({http.Client? client, String origin = apiOrigin})
    : _client = client ?? http.Client(),
      _origin = Uri.parse(origin);
  final http.Client _client;
  final Uri _origin;

  Future<JsonMap> _call(
    Session s,
    String brand,
    String area,
    String path, [
    JsonMap? body,
  ]) async {
    if (!RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(brand) ||
        !['facebook', 'emails'].contains(area) ||
        _origin.userInfo.isNotEmpty ||
        _origin.hasQuery ||
        _origin.hasFragment ||
        !['', '/'].contains(_origin.path) ||
        !(_origin.scheme == 'https' ||
            _origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(_origin.host))) {
      throw const ApiFailure('Origem ou organização inválida.');
    }
    final req =
        http.Request(
            body == null ? 'GET' : 'POST',
            _origin.resolve('/api/org-social-native/$area$path'),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer ${s.token}',
            'X-Brand-Id': brand,
            'Accept': 'application/json',
            'Content-Type': 'application/json',
          });
    if (body != null) req.body = jsonEncode(body);
    try {
      final resp = await _client.send(req).timeout(const Duration(seconds: 15));
      final bytes = <int>[];
      await for (final chunk in resp.stream.timeout(
        const Duration(seconds: 15),
      )) {
        if (bytes.length + chunk.length > 2500000) {
          throw const ApiFailure('Resposta do Studio acima do limite.');
        }
        bytes.addAll(chunk);
      }
      final j = _obj(jsonDecode(utf8.decode(bytes)));
      if (resp.statusCode != 200) {
        final msg = switch (j['error']) {
          'private_studio_disabled' =>
            'Salvamento privado ainda não habilitado para esta organização.',
          'revision_conflict' || 'source_revision_conflict' =>
            'A origem ou o rascunho mudou. Atualize antes de editar.',
          'draft_limit' ||
          'receipt_limit' => 'Limite da coleção privada alcançado.',
          'operation_conflict' =>
            'A operação anterior não pôde ser reconciliada.',
          _ => 'Não foi possível concluir nesta organização.',
        };
        throw ApiFailure(msg, status: resp.statusCode);
      }
      if (j['success'] != true || j['brand_id'] != brand) {
        throw const ApiFailure('Organização não confirmada.');
      }
      return j;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure(
        'Não foi possível confirmar a resposta. Tente novamente.',
      );
    }
  }

  @override
  Future<SocialSnapshot> load(Session s, String b, String a) async =>
      SocialSnapshot.from(await _call(s, b, a, ''), a, b);
  @override
  Future<EmailDetail> template(Session s, String b, String slug) async =>
      EmailDetail.from(
        await _call(s, b, 'emails', '/template', {'slug': slug}),
        slug,
      );
  @override
  Future<SocialDraft> draft(Session s, String b, String a, String id) async {
    final d = SocialDraft.from(
      _obj((await _call(s, b, a, '/draft/read', {'id': id}))['draft']),
      a,
    );
    if (d.id != id) throw const ApiFailure('Rascunho não confirmado.');
    return d;
  }

  @override
  Future<SocialDraft> save(Session s, String b, String a, JsonMap body) async {
    final r = await _call(s, b, a, '/draft/save', body);
    final d = SocialDraft.from(_obj(r['draft']), a);
    if (r['operation_id'] != body['operation_id'] ||
        d.kind != body['kind'] ||
        (body['id'] != null && body['id'] != d.id) ||
        d.revision != (body['revision'] as int) + 1) {
      throw const ApiFailure('Salvamento não confirmado.');
    }
    return d;
  }

  @override
  Future<void> archive(Session s, String b, String a, JsonMap body) async {
    final r = await _call(s, b, a, '/draft/archive', body);
    if (r['archived'] != true ||
        r['id'] != body['id'] ||
        r['operation_id'] != body['operation_id']) {
      throw const ApiFailure('Arquivamento não confirmado.');
    }
  }
}

/// Preview never interprets the markup or fetches external resources.
String plainEmailPreview(String source, Map<String, String> sample) {
  var safe = source
      .replaceAll(
        RegExp(
          r'<(script|style|head)\b[^>]*>[\s\S]*?</\1\s*>',
          caseSensitive: false,
        ),
        '',
      )
      .replaceAll(
        RegExp(
          r'<(?:br\s*/?|/p|/div|/li|/tr|/h[1-6])\s*>',
          caseSensitive: false,
        ),
        '\n',
      )
      .replaceAll(RegExp(r'<[^>]*>'), '');
  const entities = {
    '&amp;': '&',
    '&lt;': '<',
    '&gt;': '>',
    '&quot;': '"',
    '&#39;': "'",
    '&nbsp;': ' ',
  };
  for (final e in entities.entries) {
    safe = safe.replaceAll(e.key, e.value);
  }
  safe = safe.replaceAllMapped(
    RegExp(r'\{\{\s*([\w.]+)\s*\}\}'),
    (m) => sample[m[1]] ?? '[ ${m[1]} ]',
  );
  return safe.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}
