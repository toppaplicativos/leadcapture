# Checkout de entrega: consulta CEP e revisão da loja (rodada 20B)

**Não implantado.** Piloto separado do checkout público e da reserva temporária.
Os testes usam referência postal fictícia, requisições interceptadas e PostgreSQL
isolado (PGlite). Não houve consulta a provedor real nem mudança de produção.

## Comportamento

- A loja habilita explicitamente BrasilAPI CEP v2 **ou** ViaCEP, dentro de um
  âmbito exato de loja/owner/marca. Consulta por clique, não autocomplete em massa.
  A configuração de frete anterior continua sendo referência; o piloto limita
  o preço à política de taxa fixa por prefixos já registrada (não calcula
  distâncias de rota). A seleção do provedor não altera a configuração legada.
- A consulta aceita apenas oito dígitos e usa HTTPS fixo, deadline de seis
  segundos, recusa redirecionamento e resposta >16 KiB. Nenhum nome, número,
  complemento, contato, credencial ou coordenada é enviado. Cache de CEP público
  por sete dias (ausência por 30 minutos), quota transacional 300 tentativas/dia
  globalmente e 1–100 por loja (padrão 30), inclusive em falhas; baixa frequência
  e limpeza de entradas vencidas. Não há fallback pago ou operação em lote.
- A referência de CEP preenche cidade/UF e rua/bairro quando existentes. O
  número e complemento são do cliente. Uma resposta tardia não altera outro
  CEP nem campos que a pessoa editou durante a consulta.
- O servidor confere a referência postal armazenada, nunca aceita status de
  verificação vindo do navegador. `cep_matched` significa CEP e rua/bairro
  coerentes, **não** valida a existência do número/prédio ou a distância real.
  Divergência de campos conhecidos exige correção; uma referência parcial,
  indisponível ou não localizada permite `manual_review`, se a loja habilitou
  isso e tem reserva temporizada. Cartão online de teste exige CEP coerente;
  retirada permanece disponível conforme política.
- O pedido em revisão fica reservado, sem pagamento online. O cliente vê
  aviso explícito para não pagar antes da confirmação. A loja vê o endereço
  no fluxo administrativo autorizado; confirma somente após verificar entrega
  e endereço; o ato incrementa a revisão, registra evento e recibo idempotente,
  não baixa estoque, não altera preço nem registra recebimento. Pagamento manual
  antes dessa confirmação é recusado no servidor, mesmo via chamada direta.
  Reserva vencida não pode receber confirmação de endereço. Se impossível
  entregar, a loja cancela o pedido não pago; a liberação é atômica pelo motor
  de reservas. Consulta pública mostra apenas status, sem rua/número/contato.
- Endereço incorreto não é editado silenciosamente; cliente corrige antes
  de confirmar, ou cancela e registra novo pedido após conversa com a loja.
  Reprecificação/reentrega ainda requer fluxo próprio.

## Homologação isolada

1. Aplicar `docs/migrations/native-checkout-postal.sql` **apenas em banco QA**,
   após migrações de pedidos, checkout e reservas. RLS ativa e sem grants
   anon/authenticated. Revisar papéis de backend antes de qualquer publicação.
2. Manter `NATIVE_CHECKOUT_POSTAL_ENABLED` desligada por padrão. Habilitar
   loja de teste e escolher `provider`, `policy`, `daily_limit`; se
   `manual_review` sem reserva temporizada efetiva, fluxo passa a
   `verified_only`. Revalidar escopo e prefixo a cada lookup.
3. Conferir regras de disponibilidade e uso dos provedores antes de habilitar
   chamadas externas: https://viacep.com.br/ e
   https://github.com/BrasilAPI/BrasilAPI. O CEP v2 pode incluir localização
   aproximada, por isso nenhuma coordenada entra neste fluxo. Não usar
   endpoints públicos como serviço de consulta massiva. Validar SLA,
   acessibilidade, concorrência real e política de retenção no ambiente QA.
4. Confirmar entrega completa: consulta, revisão, registro, expiração,
   controle da loja, tentativa de pagamento antes/depois, isolamento e
   cancelamento, com dados sintéticos. Só então planejar ativação por loja.
