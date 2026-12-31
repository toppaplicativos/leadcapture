# Acompanhamento público de pedido (Rodada 20A)

## Experiência
- Após confirmar um pedido, o checkout entrega um código seguro de
  acompanhamento (quando a loja está inscrita no piloto). O aplicativo
  conserva somente código, referência do pedido e expiração no dispositivo,
  sem nome, telefone, e-mail, endereço ou detalhes de cartão.
- “Meus pedidos” na vitrine abre a consulta pública, sem criar conta. O
  comprador pode salvar/remover o registro local, colar um código recebido,
  atualizar a confirmação, copiar o código, ou copiar link no navegador.
  O link usa `/vitrine/<slug>/pedido#<codigo>`; o fragmento não é enviado
  ao servidor HTTP. Não encaminhar o código a terceiros sem consentimento.
- Tela responsiva mostra a situação atual, data da última verificação,
  valor, quantidade, retirada/entrega, histórico real de estados e
  prazo de reserva. Não inventa dados de rastreamento de entregador/GPS.
  O gateway TEST mantém o aviso específico. Se a consulta falhar, o app
  mantém o último estado confirmado marcado como desatualizado.

## Contrato de segurança
`POST /api/storefront-native/public/stores/:slug/checkout/track` aceita
`store_id` e `code` no JSON, sem token de login. Sem código na URL,
cache de resposta, PII ou dados de gateway. Token de 256 bits gerado via
HMAC-SHA256 (chave dedicada de 32 bytes, nonce aleatório por pedido,
store/owner/brand/order no payload), persistido somente como hash e nonce,
com 7–90 dias de prazo e revogação. O recebedor original pode recuperar o
mesmo código através do recibo autenticado por operação anterior; a
consulta pública somente retorna os campos de acompanhamento, sem
emitir o código ou permitir mutações de pedido. Caso uma reserva manual
já esteja vencida, a consulta reutiliza a reconciliação atômica existente;
nunca cancela uma reserva gateway sem prova do provedor. Uma loja
temporariamente fechada continua permitindo consulta enquanto a unidade
pública continua ativa e o código está válido. Troca de owner/marca ou
arquivamento exige revisão operacional. Sem reemissão retroativa de códigos
para pedidos existentes.

## Homologação não executada
Aplicar `docs/migrations/native-checkout-tracking.sql` após o checkout
nativo somente em QA. Nenhuma loja é inscrita por padrão. Habilitar o
piloto da organização fictícia e `NATIVE_CHECKOUT_TRACKING_ENABLED=true`,
`NATIVE_CHECKOUT_TRACKING_KEY` 64 caracteres hexadecimais aleatórios,
distinta da chave de checkout, exclusivamente no servidor. Guardar a
chave enquanto códigos anteriores puderem ser recuperados; mudança de
chave não invalida o hash de códigos já emitidos mas impede rederivá-los
via recibo até procedimento de rotação/reescrita revisado. Pode revogar
individualmente por `revoked_at`; desativar o piloto bloqueia a consulta
global até nova homologação. Verificar índice único, escopo, RLS, logs
HTTP sem body de código, expiração, revogação e privacidade em banco real.

Testes PostgreSQL local confirmam código opaco, nenhuma informação pessoal
na resposta, isolamento de marca, sequência real de eventos, consulta
de loja temporariamente fechada, revogação e expiração. Flutter testa
histórico local, navegação por fragmento sem login, confirmação perdida,
consulta indisponível e layouts mobile/tablet/PC. O código permanece
draft e não foi publicado, nenhuma compra real foi realizada.
