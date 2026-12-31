import 'package:flutter/material.dart';
import '../backend.dart';
import '../design.dart';
import '../pwa_install.dart';
import '../storefront/install_platform.dart';
import 'api.dart';
import 'destination.dart';
import '../affiliate_portal_commerce/page.dart';
import '../affiliate_portal_opportunities/page.dart';
import '../affiliate_portal_attendance/page.dart';
import '../affiliate_portal_promotion/page.dart';
import '../affiliate_portal_growth/page.dart';
import '../affiliate_portal_identity/page.dart';

const portalAccent = Color(0xff136c54);
const _labels = <String, (String, IconData)>{
  'resumo': ('Início', Icons.space_dashboard_outlined),
  'oportunidades': ('Oportunidades', Icons.track_changes_outlined),
  'atendimento': ('Copiloto', Icons.forum_outlined),
  'ao-vivo': ('Automático', Icons.bolt_outlined),
  'vendas': ('Pedidos', Icons.shopping_bag_outlined),
  'comissoes': ('Carteira', Icons.account_balance_wallet_outlined),
  'saques': ('Saques', Icons.payments_outlined),
  'pagamentos': ('Pix', Icons.qr_code_2_outlined),
  'divulgacao': ('Divulgar', Icons.campaign_outlined),
  'materiais': ('Materiais', Icons.photo_library_outlined),
  'links': ('Links', Icons.link),
  'contatos': ('Contatos', Icons.contacts_outlined),
  'mercado': ('Mercado', Icons.storefront_outlined),
  'notificacoes': ('Notificações', Icons.notifications_outlined),
  'clientes': ('Clientes', Icons.people_outline),
  'aprendizado': ('Aprender', Icons.school_outlined),
  'produtos': ('Produtos', Icons.inventory_2_outlined),
  'perfil': ('Conta', Icons.person_outline),
  'conexoes': ('WhatsApp', Icons.phone_android_outlined),
  'mensagens': ('Mensagens', Icons.chat_bubble_outline),
  'ranking': ('Ranking e prêmios', Icons.emoji_events_outlined),
  'onboarding': ('Primeiros passos', Icons.task_alt_outlined),
};
const _main = ['resumo', 'oportunidades', 'vendas', 'comissoes'];
const _groups = <String, List<String>>{
  'Trabalho': [
    'resumo',
    'oportunidades',
    'atendimento',
    'ao-vivo',
    'vendas',
    'contatos',
    'clientes',
  ],
  'Divulgação': ['divulgacao', 'materiais', 'links', 'produtos', 'mercado'],
  'Desenvolvimento': ['aprendizado', 'ranking', 'onboarding'],
  'Carteira': ['comissoes', 'pagamentos', 'saques'],
  'Conta e comunicação': ['notificacoes', 'conexoes', 'mensagens', 'perfil'],
};

Route<dynamic>? affiliatePortalRoute(
  RouteSettings settings, {
  required AffiliatePortalAuth auth,
  required AffiliatePortalStore store,
}) {
  final d = AffiliatePortalDestination.parse(settings.name);
  if (d == null) return null;
  return MaterialPageRoute(
    settings: RouteSettings(name: d.path),
    builder: (_) => d.referral == null
        ? AffiliatePortalEntry(destination: d, auth: auth, store: store)
        : AffiliateReferralEntry(code: d.referral!, auth: auth),
  );
}

class AffiliatePortalEntry extends StatefulWidget {
  const AffiliatePortalEntry({
    super.key,
    required this.destination,
    required this.auth,
    required this.store,
  });
  final AffiliatePortalDestination destination;
  final AffiliatePortalAuth auth;
  final AffiliatePortalStore store;
  @override
  State<AffiliatePortalEntry> createState() => _AffiliatePortalEntryState();
}

