import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import '../backend.dart';
import '../workspace/api.dart';

abstract interface class OrderOpsBackend {
  Future<JsonMap> get(
    Session s,
    String brand,
    String path, [
    Map<String, String>? query,
  ]);
  Future<JsonMap> post(Session s, String brand, String path, JsonMap body);
}

class HttpOrderOpsBackend implements OrderOpsBackend {
  HttpOrderOpsBackend({http.Client? client, String origin = apiOrigin})
    : client = client ?? http.Client(),
      origin = Uri.parse(origin) {
    if ((this.origin.scheme != 'https' &&
            !(this.origin.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(this.origin.host))) ||
        this.origin.userInfo.isNotEmpty ||
        this.origin.hasQuery ||
        this.origin.hasFragment ||
        !['', '/'].contains(this.origin.path)) {
      throw ArgumentError('Origem inválida');
    }
  }
  final http.Client client;
  final Uri origin;
  static const messages = {
    'pilot_disabled': 'Operação nativa ainda não habilitada nesta organização.',
    'quote_changed': 'Preço ou estoque mudou. Revise a cotação.',
    'insufficient_stock': 'Estoque insuficiente.',
    'stock_reconciliation_required':
        'Estoque precisa de conferência antes da venda.',
    'complex_product':
        'Este produto exige o fluxo especializado do sistema web.',
    'revision_conflict': 'O pedido mudou. Atualize antes de agir.',
    'invalid_transition': 'Este avanço não é permitido neste estado.',
    'amount_mismatch': 'O valor informado não confere com o pedido.',
    'operation_conflict':
        'Esta operação já foi encerrada ou possui outro conteúdo.',
    'invalid_input': 'Confira os campos e tente novamente.',
    'invalid_phone':
        'Informe um telefone completo, sem adivinhar o código de área.',
    'payment_reference_used':
        'Essa referência de recebimento já está vinculada a outro pedido.',
  };
  Future<JsonMap> request(
    Session s,
    String b,
    String method,
    String path, {
    JsonMap? body,
    Map<String, String>? params,
  }) async {
    if (b.isEmpty || !RegExp(r'^/[a-zA-Z0-9_/-]+$').hasMatch(path)) {
      throw const ApiFailure('Organização ou operação inválida.');
    }
    try {
      final req =
          http.Request(
              method,
              origin
                  .resolve('/api/native-order-ops$path')
                  .replace(queryParameters: params),
            )
            ..followRedirects = false
            ..headers.addAll({
              'Accept': 'application/json',
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${s.token}',
              'x-brand-id': b,
            });
      if (body != null) req.body = jsonEncode(body);
      final r = await http.Response.fromStream(
        await client.send(req).timeout(const Duration(seconds: 20)),
      ).timeout(const Duration(seconds: 10));
      final j = object(jsonDecode(r.body));
      if (r.statusCode != 200 || j['success'] != true || j['brand_id'] != b) {
        throw ApiFailure(
          messages[j['error']] ??
              (r.statusCode == 401
                  ? 'Sua sessão expirou.'
                  : r.statusCode == 403
                  ? 'Operação não autorizada.'
                  : 'Não foi possível confirmar a operação.'),
          status: r.statusCode,
        );
      }
      return j;
    } on ApiFailure {
      rethrow;
    } catch (_) {
      throw const ApiFailure(
        'Não foi possível confirmar a resposta. Confira a conexão.',
      );
    }
  }

  @override
  Future<JsonMap> get(
    Session s,
    String brand,
    String path, [
    Map<String, String>? query,
  ]) => request(s, brand, 'GET', path, params: query);
  @override
  Future<JsonMap> post(Session s, String brand, String path, JsonMap body) =>
      request(s, brand, 'POST', path, body: body);
}

abstract interface class OrderOperationMarker {
  Future<String?> read(Session s, String brand);
  Future<void> put(Session s, String brand, String id);
  Future<void> clear(Session s, String brand);
}

class SecureOrderOperationMarker implements OrderOperationMarker {
  const SecureOrderOperationMarker();
  static const storage = FlutterSecureStorage();
  String key(Session s, String b) {
    final u = str(s.user['id']);
    if (u.isEmpty || b.isEmpty) {
      throw StateError('Identidade indisponível');
    }
    return 'native-order-op:${Uri.encodeComponent(u)}:${Uri.encodeComponent(b)}';
  }

  @override
  Future<String?> read(Session s, String brand) =>
      storage.read(key: key(s, brand));
  @override
  Future<void> put(Session s, String brand, String id) =>
      storage.write(key: key(s, brand), value: id);
  @override
  Future<void> clear(Session s, String brand) =>
      storage.delete(key: key(s, brand));
}

class OrderOpsController extends ChangeNotifier {
  OrderOpsController(
    this.session,
    this.brand,
    this.api,
    this.marker, {
    this.orderId,
  });
  final Session session;
  final String brand;
  final OrderOpsBackend api;
  final OrderOperationMarker marker;
  String? orderId, pending, error;
  bool enabled = false,
      loading = true,
      busy = false,
      searching = false,
      dead = false;
  List<JsonMap> products = [], notices = [];
  JsonMap? quote, operation, receipt;
  JsonMap? reviewedSale;
  int _search = 0;
  void changed() {
    if (!dead) notifyListeners();
  }

  void report(Object e) {
    error = e is ApiFailure
        ? e.message
        : 'Não foi possível confirmar a operação.';
    changed();
  }

