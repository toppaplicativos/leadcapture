BEGIN;
-- Synthetic QA only. No real identities, consent or credentials.
ALTER TABLE native_campaign_sandbox_runs ADD COLUMN integrated boolean NOT NULL DEFAULT false,
 ADD COLUMN gate_last_block text CHECK(gate_last_block IN ('gate_unavailable','source_changed','channel_blocked','review_required','consent_withdrawn','authorization_changed'));
CREATE TABLE native_campaign_sandbox_gate_channels(
 user_id text NOT NULL,brand_id text NOT NULL,account text NOT NULL CHECK(account='sandbox-whatsapp'),
 enabled boolean NOT NULL DEFAULT false,revision integer NOT NULL DEFAULT 1 CHECK(revision>0),
 PRIMARY KEY(user_id,brand_id,account)
);
CREATE TABLE native_campaign_sandbox_gate_subjects(
 user_id text NOT NULL,brand_id text NOT NULL,account text NOT NULL CHECK(account='sandbox-whatsapp'),
 purpose text NOT NULL CHECK(purpose='qa-marketing'),actor integer NOT NULL CHECK(actor BETWEEN 1 AND 3),
 decision text NOT NULL DEFAULT 'pending' CHECK(decision IN ('pending','granted','withdrawn')),
 updated_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,account,purpose,actor),
 FOREIGN KEY(user_id,brand_id,account) REFERENCES native_campaign_sandbox_gate_channels(user_id,brand_id,account)
);
CREATE TABLE native_campaign_sandbox_gate_reviews(
 user_id text NOT NULL,brand_id text NOT NULL,run_id text NOT NULL,
 plan_fingerprint text NOT NULL, audience_fingerprint text NOT NULL,channel_revision integer NOT NULL CHECK(channel_revision>0),
 approved_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,run_id,channel_revision),
 FOREIGN KEY(user_id,brand_id,run_id) REFERENCES native_campaign_sandbox_runs(user_id,brand_id,id)
);
ALTER TABLE native_campaign_sandbox_gate_channels ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_campaign_sandbox_gate_subjects ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_campaign_sandbox_gate_reviews ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_campaign_sandbox_gate_channels,native_campaign_sandbox_gate_subjects,native_campaign_sandbox_gate_reviews FROM PUBLIC,anon,authenticated;
COMMIT;
