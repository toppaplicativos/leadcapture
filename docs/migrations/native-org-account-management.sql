-- Opt-in organization governance proposals and isolated QA client-type receipt ledger. No production activation.
BEGIN;
CREATE TABLE IF NOT EXISTS native_org_management_pilot_users(
 user_id text PRIMARY KEY,enabled boolean NOT NULL DEFAULT FALSE,
 type_mutation_enabled boolean NOT NULL DEFAULT FALSE
);
ALTER TABLE native_org_management_pilot_users ADD COLUMN IF NOT EXISTS type_mutation_enabled boolean NOT NULL DEFAULT FALSE;
CREATE TABLE IF NOT EXISTS native_org_management_proposals(
 user_id text NOT NULL, proposal_id text NOT NULL, scope_brand_id text NOT NULL,
 kind text NOT NULL CHECK(kind IN('brand_create','brand_rename','brand_archive','type_create','type_edit','type_archive','role_create','role_edit')),
 target_id text, base_revision text, revision integer NOT NULL CHECK(revision>0),
 document jsonb NOT NULL CHECK(octet_length(document::text)<=16000),
 fingerprint text NOT NULL CHECK(fingerprint ~ '^[a-f0-9]{64}$'),
 receipt text NOT NULL CHECK(receipt ~ '^[a-f0-9]{32}$'),
 updated_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,proposal_id),
 FOREIGN KEY(user_id) REFERENCES native_org_management_pilot_users(user_id)
);
CREATE INDEX IF NOT EXISTS native_org_management_scope_idx ON native_org_management_proposals(user_id,scope_brand_id,updated_at DESC);
CREATE TABLE IF NOT EXISTS native_org_management_type_receipts(
 user_id text NOT NULL, brand_id text NOT NULL, proposal_id text NOT NULL,
 proposal_revision integer NOT NULL CHECK(proposal_revision>0),
 proposal_receipt text NOT NULL CHECK(proposal_receipt ~ '^[a-f0-9]{32}$'),
 receipt text NOT NULL CHECK(receipt ~ '^[a-f0-9]{32}$'), result jsonb NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,proposal_id),
 FOREIGN KEY(user_id,proposal_id) REFERENCES native_org_management_proposals(user_id,proposal_id)
);
ALTER TABLE native_org_management_type_receipts ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_org_management_pilot_users ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_org_management_proposals ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_org_management_pilot_users,native_org_management_proposals,native_org_management_type_receipts FROM PUBLIC, anon, authenticated;
COMMIT;
