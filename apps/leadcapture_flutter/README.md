# LeadCapture — Flutter | rodada 01
Cliente independente em `apps/leadcapture_flutter`. O frontend React e servidor Express permanecem intactos. Não migrar nem substituir páginas públicas de lojas em produção nesta rodagem.

## Executar e validar
Flutter 3.35.7 / Dart 3.9.2 (lockfile versionado). 
```sh
flutter pub get
flutter analyze
flutter test
flutter build web --release --no-web-resources-cdn
```
O build JS é o primeiro alvo; WebAssembly ainda não está homologado devido à dependência de armazenamento da sessão. O endpoint padrão é `https://app.leadcapture.online`; somente para QA isolada, use `--dart-define=LEADCAPTURE_API_ORIGIN=https://<origem-de-teste>`. Nunca passe credenciais no build. A rota de organização usa os mesmos contratos `GET /api/public/plans`, `POST /api/auth/login`, `GET /api/auth/me`. Login valida a sessão antes de persistir e não trata erro de rede como autorização. Dados fictícios aparecem somente nos testes. Acesso aos demais ambientes e fluxo de ativação web continuam no sistema existente, via links; nenhum pagamento/teste de cobrança real.

## Design, layout e PWA
- Tokens de marca do DESIGN.md, Inter licenciada OFL, identidade e fotografias oficiais já existentes. Sem bibliotecas de UI antigas ou dados duplicados. Arte de radar ilustrativa, não mostra leads reais.
- 390 × 844 celular, 820 × 1180 tablet e 1440 × 900 PC: header responsivo, hero empilhado ou dividido, login sem painel de mídia no celular, banner no tablet e duas colunas no PC. Capturas e testes por rodada.
- Web: manifest instalado, ícones oficiais, caminhos públicos /inicio, /login e /planos, CanvasKit local, worker versionado apenas para shell estático. API, autorização e rotas de lojas não entram no cache. Servidor deve entregar index.html **só nas rotas Flutter autorizadas**, com cache de deploy apropriado e HTTPS. Não substituir o worker atual do site antigo nem interceptar URLs de lojas/clientes.
- Próxima rodada de PWA de lojas: manter links canônicos e SEO por marca/slug com metadados renderizados no servidor, navegação/deep links, instalação, tema e ícones dinâmicos de cada loja, catálogo/pedido, comportamento offline explícito e medição em rede móvel. Preservar a capa pública indexável e o backend antes de migrar cada rota. Sem alegar equivalência SEO apenas porque a tela Flutter abre.
- Android/iOS e desktop têm scaffolds, ícones e identidade provisória; builds assinados/dispositivos físicos e requisitos de cobrança de lojas ainda pendentes. Não enviar versões às lojas sem homologação, política de pagamento, privacidade/remoção e identidade de pacote confirmadas. A ativação de planos paga abre exclusivamente o fluxo web existente; no nativo, CTA leva ao login até decisão de billing.
- Próxima página interna: Assistente (`/assistente`) com navegação real, sessão e contrato já existentes. A tela pós-login desta rodada confirma sessão e permite retornar ao sistema web, não simula painel.

### Refinamento 01.1 — login
- Feedback de Bruna: organização visual centralizada no celular, menos texto e perfis secundários sem tomar a tela de login.
- Formulário principal centralizado, links secundários discretos; acionando **Outros acessos** abre uma folha inferior no celular e um diálogo centrado em tablet/PC. Os cinco destinos existentes permanecem, sem solicitar credenciais alternativas ou mudar backend. Campos preservam a leitura à esquerda e a rolagem com teclado.
- Hero público mobile centralizado, copy mais curto e CTAs alinhadas; tablet/PC mantêm a composição aprovada. A seção de produto usa títulos centralizados no celular.
- Testes: três viewports verificam seletor fechado, lista sob demanda e cancelamento sem login; teste adicional simula teclado móvel e verifica envio do formulário.

## Rodada 02 — Assistente autenticado
- A entrada após login agora é realmente `/assistente`: sessão verificada, organização ativa lida de `/api/brands`, permissões de `/api/entitlements` confirmadas para a mesma marca. Se não houver marca ativa, o usuário escolhe; nenhuma marca/dado é criado automaticamente. Troca explícita por `POST /api/brands/:id/activate` e readback. Falha 401 invalida a tela privada; falha de rede não concede acesso.
- Módulo em `lib/src/workspace`: API tipada, estado de conversa com escopo/generation, UI e componentes separados. Histórico, busca por sessões, nova conversa, ativação, renomear/fixar/excluir com confirmação, envio de texto, atalhos reais `messages.inbox`, `lead.prospect`, `crm.leads.table`, `catalog.orders`, `catalog.products`. Usa `/api/admin-agent`, preserva sessionId, pending context, currentPath e componentEvent. Em falha ambígua de envio, bloqueia retry até atualização de histórico: não reenvia automaticamente. A ação de navegação recebida é sugestão explícita, nunca executada automaticamente.
- Componentes migrados nesta rodada: texto, KPIs, readiness, checklist/habilidades, tabela (seleção de lead/conversa), formulário, seletor de opções, navegação e confirmações genéricas explícitas. Ferramentas especializadas (ex.: canvas completo de prospecção, catálogo, Instagram, afiliados e automações), edição de memória, páginas internas completas, conexões WhatsApp e notificações serão portadas nas suas rodadas; fallback abre apenas rota web da lista permitida, sem transmitir o token por URL. Não confundir painel de chat com migração integral dos módulos.
- Celular: saudação central, cinco atalhos, composer fixo e 3 destinos de navegação. Tablet: alternância conversa/área de trabalho. PC: histórico, chat e área de trabalho lado a lado para reduzir trocas de contexto. A área de trabalho exibe os componentes da resposta mais recente; no celular, respostas aparecem no chat. Nenhum dado sintético no código de produção.
- PWA entrega apenas shell em /assistente; dados de marca, histórico, autenticação e chat nunca entram no cache de serviço. Acesso offline não valida a sessão ou inventa resposta.
- Testes simulam chat, escopo de marca, revalidação após falha, plano bloqueado, confirmação intencional e formulários, 3 viewports e entradas por login. Capturas comparativas do web original e Flutter são feitas com a mesma organização/servidor fictícios em ambiente local. Nenhuma chamada de IA, envio de mensagem, reserva, cobrança ou alteração real no servidor.
