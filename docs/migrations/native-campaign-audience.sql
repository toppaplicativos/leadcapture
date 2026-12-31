BEGIN;
-- Never backfill from CRM membership, checkout or wa_message_consents.
-- Only a separately reviewed, trusted subject double-opt-in ingestion may
-- provision this proof. There is intentionally no HTTP grant endpoint.
CREATE TABLE native_campaign_marketing_proofs(
 user_id text NOT NULL, brand_id text NOT NULL, instance_id text NOT NULL,
 sender_phone text NOT NULL CHECK(sender_phone ~ '^55[1-9][0-9]{9,10}$'),
 phone text NOT NULL CHECK(phone ~ '^55[1-9][0-9]{9,10}$'),
 channel text NOT NULL CHECK(channel='whatsapp'),
 purpose text NOT NULL CHECK(purpose='marketing'),
 source text NOT NULL CHECK(source='subject_double_opt_in'),
 proof_ref text NOT NULL CHECK(length(trim(proof_ref)) BETWEEN 16 AND 200),
 notice_version text NOT NULL CHECK(length(trim(notice_version)) BETWEEN 1 AND 80),
 granted_at timestamptz NOT NULL,
 verified_at timestamptz NOT NULL CHECK(verified_at>=granted_at),
 revoked_at timestamptz NULL CHECK(revoked_at IS NULL OR revoked_at>=granted_at),
 PRIMARY KEY(user_id,brand_id,instance_id,sender_phone,phone,channel,purpose)
);
ALTER TABLE native_campaign_marketing_proofs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_campaign_marketing_proofs FROM PUBLIC,anon,authenticated;
COMMIT;
