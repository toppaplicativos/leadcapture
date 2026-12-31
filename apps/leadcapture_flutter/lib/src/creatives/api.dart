import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../backend.dart';
import 'lab_api.dart';
import '../instagram/composer_api.dart' show composerOperation;

typedef CreativeMap = Map<String, dynamic>;
CreativeMap map(dynamic v) => Map<String, dynamic>.from(v as Map);

class CreativeProduct {
  CreativeProduct.from(CreativeMap j)
    : id = j['id'] as String,
      name = j['name'] as String,
      description = j['description'] as String,
      revision = j['revision'] as String,
      price = j['price_cents'] as int?,
      promo = j['promo_cents'] as int? {
    if (id.isEmpty || !RegExp(r'^[a-f0-9]{64}$').hasMatch(revision)) {
      throw const ApiFailure('Produto não confirmado.');
    }
  }
  final String id, name, description, revision;
  final int? price, promo;
}

bool validCreativeReference(String id) => RegExp(
  r'^(?:catalog:[A-Za-z0-9_-]{1,100}|private:[a-f0-9]{40})$',
).hasMatch(id);

class CreativeReferencePointer {
  CreativeReferencePointer.from(CreativeMap j)
    : id = j['id'] as String,
      sha = j['sha256'] as String {
    if (!validCreativeReference(id) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(sha)) {
      throw const ApiFailure('Referência não confirmada.');
    }
  }
  final String id, sha;
  CreativeMap toJson() => {'id': id, 'sha256': sha};
}

class CreativeReferenceOption {
  CreativeReferenceOption.from(CreativeMap j)
    : id = j['id'] as String,
      name = j['name'] as String,
      source = j['source'] as String {
    if (!validCreativeReference(id) ||
        name.isEmpty ||
        name.length > 120 ||
        !['catalog', 'private'].contains(source) ||
        !id.startsWith('$source:')) {
      throw const ApiFailure('Referência inválida.');
    }
  }
  final String id, name, source;
}

class CreativeReferenceCatalog {
  CreativeReferenceCatalog.from(CreativeMap j)
    : items = (j['items'] as List)
          .map((x) => CreativeReferenceOption.from(map(x)))
          .toList(),
      more = j['more'] == true,
      privateAvailable = j['private_available'] == true {
    if (items.length > 101 ||
        items.map((x) => x.id).toSet().length != items.length) {
      throw const ApiFailure('Biblioteca não confirmada.');
    }
  }
  final List<CreativeReferenceOption> items;
  final bool more, privateAvailable;
}

class CreativeReferenceImage {
  CreativeReferenceImage.from(CreativeMap j)
    : pointer = CreativeReferencePointer.from(j),
      bytes = base64Decode(j['base64'] as String) {
    if (bytes.length < 12 ||
        bytes.length > 300000 ||
        String.fromCharCodes(bytes.take(4)) != 'RIFF' ||
        String.fromCharCodes(bytes.sublist(8, 12)) != 'WEBP') {
      throw const ApiFailure('Imagem não confirmada.');
    }
  }
  final CreativeReferencePointer pointer;
  final Uint8List bytes;
}

class CreativeBrief {
  CreativeBrief.from(CreativeMap j)
    : section = j['section'] as String,
      headline = j['headline'] as String,
      subheadline = j['subheadline'] as String,
      cta = j['cta'] as String,
      formats = List<String>.from(j['formats'] as List),
      variations = j['variations'] as int,
      withoutText = j['with_without_text'] as bool,
      style = j['style'] as String,
      showPrice = j['show_price'] as bool,
      references = (j['references'] as List? ?? [])
          .map((v) => CreativeReferencePointer.from(map(v)))
          .toList() {
    if (references.length > 3 ||
        references.map((v) => v.id).toSet().length != references.length) {
      throw const ApiFailure('Referências não confirmadas.');
    }
  }
  final String section, headline, subheadline, cta, style;
  final List<String> formats;
  final int variations;
  final bool withoutText, showPrice;
  final List<CreativeReferencePointer> references;
  int get outputs => formats.length * variations * (withoutText ? 2 : 1);
  CreativeMap toJson() => {
    'section': section,
    'headline': headline,
    'subheadline': subheadline,
    'cta': cta,
    'formats': formats,
    'variations': variations,
    'with_without_text': withoutText,
    'style': style,
    'show_price': showPrice,
    if (references.isNotEmpty)
      'references': references.map((v) => v.toJson()).toList(),
  };
}

class CreativePreview {
  CreativePreview.from(CreativeMap j)
    : product = CreativeProduct.from(map(j['product'])),
      brief = CreativeBrief.from(map(j['brief'])) {
    if (j['charged_credits'] != 0) {
      throw const ApiFailure('Prévia não confirmada.');
    }
  }
  final CreativeProduct product;
  final CreativeBrief brief;
}

