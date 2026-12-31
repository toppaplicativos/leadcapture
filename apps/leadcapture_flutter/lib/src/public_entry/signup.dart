import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../backend.dart';
import '../design.dart';
import '../qa_mode.dart';
import 'api.dart';

const _forest = Color(0xff173e32);
const _paper = Color(0xfff2f5ef);
typedef EntryLaunch = Future<bool> Function(Uri url);
Future<bool> launchEntry(Uri url) =>
    launchUrl(url, mode: LaunchMode.externalApplication);

class SignupPage extends StatefulWidget {
  const SignupPage({
    super.key,
    required this.plansApi,
    required this.api,
    this.initialPlan,
    this.cancelled = false,
    this.launch = launchEntry,
  });
  final LeadBackend plansApi;
  final PublicEntryBackend api;
  final String? initialPlan;
  final bool cancelled;
  final EntryLaunch launch;
  @override
  State<SignupPage> createState() => _SignupPageState();
}

class _SignupPageState extends State<SignupPage> {
  final name = TextEditingController(),
      email = TextEditingController(),
      brand = TextEditingController();
  List<PublicPlan> plans = [];
  PublicPlan? plan;
  EntryAvailability? availability;
  String? error, operation;
  bool loading = true, busy = false, uncertain = false, confirm = false;
  Uri? checkout;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    name.dispose();
    email.dispose();
    brand.dispose();
    super.dispose();
  }

  Future<void> load() async {
    setState(() => loading = true);
    try {
      final a = await widget.api.availability();
      final p = await widget.plansApi.plans();
      if (!mounted) return;
      setState(() {
        availability = a;
        plans = p.where((x) => !x.consultation && x.priceCents > 0).toList();
        plan =
            plans.where((x) => x.slug == widget.initialPlan).firstOrNull ??
            plans.firstOrNull;
        error = null;
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => error =
              'Não foi possível confirmar a disponibilidade dos planos.',
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> goOfficial() async {
    if (!permitsQaNavigation(context)) return;
    final p = plan;
    if (p == null || busy) return;
    final url = Uri.parse(
      marketingOrigin,
    ).replace(path: '/cadastro', queryParameters: {'plano': p.slug});
    setState(() => busy = true);
    try {
      if (!await widget.launch(url) && mounted) {
        setState(() => error = 'Não foi possível abrir o checkout oficial.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Não foi possível abrir o checkout oficial.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> start() async {
    if (!permitsQaNavigation(context)) return;
    final p = plan;
    if (p == null || busy || !confirm || availability?.signupTest != true) {
      return;
    }
    if (name.text.trim().isEmpty ||
        brand.text.trim().isEmpty ||
        !RegExp(
          r'^[^\s@]+@example\.(invalid|com|org|net)$',
        ).hasMatch(email.text.trim().toLowerCase())) {
      setState(
        () => error =
            'Use nomes fictícios e um e-mail @example.invalid para homologar.',
      );
      return;
    }
    if (checkout != null) {
      if (!await widget.launch(checkout!) && mounted) {
        setState(() => error = 'Não foi possível abrir o checkout de teste.');
      }
      return;
    }
    setState(() {
      operation ??= entryOperation();
      error = null;
      busy = true;
    });
    try {
      final r = await widget.api.startSignup({
        'operation_id': operation,
        'name': name.text.trim(),
        'brand_name': brand.text.trim(),
        'email': email.text.trim().toLowerCase(),
        'plan_slug': p.slug,
        'price_cents': p.priceCents,
        'billing_type': p.billingType,
        'confirm_test': true,
      });
      if (!mounted) return;
      setState(() {
        checkout = r.url;
        uncertain = false;
      });
      if (!await widget.launch(r.url) && mounted) {
        setState(
          () => error =
              'Checkout confirmado. Toque novamente para abrir o mesmo endereço.',
        );
      }
    } on ApiFailure catch (e) {
      if (mounted) {
        setState(() {
          error = e.message;
          uncertain = e.status == null || e.status! >= 500;
          if (!uncertain) operation = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          error = 'Checkout não confirmado. Recupere a mesma tentativa.';
          uncertain = true;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget card(Widget w) => Card(
    color: Colors.white,
    elevation: 0,
    margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    child: Padding(padding: const EdgeInsets.all(22), child: w),
  );
  Widget planCard(PublicPlan p) => card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'SEU PLANO',
          style: TextStyle(
            color: emerald,
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 1,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          p.name,
          style: const TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w800,
            color: _forest,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          '${p.price}${p.period}',
          style: const TextStyle(fontSize: 29, fontWeight: FontWeight.w800),
        ),
        if (p.tagline.isNotEmpty)
          Text(p.tagline, style: const TextStyle(color: muted)),
        const SizedBox(height: 16),
        ...p.features
            .take(8)
            .map(
              (x) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      Icons.check_circle_outline,
                      size: 18,
                      color: emerald,
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(x, style: const TextStyle(fontSize: 13)),
                    ),
                  ],
                ),
              ),
            ),
      ],
    ),
  );
  Widget form() => card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Ativar organização',
          style: TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w800,
            color: _forest,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          availability?.signupTest == true
              ? 'Homologue o checkout com dados fictícios. Nenhuma conta ou assinatura real será criada.'
              : 'Selecione o plano. A ativação e o pagamento reais continuam no checkout oficial enquanto a integração nativa é homologada.',
          style: const TextStyle(color: muted, fontSize: 13),
        ),
        const SizedBox(height: 18),
        if (widget.cancelled)
          const Text(
            'Pagamento cancelado. Nenhuma ativação foi confirmada.',
            style: TextStyle(color: muted, fontSize: 13),
          ),
        if (plans.isNotEmpty)
          DropdownButtonFormField<String>(
            key: ValueKey('signup-${plan?.slug}'),
            isExpanded: true,
            initialValue: plan?.slug,
            decoration: const InputDecoration(labelText: 'Plano'),
            items: [
              for (final p in plans)
                DropdownMenuItem(
                  value: p.slug,
                  child: Text(
                    '${p.name} · ${p.price}${p.period}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: busy || uncertain || checkout != null
                ? null
                : (v) => setState(
                    () => plan = plans.firstWhere((x) => x.slug == v),
                  ),
          ),
        const SizedBox(height: 15),
        if (availability?.signupTest == true) ...[
          TextField(
            key: const Key('signup-name'),
            controller: name,
            enabled: !busy && !uncertain && checkout == null,
            decoration: const InputDecoration(labelText: 'Nome fictício'),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('signup-email'),
            controller: email,
            enabled: !busy && !uncertain && checkout == null,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: 'E-mail fictício (example.invalid)',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('signup-brand'),
            controller: brand,
            enabled: !busy && !uncertain && checkout == null,
            decoration: const InputDecoration(labelText: 'Marca fictícia'),
          ),
          const SizedBox(height: 10),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text(
              'Confirmo o checkout de teste, sem cobrança real.',
            ),
            value: confirm,
            onChanged: busy || uncertain || checkout != null
                ? null
                : (v) => setState(() => confirm = v == true),
          ),
          FilledButton.icon(
            onPressed: busy || !confirm || plan == null ? null : start,
            icon: const Icon(Icons.credit_card),
            label: Text(
              busy
                  ? 'Preparando…'
                  : checkout != null
                  ? 'Abrir checkout confirmado'
                  : uncertain
                  ? 'Recuperar tentativa'
                  : 'Abrir checkout de teste',
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (error != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Text(
              error!,
              style: const TextStyle(color: Colors.redAccent, fontSize: 13),
            ),
          ),
        if (availability?.signup == true && !availability!.maintenance)
          OutlinedButton.icon(
            onPressed: busy || plan == null ? null : goOfficial,
            icon: const Icon(Icons.open_in_new),
            label: const Text('Cadastro e pagamento oficial'),
          ),
        const SizedBox(height: 10),
        const Center(
          child: Text(
            'O pagamento é concluído somente no provedor seguro.',
            textAlign: TextAlign.center,
            style: TextStyle(color: muted, fontSize: 11),
          ),
        ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _paper,
    appBar: AppBar(
      backgroundColor: Colors.white,
      title: const Wordmark(),
      actions: [
        TextButton(
          onPressed: () => Navigator.pushNamed(context, '/login'),
          child: const Text('Entrar'),
        ),
      ],
    ),
    body: SafeArea(
      child: loading
          ? const Center(child: CircularProgressIndicator())
          : availability == null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(error ?? 'Não foi possível confirmar os planos.'),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: load,
                    child: const Text('Tentar novamente'),
                  ),
                ],
              ),
            )
          : availability!.maintenance || !availability!.signup
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(22),
                child: Text(
                  'Novos cadastros estão indisponíveis no momento.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : LayoutBuilder(
              builder: (c, b) {
                final wide = b.maxWidth >= 850;
                return ListView(
                  padding: EdgeInsets.all(wide ? 30 : 14),
                  children: [
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1040),
                        child: wide
                            ? Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    flex: 4,
                                    child: plan == null
                                        ? const SizedBox()
                                        : planCard(plan!),
                                  ),
                                  const SizedBox(width: 18),
                                  Expanded(flex: 5, child: form()),
                                ],
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  form(),
                                  if (plan != null) ...[
                                    const SizedBox(height: 12),
                                    planCard(plan!),
                                  ],
                                ],
                              ),
                      ),
                    ),
                  ],
                );
              },
            ),
    ),
  );
}

