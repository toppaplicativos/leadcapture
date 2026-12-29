# Plantão LeadCapture Flutter — 29/12/2026, 03h52–07h30 (Fortaleza)

Autorização de Bruna: avançar as próximas telas e processos sem solicitar
novas confirmações de desenvolvimento até pelo menos 07h30. Não enviar
atualizações de chat durante o descanso. Trabalho no PR draft #1, sem merge,
produção, migração em banco real, contas externas, pagamento de verdade ou
publicação nas lojas. Rever bloqueios no retorno às 07h30. Cada rodada deve
deixar código, testes, comparação visual mobile/tablet/PC e limites honestos.

## Sequência estimada, ajustável pelos testes

1. **Radar independente (rodada 17)** — contexto de sessão válida, busca de
   local, exploração, captura transacional e recibos no motor Edge isolado.
   Provar recuperação com API da VPS indisponível, 3 tamanhos e banco QA.
   Conservar WhatsApp/novo login no backend antigo; opt-in e quotas explícitos.
2. **Captação agendada (rodada 18)** — tela de sessões agendadas dentro do
   Radar, configurar segmento/local/raio/limite e horário, revisar/cancelar;
   trabalhador independente via chamada curta de Cron, fila persistente,
   estados, orçamento reservado, lease/recuperação, dedup/idempotência, nenhum
   envio de mensagem. Auditar limites do provedor e deixar implantação desativada.
   Testar processamento sem interface/app habilitado, inclusive pausa, job
   vencido, crash, repetição, mudança de plano/owner e duas marcas.
3. **Checkout e operação comercial (rodada 19)** — rever contrato gateway
   do legado e concluir fluxo de reserva/payment intent em homologação
   (não cobrar); no Flutter, exibir pendente, expiração, comprovante/revisão,
   recuperação da confirmação. Uma reserva e movimento de estoque, mesmo
   com callback repetido ou fora de ordem. O valor/currency e marca vêm do
   servidor; webhook verificado, não confiar no redirect. Se gateway externo
   não puder ser homologado sem conta, implementar e provar adaptador injetado
   e reserva/expiração reais em PostgreSQL local. Não fingir checkout real.
4. **Vitrine e entrega (rodada 20)** — acompanhamento público de pedido com
   token limitado, prazo e frete, CEP/endereço com validação resiliente, status
   e regras específicas da loja, antes/depois nos 3 tamanhos. Preservar marca
   e rota pública; sem comprar/postar/fazer entrega real.
5. **PWA e revisão de parity (rodada 21)** — identidade por marca, links
   públicos, instalação, estados offline/erro/skeleton, acessibilidade,
   auditoria visual e preparação de critérios Android/iOS. Separar o que
   pode ser servido sem VPS e o que depende de sessão/WhatsApp, inventariar
   serviços, não desligar VPS antes de homologação.

## Registro de andamento

- Rodada 17: código local concluído, QA do handler Edge com Postgres PGlite,
  role restrita e RLS, provedor sintético, Flutter e Chromium. Sessão de
  organização retomada por /busca, localização, exploração, seis registros
  de CRM em cada um dos 3 tamanhos, recibo e recarga sem duplicatas, somente
  endpoint piloto após interromper API legada simulada. **Nenhuma chamada
  Google/RapidAPI real, nenhum deploy do Supabase nem alteração no banco real.**
  Testes do primeiro lote: 173 Flutter e 139 Node; depois dois testes extras
  do piloto passaram, total previsto 141 Node (executar suíte novamente).
  Revisar screenshots e persistir PR draft antes de rodada 18.
