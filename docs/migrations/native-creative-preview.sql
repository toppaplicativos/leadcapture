-- Private no-cost editorial drafts. Never consumed by legacy generators.
BEGIN;
CREATE TABLE IF NOT EXISTS native_creative_preview_brands(user_id text NOT NULL,brand_id text NOT NULL,enabled boolean NOT NULL DEFAULT false,PRIMARY KEY(user_id,brand_id));
CREATE TABLE IF NOT EXISTS native_creative_preview_drafts(
 user_id text NOT NULL,brand_id text NOT NULL,id text NOT NULL,revision integer NOT NULL CHECK(revision>0),
 product_id text NOT NULL,product_revision text NOT NULL,product_snapshot jsonb NOT NULL,brief jsonb NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,id)
);
CREATE TABLE IF NOT EXISTS native_creative_preview_receipts(
 user_id text NOT NULL,brand_id text NOT NULL,operation_id text NOT NULL,fingerprint text NOT NULL,result jsonb NOT NULL,
 PRIMARY KEY(user_id,brand_id,operation_id)
);
ALTER TABLE native_creative_preview_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_creative_preview_drafts ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_creative_preview_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_creative_preview_brands,native_creative_preview_drafts,native_creative_preview_receipts FROM PUBLIC,anon,authenticated;
COMMIT;
