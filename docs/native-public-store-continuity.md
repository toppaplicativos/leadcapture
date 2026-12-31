# Continuidade da vitrine pública (aliases legados)

Auditado no commit `ecdc203c8b7b11686b9a30dfb5b6fd12884979ef`: `frontend/src/App.tsx`, `pages/CheckoutPage.tsx`, `pages/OrderPage.tsx`, `pages/HistoryPage.tsx`, `pages/ClubPage.tsx`, `pages/AffiliateRedirectPage.tsx`, `src/routes/nativeStorefront.ts`, `src/services/nativeStorefront.ts`, `src/routes/subscriberClub.ts` e `src/routes/storefront.ts`.

## Rotas e comportamento

| Origem pública | Destino Flutter | Estado |
| --- | --- | --- |
| `/loja/:slug`, `/catalogo/:slug`, `/vitrine/:slug` | `/vitrine/:slug/` | Catálogo existente, identidade ativa exata pelo backend `storefront-native`. Alias antigo resolvido pela mesma identidade de loja. |
| `.../produto/:produto` | `/vitrine/:slug/produto/:produto` | Detalhes existentes, apenas listagem pública ativa da loja. |
| `.../sacola`, `.../cart` | `/vitrine/:slug/sacola` | Abre a mesma sacola nativa, persistida pelo ID imutável retornado, sem reserva/pagamento. |
| `.../checkout` | `/vitrine/:slug/checkout` | Nova entrada direta: recupera operação pendente do ID exato da loja; se não houver, exige sacola nativa válida e reconsulta preço/estoque antes de entrar no CheckoutPage existente. Nunca envia automaticamente. |
| `.../pedido` | `/vitrine/:slug/pedido` | Acompanhamento nativo pelo código opaco; fragmento exato de 64 caracteres hexadecimais mantido apenas em memória. |
| `.../historico` | Acompanhamento nativo, histórico apenas deste aparelho | Não migra busca legada por e-mail/nome/estabelecimento. Nenhuma consulta usando identificadores pessoais. |
| `.../clube` | `/vitrine/:slug/clube` | Verifica catálogo e identidade da marca; informa que benefícios/adesão ainda não estão confirmados. Link explícito à loja original, quando destino distinto configurado. Não chama `join`/ `lookup` ou faz novo cadastro. |

**Privacidade e guardrails:** o legado monta query por `order_number` e `phone` após checkout; usa histórico por e-mail/nome e adesão de clube com telefone, CPF, endereço e possível e-mail de boas-vindas. A entrada nativa não encaminha nada disso; somente preserva `ref` e `cupom` validados, e marcador de indicação inválida (não converte em venda comum). Rejeita URL absoluta, separadores codificados, segmentos extras, rota administrativa sem slug (por exemplo `/loja`) e destinos não autorizados. O backend público atual não contém endpoint de identidade autenticada de cliente. A consulta legada do Clube resolve slug apenas por LOWER + status com LIMIT 1, sem o mesmo join forte de marca ativa/proprietário/alias e sem resposta com identidade forte da loja; não foi consumida como se equivalente à API nativa.

**Handoff legado:** somente por gesto explícito e HTTPS, default `app.leadcapture.online` durante preview dedicado, opcional `LEADCAPTURE_LEGACY_PUBLIC_ORIGIN` configurado para destino separado. Bloqueia quando o host de origem Flutter é o mesmo, para não entrar em ciclo após migração; não encaminha telefone, e-mail, fragmento ou token. Carrinhos React e Flutter não são automaticamente transferidos. O usuário pode revisar produtos na vitrine original. As referências de comissão continuam sendo tratadas na loja original enquanto a homologação nativa não comprovar o contrato.

**PWA:** a navegação interna usa slug canônico efetivamente retornado pela API quando conhecido; a sacola continua associada ao ID imutável. O servidor do preview deve validar identidade antes de canonicalizar aliases e servir a mesma shell. Manifest e escopo existentes mantêm a raiz `/vitrine/:slug/`, impedindo vazamento para slug prefixado. O roteador Flutter sozinho não configura DNS/CDN/service worker nem valida instalação física. Não foram publicados patches ou alteradas contas reais.

**Testes:** novas verificações por parser e widgets com API fixture pura, incluem prefixos públicos, PII/fragmentos, referência inválida, marca antiga resolvida à canônica, sacola e checkout em três larguras, recuperação de pedido sem nova compra, continuidade de volta à vitrine em entrada fria, clube sem cadastro e tracking apenas por código. Capturas realizadas pelo Flutter widget test, não produção.
