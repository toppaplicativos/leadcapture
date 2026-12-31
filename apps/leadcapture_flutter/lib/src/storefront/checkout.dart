import 'dart:convert';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:url_launcher/url_launcher.dart';
import '../qa_mode.dart';
import 'api.dart';
import 'controller.dart';
import 'tracking.dart';

const _paper = Color(0xfff7f6f2),
    _ink = Color(0xff202720),
    _muted = Color(0xff656b63),
    _stroke = Color(0xffe5e6e0);

abstract interface class CheckoutStorage {
  Future<Map<String, dynamic>?> read(String id);
  Future<void> write(String id, Map<String, dynamic> value);
  Future<void> clear(String id);
}

class SecureCheckoutStorage implements CheckoutStorage {
  const SecureCheckoutStorage();
  static const _secure = FlutterSecureStorage();
  String _key(String id) => 'lc.checkout.pending.v1.$id';
  @override
  Future<Map<String, dynamic>?> read(String id) async {
    final raw = await _secure.read(key: _key(id));
    if (raw == null) return null;
    final value = jsonDecode(raw);
    if (value is! Map ||
        value['operation'] is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(value['operation']) ||
        value['cart'] is! Map) {
      throw const FormatException('Operação local inválida.');
    }
    return Map<String, dynamic>.from(value);
  }

  @override
  Future<void> write(String id, Map<String, dynamic> value) =>
      _secure.write(key: _key(id), value: jsonEncode(value));
  @override
  Future<void> clear(String id) => _secure.delete(key: _key(id));
}

class CheckoutPage extends StatefulWidget {
  const CheckoutPage({
    super.key,
    required this.shop,
    required this.backend,
    required this.accent,
    required this.legacy,
    this.storage = const SecureCheckoutStorage(),
    this.hasReferral = false,
    this.referralInvalid = false,
    this.openGateway,
    this.trackingStorage = const SecureTrackingStorage(),
    this.onPublicExit,
  });
  final ShopController shop;
  final CheckoutBackend backend;
  final Color accent;
  final VoidCallback legacy;
  final CheckoutStorage storage;
  final bool hasReferral;
  final bool referralInvalid;
  final Future<bool> Function(Uri)? openGateway;
  final TrackingStorage trackingStorage;

  /// Optional exit for a cold public deep link without a back stack.
  final VoidCallback? onPublicExit;
  @override
  State<CheckoutPage> createState() => _CheckoutPageState();
}

class _CheckoutPageState extends State<CheckoutPage> {
  final form = GlobalKey<FormState>();
  final fields = {
    for (final name in [
      'name',
      'phone',
      'email',
      'cep',
      'street',
      'number',
      'district',
      'city',
      'state',
      'complement',
      'coupon',
    ])
      name: TextEditingController(),
  };
  late final store = widget.shop.data!.store;
  late final snapshot = Map<String, int>.of(widget.shop.cart);
  late final items = [
    for (final e in snapshot.entries)
      if (widget.shop.find(e.key) != null)
        {
          'listing_id': e.key,
          'quantity': e.value,
          'price_cents': widget.shop.find(e.key)!.price,
        },
  ];
  Map<String, dynamic>? options, quote, pending, receipt, submitted;
  bool working = true, consent = false, unknown = false, storageBlocked = false;
  bool lookingUpCep = false;
  String? cepMessage, foundCep;
  bool cepLocated = false;
  int _lookupSequence = 0;
  bool get postalEnabled => options?['cep_lookup'] == true;
  bool get postalManual => options?['cep_policy'] == 'manual_review';
  int step = 0;
  String? error;
  Timer? _holdClock;
  bool _expiryChecked = false;
  Uri? _gatewayLink;
  bool get gatewayTest => receipt?['payment_timing'] == 'gateway_test';
  DateTime? get deadline => DateTime.tryParse(
    receipt?['reservation_expires_at']?.toString() ?? '',
  )?.toLocal();
  bool get timedPending =>
      receipt?['stage'] == 'awaiting_payment' &&
      receipt?['reservation_state'] == 'held' &&
      deadline != null;
  String get holdTime {
    final time = deadline;
    if (time == null) return '';
    final remaining = time.difference(DateTime.now());
    if (remaining.isNegative || remaining.inSeconds <= 0) {
      return 'Prazo encerrado';
    }
    final mins = remaining.inMinutes;
    final seconds = (remaining.inSeconds % 60).toString().padLeft(2, '0');
    return '$mins min $seconds s';
  }

