# Tarefas e SLA na central Flutter (R22B)

**Piloto isolado, sem publicação.** A central de notificações agora tem
Avisos e Tarefas, mantendo a diferença entre flag de ação de um aviso
e uma tarefa operacional atribuída de verdade.

- Fonte: tabela canônica platform_actions, somente organization_id igual
  à marca ativa, assigned_to_user_id igual ao proprietário autenticado e
  app_context admin. Atribuições legadas por conta sem marca, outros usuários,
  afiliados, equipe/impersonação e aplicativos externos ficam fora do piloto.
- Lista por prioridade, prazo, estado e busca, contadores Abertas/Vencidas/
  Encerradas, detalhe responsivo e links nativos allowlisted por action_type.
  O estado vencida é calculado a partir do SLA existente; não executa scheduler,
  escalada ou reassignment. Histórico conserva status registrado; sem inventar
  conclusão ou prazo. A tela não expõe metadata_json, template variables,
  links externos ou dados de destinatários.
- Mudanças permitidas são iniciar, colocar em espera, concluir e cancelar a
  tarefa, com confirmação de usuário, revisão pessimista/otimista e log
  canônico action_logs na mesma transação. Não executa a ação comercial:
  completar tarefa não envia mensagem, paga comissão, aprova afiliado,
  cancela pedido ou altera estoque. Quando exige evidência, concluir/cancelar
  ficam indisponíveis; nenhum texto é tratado como prova. Evidências, reatribuição
  e escalada permanecem no workflow original até homologação específica.
- Observação de conclusão opcional e limitada, preserva campos privados de
  metadata e só expõe a observação autorizada. Recepção de retry é idempotente:
  operation_id, fingerprint e recibo scoped por proprietário/marca; mesma
  operação não grava segundo log. Revisão stale rejeitada antes de mudar.
- Flutter grava operação em SecureStorage separado por conta/marca **antes**
  do POST. Perda de ACK bloqueia outras mutações até consultar recibo. Tentativa
  desconhecida pode ser encerrada com confirmação e tombstone, que bloqueia
  pacote atrasado. Não repete automaticamente POST de alteração. Se storage
  falhar, consulta continua sem possibilidade de escrever.

## Homologação
Aplicar docs/migrations/native-platform-actions.sql somente em banco QA com
schema existente de platform_actions/action_logs e R22A instalado. A opção
NATIVE_PLATFORM_ACTIONS_ENABLED=true e a inscrição da marca na tabela
native_notifications_pilot_brands são deliberadamente independentes da
produção/worker. Nenhuma tarefa é criada ou encerrada em um banco real.

QA PostgreSQL/PGlite e Express com duas marcas fictícias, revision conflict,
evidence guard, rollback/recibo, Flutter/Chromium nos três tamanhos com
ACK de início perdido e recuperado sem segunda transição, conclusão anotada.
