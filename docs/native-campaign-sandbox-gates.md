# R42 · Proteções integradas da fila de campanhas (QA)
 
## Comportamento
O laboratório integrado é uma modalidade explicitamente escolhida na criação. Não altera filas antigas, nem interpreta os atores por número de uma fila R38 como clientes reais. Uma versão de planejamento tem apenas uma fila; não há conversão automática entre modalidades. Nova versão exige nova revisão.

Três registros independentes:
1. Canal fictício fixo `sandbox-whatsapp` por proprietário + organização, com autorização e revisão monotônica. Revogação pausa filas integradas; uma autorização posterior não reaproveita revisões anteriores.
2. Coorte exclusivamente sintética compartilhada (atores 1–3, finalidade `qa-marketing`, organização/conta exatas). Inicialmente pendente, aceite QA explícito, retirada permanente nesta coorte. Retirada bloqueia todas as etapas ainda não aceitas do ator, inclusive em outras versões e filas antigas; não apaga recibos. Nenhuma inferência a partir do CRM, pedidos, inbox, registros reais, ou laboratório de desafio R40.
3. Revisão de operador vinculada ao fingerprint do plano, versão, composição da coorte, conta, limites e revisão da autorização. Histórico de revisões de canal anteriores é conservado. Não confundir aprovação com consentimento nem com tentativa.

A API existente de comandos valida operação/revisão, escopo e flags. A fila continua manual. No limite de reserva e novamente antes de gravar uma tentativa fictícia, consulta as três proteções e a fonte. A transação compartilhada usa a mesma trava advisory por organização antes dos registros da fila; o planejamento é travado/reconferido antes do aceite. Uma mudança entre as transações bloqueia o aceite, libera a reserva comprovadamente não utilizada e recupera o contador. Uma autorização posterior não adota a reserva antiga. Se já houve aceite, a evidência é histórica e permanece reconciliável; não reativa consentimento ou etapas posteriores. Interrupção sem prova continua incerta.

O cliente Flutter expõe separadamente canal, revisão e sujeitos, bloqueia botões quando a próxima etapa não atende às condições e exige confirmação clara de ações. Após perda de resposta, atualizar antes de outra mutação. Desativação do piloto ou perda da estrutura não transforma a fila integrada em uma fila antiga. 

## Instalação isolada e testes
Aplicar somente no banco de QA, após `native-campaign-sandbox.sql` e (para callbacks) `native-campaign-sandbox-status.sql`: `native-campaign-sandbox-gates.sql`. Novo flag servidor `NATIVE_CAMPAIGN_SANDBOX_GATES_ENABLED=true`, além dos flags e piloto de planejamento/fila existentes. Nenhuma migração em produção por esta rodada. Nunca remover a marca `integrated` para desativar uma fila; desligar o flag conserva o bloqueio. RLS e revogação de permissões para clientes da API de banco. 

`RADAR_PGLITE_MODULE=... node --test scripts/native-campaign-sandbox-gates.test.mjs` usa transações reais no PGlite e injeta mudanças **após COMMIT de reserva**, antes da transação de aceite: canal, reautorização/revisão, alteração de plano e retirada compartilhada. Também testa COMMIT de aceite antes da retirada e perda de ACK, separação de organizações, compatibilidade antiga e flag desligado. Isso é uma barreira determinística em conexão única, não homologação de concorrência multi-conexão PostgreSQL. `flutter test test/sandbox_gates_test.dart` valida o contrato e os três tamanhos. Os callbacks R41 continuam separados.

## Limites de release
Não coleta consentimento real, não verifica uma identidade de cliente, não autoriza conta Meta/WhatsApp real e não recebe webhooks reais. Não conecta, envia, agenda, consome créditos, nem executa workers. Antes de um piloto de verdade: identidade confiável e aliases tipados, prova e retirada autenticadas, conta/sender verificados, limitação compartilhada real, API oficial, PostgreSQL multi-conexão, worker e recibos end-to-end. Nenhuma publicação.
