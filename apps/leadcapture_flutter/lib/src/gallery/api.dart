import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

const galleryMaxBytes = 5 * 1024 * 1024;
const gallerySources = {
  'media': 'Arquivos anteriores',
  'creative': 'Criativos IA',
  'catalog': 'Catálogo',
  'private': 'Biblioteca privada',
};
const _bad = ApiFailure('Resposta da galeria não confirmada.');
bool _id(dynamic x) =>
    x is String && RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(x);
bool galleryOp(dynamic x) =>
    x is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(x);
bool _folder(dynamic x) =>
    x is String && RegExp(r'^[a-z0-9-]{1,50}$').hasMatch(x);
String galleryOperation() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

String _text(dynamic x, int limit) {
  if (x is! String || x.length > limit) throw _bad;
  return x;
}

List<String> _tags(dynamic x, {int limit = 80}) {
  if (x is! List ||
      x.length > limit ||
      x.any((v) => v is! String || v.length > 40)) {
    throw _bad;
  }
  return x.cast<String>().toList();
}

class GalleryItem {
  GalleryItem(JsonMap j)
    : id = str(j['id']),
      name = _text(j['name'], 120),
      folder = str(j['folder']),
      kind = str(j['kind']),
      source = str(j['source']),
      tags = _tags(j['tags'], limit: 12),
      preview = j['preview'] == true,
      editable = j['editable'] == true,
      archived = j['archived'] == true,
      revision = j['revision'] as int?,
      size = j['size'] as int?,
      width = j['width'] as int?,
      height = j['height'] as int?,
      createdAt = j['created_at'] == null
          ? null
          : DateTime.tryParse(str(j['created_at'])) {
    if (!_folder(folder) ||
        !gallerySources.containsKey(source) ||
        !id.startsWith('$source:') ||
        !_id(id.substring(source.length + 1)) ||
        !['image', 'video'].contains(kind) ||
        j['preview'] is! bool ||
        j['editable'] is! bool ||
        j['archived'] is! bool ||
        editable != (source == 'private') ||
        archived && !editable ||
        preview && kind != 'image' ||
        source == 'private' &&
            (!preview ||
                kind != 'image' ||
                (revision ?? 0) < 1 ||
                !RegExp(r'^private:[a-f0-9]{40}$').hasMatch(id)) ||
        source != 'private' && revision != null ||
        (size ?? 0) < 0 ||
        j['created_at'] != null && createdAt == null) {
      throw _bad;
    }
  }
  final String id, name, folder, kind, source;
  final List<String> tags;
  final bool preview, editable, archived;
  final int? revision, size, width, height;
  final DateTime? createdAt;
}

class GalleryFolder {
  GalleryFolder(JsonMap j)
    : slug = str(j['slug']),
      name = _text(j['name'], 100),
      count = j['count'] as int,
      destination = j['private_destination'] == true {
    if (!_folder(slug) || count < 0 || j['private_destination'] is! bool) {
      throw _bad;
    }
  }
  final String slug, name;
  final int count;
  final bool destination;
}

class GalleryList {
  GalleryList(JsonMap j)
    : items = objects(j['items']).map(GalleryItem.new).toList(),
      folders = objects(j['folders']).map(GalleryFolder.new).toList(),
      tags = _tags(j['tags']),
      sources = object(j['source_states']).map((k, v) => MapEntry(k, str(v))),
      more = j['more'] == true,
      matched = j['matched'] as int,
      limited = j['limited'] == true,
      enabled = j['mutation_enabled'] == true {
    if (j['private_only_upload'] != true ||
        j['items'] is! List ||
        items.length != (j['items'] as List).length ||
        items.length > 24 ||
        items.map((x) => x.id).toSet().length != items.length ||
        j['folders'] is! List ||
        folders.length != (j['folders'] as List).length ||
        folders.length > 108 ||
        folders.map((x) => x.slug).toSet().length != folders.length ||
        !folders.any((x) => x.slug == 'all') ||
        sources.length != 4 ||
        gallerySources.keys.any(
          (x) => !['available', 'unavailable'].contains(sources[x]),
        ) ||
        j['more'] is! bool ||
        j['limited'] is! bool ||
        j['mutation_enabled'] is! bool ||
        matched < 0) {
      throw _bad;
    }
  }
  final List<GalleryItem> items;
  final List<GalleryFolder> folders;
  final List<String> tags;
  final Map<String, String> sources;
  final bool more, limited, enabled;
  final int matched;
}