class _AffiliatePortalEntryState extends State<AffiliatePortalEntry> {
  AffiliatePortalSession? session;
  Map<String, dynamic>? brand;
  bool loading = true, busy = false, hidden = true, registration = false;
  String? error;
  final email = TextEditingController(),
      password = TextEditingController(),
      slug = TextEditingController(),
      name = TextEditingController();
  bool accept = false;
  @override
  void initState() {
    super.initState();
    slug.text = widget.destination.slug ?? '';
    _load();
  }

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    slug.dispose();
    name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final s = widget.destination.slug;
    if (s == null) {
      setState(() => loading = false);
      return;
    }
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final saved = await widget.store.read(s);
      if (saved != null) {
        try {
          final verified = await widget.auth.verify(
            s,
            saved['token'] as String,
            saved['brand_id'] as String,
          );
          if (!mounted) return;
          if (!widget.destination.panel) {
            Navigator.pushReplacementNamed(
              context,
              '/central-afiliado/$s/painel',
            );
            return;
          }
          setState(() => session = verified);
          return;
        } on ApiFailure catch (e) {
          if (e.invalidSession) {
            await widget.store.clear(s);
          } else {
            if (mounted) setState(() => error = e.message);
            return;
          }
        }
      }
      final b = await widget.auth.brand(s);
      if (mounted) setState(() => brand = b);
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiFailure
              ? e.message
              : 'Não foi possível carregar o programa.',
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _login() async {
    final s = widget.destination.slug;
    if (s == null || busy) return;
    if (email.text.trim().isEmpty || password.text.isEmpty) {
      setState(() => error = 'Informe e-mail e senha.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final res = await widget.auth.login(s, email.text, password.text);
      await widget.store.write(res);
      if (!mounted) return;
      password.clear();
      email.clear();
      if (widget.destination.panel) {
        setState(() => session = res);
      } else {
        Navigator.pushReplacementNamed(context, '/central-afiliado/$s/painel');
      }
    } catch (e) {
      if (mounted) {
        setState(
          () =>
              error = e is ApiFailure ? e.message : 'Não foi possível entrar.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _logout() async {
    final s = widget.destination.slug!;
    try {
      await widget.store.clear(s);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Não foi possível remover a sessão. Tente novamente.',
            ),
          ),
        );
      }
      return;
    }
    if (mounted) {
      Navigator.pushNamedAndRemoveUntil(
        context,
        '/central-afiliado/$s',
        (_) => false,
      );
    }
  }

