import 'dart:async';
import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../workspace/api.dart';
import 'operations.dart';

const _paper = Color(0xfff4f7f5),
    _forest = Color(0xff174b39),
    _pale = Color(0xffe1f2e8);
String _money(dynamic x) {
  final n = int.tryParse(str(x));
  if (n == null) return '—';
  return 'R\$ ${n ~/ 100},${(n % 100).toString().padLeft(2, '0')}';
}

const _stage = {
  'awaiting_payment': 'Aguardando pagamento',
  'paid_manual': 'Recebimento registrado',
  'paid_gateway_test': 'Pagamento de teste confirmado',
  'preparing': 'Em separação',
  'ready': 'Pronto para envio',
  'in_transit': 'Em rota',
  'delivered': 'Entregue',
  'cancelled': 'Cancelado',
  'retired': 'Tentativa encerrada',
};
String _methodStage(String stage, dynamic method) => method == 'pickup'
    ? switch (stage) {
        'ready' => 'Pronto para retirada',
        'delivered' => 'Retirado',
        'in_transit' => 'Retirada em revisão',
        _ => _stage[stage] ?? stage,
      }
    : _stage[stage] ?? stage;
const _actions = {
  'record_payment': 'Registrar recebimento externo',
  'confirm_address': 'Confirmar endereço revisado',
  'prepare': 'Iniciar separação',
  'ready': 'Concluir separação',
  'dispatch': 'Registrar saída para entrega',
  'deliver': 'Confirmar entrega',
  'confirm_pickup': 'Confirmar retirada',
  'cancel': 'Cancelar pedido não pago',
};

class OrderOperationsPage extends StatefulWidget {
  const OrderOperationsPage({
    super.key,
    required this.session,
    required this.brand,
    required this.brandName,
    required this.backend,
    this.orderId,
    this.marker = const SecureOrderOperationMarker(),
  });
  final Session session;
  final String brand, brandName;
  final OrderOpsBackend backend;
  final String? orderId;
  final OrderOperationMarker marker;
  @override
  State<OrderOperationsPage> createState() => _OrderOperationsPageState();
}

class _OrderOperationsPageState extends State<OrderOperationsPage> {
  late final OrderOpsController c;
  final search = TextEditingController(),
      name = TextEditingController(),
      phone = TextEditingController(),
      email = TextEditingController();
  final cart = <String, JsonMap>{};
  final quantities = <String, int>{};
  String channel = 'Balcão', method = 'pix';
  int mobileStep = 0;
  final reviewKey = GlobalKey();
  Timer? debounce;
  @override
  void initState() {
    super.initState();
    c = OrderOpsController(
      widget.session,
      widget.brand,
      widget.backend,
      widget.marker,
      orderId: widget.orderId,
    );
    c.initialize();
  }

  @override
  void dispose() {
    debounce?.cancel();
    search.dispose();
    name.dispose();
    phone.dispose();
    email.dispose();
    c.dispose();
    super.dispose();
  }

  bool get editable => !c.busy && c.pending == null && c.enabled;
  void change(JsonMap p, int delta) {
    if (!editable) return;
    final id = str(p['id']);
    if (id.isEmpty) return;
    final q = (quantities[id] ?? 0) + delta;
    setState(() {
      if (q <= 0) {
        cart.remove(id);
        quantities.remove(id);
      } else if (q <= 999) {
        cart[id] = p;
        quantities[id] = q;
      }
      c.invalidate();
    });
  }