class CreativeDraft extends CreativePreview {
  CreativeDraft.from(CreativeMap j)
    : id = j['id'] as String,
      revision = j['revision'] as int,
      super.from(j) {
    if (j['state'] != 'private_draft' ||
        revision < 1 ||
        !RegExp(r'^[a-f0-9]{40}$').hasMatch(id)) {
      throw const ApiFailure('Rascunho não confirmado.');
    }
  }
  final String id;
  final int revision;
}

class CreativeSnapshot {
  CreativeSnapshot.from(CreativeMap j)
    : name = map(j['brand'])['name'] as String,
      primary = map(j['brand'])['primary'] as String?,
      secondary = map(j['brand'])['secondary'] as String?,
      products = (j['products'] as List)
          .map((v) => CreativeProduct.from(map(v)))
          .toList(),
      drafts = (j['drafts'] as List)
          .map((v) => CreativeDraft.from(map(v)))
          .toList(),
      algorithm = j['algorithm'] == null ? null : map(j['algorithm']),
      more = j['more_products'] == true {
    if (j['charged_credits'] != 0 ||
        products.length > 80 ||
        drafts.length > 50 ||
        products.map((p) => p.id).toSet().length != products.length) {
      throw const ApiFailure('Catálogo não confirmado.');
    }
  }
  CreativeSnapshot._(
    this.name,
    this.primary,
    this.secondary,
    this.products,
    this.drafts,
    this.algorithm,
    this.more,
  );
  CreativeSnapshot withDraft(CreativeDraft d) => CreativeSnapshot._(
    name,
    primary,
    secondary,
    products,
    [d, ...drafts.where((x) => x.id != d.id)],
    algorithm,
    more,
  );
  final String name;
  final String? primary, secondary;
  final List<CreativeProduct> products;
  final List<CreativeDraft> drafts;
  final CreativeMap? algorithm;
  final bool more;
}

abstract interface class CreativeBackend {
  Future<CreativeSnapshot> list(Session s, String brand);
  Future<CreativePreview> preview(
    Session s,
    String brand,
    String product,
    String section,
  );
  Future<CreativeDraft> save(Session s, String brand, CreativeMap payload);
  Future<CreativeReferenceCatalog> references(
    Session s,
    String brand,
    CreativeProduct product,
  );
  Future<CreativeReferenceImage> reference(
    Session s,
    String brand,
    CreativeProduct product,
    String id,
  );
}