  void _watchHold() {
    _holdClock?.cancel();
    if (!timedPending) return;
    _holdClock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      refresh();
      if (!_expiryChecked &&
          deadline?.isBefore(DateTime.now()) == true &&
          !working) {
        _expiryChecked = true;
        if (gatewayTest) {
          checkGateway();
        } else {
          recover();
        }
      }
    });
  }

  String method = 'pickup', payment = 'pix';
  String get money =>
      moneyStore(quote?['total_cents'] as int? ?? widget.shop.subtotal, 'BRL');
  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _holdClock?.cancel();
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  String value(String name) => fields[name]!.text.trim();
  Future<Map<String, dynamic>> call(String action, Map<String, dynamic> body) =>
      widget.backend.checkout(store.slug, action, body);
  void refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _init() async {
    working = true;
    error = null;
    refresh();
    try {
      pending = await widget.storage.read(store.id);
    } catch (_) {
      storageBlocked = true;
      error =
          'Não foi possível acessar a recuperação segura neste dispositivo.';
      working = false;
      refresh();
      return;
    }
    if (pending != null) {
      await recover();
      return;
    }
    if (snapshot.isEmpty) {
      error = 'Nenhum pedido pendente neste dispositivo.';
      working = false;
      refresh();
      return;
    }
    if (widget.hasReferral || widget.referralInvalid) {
      error = widget.referralInvalid
          ? 'Indicação inválida. Abra novamente o link original.'
          : 'Compras com indicação são concluídas na loja original.';
      working = false;
      refresh();
      return;
    }
    try {
      final result = await call('options', {'store_id': store.id});
      if (result['store_id'] != store.id ||
          result['payment_timing'] != 'manual' ||
          result['pickup_address'] == null && result['delivery'] != true ||
          result['payments'] is! List) {
        throw const FormatException();
      }
      payment = (result['payments'] as List).contains('pix') ? 'pix' : 'cartao';
      if (result['cep_lookup'] == true &&
          !['verified_only', 'manual_review'].contains(result['cep_policy'])) {
        throw const FormatException('Política de endereço inválida.');
      }
      options = result;
      method = result['pickup_address'] != null ? 'pickup' : 'delivery';
    } catch (e) {
      error = e.toString();
    }
    working = false;
    refresh();
  }

  Map<String, dynamic> input() => {
    'store_id': store.id,
    'items': items,
    'customer': {
      'name': value('name'),
      'phone': value('phone'),
      'email': value('email'),
    },
    'fulfillment': {
      'method': method,
      if (method == 'delivery')
        for (final k in [
          'cep',
          'street',
          'number',
          'district',
          'city',
          'state',
          'complement',
        ])
          k: value(k),
    },
    'coupon': value('coupon'),
    'payment': payment,
    'consent': consent,
  };
  bool validQuote(Map<String, dynamic> q) {
    final rev = q['quote_revision'];
    final operation = q['operation'];
    if (operation is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(operation)) {
      return false;
    }
    if (q['store_id'] != store.id ||
        q['payment_timing'] !=
            (payment == 'cartao_online_teste' ? 'gateway_test' : 'manual') ||
        rev is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(rev) ||
        q['items'] is! List) {
      return false;
    }
    if (postalEnabled &&
        method == 'delivery' &&
        ![
          'cep_matched',
          if (postalManual && payment != 'cartao_online_teste') 'manual_review',
        ].contains(q['address_status'])) {
      return false;
    }
    final subtotal = q['subtotal_cents'],
        discount = q['discount_cents'],
        shipping = q['shipping_cents'],
        total = q['total_cents'];
    if ([subtotal, discount, shipping, total].any((v) => v is! int || v < 0)) {
      return false;
    }
    if (total != subtotal - discount + shipping ||
        total < 1 ||
        discount > subtotal) {
      return false;
    }
    final list = q['items'] as List;
    if (list.length != items.length) return false;
    final seen = <String>{};
    var expected = 0;
    for (final line in list) {
      if (line is! Map ||
          line['listing_id'] is! String ||
          !seen.add(line['listing_id'])) {
        return false;
      }
      final original = items
          .where((i) => i['listing_id'] == line['listing_id'])
          .firstOrNull;
      if (original == null ||
          line['quantity'] != original['quantity'] ||
          line['price_cents'] != original['price_cents'] ||
          line['total_cents'] !=
              (original['quantity'] as int) *
                  (original['price_cents'] as int)) {
        return false;
      }
      expected += line['total_cents'] as int;
    }
    return expected == subtotal;
  }

  String get _cepDigits => value('cep').replaceAll('-', '');
  void _changedCep(String _) {
    _lookupSequence++;
    lookingUpCep = false;
    foundCep = null;
    cepMessage = null;
    cepLocated = false;
    refresh();
  }

  Future<void> lookupCep() async {
    if (!postalEnabled || lookingUpCep || working || method != 'delivery') {
      return;
    }
    final cep = _cepDigits;
    if (!RegExp(r'^\d{8}$').hasMatch(cep)) {
      setState(() => cepMessage = 'Informe os 8 números do CEP.');
      return;
    }
    final sequence = ++_lookupSequence;
    const map = {
      'street': 'street',
      'district': 'district',
      'city': 'city',
      'state': 'state',
    };
    final before = {for (final k in map.keys) k: value(k)};
    setState(() {
      lookingUpCep = true;
      cepMessage = null;
      cepLocated = false;
      foundCep = null;
    });
    try {
      final result = await call('cep', {'store_id': store.id, 'cep': cep});
      if (!mounted ||
          sequence != _lookupSequence ||
          _cepDigits != cep ||
          method != 'delivery') {
        return;
      }
      if (result['store_id'] != store.id || result['cep'] != cep) {
        throw const FormatException();
      }
      final ref = result['reference'];
      if (result['status'] == 'found' &&
          ref is Map &&
          ref['cep'] == cep &&
          ref['city'] is String &&
          (ref['city'] as String).isNotEmpty &&
          ref['state'] is String &&
          RegExp(r'^[A-Z]{2}$').hasMatch(ref['state']) &&
          ref['street'] is String &&
          ref['district'] is String) {
        for (final k in map.keys) {
          final proposed = ref[map[k]];
          if (value(k) == before[k] &&
              proposed is String &&
              proposed.isNotEmpty) {
            fields[k]!.text = proposed;
          }
        }
        foundCep = cep;
        cepLocated = true;
        cepMessage =
            'CEP localizado. Confira a rua, o bairro e informe o número.';
      } else if (result['status'] == 'not_found') {
        cepMessage = postalManual
            ? 'CEP não localizado. Preencha o endereço para revisão da loja.'
            : 'CEP não localizado. Confira os números ou escolha retirada.';
      } else {
        cepMessage = postalManual
            ? 'Consulta indisponível. Você pode informar o endereço para revisão da loja.'
            : 'Consulta indisponível. Tente novamente ou escolha retirada.';
      }
    } catch (_) {
      if (mounted && sequence == _lookupSequence) {
        cepMessage = postalManual
            ? 'Não foi possível consultar. A loja poderá revisar o endereço informado.'
            : 'Não foi possível consultar. Verifique o CEP ou escolha retirada.';
      }
    } finally {
      if (mounted && sequence == _lookupSequence) {
        setState(() => lookingUpCep = false);
      }
    }
  }

  Future<void> review() async {
    if (working ||
        lookingUpCep ||
        pending != null ||
        !consent ||
        form.currentState?.validate() != true) {
      return;
    }
    final request = input();
    working = true;
    error = null;
    quote = null;
    refresh();
    try {
      final result = await call('quote', request);
      if (!validQuote(result)) {
        throw const FormatException(
          'Cotação inconsistente. Atualize a sacola.',
        );
      }
      quote = result;
      submitted = request;
      step = 2;
    } catch (e) {
      error = e.toString();
    }
    working = false;
    refresh();
  }

  Future<void> submit() async {
    if (working || pending != null || quote == null || submitted == null) {
      return;
    }
    working = true;
    error = null;
    refresh();
    try {
      final operation = quote!['operation'] as String;
      final record = {'operation': operation, 'cart': snapshot};
      // Persist token BEFORE any possible request. Never persist the buyer's PII.
      await widget.storage.write(store.id, record);
      pending = record;
      refresh();
      final result = await call('submit', {
        'operation': operation,
        'quote_revision': quote!['quote_revision'],
        'checkout': submitted,
        'confirm': true,
      });
      await accept(result);
    } catch (e) {
      error = e.toString();
      if (pending != null) {
        unknown = true;
      } else {
        storageBlocked = true;
      }
    }
    working = false;
    refresh();
  }

  Future<void> accept(Map<String, dynamic> result) async {
    if (result['store_id'] != store.id ||
        ![
          'awaiting_payment',
          'paid_manual',
          'paid_gateway_test',
          'preparing',
          'ready',
          'in_transit',
          'delivered',
          'cancelled',
        ].contains(result['stage']) ||
        result['order_id'] is! String ||
        !RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(result['order_id']) ||
        result['total_cents'] is! int ||
        result['total_cents'] <= 0) {
      throw const FormatException('Confirmação inválida.');
    }
    final timing = result['payment_timing'];
    if (timing == 'gateway_test') {
      final state = result['gateway_state'];
      if (![
            'reserved',
            'starting',
            'open',
            'review',
            'paid_test',
            'expired',
          ].contains(state) ||
          (result['stage'] == 'paid_gateway_test' && state != 'paid_test') ||
          (result['stage'] == 'cancelled' && state != 'expired')) {
        throw const FormatException('Pagamento de teste não confirmado.');
      }
      final raw = result['gateway_url'];
      _gatewayLink = state == 'open' ? _stripeTestUrl(raw) : null;
      if (raw != null && _gatewayLink == null) {
        throw const FormatException('Link de pagamento de teste inválido.');
      }
    } else if (result['stage'] == 'paid_gateway_test') {
      throw const FormatException('Pagamento de teste divergente.');
    } else {
      _gatewayLink = null;
    }
    if (pending?['accepted_order_id'] != null &&
        pending?['accepted_order_id'] != result['order_id']) {
      throw const FormatException('Identidade do pedido mudou.');
    }
    final holdState = result['reservation_state'];
    if (holdState != null &&
        (!['held', 'settled', 'released'].contains(holdState) ||
            DateTime.tryParse(
                  result['reservation_expires_at']?.toString() ?? '',
                ) ==
                null ||
            holdState == 'held' && result['stage'] != 'awaiting_payment' ||
            holdState == 'released' && result['stage'] != 'cancelled')) {
      throw const FormatException('Reserva não confirmada.');
    }
    // Mark the exact order before touching the cart. If storage is interrupted,
    // leave the cart intact; a later receipt refresh never clears a new cart.
    if (pending?['accepted_order_id'] != result['order_id']) {
      final accepted = {...pending!, 'accepted_order_id': result['order_id']};
      await widget.storage.write(store.id, accepted);
      pending = accepted;
      final old = Map<String, int>.from(accepted['cart'] as Map);
      await widget.shop.clearPurchased(store.id, old);
    }
    receipt = result;
    unknown = false;
    error = null;
    final trackingCode = result['tracking_code'];
    final trackingExpiry = DateTime.tryParse(
      result['tracking_expires_at']?.toString() ?? '',
    );
    if (validTrackingCode(trackingCode) && trackingExpiry != null) {
      try {
        await widget.trackingStorage.add(
          store.id,
          TrackedOrder(
            orderId: result['order_id'] as String,
            code: trackingCode as String,
            expiresAt: trackingExpiry,
          ),
        );
      } catch (_) {
        error =
            'Pedido confirmado. Copie o código de acompanhamento para guardar.';
      }
    }
    _watchHold();
  }

  Future<void> recover({bool retire = false}) async {
    if (pending == null) return;
    working = true;
    error = null;
    refresh();
    try {
      final result = await call('recover', {
        'store_id': store.id,
        'operation': pending!['operation'],
        'retire': retire,
      });
      if (result['stage'] == 'unknown') {
        unknown = true;
      } else if (result['stage'] == 'retired') {
        await widget.storage.clear(store.id);
        pending = null;
        unknown = false;
        step = 0;
        quote = null;
        submitted = null;
        await _init();
        return;
      } else {
        await accept(result);
      }
    } catch (e) {
      unknown = true;
      error = e.toString();
    }
    working = false;
    refresh();
  }

  Uri? _stripeTestUrl(dynamic raw) {
    if (raw is! String || raw.length > 3000) return null;
    final u = Uri.tryParse(raw);
    if (u == null ||
        u.scheme != 'https' ||
        u.host != 'checkout.stripe.com' ||
        u.port != 443 ||
        u.userInfo.isNotEmpty ||
        !RegExp(
          r'^/(?:c/)?pay/cs_test_[A-Za-z0-9]{10,256}$',
        ).hasMatch(u.path)) {
      return null;
    }
    return u;
  }

  Future<void> checkGateway({bool start = false}) async {
    if (!gatewayTest || pending == null || working) return;
    working = true;
    error = null;
    refresh();
    try {
      final result = await call(start ? 'gateway-start' : 'gateway-status', {
        'store_id': store.id,
        'operation': pending!['operation'],
      });
      await accept(result);
    } catch (e) {
      error = e.toString();
    }
    working = false;
    refresh();
  }

  Future<void> openHostedTest() async {
    if (!permitsQaNavigation(context)) return;
    final uri = _gatewayLink;
    if (!gatewayTest ||
        receipt?['gateway_state'] != 'open' ||
        uri == null ||
        deadline?.isBefore(DateTime.now()) == true) {
      return;
    }
    bool ok = false;
    try {
      ok = widget.openGateway != null
          ? await widget.openGateway!(uri)
          : await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok && mounted) {
      setState(() => error = 'Não foi possível abrir o checkout de teste.');
    }
  }

  void openTracking() {
    final code = receipt?['tracking_code'];
    if (!validTrackingCode(code)) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PublicTrackingPage(
          store: store,
          backend: widget.backend,
          accent: accent,
          initialCode: code as String,
          storage: widget.trackingStorage,
        ),
      ),
    );
  }

  Future<void> finish() async {
    if (receipt == null || working) return;
    try {
      // An active reservation remains recoverable via the cart's pending-order
      // link when the customer goes back to the storefront.
      if (!timedPending) {
        await widget.storage.clear(store.id);
      }
      if (mounted) {
        if (widget.onPublicExit != null) {
          widget.onPublicExit!();
        } else {
          Navigator.pop(context);
        }
      }
    } catch (_) {
      error =
          'Confirmação salva no servidor; não foi possível limpar a operação neste dispositivo.';
      refresh();
    }
  }

  Color get accent => widget.accent;
  Widget card(Widget child) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: _stroke),
    ),
    child: child,
  );
  Widget title(String s, [String? subtitle]) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        s,
        style: const TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w800,
          letterSpacing: -.7,
        ),
      ),
      if (subtitle != null) ...[
        const SizedBox(height: 6),
        Text(subtitle, style: const TextStyle(color: _muted, height: 1.45)),
      ],
      const SizedBox(height: 20),
    ],
  );
  Widget field(
    String key,
    String label, {
    bool required = true,
    TextInputType? keyboard,
    int? max,
    String? hint,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextFormField(
      controller: fields[key],
      keyboardType: keyboard,
      onChanged: key == 'cep' ? _changedCep : null,
      maxLength: max,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        counterText: '',
        filled: true,
        fillColor: _paper,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
      autofillHints: switch (key) {
        'name' => [AutofillHints.name],
        'phone' => [AutofillHints.telephoneNumber],
        'email' => [AutofillHints.email],
        'cep' => [AutofillHints.postalCode],
        'street' => [AutofillHints.streetAddressLevel1],
        'city' => [AutofillHints.addressCity],
        'state' => [AutofillHints.addressState],
        _ => null,
      },
      validator: (raw) {
        final v = (raw ?? '').trim();
        if (required && v.isEmpty) return 'Preencha este campo';
        if (key == 'name' && v.length < 2) return 'Informe seu nome';
        if (key == 'phone' &&
            !RegExp(
              r'^\d{10,13}$',
            ).hasMatch(v.replaceAll(RegExp(r'[^0-9]'), ''))) {
          return 'Informe um telefone válido';
        }
        if (key == 'email' &&
            v.isNotEmpty &&
            !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(v)) {
          return 'Confira o e-mail';
        }
        if (key == 'cep' && !RegExp(r'^\d{5}-?\d{3}$').hasMatch(v)) {
          return 'Informe um CEP válido';
        }
        if (key == 'state' && !RegExp(r'^[A-Za-z]{2}$').hasMatch(v)) {
          return 'Informe a UF';
        }
        return null;
      },
    ),
  );
  Widget pair(Widget a, Widget b) => LayoutBuilder(
    builder: (_, c) => c.maxWidth >= 430
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: a),
              const SizedBox(width: 12),
              Expanded(child: b),
            ],
          )
        : Column(children: [a, b]),
  );
  Widget postalPair(Widget a, Widget b, {int first = 5, int second = 4}) =>
      LayoutBuilder(
        builder: (_, constraints) => constraints.maxWidth >= 285
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: first, child: a),
                  const SizedBox(width: 10),
                  Expanded(flex: second, child: b),
                ],
              )
            : Column(children: [a, b]),
      );
  Widget action(
    String label,
    VoidCallback? fn, {
    IconData icon = Icons.arrow_forward_rounded,
  }) => SizedBox(
    width: double.infinity,
    height: 52,
    child: FilledButton.icon(
      onPressed: working ? null : fn,
      icon: working
          ? const SizedBox.square(
              dimension: 17,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(icon),
      label: Text(label),
    ),
  );
  Widget option(
    String key,
    String label,
    String subtitle,
    IconData icon,
    String selected,
    ValueChanged<String> change,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: InkWell(
      onTap: () => setState(() => change(key)),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: key == selected ? accent.withValues(alpha: .07) : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: key == selected ? accent : _stroke),
        ),
        child: Row(
          children: [
            Icon(icon, color: accent),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: const TextStyle(color: _muted, fontSize: 12),
                  ),
                ],
              ),
            ),
            Icon(
              key == selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              color: key == selected ? accent : _muted,
              size: 20,
            ),
          ],
        ),
      ),
    ),
  );
  Widget errorBox() => error == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 14),
          child: Text(
            error!,
            style: const TextStyle(
              color: Color(0xffaa3529),
              fontWeight: FontWeight.w600,
            ),
          ),
        );
  Widget customer() => card(
    Form(
      key: form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title(
            'Seus dados',
            'Só o necessário para a loja preparar seu pedido.',
          ),
          field('name', 'Nome completo', max: 160),
          pair(
            field(
              'phone',
              'WhatsApp / telefone',
              keyboard: TextInputType.phone,
              max: 25,
            ),
            field(
              'email',
              options?['collect_email'] == true
                  ? 'E-mail'
                  : 'E-mail (opcional)',
              required: options?['collect_email'] == true,
              keyboard: TextInputType.emailAddress,
              max: 180,
            ),
          ),
          errorBox(),
          action('Continuar para entrega', () {
            if (form.currentState?.validate() == true) setState(() => step = 1);
          }),
        ],
      ),
    ),
  );
  Widget delivery() => card(
    Form(
      key: form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title(
            'Entrega e pagamento',
            'Escolha como deseja receber sua compra.',
          ),
          if (options?['pickup_address'] != null)
            option(
              'pickup',
              'Retirar na loja',
              options!['pickup_address'].toString(),
              Icons.storefront_outlined,
              method,
              (v) {
                method = v;
                _lookupSequence++;
                lookingUpCep = false;
              },
            ),
          if (options?['delivery'] == true)
            option(
              'delivery',
              'Receber no endereço',
              'Entrega conforme a região do CEP',
              Icons.local_shipping_outlined,
              method,
              (v) {
                method = v;
                _lookupSequence++;
                lookingUpCep = false;
              },
            ),
          if (method == 'delivery') ...[
            if (postalEnabled) ...[
              postalPair(
                field('cep', 'CEP', keyboard: TextInputType.number, max: 9),
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: SizedBox(
                    width: double.infinity,
                    height: 56,
                    child: OutlinedButton.icon(
                      onPressed: lookingUpCep || working ? null : lookupCep,
                      icon: lookingUpCep
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.search),
                      label: Text(lookingUpCep ? 'Buscando…' : 'Buscar CEP'),
                    ),
                  ),
                ),
              ),
              if (cepMessage == null && !lookingUpCep && postalManual)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text(
                    'Se a consulta falhar, preencha o endereço. A loja revisará antes do pagamento.',
                    style: TextStyle(color: _muted, fontSize: 12),
                  ),
                ),
              if (lookingUpCep)
                const Padding(
                  padding: EdgeInsets.only(bottom: 14),
                  child: LinearProgressIndicator(minHeight: 2),
                ),
              if (cepMessage != null)
                line(
                  cepLocated && foundCep == _cepDigits
                      ? Icons.location_on_outlined
                      : Icons.info_outline,
                  cepLocated && foundCep == _cepDigits
                      ? 'Referência de CEP'
                      : 'Consulta de endereço',
                  cepMessage!,
                ),
              postalPair(
                field('city', 'Cidade', max: 100),
                field('state', 'UF', max: 2),
                first: 3,
                second: 1,
              ),
            ] else
              pair(
                field('cep', 'CEP', keyboard: TextInputType.number, max: 9),
                field('state', 'UF', max: 2),
              ),
            field('street', 'Rua / avenida', max: 140),
            if (postalEnabled)
              postalPair(
                field('number', 'Número', max: 20),
                field('district', 'Bairro', max: 100),
                first: 2,
                second: 3,
              )
            else
              pair(
                field('number', 'Número', max: 20),
                field('district', 'Bairro', max: 100),
              ),
            if (postalEnabled)
              field(
                'complement',
                'Complemento (opcional)',
                required: false,
                max: 100,
              )
            else
              pair(
                field('city', 'Cidade', max: 100),
                field(
                  'complement',
                  'Complemento (opcional)',
                  required: false,
                  max: 100,
                ),
              ),
          ],
          const SizedBox(height: 12),
          const Text(
            'Como prefere pagar?',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
          ),
          const SizedBox(height: 12),
          if ((options?['payments'] as List? ?? []).contains('pix'))
            option(
              'pix',
              'Pix',
              'Diretamente com a loja',
              Icons.pix_outlined,
              payment,
              (v) => payment = v,
            ),
          if ((options?['payments'] as List? ?? []).contains('cartao'))
            option(
              'cartao',
              'Cartão',
              'Diretamente com a loja',
              Icons.credit_card_outlined,
              payment,
              (v) => payment = v,
            ),
          if (options?['gateway_test_available'] == true &&
              (options?['payments'] as List? ?? []).contains(
                'cartao_online_teste',
              ))
            option(
              'cartao_online_teste',
              'Cartão online • TESTE',
              'Checkout hospedado. Não use cartão real.',
              Icons.shield_outlined,
              payment,
              (v) => payment = v,
            ),
          const SizedBox(height: 8),
          field('coupon', 'Cupom (opcional)', required: false, max: 64),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: consent,
            onChanged: (v) => setState(() => consent = v == true),
            title: const Text(
              'Autorizo o uso dos meus dados para este pedido.',
              style: TextStyle(fontSize: 13),
            ),
            controlAffinity: ListTileControlAffinity.leading,
            subtitle: const Text(
              'Sem cadastro em campanhas de marketing.',
              style: TextStyle(fontSize: 11),
            ),
          ),
          errorBox(),
          action('Revisar pedido', consent && !lookingUpCep ? review : null),
          TextButton(
            onPressed: working ? null : () => setState(() => step = 0),
            child: const Text('Voltar aos dados'),
          ),
        ],
      ),
    ),
  );
  Widget reviewCard() => card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title(
          'Tudo certo?',
          'Confirme os dados e o valor antes de enviar o pedido à loja.',
        ),
        line(Icons.person_outline, value('name'), value('phone')),
        line(
          method == 'pickup'
              ? Icons.storefront_outlined
              : Icons.local_shipping_outlined,
          method == 'pickup' ? 'Retirada na loja' : 'Entrega',
          method == 'pickup'
              ? (quote?['pickup_address'] ?? '').toString()
              : '${value('street')}, ${value('number')} • ${value('city')} - ${value('state')}',
        ),
        if (quote?['address_status'] == 'manual_review')
          line(
            Icons.fact_check_outlined,
            'Endereço em revisão',
            'A loja precisa confirmar o endereço. Não efetue pagamento antes da confirmação.',
          )
        else if (quote?['address_status'] == 'cep_matched')
          line(
            Icons.location_on_outlined,
            'CEP confere com o endereço',
            'Número e complemento informados por você.',
          ),
        line(
          Icons.payment,
          payment == 'pix'
              ? 'Pix'
              : payment == 'cartao_online_teste'
              ? 'Cartão online • TESTE'
              : 'Cartão',
          payment == 'cartao_online_teste'
              ? 'Somente sandbox hospedado. Nenhum cartão real ou cobrança.'
              : 'Pagamento diretamente com a loja. Nenhuma cobrança online.',
        ),
        if (value('coupon').isNotEmpty)
          line(
            Icons.local_offer_outlined,
            value('coupon'),
            'Desconto validado na revisão',
          ),
        const Divider(),
        const SizedBox(height: 8),
        Text(
          payment == 'cartao_online_teste'
              ? 'Reserva de teste por ${quote?['reservation_minutes']} minutos. A confirmação vem do provedor, nunca do retorno do navegador.'
              : quote?['address_status'] == 'manual_review'
              ? 'A loja tem até ${quote?['reservation_minutes']} minutos para revisar o endereço e confirmar a reserva. Se o prazo terminar, o estoque pode ser liberado.'
              : quote?['reservation_minutes'] is int
              ? 'Ao enviar, o estoque fica reservado por ${quote!['reservation_minutes']} minutos. Combine o pagamento dentro desse prazo; após o vencimento a reserva pode ser liberada.'
              : 'Ao enviar, o estoque será reservado e o pedido ficará aguardando pagamento.',
          style: TextStyle(color: _muted, fontSize: 13, height: 1.45),
        ),
        errorBox(),
        action('Confirmar pedido • $money', submit, icon: Icons.lock_outline),
        Center(
          child: TextButton(
            onPressed: working
                ? null
                : () => setState(() {
                    quote = null;
                    step = 1;
                  }),
            child: const Text('Alterar dados e entrega'),
          ),
        ),
      ],
    ),
  );
  Widget line(IconData icon, String label, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 17),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: accent),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(text, style: const TextStyle(color: _muted, fontSize: 13)),
            ],
          ),
        ),
      ],
    ),
  );
  Widget summary() => card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title(
          'Sua compra',
          snapshot.values.fold(0, (a, b) => a + b) == 1
              ? '1 item selecionado'
              : '${snapshot.values.fold(0, (a, b) => a + b)} itens selecionados',
        ),
        for (final e in snapshot.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Row(
              children: [
                Container(
                  width: 50,
                  height: 50,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: _paper,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: widget.shop.find(e.key)?.images.firstOrNull != null
                      ? Image.network(
                          widget.shop.find(e.key)!.images.first,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) =>
                              const Icon(Icons.inventory_2_outlined),
                        )
                      : const Icon(Icons.inventory_2_outlined),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Text(
                    '${e.value} × ${widget.shop.find(e.key)?.name ?? 'Produto'}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  moneyStore(
                    (widget.shop.find(e.key)?.price ?? 0) * e.value,
                    'BRL',
                  ),
                ),
              ],
            ),
          ),
        const Divider(),
        totalLine(
          'Subtotal',
          moneyStore(
            quote?['subtotal_cents'] as int? ?? widget.shop.subtotal,
            'BRL',
          ),
        ),
        totalLine(
          'Frete',
          quote == null
              ? 'A calcular'
              : moneyStore(quote!['shipping_cents'] as int, 'BRL'),
        ),
        if (quote != null)
          totalLine(
            'Desconto',
            '− ${moneyStore(quote!['discount_cents'] as int, 'BRL')}',
          ),
        const Divider(),
        totalLine(
          quote == null ? 'Subtotal estimado' : 'Total',
          money,
          large: true,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Icon(Icons.verified_user_outlined, color: accent, size: 19),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Valores e estoque conferidos pelo servidor.',
                style: TextStyle(fontSize: 12, color: _muted),
              ),
            ),
          ],
        ),
      ],
    ),
  );
  Widget totalLine(String label, String amount, {bool large = false}) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontWeight: large ? FontWeight.w800 : FontWeight.w500,
                ),
              ),
            ),
            Text(
              amount,
              style: TextStyle(
                fontWeight: large ? FontWeight.w800 : FontWeight.w600,
                fontSize: large ? 24 : 14,
                color: large ? accent : _ink,
              ),
            ),
          ],
        ),
      );
  Widget statusCard() => card(
    Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          receipt != null
              ? (receipt?['stage'] == 'cancelled'
                    ? Icons.cancel_outlined
                    : Icons.check_circle_outline)
              : pending != null
              ? Icons.sync_problem
              : Icons.storefront_outlined,
          color: accent,
          size: 54,
        ),
        const SizedBox(height: 14),
        Text(
          receipt != null
              ? (receipt?['stage'] == 'cancelled'
                    ? (receipt?['reservation_release_reason'] == 'expired'
                          ? 'Reserva expirada'
                          : 'Pedido cancelado')
                    : 'Pedido recebido!')
              : pending != null
              ? 'Conferindo seu pedido'
              : working
              ? 'Carregando checkout'
              : 'Checkout indisponível',
          style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w800),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        if (receipt != null) ...[
          Text(switch (receipt?['stage']) {
            'awaiting_payment' =>
              receipt?['address_status'] == 'manual_review'
                  ? 'Endereço aguardando revisão da loja. Não efetue pagamento antes da confirmação.'
                  : gatewayTest
                  ? 'Pedido de teste reservado. Aguarde a confirmação do provedor.'
                  : 'Aguardando pagamento diretamente com a loja. Nenhum valor foi cobrado online.',
            'paid_manual' => 'Pagamento confirmado pela loja.',
            'paid_gateway_test' =>
              'Pagamento de teste confirmado pelo provedor. Nenhum valor real foi cobrado.',
            'preparing' => 'A loja está preparando seu pedido.',
            'ready' => 'Seu pedido está pronto.',
            'in_transit' => 'Seu pedido está em entrega.',
            'delivered' => 'Pedido entregue.',
            'cancelled' =>
              receipt?['reservation_release_reason'] == 'expired'
                  ? 'O prazo terminou. O estoque foi liberado e nenhum pagamento foi confirmado. Se você já pagou, fale com a loja.'
                  : 'Este pedido foi cancelado pela loja.',
            _ => 'Consulte a loja para detalhes.',
          }, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          SelectableText(
            'Pedido ${receipt!['order_id']}',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: _muted),
          ),
          const SizedBox(height: 8),
          Text(
            moneyStore(receipt!['total_cents'] as int, 'BRL'),
            style: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w800,
              color: accent,
            ),
          ),
          if (gatewayTest) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xfffff4d9),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text(
                'AMBIENTE DE TESTE • Não use cartão real.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: Color(0xff8a5411),
                ),
              ),
            ),
            if (receipt?['stage'] == 'awaiting_payment') ...[
              const SizedBox(height: 10),
              if (_gatewayLink != null)
                action(
                  'Abrir pagamento de teste',
                  openHostedTest,
                  icon: Icons.open_in_new,
                )
              else
                action(
                  'Preparar sessão de teste',
                  () => checkGateway(start: true),
                  icon: Icons.credit_card_outlined,
                ),
              if (receipt?['gateway_state'] == 'review')
                const Text(
                  'Confirmação do provedor em revisão. Nenhuma cobrança ou liberação será presumida.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: _muted, fontSize: 12),
                ),
            ],
          ],
          if (timedPending) ...[
            const SizedBox(height: 18),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: _paper,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                children: [
                  const Text(
                    'Prazo da reserva',
                    style: TextStyle(color: _muted, fontSize: 12),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    holdTime,
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: accent,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    gatewayTest
                        ? 'O provedor confirma o pagamento ou o vencimento. A reserva não é liberada apenas pelo relógio.'
                        : 'Confirme o pagamento diretamente com a loja antes do prazo. Atualize para consultar o status real.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: _muted, fontSize: 12),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: working
                  ? null
                  : () => gatewayTest ? checkGateway() : recover(),
              icon: const Icon(Icons.refresh),
              label: const Text('Atualizar confirmação'),
            ),
          ],
          if (validTrackingCode(receipt?['tracking_code'])) ...[
            const SizedBox(height: 10),
            action(
              'Acompanhar pedido',
              openTracking,
              icon: Icons.receipt_long_outlined,
            ),
          ],
          errorBox(),
          const SizedBox(height: 12),
          action('Voltar à vitrine', finish),
        ] else if (pending != null) ...[
          const Text(
            'Não envie um novo pedido até conferirmos a confirmação anterior.',
            textAlign: TextAlign.center,
          ),
          errorBox(),
          action('Consultar confirmação', () => recover(), icon: Icons.refresh),
          if (unknown)
            TextButton(
              onPressed: working ? null : () => recover(retire: true),
              child: const Text('Encerrar tentativa não confirmada'),
            ),
        ] else if (working) ...[
          const SizedBox(height: 18),
          const CircularProgressIndicator(),
        ] else ...[
          errorBox(),
          if (snapshot.isNotEmpty && !storageBlocked)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text(
                'A sacola não é transferida automaticamente para a loja original.',
                textAlign: TextAlign.center,
                style: TextStyle(color: _muted, fontSize: 12),
              ),
            ),
          if (!storageBlocked && snapshot.isNotEmpty)
            action(
              'Abrir loja original',
              widget.legacy,
              icon: Icons.open_in_new,
            ),
          TextButton(
            onPressed: () => _init(),
            child: const Text('Tentar novamente'),
          ),
        ],
      ],
    ),
  );
  Widget steps() => Row(
    children: [
      for (var i = 0; i < 3; i++)
        Expanded(
          child: Column(
            children: [
              Container(
                height: 4,
                margin: const EdgeInsets.only(right: 4),
                decoration: BoxDecoration(
                  color: i <= step ? accent : _stroke,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                ['1. Dados', '2. Entrega', '3. Revisão'][i],
                style: TextStyle(
                  color: i <= step ? accent : _muted,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
    ],
  );
  @override
  Widget build(BuildContext context) {
    final active =
        options != null &&
        pending == null &&
        receipt == null &&
        !storageBlocked &&
        snapshot.isNotEmpty;
    final content = active
        ? switch (step) {
            0 => customer(),
            1 => delivery(),
            _ => reviewCard(),
          }
        : statusCard();
    return Theme(
      data: Theme.of(context).copyWith(
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
        colorScheme: ColorScheme.fromSeed(
          seedColor: accent,
          brightness: Brightness.light,
        ),
      ),
      child: Scaffold(
        backgroundColor: _paper,
        appBar: AppBar(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          leading: widget.onPublicExit == null
              ? null
              : IconButton(
                  tooltip: 'Voltar à vitrine',
                  onPressed: working ? null : widget.onPublicExit,
                  icon: const Icon(Icons.arrow_back),
                ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                store.name,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const Text(
                'Compra segura',
                style: TextStyle(fontSize: 11, color: _muted),
              ),
            ],
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 18),
              child: Icon(Icons.lock_outline, color: accent, size: 21),
            ),
          ],
        ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (_, constraints) {
              final wide = constraints.maxWidth >= 800;
              return SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: wide ? 32 : 16,
                  vertical: 24,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1120),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (active) ...[
                          Text(
                            'Finalizar compra',
                            style: TextStyle(
                              fontSize: wide ? 36 : 29,
                              fontWeight: FontWeight.w900,
                              letterSpacing: -1.3,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Sem criar conta, sem complicação.',
                            style: TextStyle(color: _muted),
                          ),
                          const SizedBox(height: 20),
                          steps(),
                          const SizedBox(height: 20),
                        ],
                        if (active && wide)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(flex: 6, child: content),
                              const SizedBox(width: 22),
                              Expanded(flex: 4, child: summary()),
                            ],
                          )
                        else if (active) ...[
                          content,
                          const SizedBox(height: 15),
                          summary(),
                        ] else
                          Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 540),
                              child: content,
                            ),
                          ),
                        const SizedBox(height: 25),
                        const Center(
                          child: Text(
                            'Compra protegida • Dados usados apenas para o pedido',
                            style: TextStyle(color: _muted, fontSize: 11),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
