import 'dart:async';
import 'package:flutter/material.dart';
import '../affiliate_portal/api.dart';
import '../affiliate_portal/destination.dart';
import '../backend.dart';
import '../pwa_install.dart';
import '../storefront/install_platform.dart';
import 'api.dart';

const _green = Color(0xff116a48),
    _ink = Color(0xff153e30),
    _muted = Color(0xff61746a),
    _bg = Color(0xfff4f6f4);
const _tabs = {
  'resumo': ('Início', Icons.dashboard_outlined),
  'mercado': ('Mercado', Icons.storefront_outlined),
  'programas': ('Programas', Icons.handshake_outlined),
  'alertas': ('Alertas', Icons.notifications_outlined),
  'perfil': ('Perfil', Icons.person_outline),
};
String _txt(dynamic v, [String fallback = '']) =>
    v is String && v.isNotEmpty ? v : fallback;
PartnerData _obj(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : {};
List<PartnerData> _list(dynamic v) => v is List
    ? v.whereType<Map>().map((x) => Map<String, dynamic>.from(x)).toList()
    : [];
bool _id(String v) => RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(v);
const _statuses = {
  'active': 'Ativo',
  'approved': 'Aprovado',
  'pre_approved': 'Pré-aprovado',
  'pending_application': 'Em análise',
  'onboarding': 'A concluir',
  'rejected': 'Não aprovado',
  'suspended': 'Suspenso',
  'blocked': 'Bloqueado',
  'revoked': 'Revogado',
  'inactive': 'Inativo',
  'withdrawn': 'Retirado',
  'pending': 'Pendente',
  'completed': 'Concluído',
  'done': 'Concluído',
};
String stateLabel(dynamic v) => _statuses[_txt(v)] ?? 'Não confirmado';
String _money(dynamic v) =>
    v == null ? '—' : 'R\$ ${v.toString().replaceAll('.', ',')}';
String _commission(PartnerData p) {
  final v = _txt(p['commission_value']);
  return switch (p['commission_mode']) {
    'percentage' => '$v%',
    'fixed' || 'fixed_per_sale' || 'fixed_per_order' => '${_money(v)}/pedido',
    'per_kg' || 'fixed_per_kg' => '${_money(v)}/kg',
    'per_unit' || 'fixed_per_unit' => '${_money(v)}/un.',
    _ => 'Não confirmado',
  };
}

class PartnersDestination {
  const PartnersDestination(
    this.kind, {
    this.ref,
    this.suffix = '',
    this.invite = false,
  });
  final String kind;
  final String? ref;
  final String suffix;
  final bool invite;
  static PartnersDestination? parse(String? route) {
    if (route == null) return null;
    final u = Uri.tryParse(route);
    if (u == null || u.hasScheme || u.hasAuthority || u.hasFragment) {
      return null;
    }
    final p = u.pathSegments.where((v) => v.isNotEmpty).toList();
    if (p.isEmpty || p.first != 'parceiros') return null;
    if (p.length == 1) {
      return PartnersDestination(
        'landing',
        invite: u.queryParameters.containsKey('invite'),
      );
    }
    if (p.length == 2 && p[1] == 'entrar') {
      return const PartnersDestination('login');
    }
    if (p.length < 2 || p[1] != 'painel') return null;
    if (p.length == 2) return const PartnersDestination('resumo');
    if (p.length == 3 && _tabs.containsKey(p[2])) {
      return PartnersDestination(p[2]);
    }
    if (p.length == 4 &&
        ['mercado', 'onboarding'].contains(p[2]) &&
        _id(p[3])) {
      return PartnersDestination(
        p[2] == 'mercado' ? 'program' : 'onboarding',
        ref: p[3],
      );
    }
    if (p.length >= 4 &&
        p[2] == 'programa' &&
        RegExp(r'^[a-z0-9_-]{1,100}$').hasMatch(p[3])) {
      final sub = p.length > 4 ? p.skip(4).toList() : ['painel'];
      if (sub.first != 'painel' || sub.any((x) => !_id(x))) return null;
      final candidate = Uri(
        path: '/central-afiliado/${p[3]}/${sub.join('/')}',
        queryParameters: u.queryParameters,
      ).toString();
      final scoped = AffiliatePortalDestination.parse(candidate);
      if (scoped == null) return null;
      return PartnersDestination(
        'workspace',
        ref: p[3],
        suffix: scoped.navigationPath,
      );
    }
    return null;
  }

  String get path => switch (kind) {
    'landing' => '/parceiros',
    'login' => '/parceiros/entrar',
    'program' => '/parceiros/painel/mercado/$ref',
    'onboarding' => '/parceiros/painel/onboarding/$ref',
    'workspace' =>
      '/parceiros/painel/programa/$ref${suffix.substring('/central-afiliado/$ref'.length)}',
    'resumo' => '/parceiros/painel',
    _ => '/parceiros/painel/$kind',
  };
  String get nav => kind == 'program'
      ? 'mercado'
      : kind == 'onboarding' || kind == 'workspace'
      ? 'programas'
      : kind;
}

Route<dynamic>? partnersPortalRoute(
  RouteSettings settings, {
  PartnersPortalApi? api,
  PartnersPortalStore? store,
  AffiliatePortalStore? affiliateStore,
}) {
  final d = PartnersDestination.parse(settings.name);
  if (d == null) return null;
  return MaterialPageRoute(
    settings: RouteSettings(name: d.path),
    builder: (_) => PartnersPortalEntry(
      destination: d,
      api: api ?? HttpPartnersPortalApi(),
      store: store ?? const SecurePartnersPortalStore(),
      affiliateStore: affiliateStore ?? const SecureAffiliatePortalStore(),
    ),
  );
}

class PartnersPortalEntry extends StatefulWidget {
  const PartnersPortalEntry({
    required this.destination,
    required this.api,
    required this.store,
    required this.affiliateStore,
    super.key,
  });
  final PartnersDestination destination;
  final PartnersPortalApi api;
  final PartnersPortalStore store;
  final AffiliatePortalStore affiliateStore;
  @override
  State<PartnersPortalEntry> createState() => _PartnersPortalEntryState();
}

class _PartnersPortalEntryState extends State<PartnersPortalEntry> {
  String? token, error;
  PartnerData? profile, data;
  bool loading = true, busy = false, hidden = true;
  int epoch = 0;
  final email = TextEditingController(),
      password = TextEditingController(),
      search = TextEditingController();
  late PartnersDestination dest = widget.destination;
  PartnersDestination? resume;
  @override
  void initState() {
    super.initState();
    unawaited(bootstrap());
  }

  @override
  void dispose() {
    epoch++;
    email.dispose();
    password.dispose();
    search.dispose();
    super.dispose();
  }

  Future<void> bootstrap() async {
    if (dest.kind == 'landing' || dest.kind == 'login') {
      setState(() => loading = false);
      return;
    }
    try {
      token = await widget.store.read();
      if (token == null) {
        if (mounted) {
          setState(() {
            resume = dest;
            dest = const PartnersDestination('login');
          });
        }
        return;
      }
      final r = await widget.api.get(token!, '/session');
      if (r['credential_type'] != 'parceiro_native') {
        throw const ApiFailure('Sessão inválida.', status: 401);
      }
      profile = _obj(r['profile']);
      await load();
    } catch (e) {
      if (e is ApiFailure && e.invalidSession) {
        await widget.store.clear();
        token = null;
        if (mounted) {
          setState(() {
            resume = dest;
            dest = const PartnersDestination('login');
          });
        }
      } else if (mounted) {
        setState(
          () => error = e is ApiFailure ? e.message : 'Sessão indisponível.',
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> login() async {
    if (busy || email.text.trim().isEmpty || password.text.isEmpty) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final x = await widget.api.login(email.text, password.text);
      if (x['credential_type'] != 'parceiro_native' || x['token'] is! String) {
        throw const ApiFailure('Credencial inválida.');
      }
      token = x['token'];
      profile = _obj(x['profile']);
      await widget.store.write(token!);
      password.clear();
      email.clear();
      if (!mounted) return;
      final next = resume;
      resume = null;
      go(next?.kind ?? 'resumo', ref: next?.ref, suffix: next?.suffix ?? '');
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

  void go(String kind, {String? ref, String suffix = ''}) {
    setState(() {
      dest = PartnersDestination(kind, ref: ref, suffix: suffix);
      data = null;
      error = null;
      search.clear();
    });
    unawaited(load());
  }

  Future<void> load() async {
    if (token == null || ['landing', 'login'].contains(dest.kind)) return;
    final e = ++epoch;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final path = switch (dest.kind) {
        'resumo' => '/dashboard',
        'programas' || 'workspace' => '/memberships',
        'mercado' => '/marketplace',
        'program' => '/program/${dest.ref}',
        'onboarding' => '/onboarding/${dest.ref}',
        'alertas' => '/alerts',
        'perfil' => '/session',
        _ => '/dashboard',
      };
      final x = await widget.api.get(
        token!,
        path,
        query: dest.kind == 'mercado' && search.text.trim().isNotEmpty
            ? {'q': search.text.trim()}
            : null,
      );
      if (!mounted || e != epoch) return;
      setState(() => data = x);
    } catch (e2) {
      if (mounted && e == epoch) {
        setState(
          () =>
              error = e2 is ApiFailure ? e2.message : 'Consulta indisponível.',
        );
      }
    } finally {
      if (mounted && e == epoch) setState(() => loading = false);
    }
  }

  Future<void> logout() async {
    epoch++;
    await widget.store.clear();
    if (!mounted) return;
    setState(() {
      token = null;
      resume = null;
      profile = null;
      data = null;
      dest = const PartnersDestination('login');
      error = null;
      loading = false;
    });
  }

  Future<void> enter(PartnerData m, {String suffix = ''}) async {
    if (busy || token == null || m['can_enter'] != true) return;
    final slug = _txt(m['brand_slug']);
    if (!RegExp(r'^[a-z0-9_-]{1,100}$').hasMatch(slug)) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Abrir ambiente do programa?'),
        content: Text(
          'Emitir uma credencial separada para ${_txt(m['brand_name'])}. Sua conta global continua independente.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Abrir programa'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() => busy = true);
    try {
      final s = await widget.api.enter(token!, slug);
      if (s.slug != slug || s.brandId != m['brand_id'] || s.token == token) {
        throw const ApiFailure('Vínculo do programa não confirmado.');
      }
      await widget.affiliateStore.write(s);
      if (!mounted) return;
      Navigator.pushNamed(
        context,
        suffix.isEmpty ? '/central-afiliado/$slug/painel' : suffix,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is ApiFailure
                  ? e.message
                  : 'Não foi possível abrir o programa.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget card(Widget child, {Color color = Colors.white}) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: color,
      border: Border.all(color: const Color(0xffdce5df)),
      borderRadius: BorderRadius.circular(18),
    ),
    child: child,
  );
  Widget title(String label, String sub) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: const TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w800,
          color: _ink,
        ),
      ),
      const SizedBox(height: 7),
      Text(sub, style: const TextStyle(color: _muted, height: 1.4)),
    ],
  );
  Widget chip(String label) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: const Color(0xffe6f2e9),
      borderRadius: BorderRadius.circular(18),
    ),
    child: Text(
      label,
      style: const TextStyle(
        color: _green,
        fontWeight: FontWeight.w600,
        fontSize: 12,
      ),
    ),
  );
  Widget metric(String label, String val, IconData icon) => card(
    Row(
      children: [
        Icon(icon, color: _green, size: 28),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                val,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 20,
                  color: _ink,
                ),
              ),
              Text(label, style: const TextStyle(color: _muted, fontSize: 12)),
            ],
          ),
        ),
      ],
    ),
  );
  Widget grid(List<Widget> items, double width) => LayoutBuilder(
    builder: (_, c) {
      final n = c.maxWidth >= 1020
          ? 3
          : c.maxWidth >= 620
          ? 2
          : 1;
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final x in items)
            SizedBox(width: (c.maxWidth - (n - 1) * 12) / n, child: x),
        ],
      );
    },
  );
  Widget landing(double width) => SingleChildScrollView(
    padding: EdgeInsets.all(width < 500 ? 24 : 48),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1200),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.hub_outlined, color: _green, size: 32),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'LeadCapture Parceiros',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      color: _ink,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () =>
                      setState(() => dest = const PartnersDestination('login')),
                  child: const Text('Entrar'),
                ),
              ],
            ),
            const SizedBox(height: 40),
            Container(
              width: double.infinity,
              padding: EdgeInsets.all(width < 500 ? 24 : 42),
              decoration: BoxDecoration(
                color: _ink,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'UMA CONTA. VÁRIOS PROGRAMAS.',
                    style: TextStyle(
                      color: Color(0xffa7dcc0),
                      letterSpacing: 1.2,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Conecte oportunidades\na novos negócios.',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: width < 500 ? 34 : 48,
                      fontWeight: FontWeight.w800,
                      height: 1.08,
                    ),
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    'Encontre programas, acompanhe sua evolução e acesse cada organização com a credencial correta.',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 16,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 25),
                  FilledButton.icon(
                    onPressed: () => setState(
                      () => dest = const PartnersDestination('login'),
                    ),
                    icon: const Icon(Icons.arrow_forward),
                    label: const Text('Acessar minha conta'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            grid([
              metric(
                'Programas publicados',
                'Mercado',
                Icons.storefront_outlined,
              ),
              metric(
                'Vínculos e etapas',
                'Programas',
                Icons.handshake_outlined,
              ),
              metric(
                'Registros da rede',
                'Resultados',
                Icons.insights_outlined,
              ),
            ], width),
            const SizedBox(height: 20),
            MainPwaInstall(
              readState: () => affiliateInstallState('~partners'),
              prompt: () => promptAffiliateInstall('~partners'),
            ),
            card(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Já tem uma conta?',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: _ink,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Sua identidade global é independente de uma organização. Cadastros e aceites de convite exigem homologação separada.',
                  ),
                  if (dest.invite)
                    const Text(
                      'Convite recebido, não aceito automaticamente.',
                      style: TextStyle(
                        color: _green,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
  Widget loginPage(double width) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: card(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(Icons.hub_outlined, color: _green, size: 50),
              const SizedBox(height: 18),
              const Text(
                'Entre na sua conta global',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Acesse todos os seus programas em um só lugar.',
                textAlign: TextAlign.center,
                style: TextStyle(color: _muted),
              ),
              const SizedBox(height: 28),
              TextField(
                controller: email,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                decoration: const InputDecoration(
                  labelText: 'E-mail',
                  prefixIcon: Icon(Icons.mail_outline),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: password,
                obscureText: hidden,
                autofillHints: const [AutofillHints.password],
                onSubmitted: (_) => login(),
                decoration: InputDecoration(
                  labelText: 'Senha',
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: IconButton(
                    onPressed: () => setState(() => hidden = !hidden),
                    icon: Icon(
                      hidden
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 12),
                Text(error!, style: const TextStyle(color: Colors.red)),
              ],
              const SizedBox(height: 24),
              FilledButton(
                onPressed: busy ? null : login,
                child: Text(busy ? 'Entrando…' : 'Entrar'),
              ),
              TextButton(
                onPressed: busy
                    ? null
                    : () => setState(
                        () => dest = const PartnersDestination('landing'),
                      ),
                child: const Text('Voltar'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  Widget programTile(PartnerData p) => card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const CircleAvatar(
              backgroundColor: Color(0xffe5f2e9),
              foregroundColor: _green,
              child: Icon(Icons.storefront_outlined),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _txt(p['name'], 'Programa'),
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: _ink,
                    ),
                  ),
                  Text(
                    _txt(p['brand_name']),
                    style: const TextStyle(color: _muted),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        chip('Comissão ${_commission(p)}'),
        const SizedBox(height: 12),
        Text(
          _txt(p['description'], 'Descrição não informada'),
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: _muted),
        ),
        const SizedBox(height: 12),
        OutlinedButton(
          onPressed: () => go('program', ref: _txt(p['id'])),
          child: const Text('Conhecer programa'),
        ),
      ],
    ),
  );
  Widget memberTile(PartnerData m, {String suffix = ''}) => card(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.handshake_outlined, color: _green, size: 30),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _txt(m['program_name'], 'Programa'),
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(_txt(m['brand_name']), style: const TextStyle(color: _muted)),
        const SizedBox(height: 12),
        chip(stateLabel(m['status'])),
        const SizedBox(height: 12),
        if (m['enrollment_id'] != null)
          TextButton(
            onPressed: () => go('onboarding', ref: _txt(m['enrollment_id'])),
            child: const Text('Ver etapas'),
          ),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: m['can_enter'] == true && !busy
                ? () => enter(m, suffix: suffix)
                : null,
            child: Text(
              m['can_enter'] == true
                  ? 'Abrir programa'
                  : 'Acesso ainda não liberado',
            ),
          ),
        ),
      ],
    ),
  );
  Widget content(double width) {
    final d = data ?? {};
    if (loading) {
      return Column(
        children: [
          const LinearProgressIndicator(),
          const SizedBox(height: 18),
          for (var i = 0; i < 3; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: card(
                Container(height: 60, color: const Color(0xffeaf0eb)),
              ),
            ),
        ],
      );
    }
    if (error != null) {
      return card(
        Column(
          children: [
            Text(error!),
            TextButton(
              onPressed: token == null ? bootstrap : load,
              child: const Text('Tentar novamente'),
            ),
          ],
        ),
      );
    }
    switch (dest.kind) {
      case 'resumo':
        final s = _obj(d['sales']);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            title(
              'Olá, ${_txt(profile?['display_name'], 'parceiro')}',
              'Seu panorama em todas as organizações.',
            ),
            const SizedBox(height: 20),
            grid([
              metric(
                'Vendas registradas',
                s['sales']?.toString() ?? '—',
                Icons.shopping_bag_outlined,
              ),
              metric(
                'Pedidos registrados',
                _money(s['recorded_order_total']),
                Icons.insights_outlined,
              ),
              metric(
                'Comissão registrada',
                _money(s['recorded_commission']),
                Icons.account_balance_wallet_outlined,
              ),
            ], width),
            const SizedBox(height: 8),
            const Text(
              'Valores registrados; não representam pagamento conciliado.',
              style: TextStyle(color: _muted, fontSize: 12),
            ),
            const SizedBox(height: 24),
            title(
              'Seus programas',
              'Entre no ambiente autorizado de cada organização.',
            ),
            const SizedBox(height: 14),
            grid(
              _list(d['memberships']).map((m) => memberTile(m)).toList(),
              width,
            ),
            if (_list(d['memberships']).isEmpty)
              card(const Text('Nenhum vínculo registrado.')),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => go('mercado'),
              child: const Text('Explorar mercado'),
            ),
          ],
        );
      case 'mercado':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            title(
              'Mercado de programas',
              'Somente programas publicados e disponíveis.',
            ),
            const SizedBox(height: 20),
            TextField(
              controller: search,
              onSubmitted: (_) => load(),
              decoration: InputDecoration(
                labelText: 'Buscar programa ou organização',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  onPressed: load,
                  icon: const Icon(Icons.arrow_forward),
                ),
              ),
            ),
            const SizedBox(height: 20),
            grid(_list(d['items']).map(programTile).toList(), width),
            if (_list(d['items']).isEmpty)
              card(const Text('Nenhum programa nesta busca.')),
          ],
        );
      case 'program':
        final p = _obj(d['program']);
        final m = _obj(d['membership']);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextButton.icon(
              onPressed: () => go('mercado'),
              icon: const Icon(Icons.arrow_back),
              label: const Text('Mercado'),
            ),
            title(_txt(p['name'], 'Programa'), _txt(p['brand_name'])),
            const SizedBox(height: 20),
            grid([
              metric('Comissão', _commission(p), Icons.payments_outlined),
              metric(
                'Cookie',
                "${p['cookie_days'] ?? '—'} dias",
                Icons.schedule,
              ),
              metric(
                'Saque mínimo',
                _money(p['min_withdrawal']),
                Icons.account_balance_wallet_outlined,
              ),
            ], width),
            const SizedBox(height: 16),
            card(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Sobre o programa',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: _ink,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(_txt(p['description'], 'Descrição não informada.')),
                  const SizedBox(height: 14),
                  const Text(
                    'Candidatura não ativada nesta homologação. Nenhuma inscrição será criada.',
                  ),
                ],
              ),
            ),
            if (m.isNotEmpty) ...[const SizedBox(height: 12), memberTile(m)],
          ],
        );
      case 'programas':
      case 'workspace':
        final m = _list(d['items'])
            .where(
              (x) => dest.kind != 'workspace' || x['brand_slug'] == dest.ref,
            )
            .toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            title(
              dest.kind == 'workspace'
                  ? 'Acesso ao programa'
                  : 'Meus programas',
              'Acompanhe os estados e etapas de cada vínculo.',
            ),
            const SizedBox(height: 18),
            grid(
              m
                  .map(
                    (x) => memberTile(
                      x,
                      suffix: dest.kind == 'workspace' ? dest.suffix : '',
                    ),
                  )
                  .toList(),
              width,
            ),
            if (m.isEmpty)
              card(const Text('Nenhum vínculo confirmado neste escopo.')),
          ],
        );
      case 'onboarding':
        final e = _obj(d['enrollment']);
        final steps = [..._list(d['steps']), ..._list(d['training'])];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextButton.icon(
              onPressed: () => go('programas'),
              icon: const Icon(Icons.arrow_back),
              label: const Text('Meus programas'),
            ),
            title(
              _txt(e['program_name'], 'Primeiros passos'),
              'Etapas e treinamentos registrados.',
            ),
            const SizedBox(height: 16),
            card(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  chip(stateLabel(e['status'])),
                  const SizedBox(height: 12),
                  Text(
                    '${steps.where((x) => ['completed', 'done'].contains(x['status'])).length} de ${steps.length} registros concluídos',
                  ),
                  const SizedBox(height: 10),
                  LinearProgressIndicator(
                    value: steps.isEmpty
                        ? 0
                        : steps
                                  .where(
                                    (x) => [
                                      'completed',
                                      'done',
                                    ].contains(x['status']),
                                  )
                                  .length /
                              steps.length,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Concluir etapas, aceitar termos e desbloquear recursos exigem homologação separada.',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            for (final s in steps)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: card(
                  Row(
                    children: [
                      Icon(
                        ['completed', 'done'].contains(s['status'])
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        color: _green,
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: Text(_txt(s['title'], 'Etapa'))),
                      chip(s['required'] == true ? 'Obrigatória' : 'Opcional'),
                    ],
                  ),
                ),
              ),
            if (steps.isEmpty) card(const Text('Nenhuma etapa registrada.')),
          ],
        );
      case 'alertas':
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            title(
              'Alertas da rede',
              'Notificações das suas organizações, sem conteúdo privado de terceiros.',
            ),
            const SizedBox(height: 18),
            for (final a in _list(d['items']))
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: card(
                  Row(
                    children: [
                      Icon(
                        a['read'] == true
                            ? Icons.notifications_none
                            : Icons.notifications_active_outlined,
                        color: _green,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _txt(a['brand_name'], 'Organização'),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                color: _ink,
                              ),
                            ),
                            Text(
                              _txt(
                                a['type'],
                                'Alerta operacional',
                              ).replaceAll('_', ' '),
                              style: const TextStyle(color: _muted),
                            ),
                          ],
                        ),
                      ),
                      chip(a['read'] == true ? 'Lido' : 'Novo'),
                    ],
                  ),
                ),
              ),
            if (_list(d['items']).isEmpty) card(const Text('Nenhum alerta.')),
            const SizedBox(height: 8),
            const Text(
              'Leitura não altera o registro original.',
              style: TextStyle(color: _muted),
            ),
          ],
        );
      case 'perfil':
        final p = _obj(d['profile']);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            title(
              'Minha conta global',
              'Dados de cada programa são administrados separadamente.',
            ),
            const SizedBox(height: 18),
            card(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const CircleAvatar(
                        radius: 28,
                        child: Icon(Icons.person_outline),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          _txt(p['display_name'], 'Parceiro'),
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 20,
                            color: _ink,
                          ),
                        ),
                      ),
                      chip('Ativo'),
                    ],
                  ),
                  const Divider(height: 32),
                  for (final x in {
                    'Telefone': p['phone_set'],
                    'Documento': p['document_set'],
                    'Chave Pix': p['pix_set'],
                  }.entries)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(x.key),
                      trailing: chip(
                        x.value == true ? 'Registrado' : 'Não informado',
                      ),
                    ),
                  const Text(
                    'Por segurança, valores pessoais não são exibidos ou sincronizados. Alterações de perfil, Pix e conta ainda não ativadas.',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            OutlinedButton.icon(
              onPressed: logout,
              icon: const Icon(Icons.logout),
              label: const Text('Sair da conta global'),
            ),
          ],
        );
      default:
        return const SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final w = c.maxWidth;
      if (dest.kind == 'landing') {
        return Scaffold(
          backgroundColor: _bg,
          body: SafeArea(child: landing(w)),
        );
      }
      if (dest.kind == 'login') {
        return Scaffold(
          backgroundColor: _bg,
          body: SafeArea(child: loginPage(w)),
        );
      }
      if (token == null && loading) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }
      final desktop = w >= 1000, tablet = w >= 660 && !desktop;
      final nav = NavigationRail(
        extended: desktop,
        minExtendedWidth: 210,
        selectedIndex: _tabs.keys.toList().indexOf(dest.nav).clamp(0, 4),
        onDestinationSelected: (i) => go(_tabs.keys.elementAt(i)),
        leading: const Padding(
          padding: EdgeInsets.symmetric(vertical: 14),
          child: Icon(Icons.hub_outlined, color: _green, size: 34),
        ),
        destinations: _tabs.values
            .map(
              (v) => NavigationRailDestination(
                icon: Icon(v.$2),
                label: Text(v.$1),
              ),
            )
            .toList(),
      );
      return Scaffold(
        backgroundColor: _bg,
        appBar: AppBar(
          title: const Text('LeadCapture Parceiros'),
          actions: [
            IconButton(
              onPressed: loading ? null : load,
              tooltip: 'Atualizar',
              icon: const Icon(Icons.refresh),
            ),
            IconButton(
              onPressed: logout,
              tooltip: 'Sair da conta global',
              icon: const Icon(Icons.logout),
            ),
          ],
        ),
        body: Row(
          children: [
            if (desktop || tablet) nav,
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.all(w < 500 ? 16 : 28),
                child: content(w),
              ),
            ),
          ],
        ),
        bottomNavigationBar: desktop || tablet
            ? null
            : NavigationBar(
                selectedIndex: _tabs.keys
                    .toList()
                    .indexOf(dest.nav)
                    .clamp(0, 4),
                onDestinationSelected: (i) => go(_tabs.keys.elementAt(i)),
                destinations: _tabs.values
                    .map(
                      (v) =>
                          NavigationDestination(icon: Icon(v.$2), label: v.$1),
                    )
                    .toList(),
              ),
      );
    },
  );
}