- Rodada 18: fila durável, tela de agendamento uma vez até 24h, até 20 resultados, cancelamento antes de iniciar, recibos, marcador local de recuperação, worker com ticket HMAC curto e nonce exclusivo. PostgreSQL QA com role restrita, leases, quota e reserva do recibo atômica com CRM. Simulação do Cron concluiu tarefa depois de fechar a página; sem serviço real ativado. 178 testes Flutter e 145 Node passaram (14 focados no Radar; última validação focada após apertar o contrato também passou). Docs/radar-jobs-pilot.md contém o roteiro de homologação, não executado.
- Rodada 19A: prazo opt-in por loja, reserva de estoque/cupom e vencimento atômico, relógio e confirmação atualizada no checkout, admin não registra pagamento de reserva vencida, worker Node pontual desativado por padrão. 181 Flutter e 149 Node passaram; gateway externo ainda não ligado.
- Rodada 19B: checkout hospedado Stripe exclusivamente TEST, intent persistente e recuperação idempotente, webhook raw assinado, confirmação por sessão + PaymentIntent verificados e expiração sem liberar cobrança incerta. Sem conta, credencial ou chamada real. 185 Flutter e 155 Node passaram, docs/native-checkout-stripe-test.md.
- Rodada 20A: acompanhamento público de pedido com código derivado por HMAC, armazenado apenas como hash e nonce, validade/revogação/escopo da loja, consulta POST sem dados pessoais, jornada real e histórico no aparelho. 193 Flutter e 156 Node passaram; Chromium verificou checkout e abertura por fragmento nos três tamanhos, com rede sintética. Sem deploy.
- Rodada 20B: consulta de CEP opt-in BrasilAPI/ViaCEP, quota e cache público limitados, preenchimento sem sobrescrever edição concorrente, revisão manual da loja em reserva temporizada antes de pagamento, sem geocoding pago ou distância fictícia. 201 Flutter, 158 Node passaram; QA local, nenhum provedor ou banco real.
- Rodada 21: PWA por loja no host isolado opt-in, identidade e SEO HTML pública, manifest e ícones próprios, CTA conforme preferência, shell offline sem cache de dados. 202 Flutter e 163 Node passaram. Chromium em três tamanhos: dois manifests independentes, zero erros de instalabilidade do navegador, cache apenas de 13 recursos estáticos, offline e código de rastreio sem cache, ramo do prompt testado por evento sintético. Sem instalação OS real, deploy ou DNS.
- Rodada 22A: central in-app nativa, avisos por proprietário/marca/app/loja, fontes parciais explícitas, ações de leitura/arquivo reversíveis, cutoff em lote, links seguros e sessão retornando corretamente da tela de login. 210 Flutter e 168 Node, Flutter/Chromium nos três tamanhos, sem push/envio. Tarefas SLA e preferências de notificação seguem em rodada separada.
- Rodada 22B: tarefas operacionais com prazo, prioridade, estado, evidência obrigatória protegida, confirmação e recibo durável com recuperação/retire. 216 Flutter e 172 Node, perda de ACK e recuperação sem repetir transição confirmadas em Chromium nos três tamanhos. Não executa operação comercial, sem push/publicação.
- Próximos itens: fazer pelo menos as rodadas tecnicamente viáveis durante
  a janela. Se um passo depender de aprovação/credencial externa, anotar
  e avançar outra tarefa reversível; não interromper Bruna.
