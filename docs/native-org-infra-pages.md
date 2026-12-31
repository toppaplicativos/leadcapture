# Organização Flutter — Domínios e Provedores IA

Escopo: organização proprietária, marca ativa, rotas `/dominio` e `/provedores-ia`. Comparação direta ao commit legado `ecdc203c8b7b11686b9a30dfb5b6fd12884979ef`; nenhuma publicação ou acesso a contas/credenciais reais.

## Matriz de migração

| Legado | Native Flutter | Estado |
|---|---|---|
| `frontend/src/pages/admin/domain/DomainView.tsx`: lista loja/domínios e principal, estado, slug | Seleção explícita da loja; lista somente do proprietário e da marca ativa, domínio principal e histórico cadastral, cópia do slug/domínio; rótulos não confundem cadastro com DNS atual | Implementado |
| Conectar domínio existente | Validação local de hostname, proposta privada scoped e recuperação da mesma operação; não cria vínculo público | Preparação persistente implementada, ativação pendente |
| Buscar/comprar domínio | Sugestões de cinco extensões locais, modo compra e status de configuração do registrador; não chama Cloudflare, não inventa preço/disponibilidade | Preparação implementada, cotação/compra real deliberadamente não exposta |
| DNS / verificar | Diagnóstico nativo de leitura do domínio já vinculado: registra somente resposta à tela, valida TXT e destino explicitamente provisionado; distingue divergente, indisponível e não configurado; exibe valores de instrução quando configurados; nunca altera estado legado, HTTPS marcado não verificado | Implementado com piloto desligado, fixtures; DNS real não consultado |
| Editar/definir primário/excluir domínio, slug da marca e provisionar | Não encaminha endpoints destrutivos ou arriscados do legado | Pendente de revisão operacional e autorização de ativação |
| `frontend/src/pages/AIProvidersPage.tsx`: catálogo, chaves e preferências por modalidade | Catálogo canônico estático de quatro modalidades inclusive áudio; busca, filtro por provedor, modelo registrado e configuração por escopo exato | Implementado |
| Chave Atlas e conexão | Somente presença booleana, estado cadastral e escopo global. Nunca lê coluna de chave como dado; sem cadeia de contingência; providers diretos mostram apenas conta exata `owner::brand`. | Implementado, validade/balanço/execução reais não verificados |
| Trocar modelo preferido | Proposta interna reversível, scoped; não sobrescreve Master global nem encaminha para provedor/terceiros | Implementado como preparação; publicação de novo modelo e credenciais não expostas |

## Problemas encontrados no legado

- `src/routes/storefront.ts`: POST de registro efetua compra com registrador antes de validar vínculo da loja; verificar DNS pode provisionar nginx/certbot e promover estado. `src/services/storefront.ts` tem IP VPS padrão antigo, não apropriado como evidência de destino atual.
- `src/routes/integrations.ts`: snapshots antigos usam `IntegrationService.getAdminSnapshot` que hidrata e descriptografa credenciais; `getProvider` pode cair em `findAnyActiveProvider` de outra conta. `AIRouter.savePreferences` global ignora escrita de preferência de modelo da organização, embora a interface antiga mostre sucesso.
- O módulo nativo não chama esses métodos nem registra operação comercial. Roteamento global é lido de `master_settings.platform_tools`, adotando o default explícito do código se a tabela existe e não há override; se tabela não existe, política não confirmada. Só quatro registros-modais AI de `MODALITY_DEFAULT_KEYS` são projetados. Não se confunde um modelo declarado/habilitado com execução comprovada.

## API e permissões

Montagem: `app.use('/api/org-infra-native', nativeOrgInfraRouter)`. Middleware auth + marca explícita via X-Brand-Id, owner/actor iguais, sem afiliado/credencial de plataforma, marca ativa e fora de manutenção, catálogo disponível para domínio. Serviço renova vínculo ativo do owner/brand e faz joins exatos. Respostas `Cache-Control: no-store`; nunca retornam chaves, segredos, logs, preço real, configuração bruta nem conta de outro tenant.

- GET `/domains`, GET `/providers`: projeções de cadastro sem efeitos colaterais; sem fallback para outra marca/conta ou dado vivo inventado.
- POST `/drafts`: proposta de domínio/compra ou modelo (catálogo canônico), confirmação explícita, ID derivado da operação, replay idêntico retorna recibo, alteração conflita. Limite 80 registros por marca.
- POST `/drafts/:id/cancel`: cancelamento reversível em histórico, repetível, sem revogar acesso/alterar DNS/rotas AI.
- POST `/domains/diagnostic`: somente domínio já cadastrado na loja exata. Revalida autorização antes e depois das consultas; TXT e A/CNAME via resolver com timeout/uma tentativa. Sem escrita no domínio/registrador, sem verificação HTTPS, sem chamada Atlas. A referência antiga do VPS e IPs privados/de documentação não são usados. Se não houver configuração explícita, o destino é não confirmado.

Migração SQL `docs/migrations/native-org-infra-drafts.sql` cria duas tabelas privadas (RLS sem grants público/anon/authenticated). Pilotos desligados por padrão: `NATIVE_ORG_INFRA_DRAFTS_ENABLED=true` + inscrição na tabela `native_org_infra_pilot_brands`; diagnóstico também exige `NATIVE_ORG_DOMAIN_DIAGNOSTIC_ENABLED=true`. Sem destino oficial explícito `NATIVE_ORG_DOMAIN_TARGET_TYPE` = A ou CNAME + `NATIVE_ORG_DOMAIN_TARGET_VALUE` validado, não gera instrução de apontamento. TXT somente quando segredo JWT explícito forte (compatibilidade exata do algoritmo legado), valor destinado ao responsável pelo domínio, nunca exibe o segredo. Compra, alteração real de primary/slug, transferência/exclusão, certificação TLS ou regeneração de modelos não estão habilitadas pelo piloto.

## QA e UX

6 testes Node/PGlite (dados fictícios) incluindo escopo owner+marca, ausência de material de credencial, replay e cancelamento, registros reais legados intactos, invalidez hostname, diagnóstico por resolver injetado e rotas HTTP. 9 testes Flutter: mobile 390×844, tablet 820×1180, desktop 1440×900; criação privada de propostas, seletor de modalidades, recuperação de ACK perdido e diagnóstico fictício somente leitura. Sidebar desktop usa componente existente. API Flutter rejeita resposta fora da marca ou que não confirme o contrato. Capturas do widget real com dados QA e fontes do app; não são evidência de DNS/credencial/billing real. Nenhuma migração em produção executada.

Próximas gates: destino público/SSL de staging explicitamente provisionado e validado; teste DNS físico de domínio autorizado, cópia de segurança e validação isolamento; contratação/compra com orçamento explícito e confirmação do usuário, revisão de autorização dos endpoints legados; Atlas cotação e execução somente após piloto, aprovação de valor e prova de credencial ativa. O app nunca simula resultado do provedor como real.
