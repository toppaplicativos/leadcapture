import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

const _formats = ['1:1', '9:16', '4:5', '16:9'];
final _id = RegExp(r'^[a-f0-9]{40}$');
final _ref = RegExp(r'^(?:private:[a-f0-9]{40}|catalog:[A-Za-z0-9_-]{1,100})$');
final _sha = RegExp(r'^[a-f0-9]{64}$');
String operationId() => List.generate(
  16,
  (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();
JsonMap clonePlan(JsonMap p) =>
    Map<String, dynamic>.from(jsonDecode(jsonEncode(p)) as Map);

bool isGeneratorPlan(JsonMap p, String kind) {
  bool text(String key, [int max = 1200]) =>
      p[key] is String && (p[key] as String).length <= max;
  bool choice(String key, List<String> values) => values.contains(p[key]);
  bool number(String key, int min, int max) =>
      p[key] is int && (p[key] as int) >= min && (p[key] as int) <= max;
  bool color(String key) =>
      p[key] is String &&
      RegExp(r'^#[a-fA-F0-9]{6}$').hasMatch(p[key] as String);
  if (!text('title', 90) ||
      str(p['title']).trim().isEmpty ||
      !text('prompt') ||
      !choice('format', _formats) ||
      !color('primary') ||
      !color('secondary') ||
      p['references'] is! List) {
    return false;
  }
  final refs = objects(p['references']);
  if (refs.length != (p['references'] as List).length ||
      refs.length > (kind == 'image' ? 5 : 1) ||
      refs.map((r) => r['id']).toSet().length != refs.length ||
      refs.any(
        (r) =>
            r['id'] is! String ||
            !_ref.hasMatch(r['id'] as String) ||
            r['sha256'] is! String ||
            !_sha.hasMatch(r['sha256'] as String) ||
            !(kind == 'image'
                    ? ['product', 'reference', 'background', 'logo']
                    : ['reference'])
                .contains(r['role']),
      )) {
    return false;
  }
  if (kind == 'video') {
    if (!choice('template', [
          'BrandPromo',
          'ProductShowcase',
          'StoryReel',
          'CinematicReveal',
          'KineticTypography',
          'NeonGlow',
        ]) ||
        !choice('mode', [
          'text-to-video',
          'image-to-video',
          'video-to-video',
        ]) ||
        p['scenes'] is! List) {
      return false;
    }
    final scenes = objects(p['scenes']);
    if (scenes.length != (p['scenes'] as List).length ||
        scenes.isEmpty ||
        scenes.length > 8 ||
        scenes.any(
          (r) =>
              r['title'] is! String ||
              str(r['title']).trim().isEmpty ||
              r['caption'] is! String ||
              r['seconds'] is! int ||
              (r['seconds'] as int) < 1 ||
              (r['seconds'] as int) > 30 ||
              !['cut', 'fade', 'slide', 'scale'].contains(r['transition']),
        )) {
      return false;
    }
    return scenes.fold<int>(0, (n, r) => n + r['seconds'] as int) <= 120;
  }
  return kind == 'image' &&
      [
        'audience',
        'offer',
        'headline',
        'subheadline',
        'cta',
        'rules',
      ].every((k) => text(k)) &&
      choice('objective', [
        'sale',
        'launch',
        'brand',
        'desire',
        'discount',
        'ecommerce',
      ]) &&
      choice('tone', [
        'premium',
        'direct',
        'minimal',
        'popular',
        'technical',
      ]) &&
      choice('style', ['luxury', 'minimal', 'promo', '3d']) &&
      choice('template', ['launch', 'discount', 'black-friday', 'premium']) &&
      choice('font', ['inter', 'serif', 'sans', 'mono']) &&
      ['text_color', 'cta_color', 'cta_text_color'].every(color) &&
      ['text_x', 'text_y', 'logo_x', 'logo_y'].every((k) => number(k, 0, 80)) &&
      number('logo_size', 5, 20) &&
      number('logo_opacity', 0, 100) &&
      choice('logo_variant', ['original', 'light', 'dark']) &&
      p['with_text'] is bool &&
      p['overlay'] is bool &&
      number('variations', 1, 4);
}

bool validPending(JsonMap value, String kind) {
  final id = value['id'],
      revision = value['revision'],
      operation = value['operation_id'];
  return operation is String &&
      RegExp(r'^[a-f0-9]{32}$').hasMatch(operation) &&
      revision is int &&
      revision >= 0 &&
      (id == null
          ? revision == 0
          : id is String && _id.hasMatch(id) && revision > 0) &&
      value['plan'] is Map &&
      isGeneratorPlan(object(value['plan']), kind);
}

class StudioDraft {
  StudioDraft(JsonMap j, String kind)
    : id = str(j['id']),
      revision = j['revision'] is int ? j['revision'] as int : 0,
      plan = clonePlan(object(j['plan'])) {
    if (!_id.hasMatch(id) ||
        revision < 1 ||
        j['kind'] != kind ||
        j['state'] != 'private_draft' ||
        j['charged_credits'] != 0 ||
        !isGeneratorPlan(plan, kind)) {
      throw const ApiFailure('Rascunho não confirmado.');
    }
  }
  final String id;
  final int revision;
  final JsonMap plan;
}

class StudioReference {
  StudioReference(JsonMap j)
    : id = str(j['id']),
      name = str(j['name']),
      source = str(j['source']) {
    if (!_ref.hasMatch(id) ||
        name.isEmpty ||
        !['catalog', 'private'].contains(source) ||
        !id.startsWith('$source:')) {
      throw const ApiFailure('Referência não confirmada.');
    }
  }
  final String id, name, source;
}

class StudioReferenceImage {
  StudioReferenceImage(JsonMap j)
    : id = str(j['id']),
      sha256 = str(j['sha256']),
      bytes = base64Decode(str(j['base64'])) {
    if (!_ref.hasMatch(id) ||
        !_sha.hasMatch(sha256) ||
        bytes.length < 12 ||
        bytes.length > 300000 ||
        ascii.decode(bytes.sublist(0, 4), allowInvalid: true) != 'RIFF' ||
        ascii.decode(bytes.sublist(8, 12), allowInvalid: true) != 'WEBP') {
      throw const ApiFailure('Imagem não confirmada.');
    }
  }
  final String id, sha256;
  final Uint8List bytes;
}

class StudioSnapshot {
  StudioSnapshot(JsonMap j, String kind)
    : brand = object(j['brand']),
      provider = object(j['provider']),
      drafts = objects(j['drafts']).map((d) => StudioDraft(d, kind)).toList(),
      references = objects(j['references']).map(StudioReference.new).toList() {
    if (provider['name'] != 'atlas' ||
        provider['execution'] != 'blocked' ||
        provider['price'] != 'unconfirmed' ||
        drafts.length > 50 ||
        references.length > 100) {
      throw const ApiFailure('Estado do studio não confirmado.');
    }
  }
  final JsonMap brand, provider;
  final List<StudioDraft> drafts;
  final List<StudioReference> references;
}

abstract interface class GeneratorStudioBackend {
  Future<StudioSnapshot> list(Session s, String brand, String kind);
  Future<StudioReferenceImage> reference(
    Session s,
    String brand,
    String kind,
    String id,
  );
  Future<StudioDraft> save(Session s, String brand, String kind, JsonMap body);
}

class HttpGeneratorStudioBackend implements GeneratorStudioBackend {
  HttpGeneratorStudioBackend({http.Client? client, this.origin = apiOrigin})
    : _client = client ?? http.Client();
  final http.Client _client;
  final String origin;
  Future<JsonMap> _request(
    Session s,
    String brand,
    String kind, [
    String suffix = '',
    JsonMap? body,
  ]) async {
    if (!['image', 'video'].contains(kind) || brand.isEmpty) {
      throw const ApiFailure('Escopo não confirmado.');
    }
    final uri = Uri.parse('$origin/api/generator-studio-native/$kind$suffix');
    final headers = {
      'Accept': 'application/json',
      'Authorization': 'Bearer ${s.token}',
      'x-brand-id': brand,
      'Content-Type': 'application/json',
    };
    final req = http.Request(body == null ? 'GET' : 'POST', uri)
      ..headers.addAll(headers)
      ..followRedirects = false;
    if (body != null) req.body = jsonEncode(body);
    final res = await _client
        .send(req)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 20));
    JsonMap value = {};
    try {
      value = object(jsonDecode(utf8.decode(res.bodyBytes)));
    } catch (_) {}
    if (res.statusCode != 200 ||
        value['success'] != true ||
        value['brand_id'] != brand ||
        value['mode'] != 'manual' ||
        value['charged_credits'] != 0) {
      final reason = value['error'];
      final msg = switch (reason) {
        'studio_disabled' =>
          'Planejamento ainda não habilitado para esta organização.',
        'revision_conflict' =>
          'Rascunho modificado em outro dispositivo. Recupere a versão atual.',
        'operation_conflict' =>
          'Operação não confirmada; o recibo pertence a outra edição.',
        'reference_changed' =>
          'Uma referência mudou. Atualize a imagem antes de salvar.',
        'reference_unavailable' => 'Referência indisponível ou arquivada.',
        'draft_limit' => 'Limite de 50 rascunhos desta ferramenta atingido.',
        'module_unavailable' =>
          'Este módulo está indisponível para sua organização.',
        'invalid_plan' ||
        'invalid_scene' ||
        'duration_limit' ||
        'invalid_reference' =>
          'Revise os campos, as referências e a duração do plano.',
        _ => 'Não foi possível confirmar esta operação.',
      };
      throw ApiFailure(msg, status: res.statusCode);
    }
    return value;
  }

  @override
  Future<StudioSnapshot> list(Session s, String brand, String kind) async =>
      StudioSnapshot(await _request(s, brand, kind), kind);
  @override
  Future<StudioReferenceImage> reference(
    Session s,
    String brand,
    String kind,
    String id,
  ) async {
    final value = StudioReferenceImage(
      object(
        (await _request(s, brand, kind, '/reference', {'id': id}))['reference'],
      ),
    );
    if (value.id != id) throw const ApiFailure('Referência divergente.');
    return value;
  }

  @override
  Future<StudioDraft> save(
    Session s,
    String brand,
    String kind,
    JsonMap body,
  ) async {
    final j = await _request(s, brand, kind, '/save', body);
    if (j['operation_id'] != body['operation_id']) {
      throw const ApiFailure('Recibo divergente.');
    }
    final d = StudioDraft(object(j['draft']), kind);
    if (d.revision != (body['revision'] as int) + 1 ||
        body['id'] != null && d.id != body['id']) {
      throw const ApiFailure('Revisão divergente.');
    }
    return d;
  }
}
