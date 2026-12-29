# Radar independente — piloto 1

## Objetivo e limite

Retirar a **consulta geográfica, seleção, captura CRM e recuperação de recibos**
do processo Node residente na VPS. O Flutter/PWA usa uma sessão LeadCapture
já emitida e abre /busca diretamente; a função Edge confirma a identidade,
marca ativa, inscrição no piloto, plano e flags em cada operação. Não depende
de Express, PM2, Baileys ou de outro endpoint da VPS para esse fluxo. O login
novo/renovação de sessão, os outros módulos, validação de WhatsApp e as sessões
Baileys continuam no backend legado. A auto-captura enquanto o Radar está ativo
continua disponível nas mesmas condições; execução com o aparelho desligado
usa a fila durável e worker da Rodada 18, com adesão e cancelamento explícitos, descritos em [radar-jobs-pilot.md](radar-jobs-pilot.md). O Cron gerenciado continua desativado até homologação. Não iniciar tarefa em segundo plano usando somente EdgeRuntime.waitUntil.

A seleção de um endpoint é **por build**, sem fallback automático; não
redireciona escritas entre motores nem mascara resultado desconhecido. O
build padrão permanece idêntico no roteamento. Apenas marcas explicitamente
inscritas + conta org proprietária + contexto ativo são admitidas.

## Arquitetura

```
Flutter/PWA (/busca, token vigente)
     | HTTPS + token LeadCapture
     v
Supabase Edge /functions/v1/radar-pilot
     |                 |
     | quota dura      | consulta HTTPS única
     v                 v
PostgreSQL          Google Places ou RapidAPI
- autorização
- CRM customers
- recibo radar_capture_operations
- opt-outs
```

Endpoint de contexto valida o JWT HS256 LeadCapture (não é Supabase Auth),
duração, tipo de organização, usuário ativo/owner e organização selecionada.
A chave do ticket é distinta. Credenciais ficam exclusivamente no servidor.
A captação usa um ticket de resultado assinado, de 15 minutos, ligado a
owner + marca + segmento + raio; dados editados pelo cliente não substituem
o resultado. Resultados fora da área não passam. Um pedido de captura
confirma o resultado no CRM e o recibo na mesma transação. Repetição com
mesma identidade/operação retorna o recibo, não regrava. A tabela de recibos
é compartilhada com o Radar original; operação legada pendente bloqueia
captura nova. A captura não envia mensagem, campanha ou valida WhatsApp.
Limites conservadores do piloto se somam aos limites do plano. Consulta é
contabilizada antes da chamada, inclusive em falha; máximo 20 resultados por
chamada do provedor nesta fase, sem paginação ou fallback que consuma saldo.

## Homologação (não executar no projeto de produção)

1. Criar/refletir o esquema **isolado** de QA com os mesmos tipos e constraints
   da base PostgreSQL de LeadCapture. Auditar colunas de customers, subscriptions,
   brand_units, user_brand_context, users, master_settings, lgpd_optouts, e o
   índice único de CRM por owner/brand/place. Confirmar RLS e policies existentes;
   o arquivo `docs/migrations/native-radar-pilot.sql` é uma migração única
   revisável (não foi aplicada a um projeto Supabase real). Não habilitar
   RLS globalmente em tabelas legadas sem revisão.
2. Provisionar login de banco com senha nova, membro apenas do grupo
   `leadcapture_radar_edge`, sem role admin/BYPASSRLS. SQL acrescenta grants
   de colunas, políticas restritas e bloqueio curto do registro de opt-out.
   Não usar conta postgres, chave service_role ou credenciais do projeto
   no Flutter. Verificar advisors e testes negativos com essa role real.
3. Garantir que o backend original assina tokens com chave aleatória secreta
   dedicada de pelo menos 32 bytes. **Rotação obrigatória se houver fallback
   conhecido/comprometido.** Não reutilizar o segredo de ticket. Usar secrets
   do ambiente Edge no projeto de QA, não no arquivo de configuração:

   - RADAR_DATABASE_URL: pooler de transação, TLS com CA verificada, role dedicada.
   - RADAR_LEADCAPTURE_JWT_SECRET, RADAR_TICKET_SECRET: segredos distintos.
   - RADAR_PROVIDER: `rapid` ou `google`; RADAR_PROVIDER_KEY: credencial
     dedicada ao piloto (sem custo inesperado, limite/quota no provedor).
   - RADAR_ALLOWED_ORIGINS: origens HTTPS exatas do PWA de QA.
   - RADAR_PILOT_ENABLED: inicialmente false; true apenas no ambiente de QA,
     depois de validar o esquema; nenhuma marca habilitada automaticamente.

   A configuração `verify_jwt=false` só é aceitável porque o handler verifica
   o JWT proprietário em todas as rotas, rejeita principal não-org, e
   autentica antes de qualquer consulta paga ou banco de dados. Não expor
   os demais endpoints com essa configuração.
4. Implantar somente no projeto de homologação. Habilitar uma organização
   fictícia em `radar_pilot_brands` com limites explícitos. Antes de ligar dados
   reais, revisar termos e custo do provedor (a máscara de campos, direitos de
   armazenar os dados e quota podem mudar), endereço/persistência, RLS,
   limites de orçamento inclusive consumo por outras marcas, e impedir
   captura concorrente por endpoints legados que não usam o mesmo ledger.
   Verificar conflitos de índices e schema drift; sem backfill automático.
5. Build de QA:
   `flutter build web --dart-define=RADAR_PILOT_URL=https://<ref>.supabase.co/functions/v1/radar-pilot`.
   Abrir /busca com sessão válida já existente. Bloquear a API antiga; testar
   retomada, escolha de local, busca, lista, captura e reinício. Conferir
   que o recibo e a linha CRM são da marca correta. Testar timeout,
   recuperação, assinatura adulterada, marca errada, opt-out, plano,
   limite, desativação imediata. Validação WA permanece desacoplada.
6. Só negociar o desligamento da VPS depois de prova física/nuvem, autenticação
   independente, filas/cron, demais serviços necessários e estratégia de
   reversão. O build padrão é o caminho de reversão após reconciliar recibos.
   Não repetir operações com resultado desconhecido via outro motor.

## Testes locais

`scripts/radar-pilot.test.mjs` roda o handler com Postgres PGlite, role de
menor privilégio, RLS, duas organizações sintéticas e provedor injetado;
nenhum contato real, nenhum Google/RapidAPI, nenhum WhatsApp. Rodar com
`RADAR_PGLITE_MODULE=/caminho/para/pglite/dist/index.js node --test scripts/radar-pilot.test.mjs`.
Os testes Flutter usam transporte interceptado e Workspace indisponível para
provar a rota dedicada sem fallback. O runtime Edge gerenciado, o banco
real e a conta de provedor ainda precisam de homologação; a presença de
código não prova que a função foi implantada.

Referências: [Edge + PostgreSQL](https://supabase.com/docs/guides/functions/connect-to-postgres),
[limites Edge](https://supabase.com/docs/guides/functions/limits),
[Cron](https://supabase.com/docs/guides/cron).

**R27:** o piloto opcional de login independente permite abrir /busca sem sessão
legada anterior. Consulte [Radar auth](radar-auth-pilot.md); continua desativado
por padrão e exige homologação do banco/Edge, do provedor e dos controles.