  Widget _form(BuildContext context) {
    final b = brand?['brand'];
    final display = b is Map ? b['name']?.toString() : null;
    final allowRegister = brand?['registration_available'] == true;
    final isChoice = widget.destination.slug == null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            const Wordmark(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xffe4f5eb),
                borderRadius: BorderRadius.circular(24),
              ),
              child: const Text(
                'AFILIADOS',
                style: TextStyle(
                  fontSize: 10,
                  color: portalAccent,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 32),
        Text(
          isChoice
              ? 'Sua próxima parceria'
              : registration
              ? 'Prepare sua candidatura'
              : 'Bem-vindo de volta',
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 30,
            fontWeight: FontWeight.w800,
            letterSpacing: -1.1,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          isChoice
              ? 'Informe o código da marca para acessar seu programa.'
              : display ?? widget.destination.slug!,
          textAlign: TextAlign.center,
          style: const TextStyle(color: muted, fontSize: 15),
        ),
        const SizedBox(height: 28),
        if (error != null) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xfffff1ef),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              error!,
              style: const TextStyle(color: Color(0xff942b1e)),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (isChoice) ...[
          TextField(
            controller: slug,
            decoration: const InputDecoration(
              labelText: 'Marca',
              hintText: 'ex.: minha-loja',
              prefixIcon: Icon(Icons.storefront_outlined),
            ),
            textInputAction: TextInputAction.go,
            onSubmitted: (_) => _choose(),
          ),
          const SizedBox(height: 14),
          FilledButton(onPressed: _choose, child: const Text('Continuar')),
        ] else if (brand == null && error != null) ...[
          FilledButton(onPressed: _load, child: const Text('Tentar novamente')),
        ] else if (registration) ...[
          TextField(
            controller: name,
            onChanged: (_) => setState(() => {}),
            decoration: const InputDecoration(
              labelText: 'Seu nome',
              prefixIcon: Icon(Icons.person_outline),
            ),
            maxLength: 120,
          ),
          const SizedBox(height: 8),
          TextField(
            controller: email,
            onChanged: (_) => setState(() => {}),
            decoration: const InputDecoration(
              labelText: 'E-mail',
              prefixIcon: Icon(Icons.mail_outline),
            ),
            keyboardType: TextInputType.emailAddress,
          ),
          const SizedBox(height: 8),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: accept,
            onChanged: (v) => setState(() => accept = v ?? false),
            title: const Text(
              'Li que esta é uma preparação e não uma inscrição enviada.',
              style: TextStyle(fontSize: 13),
            ),
          ),
          const Text(
            'O envio real e a aprovação da marca aguardam homologação. Seus dados não serão enviados neste formulário.',
            style: TextStyle(fontSize: 12, color: muted),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed:
                accept &&
                    name.text.trim().isNotEmpty &&
                    email.text.contains('@')
                ? () {
                    setState(() => error = null);
                    showDialog<void>(
                      context: context,
                      builder: (c) => AlertDialog(
                        title: const Text('Candidatura revisada'),
                        content: const Text(
                          'O formulário está pronto para homologação. Nenhuma conta foi criada e nenhum dado foi enviado.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(c),
                            child: const Text('Entendi'),
                          ),
                        ],
                      ),
                    );
                  }
                : null,
            child: const Text('Revisar candidatura'),
          ),
          TextButton(
            onPressed: () => setState(() {
              registration = false;
              name.clear();
              email.clear();
              accept = false;
              error = null;
            }),
            child: const Text('Já tenho conta'),
          ),
        ] else ...[
          TextField(
            controller: email,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(
              labelText: 'E-mail',
              prefixIcon: Icon(Icons.mail_outline),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: password,
            obscureText: hidden,
            autofillHints: const [AutofillHints.password],
            decoration: InputDecoration(
              labelText: 'Senha',
              prefixIcon: const Icon(Icons.lock_outline),
              suffixIcon: IconButton(
                tooltip: hidden ? 'Mostrar senha' : 'Ocultar senha',
                onPressed: () => setState(() => hidden = !hidden),
                icon: Icon(
                  hidden
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
            ),
            onSubmitted: (_) => _login(),
          ),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: busy ? null : _login,
            child: busy
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Entrar no programa'),
          ),
          if (allowRegister)
            TextButton(
              onPressed: busy
                  ? null
                  : () => setState(() {
                      registration = true;
                      password.clear();
                      error = null;
                    }),
              child: const Text('Quero ser afiliado'),
            ),
        ],
        if (!isChoice) ...[
          const SizedBox(height: 8),
          TextButton(
            onPressed: busy
                ? null
                : () => Navigator.pushReplacementNamed(
                    context,
                    '/central-afiliado',
                  ),
            child: const Text('Trocar de marca'),
          ),
        ],
        if (isChoice || brand != null)
          MainPwaInstall(
            readState: () =>
                affiliateInstallState(widget.destination.slug ?? '~portal'),
            prompt: () =>
                promptAffiliateInstall(widget.destination.slug ?? '~portal'),
          ),
        const SizedBox(height: 20),
        const Text(
          'Sessão independente da organização • Acesso protegido',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: muted),
        ),
      ],
    );
  }

  void _choose() {
    final v = slug.text.trim().toLowerCase();
    if (!AffiliatePortalDestination.validSlug(v)) {
      setState(() => error = 'Informe um código de marca válido.');
      return;
    }
    Navigator.pushReplacementNamed(context, '/central-afiliado/$v');
  }

  @override
  Widget build(BuildContext context) {
    if (session != null) {
      return AffiliatePortalShell(
        destination: widget.destination,
        session: session!,
        api: widget.auth.scoped(session!),
        logout: _logout,
      );
    }
    if (loading) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(strokeWidth: 2),
              SizedBox(height: 16),
              Text('Preparando seu programa…'),
            ],
          ),
        ),
      );
    }
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (c, b) {
            final wide = b.maxWidth >= 1000;
            final form = Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(28),
                  child: AutofillGroup(
                    child: Container(
                      padding: EdgeInsets.all(wide ? 20 : 4),
                      child: _form(c),
                    ),
                  ),
                ),
              ),
            );
            if (!wide) return form;
            return Row(
              children: [
                Expanded(
                  child: Container(
                    margin: const EdgeInsets.all(18),
                    padding: const EdgeInsets.all(54),
                    decoration: BoxDecoration(
                      color: const Color(0xff0d352b),
                      borderRadius: BorderRadius.circular(32),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Wordmark(dark: true),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xff285445),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: const Text(
                                'SEU NEGÓCIO EM MOVIMENTO',
                                style: TextStyle(
                                  color: Color(0xffb9f5d2),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(height: 28),
                            const Text(
                              'Venda com estratégia.\nCresça com propósito.',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 49,
                                height: 1.12,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -1.8,
                              ),
                            ),
                            const SizedBox(height: 22),
                            const Text(
                              'Suas oportunidades, comissões, campanhas e treinamentos em uma só central.',
                              style: TextStyle(
                                color: Color(0xffc2e2d0),
                                fontSize: 18,
                                height: 1.5,
                              ),
                            ),
                          ],
                        ),
                        const Wrap(
                          spacing: 12,
                          runSpacing: 10,
                          children: [
                            _HeroTag(Icons.track_changes, 'Oportunidades'),
                            _HeroTag(Icons.wallet_outlined, 'Carteira'),
                            _HeroTag(Icons.campaign_outlined, 'Divulgação'),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(child: form),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _HeroTag extends StatelessWidget {
  const _HeroTag(this.icon, this.text);
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      border: Border.all(color: const Color(0xff43806d)),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: const Color(0xffb9f5d2), size: 17),
        const SizedBox(width: 6),
        Text(text, style: const TextStyle(color: Colors.white, fontSize: 12)),
      ],
    ),
  );
}

class AffiliateReferralEntry extends StatefulWidget {
  const AffiliateReferralEntry({
    super.key,
    required this.code,
    required this.auth,
  });
  final String code;
  final AffiliatePortalAuth auth;
  @override
  State<AffiliateReferralEntry> createState() => _AffiliateReferralEntryState();
}

class _AffiliateReferralEntryState extends State<AffiliateReferralEntry> {
  String? error;
  @override
  void initState() {
    super.initState();
    _resolve();
  }

  Future<void> _resolve() async {
    setState(() => error = null);
    try {
      final result = await widget.auth.referral(widget.code);
      final slug = result['store_slug'], ref = result['ref'];
      final coupon = result['cupom'];
      if (slug is! String ||
          ref is! String ||
          !AffiliatePortalDestination.validSlug(slug) ||
          !AffiliatePortalDestination.validRef(ref) ||
          (coupon != null &&
              (coupon is! String ||
                  !AffiliatePortalDestination.validRef(coupon) ||
                  coupon.length > 60))) {
        throw const ApiFailure('Link inválido.');
      }
      if (mounted) {
        Navigator.pushReplacementNamed(
          context,
          Uri(
            path: '/vitrine/$slug',
            queryParameters: {
              'ref': ref,
              if (coupon is String) 'cupom': coupon,
            },
          ).toString(),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e is ApiFailure ? e.message : 'Link não disponível.',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Wordmark(),
            const SizedBox(height: 28),
            if (error == null) ...[
              const CircularProgressIndicator(strokeWidth: 2),
              const SizedBox(height: 14),
              const Text('Abrindo indicação…'),
            ] else ...[
              Text(error!, textAlign: TextAlign.center),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: _resolve,
                child: const Text('Tentar novamente'),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

class AffiliatePortalShell extends StatefulWidget {
  const AffiliatePortalShell({
    super.key,
    required this.destination,
    required this.session,
    required this.api,
    required this.logout,
  });
  final AffiliatePortalDestination destination;
  final AffiliatePortalSession session;
  final AffiliatePortalApi api;
  final VoidCallback logout;
  @override
  State<AffiliatePortalShell> createState() => _AffiliatePortalShellState();
}

class _AffiliatePortalShellState extends State<AffiliatePortalShell> {
  bool compact = false;
  String get route => widget.destination.route;
  String get base => '/central-afiliado/${widget.session.slug}/painel';
  void navigate(String value) {
    final u = Uri.tryParse(value);
    if (u == null || u.hasAuthority || u.hasScheme) return;
    final clean = value.replaceFirst(RegExp(r'^/+'), '');
    final d = AffiliatePortalDestination.parse(
      clean.startsWith('central-afiliado/') ? '/$clean' : '$base/$clean',
    );
    if (d == null || d.slug != widget.session.slug || !d.panel) return;
    if (d.navigationPath == widget.destination.navigationPath) return;
    Navigator.pushReplacementNamed(context, d.navigationPath);
  }

  Widget get content {
    final focus = widget.destination.focus, detail = widget.destination.detail;
    if ([
      'resumo',
      'vendas',
      'comissoes',
      'pagamentos',
      'saques',
    ].contains(route)) {
      return AffiliateCommercePage(
        api: widget.api,
        route: route,
        navigate: navigate,
        focus: focus,
        detail: detail,
      );
    }
    if (['oportunidades', 'contatos', 'clientes'].contains(route)) {
      return AffiliateOpportunityPage(
        api: widget.api,
        route: route,
        navigate: navigate,
        focus: focus,
        detail: detail,
      );
    }
    if (['atendimento', 'ao-vivo'].contains(route)) {
      return AffiliateAttendancePage(
        api: widget.api,
        route: route,
        navigate: navigate,
        focus: focus,
        detail: detail,
      );
    }
    if (['divulgacao', 'materiais', 'links', 'produtos'].contains(route)) {
      return AffiliatePromotionPage(
        api: widget.api,
        route: route,
        navigate: navigate,
        focus: focus,
        detail: detail,
      );
    }
    if (['mercado', 'aprendizado', 'ranking', 'onboarding'].contains(route)) {
      return AffiliateGrowthPage(
        api: widget.api,
        route: route,
        navigate: navigate,
        focus: focus,
        detail: detail,
      );
    }
    return AffiliateIdentityPage(
      api: widget.api,
      route: route,
      navigate: navigate,
      focus: focus,
      detail: detail,
    );
  }

  Widget _menu({required bool narrow, bool modal = false}) {
    return ListView(
      padding: EdgeInsets.fromLTRB(narrow ? 8 : 12, 12, narrow ? 8 : 12, 20),
      children: [
        if (!narrow) ...[
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              'CENTRAL DO AFILIADO',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 11,
                color: muted,
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        for (final group in _groups.entries) ...[
          if (!narrow)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 8, 5),
              child: Text(
                group.key,
                style: const TextStyle(
                  fontSize: 11,
                  color: muted,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          for (final key in group.value)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Material(
                color: route == key
                    ? const Color(0xffe5f4ed)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    if (modal) Navigator.pop(context);
                    navigate(key);
                  },
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: narrow ? 6 : 12,
                      vertical: 12,
                    ),
                    child: narrow
                        ? Tooltip(
                            message: _labels[key]!.$1,
                            child: Icon(
                              _labels[key]!.$2,
                              color: route == key ? portalAccent : muted,
                              size: 22,
                            ),
                          )
                        : Row(
                            children: [
                              Icon(
                                _labels[key]!.$2,
                                size: 20,
                                color: route == key ? portalAccent : muted,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _labels[key]!.$1,
                                  style: TextStyle(
                                    fontWeight: route == key
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: route == key ? portalAccent : ink,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }

  void _more() => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(c).height * .78,
        child: _menu(narrow: false, modal: true),
      ),
    ),
  );
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (c, b) {
      final mobile = b.maxWidth < 680, wide = b.maxWidth >= 1100;
      final narrow = !wide || compact;
      final selected = route == 'pagamentos' || route == 'saques'
          ? 'comissoes'
          : route;
      final index = _main.indexOf(selected);
      final top = Container(
        color: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            if (!mobile)
              IconButton(
                tooltip: compact ? 'Expandir navegação' : 'Recolher navegação',
                onPressed: wide
                    ? () => setState(() => compact = !compact)
                    : _more,
                icon: const Icon(Icons.menu_open),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.session.brandName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: muted),
                  ),
                  Text(
                    _labels[route]?.$1 ?? 'Central do Afiliado',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -.5,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Notificações',
              onPressed: () => navigate('notificacoes'),
              icon: const Icon(Icons.notifications_outlined),
            ),
            PopupMenuButton<String>(
              tooltip: 'Minha conta',
              onSelected: (v) {
                if (v == 'sair') {
                  widget.logout();
                } else {
                  navigate(v);
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  enabled: false,
                  child: Text(
                    widget.session.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const PopupMenuItem(
                  value: 'perfil',
                  child: Text('Minha conta'),
                ),
                const PopupMenuItem(
                  value: 'sair',
                  child: Text('Sair desta marca'),
                ),
              ],
              child: CircleAvatar(
                backgroundColor: const Color(0xffe4f5eb),
                foregroundColor: portalAccent,
                child: Text(
                  widget.session.displayName.isEmpty
                      ? 'A'
                      : widget.session.displayName.characters.first
                            .toUpperCase(),
                ),
              ),
            ),
          ],
        ),
      );
      return Scaffold(
        body: SafeArea(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!mobile)
                Container(
                  width: narrow ? 70 : 245,
                  color: Colors.white,
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: narrow
                            ? const Icon(
                                Icons.hub_outlined,
                                color: portalAccent,
                                size: 28,
                              )
                            : const Wordmark(size: 24),
                      ),
                      const Divider(height: 1),
                      Expanded(child: _menu(narrow: narrow)),
                      if (!narrow)
                        MainPwaInstall(
                          readState: () =>
                              affiliateInstallState(widget.session.slug),
                          prompt: () =>
                              promptAffiliateInstall(widget.session.slug),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: Column(
                  children: [
                    top,
                    const Divider(height: 1),
                    Expanded(
                      child: Theme(
                        data: leadTheme().copyWith(
                          colorScheme:
                              ColorScheme.fromSeed(
                                seedColor: portalAccent,
                                primary: portalAccent,
                                surface: Colors.white,
                              ).copyWith(
                                primaryContainer: const Color(0xffd9f2e5),
                                secondaryContainer: const Color(0xffeaf2ee),
                                tertiaryContainer: const Color(0xffdceee5),
                                surfaceContainerHighest: const Color(
                                  0xfff3f6f4,
                                ),
                                outline: const Color(0xffd0dad4),
                              ),
                        ),
                        child: content,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: mobile
            ? NavigationBar(
                backgroundColor: Colors.white,
                indicatorColor: const Color(0xffd7f2e4),
                selectedIndex: index < 0 ? 4 : index,
                onDestinationSelected: (i) {
                  if (i == 4) {
                    _more();
                  } else {
                    navigate(_main[i]);
                  }
                },
                destinations: [
                  for (final key in _main)
                    NavigationDestination(
                      icon: Icon(_labels[key]!.$2),
                      label: key == 'oportunidades'
                          ? 'Oportun.'
                          : _labels[key]!.$1,
                    ),
                  const NavigationDestination(
                    icon: Icon(Icons.grid_view_outlined),
                    label: 'Mais',
                  ),
                ],
              )
            : null,
      );
    },
  );
}
