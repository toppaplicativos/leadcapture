BEGIN;
-- Separate fictitious callback ledger. Never a real provider or consent record.
CREATE TABLE native_campaign_sandbox_status_attempts(
 user_id text NOT NULL,brand_id text NOT NULL,run_id text NOT NULL,seq integer NOT NULL,attempt integer NOT NULL CHECK(attempt BETWEEN 1 AND 3),
 actor integer NOT NULL CHECK(actor BETWEEN 1 AND 3),qa_key text NOT NULL CHECK(qa_key ~ '^[a-f0-9]{64}$'),
 correlation text NOT NULL CHECK(correlation ~ '^qa-[a-f0-9]{32}$'),
 message_id text NOT NULL CHECK(message_id ~ '^qa-msg-[a-f0-9]{32}$'),
 created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,run_id,seq,attempt),
 UNIQUE(user_id,brand_id,correlation),UNIQUE(user_id,brand_id,message_id),
 FOREIGN KEY(user_id,brand_id,run_id,seq) REFERENCES native_campaign_sandbox_tasks(user_id,brand_id,run_id,seq),
 FOREIGN KEY(user_id,brand_id,run_id,actor) REFERENCES native_campaign_sandbox_actors(user_id,brand_id,run_id,actor)
);
CREATE TABLE native_campaign_sandbox_status_events(
 user_id text NOT NULL,brand_id text NOT NULL,run_id text NOT NULL,seq integer NOT NULL,attempt integer NOT NULL,
 run_revision integer NOT NULL CHECK(run_revision>1),
 operation_id text NOT NULL CHECK(operation_id ~ '^[a-f0-9]{32}$'),fingerprint text NOT NULL CHECK(fingerprint ~ '^[a-f0-9]{64}$'),
 event_id text NULL CHECK(event_id IS NULL OR event_id ~ '^qa-evt-[a-f0-9]{32}$'),
 status text NOT NULL CHECK(status IN ('sent','delivered','read','failed')),
 scenario text NOT NULL CHECK(scenario IN ('valid','silence','wrong_sender','wrong_account','wrong_actor','wrong_message','wrong_correlation','bad_signature')),
 outcome text NOT NULL CHECK(outcome IN ('matched','duplicate_event','no_event','scope_mismatch','actor_mismatch','message_mismatch','correlation_mismatch','signature_invalid')),
 occurred_at timestamptz NULL,received_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,run_id,operation_id),
 UNIQUE(user_id,brand_id,run_id,run_revision),
 FOREIGN KEY(user_id,brand_id,run_id,seq,attempt) REFERENCES native_campaign_sandbox_status_attempts(user_id,brand_id,run_id,seq,attempt),
 CHECK((outcome='no_event' AND event_id IS NULL AND occurred_at IS NULL) OR (outcome<>'no_event' AND event_id IS NOT NULL AND occurred_at IS NOT NULL))
);
CREATE UNIQUE INDEX native_campaign_sandbox_status_event_dedup ON native_campaign_sandbox_status_events(user_id,brand_id,event_id) WHERE outcome='matched';
CREATE INDEX native_campaign_sandbox_status_recent ON native_campaign_sandbox_status_events(user_id,brand_id,run_id,received_at);
ALTER TABLE native_campaign_sandbox_status_attempts ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_campaign_sandbox_status_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_campaign_sandbox_status_attempts,native_campaign_sandbox_status_events FROM PUBLIC,anon,authenticated;
COMMIT;
