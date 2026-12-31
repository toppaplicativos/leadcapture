BEGIN;
-- Only synthetic, opted-in organizations. No production scheduler or endpoint.
CREATE TABLE native_qa_worker_pilot (
 user_id text NOT NULL, brand_id text NOT NULL, enabled boolean NOT NULL DEFAULT false,
 PRIMARY KEY(user_id,brand_id)
);
CREATE TABLE native_qa_worker_jobs (
 user_id text NOT NULL,brand_id text NOT NULL,id text NOT NULL CHECK(id ~ '^[a-f0-9]{32}$'),
 run_id text NOT NULL, run_revision integer NOT NULL CHECK(run_revision>0),
 plan_version integer NOT NULL CHECK(plan_version>0), title text NOT NULL CHECK(length(title) BETWEEN 1 AND 120),
 state text NOT NULL CHECK(state IN ('queued','claimed','uncertain','completed','blocked','cancelled')),
 lease_token text,lease_until timestamptz,claims integer NOT NULL DEFAULT 0 CHECK(claims BETWEEN 0 AND 50),
 reason text NOT NULL DEFAULT 'queued' CHECK(reason IN ('queued','claimed','receipt_confirmed','nonacceptance','precondition_changed','quota_exhausted','uncertain','cancelled','interrupted','no_attempt','claim_limit')),
 created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,id),
 FOREIGN KEY(user_id,brand_id) REFERENCES native_qa_worker_pilot(user_id,brand_id),
 FOREIGN KEY(user_id,brand_id,run_id) REFERENCES native_campaign_sandbox_runs(user_id,brand_id,id),
 CHECK((state='claimed')=(lease_token IS NOT NULL AND lease_until IS NOT NULL))
);
CREATE UNIQUE INDEX native_qa_worker_active_run ON native_qa_worker_jobs(user_id,brand_id,run_id) WHERE state IN ('queued','claimed','uncertain');
CREATE INDEX native_qa_worker_claim ON native_qa_worker_jobs(user_id,brand_id,state,created_at);
ALTER TABLE native_qa_worker_pilot ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_qa_worker_jobs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_qa_worker_pilot,native_qa_worker_jobs FROM PUBLIC,anon,authenticated;
COMMIT;