class SignupStatusPage extends StatefulWidget {
  const SignupStatusPage({super.key, required this.api, this.sessionId});
  final PublicEntryBackend api;
  final String? sessionId;
  @override
  State<SignupStatusPage> createState() => _SignupStatusPageState();
}

class _SignupStatusPageState extends State<SignupStatusPage> {
  SignupStatus? status;
  bool loading = false;
  String? error;
  @override
  void initState() {
    super.initState();
    if (widget.sessionId?.startsWith('cs_test_') == true) check();
  }

  Future<void> check() async {
    final id = widget.sessionId;
    if (id == null || loading) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final s = await widget.api.signupStatus(id);
      if (mounted) setState(() => status = s);
    } catch (_) {
      if (mounted) {
        setState(
          () => error = 'Não foi possível confirmar este pagamento de teste.',
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _paper,
    appBar: AppBar(title: const Wordmark()),
    body: Center(
      child: Card(
        elevation: 0,
        margin: const EdgeInsets.all(18),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 450),
          child: Padding(
            padding: const EdgeInsets.all(26),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  status?.paid == true
                      ? Icons.check_circle_outline
                      : Icons.payment_outlined,
                  color: emerald,
                  size: 54,
                ),
                const SizedBox(height: 15),
                Text(
                  status?.paid == true
                      ? 'Pagamento de teste confirmado'
                      : 'Confirmação do checkout',
                  style: const TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w800,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 9),
                Text(
                  loading
                      ? 'Consultando recibo…'
                      : error ??
                            (status?.paid == true
                                ? 'A homologação não criou conta ou assinatura real.'
                                : status != null
                                ? 'Aguardando pagamento de teste.'
                                : 'A ativação real é confirmada pelo provedor oficial. Entre com suas credenciais após receber a confirmação.'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: muted),
                ),
                const SizedBox(height: 18),
                if (widget.sessionId?.startsWith('cs_test_') == true)
                  OutlinedButton(
                    onPressed: loading ? null : check,
                    child: const Text('Atualizar confirmação'),
                  ),
                const SizedBox(height: 10),
                FilledButton(
                  onPressed: () => Navigator.pushNamedAndRemoveUntil(
                    context,
                    '/login',
                    (r) => false,
                  ),
                  child: const Text('Ir para login'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