class GalleryReceipt {
  GalleryReceipt(JsonMap j)
    : operation = str(j['operation_id']),
      outcome = str(j['outcome']),
      id = j['item_id'] as String?,
      revision = j['revision'] as int? {
    if (!galleryOp(operation) ||
        !['committed', 'retired', 'unconfirmed'].contains(outcome) ||
        outcome == 'committed' &&
            (!RegExp(r'^private:[a-f0-9]{40}$').hasMatch(id ?? '') ||
                (revision ?? 0) < 1) ||
        outcome != 'committed' && (id != null || revision != null)) {
      throw _bad;
    }
  }
  final String operation, outcome;
  final String? id;
  final int? revision;
}

class GalleryPicked {
  const GalleryPicked(this.name, this.bytes);
  final String name;
  final Uint8List bytes;
}

abstract interface class GalleryPicker {
  Future<GalleryPicked?> choose();
}

class PlatformGalleryPicker implements GalleryPicker {
  const PlatformGalleryPicker();
  @override
  Future<GalleryPicked?> choose() async {
    final f = await fs.openFile(
      acceptedTypeGroups: [
        const fs.XTypeGroup(
          label: 'Imagens',
          extensions: ['png', 'jpg', 'jpeg', 'webp'],
          mimeTypes: ['image/png', 'image/jpeg', 'image/webp'],
          uniformTypeIdentifiers: [
            'public.png',
            'public.jpeg',
            'org.webmproject.webp',
          ],
        ),
      ],
    );
    if (f == null) return null;
    if (await f.length() > galleryMaxBytes) {
      throw const ApiFailure('Escolha uma imagem de até 5 MB.');
    }
    final bytes = await f.readAsBytes();
    if (bytes.length > galleryMaxBytes || bytes.length < 12) throw _bad;
    return GalleryPicked(
      f.name.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ').trim(),
      bytes,
    );
  }
}

abstract interface class GalleryMarker {
  Future<String?> read(String u, String b);
  Future<void> write(String u, String b, String op);
  Future<void> clear(String u, String b);
}

class SecureGalleryMarker implements GalleryMarker {
  const SecureGalleryMarker();
  static const storage = FlutterSecureStorage();
  String key(String u, String b) {
    if (!_id(u) || !_id(b)) throw _bad;
    return 'leadcapture.gallery.pending.v1.$u.$b';
  }

  @override
  Future<String?> read(String u, String b) async {
    final v = await storage.read(key: key(u, b));
    if (v != null && !galleryOp(v)) throw _bad;
    return v;
  }

  @override
  Future<void> write(String u, String b, String op) {
    if (!galleryOp(op)) throw _bad;
    return storage.write(key: key(u, b), value: op);
  }

  @override
  Future<void> clear(String u, String b) => storage.delete(key: key(u, b));
}

abstract interface class GalleryBackend {
  Future<GalleryList> list(Session s, String brand, JsonMap filter);
  Future<Uint8List> preview(
    Session s,
    String brand,
    GalleryItem item, {
    bool full = false,
  });
  Future<GalleryReceipt> write(
    Session s,
    String brand,
    String action,
    JsonMap body,
  );
  Future<GalleryReceipt> receipt(
    Session s,
    String brand,
    String op, {
    required bool retire,
  });
}

