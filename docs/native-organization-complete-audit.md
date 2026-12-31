# LeadCapture · Auditoria e migração da organização
31 de dezembro de 2026 | homologação de código, não publicação em produção

## Resultado do inventário
- Fonte: `frontend/src/routes/adminRoutes.tsx` do commit ecdc203c8b7b11686b9a30dfb5b6fd12884979ef; 44 URLs, 37 destinos principais e 7 aliases/encaminhamentos.
- Antes desta rodada: 24 destinos principais com UI Flutter; 13 não tinham entrada nativa.
- Agora: 37 destinos principais têm tela Flutter, 7 URLs antigas resolvem nativamente; 4 complementos internos e a privacidade somam **42 destinos canônicos**. Os 44 caminhos legados estão contemplados no Flutter, host isolado e worker PWA. Encaminhamento contábil mantém o app administrativo separado.
- Não iniciar a operação real de integrações não homologadas, nem anunciar paridade integral de execução. São telas e workflows protegidos testados com fixtures; estados do provedor, pagamentos e dados reais exigem staging e homologação.

| URL legada | Antes | Entrega Flutter e observação |
|---|---|---|
| `/admin` | URL alternativa | Alias de `/dashboard`. |
| `/dashboard` | Flutter existente | Revisão de navegação, build e regressão; Painel comercial; indicadores e separação de receita e pedidos. |
| `/assistente` | Flutter existente | Revisão de navegação, build e regressão; Área de trabalho e navegação agentic. |
| `/leads` | Flutter existente | Revisão de navegação, build e regressão; CRM escopado, ações e deduplicação. |
| `/clientes` | Flutter existente | Revisão de navegação, build e regressão; Carteira de clientes e revisão. |
| `/busca` | Flutter existente | Revisão de navegação, build e regressão; Radar, importação e captação independente em QA. |
| `/mensagens` | Flutter existente | Revisão de navegação, build e regressão; Inbox, mídia e controles de IA. |
| `/notificacoes` | Flutter existente | Revisão de navegação, build e regressão; Central e preferências. |
| `/campanhas` | Flutter existente | Revisão de navegação, build e regressão; Planejamento, audiência, consentimento e fila sintética. |
| `/campanha` | URL alternativa | Alias de `/campanhas`. |
| `/automacoes` | Flutter existente | Revisão de navegação, build e regressão; Editor, gatilhos, sequência e simulação. |
| `/habilidades` | Sem rota Flutter | Configuração, modelos e rascunhos de habilidades. [Detalhes](native-org-agent-tools-round.md) |
| `/skills` | URL alternativa | Alias de `/habilidades`. |
| `/fluxos` | Flutter existente | Revisão de navegação, build e regressão; Editor de fluxos e planejamento. |
| `/criativos` | Flutter existente | Revisão de navegação, build e regressão; Prévia, referências, quota, fila, coleção e protocolo Atlas QA. |
| `/galeria` | Flutter existente | Revisão de navegação, build e regressão; Mídia privada, filtros e edição. |
| `/video-studio` | Sem rota Flutter | Storyboard, tempo, prévia e rascunhos privados. [Detalhes](native-generator-studio.md) |
| `/criativos/avancado` | Sem rota Flutter | Composição de imagem, referências, prévia e recibo. [Detalhes](native-generator-studio.md) |
| `/creative` | URL alternativa | Alias de `/criativos`. |
| `/agente` | Sem rota Flutter | Perfil, canais, conhecimento e propostas. [Detalhes](native-org-agent-tools-round.md) |
| `/atendente` | Sem rota Flutter | Atendimento multicanal e prévia manual. [Detalhes](native-org-agent-tools-round.md) |
| `/tirar-pedido` | Flutter existente | Revisão de navegação, build e regressão; PDV protegido e recibos. |
| `/whatsapp` | Flutter existente | Revisão de navegação, build e regressão; Conexões, estado e supervisão. |
| `/instagram` | Flutter existente | Revisão de navegação, build e regressão; Studio, compositor, inbox, calendário e geração QA. |
| `/facebook` | Sem rota Flutter | Visão, compositor, publicações, calendário, desempenho, automações e mensagens. [Detalhes](native-org-social.md) |
| `/produtos` | Flutter existente | Revisão de navegação, build e regressão; Studio de produtos e integridade comercial. |
| `/pedidos` | Flutter existente | Revisão de navegação, build e regressão; Pedidos, detalhe, pagamentos e acompanhamento. |
| `/estoque` | Flutter existente | Revisão de navegação, build e regressão; Saldo, reservas e expedição; gestão de acessos complementar. |
| `/afiliados` | Flutter existente | Revisão de navegação, build e regressão; Rede, programas, candidaturas, comissões e revisão; gestão complementar. |
| `/cupons` | Flutter existente | Revisão de navegação, build e regressão; Cupons e escopo. |
| `/clube` | Sem rota Flutter | Configuração, benefícios, descontos, frete e membros. [Detalhes](native-organization-club-reviews.md) |
| `/avaliacoes` | Sem rota Flutter | Busca, filtros, revisão, moderação e agregados. [Detalhes](native-organization-club-reviews.md) |
| `/loja` | Flutter existente | Revisão de navegação, build e regressão; Identidade, checkout e experiência; complemento configurador. |
| `/design` | URL alternativa | Alias de `/loja`. |
| `/pagamentos` | Flutter existente | Revisão de navegação, build e regressão; Preferências; gateway real ainda condicionado. |
| `/contabilidade` | URL alternativa | Alias de `/administrativo`. O painel de contabilidade real pertence ao app administrativo separado. |
| `/administrativo` | Sem rota Flutter | Acessos, escopo e gestão de vínculos existentes. [Detalhes](native-org-operations-pages.md) |
| `/frete` | Flutter existente | Revisão de navegação, build e regressão; Regras e simulação. |
| `/entregas` | Sem rota Flutter | Oito áreas Mob e configuração logística protegida. [Detalhes](native-org-operations-pages.md) |
| `/mob` | URL alternativa | Alias de `/entregas`. |
| `/dominio` | Sem rota Flutter | Domínios, prontidão, diagnóstico DNS e propostas. [Detalhes](native-org-infra-pages.md) |
| `/configuracoes` | Flutter existente | Revisão de navegação, build e regressão; Conta, segurança e seleção de marcas; gestão complementar. |
| `/provedores-ia` | Sem rota Flutter | Provedor global, algoritmos e configuração sem segredos. [Detalhes](native-org-infra-pages.md) |
| `/emails` | Sem rota Flutter | Modelos, editor e logs agregados; rascunhos privados. [Detalhes](native-org-social.md) |

