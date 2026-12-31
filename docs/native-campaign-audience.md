# R37 — Revisão de público elegível

O botão **Revisar público elegível** em Campanhas abre uma conferência
somente de leitura da versão salva, não arquivada, com segmento e limites
definidos. Mudanças de rascunho exigem salvar antes de conferir novamente.
O usuário escolhe uma conta WhatsApp cadastrada na organização. Não há
seleção/exportação nominal, ativação, aprovação de envio ou fila.

## Auditoria do contrato antigo
- `wa_message_consents` tem purpose, evidence e revoked_at, mas o legado
  registra marketing automaticamente no cadastro manual de clients/customers
  e em commerce/order/checkout. O campo evidence pode ser apenas o ID do
  registro. A rota legada de consentimento aceita texto informado pelo operador.
  Além disso `hasActiveConsent` aceita brand_id nulo e o limite legado
  requireConsentForMarketing começa false. Não são comprovantes de autorização
  individual de marketing nem podem ser propagados para outro remetente.
- Membros do clube, leads, Radar, importação, cadastro e pedido não são opt-in
  de marketing. Consentimento transacional não autoriza campanhas. As fontes
  precedentes só determinam o segmento, nunca o consentimento.
- Não há prova auditada equivalente para Instagram, e-mail ou push; aparecem
  explicitamente pendentes. O status de conexão do banco não prova autorização
  do provedor para campanhas, nem entrega ou controle de cotas.

## Contrato isolado de revisão
Migração `native-campaign-audience.sql` cria somente o registro de provas;
não é aplicada automaticamente. RLS, acesso público revogado, nenhuma rota
de concessão, importação automática ou backfill. A ingestão confiável e
separadamente homologada de duplo opt-in do titular deve fornecer prova de
autorização ao canal/finalidade com versão do aviso, referência de evento,
data de concessão/verificação e número do remetente. Até esse processo
existir, não preencher a tabela com afirmações manuais, contatos legados
ou outros dados inferidos. As provas dos testes são exclusivamente fictícias.
É necessário aprovar a integração de coleta/revogação e a role de escrita
dedicada antes de disponibilizar em produção.

POST /api/campaigns-native/audience-options e /audience-preview exigem
dono, marca ativa explícita, entitlements de campanhas, versão exata salva,
pilot de planejamento e flag NATIVE_CAMPAIGN_AUDIENCE_ENABLED=true.
Contas somente admin, created_by e brand_id exatos; seleção explícita do
ID, status cadastrado e remetente internacional brasileiro. Troca do número
do remetente invalida a prova anterior. Snapshot REPEATABLE READ READ ONLY,
statement_timeout 5s, row_security=off para impedir ocultação silenciosa
dos bloqueios por RLS (se a role não puder ver todas as supressões, erro).
Sem migração/fonte, escopo, conta ou revisão válidos: nenhuma autorização,
nenhuma contagem parcial. O máximo de conferência é 20 mil registros do
segmento (não se escolhe uma amostra arbitrária), 100 contas.

Clientes ativos, leads não perdidos/inativos (owner_user_id canônico,
user_id somente se coluna de proprietário inexistente) e assinantes ativos
não cancelados são lidos no escopo exato; sem coluna de marca não há fallback.
Somente números brasileiros internacionais completos, sem inferir DDI/DDD,
são candidatos; números incompletos/formatos incompatíveis não elegíveis.
Duplicatas por número canônico consolidadas. Descadastro global por telefone,
alias local/0055 e e-mail (inclusive de duplicata/alias inválido), bloqueios
vigentes globais/dono/marca, autorrevogação da prova ou consentimento de
marketing revogado no legado e próprio número da conta são negativos
independentes; precedência: descadastro, próprio número, bloqueio, revogação,
prova. Um bloqueio de outra organização não é usado como autorização nem
atravessa o escopo. Sem prova exata não elegível. Concessões futuras ou
incompletas não contam. Agregados exclusivamente, sem IDs de destinatários,
números, e-mails, provas, exportação, recibo ou token de envio.
Teto e dias são teóricos, limitados pelo menor de elegíveis e alcance
planejado; nenhum calendário, aprovação ou quota global efetivados.
Cada reconsulta refaz toda a análise; um relatório não é autorização.

## Próxima rodada
Executor sandbox com provedor falso, aprovação vinculada à revisão,
instantâneo de público, conta/remetente e canal. Checagem de prova, opt-out,
bloqueio, canal e orçamento/cotas imediatamente antes de cada despacho,
lease, pausa/stop e recuperação durável de ACK incerto sem reenvio cego.
Nenhum disparo real, DDL, agendamento, integração ou publicação nesta rodada.
