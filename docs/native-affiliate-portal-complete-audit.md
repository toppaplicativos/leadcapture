# LeadCapture | Auditoria da migração do aplicativo de Afiliados
**Data:** 31/12/2026 • **Estado:** candidato Flutter para homologação isolada. Não é publicação em produção.

Base de comparação: branch `feat/flutter-entry-experience`, commit `911bf9f4b1134c3219cebd94cee640d0db1834d1`. A gestão de afiliados da organização (`/afiliados/gestao`) já havia sido migrada e não é o aplicativo de trabalho do afiliado. A auditoria identificou dois contextos independentes: Central do Afiliado da marca e rede global LeadCapture Parceiros. Ambos foram tratados nesta rodada, pois o fluxo global é uma porta de entrada para a Central.

## Inventário e correspondência tela por tela

22 destinos canônicos de trabalho na Central, 3 telas de entrada (seleção da marca, login e candidatura revisável), 1 ponte pública de indicação e 9 telas próprias na rede global: **35 destinos/experiências**. A ponte de indicação é uma resolução transitória; as 34 experiências visuais têm comparações responsivas. Aliases e subtelas não entram novamente na soma. Rotas canônicas e aliases permanecem compatíveis na homologação local; hosts reais e aliases de domínio dependem de implantação autorizada.

| # | Origem React / rota legada | Destino Flutter e fluxo verificado | Limite fora do QA |
|---|---|---|---|
| 1 | AffiliateAppPage / resumo, raiz do painel | Início: resultados registrados, saldo indicativo, atalhos e conversões | Conciliação financeira real |
| 2 | AffiliateOpportunitiesHub / oportunidades | Novas, recebidas, tarefas, histórico, busca, detalhes, filtros e foco profundo | Assumir/recusar lead e comunicação reais |
| 3 | AffiliateAttendanceHub/Workspace / atendimento, suporte, copiloto | Copiloto: seleção de ferramenta, tarefas, produto/contexto, resposta local, revisão | Não executa IA, OCR, cotação ou envio |
| 4 | AffiliateLiveDispatchPanel / ao-vivo | Automático: estado registrado, sessões, atividade, preparação privada de preferência | Não dispara campanhas nem altera automações |
| 5 | AffiliateOrdersHub / vendas | Pedidos, busca, detalhe e composição privada, recuperação do recibo | Não cria pedido comercial/fatura |
| 6 | AffiliateCommissions / financeiro, comissoes | Carteira; comissões registradas, lançamentos e saldo indicativo | Sem conciliação bancária |
| 7 | AffiliateCommissions / saques | Solicitação preparada na simulação e histórico | Sem saque/repasse |
| 8 | AffiliatePixSettings / pagamentos | Chave por tipo explícito CPF/CNPJ (incl. alfanumérico), telefone, e-mail ou aleatória, validação local | Sem guardar chave nem transferir valores |
| 9 | AffiliatePromotionHub, ShareStudio / divulgacao | Kits, destinos, texto e prévia, proposta privada | Sem publicação/envio, IA paga |
| 10 | AffiliateMaterialsPanel/MaterialStudio / materiais, materials | Artes autorizadas, busca, contexto regional/programa, revisão | Não revela galeria privada; vídeo externo pendente |
| 11 | AffiliateLinksHub / links | Links, QR local com encoder real, análise explícita e seleção de programa | Atribuição e link de matrícula em produção ainda pendentes |
| 12 | AffiliateContactsPage/LeadsPanel / contatos, leads | Relacionamento por referência, filtros, progresso privado e checagem de consentimento | Sem contato, liberação de telefone ou conversão real |
| 13 | AffiliateMarketplace / mercado | Programa publicado, ofertas, candidatura privada e detalhe | Sem inscrição, aceite ou desbloqueio |
| 14 | AffiliateAlertsPanel/NotificationPrefsPanel / notificacoes, alertas, preferencias, notificacoes-prefs, push | Alertas, filtros e preferências privadas, horários, evento obrigatório mantido | Sem push, leitura/arquivamento canônico |
| 15 | AffiliateCustomersPanel / clientes | Conversões registradas, filtros, pedidos e comissões sem inventar receita | Deduplicação de comprador e conciliação |
| 16 | AffiliateLearningPanel / aprendizado | Módulos publicados autorizados, detalhes, revisão privada | Certificação efetiva pendente |
| 17 | AffiliateProductsPanel / produtos | Vitrine pública autorizada, guia existente, preço e QR | Não gera guia pago nem publica produto |
| 18 | AffiliateProfilePanel / perfil | Dados da própria conta, preparação local de avatar e segurança | Sem alteração de conta, senha, documento |
| 19 | AffiliateConnections / conexoes | Conexão WhatsApp: estado registrado e instâncias próprias | Sem conectar/desconectar números ou QR de login real |
| 20 | AffiliateMessages / mensagens | Caixa de entrada scoped por sessão/conversa, leitura e preparação local | Sem envio, leitura canônica ou atualização de estado |
| 21 | AffiliateRankingAwardsHub / ranking, premios, premiacoes | Ranking e desafios, elegibilidade, histórico e proposta privada | Sem avaliação de vencedor, prêmio ou aceite real |
| 22 | AffiliateProgramOnboarding/FirstRunOnboarding / onboarding/:enrollmentId | Guia de primeiro acesso e etapa de matrícula com escopo preciso, revisão | Não conclui matrícula, termos ou treinamento oficial |
| 23 | AffiliateLoginPage / central-afiliado | Escolha de marca, endereço de programa | Sem adivinhar domínio ou marca |
| 24 | AffiliateLoginPage / central-afiliado/:slug | Login independente, sessão segura por marca, revalidação do destino profundo | Conta real ainda não homologada |
| 25 | AffiliateLoginPage cadastro | Preparação/candidatura local, validação e confirmação explícita de que nada foi enviado | Sem criar conta/autoaprovar |
| 26 | AffiliateRedirectPage / afiliado/:code | Resolve indicação ativa e não ambígua para vitrine, código preservado na URL pública | Não contabiliza clique nem aplica cupom/pagamento; atribuição real pendente |
| 27 | PartnersLandingPage / parceiros | Landing global, marca e acesso independente | Registro/convite oficial não feito |
| 28 | PartnersLoginPage / parceiros/entrar | Login global, namespace seguro separado | Secret próprio, contas legadas e proteção distribuída precisam de homologação |
| 29 | PartnersAppPage / parceiros/painel, resumo | Painel global de resultados registrados | Sem reconciliação |
| 30 | PartnersAppPage / painel/mercado | Mercado global, busca e programas publicados | Sem candidatura |
| 31 | PartnersProgramDetail / painel/mercado/:programRef | Detalhe, comissão, condições e ofertas | Sem inscrição |
| 32 | PartnersAppPage / painel/programas | Vínculos, estados e entrada autenticada | Não desbloqueia vínculos |
| 33 | PartnersProgramOnboarding / painel/onboarding/:enrollmentId | Etapas e requisitos de matrícula, leitura segura | Sem aceite/conclusão |
| 34 | PartnersAlertsPanel / painel/alertas | Alertas globais próprios | Sem marcar lido real |
| 35 | PartnersProfilePanel / painel/perfil | Perfil global e metadados de presença do Pix | Sem edição, propagação ou saque |

