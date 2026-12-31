import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import 'api.dart';

const _steps = ['Responsável', 'Marca', 'Produto', 'Operação', 'Revisão'];
const _channels = [
  'WhatsApp',
  'Instagram',
  'Loja Online',
  'Marketplace',
  'Loja Física',
];
const _payments = [
  'PIX',
  'Cartão de crédito',
  'Cartão de débito',
  'Boleto',
  'Dinheiro',
];
const _segments = [
  'Alimentação',
  'Moda',
  'Beleza',
  'Saúde',
  'Tecnologia',
  'Serviços',
  'Outro',
];
const _green = Color(0xff153e31);
const _paper = Color(0xfff1f5ef);

class BrandOnboardingPage extends StatefulWidget {
  const BrandOnboardingPage({
    super.key,
    required this.api,
    this.marker = const SecureIntakeMarker(),
  });
  final PublicEntryBackend api;
  final IntakeMarker marker;
  @override
  State<BrandOnboardingPage> createState() => _BrandOnboardingPageState();
}

class _BrandOnboardingPageState extends State<BrandOnboardingPage> {
  final controllers = <String, TextEditingController>{};
  final channels = <String>{}, payments = <String>{};
  String? segment, shipping, error, operation;
  bool consent = false, busy = false, uncertain = false;
  int step = 0;
  bool initializing = true, recoveryOnly = false;
  IntakeReceipt? receipt;
  @override
  void initState() {
    super.initState();
    restore();
  }

