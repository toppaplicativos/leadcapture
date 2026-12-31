// Central route inventory for the organization. Aliases continue to resolve
// to the canonical native screen; never forward internal navigation to web.
enum OrganizationArea {
  agent,
  social,
  club,
  operations,
  infrastructure,
  generators,
  accountManagement,
  affiliateManagement,
  storeExperience,
}

const organizationTools = <String, OrganizationArea>{
  '/agente': OrganizationArea.agent,
  '/habilidades': OrganizationArea.agent,
  '/atendente': OrganizationArea.agent,
  '/facebook': OrganizationArea.social,
  '/emails': OrganizationArea.social,
  '/clube': OrganizationArea.club,
  '/avaliacoes': OrganizationArea.club,
  '/administrativo': OrganizationArea.operations,
  '/entregas': OrganizationArea.operations,
  '/estoque/acessos': OrganizationArea.operations,
  '/dominio': OrganizationArea.infrastructure,
  '/provedores-ia': OrganizationArea.infrastructure,
  '/video-studio': OrganizationArea.generators,
  '/criativos/avancado': OrganizationArea.generators,
  '/afiliados/gestao': OrganizationArea.affiliateManagement,
  '/loja/experiencia': OrganizationArea.storeExperience,
  '/configuracoes/organizacao': OrganizationArea.accountManagement,
};

const organizationAliases = <String, String>{
  '/admin': '/dashboard',
  '/campanha': '/campanhas',
  '/skills': '/habilidades',
  '/creative': '/criativos',
  '/design': '/loja',
  '/mob': '/entregas',
  // Legacy finance redirected into a separate administrative application.
  // Native organization grants access and exposes the separate finance app.
  '/contabilidade': '/administrativo',
};

const migratedOrganizationPaths = <String>{
  '/assistente',
  '/leads',
  '/busca',
  '/mensagens',
  '/whatsapp',
  '/clientes',
  '/dashboard',
  '/produtos',
  '/estoque',
  '/pedidos',
  '/tirar-pedido',
  '/loja',
  '/pagamentos',
  '/frete',
  '/cupons',
  '/notificacoes',
  '/campanhas',
  '/automacoes',
  '/fluxos',
  '/afiliados',
  '/criativos',
  '/instagram',
  '/configuracoes',
  '/galeria',
  '/privacidade/solicitacoes',
};

String? canonicalOrganizationPath(String raw) {
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      uri.hasScheme ||
      uri.hasAuthority ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.path != raw ||
      !raw.startsWith('/')) {
    return null;
  }
  final p = organizationAliases[raw] ?? raw;
  return migratedOrganizationPaths.contains(p) ||
          organizationTools.containsKey(p)
      ? p
      : null;
}
