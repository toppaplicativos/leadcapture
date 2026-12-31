# Organização: Agente IA, Habilidades e Atendente — auditoria e migração em QA

Base React: commit `ecdc203c8b7b11686b9a30dfb5b6fd12884979ef`, rotas em `frontend/src/routes/adminRoutes.tsx`. Esta rodada não publica configurações, não executa LLM, não chama providers, não envia mensagens e não ativa o atendimento.

## Matriz de funções

| Rota original | Fonte e fluxo original | Flutter nesta rodada | Pendência operacional |
|---|---|---|---|
| `/agente` | `AgentView.tsx`, `GET/PUT /api/ai/agent-profile`, `GET /api/ai/workspace-overview`, `/api/inbox/ai-global-state`, `/api/knowledge-base`, `SquadRules.tsx` | Visão geral com perfil e contagem de campos realmente registrados, habilidades existentes, estado operacional consultado sem inferir falso, configuração global completa, regras de escalonamento, biblioteca e rascunhos de conhecimento. | Score ponderado e analytics de autonomia do legado precisam de homologação de escopo; publicação, alteração de estado global, exclusão e notificação continuam bloqueadas. |
| `/habilidades`, `/skills` | `BrandSkillsPage.tsx`, CRUD `/api/brand-skills`, templates, wizard SSE de materiais e runs | Lista de habilidades exatas da marca, tipo, estado do legado, detalhe de instruções, exemplos e gatilhos; dez templates estáticos reais (incluindo instruções, palavras-chave e perguntas/respostas), criação e revisão de rascunho manual. | Ativação/pausa/exclusão reais, trainer multimodal, materiais e logs de atendimento com dados de clientes exigem escopo, autorização e homologação; não abrir SSE ou IA nesta rodada. |
| `/atendente` | `AgentConfigPage.tsx` e `ChannelAttendancePanel.tsx`, `GET/PUT /api/attendance/:channel`, teste que chama cognitive engine | Global com nome/tom, emojis, limite, proposta/objeções, contexto, primeiro contato, treinamento e termos; Instagram/WhatsApp com persona, regras, FAQ, modos de venda, catálogo, KB/habilidades, limites e múltiplos balões. Prévia determinística local com texto escrito pelo operador e truncamento sinalizado. | A ativação/atualização operacional e teste de LLM não são equivalentes à prévia de formatação; dependem de piloto homologado e orçamento. |

### Correções de escopo na arquitetura
- O legado `GET /api/ai/agent-profile` devolve perfil default com sucesso mesmo quando há falha. O Flutter apresenta fonte/configuração ausente, não atribui identidade nem estado operacional fictício. A única leitura é `user_id + brand_id` ou perfil legado com coluna verdadeira `brand_id`; não confunde `company_id` com marca.
- `agentWorkspace.ts` documenta que `knowledge_base.company_id` pertence ao schema antigo de companies e a contagem usa só a conta. A leitura de textos da base antiga exige coluna `brand_id` real, caso contrário bloqueia explicitamente o compartilhamento de dados entre organizações.
- `SquadRules.tsx` grava incondicionalmente no primeiro store retornado. A migração prepara regras por marca sem escolher a primeira loja; publicação em loja específica requer revisão.
- Ativação de template chama customização IA no legado. Nesta rodada o catálogo é copiado apenas em metadados e instruções estáticas provenientes do repositório, sem importar o serviço que usa provider. As notas de confiança do template não viram métrica de performance.
- Limites de canais preservados conforme `channelLimits.ts`: Instagram 50–1000 caracteres, WhatsApp 50–4096 e 1–5 balões. A prévia local não simula resposta gerada.

### Backend e persistência
- `GET /api/ai/native-agent-tools` / `PUT /api/ai/native-agent-tools/draft`; JWT de proprietário, marca ativa exata no header, entitlements de módulo/feature, exclusão de afiliado, principal de plataforma e radar-only (no cliente); checagem em SQL por conta+marca ativa, não usa fallback de credencial.
- Exige `NATIVE_ORG_AGENT_TOOLS_ENABLED=true` e registro de piloto explícito em `native_org_agent_tools_brands`. Migração `docs/migrations/native-org-agent-tools.sql` desativada por padrão: RLS, privilégios de anon/authenticated/public revogados. Nunca rodar migração no banco de produção nesta rodada.
- Rascunho JSON por documento com revisão otimista, bloqueio da marca em transação e fingerprint. Repetição da mesma revisão e conteúdo retorna o recibo anterior; conflito rejeitado. Campos explicitamente permitidos, dados e quantidades limitados. Até 150 documentos, cota cumulativa 1 MiB e até 50 KiB de JSON por documento.
- Leituras de habilidades/knowledge limitadas a 100/50 e orçamento de bytes, com aviso de truncamento; paginação posterior e material anexado ainda pendentes. Não devolve chaves, URLs privadas, histórico de conversas de terceiros ou dados de outra marca.

### Verificação local
`scripts/native-org-agent-tools.test.mjs`: PGlite e rota HTTP Express: escopo, estado real de tabelas de QA, isolamento, RLS, revisão e repetição do recibo, validação de campos, limites, rejeição de afiliado/principal/header/feature, ausência das rotas de envio/ativação. Flutter `test/org_agent_tools_test.dart`: todas as três telas e subabas em 390/820/1440, template e recibo QA, divisão Unicode e validação de resposta HTTP. Capturas do código em QA, fontes do app. Não representam dados de produção.

A migração visual e de preparação está implementada com persistência local de QA; a equivalência integral de publicação/execução não deve ser anunciada antes de backup, staging, credenciais, plano/custos e teste operacional.
