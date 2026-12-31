# Central do afiliado Flutter — resumo, pedidos e carteira

Escopo: aplicativo independente do afiliado, não o app da organização.
Fonte comparada: `911bf9f4b1134c3219cebd94cee640d0db1834d1`, arquivos
`AffiliateAppPage.tsx`, `AffiliateOrdersHub.tsx`,
`AffiliateCommissionCard.tsx`, `AffiliatePixSettings.tsx` e
`src/routes/affiliateApp.ts`. Rotas Flutter: resumo, vendas, comissoes, saques,
pagamentos. O shell e autorização são do portal principal. API de leitura
`/api/affiliate-app/native-commerce/{overview,orders,finance,catalog}`.

## Implementação
- Resumo: volume de pedidos atribuídos (não faturamento liquidado), conversões,
  cliques, em andamento, saldo indicativo, ações e histórico recente. Sem
  mocking em execução real. Os outros módulos do portal são destinos de navegação.
- Pedidos: consulta paginada de 25, filtros de estado, itens (até 8), total,
  status, forma de pagamento e data. O compositor escolhe itens do catálogo
  ativo por owner/brand, quantidades inteiras (1–100, máximo 30 produtos),
  modalidade pretendida, prévia de preço de catálogo e confirmação. Rascunho
  pode ser reaberto/editado por revisão; recuperação de ACK por recibo idempotente
  e repetição exclusivamente do mesmo identificador/payload. Rascunhos aceitos
  são recuperáveis após reinício pela lista escopada. Um rascunho não é pedido:
  não envia nome/telefone/e-mail, não reserva estoque, não cria checkout.
- Carteira: pendente, aprovado, acumulado registrado, reservado e pago; saldo
  indicativo = aprovado menos solicitado/processando/pago. Caso o ledger já
  marque vendas como pagas ou haja inconsistência, o saldo fica desconhecido,
  não zero fictício. Histórico de comissão e repasse até 100 registros,
  filtros de estado e programa, regras de programas ativos com vínculo exato
  e recursos desbloqueados. Política antiga é só referência.
- Saques: prévia local confere valor, mínimo, saldo disponível indicativo e
  presença da chave; nunca cria solicitação/transferência.
- Recebimento Pix: indica somente presença da chave antiga, tipo explicitamente
  escolhido; valida formato e dígitos de CPF, CNPJ numérico/alfanumérico,
  e-mail, telefone E.164 e chave aleatória UUID localmente. Não infere tipo,
  não mostra, envia, persiste nem verifica a chave com terceiros.

## Auditoria de segurança
O legado GET /orders filtrava por marca e cupom vazio ou não único e retornava
`o.*`, incluindo dados de cliente, token e URL de checkout. A nova projeção
exige owner/brand/affiliate user/credential registrados e marca/afiliado ativos.
Atribuição explícita por affiliate_sales tem precedência; fallback por cupom
não vazio e único (case-insensitive, na mesma organização/marca), exclui pedido
explicitamente atribuído a outro afiliado. Cada consulta de saldo/pagamento/
venda usa a tríplice chave de escopo. Não devolve dados pessoais de cliente,
chave Pix, endereço, token, URL de checkout ou chave de terceiro. Sem
`getOrCreateProgramConfig` em GET (o legado criava/configurava), e sem
`ensureSchema` em leitura. Ausência de tabela principal provoca indisponibilidade;
ausência de tabela de programas é explícita. Todos os endpoints commerce são
GET e Cache-Control no-store. Drafts usam o serviço comum do portal, com flag
`NATIVE_AFFILIATE_PORTAL_DRAFTS_ENABLED`, piloto explícito de marca, referências
validadas e recepção imutável.

## Limites/gates
Atribuição por cupom de inscrição de programa não foi expandida sem conferir
reconciliação histórica; vendas explicitamente vinculadas continuam incluídas.
Históricos de carteira consultam até 100 entradas recentes, não exportação
contábil. A avaliação monetária é informativa: regras de estoque, preço por
volume/promoção/contexto, frete, cupom, consentimento, conversão, cliente e
pagamento final precisam de homologação segura. Uma cotação de catálogo não é
preço garantido. Sem venda real, pagamento, Pix, saque, outreach, chamada de
provedor, publicação, migration em produção ou registros reais. Depois de
reinício, rascunhos aceitos são recuperáveis pela lista, mas operações sem ACK
e ainda sem recibo não devem ser reenviadas automaticamente. A gravação Pix
tipada exige um contrato canônico próprio (o legado salva só valor sem tipo),
confirmação e trilha de auditoria, não reutilizar endpoint inseguro.

## Testes
7 testes backend PGlite/Express: valor e reserva, dinheiro e Key não expostos,
atribuição e vazio/colisão, isolamento de credencial, catálogo, conciliação e
config ausente, somente GET. Testes Flutter em 390/820/1440, compositor,
receipt-loss recovery e Pix tipado/saque só simulação. Capturas sintéticas com
`LC_AFFILIATE_COMMERCE_CAPTURE_DIR` e `LC_MATERIAL_ICONS`.
