-- No legacy activation or worker consumes a native assistant proposal.
BEGIN;
CREATE TABLE IF NOT EXISTS native_instagram_assistant_brands(user_id text NOT NULL,brand_id text NOT NULL,enabled boolean NOT NULL DEFAULT false,PRIMARY KEY(user_id,brand_id));
CREATE TABLE IF NOT EXISTS native_instagram_assistant_proposals(user_id text NOT NULL,brand_id text NOT NULL,revision int NOT NULL CHECK(revision>0),proposal jsonb NOT NULL,updated_at timestamptz NOT NULL DEFAULT now(),PRIMARY KEY(user_id,brand_id));
CREATE TABLE IF NOT EXISTS native_instagram_assistant_receipts(user_id text NOT NULL,brand_id text NOT NULL,operation_id text NOT NULL,payload_hash text NOT NULL,result jsonb NOT NULL,PRIMARY KEY(user_id,brand_id,operation_id));
ALTER TABLE native_instagram_assistant_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_instagram_assistant_proposals ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_instagram_assistant_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_instagram_assistant_brands,native_instagram_assistant_proposals,native_instagram_assistant_receipts FROM PUBLIC,anon,authenticated;
COMMIT;