  Future<void> initialize() async {
    loading = true;
    error = null;
    changed();
    try {
      final cap = await api.get(session, brand, '/capability');
      enabled = cap['enabled'] == true;
      if (!enabled) return;
      pending = await marker.read(session, brand);
      if (pending != null && !RegExp(r'^[a-f0-9]{32}$').hasMatch(pending!)) {
        throw const ApiFailure('Registro local de operação inválido.');
      }
      if (pending != null) await recover();
      if (orderId != null) {
        await readOrder();
      } else {
        await search('');
      }
      await loadNotices();
    } catch (e) {
      report(e);
    } finally {
      loading = false;
      changed();
    }
  }

  Future<void> loadNotices() async {
    try {
      notices = objects((await api.get(session, brand, '/notices'))['notices']);
      changed();
    } catch (_) {}
  }

  Future<void> search(String q) async {
    if (!enabled || dead) return;
    final seq = ++_search;
    searching = true;
    changed();
    try {
      final j = await api.get(session, brand, '/catalog', {'q': q});
      if (!dead && seq == _search) {
        products = objects(j['products']);
      }
    } catch (e) {
      if (!dead && seq == _search) report(e);
    } finally {
      if (seq == _search) {
        searching = false;
        changed();
      }
    }
  }

  void invalidate() {
    quote = null;
    reviewedSale = null;
    changed();
  }

  Future<void> preview(JsonMap sale) async {
    if (!enabled || busy || pending != null) return;
    busy = true;
    error = null;
    quote = null;
    reviewedSale = null;
    changed();
    try {
      final q = await api.post(session, brand, '/quote', sale);
      if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(str(q['quote_revision'])) ||
          q['items'] is! List ||
          int.tryParse(str(q['total_cents'])) == null) {
        throw const ApiFailure('Cotação não confirmada.');
      }
      reviewedSale = object(jsonDecode(jsonEncode(sale)));
      quote = q;
    } catch (e) {
      report(e);
    } finally {
      busy = false;
      changed();
    }
  }

  Future<void> readOrder() async {
    final oid = orderId;
    if (oid == null) return;
    final j = await api.get(session, brand, '/orders/$oid');
    final o = object(j['operation']);
    if (o.isNotEmpty && o['order_id'] != oid) {
      throw const ApiFailure('Pedido fora do contexto.');
    }
    operation = o.isEmpty ? null : o;
    changed();
  }

  String _newId() {
    final r = Random.secure();
    return List.generate(
      16,
      (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  Future<void> submit() async {
    if (quote == null || reviewedSale == null) return;
    await _execute('/create', {
      'sale': reviewedSale,
      'quote_revision': quote!['quote_revision'],
      'confirm': true,
    });
  }

  Future<void> transition(
    String action, {
    String? reference,
    int? amount,
  }) async {
    final o = operation, oid = orderId;
    if (o == null ||
        oid == null ||
        !(o['actions'] is List && (o['actions'] as List).contains(action))) {
      return;
    }
    await _execute('/orders/$oid/transition', {
      'revision': o['revision'],
      'action': action,
      'confirm': true,
      if (reference != null) 'payment_reference': reference,
      if (amount != null) 'amount_cents': amount,
    });
  }

  Future<void> _execute(String path, JsonMap body) async {
    if (!enabled || busy || pending != null || dead) return;
    busy = true;
    error = null;
    changed();
    try {
      // A persisted marker must exist before any POST. Check storage again to avoid
      // overwriting an outstanding operation from an earlier view.
      pending = await marker.read(session, brand);
      if (pending != null) {
        throw const ApiFailure('Existe uma operação aguardando confirmação.');
      }
      final id = _newId();
      await marker.put(session, brand, id);
      pending = id;
      changed();
      final result = await api.post(session, brand, path, {
        ...body,
        'operation_id': id,
      });
      await _accept(object(result['receipt']), id);
    } catch (e) {
      report(e);
    } finally {
      busy = false;
      changed();
    }
  }

  Future<void> _accept(JsonMap r, String id) async {
    if (r['operation_id'] != id ||
        ![
          'awaiting_payment',
          'paid_manual',
          'paid_gateway_test',
          'preparing',
          'ready',
          'in_transit',
          'delivered',
          'cancelled',
          'retired',
        ].contains(r['stage'])) {
      throw const ApiFailure('Recibo não confirmado.');
    }
    if (r['stage'] != 'retired' &&
        !RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(str(r['order_id']))) {
      throw const ApiFailure('Recibo inválido.');
    }
    if (await marker.read(session, brand) != id) {
      throw const ApiFailure('Operação local mudou. Verifique novamente.');
    }
    await marker.clear(session, brand);
    pending = null;
    receipt = r;
    quote = null;
    reviewedSale = null;
    error = null;
    if (r['stage'] != 'retired') {
      orderId = str(r['order_id']);
      await readOrder();
      await loadNotices();
    }
    changed();
  }

  Future<void> recover({bool retire = false}) async {
    final id = pending;
    if (id == null || busy) return;
    busy = true;
    error = null;
    changed();
    try {
      final result = retire
          ? await api.post(session, brand, '/receipts/$id/retire', {
              'confirm': true,
            })
          : await api.get(session, brand, '/receipts/$id');
      final r = object(result['receipt']);
      if (r.isEmpty) {
        error =
            'Nenhum recibo confirmado ainda. Verifique novamente ou encerre esta tentativa com segurança.';
      } else {
        await _accept(r, id);
      }
    } catch (e) {
      report(e);
    } finally {
      busy = false;
      changed();
    }
  }

  @override
  void dispose() {
    dead = true;
    super.dispose();
  }
}