## Complementos dentro da organização
| Caminho | Escopo |
|---|---|
| `/estoque/acessos` | Gestão de acessos do App Estoque, sem redefinição global de senha. Bloquear/restaurar vínculo existente em piloto. [Relatório](native-org-operations-pages.md) |
| `/afiliados/gestao` | 13 ferramentas do gestor: programas, ofertas, etapas, treinamento, produtos/guia, materiais, aprendizagem, mensagens, distribuição, domínios, ranking, eventos e campanhas push. Propostas privadas e edição canônica restrita de itens não publicados em opt-in separado. [Relatório](native-organization-affiliate-management.md) |
| `/loja/experiencia` | Conversão, contato WhatsApp, SEO/compartilhamento, PWA e tipos de cliente. Aplicação canônica cosmética em piloto, preservando demais campos; publicação, mídias e regras especializadas permanecem protegidas. [Relatório](native-org-store-experience.md) |
| `/configuracoes/organizacao` | Marcas, tipos de cliente, papéis e propostas. Criação/renomeação de tipo em QA opt-in; sem criar usuário, mudar papel real ou apagar organização. [Relatório](native-org-account-management-round.md) |
| `/privacidade/solicitacoes` | Fluxo nativo de privacidade já existente, preservado. |

## Entrada pública e PWA
- `/lp`, `/inicio`, `/login`, `/planos`, `/cadastro`, `/cadastro/sucesso`, `/brand-onboarding` e aliases públicos de privacidade foram revisados. Cadastro de marca tem validação por etapa, consentimento explícito, armazenamento e recibo idempotentes, marcador opaco de recuperação e encerramento de tentativa.
- Checkout de cadastro Flutter: consulta de planos reais por API, revisão e sessão de teste (chave TEST, host preview explícito, idempotência e status mínimo). A ativação de conta/assinatura real permanece no checkout oficial até homologação da nova integração. Nenhum cartão, senha ou token é enviado no fluxo QA.
- Auditoria do cadastro legado detectou que o GET de sessão emitia JWT com ID de checkout e aceitava complete mesmo unpaid. Na branch de desenvolvimento, status agora exige paid, indica somente prontidão da assinatura exata e manda o cliente entrar com suas credenciais; webhook de cadastro aguarda pagamento e aceita evento assíncrono confirmado. Aplicação em produção e concorrência da ativação legada permanecem pontos de revisão.
- Vitrine: rotas `/loja/:slug` e `/catalogo/:slug` (início, produto, sacola, checkout, pedido, histórico e clube) entram no caminho canônico `/vitrine/:slug`, preservando indicação válida e descartando parâmetros pessoais ou indevidos. Checkout de link frio recupera tentativa antes de criar outra. Histórico é local com código opaco; Clube público apresenta estado verificado, sem cadastro inseguro de membro. [Relatório](native-public-store-continuity.md).
- Worker offline permite o shell genérico em todas as rotas novas; API, autenticação, query de checkout e dados privados nunca são armazenados pelo worker. Testes HTTP do host preview não substituem verificação em dispositivo instalado.

