import 'package:flutter/material.dart';

class WorkspaceTool {
  const WorkspaceTool(
    this.label,
    this.icon,
    this.path, {
    this.module,
    this.skill,
  });
  final String label, path;
  final String? module, skill;
  final IconData icon;
}

const quickTools = [
  WorkspaceTool(
    'Responder cliente',
    Icons.chat_bubble_outline,
    '/mensagens',
    module: 'whatsapp',
    skill: 'messages.inbox',
  ),
  WorkspaceTool(
    'Prospectar',
    Icons.radar,
    '/busca',
    module: 'prospect_radar',
    skill: 'lead.prospect',
  ),
  WorkspaceTool(
    'Leads',
    Icons.people_outline,
    '/leads',
    module: 'prospect_radar',
    skill: 'crm.leads.table',
  ),
  WorkspaceTool(
    'Pedidos',
    Icons.receipt_long_outlined,
    '/pedidos',
    module: 'catalog',
    skill: 'catalog.orders',
  ),
  WorkspaceTool(
    'Produtos',
    Icons.inventory_2_outlined,
    '/produtos',
    module: 'catalog',
    skill: 'catalog.products',
  ),
];
const toolGroups = <String, List<WorkspaceTool>>{
  'Atender': [
    WorkspaceTool(
      'Mensagens',
      Icons.chat_bubble_outline,
      '/mensagens',
      module: 'whatsapp',
      skill: 'messages.inbox',
    ),
    WorkspaceTool(
      'WhatsApp',
      Icons.phone_in_talk_outlined,
      '/whatsapp',
      module: 'whatsapp',
    ),
    WorkspaceTool(
      'Automações',
      Icons.bolt_outlined,
      '/automacoes',
      module: 'automations',
    ),
    WorkspaceTool(
      'Fluxos',
      Icons.account_tree_outlined,
      '/fluxos',
      module: 'flow_builder',
    ),
    WorkspaceTool('Notificações', Icons.notifications_none, '/notificacoes'),
  ],
  'Captar': [
    WorkspaceTool(
      'Prospecção',
      Icons.radar,
      '/busca',
      module: 'prospect_radar',
      skill: 'lead.prospect',
    ),
    WorkspaceTool(
      'Leads',
      Icons.people_outline,
      '/leads',
      module: 'prospect_radar',
      skill: 'crm.leads.table',
    ),
    WorkspaceTool(
      'Clientes',
      Icons.contacts_outlined,
      '/clientes',
      skill: 'crm.clients.table',
    ),
    WorkspaceTool(
      'Painel',
      Icons.dashboard_outlined,
      '/dashboard',
      skill: 'dashboard.overview',
    ),
  ],
  'Vender': [
    WorkspaceTool(
      'Produtos',
      Icons.inventory_2_outlined,
      '/produtos',
      module: 'catalog',
      skill: 'catalog.products',
    ),
    WorkspaceTool(
      'PDV',
      Icons.add_shopping_cart,
      '/tirar-pedido',
      module: 'catalog',
      skill: 'order.assisted',
    ),
    WorkspaceTool(
      'Pedidos',
      Icons.receipt_long_outlined,
      '/pedidos',
      module: 'catalog',
      skill: 'catalog.orders',
    ),
    WorkspaceTool(
      'Campanhas',
      Icons.campaign_outlined,
      '/campanhas',
      module: 'campaigns',
      skill: 'campaigns.list',
    ),
    WorkspaceTool(
      'Afiliados',
      Icons.handshake_outlined,
      '/afiliados',
      module: 'affiliates',
    ),
    WorkspaceTool(
      'Cupons',
      Icons.local_offer_outlined,
      '/cupons',
      module: 'catalog',
    ),
    WorkspaceTool('Clube', Icons.star_border, '/clube', module: 'catalog'),
    WorkspaceTool(
      'Estoque',
      Icons.inventory_outlined,
      '/estoque',
      module: 'catalog',
    ),
    WorkspaceTool(
      'Frete',
      Icons.local_shipping_outlined,
      '/frete',
      module: 'catalog',
    ),
    WorkspaceTool(
      'Pagamentos',
      Icons.credit_card_outlined,
      '/pagamentos',
      module: 'catalog',
    ),
    WorkspaceTool(
      'Administrativo',
      Icons.business_center_outlined,
      '/administrativo',
    ),
    WorkspaceTool('Entregas', Icons.delivery_dining_outlined, '/entregas'),
  ],
  'Marca': [
    WorkspaceTool(
      'Galeria',
      Icons.photo_library_outlined,
      '/galeria',
      module: 'ai_creatives',
    ),
    WorkspaceTool(
      'Criativos IA',
      Icons.auto_awesome_outlined,
      '/criativos',
      module: 'ai_creatives',
    ),
    WorkspaceTool(
      'Video Studio',
      Icons.video_library_outlined,
      '/video-studio',
      module: 'video_studio',
    ),
    WorkspaceTool(
      'Instagram',
      Icons.camera_alt_outlined,
      '/instagram',
      module: 'instagram',
    ),
    WorkspaceTool('Facebook', Icons.public, '/facebook', module: 'facebook'),
    WorkspaceTool(
      'Loja',
      Icons.storefront_outlined,
      '/loja',
      module: 'catalog',
    ),
  ],
  'Configuração': [
    WorkspaceTool(
      'Agente IA',
      Icons.smart_toy_outlined,
      '/agente',
      module: 'agent_workspace',
    ),
    WorkspaceTool(
      'Habilidades',
      Icons.tune,
      '/habilidades',
      module: 'agent_workspace',
    ),
    WorkspaceTool(
      'Atendente',
      Icons.headset_mic_outlined,
      '/atendente',
      module: 'agent_workspace',
    ),
    WorkspaceTool('Configurações', Icons.settings_outlined, '/configuracoes'),
    WorkspaceTool(
      'Privacidade',
      Icons.shield_outlined,
      '/privacidade/solicitacoes',
    ),
    WorkspaceTool('E-mails', Icons.mail_outline, '/emails'),
    WorkspaceTool(
      'Provedores IA',
      Icons.auto_awesome_outlined,
      '/provedores-ia',
    ),
    WorkspaceTool(
      'Avaliações',
      Icons.star_outline,
      '/avaliacoes',
      module: 'catalog',
    ),
    WorkspaceTool('Domínio', Icons.language, '/dominio', module: 'catalog'),
  ],
};
String? legacyPath(String raw) {
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      uri.hasScheme ||
      uri.hasAuthority ||
      uri.hasQuery ||
      uri.hasFragment ||
      !raw.startsWith('/')) {
    return null;
  }
  const special = {
    '/assistente',
    '/admin',
    '/campanha',
    '/tirar-pedido',
    '/contabilidade',
    '/app-administrativo/painel',
    '/skills',
    '/creative',
    '/design',
    '/criativos/avancado',
    '/estoque/acessos',
    '/afiliados/gestao',
    '/loja/experiencia',
    '/configuracoes/organizacao',
    '/mob',
  };
  if (special.contains(uri.path) ||
      toolGroups.values.expand((x) => x).any((x) => x.path == uri.path)) {
    return uri.path;
  }
  return null;
}
