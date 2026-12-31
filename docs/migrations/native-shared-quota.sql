BEGIN;
-- QA ONLY. One artificial capacity per tenant/month on the shared fake account.
CREATE TABLE native_qa_quota_pilot (
 user_id text NOT NULL, brand_id text NOT NULL, capacity integer NOT NULL CHECK(capacity BETWEEN 1 AND 1000),
 enabled boolean NOT NULL DEFAULT false, PRIMARY KEY(user_id,brand_id)
);
CREATE TABLE native_qa_quota_reservations (
 user_id text NOT NULL, brand_id text NOT NULL, operation_id text NOT NULL CHECK(operation_id ~ '^[a-f0-9]{32}$'),
 account text NOT NULL DEFAULT 'sandbox-whatsapp' CHECK(account='sandbox-whatsapp'),
 purpose text NOT NULL DEFAULT 'qa-marketing' CHECK(purpose='qa-marketing'),
 period text NOT NULL CHECK(period ~ '^[0-9]{4}-[0-9]{2}$'),
 source text NOT NULL CHECK(source IN ('campaign','automation')), source_id text NOT NULL,
 source_version integer NOT NULL CHECK(source_version>0), seq integer NOT NULL CHECK(seq>0), attempt integer NOT NULL CHECK(attempt>0),
 actor integer NOT NULL CHECK(actor BETWEEN 1 AND 3), channel_revision integer NOT NULL CHECK(channel_revision>0),
 fingerprint text NOT NULL, state text NOT NULL CHECK(state IN ('held','uncertain','consumed','released')),
 created_at timestamptz NOT NULL, settled_at timestamptz,
 receipt text, release_reason text CHECK(release_reason IN ('manual_nonattempt','provider_nonacceptance','period_changed','authorization_changed')),
 PRIMARY KEY(user_id,brand_id,operation_id),
 FOREIGN KEY(user_id,brand_id) REFERENCES native_qa_quota_pilot(user_id,brand_id),
 CHECK((state='consumed')=(receipt IS NOT NULL)), CHECK((state='released')=(release_reason IS NOT NULL)), CHECK((state IN ('consumed','released'))=(settled_at IS NOT NULL))
);
CREATE INDEX native_qa_quota_period ON native_qa_quota_reservations(user_id,brand_id,period,state);
CREATE UNIQUE INDEX native_qa_quota_attempt ON native_qa_quota_reservations(user_id,brand_id,source,source_id,source_version,seq,attempt) WHERE state<>'released' AND source='campaign';
ALTER TABLE native_campaign_sandbox_runs ADD COLUMN quota_required boolean NOT NULL DEFAULT false;
ALTER TABLE native_campaign_sandbox_runs DROP CONSTRAINT native_campaign_sandbox_runs_gate_last_block_check;
ALTER TABLE native_campaign_sandbox_runs ADD CONSTRAINT native_campaign_sandbox_runs_gate_last_block_check CHECK(gate_last_block IN ('gate_unavailable','source_changed','channel_blocked','review_required','consent_withdrawn','authorization_changed','budget_period_changed','budget_unavailable'));
ALTER TABLE native_qa_quota_pilot ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_qa_quota_reservations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_qa_quota_pilot,native_qa_quota_reservations FROM PUBLIC,anon,authenticated;
COMMIT;
