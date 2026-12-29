BEGIN;
-- Isolated QA ledger. No relation to campaign_history, recipient tables or provider credentials.
CREATE TABLE native_campaign_sandbox_runs(
 user_id text NOT NULL,brand_id text NOT NULL,id text NOT NULL,plan_id text NOT NULL,plan_version integer NOT NULL,
 plan_fingerprint text NOT NULL,title text NOT NULL,account text NOT NULL CHECK(account='sandbox-whatsapp'),
 actor_count integer NOT NULL CHECK(actor_count BETWEEN 1 AND 3),
 block_count integer NOT NULL CHECK(block_count BETWEEN 1 AND 20),omitted_count integer NOT NULL CHECK(omitted_count BETWEEN 0 AND 19),
 state text NOT NULL CHECK(state IN ('paused','running','completed','stopped')),
 revision integer NOT NULL DEFAULT 1 CHECK(revision>0),
 created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,id),UNIQUE(user_id,brand_id,plan_id,plan_version)
);
CREATE TABLE native_campaign_sandbox_actors(
 user_id text NOT NULL,brand_id text NOT NULL,run_id text NOT NULL,actor integer NOT NULL CHECK(actor BETWEEN 1 AND 3),
 consent boolean NOT NULL DEFAULT true,withdrawn_at timestamptz,
 PRIMARY KEY(user_id,brand_id,run_id,actor),
 FOREIGN KEY(user_id,brand_id,run_id) REFERENCES native_campaign_sandbox_runs(user_id,brand_id,id)
);
CREATE TABLE native_campaign_sandbox_tasks(
 user_id text NOT NULL,brand_id text NOT NULL,run_id text NOT NULL,seq integer NOT NULL CHECK(seq BETWEEN 1 AND 60),
 actor integer NOT NULL,block_id text NOT NULL,block_type text NOT NULL CHECK(block_type IN ('text','image','video','buttons','list','poll')),
 block_order integer NOT NULL CHECK(block_order BETWEEN 1 AND 20),
 state text NOT NULL CHECK(state IN ('queued','leased','uncertain','confirmed','failed','blocked','cancelled')),
 attempts integer NOT NULL DEFAULT 0 CHECK(attempts BETWEEN 0 AND 3),lease_token text NULL,lease_until timestamptz NULL,
 PRIMARY KEY(user_id,brand_id,run_id,seq),
 FOREIGN KEY(user_id,brand_id,run_id,actor) REFERENCES native_campaign_sandbox_actors(user_id,brand_id,run_id,actor)
);
CREATE TABLE native_campaign_sandbox_provider_events(
 user_id text NOT NULL,brand_id text NOT NULL,run_id text NOT NULL,seq integer NOT NULL,attempt integer NOT NULL CHECK(attempt BETWEEN 1 AND 3),
 outcome text NOT NULL CHECK(outcome IN ('accepted','not_accepted')),fake_receipt text NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,run_id,seq,attempt),
 FOREIGN KEY(user_id,brand_id,run_id,seq) REFERENCES native_campaign_sandbox_tasks(user_id,brand_id,run_id,seq)
);
CREATE UNIQUE INDEX native_campaign_sandbox_one_accept ON native_campaign_sandbox_provider_events(user_id,brand_id,run_id,seq) WHERE outcome='accepted';
CREATE TABLE native_campaign_sandbox_commands(
 user_id text NOT NULL,brand_id text NOT NULL,run_id text NOT NULL,operation_id text NOT NULL,fingerprint text NOT NULL,
 action text NOT NULL,affected_seq integer,created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,run_id,operation_id),
 FOREIGN KEY(user_id,brand_id,run_id) REFERENCES native_campaign_sandbox_runs(user_id,brand_id,id)
);
ALTER TABLE native_campaign_sandbox_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_campaign_sandbox_actors ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_campaign_sandbox_tasks ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_campaign_sandbox_provider_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_campaign_sandbox_commands ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_campaign_sandbox_runs,native_campaign_sandbox_actors,native_campaign_sandbox_tasks,native_campaign_sandbox_provider_events,native_campaign_sandbox_commands FROM PUBLIC,anon,authenticated;
COMMIT;
