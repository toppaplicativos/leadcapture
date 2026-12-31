import 'dart:convert';
import 'dart:math';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

const affiliateKinds = {
  'network': 'Rede',
  'programs': 'Programas',
  'applications': 'Candidaturas',
  'sales': 'Vendas',
  'payouts': 'Repasses',
};
const affiliateStatus = {
  'active': 'Ativo',
  'pending': 'Pendente',
  'suspended': 'Suspenso',
  'inactive': 'Inativo',
  'blocked': 'Bloqueado',
  'rejected': 'Rejeitado',
  'draft': 'Rascunho',
  'closed': 'Encerrado',
  'approved': 'Aprovado no legado',
  'withdrawn': 'Retirado',
  'cancelled': 'Cancelado',
  'paid': 'Marcado pago',
  'requested': 'Solicitado',
  'processing': 'Em processamento',
  'unknown': 'Não confirmado',
  'revoked': 'Revogado',
  'onboarding': 'Em integração',
};
const reviewDispositions = {
  'needs_review': 'Revisar',
  'needs_evidence': 'Pedir evidência',
  'ready_for_review': 'Pronto para revisão',
  'hold': 'Aguardar',
};
const commissionModes = {
  'percentage': 'Percentual',
  'fixed_per_order': 'Fixo por pedido',
  'fixed_per_unit': 'Por unidade',
  'fixed_per_kg': 'Por kg',
};
const orderEvidenceLabels = {
  'unavailable': 'Pedidos indisponíveis',
  'unlinked': 'Sem pedido vinculado neste escopo',
  'cancel_or_refund_recorded': 'Cancelamento/estorno registrado',
  'marked_paid': 'Pedido marcado pago',
  'not_confirmed': 'Pagamento não confirmado',
};
const _bad = ApiFailure('Resposta de afiliados não confirmada.');
bool affiliateId(dynamic v) =>
    v is String && RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(v);
bool _op(dynamic v) => v is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(v);
bool _rev(dynamic v) => v is String && RegExp(r'^[a-f0-9]{64}$').hasMatch(v);
String affiliateOperation() {
  final r = Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

int? _number(dynamic v, {bool signed = false}) {
  if (v == null) return null;
  if (v is! int || !signed && v < 0 || v.abs() > 9007199254740991) throw _bad;
  return v;
}

String _txt(dynamic v, int max) {
  if (v is! String || v.length > max) throw _bad;
  return v;
}

List<JsonMap> _rows(dynamic v, int max) {
  final r = objects(v);
  if (v is! List || r.length != v.length || r.length > max) throw _bad;
  return r;
}

String affiliateMoney(dynamic raw) {
  final n = _number(raw, signed: true);
  if (n == null) return '—';
  final absolute = n.abs(),
      integer = (absolute ~/ 100).toString(),
      fraction = (absolute % 100).toString().padLeft(2, '0');
  final buf = StringBuffer();
  for (int i = 0; i < integer.length; i++) {
    if (i > 0 && (integer.length - i) % 3 == 0) buf.write('.');
    buf.write(integer[i]);
  }
  return '${n < 0 ? '-' : ''}R\$ $buf,$fraction';
}

String commissionLabel(dynamic mode, dynamic value) {
  if (!commissionModes.containsKey(mode) ||
      value is! String ||
      !RegExp(r'^\d+(\.\d{1,4})?$').hasMatch(value)) {
    return 'Não confirmada';
  }
  final display = value
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), ''); // preserve whole numbers below
  final formatted = (value.contains('.') ? display : value).replaceAll(
    '.',
    ',',
  );
  return mode == 'percentage'
      ? '$formatted%'
      : 'R\$ $formatted • ${commissionModes[mode]}';
}