class HttpCreativeBackend
    implements CreativeBackend, CreativeLabBackend, CreativeLabResultsBackend {
  HttpCreativeBackend({http.Client? client, String origin = apiOrigin})
    : client = client ?? http.Client(),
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
  Future<CreativeMap> request(
    Session s,
    String b,
    String path, [
    CreativeMap? payload,
  ]) async {
    final req =
        http.Request(
            payload == null ? 'GET' : 'POST',
            origin.resolve('/api/ai/creatives/native$path'),
          )
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer ${s.token}',
            'X-Brand-Id': b,
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            'Cache-Control': 'no-store',
          });
    if (payload != null) req.body = jsonEncode(payload);
    final resp = await http.Response.fromStream(
      await client.send(req).timeout(const Duration(seconds: 15)),
    ).timeout(const Duration(seconds: 15));
    if (resp.bodyBytes.length > 500000) {
      throw const ApiFailure('Resposta inválida.');
    }
    CreativeMap j;
    try {
      j = map(jsonDecode(utf8.decode(resp.bodyBytes)));
    } catch (_) {
      throw const ApiFailure("Resposta inválida.");
    }
    if (resp.statusCode != 200 || j['success'] != true || j['brand_id'] != b) {
      throw ApiFailure(switch (j['error']) {
        'product_unavailable' => 'Produto não disponível nesta organização.',
        'product_changed' =>
          'O produto mudou. Atualize a prévia antes de salvar.',
        'revision_conflict' => 'O rascunho mudou. Atualize a biblioteca.',
        'preview_disabled' => 'Piloto de criativos não habilitado.',
        'draft_limit' => 'Limite de rascunhos alcançado.',
        'reference_unavailable' =>
          'Referência não disponível ou não recuperada.',
        'lab_disabled' =>
          'Laboratório ainda não habilitado para esta organização.',
        'lab_quota' => 'Saldo de laboratório insuficiente.',
        'result_storage_limit' => 'Coleção de teste atingiu o limite.',
        'result_integrity' => 'Integridade do arquivo não confirmada.',
        'result_storage_unavailable' =>
          'Armazenamento de teste ainda não habilitado.',
        'result_unavailable' => 'Este resultado ainda não está disponível.',
        'quote_changed' =>
          'A proposta mudou. Revise novamente antes de aprovar.',
        'model_unavailable' => 'Configuração Atlas Global não confirmada.',
        'reference_changed' =>
          'A imagem de referência mudou. Revise antes de salvar.',
        _ => 'Não foi possível confirmar a operação.',
      }, status: resp.statusCode);
    }
    return j;
  }

  Future<CreativeMap> labRequest(
    Session s,
    String b,
    String path, [
    CreativeMap? body,
  ]) async {
    final j = await request(s, b, '/lab$path', body);
    synthetic(j);
    return j;
  }

  @override
  Future<LabSnapshot> labList(Session s, String b) async =>
      LabSnapshot.from(await labRequest(s, b, ''));
  @override
  Future<LabQuote> labQuote(
    Session s,
    String b,
    String draft,
    int revision,
  ) async {
    final q = LabQuote.from(
      map(
        (await labRequest(s, b, '/quote', {
          'draft_id': draft,
          'draft_revision': revision,
        }))['quote'],
      ),
    );
    if (q.draftId != draft || q.revision != revision) {
      throw badLab;
    }
    return q;
  }

  @override
  Future<LabJob> labPrepare(
    Session s,
    String b,
    LabQuote q,
    String operation,
  ) async {
    final j = LabJob.from(
      map(
        (await labRequest(s, b, '/prepare', {
          'operation_id': operation,
          'draft_id': q.draftId,
          'draft_revision': q.revision,
          'fingerprint': q.fingerprint,
          'confirm_synthetic': true,
        }))['job'],
      ),
    );
    if (j.fingerprint != q.fingerprint ||
        j.draftId != q.draftId ||
        j.revision != q.revision ||
        j.outputs.length != q.units) {
      throw badLab;
    }
    return j;
  }

  @override
  Future<LabJob> labRun(Session s, String b, String id, String scenario) async {
    final j = LabJob.from(
      map(
        (await labRequest(s, b, '/run', {
          'id': id,
          'scenario': scenario,
        }))['job'],
      ),
    );
    if (j.id != id) {
      throw badLab;
    }
    return j;
  }

  @override
  Future<LabResult> labResult(
    Session s,
    String b,
    LabJob job,
    LabOutput output,
  ) async {
    if (output.status != 'completed') throw badLab;
    return LabResult.from(
      map(
        (await labRequest(s, b, '/result', {
          'id': job.id,
          'ordinal': output.ordinal,
        }))['result'],
      ),
      job,
      output,
    );
  }

  @override
  Future<CreativeSnapshot> list(Session s, String b) async =>
      CreativeSnapshot.from(await request(s, b, ''));
  @override
  Future<CreativePreview> preview(
    Session s,
    String b,
    String p,
    String section,
  ) async {
    final v = CreativePreview.from(
      await request(s, b, '/preview', {'product_id': p, 'section': section}),
    );
    if (v.product.id != p || v.brief.section != section) {
      throw const ApiFailure('Prévia de outro produto ou objetivo.');
    }
    return v;
  }

  Future<CreativeMap> referenceRequest(
    Session s,
    String b,
    CreativeProduct p,
    String path, [
    String? id,
  ]) async {
    final j = await request(s, b, path, {
      'product_id': p.id,
      'product_revision': p.revision,
      if (id != null) 'reference_id': id,
    });
    if (j['product_id'] != p.id ||
        j['product_revision'] != p.revision ||
        j['charged_credits'] != 0) {
      throw const ApiFailure('Referência de outro produto.');
    }
    return j;
  }

  @override
  Future<CreativeReferenceCatalog> references(
    Session s,
    String b,
    CreativeProduct p,
  ) async {
    final result = CreativeReferenceCatalog.from(
      await referenceRequest(s, b, p, '/references'),
    );
    if (result.items.any(
      (x) => x.source == 'catalog' && x.id != 'catalog:${p.id}',
    )) {
      throw const ApiFailure('Capa de outro produto.');
    }
    return result;
  }

  @override
  Future<CreativeReferenceImage> reference(
    Session s,
    String b,
    CreativeProduct p,
    String id,
  ) async {
    if (!validCreativeReference(id) ||
        id.startsWith('catalog:') && id != 'catalog:${p.id}') {
      throw const ApiFailure('Referência inválida.');
    }
    final result = CreativeReferenceImage.from(
      map((await referenceRequest(s, b, p, '/reference', id))['reference']),
    );
    if (result.pointer.id != id) {
      throw const ApiFailure('Imagem de outra referência.');
    }
    return result;
  }

  @override
  Future<CreativeDraft> save(Session s, String b, CreativeMap payload) async {
    final j = await request(s, b, '/save', payload);
    final d = CreativeDraft.from(map(j['draft']));
    if (j['operation_id'] != payload['operation_id'] ||
        d.product.id != payload['product_id'] ||
        d.product.revision != payload['product_revision'] ||
        d.revision != (payload['revision'] as int) + 1 ||
        payload['id'] != null && payload['id'] != d.id ||
        jsonEncode(d.brief.references.map((r) => r.toJson()).toList()) !=
            jsonEncode(map(payload['brief'])['references'] ?? [])) {
      throw const ApiFailure('Recibo não confirmado.');
    }
    return d;
  }
}

CreativeMap creativeSavePayload(
  CreativePreview p,
  CreativeBrief brief, {
  CreativeDraft? current,
}) => {
  'operation_id': composerOperation(),
  'id': current?.id,
  'revision': current?.revision ?? 0,
  'product_id': p.product.id,
  'product_revision': p.product.revision,
  'brief': brief.toJson(),
};
