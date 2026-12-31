# Organização Flutter: acessos administrativos, app de estoque e Mob

Implementação incremental no app de organização. Não recria os aplicativos parceiros (Administrativo financeiro/RH, Estoque operacional e Mob entregador), nem ativa funções em produção. Capturas de homologação usam exclusivamente fixtures nomeadas QA.

## Auditoria por rota

| Legado | Entrega nativa | Limites explícitos |
| --- | --- | --- |
| `/administrativo` — `AdministrativeAppPage accessOnly` | Lista, filtros, perfis ativos, detalhes, restrição a proprietário e bloqueio/restauro do vínculo com revisão, auditoria e recibo | Cadastro de nova conta, senha e gestão de identidade global aguardam homologação; não refaz o app Administrativo de finanças/RH. |
| `/estoque` — `EstoqueAccessView` e `StockAccessManageModal` | Mantém o estoque nativo existente (produtos, movimentos, expedição) e adiciona `/estoque/acessos` com relação de gestores, integração ao estoque, link canônico pelo slug real, filtros, detalhe e bloqueio/restauro dos novos logins | Não altera dados globais do usuário, senha, exclusão, cadastro ou autenticação de outro app. Bloquear credential impede novos logins; sessões JWT legadas previamente emitidas ainda precisam de revogação no app parceiro. |
| `/entregas`, alias `/mob` — visão geral | KPIs de corridas e vínculos do Mob, lista/status/SLA, taxas operacionais | Dados reais da API local, sem fallback artificial nem reconciliação de valores não registrados. |
| Mob — Despacho | Fila de prontas/aguardando/ofertadas, entregadores aprovados/disponíveis, avaliação local de capacidade de candidato para corrida sem atribuição comprovada | Sem envio, atribuição, reserva, criação ou roteirização externa. Compatibilidade de frota, multi-stop e execução dependem de homologação integrada. |
| Mob — Configuração | Configuração operativa/tarifária/prova/geofence/retention, cotação determinística por km, fixo e faixas já configuradas; edição confirmada de parâmetros locais, tarifa e capacidade com revisão e recibo, quando habilitada | Não permite habilitar Mob/auto-distribuição, alterar prova, política GPS ou modo de produção. Regras avançadas existentes preservadas; zonas não simuladas. |
| Mob — Entregadores | Vínculos, filtros, disponibilidade/status/cadastro/rating/carga e detalhes minimizados | Sem CPF, PIX, documentos, contato global ou localização de outra marca. Não dispara aprovação, convite, rejeição ou mensagens; esses fluxos dependem da integração real. |
| Mob — Frota | Veículos, disponibilidade, capacidade, tipo, manutenção agendada/andamento | Cadastro, alteração de veículo, documentos, compatibilidade, aprovação e gestão de manutenção não ativados. |
| Mob — Corridas | Listagem 100 por página, busca local/página, estado, data, responsável, taxa, SLA, detalhe | Sem PIN, OTP, contato, token de rastreio, prova ou link privado. Não cria, atribui, encerra ou altera corridas. |
| Mob — Mapa | Diagrama geográfico de pontos recentes (máx. 15 min) vinculados à entrega ativa e vínculo aprovado nesta marca, rotas registradas | Não usa posição global do entregador, mapa externo ou tile provider; navegação/tile real e operação em tempo real ainda pendentes. |
| Mob — Financeiro | Períodos 7/14/30/90 dias, totais/dias, taxas marcadas, repasses registrados e quantidade sem valor | Não presume 70% de repasse; não são comprovantes financeiros. Não efetua cobrança, pagamento, exportação real ou reconciliação COD/transferência. |

## Riscos legados observados (não modificados nesta rodada)
- `src/routes/auth.ts` POST stock-access reutiliza e altera senha/identidade global de qualquer staff encontrado pelo e-mail; PATCH/deactivate/reactivate/password/delete filtram por owner, não obrigatoriamente por brand. Alterações de e-mail/senha em uma marca podem impactar outras marcas.
- `src/routes/administrative.ts` POST access reutiliza conta staff existente e substitui password_hash global antes da associação ao papel. Não reusar como criação nativa.
- `src/routes/stockApp.ts` valida credential_type do JWT, mas o bloqueio de credencial não assegura revogação imediata de todos os tokens anteriores; tela descreve exatamente bloqueio de novos logins.
- Mob legacy `getOrCreateSettings` e RBAC listRoles/ensureSchema podem gravar/seed em GET; novo serviço seleciona linhas existentes em transação REPEATABLE READ somente leitura. Sem SELECT * do domínio e sem dados pessoais desnecessários de entregadores.
- Mob legacy usa posição global do courier; nova projeção GPS exige ponto ligado simultaneamente ao courier, entrega ativa, owner, brand e associação aprovada.
- Legacy finance infere payout de 70% em ausência de valor; a nova API separa desconhecido de valor registrado.

## Contrato e gates
Mount: `app.use('/api/org-operations-native', nativeOrgOperationsRoutes)`. 
GET administrative, stock, mob/:tab. POST mob-quote calcula usando parâmetros vigentes e não grava. PATCH administrative/:id, stock/:id exigem `confirm: true`, fingerprint de revisão, operation_id de 32 hex, dono real da organização, status ativo e opt-in `NATIVE_ORG_ACCESS_MUTATIONS_ENABLED=true` + `native_org_operations_pilot_brands.enabled=true`. 
PATCH mob-settings requer gate independente `NATIVE_ORG_MOB_SETTINGS_ENABLED=true` + `settings_enabled=true`, parâmetros aprovados, revisão e idempotência; preserva settings.enabled, distribuição, notificações, proof, geofence e preço avançado. Sem chamadas externas. 
Migração `native-org-operations-access.sql` cria tabelas isoladas com RLS, sem linhas de habilitação; a migração não deve ser executada em produção antes do backup e análise de acesso. Alterações só em vínculo existente; perfil proprietário/global não é operável. Transação com brand lock, mudança+auditoria+recibo atômicas; mesma operação recupera o recibo. Erros de autorização têm código estável e não vazam detalhes/segredos. 
A interface congela operação após perda de resposta, permitindo recuperar o mesmo recibo ou conferir a consulta sem reenviar. O recibo é persistente no servidor; a tentativa pendente no cliente é mantida somente na sessão. Financeiro e GPS não originam pagamentos ou mensagens.

## Testes
`node --test scripts/native-org-operations.test.mjs`: seis testes PGlite/Express reais em banco fictício; isolamento entre marcas, credenciais protegidas, replays/revisões, todas as oito áreas Mob, cotação e settings opt-in, GPS privado, sem rotas mutáveis de criação/convites/dispatch. 
`flutter test test/org_operations_pages_test.dart`: 16 testes incluindo mobile 390×844, tablet 820×1180, desktop 1440×900, navegação das oito seções nos três tamanhos (30 capturas), mapa mobile, perda de ACK no acesso, editor de parâmetros e envelope incorreto. 
Captura com `LC_ORG_OPERATIONS_CAPTURE_DIR` + `LC_MATERIAL_ICONS`. Sem leitura de dados reais, publicação, criação de conta, comunicação externa ou mudança de produção.
