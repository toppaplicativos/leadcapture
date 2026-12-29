# Reservas de checkout com prazo (Rodada 19A)

## Contrato, proteção e experiência
O checkout manual existente permanece inalterado por padrão. Uma loja
explicitamente inscrita em `native_checkout_hold_pilot_stores`, com o
servidor `NATIVE_CHECKOUT_HOLDS_ENABLED=true`, pode configurar prazo entre
5 e 60 minutos. Quote mostra o prazo; pedido e reserva no estoque continuam
na mesma transação, com expiração persistida em `native_checkout_holds`.
O Flutter apresenta prazo antes da confirmação, relógio de referência após
recebimento do pedido e consulta do recibo. O horário do banco, não do
aparelho, define a expiração real.

- Não é cobrança online. Uma transferência enviada fora do prazo ou ainda
  não registrada deve ser revisada pela loja; não aceite manualmente como
  pagamento confirmado de uma reserva expirada. A interface avisa para
  confirmar com a loja antes do prazo.
- Checkout expirado não volta a ser disponível até a liberação ser confirmada.
  A liberação cancela o pedido ainda não pago, devolve a disponibilidade,
  registra movimento, timeline e aviso, e devolve o uso de cupom reservado
  uma única vez sem apagar a linha histórica de redemption. Pedidos pagos
  antes do prazo têm hold settled; não são liberados pelo worker.
- Concorrência usa o mesmo lock canônico das operações de pedido e recibos
  idempotentes, e o mesmo guard de estoque. Se inventário, metadata ou
  cupom não reconciliar, rollback integral mantém estoque reservado em
  vez de inventar disponibilidade; worker conta revisão. Uma falha em
  outro pedido expirado não derruba as opções públicas (savepoint).
- Consulta do recibo reavalia a expiração; a sacola mantém token de
  recuperação enquanto a reserva ativa permanece. O marcador de pedido
  aceito impede re-limpar uma sacola nova ao atualizar o recibo.
- Admin enxerga o prazo e não pode registrar pagamento em uma reserva
  vencida. Cancelamento/expiração não envolve estorno, pois este piloto
  não cobra. Não implantar para fluxos que aceitem pagamento por outro
  endpoint/gateway sem antes reconciliar seus estados.

## Implantação (não realizada)
Aplicar `docs/migrations/native-checkout-holds.sql` somente após revisar
schema de checkout e de pedidos/estoque nativos, políticas RLS e as oito
proteções de mutações legadas. Nenhuma loja é inscrita automaticamente.
Validar em base isolada e provar que pagamento, reserva, cupom e cancelamento
ficam consistentes. A migration não altera globalmente os pedidos legados.

Worker independente de sessão do comprador: build Node normal + executar
`node dist/workers/nativeCheckoutExpiry.js` em ambiente explicitamente
configurado, com `NATIVE_CHECKOUT_HOLD_WORKER_ENABLED=true` e URL de banco
isolado. Uma execução limitada a dez reservas vencidas, sai após concluir e
informa somente totais (exit 2 = revisão). Não há cron ou timer instalado
automaticamente. Operador pode programar em ambiente de homologação após
validar conexões, orçamento e permissões; nunca executar com credencial
de produção sem autorização. Consultas públicas podem liberar até uma
reserva relacionada à loja, mesmo antes da execução agendada.

Testes em PostgreSQL PGlite verificam escopo, prazo, pagamento tardio
recusado, pagamento antes do prazo, liberação de produto/cupom uma vez,
worker desativado por padrão, recuperação e rollback em inconsistência.
Testes Flutter nos três tamanhos verificam comunicação do prazo e
atualização do recibo preservando uma nova sacola. Sem pagamentos reais,
publicação, mudança no banco de produção nem cron ligado.
