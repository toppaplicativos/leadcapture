-- Private proposals; separate default-off apply gate for isolated cosmetic/settings patches.
BEGIN;
CREATE TABLE IF NOT EXISTS native_org_store_experience_brands(
  user_id text NOT NULL, brand_id text NOT NULL, enabled boolean NOT NULL DEFAULT false, apply_enabled boolean NOT NULL DEFAULT false,
  PRIMARY KEY(user_id,brand_id)
);
ALTER TABLE native_org_store_experience_brands ADD COLUMN IF NOT EXISTS apply_enabled boolean NOT NULL DEFAULT false;
CREATE TABLE IF NOT EXISTS native_org_store_experience_drafts(
  user_id text NOT NULL,brand_id text NOT NULL,store_id text NOT NULL,
  revision integer NOT NULL CHECK(revision>0), source_revision text NOT NULL,
  document jsonb NOT NULL CHECK(jsonb_typeof(document)='object'),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(user_id,brand_id,store_id)
);
CREATE TABLE IF NOT EXISTS native_org_store_experience_receipts(
  user_id text NOT NULL,brand_id text NOT NULL,operation_id text NOT NULL,
  fingerprint text NOT NULL,result jsonb NOT NULL CHECK(jsonb_typeof(result)='object'),
  PRIMARY KEY(user_id,brand_id,operation_id)
);
ALTER TABLE native_org_store_experience_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_org_store_experience_drafts ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_org_store_experience_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_org_store_experience_brands,native_org_store_experience_drafts,native_org_store_experience_receipts FROM PUBLIC,anon,authenticated;
COMMIT;
