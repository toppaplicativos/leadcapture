# Organização Flutter: Clube e Avaliações

Base auditada: `ecdc203c8b7b11686b9a30dfb5b6fd12884979ef`.
Original: `frontend/src/pages/admin/club/ClubView.tsx`, `frontend/src/pages/admin/reviews/ReviewsView.tsx`, `src/routes/subscriberClub.ts`, `src/services/subscriberClub.ts`, `src/routes/reviews.ts`, `src/services/reviews.ts`.

## Paridade funcional entregue na rota nativa

- **/clube**: indicador ativo/inativo, identidade e banner, prévia do catálogo em tempo real, benefícios, desconto automático (%/fixo, mínimo e teto), frete (grátis, limiar, desconto e nota), frequência, mensalidade e lembrete, garantias, condições, atribuição de afiliado/comissão e campos obrigatórios. Edição em quatro grupos; configuração validada e salva no registro canônico `subscriber_club_config`, não em tabela paralela. A alteração exige confirmação explícita, revisão do registro e um piloto habilitado.
- **Membros**: totais/ativos/com indicação/entradas em sete dias, busca explícita, filtro, paginação de 50, contato mascarado, data/origem e indicação da mesma marca. Pausar, reativar e cancelar com confirmação e revisão; nenhum envio, adesão pública, cobrança, repasse ou execução de comissão. Campos CPF, endereço, telefone/e-mail completos, notas e metadados não são devolvidos.
- **/avaliacoes**: contagens por situação, média das aprovadas, busca produto/nome/comentário, filtro, estrelas, data, nome do cliente/produto, comentário, selo *verificação registrada* (é o registro legado, não uma verificação independente). Aprovar, rejeitar, reabrir como pendente; atualização e recomputação das avaliações aprovadas do produto em transação. Exclusão definitiva não está exposta, pois não era oferecida no fluxo original da página. Nenhuma resposta pública, mensagem ou geração externa.
- As três experiências usam layout Flutter responsivo e o menu lateral canônico DesktopMenuFrame em desktop; tablet usa editor/preview quando couber; celular usa ações compactas, filtros horizontais e botão de aplicar fixo enquanto houver alterações.

## Auditoria e correções de escopo

A implementação legada de reviews fazia PATCH/DELETE por ID sem predicado de marca na consulta do serviço; a agregação do produto também era por ID. A rota nova não chama essas mutações: exige contexto exato, usuário proprietário, organização ativa, vínculo catálogo, produto da mesma marca/usuário, revisão e confirmação. A recomputação usa somente avaliações aprovadas da marca do produto. A vinculação de afiliado do clube no legado não filtrava a marca no JOIN; a rota nativa filtra ambas. Busca por letras no legado podia incluir todos os membros porque a versão numérica da pesquisa ficava vazia; a rota nativa só adiciona busca numérica quando houver dígitos. Privilégios públicos, chaves e contatos completos não são necessários.

A API nativa não executa DDL automática em leitura, não cria configuração padrão implicitamente, não escreve em tabelas ausentes e não converte dados históricos especializados sem revisão: campos inesperados não são devolvidos, e tornam a configuração somente leitura. As regras antigas de desconto/frete e checkout não foram substituídas. O clube exige ao menos um benefício, pois o mapeamento público legado repõe os benefícios padrão em listas vazias. A interface nativa usa `getEntitlements`, `requirePermission("storefront:read")` e `storefront:write` para operações de alteração; a camada de banco volta a conferir escopo.

## Montagem e gates

Rota: `/api/club-reviews-native` (router `src/routes/nativeClubReviews.ts`).

- GET `/club`
- PUT `/club` com `{revision,confirm:true,config}`
- POST `/members` e `/reviews` com `{status,offset,search}`
- PATCH `/members/status` e `/reviews/moderate` com `{id,revision,status,confirm:true}`.

Sem piloto: consulta exibe somente dados disponíveis e escrituras ficam indisponíveis. Escrita exige `NATIVE_CLUB_REVIEWS_ENABLED=true` e registro explícito habilitado no par usuário/brand da migração `docs/migrations/native-club-reviews-pilot.sql`. Esta migração **não foi aplicada em produção**, sem alterações reais, clientes, cobrança, convites ou moderação real. Depois de backup, autorização e staging, validar checkout, publicação da avaliação no catálogo e consistência com a vitrine original; validar identidade real de afiliados e política de coleta/consentimento antes do piloto. As rotas legadas continuam como estavam, incluindo as falhas identificadas; esta rodada não as publica nem altera.

## Evidência

- Node/PGlite + Express: configuração estrita; escopo, contatos mascarados, busca; gate, atualização e revisão; moderação, agregação e isolamento; contrato HTTP, permissões e no-store. Teste: `scripts/native-club-reviews.test.mjs`.
- Flutter: `test/org_club_reviews_test.dart`; três tamanhos (390×844, 820×1180, 1440×900), transição de membros/configuração, aprovação de avaliação após confirmação, edição com cancelamento/confirmar, bloqueio quando não habilitado, contrato HTTP com marca e revisão. Fixtures fictícias. Capturas com `LC_CLUB_CAPTURE_DIR` e `LC_MATERIAL_ICONS`. Não se trata de teste de dispositivo físico nem publicação.
