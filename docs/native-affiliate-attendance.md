# Central do Afiliado Flutter — Atendimento e Automático

Escopo auditado no commit de origem `911bf9f4b1134c3219cebd94cee640d0db1834d1`. Sem mudanças na produção, sem chamadas de IA, OCR ou WhatsApp, sem envio, disparo, alocação, aceite de termos ou alteração de controles reais. Este recorte migra o fluxo de leitura e preparação privada; não afirma paridade de execução.

## Inventário legado

| Superfície React | Rotas/ações legadas | Implementação Flutter |
|---|---|---|
| AffiliateAttendanceHub | /atendimento (aliases suporte, copiloto), catálogo, filtros, links de produto, cupom, fila, mensagens, assistente por texto/print, histórico, simulador de frete | Copiloto por modelos locais de seis intenções e três tons, texto/print efêmeros, seleção de catálogo, preço registrado, copiar para revisão, rascunho com parâmetros, atalhos de fila, mensagens, links e automação. OCR, LLM, treinamento recuperado e cotação externa não executados. |
| AffiliateAttendanceWorkspace | modal interno de /oportunidades; histórico, tarefas, templates, assistOpportunity, progressOpportunity, editar contato, liberar telefone, links, distribuição e sessões | Tarefa selecionada e ligada ao rascunho; cadência visível pela tarefa, data, canal, estado. Navegação para oportunidades. Dados pessoais, histórico textual e mutação de progresso/contato, liberação de telefone e envio continuam na etapa de homologação. |
| AffiliateTaskWorkspace | modal interno de /oportunidades; templates, tarefas, assistOpportunity, registrar resultado, follow-up, liberar pool | Filtros pendentes/próximas/concluídas; selecionar tarefa e preparar resposta. Suporta foco em tarefas e ID restrito à lista. Não registra resultado nem dispara cadência. |
| AffiliateLiveDispatchPanel | /ao-vivo, distributionStatus, assignments, assistantControl, aceitar termos, ativar/pausar assistente, Conexões | Controle registrado vs execução desabilitada, preferência privada, métricas de conversas e campanhas, distribuição/termos/treinamento, status de sessões, histórico com filtros, links para Conexões/Mercado/Aprendizado. Sem poll agressivo, sem controle live e sem aceite externo. |

O endpoint legado GET attendance/tasks chama DDL (`ensureAttendanceTasksSchema`) e faz join de contatos apenas por ID. GET distribution/status aciona sincronização em background, usa fallbacks que aprovam termos/Pix/sessão sem evidência. GET assistant-control permite instância com marca NULL, combina saúde e banco e assume 40 envios/dia por conexão sem comprovação de quota. GET products depende de ensureSchema. A consulta nativa evita estes caminhos: somente SELECTs com owner+brand+affiliate ID/actor ID/credential ID ativos. Não retorna identificador de contato, nome, telefone, JID, mensagens, instruções livres, token, motivo livre, termos HTML, metadados ou erro do provedor. Catálogo retorna somente campos explícitos de produtos ativos da marca. 
Uma tabela/módulo indisponível resulta em null e uma flag explícita de indisponibilidade, não zero. Estado do banco não é tratado como prova de runtime. Contagem de envios iniciais registrados hoje usa janela America/Fortaleza, não comprovante de entrega. Estado de termos e onboarding é mero último registro, não aprovação atual. Nenhuma informação de outro tenant, instância sem marca, usuário irmão ou afiliado irmão é aceita. 

## Integração
- `createAffiliatePortalAttendanceRouter(resolve, db?)` em `src/routes/nativeAffiliateAttendance.ts`; montar em `/api/affiliate-app/attendance-native`, atrás de autenticação do portal. O resolver deve validar sessão, marca e conta ativa; a rota revalida a credencial pelo SQL. GET `/snapshot` sem cache.
- `AffiliateAttendancePage(api: ..., route: 'atendimento'|'ao-vivo', navigate: ..., focus: ..., detail: ...)` em `apps/leadcapture_flutter/lib/src/affiliate_portal_attendance/page.dart`. Tela interna scrollável; navegação externa pertence ao shell do portal.
- API de rascunho compartilhada: kind `attendance_assist` com `intent`, `tone`, `product_id?`, `task_id?`; kind `attendance_automation` com `enabled` boolean. Backend compartilhado valida enum/IDs, propriedade de produto ativo e tarefa, não salva texto/print/PII. UUID aleatório por operação; retry da mesma seleção reutiliza o mesmo ID.
- Prévia local não interpreta o texto nem imagem por IA; a tela identifica claramente a origem por modelo local. Print JPG/PNG de até 5 MB fica apenas em memória na tela; sem OCR, cache próprio ou transmissão. Copiar somente sugestão gerada, não contexto. 
- Não existe confirmação de capacidade de envio (valor desconhecido); nenhum controle ativa serviço. 
- Limites snapshot: 200 tarefas (pendentes até 30 dias e concluídas), 150 produtos ativos, 100 atribuições recentes; UI exibe 12 tarefas/atribuições e 8 produtos filtrados, sem inventar cobertura completa. 

## Verificação
- `node --test scripts/native-affiliate-attendance.test.mjs`: 3 testes PGlite e Express local. Consulta sem escrita/PII; owner, brand, actor, credential, revogação; módulos ausentes isolados.
- `flutter test --no-pub test/affiliate_attendance_page_test.dart`: 9 testes. 390×844, 820×1180, 1440×900 em ambas as rotas, filtros tarefas/atividade, navegação e layout; rascunho sem contexto e recuperação por mesmo ID; preferência bool sem execução; erro/retentativa.
- Capturas QA (dados fictícios, sem contas de produção): 15 vistas; 2 rotas × 3 tamanhos + prévia, tarefas e atividade × 3. Test harness renderiza conteúdo interno e não simula shell externo. Capturas antigas React não foram produzidas pois ambiente legado API não estava disponível e o requisito atual não autoriza ler contatos reais.

## Gates pendentes para afirmar paridade
1. Preparação segura de foto/print via OCR/IA com confirmação de origem, treinamento real e tratamento de dados pessoais; cotação canônica de frete e CEP com autorização/limites, validação dos links externos.
2. Históricos completos, templates personalizados, atualização de dados e registro de resultado/cadência no contato com RLS, consentimento, revisão, idempotência e trilha de auditoria.
3. Controle efetivo de automação, sessão em tempo real, capacidade documentada do provedor, execução da distribuição, aceitação de termos e campanhas. Somente depois de escopo de homologação e política de contato comprovada.
4. QA em dispositivo físico, PWA instalada, proteção de credenciais, homologação de infraestrutura e backup, sem publicação ou alteração de conta neste recorte.
