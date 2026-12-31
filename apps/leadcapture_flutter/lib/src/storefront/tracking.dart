import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'api.dart';

const _paper = Color(0xfff7f6f2);
const _ink = Color(0xff202720);
const _muted = Color(0xff656b63);
const _stroke = Color(0xffe5e6e0);

bool validTrackingCode(dynamic value) =>
    value is String && RegExp(r'^[a-f0-9]{64}$').hasMatch(value);
bool _validOrder(dynamic value) =>
    value is String && RegExp(r'^[a-zA-Z0-9_-]{1,64}$').hasMatch(value);
String _text(dynamic value) => value is String ? value : '';

class TrackedOrder {
  TrackedOrder({
    required this.orderId,
    required this.code,
    required this.expiresAt,
  });
  final String orderId, code;
  final DateTime expiresAt;
  Map<String, dynamic> get json => {
    'order_id': orderId,
    'code': code,
    'expires_at': expiresAt.toUtc().toIso8601String(),
  };
  static TrackedOrder? from(Map<String, dynamic> data) {
    final id = data['order_id'], code = data['code'];
    final expiry = DateTime.tryParse(_text(data['expires_at']));
    if (!_validOrder(id) ||
        !validTrackingCode(code) ||
        expiry == null ||
        expiry.isBefore(DateTime.now())) {
      return null;
    }
    return TrackedOrder(orderId: id, code: code, expiresAt: expiry);
  }
}

abstract interface class TrackingStorage {
  Future<List<TrackedOrder>> read(String storeId);
  Future<void> add(String storeId, TrackedOrder order);
  Future<void> remove(String storeId, String orderId);
}

class SecureTrackingStorage implements TrackingStorage {
  const SecureTrackingStorage();
  static const _secure = FlutterSecureStorage();
  String _key(String storeId) =>
      'lc.public.tracking.v1.${Uri.encodeComponent(storeId)}';
  @override
  Future<List<TrackedOrder>> read(String storeId) async {
    final raw = await _secure.read(key: _key(storeId));
    if (raw == null) return [];
    final list = jsonDecode(raw);
    if (list is! List) throw const FormatException('Histórico local inválido.');
    return list
        .whereType<Map>()
        .map((x) => TrackedOrder.from(Map<String, dynamic>.from(x)))
        .whereType<TrackedOrder>()
        .take(20)
        .toList();
  }

  @override
  Future<void> add(String storeId, TrackedOrder order) async {
    final saved = await read(storeId);
    await _secure.write(
      key: _key(storeId),
      value: jsonEncode([
        order.json,
        for (final item
            in saved.where((x) => x.orderId != order.orderId).take(19))
          item.json,
      ]),
    );
  }

  @override
  Future<void> remove(String storeId, String orderId) async {
    final saved = await read(storeId);
    await _secure.write(
      key: _key(storeId),
      value: jsonEncode(
        saved.where((x) => x.orderId != orderId).map((x) => x.json).toList(),
      ),
    );
  }
}

const _stages = {
  'awaiting_payment': 'Pedido recebido',
  'paid_manual': 'Pagamento confirmado',
  'paid_gateway_test': 'Pagamento de teste confirmado',
  'preparing': 'Em preparação',
  'ready': 'Pronto para retirada ou envio',
  'in_transit': 'Em rota de entrega',
  'delivered': 'Entregue',
  'cancelled': 'Pedido cancelado',
  'expired': 'Reserva expirada',
};