- Rodada 22C: preferências canônicas da conta admin, controles de eventos ativos e obrigatórios, revisão e confirmação de lote, recuperação por leitura, contador por marca. 222 Flutter e 175 Node; Chromium nos três tamanhos. Registro nativo/push permanece desativado até corrigir escopo e revogação do legado.
- Rodada 23: histórico canônico de campanhas com contadores armazenados e detalhe sem destinatários; compositor de planejamento multicanal com blocos ordenáveis, prévia fictícia, arquivo/restauro, revisão e recibo idempotente. 227 Flutter e 179 Node. Pilot desativado; nenhum disparo, ativação, uso de IA, cobrança ou publicação.
- Rodada 24: console de regras compostas e catálogo canônico, histórico protegido; laboratório Instagram usa lógica pura de palavras-chave, prioridade/superfície e limites em cenário fictício. 232 Flutter e 182 Node passaram, três tamanhos. Sem executar, ativar, seed, credencial ou envio.
- Rodada 25: consulta estrutural de fluxos; laboratório visual com nós/arestas, inspector adaptativo, conexões, zoom, validação de grafo e simulação estática de ramos, espera e retorno. Registro isolado com revisão/recibo e arquivo/restauro. 237 Flutter, 186 Node, Chromium nos três tamanhos; caso score 75 < 80 segue ramo Não, nenhum executor ou publicação.
- Rodada 26: console de afiliados com rede, programas, candidaturas, vendas/comissões e repasses; vínculos exatos, centavos, evidência de pedido/estorno, exclusões de registros inconsistentes. Revisão interna segregada, fingerprint de origem, revisão/recibo atômico. 242 Flutter e 190 Node, QA nos três tamanhos; sem aprovar ou pagar, sem mensagem ou produção.
- Rodada 27: login novo restrito ao Radar independente, pgcrypto, rate limit, sessão e revogação, isolamento e cache de shell. Chromium em 3 tamanhos: API legada simulada 503, seis leads fictícios gravados por viewport, recarga, logout e zero chamadas à VPS. 248 Flutter + 195 Node; sem deploy ou provedor real.
- Rodada 28: Minha conta (nome/telefone, e-mail protegido), marcas e contexto ativo, segurança da conta com revisão, confirmação, rate, bcrypt e recibo durável/encerramento. 254 Flutter + 199 Node = 453; Chromium nos três formatos confirmou alteração fictícia de perfil, troca de marca e recuperação de resposta de senha sem repetir. Sem conta real, deploy ou revogação geral do legado.
- Rodada 29: Galeria com fontes exatas por marca, grade e inspetor, busca/filtros/tags, preview raster local verificado, upload privado normalizado, quota e metadados editáveis, arquivo/restauro com recibo. Chromium 3 tamanhos validou upload fictício após perda de ACK, organização, arquivo/restauro; 259 Flutter + 203 Node. Sem upload público, geração, envio, armazenamento real ou publicação.
- Rodada 30: central pública de privacidade e intake autenticado de solicitação de exclusão sem exigir marca/plano; reautenticação, frase, rate, protocolo idempotente, recuperação, fila de análise e retirada. 264 Flutter + 207 Node; Chromium nos três tamanhos; protocolos priorizados no layout menor. Não há motor de exclusão, nenhum dado foi apagado e conformidade para lojas permanece bloqueada até processamento integral/validação pública.
- Rodada 31: PWA principal com instalação explícita isolada de vitrines, skeleton inicial e shell offline; Chromium nos três tamanhos, manifest correto, zero erros de instalabilidade, cache estático sem API e recarga offline, evento de instalação simulado. Guardas release Android/iOS, ID/assinatura explícitos, backup, splash nativo, sandbox desktop e auditorias web/ELF. 267 Flutter + 211 Node + 3 Python = 481 testes; ambiente sem SDK Android/Xcode, nenhum AAB/IPA/OS install ou deploy.
- Rodada 32: QA comercial integrada (Flutter→HTTP Express→PG PGlite local), 3 formatos, preço/cupom/frete, reserva, perda de resposta depois de 1 commit e recibo recuperado, atualização real das transições do admin QA e rastreamento até entregue. 3 pedidos, 3 recibos, 3 usos de cupom, estoque 10→7 sem sobra de reserva, isolamento de link entre lojas, zero provedores externos. Harness reproduzível somente loopback/DB isolado, sem cobrança/envio/produção. Mapa das dependências da VPS e matriz de homologação em native-staging-cutover.md. A contagem 481 de testes automatizados permanece separada dessa prova E2E.
- Revisão preventiva final: restrições de licença Google Places/Google-shaped Rapid e orçamento compartilhado ainda não comprovado. Entrada Edge gerenciada bloqueia captação live, pesquisa/tickets/worker antes de chamada/escrita; leitura/login/recibos/cancelamento continuam. QA sintética segue explicitamente habilitada nos testes. Geoapify é candidata a avaliar com cobertura de telefones, direitos/atribuição e teto global (nenhuma troca/chamada real). docs/radar-provider-readiness.md.
