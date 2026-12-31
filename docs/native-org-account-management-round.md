# Organização — fechamento complementar das configurações

Rota Flutter: `/configuracoes/organizacao`; API: `/api/org-account-management-native`.
Permanece complementar a `/configuracoes` (conta e seleção de contexto) e `/loja` (identidade e renomeação canônica da marca).

## Auditoria da origem

- React `frontend/src/pages/admin/settings/SettingsView.tsx`: Conta, Marcas, criação de marca, renomeação e exclusão permanente. O endpoint de renomeação sincroniza vitrine/cache/estrutura de produto; por isso o caminho canônico já existente no Studio da Loja é preservado. Nova marca e arquivo ficam como plano privado, nunca se convertem automaticamente em provisionamento ou exclusão. Marca atual, padrão, última ativa ou contexto incerto não podem ser arquivados pelo plano.
- A seção React `ClientTypesSection` usa `/api/client-types`. A implementação antiga mistura registros da marca e registros de conta sem marca (`brand_id IS NULL`). O novo painel exclui estes itens da edição e mostra apenas sua quantidade para auditoria. Tipos da marca têm leitura real, nome, cor, descrição e revisão; criação/edição podem ser aplicadas em QA isolado. Exclusão e reclassificação de clientes não são executadas.
- A tela React não expõe gestão de equipe nessa árvore. A API legada de funções/roles existe: o painel complementar mostra as funções exatas da marca, permissões e contagens agregadas de vínculos ativos/bloqueados, quando disponíveis. Perfis de sistema não são editáveis; revisão de permissão é proposta privada. Não acessa nomes/emails de colaboradores, não concede permissões e não convida usuários.
- Plano, capacidade de marcas e uso são consultados pelos contratos de entitlements existentes; não há alteração de assinatura.

## Contratos e garantias

GET exige sessão dona, cabeçalho de marca explícito, marca pertencente à conta e ativa, entitlement e opt-in `NATIVE_ORG_ACCOUNT_MANAGEMENT_ENABLED=true`. Afiliado, principal global, operador delegado e conta radar-only são recusados. O GET não muda a marca ativa (não usa o resolvedor legado mutável). As propostas são privadas, identificadas por marca/conta, com revisão otimista da proposta e do recurso de origem, recibo idempotente, payload limitado e lista de campos permitidos.

O POST `/apply-type` é uma aplicação **canônica real, apenas em simulação isolada de banco QA**, não uma alteração de produção. Exige todas as condições: `NATIVE_ORG_CLIENT_TYPE_MUTATION_ENABLED=true`, `NATIVE_ORG_CLIENT_TYPE_MUTATION_ENV=isolated_qa`, `NODE_ENV!=production`, piloto do próprio dono habilitado explicitamente com `type_mutation_enabled=true`, entitlement catalog, marca exata e confirmação de QA. A proposta privada deve ser do tipo criar/editar e apresentar ID, revisão e recibo correspondentes. A transação verifica novamente a revisão de origem, evita nomes duplicados (inclusive tipos da conta sem marca), cria UUID para um tipo novo ou preserva ID/campos não editados para renomear; registra recibo de aplicação atomicamente. Se a resposta se perder, a repetição do mesmo pedido recupera o resultado anterior; a proposta aplicada fica travada. A edição não altera vínculos ou ícone. Migração desabilitada por padrão, sem grants a anon/authenticated/PUBLIC e com RLS nos ledgers.

A proteção contra concorrência cobre o caminho nativo (lock serial por dono); a API legada não usa esse mesmo lock e precisa ser harmonizada antes de qualquer operação concorrente de produção. Nenhum dos gates deve ser habilitado em produção nesta rodada. Não há delete, criação de conta, convite, envio, redefinição, concessão de acesso, provisionamento, alteração de plano ou uso de dados reais.

## UX e validação

Navegação existente em desktop, cards e editor responsivo, tabs Marcas/Tipos de cliente/Equipe/Propostas, busca, estados vazios e indisponíveis, cor e descrição de tipos, lista de permissões, confirmação explícita, revisão/recibo e recuperação de aplicação QA. Telas QA usam somente dados sintéticos, em 390×844, 820×1180, 1440×900. O comparativo visual é da nova implementação, não uma alegação de captura da produção antiga.

Testes PGlite/HTTP cobrem escopo/PII, proteção de marca/roles, revisão, recibo e replay, criação e renomeação canônicas QA, produção recusada, preservação de ID/ícone e isolamento. Testes Flutter validam layout/responsividade, proposta e revisão, recuperação de resposta e verificação do contrato HTTP.