  Future<void> restore() async {
    try {
      final op = await widget.marker.read().timeout(const Duration(seconds: 3));
      if (!mounted) return;
      if (op != null) {
        if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(op)) {
          await widget.marker.clear().timeout(const Duration(seconds: 3));
          return;
        }
        setState(() {
          operation = op;
          recoveryOnly = true;
        });
        await lookup();
      }
    } catch (_) {
      if (mounted && operation != null) {
        setState(
          () => error = 'Não foi possível consultar a tentativa anterior.',
        );
      }
    } finally {
      if (mounted) setState(() => initializing = false);
    }
  }

  Future<void> lookup({bool retire = false}) async {
    final op = operation;
    if (op == null || busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final r = await widget.api.lookupIntake(op, retire: retire);
      if (!mounted) return;
      if (r.status == 'received' || r.status == 'retired') {
        try {
          await widget.marker.clear().timeout(const Duration(seconds: 3));
        } catch (_) {}
        if (!mounted) return;
        setState(() {
          receipt = r.receipt;
          operation = null;
          uncertain = false;
          recoveryOnly = false;
        });
      } else {
        setState(
          () => error =
              'Ainda não há recibo confirmado. Consulte novamente ou encerre esta tentativa antes de começar outra.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => error =
              'Não foi possível verificar a tentativa. Nenhuma nova solicitação foi enviada.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> retire() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Encerrar tentativa anterior?'),
        content: const Text(
          'Se já foi recebida, o recibo será recuperado. Caso contrário, a tentativa será impedida de chegar atrasada.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Encerrar com segurança'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await lookup(retire: true);
  }

  @override
  void dispose() {
    for (final c in controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController controller(String key) =>
      controllers.putIfAbsent(key, () => TextEditingController());
  String value(String key) => controllers[key]?.text.trim() ?? '';
  String? validateStep(int i) {
    if (i == 0) {
      if (value('customer_name').isEmpty ||
          !RegExp(
            r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
          ).hasMatch(value('customer_email'))) {
        return 'Informe o nome e e-mail válido.';
      }
      final phone = value('customer_phone').replaceAll(RegExp(r'\D'), '');
      if (phone.length < 10 || phone.length > 15) {
        return 'Informe um telefone válido com DDD.';
      }
    }
    if (i == 1 && value('brand_name').isEmpty) {
      return 'Informe o nome da marca.';
    }
    if (i == 2 && value('product_name').isEmpty) {
      return 'Informe o primeiro produto.';
    }
    if (i == 2 || i == 3) {
      for (final k
          in i == 2
              ? ['product_price', 'product_cost']
              : ['delivery_radius_km', 'delivery_fee']) {
        if (value(k).isNotEmpty &&
            !RegExp(r'^\d{1,8}([.,]\d{1,2})?$').hasMatch(value(k))) {
          return 'Confira os valores numéricos.';
        }
      }
    }
    return null;
  }

  EntryMap payload() => {
    for (final e in controllers.entries)
      if (e.value.text.trim().isNotEmpty) e.key: e.value.text.trim(),
    if (segment != null) 'business_segment': segment,
    if (shipping != null) 'shipping_mode': shipping,
    'sales_channels': channels.toList(),
    'payment_methods': payments.toList(),
    'contact_consent': consent,
    'operation_id': operation,
  };
  Future<void> submit() async {
    if (busy || !consent) return;
    for (int i = 0; i < 4; i++) {
      final v = validateStep(i);
      if (v != null) {
        setState(() {
          step = i;
          error = v;
        });
        return;
      }
    }
    setState(() {
      operation ??= entryOperation();
      busy = true;
      error = null;
    });
    final wasUncertain = uncertain;
    try {
      await widget.marker.write(operation!).timeout(const Duration(seconds: 3));
      final r = await widget.api.submitIntake(payload());
      try {
        await widget.marker.clear().timeout(const Duration(seconds: 3));
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        receipt = r;
        uncertain = false;
      });
    } on ApiFailure catch (e) {
      if (mounted) {
        setState(() {
          error = e.message;
          uncertain = wasUncertain || e.status == null || e.status! >= 500;
        });
        if (!uncertain) {
          try {
            await widget.marker.clear().timeout(const Duration(seconds: 3));
          } catch (_) {}
          if (mounted) setState(() => operation = null);
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          error =
              'Recebimento não confirmado. Retome a mesma tentativa; não será criado outro cadastro.';
          uncertain = true;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void next() {
    final problem = validateStep(step);
    setState(() {
      error = problem;
      if (problem == null && step < 4) step++;
    });
  }

  Widget field(
    String k,
    String label, {
    String? hint,
    TextInputType? type,
    int max = 160,
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      key: ValueKey(k),
      controller: controller(k),
      enabled: !busy && !uncertain,
      keyboardType: type,
      maxLength: max,
      maxLines: lines,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        counterText: '',
      ),
    ),
  );
  Widget pair(Widget a, Widget b) => LayoutBuilder(
    builder: (c, bounds) => bounds.maxWidth >= 520
        ? Row(
            children: [
              Expanded(child: a),
              const SizedBox(width: 12),
              Expanded(child: b),
            ],
          )
        : Column(children: [a, b]),
  );
  Widget chips(String label, List<String> all, Set<String> selected) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (final a in all)
            FilterChip(
              label: Text(a),
              selected: selected.contains(a),
              onSelected: busy || uncertain
                  ? null
                  : (v) => setState(
                      () => v ? selected.add(a) : selected.remove(a),
                    ),
            ),
        ],
      ),
    ],
  );
  Widget dropdown(
    String label,
    String? selected,
    List<(String, String)> options,
    ValueChanged<String?> set,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: DropdownButtonFormField<String>(
      initialValue: selected,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final o in options)
          DropdownMenuItem(value: o.$1, child: Text(o.$2)),
      ],
      onChanged: busy || uncertain ? null : set,
      isExpanded: true,
    ),
  );
  List<Widget> content() => switch (step) {
    0 => [
      field('customer_name', 'Nome completo *'),
      pair(
        field(
          'customer_phone',
          'WhatsApp / telefone *',
          type: TextInputType.phone,
          max: 40,
        ),
        field('customer_email', 'E-mail *', type: TextInputType.emailAddress),
      ),
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        maintainState: true,
        title: const Text(
          'Informações complementares',
          style: TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: const Text('Documento e endereço · opcional'),
        children: [
          field('customer_document', 'CPF ou CNPJ (opcional)', max: 40),
          pair(
            field('customer_city', 'Cidade', max: 120),
            field('customer_state', 'Estado', max: 60),
          ),
          field('customer_address', 'Endereço', max: 255),
        ],
      ),
    ],
    1 => [
      field('brand_name', 'Nome da marca *'),
      field('brand_slug', 'Endereço da loja', hint: 'minha-marca', max: 140),
      dropdown('Segmento', segment, [
        for (final s in _segments) (s, s),
      ], (v) => setState(() => segment = v)),
      field('company_name', 'Razão social'),
      field('instagram_url', 'Instagram', hint: '@suamarca', max: 255),
      field(
        'website_url',
        'Site',
        hint: 'https://',
        type: TextInputType.url,
        max: 255,
      ),
    ],
    2 => [
      field('product_name', 'Nome do produto *'),
      field('product_category', 'Categoria', max: 120),
      pair(
        field(
          'product_price',
          'Preço de venda (R\$)',
          type: const TextInputType.numberWithOptions(decimal: true),
          max: 80,
        ),
        field(
          'product_cost',
          'Custo (R\$)',
          type: const TextInputType.numberWithOptions(decimal: true),
          max: 80,
        ),
      ),
      field('product_description', 'Descrição', max: 2000, lines: 3),
      field('target_audience', 'Público alvo', max: 1000, lines: 2),
    ],
    3 => [
      chips('Canais de venda', _channels, channels),
      const SizedBox(height: 18),
      chips('Formas de pagamento', _payments, payments),
      const SizedBox(height: 18),
      dropdown('Modalidade de envio', shipping, [
        ('retirada', 'Retirada no local'),
        ('entrega_local', 'Entrega local'),
        ('transportadora', 'Transportadora'),
      ], (v) => setState(() => shipping = v)),
      if (shipping == 'entrega_local')
        pair(
          field(
            'delivery_radius_km',
            'Raio de entrega (km)',
            type: TextInputType.number,
            max: 40,
          ),
          field(
            'delivery_fee',
            'Taxa (R\$)',
            type: TextInputType.number,
            max: 80,
          ),
        ),
      field(
        'launch_deadline',
        'Previsão de lançamento',
        hint: 'AAAA-MM-DD',
        max: 40,
      ),
      field('notes', 'Observações', max: 3000, lines: 3),
    ],
    _ => [
      _summary(
        Icons.person_outline,
        'Responsável',
        value('customer_name'),
        value('customer_email'),
      ),
      _summary(
        Icons.storefront_outlined,
        'Marca',
        value('brand_name'),
        segment ?? 'Segmento não informado',
      ),
      _summary(
        Icons.inventory_2_outlined,
        'Produto',
        value('product_name'),
        value('product_price').isEmpty
            ? 'Preço não informado'
            : 'R\$ ${value('product_price')}',
      ),
      _summary(
        Icons.local_shipping_outlined,
        'Operação',
        channels.isEmpty ? 'Canais a definir' : channels.join(' · '),
        payments.isEmpty ? 'Pagamentos a definir' : payments.join(' · '),
      ),
      const SizedBox(height: 8),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        value: consent,
        onChanged: busy || uncertain
            ? null
            : (v) => setState(() => consent = v == true),
        title: const Text(
          'Autorizo o envio destes dados para análise do cadastro.',
        ),
        subtitle: const Text(
          'Não é ativação automática da loja, assinatura ou divulgação pública.',
        ),
      ),
    ],
  };
  Widget _summary(
    IconData icon,
    String title,
    String primary,
    String secondary,
  ) => Card(
    elevation: 0,
    color: _paper,
    child: ListTile(
      leading: Icon(icon, color: _green),
      title: Text(title, style: const TextStyle(fontSize: 11, color: muted)),
      subtitle: Text(
        '$primary\n$secondary',
        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
      ),
    ),
  );
  Widget _progress(bool wide) => Column(
    crossAxisAlignment: wide
        ? CrossAxisAlignment.start
        : CrossAxisAlignment.center,
    children: [
      const Text(
        'CADASTRO DE MARCA',
        style: TextStyle(
          color: muted,
          fontSize: 11,
          letterSpacing: 1.2,
          fontWeight: FontWeight.w800,
        ),
      ),
      const SizedBox(height: 9),
      Text(
        wide ? 'Sua operação começa aqui.' : 'Sua operação começa aqui',
        textAlign: wide ? TextAlign.start : TextAlign.center,
        style: TextStyle(
          fontSize: wide ? 32 : 22,
          fontWeight: FontWeight.w800,
          height: 1.12,
          color: _green,
        ),
      ),
      const SizedBox(height: 8),
      if (wide)
        const Text(
          'Organize a marca, catálogo e canais em uma única solicitação.',
          style: TextStyle(color: muted, fontSize: 13),
        ),
      const SizedBox(height: 16),
      if (wide)
        for (int i = 0; i < _steps.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: i <= step ? _green : line,
                  child: i < step
                      ? const Icon(Icons.check, color: Colors.white, size: 17)
                      : Text(
                          '${i + 1}',
                          style: TextStyle(
                            color: i <= step ? Colors.white : muted,
                            fontSize: 12,
                          ),
                        ),
                ),
                const SizedBox(width: 10),
                Text(
                  _steps[i],
                  style: TextStyle(
                    fontWeight: i == step ? FontWeight.w800 : FontWeight.w500,
                    color: i == step ? _green : muted,
                  ),
                ),
              ],
            ),
          )
      else
        Row(
          children: [
            for (int i = 0; i < _steps.length; i++)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Container(
                    height: 5,
                    decoration: BoxDecoration(
                      color: i <= step ? _green : line,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ),
          ],
        ),
    ],
  );
  Widget _actions() => Row(
    children: [
      if (step > 0 && !uncertain)
        OutlinedButton(
          onPressed: busy
              ? null
              : () => setState(() {
                  step--;
                  error = null;
                }),
          child: const Text('Voltar'),
        ),
      if (step > 0 && !uncertain) const SizedBox(width: 10),
      Expanded(
        child: FilledButton.icon(
          key: const Key('onboarding-next'),
          onPressed: busy || step == 4 && !consent
              ? null
              : step == 4
              ? submit
              : next,
          icon: Icon(step == 4 ? Icons.send_outlined : Icons.arrow_forward),
          label: Text(
            busy
                ? 'Enviando…'
                : step == 4
                ? uncertain
                      ? 'Recuperar recibo'
                      : 'Enviar solicitação'
                : 'Continuar',
          ),
        ),
      ),
    ],
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _paper,
    appBar: AppBar(
      backgroundColor: Colors.white,
      title: const Wordmark(),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pushNamed(context, '/login'),
          child: const Text('Entrar'),
        ),
      ],
    ),
    bottomNavigationBar:
        receipt == null &&
            !initializing &&
            !recoveryOnly &&
            MediaQuery.sizeOf(context).width < 850
        ? Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: line)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                child: _actions(),
              ),
            ),
          )
        : null,
    body: SafeArea(
      child: initializing
          ? const Center(child: CircularProgressIndicator())
          : recoveryOnly
          ? Center(
              child: Card(
                color: Colors.white,
                margin: const EdgeInsets.all(20),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 450),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Icon(Icons.history, size: 46, color: emerald),
                        const SizedBox(height: 12),
                        const Text(
                          "Recuperar cadastro anterior",
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 9),
                        Text(
                          error ??
                              "Verifique a tentativa antes de criar outro cadastro.",
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: busy ? null : () => lookup(),
                          child: const Text("Consultar recibo"),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton(
                          onPressed: busy ? null : retire,
                          child: const Text("Encerrar tentativa"),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            )
          : receipt != null
          ? Center(
              child: Card(
                color: Colors.white,
                elevation: 0,
                margin: const EdgeInsets.all(20),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.check_circle_outline,
                          size: 56,
                          color: emerald,
                        ),
                        const SizedBox(height: 18),
                        const Text(
                          'Solicitação recebida',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'A marca será analisada antes de qualquer ativação.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        SelectableText(
                          receipt!.receipt,
                          style: const TextStyle(fontSize: 12, color: muted),
                        ),
                        const SizedBox(height: 24),
                        FilledButton(
                          onPressed: () => Navigator.pushNamedAndRemoveUntil(
                            context,
                            '/inicio',
                            (r) => false,
                          ),
                          child: const Text('Voltar ao início'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            )
          : LayoutBuilder(
              builder: (c, b) {
                final wide = b.maxWidth >= 850;
                final form = Card(
                  color: Colors.white,
                  elevation: 0,
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: EdgeInsets.all(wide ? 28 : 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'ETAPA ${step + 1} / 5',
                          style: const TextStyle(
                            fontSize: 11,
                            color: emerald,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          _steps[step],
                          style: const TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 18),
                        ...content(),
                        if (error != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text(
                              error!,
                              style: const TextStyle(
                                color: Colors.redAccent,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        if (wide) _actions(),
                      ],
                    ),
                  ),
                );
                return SingleChildScrollView(
                  padding: EdgeInsets.all(wide ? 28 : 14),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1120),
                      child: wide
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: _progress(true),
                                  ),
                                ),
                                const SizedBox(width: 18),
                                Expanded(flex: 5, child: form),
                              ],
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: _progress(false),
                                ),
                                const SizedBox(height: 8),
                                form,
                              ],
                            ),
                    ),
                  ),
                );
              },
            ),
    ),
  );
}
