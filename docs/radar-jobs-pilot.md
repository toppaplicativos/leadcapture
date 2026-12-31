# Radar agendado — Rodada 18

**Homologação local, desligado por padrão.** Uma captura pontual e limitada,
com a área e segmento definidos no Radar, executa num trabalhador sem
necessidade de manter celular, PWA ou VPS abertos. Não há campanha, envio,
distribuição, consulta WhatsApp ou credencial de usuário armazenada. Data e
hora são exibidas no horário local; persistidas como timestamptz.

- Flutter lista agendamentos, confirma horário (de 30 s a 24 h), limite até
  20 resultados e área; até três pendentes por marca. Pode cancelar somente
  antes do início. Marcador seguro local e ID idempotente preservam confirmação
  incerta; payload idêntico não cria uma segunda tarefa.
- PostgreSQL conserva a fila e estados. Worker pega uma tarefa vencida
  com lock SKIP LOCKED e lease de dois minutos, reavalia usuário ativo,
  marca atual, inscrições, RLS, módulos, plano, opt-out e quotas. A chamada
  externa está fora da transação; uso contabilizado previamente. CRM, recibo
  compartilhado e resultado da fila são confirmados atomicamente.
- Se o processo parar após uma consulta poder ter sido cobrada, a tarefa
  entra em revisão (sem nova tentativa automática). Tarefa não iniciada
  após 30 minutos expira. Não há loop residente/processo persistente.
- A interface não alega execução concluída quando o worker não foi ligado.
  O operador deve homologar o worker e observabilidade antes de habilitar
  a flag. Um resultado atrasado não é um recibo.
- Em ambiente real, validar termos de armazenamento, custo/quota do
  provedor e concorrência dos endpoints legados. Captação fica desativada
  para uma organização não inscrita ou sem plano vigente e contexto ativo.

## Integração Cron — somente exemplo para homologação

Pré-requisitos: executar o checklist do Radar independente, verificar
`docs/migrations/native-radar-jobs.sql` e aplicar somente no banco de QA,
configurar secrets de função `RADAR_JOBS_ENABLED=false` e
`RADAR_WORKER_SECRET` separado e aleatório (32+ bytes). Não inserir o segredo
em código, cliente, URL ou cabeçalho estático do pg_net. O guia oficial
alerta que cabeçalhos ficam temporariamente na fila HTTP.

O endpoint `POST /functions/v1/radar-pilot/radar-worker` aceita somente
`x-radar-worker-ticket` assinado, válido por 90 s, contendo timestamp Unix,
nonce 32 hex e HMAC-SHA256 hexadecimal; a mesma transação consome o nonce e
reserva a tarefa. Replays retornam 409. O worker não retorna contatos/marcas.
O operador de QA deve restringir privilégios sobre Vault, pg_net, Cron e
logs e verificar o relógio. Utilize uma chave diferente da de sessão ou
ticket de prospecto. Mesmo um ticket vazado não permite múltiplas invocações.

Depois de aprovar e validar as extensões `pg_cron`, `pg_net`, `pgcrypto` e
Vault, criar os dois valores de teste em Vault de forma segura, com os nomes
`leadcapture_radar_worker_url` (URL HTTPS exata da função worker) e
`leadcapture_radar_worker_secret`. Conferir que o segredo coincide com o da
função, URL pertence ao projeto de QA e há limite de provedor dedicado.

Exemplo **não executado**; invocar a função só se houver tarefa a processar
ou expirar/recuperar:

```sql
select cron.schedule('leadcapture-radar-pilot', '* * * * *', $cron$
  with due as materialized (
    select 1 from public.radar_pilot_jobs
     where (status='scheduled' and run_at<=now())
        or (status='running' and lease_until<=now())
     limit 1
  ), material as materialized (
    select floor(extract(epoch from clock_timestamp()))::bigint::text ts,
           replace(gen_random_uuid()::text,'-','') nonce,
           (select decrypted_secret from vault.decrypted_secrets
             where name='leadcapture_radar_worker_url') worker_url,
           (select decrypted_secret from vault.decrypted_secrets
             where name='leadcapture_radar_worker_secret') worker_secret
      from due
  )
  select net.http_post(
    url := worker_url,
    headers := jsonb_build_object('Content-Type','application/json',
      'x-radar-worker-ticket', ts || '.' || nonce || '.' ||
        encode(extensions.hmac(convert_to('radar-worker:' || ts || ':' || nonce,'UTF8'),
                               convert_to(worker_secret,'UTF8'),'sha256'),'hex')),
    body := '{}'::jsonb,
    timeout_milliseconds := 30000
  ) from material where worker_secret is not null and worker_url is not null;
$cron$);
```

Não incluir chamada de ativação em uma migração automática. Provar primeiro
o handler em QA com ticket expirado/adulterado/repetido, tarefa futura,
cancelamento, duas marcas, mudança de acesso e perda de conexão. Confirmar
uma tarefa inativa quando não há jobs, uma execução real de teste quando
a página está fechada, contagem de CRM e histórico. Monitorar a fila, quotas e
cron.job_run_details. Suspender com `cron.unschedule('leadcapture-radar-pilot')`,
desligar `RADAR_JOBS_ENABLED`, reconciliar tarefas em execução e rotacionar
segredo. Não desligar VPS até as demais funções migrarem.

Referência oficial: [Scheduling Edge Functions](https://supabase.com/docs/guides/functions/schedule-functions),
[Supabase Cron](https://supabase.com/docs/guides/cron).