class HttpGalleryBackend implements GalleryBackend {
  HttpGalleryBackend({http.Client? client, String origin = apiOrigin})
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
  Map<String, String> headers(Session s, String b) {
    if (!_id(b) || s.user['radar_only'] == true) throw _bad;
    return {
      'Authorization': 'Bearer ${s.token}',
      'x-brand-id': b,
      'Cache-Control': 'no-store',
    };
  }

  Future<JsonMap> json(Session s, String b, String path, JsonMap data) async {
    try {
      final req =
          http.Request('POST', origin.resolve('/api/gallery-native/$path'))
            ..followRedirects = false
            ..headers.addAll({
              ...headers(s, b),
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            })
            ..body = jsonEncode(data);
      final r = await http.Response.fromStream(
        await client.send(req).timeout(const Duration(seconds: 35)),
      ).timeout(const Duration(seconds: 20));
      if (r.bodyBytes.length > 800000) throw _bad;
      final j = object(jsonDecode(utf8.decode(r.bodyBytes)));
      if (r.statusCode != 200 || j['success'] != true || j['brand_id'] != b) {
        throw ApiFailure(switch (j['error']) {
          'pilot_disabled' => 'Biblioteca privada ainda não habilitada.',
          'invalid_image' ||
          'invalid_upload' => 'Imagem inválida ou acima do limite.',
          'image_too_large' => 'A imagem normalizada excedeu o limite.',
          'gallery_quota' => 'Limite da biblioteca privada atingido.',
          'revision_conflict' => 'O item foi alterado. Atualize a galeria.',
          'folder_unavailable' => 'A pasta não está mais disponível.',
          _ =>
            r.statusCode == 401
                ? 'Sessão expirada.'
                : 'Não foi possível confirmar a galeria.',
        }, status: r.statusCode);
      }
      return j;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw _bad;
    }
  }

  @override
  Future<GalleryList> list(Session s, String b, JsonMap f) async =>
      GalleryList(await json(s, b, 'list', f));
  @override
  Future<GalleryReceipt> write(
    Session s,
    String b,
    String action,
    JsonMap data,
  ) async {
    if (!['upload', 'edit'].contains(action)) throw _bad;
    final r = GalleryReceipt(await json(s, b, action, data));
    if (r.operation != data['operation_id'] || r.outcome == 'unconfirmed') {
      throw _bad;
    }
    return r;
  }

  @override
  Future<GalleryReceipt> receipt(
    Session s,
    String b,
    String op, {
    required bool retire,
  }) async {
    final r = GalleryReceipt(
      await json(s, b, 'receipt', {'operation_id': op, 'retire': retire}),
    );
    if (r.operation != op) throw _bad;
    return r;
  }

  @override
  Future<Uint8List> preview(
    Session s,
    String b,
    GalleryItem item, {
    bool full = false,
  }) async {
    if (!item.preview) throw _bad;
    try {
      final req =
          http.Request(
              'GET',
              origin.resolve(
                '/api/gallery-native/preview/${Uri.encodeComponent(item.id)}${full ? '?full=1' : ''}',
              ),
            )
            ..followRedirects = false
            ..headers.addAll({...headers(s, b), 'Accept': 'image/webp'});
      final r = await client.send(req).timeout(const Duration(seconds: 14));
      final max = full ? 3 * 1024 * 1024 : 131072;
      if (r.statusCode != 200 ||
          r.headers['content-type']?.split(';').first != 'image/webp' ||
          r.contentLength != null && r.contentLength! > max) {
        await r.stream.listen((_) {}).cancel();
        throw _bad;
      }
      final out = BytesBuilder(copy: false);
      await for (final chunk in r.stream.timeout(const Duration(seconds: 12))) {
        if (out.length + chunk.length > max) throw _bad;
        out.add(chunk);
      }
      final bytes = out.takeBytes();
      if (bytes.length < 12 ||
          String.fromCharCodes(bytes.sublist(0, 4)) != 'RIFF' ||
          String.fromCharCodes(bytes.sublist(8, 12)) != 'WEBP') {
        throw _bad;
      }
      return bytes;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw _bad;
    }
  }
}