A rota `/parceiros/painel/programa/:slug[/painel/*]` é uma ponte autenticada, não uma 36ª tela: ao entrar explicitamente, exige vínculo, programa e matrícula ativos com recursos liberados; emite um token de marca diferente e abre a mesma Central com o destino validado. Sem senha, token ou código de convite em URL/metadata. A marca e a conta global não reutilizam a sessão da organização.

## O que mudou além das telas

- API nativa com projeções de dados por **dono + marca + usuário afiliado + credencial ativa**, rechecadas no servidor. Login de marca não cria configurações automaticamente. Token global usa segredo/audiência/emissor distintos; conta global existente e ativa é obrigatória. Requisições recusam redirecionamentos de credenciais e origem insegura; resposta limitada.
- Substituição de GETs legados com efeitos colaterais: sincronização/atribuição de distribuição, backfill de instâncias, criação de programa/perfil, avaliação de ganhadores, sincronização do Pix. Consulta não executa essas mudanças.
- Retirada de campos excessivos: pedidos não expõem checkout token, Pix ou dados de compradores; cupom vazio/ambíguo não associa todos os pedidos; identidade, caixa de entrada e mídia permanecem limitadas à conta e marca autorizadas; não há galeria global de materiais da organização.
- 12 tipos de proposta privada isolada, incluindo pedido, oportunidade, progresso, tarefas, atendimento, automação, promoção, candidatura, aprendizagem, desafio, onboarding e preferências; validação estrita de campos/referências, limite, revisão otimista, operação idempotente, recibo imutável e recuperação de perda de resposta. Migração SQL em `docs/migrations/native-affiliate-portal-drafts.sql` com RLS/revogação de papéis públicos e opt-in de ambiente + marca, desligado por padrão. Nenhuma migração executada em produção.
- Pix não é inferido a partir de números. Separação de saldo/lancamento/saque com incerteza explícita; comissão registrada não é receita líquida e saldo indicativo não autoriza pagamento.
- Material regional/publicado e matrícula liberada, catálogo nativo de ofertas e QR local sem provedor externo. Link de programa é prévia, não promete atribuição que não foi homologada.
- Mobile com barra inferior e menu de ferramentas, tablet com rail, desktop com navegação lateral agrupada/recolhível. Páginas internas aproveitam espaço; temas e fontes reais, menu ajustado para evitar quebra do rótulo no celular. Cadastro sem bloqueio/conta fictícia; mensagens de carregamento, recuperação e erro.
- PWA isolada por marca e rede global, manifesto com ID/scope distintos; worker serve apenas shell estático no offline, nunca cacheia dados de API, tokens ou telas autenticadas. Rota fria e query de tarefas seguras; URL de indicação passa apenas código permitido. Em modo preview, as páginas não são indexadas. Instalação em aparelho real e continuidade de slug renomeado não foram testadas.