  JsonMap get sale => {
    'customer_name': name.text.trim(),
    'customer_phone': phone.text.trim().isEmpty ? null : phone.text.trim(),
    'customer_email': email.text.trim().isEmpty ? null : email.text.trim(),
    'payment_method': method,
    'channel': channel,
    'items': [
      for (final id in cart.keys)
        {'product_id': id, 'quantity': quantities[id]},
    ],
  };
  Future<bool> confirm(String title, String message, String button) async =>
      await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('Voltar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(d, true),
              child: Text(button),
            ),
          ],
        ),
      ) ==
      true;
  Future<void> submit() async {
    final q = c.quote;
    if (q == null) return;
    if (await confirm(
          'Registrar pedido?',
          'Organização: ${widget.brandName}\nCliente: ${name.text.trim()}\nValor: ${_money(q['total_cents'])}\nO estoque rastreado será reservado. Nenhuma cobrança ou mensagem será enviada.',
          'Confirmar pedido',
        ) &&
        mounted) {
      await c.submit();
    }
  }

  Future<void> action(String a) async {
    final o = c.operation;
    if (o == null) return;
    if (a == 'record_payment') {
      final ref = TextEditingController(), amount = TextEditingController();
      final total = int.tryParse(str(o['total_cents']));
      final result = await showDialog<JsonMap>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Recebimento externo'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Valor do pedido: ${_money(total)}. Registre somente se você já conferiu o recebimento integral fora do aplicativo. Não é uma cobrança ou confirmação do provedor.',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: amount,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Valor recebido (R\$)',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: ref,
                  maxLength: 100,
                  decoration: const InputDecoration(
                    labelText: 'Referência / comprovante',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(d),
              child: const Text('Voltar'),
            ),
            FilledButton(
              onPressed: () {
                final raw = amount.text.trim().replaceAll(',', '.');
                final match = RegExp(r'^\d{1,8}(\.\d{1,2})?$').hasMatch(raw);
                final n = match ? (double.parse(raw) * 100).round() : null;
                if (n != null && n == total && ref.text.trim().isNotEmpty) {
                  Navigator.pop(d, {'amount': n, 'reference': ref.text.trim()});
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Informe o valor integral e a referência.'),
                    ),
                  );
                }
              },
              child: const Text('Confirmo recebimento'),
            ),
          ],
        ),
      );
      ref.dispose();
      amount.dispose();
      if (mounted && result != null) {
        await c.transition(
          a,
          reference: str(result['reference']),
          amount: result['amount'] as int,
        );
      }
      return;
    }
    final body = switch (a) {
      'confirm_address' =>
        'Confirme somente se você verificou com o cliente o endereço informado e a possibilidade de entrega. Isso não registra pagamento nem altera o valor do pedido.',
      'cancel' =>
        'Cancela somente pedido não pago e libera a reserva exata. Nenhum estorno será solicitado.',
      'dispatch' =>
        'Registra que a mercadoria saiu para entrega. Não contrata transportadora nem envia WhatsApp.',
      'deliver' => 'Confirme somente após verificar a entrega real.',
      'confirm_pickup' =>
        'Confirme que o cliente retirou o pedido no balcão. Não haverá nova cobrança, baixa de estoque ou envio ao Mob.',
      'prepare' => 'Registra início da separação no fluxo de expedição.',
      'ready' => 'Confirma que a separação terminou.',
      _ => 'Confirme o avanço operacional.',
    };
    if (await confirm(_actions[a] ?? 'Avançar pedido', body, 'Confirmar') &&
        mounted) {
      await c.transition(a);
    }
  }

  Widget box(Widget child) => Container(
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: line),
    ),
    child: child,
  );
  Widget heading(String label, String title, String subtitle) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: const TextStyle(
          color: emerald,
          fontWeight: FontWeight.w700,
          fontSize: 10,
          letterSpacing: 1.4,
        ),
      ),
      Text(
        title,
        style: const TextStyle(
          fontSize: 27,
          fontWeight: FontWeight.bold,
          letterSpacing: -.9,
        ),
      ),
      Text(subtitle, style: const TextStyle(color: muted, fontSize: 12)),
    ],
  );
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: c,
    builder: (ctx, _) {
      final wide = MediaQuery.sizeOf(ctx).width >= 740;
      return Scaffold(
        backgroundColor: _paper,
        appBar: AppBar(
          backgroundColor: Colors.white,
          title: Text(
            wide
                ? 'PDV · Operação de vendas'
                : c.orderId != null
                ? 'Operação do pedido'
                : 'PDV · Novo pedido',
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            if (wide)
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Center(
                  child: Text(
                    widget.brandName,
                    style: const TextStyle(fontSize: 12),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
          ],
        ),
        body: SafeArea(
          child: c.loading
              ? const Center(child: CircularProgressIndicator())
              : !c.enabled
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.lock_outline,
                          size: 42,
                          color: emerald,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Operação em homologação',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          c.error ??
                              'A criação e o avanço de pedidos dependem da habilitação segura desta organização.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 15),
                        OutlinedButton(
                          onPressed: c.initialize,
                          child: const Text('Verificar novamente'),
                        ),
                      ],
                    ),
                  ),
                )
              : Column(
                  children: [
                    if (c.error != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                        child: Material(
                          color: const Color(0xffffeee1),
                          borderRadius: BorderRadius.circular(12),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              c.error!,
                              style: const TextStyle(
                                fontSize: 12,
                                color: Color(0xff925713),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (c.pending != null)
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: box(
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Operação aguardando confirmação',
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                              const Text(
                                'Não crie outro pedido antes de confirmar esta tentativa.',
                              ),
                              Wrap(
                                spacing: 8,
                                children: [
                                  OutlinedButton(
                                    onPressed: c.busy
                                        ? null
                                        : () => c.recover(),
                                    child: const Text('Consultar recibo'),
                                  ),
                                  TextButton(
                                    onPressed: c.busy
                                        ? null
                                        : () async {
                                            if (await confirm(
                                                  'Encerrar tentativa?',
                                                  'Se já houver um recibo, ele será recuperado. Caso contrário, a tentativa será bloqueada no servidor para não criar um pedido duplicado.',
                                                  'Encerrar com segurança',
                                                ) &&
                                                mounted) {
                                              await c.recover(retire: true);
                                            }
                                          },
                                    child: const Text('Encerrar tentativa'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (c.busy) const LinearProgressIndicator(),
                    Expanded(
                      child: c.orderId != null
                          ? _flow()
                          : wide
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  flex: 5,
                                  child: ListView(
                                    padding: const EdgeInsets.all(20),
                                    children: [
                                      heading(
                                        '01 · CATÁLOGO',
                                        'Novo pedido',
                                        'Selecione produtos do catálogo da organização.',
                                      ),
                                      const SizedBox(height: 16),
                                      _catalog(),
                                    ],
                                  ),
                                ),
                                const VerticalDivider(width: 1),
                                Expanded(
                                  flex: 5,
                                  child: ListView(
                                    padding: const EdgeInsets.all(20),
                                    children: [
                                      heading(
                                        '02 · ATENDIMENTO',
                                        'Carrinho e revisão',
                                        'Revise os valores e confirme o pedido.',
                                      ),
                                      const SizedBox(height: 16),
                                      _cart(),
                                      const SizedBox(height: 12),
                                      _customer(),
                                      const SizedBox(height: 12),
                                      _review(),
                                    ],
                                  ),
                                ),
                              ],
                            )
                          : _mobile(ctx),
                    ),
                  ],
                ),
        ),
      );
    },
  );
  Widget _mobile(BuildContext ctx) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
        child: Row(
          children: [
            Expanded(
              child: ChoiceChip(
                label: const Text('Produtos'),
                selected: mobileStep == 0,
                onSelected: (_) => setState(() => mobileStep = 0),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ChoiceChip(
                label: Text(
                  'Carrinho (${quantities.values.fold<int>(0, (a, b) => a + b)})',
                ),
                selected: mobileStep == 1,
                onSelected: (_) => setState(() => mobileStep = 1),
              ),
            ),
          ],
        ),
      ),
      Expanded(
        child: ListView(
          key: ValueKey(mobileStep),
          padding: const EdgeInsets.all(14),
          children: mobileStep == 0
              ? [
                  heading(
                    '01 · CATÁLOGO',
                    'Novo pedido',
                    'Selecione produtos · ${widget.brandName}',
                  ),
                  const SizedBox(height: 12),
                  _catalog(),
                ]
              : [
                  heading(
                    '02 · ATENDIMENTO',
                    'Carrinho e revisão',
                    'Confira o cliente e os valores.',
                  ),
                  const SizedBox(height: 12),
                  _cart(),
                  const SizedBox(height: 12),
                  _customer(),
                  const SizedBox(height: 12),
                  _review(),
                ],
        ),
      ),
      if (mobileStep == 0 && MediaQuery.viewInsetsOf(ctx).bottom == 0)
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 5, 14, 12),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: cart.isEmpty
                  ? null
                  : () => setState(() => mobileStep = 1),
              icon: const Icon(Icons.shopping_cart_outlined),
              label: Text(
                'Revisar carrinho (${quantities.values.fold<int>(0, (a, b) => a + b)})',
              ),
            ),
          ),
        ),
    ],
  );
  Widget _catalog() => box(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: search,
          enabled: editable,
          decoration: const InputDecoration(
            hintText: 'Buscar produto',
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: (v) {
            debounce?.cancel();
            debounce = Timer(
              const Duration(milliseconds: 280),
              () => c.search(v),
            );
          },
        ),
        const SizedBox(height: 12),
        if (c.searching) const LinearProgressIndicator(),
        if (c.products.isEmpty && !c.searching)
          const Text(
            'Nenhum produto encontrado.',
            style: TextStyle(color: muted),
          ),
        for (final p in c.products)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                Container(
                  width: 39,
                  height: 39,
                  decoration: BoxDecoration(
                    color: _pale,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: const Icon(
                    Icons.inventory_2_outlined,
                    color: emerald,
                    size: 19,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        str(p['name']),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        '${_money(p['promo_cents'] != null && int.tryParse(str(p['promo_cents'])) != 0 ? p['promo_cents'] : p['price_cents'])} · ${p['stock_quantity'] == null ? 'Sem controle de estoque' : "${p['stock_quantity']} disponíveis"}',
                        style: const TextStyle(fontSize: 11, color: muted),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Adicionar ${p['name']}',
                  onPressed: editable ? () => change(p, 1) : null,
                  icon: const Icon(Icons.add_circle_outline, color: emerald),
                ),
              ],
            ),
          ),
      ],
    ),
  );
  Widget _cart() => box(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.shopping_bag_outlined, color: emerald),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Carrinho',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
              ),
            ),
            Text(
              '${quantities.values.fold<int>(0, (a, b) => a + b)} itens',
              style: const TextStyle(color: muted),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (cart.isEmpty)
          const Text(
            'Adicione produtos para começar.',
            style: TextStyle(color: muted),
          ),
        for (final p in cart.values)
          Row(
            children: [
              Expanded(
                child: Text(
                  str(p['name']),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                tooltip: 'Reduzir ${p['name']}',
                onPressed: editable ? () => change(p, -1) : null,
                icon: const Icon(Icons.remove_circle_outline),
              ),
              Text('${quantities[str(p['id'])]}'),
              IconButton(
                tooltip: 'Aumentar ${p['name']}',
                onPressed: editable ? () => change(p, 1) : null,
                icon: const Icon(Icons.add_circle_outline),
              ),
            ],
          ),
        const Text(
          'Preço final validado pelo servidor, incluindo faixas de volume.',
          style: TextStyle(color: muted, fontSize: 11),
        ),
      ],
    ),
  );
  Future<void> customerLookup() async {
    if (!editable) return;
    final raw = phone.text.trim();
    try {
      final data = await widget.backend.get(
        widget.session,
        widget.brand,
        '/customers',
        {'phone': raw},
      );
      if (!mounted || raw != phone.text.trim()) return;
      final rows = objects(data['customers']);
      if (rows.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Nenhum cadastro com esse telefone completo. Preencha o cliente manualmente.',
            ),
          ),
        );
        return;
      }
      final chosen = await showModalBottomSheet<JsonMap>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const ListTile(title: Text('Selecionar cliente da carteira')),
              for (final r in rows)
                ListTile(
                  title: Text(str(r['name'])),
                  subtitle: Text(str(r['phone'])),
                  onTap: () => Navigator.pop(ctx, r),
                ),
            ],
          ),
        ),
      );
      if (mounted && chosen != null && raw == phone.text.trim() && editable) {
        name.text = str(chosen['name']);
        phone.text = str(chosen['phone']);
        email.text = str(chosen['email']);
        c.invalidate();
      }
    } catch (e) {
      if (mounted) c.report(e);
    }
  }

  Widget _customer() => box(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Cliente e condições',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: name,
          enabled: editable,
          decoration: const InputDecoration(labelText: 'Nome do cliente'),
          onChanged: (_) => c.invalidate(),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: phone,
          enabled: editable,
          keyboardType: TextInputType.phone,
          decoration: InputDecoration(
            labelText: 'Telefone (opcional)',
            suffixIcon: IconButton(
              tooltip: 'Buscar cliente na carteira',
              onPressed: editable ? customerLookup : null,
              icon: const Icon(Icons.person_search_outlined),
            ),
          ),
          onChanged: (_) => c.invalidate(),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: email,
          enabled: editable,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(labelText: 'E-mail (opcional)'),
          onChanged: (_) => c.invalidate(),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: channel,
          decoration: const InputDecoration(labelText: 'Canal'),
          items: const [
            'Balcão',
            'WhatsApp',
            'Telefone',
            'Instagram',
            'Outros',
          ].map((x) => DropdownMenuItem(value: x, child: Text(x))).toList(),
          onChanged: editable
              ? (x) {
                  if (x != null) {
                    setState(() {
                      channel = x;
                      c.invalidate();
                    });
                  }
                }
              : null,
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: method,
          decoration: const InputDecoration(labelText: 'Pagamento previsto'),
          items:
              const {
                    'pix': 'Pix',
                    'cartao': 'Cartão',
                    'boleto': 'Boleto',
                    'desconhecido': 'Outro / não informado',
                  }.entries
                  .map(
                    (x) => DropdownMenuItem(
                      value: x.key,
                      child: Text(x.value, overflow: TextOverflow.ellipsis),
                    ),
                  )
                  .toList(),
          onChanged: editable
              ? (x) {
                  if (x != null) {
                    setState(() {
                      method = x;
                      c.invalidate();
                    });
                  }
                }
              : null,
        ),
      ],
    ),
  );
  Future<void> preview() async {
    await c.preview(sale);
    if (mounted && c.quote != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = reviewKey.currentContext;
        if (target != null && mounted) {
          Scrollable.ensureVisible(
            target,
            duration: const Duration(milliseconds: 220),
            alignment: 1,
          );
        }
      });
    }
  }

  Widget _review() => Container(
    key: reviewKey,
    child: box(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Revisão do pedido',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
          ),
          if (c.quote != null) ...[
            for (final l in objects(c.quote!['items']))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    Expanded(child: Text('${l['quantity']} × ${l['name']}')),
                    Text(_money(l['total_cents'])),
                  ],
                ),
              ),
            const Divider(),
            Text(
              _money(c.quote!['total_cents']),
              style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.bold,
                color: _forest,
              ),
            ),
            const Text(
              'Reserva de estoque na confirmação. Recebimento ainda pendente.',
              style: TextStyle(fontSize: 12, color: muted),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: editable ? submit : null,
              icon: const Icon(Icons.check_circle_outline),
              label: const Text('Confirmar pedido'),
            ),
          ] else ...[
            const SizedBox(height: 10),
            const Text(
              'Revise o valor e a disponibilidade antes de registrar.',
              style: TextStyle(color: muted),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: editable && cart.isNotEmpty ? preview : null,
              icon: const Icon(Icons.fact_check_outlined),
              label: const Text('Revisar valores'),
            ),
          ],
        ],
      ),
    ),
  );
  Widget _flow() {
    final o =
        c.operation ?? (c.receipt?['stage'] != 'retired' ? c.receipt : null);
    final stage = str(o?['stage']);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            heading(
              'JORNADA DO PEDIDO',
              'Acompanhar operação',
              'Pedido registrado · organização ${widget.brandName}',
            ),
            const SizedBox(height: 15),
            if (o == null)
              box(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Pedido não gerenciado pelo PDV nativo',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const Text(
                      'Pedidos legados continuam no fluxo anterior até a homologação da migração.',
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Voltar aos pedidos'),
                    ),
                  ],
                ),
              )
            else ...[
              Container(
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(
                  color: _forest,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '#${str(o['order_id'])}',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                    Text(
                      _money(o['total_cents']),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 30,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      _methodStage(stage, o['fulfillment']),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
              if (o['fulfillment_review'] == true)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text(
                    'Modalidade do pedido em revisão. Não avance até confirmar.',
                  ),
                ),
              if (o['address_status'] != null) ...[
                const SizedBox(height: 13),
                box(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        o['address_status'] == 'manual_review'
                            ? 'REVISÃO DE ENDEREÇO'
                            : 'ENDEREÇO DE ENTREGA',
                        style: TextStyle(
                          color: o['address_status'] == 'manual_review'
                              ? Colors.deepOrange
                              : emerald,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (o['delivery_address'] is Map)
                        SelectableText(
                          [
                            for (final key in [
                              'street',
                              'number',
                              'district',
                              'city',
                              'state',
                              'cep',
                              'complement',
                            ])
                              if (str(
                                (o['delivery_address'] as Map)[key],
                              ).isNotEmpty)
                                str((o['delivery_address'] as Map)[key]),
                          ].join(' · '),
                        ),
                      const SizedBox(height: 8),
                      Text(switch (o['address_status']) {
                        'manual_review' =>
                          'Confira com o cliente antes de registrar recebimento. Se não for possível entregar, cancele o pedido não pago.',
                        'merchant_confirmed' =>
                          'Endereço confirmado pela loja.',
                        _ =>
                          'CEP confere com a referência postal. Número e complemento são informados pelo cliente.',
                      }, style: const TextStyle(color: muted, fontSize: 13)),
                    ],
                  ),
                ),
              ],
              if (o['reservation_expires_at'] != null) ...[
                const SizedBox(height: 13),
                box(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (o['gateway_test'] == true) ...[
                        const Text(
                          'AMBIENTE DE TESTE',
                          style: TextStyle(
                            color: Colors.orange,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(switch (o['gateway_state']) {
                          'paid_test' =>
                            'Pagamento de teste verificado pelo provedor',
                          'expired' =>
                            'Sessão de teste expirada e reserva liberada',
                          'open' =>
                            'Aguardando pagamento no checkout hospedado',
                          'review' => 'Conciliação do provedor em revisão',
                          _ => 'Aguardando sessão de teste',
                        }, style: const TextStyle(color: muted, fontSize: 12)),
                        const SizedBox(height: 12),
                      ],
                      const Text(
                        'Reserva de estoque',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 18,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        o['reservation_state'] == 'released'
                            ? (o['reservation_release_reason'] == 'expired'
                                  ? 'Prazo vencido · estoque liberado'
                                  : 'Reserva liberada')
                            : o['reservation_state'] == 'settled'
                            ? 'Pagamento registrado · estoque baixado'
                            : o['reservation_due'] == true
                            ? 'Prazo vencido · consulte a reserva antes de aceitar pagamento'
                            : 'Aguardando pagamento dentro do prazo',
                      ),
                      if (DateTime.tryParse(str(o['reservation_expires_at'])) !=
                          null)
                        Text(
                          'Limite: ${DateTime.parse(str(o['reservation_expires_at'])).toLocal().toString().substring(0, 16)}',
                          style: const TextStyle(color: muted, fontSize: 12),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 13),
              box(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Andamento',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    for (final entry in _stage.entries.where(
                      (e) => ![
                        'cancelled',
                        'retired',
                        if (o['fulfillment'] == 'pickup') 'in_transit',
                        if (o['gateway_test'] == true)
                          'paid_manual'
                        else
                          'paid_gateway_test',
                      ].contains(e.key),
                    ))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        child: Row(
                          children: [
                            Icon(
                              entry.key == stage
                                  ? Icons.radio_button_checked
                                  : Icons.circle_outlined,
                              color: entry.key == stage ? emerald : muted,
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _methodStage(entry.key, o['fulfillment']),
                                style: TextStyle(
                                  fontWeight: entry.key == stage
                                      ? FontWeight.bold
                                      : FontWeight.normal,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (stage == 'cancelled')
                      const Text(
                        'Cancelado · reserva liberada',
                        style: TextStyle(color: Colors.red),
                      ),
                    const SizedBox(height: 10),
                    for (final a
                        in (o['actions'] is List ? o['actions'] as List : []))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: SizedBox(
                          width: double.infinity,
                          child: a == 'cancel'
                              ? OutlinedButton(
                                  onPressed: editable
                                      ? () => action(str(a))
                                      : null,
                                  child: Text(_actions[a] ?? str(a)),
                                )
                              : FilledButton(
                                  onPressed: editable
                                      ? () => action(str(a))
                                      : null,
                                  child: Text(_actions[a] ?? str(a)),
                                ),
                        ),
                      ),
                    const Text(
                      'Registro manual. Não gera cobrança, notificação externa ou contratação de entrega.',
                      style: TextStyle(fontSize: 11, color: muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 13),
              box(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Eventos internos',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final n in c.notices.where(
                      (v) => v['order_id'] == o['order_id'],
                    ))
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(
                          Icons.notifications_none,
                          color: emerald,
                        ),
                        title: Text(_stage[str(n['event'])] ?? str(n['event'])),
                        subtitle: Text(str(n['created_at']).split('T').first),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: c.busy
                    ? null
                    : () async {
                        try {
                          await c.readOrder();
                          await c.loadNotices();
                        } catch (e) {
                          c.report(e);
                        }
                      },
                child: const Text('Atualizar situação'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
