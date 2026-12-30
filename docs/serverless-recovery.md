# Recuperação LeadCapture sem VPS — primeiro acesso

Status: candidato de desenvolvimento, NÃO implantado; não substitui a API antiga. O projeto Supabase existente foi recuperado no plano gratuito. A Data API pública está desligada; a conexão a Postgres por gestão continua operacional. A senha administrativa nunca deve ir para Flutter, CI, repositório, gateway ou cliente.

## Corte inicial
A PWA e o aplicativo já usam caminhos absolutos de raiz. Uma troca de DNS para Supabase não funciona: Edge Functions são servidas em `/functions/v1/<nome>`. O gateway deste candidato encaminha especificamente:
- GET /api/public/plans
- POST /api/auth/login
- GET /api/auth/me
- GET /api/brands
- GET /api/entitlements (marca explícita)
- GET /api/customers, /api/customers/filter-options, /api/customers/<uuid>
- GET /api/leads/stats (marca explícita)

`serverless/recovery-gateway.mjs` está isolado, desligado por padrão e não é acionado pelo build atual. O candidato Edge `supabase/functions/leadcapture-recovery` agora existe, desligado por padrão; usa consultas PostgreSQL reais e um runtime dedicado. Não está implantado. A migração em `docs/migrations/workspace-recovery-preflight.sql` é exclusivamente um candidato revisável: não executá-la automaticamente nem sem backup e autorização. O gateway não autoriza o usuário; apenas valida transporte. A função deve autenticar independentemente, rejeitar tokens inválidos/expirados/revogados, conferir identidade e marca no banco a cada operação e limitar tentativas de login de forma durável. A chave publicável configurada no gateway não é credencial de usuário nem de Postgres.

Primeiro piloto: leitura com a organização ativa; trocar marca é um POST explícito separado e não faz parte deste gateway. Não incluir a alteração implícita da marca ativa em GETs; não incluir compras, mensagens, enriquecimento externo, automação, conexão de WhatsApp ou criação de registros. Usar erro controlado para funcionalidade ainda indisponível, jamais sucesso fictício.

## Critérios para ativação
1. Separar rotina de migração do login e CRM. GETs não podem rodar DDL, backfill, deduplicação destrutiva ou mudar contexto global; login inválido não altera perfis/roles. Testar dados fictícios duplicados e duas abas com marcas distintas.
2. Runtime com identidade de banco dedicada e privilégio mínimo, sem DELETE, sem DDL, sem acesso amplo a senhas ou a outros tenants. Verificar token e revogação, conta ativa, marca e módulo de plano. Não usar JWT padrão nem Supabase service_role no cliente.
3. Validar as consultas reais contra PostgreSQL isolado; os testes de transporte aqui não certificam autenticação/SQL nem são provas do ambiente real. Preparar backup e revisar a migração necessária antes de qualquer ação produtiva.
4. Verificar Edge gateway com JWT próprio do LeadCapture, rate limit, CORS, HTTPS e origem explícita. O app usa JWT próprio, não Supabase Auth; configurar esquema de autenticação do Edge explicitamente e nunca aceite entrada sem validação pela aplicação. A regra de encaminhamento não pode seguir redirecionamentos, anexar cookies ou cachear dados privados.
5. Host comercial compatível com custo zero e limites reais. Vercel Hobby é pessoal/não comercial; não implantar uso comercial nesse plano. Avaliar hospedagem estática e front door compatível (por exemplo Workers/Pages), sem cobrança e sem mover DNS prematuramente. Edge Functions Free tem cota mensal de 500 mil invocações conforme a documentação vigente.
6. Validação com login de teste autorizado, marca correta, lista/filtros/estatísticas reais, isolamento entre marcas, depois edição de um registro explicitamente autorizado sem disparar automação. Somente depois liberar a captação independente; WhatsApp persistente é um subsistema diferente.
7. A vitrine tem uma pendência independente: recuperação das imagens legadas hospedadas fora do banco na VPS antiga. Não confundir catálogo carregado com fotos recuperadas. Reutilizar só arquivos verificados; validar resolução de imagem relativa com origem injetada e catálogo em origem diferente. PWA continua exigindo validação física da instalação.