class AffiliateSummary {
  AffiliateSummary(JsonMap j)
    : sources = object(j['sources']),
      network = j['network'] == null ? null : object(j['network']),
      programs = j['programs'] == null ? null : object(j['programs']),
      applications = j['applications'] == null
          ? null
          : object(j['applications']),
      sales = j['sales'] == null ? null : object(j['sales']),
      payouts = j['payouts'] == null ? null : object(j['payouts']),
      reviewEnabled = j['review_enabled'] == true {
    if (j['financial_actions_enabled'] != false ||
        j['currency_basis'] != 'legacy_brl_not_recorded_per_entry' ||
        j['review_enabled'] is! bool ||
        affiliateKinds.keys.any(
          (k) => !['available', 'unavailable'].contains(sources[k]),
        )) {
      throw _bad;
    }
    for (final values in [network, programs, applications, sales, payouts]) {
      if (values != null) {
        for (final e in values.entries) {
          _number(e.value, signed: e.key.endsWith('_cents'));
        }
      }
    }
  }
  final JsonMap sources;
  final JsonMap? network, programs, applications, sales, payouts;
  final bool reviewEnabled;
  JsonMap? metrics(String k) => switch (k) {
    'network' => network,
    'programs' => programs,
    'applications' => applications,
    'sales' => sales,
    _ => payouts,
  };
}

class AffiliateItem {
  AffiliateItem(this.kind, this.data)
    : id = str(data['id']),
      title = _txt(data['title'], 160),
      status = str(data[kind == 'sales' ? 'commission_status' : 'status']) {
    if (!affiliateKinds.containsKey(kind) ||
        !affiliateId(id) ||
        !affiliateStatus.containsKey(status)) {
      throw _bad;
    }
    for (final e in data.entries) {
      if (e.key.endsWith('_cents')) _number(e.value, signed: true);
    }
    if (kind == 'sales' &&
        (!orderEvidenceLabels.containsKey(data['order_evidence']) ||
            data['review_required'] is! bool ||
            data['order_id'] != null && !affiliateId(data['order_id']))) {
      throw _bad;
    }
  }
  final String kind, id, title, status;
  final JsonMap data;
  bool get needsReview => data['review_required'] == true;
}

class AffiliatePageData {
  AffiliatePageData(JsonMap j)
    : kind = str(j['kind']),
      available = j['source_state'] == 'available',
      more = j['more'] == true,
      items = _rows(
        j['items'],
        50,
      ).map((x) => AffiliateItem(str(j['kind']), x)).toList() {
    if (!affiliateKinds.containsKey(kind) ||
        !['available', 'unavailable'].contains(j['source_state']) ||
        j['more'] is! bool ||
        !available && items.isNotEmpty ||
        items.map((r) => r.id).toSet().length != items.length) {
      throw _bad;
    }
  }
  final String kind;
  final bool available, more;
  final List<AffiliateItem> items;
}

class AffiliateReview {
  AffiliateReview(JsonMap j)
    : revision = _number(j['revision']) ?? 0,
      disposition = str(j['disposition']),
      note = _txt(j['note'], 400),
      stale = j['stale'] == true,
      updated = str(j['updated_at']) {
    if (revision <= 0 ||
        !reviewDispositions.containsKey(disposition) ||
        j['stale'] is! bool) {
      throw _bad;
    }
  }
  final int revision;
  final String disposition, note, updated;
  final bool stale;
}

class AffiliateDetail {
  AffiliateDetail(JsonMap j)
    : item = AffiliateItem(str(j['kind']), object(j['item'])),
      extra = j,
      reviewEnabled = j['review_enabled'] == true,
      entityRevision = str(j['entity_revision']),
      review = j['review'] == null
          ? null
          : AffiliateReview(object(j['review'])) {
    if (j['financial_actions_enabled'] != false) throw _bad;
    if (['applications', 'sales'].contains(item.kind) &&
        (!_rev(entityRevision) || j['review_enabled'] is! bool)) {
      throw _bad;
    }
  }
  final AffiliateItem item;
  final JsonMap extra;
  final bool reviewEnabled;
  final String entityRevision;
  final AffiliateReview? review;
  String get entityKind => item.kind == 'applications' ? 'application' : 'sale';
}

