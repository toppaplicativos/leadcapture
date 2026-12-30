-- Pilot inbox is not an external messaging queue. No sending worker consumes these records.
BEGIN;
CREATE TABLE IF NOT EXISTS native_instagram_inbox_brands(user_id text NOT NULL,brand_id text NOT NULL,enabled boolean NOT NULL DEFAULT false,PRIMARY KEY(user_id,brand_id));
CREATE TABLE IF NOT EXISTS native_instagram_reply_drafts(user_id text NOT NULL,brand_id text NOT NULL,connection_id text NOT NULL,sender_id text NOT NULL,revision int NOT NULL CHECK(revision>0),body text NOT NULL,updated_at timestamptz NOT NULL DEFAULT now(),PRIMARY KEY(user_id,brand_id,connection_id,sender_id));
CREATE TABLE IF NOT EXISTS native_instagram_reply_receipts(user_id text NOT NULL,brand_id text NOT NULL,operation_id text NOT NULL,payload_hash text NOT NULL,result jsonb NOT NULL,PRIMARY KEY(user_id,brand_id,operation_id));
ALTER TABLE native_instagram_inbox_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_instagram_reply_drafts ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_instagram_reply_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_instagram_inbox_brands,native_instagram_reply_drafts,native_instagram_reply_receipts FROM PUBLIC,anon,authenticated;
COMMIT;