## Teste do front door
`node --test scripts/test-recovery-gateway.mjs` (Node 20+). Testa isolamento por cabeçalho, rotas e métodos permitidos, origem, preflight, payload bounded, paginação, bloqueio de redirecionamento, falhas e ausência de cache/cookies. Nenhuma conexão real é realizada; credenciais são fictícias.

## Organização: o que ainda precisa fechar
O trabalho de produto continua por feature completa nos três formatos (celular/tablet/desktop) e PWA. A vitrine pública, o configurador (identidade, pagamentos, cupons, frete), estoque, pedidos, checkout e rastreamento têm candidatos em QA, não homologação produtiva. Revisar o gap do Instagram e geradores de conteúdo, afiliados/atribuição/comissão, sincronização de expedição e entrega com os apps operacionais (status, idempotência, permissões, vínculo de pedido e recuperação). Para cada módulo comparar o legado com Flutter e provar fluxo funcional de ponta a ponta. Não abrir novas iniciativas de outros projetos.

## Rodada de recuperação: prova em PostgreSQL isolado

Em `scripts/test-workspace-recovery.mjs` o PGlite executa as tabelas fictícias e o SQL candidato, com `SET LOCAL ROLE leadcapture_recovery_runtime` e transações de leitura. O gateway real encaminha login e lista ao handler real, sem tráfego externo. Testa bcrypt custo 12, sessão opaca com digest, rate limit durável, token inválido após troca de hash, módulos/maintenance, busca/filtragem/estatística, dois donos e três marcas, dois leads com mesmo place preservados, alteração de marca inexistente em GET, rejeição de DELETE, acesso direto às tabelas de usuários e alteração da lista de inscrição barrados. Execute em um checkout descartável usando `npm install --no-save --package-lock=false @electric-sql/pglite@0.3.14 bcryptjs@3.0.3`; `node --test scripts/test-recovery-gateway.mjs scripts/test-workspace-recovery.mjs`. Nunca use credenciais reais nesses testes.

**Primeiro piloto limitado**: só proprietário ativo, não super-admin, marca ativa explicitamente inscrita; o banco continua verificando a marca atualmente ativa escolhida no sistema anterior. Credenciais bcrypt incompatíveis (não custo 12) são recusadas; não há migração de senha nem provisionamento de conta. Planos e permissões reais são lidos sem DDL; módulo Radar só se plano e plataforma permitem. Funcionalidades sem implementação ficam desligadas. Nenhum CRUD ou captura neste corte. As sessões expiram em oito horas e a troca de senha ou desativação do usuário/marca invalida a sessão; logout revogável e retenção/limpeza de sessões e tentativas são requisitos antes de abertura pública. A view de autenticação contém hashes dos **inscritos** visando verificação bcrypt; o risco deve ser revisado para expansão (ideal verificador restrito no banco com pgcrypto), não concede SELECT na tabela users. A migração cria papel NOLOGIN sem senha, nada público.

**Ainda pendente para executar Supabase:** validar Deno Edge real, CA/TLS, conexão com role dedicada (nunca admin) e revogação/teste de privilégios efetivos de PUBLIC sobre tabelas/funções; nenhuma concessão ampla de RLS/anon. A configuração de Edge deve aceitar o token opaco do aplicativo no handler sem Supabase Auth intermediária, com gateway devidamente configurado e sem login público fora do piloto. Antes de autorizar: backup verificável, conferir DDL em PostgreSQL na mesma versão do projeto e plano de rollback que preserve todos os dados legados. Configuração da conta de runtime, credencial server-side e inscrição do proprietário só após aprovação explícita. Depois, verificar login real autorizado e leitura na marca inscrita; não divulgar registros de cliente. Sem DNS, merge ou publicação até homologação.