class AffiliateReviewReceipt {
  AffiliateReviewReceipt(JsonMap j)
    : operation = str(j['operation_id']),
      kind = str(j['kind']),
      id = str(j['id']),
      revision = _number(j['revision']) ?? 0 {
    if (!_op(operation) ||
        !['application', 'sale'].contains(kind) ||
        !affiliateId(id) ||
        revision <= 0) {
      throw _bad;
    }
  }
  final String operation, kind, id;
  final int revision;
}

abstract interface class AffiliateBackend {
  Future<AffiliateSummary> summary(Session s, String brand);
  Future<AffiliatePageData> list(
    Session s,
    String brand,
    String kind,
    int offset,
  );
  Future<AffiliateDetail> detail(
    Session s,
    String brand,
    String kind,
    String id,
  );
  Future<AffiliateReviewReceipt> save(Session s, String brand, JsonMap body);
  Future<AffiliateReviewReceipt?> receipt(
    Session s,
    String brand,
    String operation,
  );
}

class HttpAffiliateBackend implements AffiliateBackend {
  HttpAffiliateBackend({http.Client? client, String origin = apiOrigin})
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
  Future<JsonMap> request(
    Session s,
    String b,
    String path,
    JsonMap body,
  ) async {
    if (!affiliateId(b)) throw const ApiFailure('Organização inválida.');
    try {
      final req =
          http.Request('POST', origin.resolve('/api/affiliates-native/$path'))
            ..followRedirects = false
            ..headers.addAll({
              'Authorization': 'Bearer ${s.token}',
              'x-brand-id': b,
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              'Cache-Control': 'no-store',
            })
            ..body = jsonEncode(body);
      final res = await http.Response.fromStream(
        await client.send(req).timeout(const Duration(seconds: 18)),
      ).timeout(const Duration(seconds: 12));
      if (res.bodyBytes.length > 500000) throw _bad;
      final j = object(jsonDecode(utf8.decode(res.bodyBytes)));
      if (res.statusCode != 200 || j['success'] != true || j['brand_id'] != b) {
        throw ApiFailure(switch (j['error']) {
          'entity_revision_conflict' =>
            'O registro de origem mudou. Reabra e revise antes de salvar.',
          'revision_conflict' => 'A anotação mudou. Reabra a versão atual.',
          'pilot_disabled' => 'Anotações ainda não habilitadas.',
          _ =>
            res.statusCode == 401
                ? 'Sua sessão expirou.'
                : 'Não foi possível confirmar os dados de afiliados.',
        }, status: res.statusCode);
      }
      return j;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure('Confira a conexão e tente novamente.');
    }
  }

  @override
  Future<AffiliateSummary> summary(Session s, String b) async =>
      AffiliateSummary(await request(s, b, 'summary', {}));
  @override
  Future<AffiliatePageData> list(
    Session s,
    String b,
    String k,
    int offset,
  ) async {
    final r = AffiliatePageData(
      await request(s, b, 'list', {'kind': k, 'offset': offset}),
    );
    if (r.kind != k) throw _bad;
    return r;
  }

  @override
  Future<AffiliateDetail> detail(
    Session s,
    String b,
    String k,
    String id,
  ) async {
    final r = AffiliateDetail(
      await request(s, b, 'detail', {'kind': k, 'id': id}),
    );
    if (r.item.kind != k || r.item.id != id) throw _bad;
    return r;
  }

  @override
  Future<AffiliateReviewReceipt> save(Session s, String b, JsonMap body) async {
    final r = AffiliateReviewReceipt(
      object((await request(s, b, 'review', body))['receipt']),
    );
    if (r.operation != body['operation_id'] ||
        r.kind != body['kind'] ||
        r.id != body['id'] ||
        r.revision != (body['revision'] as int) + 1) {
      throw _bad;
    }
    return r;
  }

  @override
  Future<AffiliateReviewReceipt?> receipt(
    Session s,
    String b,
    String op,
  ) async {
    final v = (await request(s, b, 'receipt', {'operation_id': op}))['receipt'];
    if (v == null) return null;
    final r = AffiliateReviewReceipt(object(v));
    if (r.operation != op) throw _bad;
    return r;
  }
}