class TrackingReceipt {
  TrackingReceipt(Map<String, dynamic> j, String storeId)
    : id = _text(j['order_id']),
      stage = _text(j['stage']),
      total = j['total_cents'] is int ? j['total_cents'] as int : -1,
      shipping = j['shipping_cents'] is int ? j['shipping_cents'] as int : -1,
      count = j['item_count'] is int ? j['item_count'] as int : -1,
      method = _text(j['fulfillment']),
      addressStatus = _text(j['address_status']),
      testPayment = j['payment_timing'] == 'gateway_test',
      expiresAt = DateTime.tryParse(_text(j['tracking_expires_at'])),
      createdAt = DateTime.tryParse(_text(j['created_at'])),
      reservation = DateTime.tryParse(_text(j['reservation_expires_at'])),
      reservationState = _text(j['reservation_state']),
      releaseReason = _text(j['reservation_release_reason']),
      events = _events(j['milestones']) {
    if (j['store_id'] != storeId ||
        !_validOrder(id) ||
        !_stages.containsKey(stage) ||
        total < 1 ||
        total > 9999999999 ||
        shipping < 0 ||
        shipping > total ||
        count < 1 ||
        count > 240 ||
        !['pickup', 'delivery'].contains(method) ||
        expiresAt == null ||
        createdAt == null) {
      throw const FormatException('Não foi possível confirmar este pedido.');
    }
  }
  final String id,
      stage,
      method,
      reservationState,
      releaseReason,
      addressStatus;
  final int total, shipping, count;
  final bool testPayment;
  final DateTime? expiresAt, createdAt, reservation;
  final List<({String stage, DateTime at})> events;
  static List<({String stage, DateTime at})> _events(dynamic value) {
    if (value is! List || value.length > 30) {
      throw const FormatException('Histórico não confirmado.');
    }
    return value.map((e) {
      if (e is! Map || !_stages.containsKey(e['stage'])) {
        throw const FormatException('Evento não confirmado.');
      }
      final date = DateTime.tryParse(_text(e['at']));
      if (date == null) throw const FormatException('Data não confirmada.');
      return (stage: e['stage'] as String, at: date);
    }).toList();
  }

  String get status =>
      stage == 'awaiting_payment' && addressStatus == 'manual_review'
      ? 'Endereço em revisão'
      : stage == 'cancelled' && releaseReason == 'expired'
      ? _stages['expired']!
      : stageLabel(stage);

  String stageLabel(String key) => method == 'pickup'
      ? switch (key) {
          'ready' => 'Pronto para retirada',
          'delivered' => 'Retirado',
          'in_transit' => 'Retirada em revisão',
          _ => _stages[key]!,
        }
      : key == 'ready'
      ? 'Pronto para envio'
      : _stages[key]!;
}

class PublicTrackingPage extends StatefulWidget {
  const PublicTrackingPage({
    super.key,
    required this.store,
    required this.backend,
    required this.accent,
    this.initialCode,
    this.storage = const SecureTrackingStorage(),
    this.onPublicExit,
  });
  final PublicStore store;
  final CheckoutBackend backend;
  final Color accent;
  final String? initialCode;
  final TrackingStorage storage;
  final VoidCallback? onPublicExit;
  @override
  State<PublicTrackingPage> createState() => _PublicTrackingPageState();
}

class _PublicTrackingPageState extends State<PublicTrackingPage> {
  final _field = TextEditingController();
  List<TrackedOrder> _history = [];
  TrackingReceipt? _receipt;
  String? _activeCode, _error, _notice;
  DateTime? _checkedAt;
  bool _loading = false;
  int _requestVersion = 0;

