const affiliatePortalTabs = <String>[
  'resumo',
  'oportunidades',
  'atendimento',
  'ao-vivo',
  'vendas',
  'comissoes',
  'saques',
  'pagamentos',
  'divulgacao',
  'materiais',
  'links',
  'contatos',
  'mercado',
  'notificacoes',
  'clientes',
  'aprendizado',
  'produtos',
  'perfil',
  'conexoes',
  'mensagens',
  'ranking',
  'onboarding',
];

class AffiliatePortalDestination {
  const AffiliatePortalDestination({
    this.slug,
    this.route = 'resumo',
    this.panel = false,
    this.focus,
    this.detail,
    this.referral,
  });
  final String? slug, focus, detail, referral;
  final String route;
  final bool panel;
  static bool validRef(String v) =>
      RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(v);
  static bool validSlug(String v) => RegExp(r'^[a-z0-9_-]{1,100}$').hasMatch(v);
  static AffiliatePortalDestination? parse(String? name) {
    final u = Uri.tryParse(name ?? '');
    if (u == null || u.hasAuthority || u.hasScheme || u.hasFragment) {
      return null;
    }
    final p = u.pathSegments.where((x) => x.isNotEmpty).toList();
    if (p.isEmpty) return null;
    if (p[0] == 'afiliado' && p.length == 2 && validRef(p[1])) {
      return AffiliatePortalDestination(referral: p[1]);
    }
    if (p[0] != 'central-afiliado') return null;
    if (p.length == 1) return const AffiliatePortalDestination();
    if (!validSlug(p[1])) return null;
    if (p.length == 2) return AffiliatePortalDestination(slug: p[1]);
    if (p[2] != 'painel' || p.length > 5) return null;
    final raw = p.length >= 4 ? p[3] : 'resumo';
    final route = switch (raw) {
      'suporte' || 'copiloto' => 'atendimento',
      'materials' => 'materiais',
      'alertas' ||
      'preferencias' ||
      'notificacoes-prefs' ||
      'push' => 'notificacoes',
      'leads' => 'contatos',
      'premios' || 'premiacoes' => 'ranking',
      'financeiro' => 'comissoes',
      _ => raw,
    };
    if (!affiliatePortalTabs.contains(route)) return null;
    if (p.length == 5 && (route != 'onboarding' || !validRef(p[4]))) {
      return null;
    }
    String? focus;
    String? detail;
    if (route == 'oportunidades') {
      final q = u.queryParameters;
      final t = q['tab'];
      detail = switch (t) {
        'tarefas' || 'tasks' => 'tarefas',
        'historico' || 'history' => 'historico',
        _ =>
          q.containsKey('task') || q.containsKey('task_id')
              ? 'tarefas'
              : 'novas',
      };
      final f =
          q['task'] ?? q['task_id'] ?? q['focus'] ?? q['ref'] ?? q['ref_id'];
      if (f != null && validRef(f)) focus = f;
    } else if (route == 'mercado') {
      final enrollment = u.queryParameters['onboarding'];
      if (enrollment != null && validRef(enrollment)) {
        return AffiliatePortalDestination(
          slug: p[1],
          route: 'onboarding',
          panel: true,
          detail: enrollment,
        );
      }
      final f = u.queryParameters['program'];
      if (f != null && validRef(f)) focus = f;
    } else if (route == 'ranking') {
      final f = u.queryParameters['challenge'];
      if (f != null && validRef(f)) {
        focus = f;
      } else if (raw == 'premios' || raw == 'premiacoes')
        focus = 'awards';
    } else if (route == 'contatos') {
      final f =
          u.queryParameters['focus'] ??
          u.queryParameters['ref'] ??
          u.queryParameters['ref_id'];
      if (f != null && validRef(f)) focus = f;
    } else if (route == 'onboarding' && p.length == 5) {
      detail = p[4];
    } else if (route == 'notificacoes' &&
        ['preferencias', 'notificacoes-prefs', 'push'].contains(raw)) {
      detail = 'preferencias';
    }
    return AffiliatePortalDestination(
      slug: p[1],
      route: route,
      panel: true,
      detail: detail,
      focus: focus,
    );
  }

  String get path {
    if (referral != null) return '/afiliado/$referral';
    if (slug == null) return '/central-afiliado';
    if (!panel) return '/central-afiliado/$slug';
    final base = '/central-afiliado/$slug/painel';
    if (route == 'resumo') return base;
    if (route == 'onboarding' && detail != null) {
      return '$base/onboarding/$detail';
    }
    if (route == 'notificacoes' && detail == 'preferencias') {
      return '$base/preferencias';
    }
    return '$base/$route';
  }

  String get navigationPath {
    final q = <String, String>{
      if (route == 'oportunidades' && detail != null && detail != 'novas')
        'tab': detail!,
      if (focus != null)
        (route == 'mercado'
                ? 'program'
                : route == 'ranking'
                ? 'challenge'
                : route == 'oportunidades' && detail == 'tarefas'
                ? 'task'
                : 'focus'):
            focus!,
    };
    return q.isEmpty ? path : Uri(path: path, queryParameters: q).toString();
  }
}
