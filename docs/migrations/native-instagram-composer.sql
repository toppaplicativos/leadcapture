-- Explicit private pilot only. Never consumed by the legacy publishing worker.
BEGIN;
CREATE TABLE IF NOT EXISTS native_instagram_composer_brands (
 user_id text NOT NULL, brand_id text NOT NULL, enabled boolean NOT NULL DEFAULT false,
 PRIMARY KEY(user_id,brand_id)
);
CREATE TABLE IF NOT EXISTS native_instagram_drafts (
 user_id text NOT NULL, brand_id text NOT NULL, id text NOT NULL,
 revision integer NOT NULL CHECK(revision>0), draft jsonb NOT NULL,
 updated_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,id),
 CHECK(jsonb_typeof(draft)='object')
);
CREATE TABLE IF NOT EXISTS native_instagram_draft_receipts (
 user_id text NOT NULL, brand_id text NOT NULL, operation_id text NOT NULL,
 payload_hash text NOT NULL, result jsonb NOT NULL,
 PRIMARY KEY(user_id,brand_id,operation_id)
);
ALTER TABLE native_instagram_composer_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_instagram_drafts ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_instagram_draft_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_instagram_composer_brands, native_instagram_drafts, native_instagram_draft_receipts FROM PUBLIC, anon, authenticated;
COMMIT;