  @override
  void initState() {
    super.initState();
    _loadHistory();
    final initial = widget.initialCode;
    if (initial != null && validTrackingCode(initial)) {
      _field.text = initial;
      _lookup(initial);
    }
  }

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    try {
      final history = await widget.storage.read(widget.store.id);
      if (mounted) setState(() => _history = history);
    } catch (_) {
      if (mounted) {
        setState(
          () => _notice =
              'Histórico local indisponível. Você ainda pode consultar por código.',
        );
      }
    }
  }

  Future<void> _lookup(String input) async {
    final code = input.trim().toLowerCase();
    if (!validTrackingCode(code)) {
      setState(() => _error = 'Cole o código seguro de 64 caracteres.');
      return;
    }
    final version = ++_requestVersion;
    if (_field.text != code) _field.text = code;
    setState(() {
      if (_activeCode != code) {
        _receipt = null;
        _checkedAt = null;
      }
      _activeCode = code;
      _loading = true;
      _error = null;
      _notice = null;
    });
    try {
      final raw = await widget.backend.checkout(widget.store.slug, 'track', {
        'store_id': widget.store.id,
        'code': code,
      });
      final receipt = TrackingReceipt(raw, widget.store.id);
      if (!mounted || version != _requestVersion) return;
      setState(() {
        _receipt = receipt;
        _checkedAt = DateTime.now();
      });
    } catch (e) {
      if (mounted && version == _requestVersion) {
        setState(
          () => _error = _receipt == null
              ? 'Não foi possível consultar o pedido. Confira o código ou tente novamente.'
              : 'Não foi possível atualizar. O estado abaixo é a última confirmação disponível.',
        );
      }
    } finally {
      if (mounted && version == _requestVersion) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _save() async {
    final receipt = _receipt, code = _activeCode;
    if (receipt == null || code == null) return;
    try {
      await widget.storage.add(
        widget.store.id,
        TrackedOrder(
          orderId: receipt.id,
          code: code,
          expiresAt: receipt.expiresAt!,
        ),
      );
      await _loadHistory();
      if (mounted) setState(() => _notice = 'Pedido salvo neste aparelho.');
    } catch (_) {
      if (mounted) {
        setState(
          () => _notice =
              'Não foi possível salvar. Copie o código seguro para consultar depois.',
        );
      }
    }
  }

  Future<void> _remove(TrackedOrder order) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Remover deste aparelho?'),
        content: const Text(
          'Guarde o código seguro se quiser consultar o pedido depois. O pedido na loja não será cancelado.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Remover'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    try {
      await widget.storage.remove(widget.store.id, order.orderId);
      await _loadHistory();
    } catch (_) {
      if (mounted) {
        setState(() => _notice = 'Não foi possível remover o registro local.');
      }
    }
  }

  Future<void> _copy({bool link = false}) async {
    final code = _activeCode;
    if (code == null) return;
    String value = code;
    if (link &&
        kIsWeb &&
        (Uri.base.scheme == 'https' ||
            (Uri.base.scheme == 'http' &&
                ['localhost', '127.0.0.1'].contains(Uri.base.host)))) {
      // The fragment is not sent in HTTP requests to the storefront or API.
      value = Uri(
        scheme: Uri.base.scheme,
        host: Uri.base.host,
        port: Uri.base.hasPort ? Uri.base.port : null,
        path: '/vitrine/${widget.store.slug}/pedido',
        fragment: code,
      ).toString();
    }
    try {
      await Clipboard.setData(ClipboardData(text: value));
      if (mounted) {
        setState(
          () => _notice = link
              ? 'Link seguro copiado.'
              : 'Código seguro copiado.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _notice = 'Não foi possível copiar neste aparelho.');
      }
    }
  }

  String _date(DateTime value) {
    final d = value.toLocal();
    String n(int v) => v.toString().padLeft(2, '0');
    return '${n(d.day)}/${n(d.month)}/${d.year} · ${n(d.hour)}:${n(d.minute)}';
  }

  Widget _card(Widget child) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: _stroke),
    ),
    child: child,
  );
  TextStyle get _title =>
      const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: _ink);
  Widget _lookupCard() => _card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Meus pedidos', style: _title),
        const SizedBox(height: 7),
        const Text(
          'Consulte com o código seguro, sem criar conta. Seus dados de compra não ficam públicos.',
          style: TextStyle(color: _muted, fontSize: 13, height: 1.35),
        ),
        const SizedBox(height: 15),
        TextField(
          controller: _field,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            labelText: 'Código seguro do pedido',
            prefixIcon: Icon(Icons.key_outlined),
          ),
          onSubmitted: _lookup,
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _loading ? null : () => _lookup(_field.text),
          icon: const Icon(Icons.search),
          label: const Text('Consultar pedido'),
        ),
        const SizedBox(height: 18),
        const Text(
          'Neste aparelho',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        if (_history.isEmpty)
          const Text(
            'Nenhum pedido salvo ainda.',
            style: TextStyle(color: _muted, fontSize: 13),
          ),
        for (final item in _history)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 6),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              tileColor: item.code == _activeCode
                  ? widget.accent.withValues(alpha: .07)
                  : _paper,
              leading: Icon(Icons.receipt_long_outlined, color: widget.accent),
              title: Text(
                'Pedido ${item.orderId.length > 12 ? item.orderId.substring(0, 12) : item.orderId}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
              subtitle: Text(
                'Consulta até ${_date(item.expiresAt).split(' · ').first}',
                style: const TextStyle(fontSize: 11, color: _muted),
              ),
              onTap: () => _lookup(item.code),
              trailing: IconButton(
                tooltip: 'Remover deste aparelho',
                onPressed: () => _remove(item),
                icon: const Icon(Icons.delete_outline, size: 19),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _statusCard(TrackingReceipt r) {
    final code = _activeCode;
    final saved = _history.any((x) => x.code == code);
    final ended = ['cancelled', 'delivered'].contains(r.stage);
    final deadline = r.reservation;
    return _card(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Icon(
              r.stage == 'cancelled'
                  ? Icons.cancel_outlined
                  : r.stage == 'delivered'
                  ? Icons.check_circle_outline
                  : Icons.local_shipping_outlined,
              color: widget.accent,
              size: 48,
            ),
          ),
          const SizedBox(height: 10),
          Text(r.status, style: _title, textAlign: TextAlign.center),
          const SizedBox(height: 7),
          if (_checkedAt != null)
            Text(
              'Atualizado: ${_date(_checkedAt!)}',
              textAlign: TextAlign.center,
              style: const TextStyle(color: _muted, fontSize: 10),
            ),
          SelectableText(
            'Pedido ${r.id}',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: _muted),
          ),
          if (r.stage == 'awaiting_payment' &&
              r.addressStatus == 'manual_review')
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'Aguarde a confirmação da loja antes de efetuar pagamento.',
                textAlign: TextAlign.center,
                style: TextStyle(color: _muted),
              ),
            ),
          if (r.testPayment)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'AMBIENTE DE TESTE • sem cobrança real',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.orange,
                  fontWeight: FontWeight.w700,
                  fontSize: 12,
                ),
              ),
            ),
          const SizedBox(height: 16),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 8,
            children: [
              Text(
                '${r.count} ${r.count == 1 ? 'item' : 'itens'} · ${r.method == 'pickup' ? 'Retirada' : 'Entrega'}',
                style: const TextStyle(
                  color: _muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                moneyStore(r.total, 'BRL'),
                style: TextStyle(
                  fontSize: 23,
                  color: widget.accent,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          if (deadline != null && r.reservationState == 'held' && !ended)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                'Reserva até ${_date(deadline)}',
                style: const TextStyle(color: _muted, fontSize: 13),
              ),
            ),
          const Divider(height: 28),
          const Text(
            'Jornada do pedido',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          if (r.events.isEmpty)
            const Text(
              'Nenhum evento registrado ainda.',
              style: TextStyle(color: _muted, fontSize: 13),
            ),
          for (final e in r.events)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(
                children: [
                  Icon(
                    Icons.check_circle_outline,
                    color: widget.accent,
                    size: 21,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          r.stageLabel(e.stage),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          _date(e.at),
                          style: const TextStyle(color: _muted, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (r.stage == 'cancelled' && r.releaseReason == 'expired')
            const Padding(
              padding: EdgeInsets.only(top: 9),
              child: Text(
                'Prazo encerrado e pedido cancelado. Se você já pagou, fale com a loja.',
                style: TextStyle(color: _muted, fontSize: 13),
              ),
            ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: _loading || code == null ? null : () => _lookup(code),
            icon: const Icon(Icons.refresh),
            label: const Text('Atualizar andamento'),
          ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            children: [
              if (!saved)
                TextButton.icon(
                  onPressed: _save,
                  icon: const Icon(Icons.bookmark_add_outlined),
                  label: const Text('Salvar neste aparelho'),
                ),
              TextButton.icon(
                onPressed: () => _copy(),
                icon: const Icon(Icons.copy_outlined),
                label: const Text('Copiar código'),
              ),
              if (kIsWeb)
                TextButton.icon(
                  onPressed: () => _copy(link: true),
                  icon: const Icon(Icons.link),
                  label: const Text('Copiar link'),
                ),
            ],
          ),
          Text(
            'Consulta disponível até ${_date(r.expiresAt!)}. Compartilhe o código somente com quem deve acompanhar.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: _muted, fontSize: 11),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: Theme.of(context).copyWith(
      colorScheme: ColorScheme.fromSeed(
        seedColor: widget.accent,
        primary: widget.accent,
      ),
    ),
    child: Scaffold(
      backgroundColor: _paper,
      appBar: AppBar(
        leading: widget.onPublicExit == null
            ? null
            : IconButton(
                tooltip: 'Voltar à vitrine',
                onPressed: widget.onPublicExit,
                icon: const Icon(Icons.arrow_back),
              ),
        title: Text(widget.store.name),
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= 820;
            final status = _receipt != null
                ? _statusCard(_receipt!)
                : _card(
                    const Column(
                      children: [
                        Icon(
                          Icons.local_shipping_outlined,
                          size: 48,
                          color: _muted,
                        ),
                        SizedBox(height: 12),
                        Text(
                          'Acompanhe sua compra',
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        SizedBox(height: 7),
                        Text(
                          'O andamento aparece aqui assim que o código for confirmado.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: _muted),
                        ),
                      ],
                    ),
                  );
            return SingleChildScrollView(
              padding: EdgeInsets.all(wide ? 24 : 12),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1140),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_loading) const LinearProgressIndicator(),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Text(
                            _error!,
                            style: const TextStyle(
                              color: Colors.red,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      if (_notice != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Text(
                            _notice!,
                            style: TextStyle(
                              color: widget.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      if (wide)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 4, child: _lookupCard()),
                            const SizedBox(width: 18),
                            Expanded(flex: 6, child: status),
                          ],
                        )
                      else ...[
                        if (_receipt != null) ...[
                          status,
                          const SizedBox(height: 12),
                          _lookupCard(),
                        ] else ...[
                          _lookupCard(),
                          const SizedBox(height: 12),
                          status,
                        ],
                      ],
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

/// Public direct entry: `/vitrine/<slug>/pedido`. No account login required.
class PublicTrackingEntry extends StatefulWidget {
  const PublicTrackingEntry({
    super.key,
    required this.slug,
    required this.backend,
    this.initialCode,
    this.storage = const SecureTrackingStorage(),
    this.onPublicExit,
  });
  final String slug;
  final StorefrontBackend backend;
  final String? initialCode;
  final TrackingStorage storage;
  final ValueChanged<String>? onPublicExit;
  @override
  State<PublicTrackingEntry> createState() => _PublicTrackingEntryState();
}

class _PublicTrackingEntryState extends State<PublicTrackingEntry> {
  late Future<StoreCatalog> _future;
  @override
  void initState() {
    super.initState();
    _future = widget.backend.catalog(widget.slug);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<StoreCatalog>(
    future: _future,
    builder: (context, snap) {
      final data = snap.data, backend = widget.backend;
      if (data != null && backend is CheckoutBackend) {
        final rgb = int.tryParse(
          data.store.primary.replaceFirst('#', ''),
          radix: 16,
        );
        final color = rgb == null
            ? const Color(0xff315443)
            : Color(0xff000000 | rgb);
        return PublicTrackingPage(
          store: data.store,
          backend: backend as CheckoutBackend,
          accent: color,
          initialCode: widget.initialCode,
          storage: widget.storage,
          onPublicExit: widget.onPublicExit == null
              ? null
              : () => widget.onPublicExit!(data.store.slug),
        );
      }
      return Scaffold(
        backgroundColor: _paper,
        appBar: AppBar(
          title: const Text('Acompanhar pedido'),
          leading: widget.onPublicExit == null
              ? null
              : IconButton(
                  tooltip: 'Voltar à vitrine',
                  onPressed: () => widget.onPublicExit!(widget.slug),
                  icon: const Icon(Icons.arrow_back),
                ),
        ),
        body: Center(
          child: snap.hasError || data != null
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.receipt_long_outlined,
                      size: 40,
                      color: _muted,
                    ),
                    const SizedBox(height: 12),
                    const Text('Acompanhamento indisponível.'),
                    TextButton(
                      onPressed: () => setState(
                        () => _future = widget.backend.catalog(widget.slug),
                      ),
                      child: const Text('Tentar novamente'),
                    ),
                  ],
                )
              : const CircularProgressIndicator(),
        ),
      );
    },
  );
}