## Segurança e prontidão
- Todos os novos routers verificam escopo exato, permissões e opt-in conforme módulo. Ações canônicas testadas apenas em ambientes isolados, confirmadas por revisão e receipt. Não há autorização implícita de envio ou publicação.
- Menus desktop continuam três modos (ícones, expandido ou conversacional); telas internas são compactas, links de submódulos não desperdiçam um segundo menu. Facebook usa barra inferior no telefone. PWA e URLs antigas continuam navegáveis.
- Atlas continua provisionado globalmente, sem chave no cliente/cross-tenant, sem nova cobrança. Meta, SMTP, WhatsApp, DNS, gateway, expedição/Mob real, geração e afiliados reais exigem homologação.
- Backup real Supabase (259 tabelas observadas), revisão RLS e recuperação das imagens antigas ainda bloqueiam corte de produção. Não aplicar migrations em produção até backup verificado, privilégios mínimos e plano de rollback. Builds APK/AAB via Codemagic gratuito serão fase separada; signing, lojas e aparelho físico não testados aqui.
- A Central de Afiliados independente (`/central-afiliado/:slug/painel/*`) não pertence a esta rodada. A gestão `/afiliados/gestao` acima é da organização.

## Validação
- **874 verificações automatizadas distintas aprovadas**: 464 Flutter; 392 Node/PGlite/HTTP no conjunto completo (duas suítes PostgreSQL real executadas separadamente); 4 testes de autenticação Radar com pgcrypto; 13 casos adicionais em PostgreSQL 16.16 local (trabalhador, supervisor e materialização concorrente); 1 teste real de Chromium. A suíte PostgreSQL teve 21 resultados, dos quais 8 repetiam regressões PGlite e não foram somados novamente.
- TypeScript completo com `tsc --noEmit`. Compatibilidade de tipos ES2022 alinhada ao Node 22+ do projeto; correções de narrowing em OAuth/inbox e contrato Fetch Atlas. Flutter: nenhum erro ou warning de analyzer; 94 sugestões informativas anteriores, não confundidas com falhas.
- Build Flutter Web QA local (origem 127.0.0.1:8797) e candidato normal (origem app.leadcapture.online) compilados com renderer local; nenhum foi publicado. Chromium real iniciou, registrou worker, verificou manifesto standalone, abriu cadastro e rota nova, e navegou offline até login protegido. 21 recursos da aplicação no cache, nenhum endpoint de API, nenhum dado privado. Rede externa bloqueada. Renderer local no bootstrap, sem depender de CDN para primeira abertura offline. Não é teste de instalação física iOS/Android.
- **240 capturas reais**: 237 do Flutter em 390×844, 820×1180 e 1440×900 (incluindo subabas e editores) e 3 do Chromium real; 20 pranchas visuais comparativas com a cobertura anterior auditada. Não são screenshots legados renderizados, nem dados reais.
- Todas as migrations novas são explícitas e opt-in; o ambiente produtivo permanece intocado. Não foram cobradas gerações Atlas, postadas mensagens Meta, efetuados pagamentos, alterado DNS, reconhecido frete real nem enviados avisos externos.

