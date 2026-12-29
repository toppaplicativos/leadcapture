BEGIN;
-- QA ONLY. These rows are not evidence of any real recipient authorization.
-- No relation to native_campaign_marketing_proofs, live dispatch or provider credentials.
CREATE TABLE native_campaign_consent_lab_runs(
 user_id text NOT NULL, brand_id text NOT NULL, id text NOT NULL CHECK(id ~ '^[a-f0-9]{32}$'),
 plan_id text NOT NULL, plan_version integer NOT NULL CHECK(plan_version>0),
 revision integer NOT NULL DEFAULT 1 CHECK(revision>0),
 qa_key text NOT NULL CHECK(qa_key ~ '^[a-f0-9]{64}$'),
 state jsonb NOT NULL CHECK(jsonb_typeof(state)='object'),
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,id),
 FOREIGN KEY(user_id,brand_id,plan_id) REFERENCES native_campaign_plans(user_id,brand_id,id)
);
CREATE INDEX native_campaign_consent_lab_recent ON native_campaign_consent_lab_runs(user_id,brand_id,plan_id,plan_version,created_at DESC);
CREATE TABLE native_campaign_consent_lab_events(
 user_id text NOT NULL,brand_id text NOT NULL,run_id text NOT NULL,operation_id text NOT NULL CHECK(operation_id ~ '^[a-f0-9]{32}$'),
 revision integer NOT NULL CHECK(revision>=2), fingerprint text NOT NULL CHECK(fingerprint ~ '^[a-f0-9]{64}$'),
 action text NOT NULL, outcome text NOT NULL, event_ref text NOT NULL,
 clock_seconds integer NOT NULL CHECK(clock_seconds>=0),
 PRIMARY KEY(user_id,brand_id,run_id,operation_id),
 UNIQUE(user_id,brand_id,run_id,revision),
 FOREIGN KEY(user_id,brand_id,run_id) REFERENCES native_campaign_consent_lab_runs(user_id,brand_id,id)
);
ALTER TABLE native_campaign_consent_lab_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_campaign_consent_lab_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_campaign_consent_lab_runs,native_campaign_consent_lab_events FROM PUBLIC,anon,authenticated;
COMMIT;
