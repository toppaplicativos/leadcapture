# Homologação e migração gradual (29/12/2026)

## O que a VPS ainda faz, pelo código versionado

O inventário abaixo foi conferido no repositório, não nos processos atualmente
ligados no servidor de produção. Em `src/index.ts`, após `httpServer.listen`,
existem bootstrap/seed de esquema e templates, recuperação de sessão WhatsApp,
validação, monitor de saúde/distribuição, engine de campanhas e posts agendados,
automações de marca, recuperação de carrinho por e-mail, escalonamento de tarefas,
refresh Mercado Pago/OAuth, Nginx/domínios e rotinas Mob (ofertas, localização,
frota). O processo também entrega API/autenticação, catálogo/lojas, CRM e arquivos.

**Portanto, não desligar a VPS inteira.** O piloto Radar separa a autenticação
restrita, a pesquisa, a captura no CRM e o agendamento com worker/Cron. Foi
exercitado com a API antiga fora em QA. Não substitui o socket persistente do
WhatsApp, a autorização e os outros módulos, nem comprova o runtime de nuvem
ou os limites do provedor real. Reavaliar custo e disponibilidade depois de
medir o piloto em homologação. Não duplicar a captação por dois motores:
reconciliar recibos antes de fazer fallback ou trocar o motor por marca.

## Ordem proposta para o próximo ciclo

1. Criar um ambiente realmente isolado com duas organizações fictícias,
   chaves e cookies separados, storage de teste, nomes/domínios não anunciados,
   migrações previamente verificadas e restauração ensaiada. **Não iniciar o
   Express completo conectado a dados de produção:** o bootstrap e os monitores
   podem acionar e-mails, campanhas, WhatsApp e provedores. Tampouco clonar
   tokens, sessões, endereços, mensagens ou credenciais reais para staging.
   Começar pelos harnesses locais e pelas APIs necessárias, com serviços/
   credenciais externas desativados; examinar logs de modo que não registrem
   senhas, tokens, endereços ou documentos. Nenhuma destas ações foi executada
   contra produção durante o plantão.
2. Verificar DRIFT real de schema; ler cada migration no diretório
   `docs/migrations` e suas dependências. Não aplicar o diretório às cegas,
   nem repetir DDL que não seja idempotente. Identificar versão da base,
   constraints, índices, duplicatas sem marca, grants/RLS, timezone e política
   de retenção. Sem backfill automático de marca/owner.
3. Primeiro teste de login do Flutter e isolamento entre marcas/perfis,
   rotas legadas e leitura. Piloto inicial somente organização de QA
   habilitada, sem conta de cliente ou parceiro real. Confirmar fluxos completos.
4. Radar independente em staging: testar projeto Edge e DB reais com role
   mínima, origem exata, provider/quota de teste e desligar apenas API antiga
   no cenário de teste. Validar captura, recuperação, atraso, expiração,
   opt-out, rate, revogação e cron. Só autorizar nova marca após comparação.
5. Jornada comercial: validar no banco staging checkout/análise de endereço/
   reserva/estoque, rastreio, operação admin e teste de gateway com conta
   isolada, assinatura de webhook e idempotência. R32 comprovou integração
   local real com PGlite e perda de resposta, mas não pagamento/entrega real.
6. PWA preview por domínio isolado, sem trocar DNS existente, verificar
   SEO/manifest/links de todas as lojas de teste, instalação OS, APIs no
   browser móvel, cache sem PII, compressão HTTP e acessibilidade. Depois,
   rollout progressivo e rollback de rotas. Manter features incompletas
   identificadas, não oferecer tela mock como funcional.
7. WhatsApp, notificações e IA: homologar sessão de teste, consentimento,
   opt-out, revisão humana, quota e revogação; sem ativar disparos automáticos
   até validar **todas** as rotas legadas que poderiam bypassar os guardas.
8. Homologar native Android/iOS com o piloto aprovado e processar os testes
   e requisitos do documento `native-release-preflight.md`. Publicação e
   troca de produção só num novo ciclo aprovado.

## Matriz de controles (nomes no código, não comandos de ativação)

