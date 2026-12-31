# Organização — Facebook Studio e Central de E-mails

## Auditoria no código de origem
Fonte: árvore `ecdc203c8b7b11686b9a30dfb5b6fd12884979ef`. React `frontend/src/pages/FacebookPage.tsx`, `frontend/src/pages/AdminEmailsPage.tsx`, `src/routes/facebook.ts`, `src/services/facebook.ts`, `src/routes/adminEmails.ts`, `src/services/email.ts`. As duas rotas estavam restritas ao web anterior.

| Área anterior | Cobertura Flutter |
|---|---|
| Facebook — Visão geral | Estado da conexão cadastrada, data do registro, seguidores e fãs gravados, lista local de posts. Nenhum token ou URL de mídia é devolvido. Não confundir cadastro com conexão Meta validada ao vivo. |
| Gerar Conteúdo (web: "Em breve") | Compositor privado de texto/link HTTPS, título interno e proposta de data/hora BRT. Prévia local, revisão e recuperação de salvamento. |
| Posts (web: "Em breve") | Coleção privada editável, arquivamento explícito, histórico separado dos posts registrados, pesquisa e filtro. |
| Calendário (web: "Em breve") | Linha cronológica de propostas privadas e agendamentos já registrados. Não agenda publicação real. |
| Performance (web: "Em breve") | Totais de curtidas/comentários/compartilhamentos dos registros publicados e ranking local de curtidas. Alcance não é somado; indicador não registrado aparece como indisponível. Visão limitada aos 100 registros recentes. |
| Automações / Mensagens (web: "Em breve") | Propostas privadas de regras com gatilho/resposta, e respostas reutilizáveis de treino. Nenhuma execução, geração paga, mensagem, inbox real ou ativação. |
| E-mails — catálogo | Modelos tenant padrão + sobrescrita específica da marca; filtro por estado e personalizado. Não mostra templates system. |
| E-mails — editor | Assunto, HTML e texto simples, tokens de variáveis, prévia textual local com dados de exemplo, comparação/carregar padrão e proposta de estado. Versão salva exclusivamente em área privada e nunca altera o modelo usado pelo SMTP. HTML não é executado; não há carregamento de imagem ou link. |
| E-mails — logs | Contagem agregada por modelo/status dos últimos 30 dias, até 100 grupos. Não expõe endereço, assunto, erro textual nem destinatário. |

O legado Facebook usa `UPDATE/DELETE ... WHERE id=?` sem marca em duas ações, `updatePost` monta colunas a partir de chaves arbitrárias; o novo Flutter não reutiliza essas rotas. O legado de e-mails aplica atualizações em modelos ativos e o teste envia por SMTP: o Flutter isola a edição e não chama a operação de envio nem reset ativo.

## API e persistência
Mount `/api/org-social-native` em `src/routes/nativeOrgSocial.ts`. Autenticação + marca do header exatamente resolvida; rejeita afiliado, principal de plataforma, mismatch de proprietário, marca inativa/maintenance e módulo Facebook desabilitado. A leitura local não faz DDL, não carrega segredo nem solicita provedor; dados ausentes aparecem indisponíveis. As tabelas privadas da migração `native-org-social.sql` usam RLS + revogação de privilégios públicos, sem publicação externa. Para gravação, requer flag `NATIVE_ORG_SOCIAL_ENABLED=true` e marca explicitamente habilitada; desligado por padrão. Marca bloqueada em transação; operação idempotente, conflito de revisão, origem de modelo conferida, limite de 100 drafts / 500 receipts por marca; recuperação após resposta ambígua. Respostas no-store. Backend não faz HTTP ao Meta ou SMTP.

GET /facebook, GET /emails, POST /emails/template, POST /{facebook,emails}/draft/read, /draft/save, /draft/archive. Todas as ações privadas explicitamente segregadas da publicação, worker e templates ativos. Nenhuma rota de envio ou publicação no novo controlador.

## Homologação
Capturas Flutter teste com dados sintéticos, viewport 390×844 / 820×1180 / 1440×900. Menu inferior mobile, menu de seções superior tablet/desktop, barra lateral do app desktop. Suite PGlite usa PostgreSQL local com fixtures isoladas, prova escopo exato, origem de modelos, RLS, idempotência, arquivamento, rejeição de input, conflito e não alteração de registros legados. Teste de superfície HTTP inspeciona handlers reais com autenticação mockada.
 
**Ainda pendente de homologação operacional:** Meta OAuth/validação de conexão e feed ao vivo, upload/mídia de publicação Facebook, publicar/agendar de verdade, inbox e automação Meta, aplicação de versões de e-mail ao catálogo ativo e SMTP/envio teste autorizado. Não foi feito uso de conta real, migração remota, cobrança, comunicação externa ou deploy. Essas lacunas têm estados explícitos nas telas e não devem ser tratadas como operação de produção pronta.