## Testes e evidências

Os relatórios por módulo detalham contratos/isolamento, comportamentos e lacunas:
- `native-affiliate-portal-commerce.md`, `native-affiliate-portal-opportunities-round.md`, `native-affiliate-attendance.md`
- `native-affiliate-portal-promotion.md`, `native-affiliate-portal-growth.md`, `native-affiliate-identity.md`, `native-partners-portal-round.md`.

Regressão integrada: 581 testes Flutter passaram na primeira regressão completa; os cinco testes adicionais da rede global e dois testes adicionais de integração/segurança de entrada totalizam 588 verificações únicas. A matriz com 22 destinos × 3 larguras (66) integra os widgets reais com menu e tema do app, além dos testes de cada ferramenta. A regressão Node/PGlite/HTTP teve 423 aprovados; 4 testes adicionais Radar com PGlite/pgcrypto, 13 casos adicionais reais PostgreSQL (21 aprovados no conjunto, descontando 8 PGlite repetidos), 1 caso real PostgreSQL novo e 1 Chromium real. Total de 1.030 verificações únicas aprovadas, sem falhas finais. TypeScript completo passou em modo estrito; Flutter analyzer sem erros/avisos (95 informações não bloqueantes, 94 anteriores). Dois builds web JavaScript (QA local e candidato normal) compilaram sem publicação. Chromium verificou manifestos de marcas irmãs e Parceiros, navegação fria offline e 17 recursos estáticos em cache, zero API/credencial em cache. O cenário de PostgreSQL 16.16 real usa duas conexões independentes (mesma operação recupera um único recibo; duas revisões disputadas resultam em um único vencedor; credencial revogada não salva). As 11 outras categorias de rascunho, além de pedido, foram persistidas e relidas em banco PGlite isolado, com tentativa de referência alheia e registro suprimido recusados. Todos os dados, marcas, contas, pedidos, nomes e valores presentes nas capturas são fictícios.

Cada painel de avaliação usa capturas do código Flutter em celular, tablet e PC. A coluna “antes” foi auditada no código React correspondente (não há capturas antigas reais desta rodada, porque a API histórica não está homologada). As imagens “depois” são capturas reais de widgets, não ilustrações ou mockup gerado. O acervo tem 227 capturas reais (66 integradas, 14 da entrada/shell, 27 da rede global, 117 das ferramentas e 3 Chromium), 34 painéis em três resoluções reunidos no PDF, e os PNGs originais divididos em três ZIPs. Os painéis usam a auditoria de código como referência anterior; a comparação visual é apenas entre as capturas reais do novo Flutter. O acervo também separa capturas de subtelas, filtros, Pix, recibos e outros estados além das páginas fundamentais.

## Critérios para produção, não cumpridos nem ocultados

Antes de publicar: backup real criptografado, homologação restrita no Supabase (RLS e escopo), API e domínio/infra recuperados, secret global dedicado e limite distribuído de login; verificação de usuários e vínculos existentes, cadastro/consentimento/transições oficiais, recuperação/rotatividade de senha, imagem e vídeo, integração com WhatsApp/push e providers, política e consentimento, pagamento/Pix/saques, expedição e entrega reais, atribuição de indicação/programa, conversões e os critérios de privacidade e retenção. Rodar jornadas em aparelhos físicos e build Android/iOS assinado via Codemagic, com autorização. Vercel existente ainda serve React; nenhuma substituição de host, deploy, merge, cobrança, envio, convite ou uso de conta real ocorreu nesta etapa. A migração de navegação, apresentação, consultas e preparação protegida está concluída em QA; não é certificação de execução real integral.