| Área | Migração / requisito | Controle |
|---|---|---|
| Radar | native-radar-pilot, depois native-radar-jobs e native-radar-auth; tabela radar_pilot_brands, role mínima, login_enabled_brands explícita | RADAR_PILOT_ENABLED, RADAR_JOBS_ENABLED, RADAR_AUTH_ENABLED; RADAR_DATABASE_URL, RADAR_ALLOWED_ORIGINS, segredos JWT/ticket/worker/sessão distintos, provider dedicado e quota. HMAC de rate de login tem domínio separado sob a chave de sessão. |
| Estoque/PDV | native-order-operations; native-inventory-operations; opt-in por marca/produto | native_order_pilot_brands, native_inventory_pilot_products; reconciliar estoque/filas, sem seed real automático. |
| Loja e checkout | native-store-settings, native-public-checkout; depois holds, postal, tracking | NATIVE_STORE_SETTINGS_ENABLED, NATIVE_PUBLIC_CHECKOUT_ENABLED, NATIVE_CHECKOUT_HOLDS_ENABLED, NATIVE_CHECKOUT_POSTAL_ENABLED, NATIVE_CHECKOUT_TRACKING_ENABLED; chaves HMAC checkout/tracking separadas; inscrições por loja. |
| Worker de reserva | native-checkout-holds e reconciliação | NATIVE_CHECKOUT_HOLD_WORKER_ENABLED só após prova de concorrência e expiração. |
| Gateway | native-checkout-stripe-test; conta TEST e webhook verificados | NATIVE_CHECKOUT_GATEWAY_TEST_ENABLED + NATIVE_CHECKOUT_TEST_DB_ACK só em banco isolado. Worker NATIVE_CHECKOUT_GATEWAY_TEST_WORKER_ENABLED separado, não usar tokens live. |
| PWA | build web e domínio de preview isolado | NATIVE_FLUTTER_WEB_ENABLED, NATIVE_FLUTTER_WEB_ACK=isolated-preview-host, NATIVE_FLUTTER_WEB_ORIGIN, NATIVE_FLUTTER_WEB_ROOT; sem DNS/produção até validar. |
| Avisos/tarefas | native-notifications antes de native-platform-actions; native-notification-preferences | NATIVE_NOTIFICATIONS_ENABLED, NATIVE_PLATFORM_ACTIONS_ENABLED, NATIVE_NOTIFICATION_PREFERENCES_ENABLED. Não ativa push. |
| Campanhas e fluxos | native-campaign-planning, native-campaign-strategy, native-flow-planning, native-automation-drafts | NATIVE_CAMPAIGN_PLANNING_ENABLED, NATIVE_FLOW_PLANNING_ENABLED, NATIVE_AUTOMATION_DRAFTS_ENABLED; somente planejamento, não habilitar executor/disparo. |
| Afiliados | native-affiliate-review | NATIVE_AFFILIATE_REVIEW_ENABLED; anotação/revisão, não aprovação/pagamento. |
| Conta | native-account-settings | NATIVE_ACCOUNT_SETTINGS_ENABLED por usuário; validar troca de senha, revogação de sessão legada ainda pendente. |
| Galeria privada | native-gallery-private | NATIVE_GALLERY_ENABLED por marca; limites de storage, não tornar pública automaticamente. |
| Privacidade | native-privacy-intake | NATIVE_PRIVACY_INTAKE_ENABLED por usuário, responsável e processo integral de exclusão antes de ativar. |

Não compartilhar segredos ou chaves no chat, no código, nas capturas ou no
build. Não confundir inscrição em QA com autorização de produção. A matriz
não é lista exaustiva de variáveis: seguir os documentos de cada piloto
e o código exato versionado, com revisão DBA e de operações.

## Critério de liberação e reversão

Cada fase precisa de evidência (HTTP, banco, tela, contadores, isolamento,
perda de resposta, retomada, limites) e prova de reversão. Primeiro fechar
flags que iniciam trabalho, reconciliar operações/recebimentos/recibos
pendentes e então desligar a integração/rota via configuração; não apagar
tabelas ou repetir uma operação incerta. Provar saúde após mudança.
A interface Flutter é incremental; a API e o sistema legado são preservados
até cada função passar homologação com o mesmo contrato.

### Trava de fornecedor (última revisão)
A captação gerenciada está bloqueada no código até escolher fonte com direitos
de CRM persistente/mapa/export e concluir teto de orçamento compartilhado.
A evidência QA sintética continua válida. Ver radar-provider-readiness.md.
Geoapify é uma candidata, sem troca ou chamadas reais efetuadas.

### Conferência de público para campanhas (R37)
`native-campaign-audience.sql`, flag `NATIVE_CAMPAIGN_AUDIENCE_ENABLED=true`
somente junto ao piloto de planejamento por organização em staging.
Sem ingestão confiável, não preencher provas a partir de registros legados.
A revisão retorna somente agregados; veja `native-campaign-audience.md`.

### Laboratório de fila de campanhas (R38)
`native-campaign-sandbox.sql` e flag `NATIVE_CAMPAIGN_SANDBOX_ENABLED=true`
somente junto ao piloto de planejamento por organização em staging.
Nenhuma conexão real ou agendamento. Veja `native-campaign-sandbox.md`.
