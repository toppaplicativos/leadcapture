# Checkout online em sandbox (Rodada 19B)

## Limite deste piloto

O leitor de cartão hospedado Stripe TEST foi preparado no código, **sem
conectar conta externa, obter credenciais reais, efetuar cobrança ou publicar**.
A opção aparece apenas em loja de QA explicitamente inscrita, com flags
específicas e conta Stripe de teste confirmada. Pix e cartão combinado com
a loja permanecem separados. Mercado Pago, Pix online, modo live,
parcelamento, taxas, reembolso e conciliação bancária real ainda requerem
homologação própria. Nunca marque pedido real como pago através de sandbox.

## Arquitetura e garantia

1. Quote confirma produtos, preços, cupom, frete, loja/marca, método e
   moeda BRL. O modo sandbox só aceita cartão e valor entre R$1 e R$10 mil.
   A reserva de 45 minutos começa no banco. Pedido, estoque, cupom,
   intenção de pagamento e recibo são transacionais, ainda sem chamada
   externa. A criação do link é uma ação separada.
2. Antes de criar o checkout hospedado, grava-se o estado starting e uma
   identificação durável. A chamada usa chave de idempotência Stripe fixa
   por intenção e parâmetros imutáveis, sem fallback para cartão real,
   outra conta ou outro provedor. Se a resposta for perdida, a revisão
   retém a reserva, e apenas a mesma intenção pode ser recuperada.
   A janela inicial termina quando restarem menos de 31 minutos (Stripe
   exige pelo menos 30 minutos para expirar uma nova sessão).
3. O servidor verifica o identificador da conta Stripe, chave de teste,
   sessão cs_test, finalidade payment, currency BRL, amount_total,
   identidade do pedido/loja/intenção, retorno exato, prazo e método card.
   O pagamento somente se confirma com sessão complete/paid **e**
   PaymentIntent expandido succeeded, livemode=false, amount e
   amount_received exatos e metadata correspondente. O app nunca fornece
   o valor para o provedor nem aceita redirect como prova.
4. Webhook isolado `/api/native-gateway-test/webhook` recebe body raw
   (antes do JSON global), HMAC e timestamp, somente eventos test
   checkout.session.completed/expired. A assinatura não basta para
   marcar pago: o servidor recupera a sessão e o PaymentIntent diretamente.
   Um evento sem resposta de criação pode recuperar a sessão por metadata
   da intenção, se a operação foi iniciada. Evento repetido/concorrente
   não repete a baixa; o recibo do pedido, estoque e estado da intenção
   são confirmados na mesma transação e com referência do provedor única.
5. Pedido test pago tem stage paid_gateway_test (não paid_manual). Os
   controles de recebimento manual/cancelamento administrativo ficam
   bloqueados enquanto a intenção governa a reserva. O histórico e
   estoque distinguem a confirmação de teste. O worker manual não libera
   esses holds.
6. Prazo local ou falta de resposta não prova ausência de pagamento.
   Provider open após prazo é expirado e o servidor consulta novamente.
   Só libera reserva se o provider confirma expired/unpaid e PaymentIntent
   inexiste ou está canceled, sem recebimento. Uma intenção que nunca foi
   iniciada pode expirar sem consulta; se a criação ficou incerta, mantém
   hold em revisão até a conciliação de sessão/evento. Nunca devolver
   estoque automaticamente após um timeout de cobrança.
7. O Flutter apresenta opção “Cartão online • TESTE”, reserva, botão
   específico de preparar sessão, URL somente HTTPS checkout.stripe.com
   com sessão cs_test e botão de abrir explícito. Não coleta números de
   cartão, não abre link automaticamente, nunca aceita URL de outro host.
   A confirmação pode ser consultada após reabrir a vitrine com o token
   de recuperação guardado. O usuário vê aviso “AMBIENTE DE TESTE”.

## Homologação futura (não executada)
- Validar o esquema isolado de QA e guards de pedido/estoque; aplicar
  `docs/migrations/native-checkout-stripe-test.sql` após a migração de holds.
  Nenhuma loja habilitada pela migração. Não aplicar no ambiente real.
- Cadastrar somente uma loja de QA em native_gateway_test_stores com
  usuário/marca exatos e ID acct_ de sua conta Stripe sandbox. Habilitar os
  pilotos de checkout, estoque e holds já existentes.
- Secrets/env exclusivamente no servidor:
  `NATIVE_CHECKOUT_GATEWAY_TEST_ENABLED=true`,
  `NATIVE_CHECKOUT_TEST_DB_ACK=isolated-test-database` (verificar fisicamente
  que a DB é descartável), `NATIVE_STRIPE_TEST_KEY` (sk_test_ somente),
  `NATIVE_STRIPE_TEST_ACCOUNT`, `NATIVE_GATEWAY_TEST_RETURN_ORIGIN`
  (origem HTTPS exata de QA; sem caminho/query),
  `NATIVE_STRIPE_TEST_WEBHOOK_SECRET` (whsec_ próprio do endpoint QA).
  Nenhum segredo dentro de Flutter ou repositório. Não usar chave live.
- Configurar webhook de sandbox somente com autorização apropriada, testar
  cartão de teste do provedor e eventos não sensíveis. Conferir conta,
  moeda BRL, valor, recibo, erro de assinatura, eventos duplicados,
  expiração, recuperação de ACK e conciliação. Certificar termos, regras
  de app-store, pagamentos e privacidade antes de qualquer modo real.
- Worker pontual do checkout (`node dist/workers/nativeCheckoutExpiry.js`)
  pode reconciliar até dez intenções por execução quando
  `NATIVE_CHECKOUT_GATEWAY_TEST_WORKER_ENABLED=true`. Não cria sessões
  automaticamente; somente consulta/expira as já gerenciadas e finaliza
  holds nunca iniciados. Não foi agendado ou executado contra provedor.
  Em caso de desligamento, primeiro reconciliar todas as intenções; não
  remover segredo/flag deixando sessão remota aberta ou pagamento incerto.
- Ambiente pago real deve ter adapter, autorização, segregação e
  controles adicionais (refunds, disputas, webhook secret rotation,
  recuperação segura de conta/intent e auditoria); fora deste piloto.

## Verificação local
Testes PostgreSQL PGlite com fixture de duas marcas, adaptador Stripe
injetado e HTTP simulado. Assinatura raw verificada com HMAC,
gate test key e conta, parâmetros estáveis, registro durável, confirmação
simulada com PI verificado, rejeição de live/valor/metadata/URL errados,
expiração, perda do ACK, replay de webhook e preservação do estoque em
estado incerto. Flutter testado nos 3 tamanhos, com callback de URL de
teste interceptado; nenhum site Stripe de pagamento foi aberto.

Fontes oficiais: [criar sessão](https://docs.stripe.com/api/checkout/sessions/create),
[objeto Checkout](https://docs.stripe.com/api/checkout/sessions/object),
[expirar sessão](https://docs.stripe.com/api/checkout/sessions/expire),
[idempotência](https://docs.stripe.com/api/idempotent_requests).
