-- Optional staging-only registry. No automatic enablement.
BEGIN;
CREATE TABLE IF NOT EXISTS native_store_settings_pilot_brands(
 user_id text NOT NULL,brand_id text NOT NULL,enabled boolean NOT NULL DEFAULT false,
 PRIMARY KEY(user_id,brand_id)
);
ALTER TABLE native_store_settings_pilot_brands ENABLE ROW LEVEL SECURITY;
CREATE TABLE IF NOT EXISTS native_store_settings_receipts(
 user_id text NOT NULL,brand_id text NOT NULL,operation_id text NOT NULL,
 fingerprint text NOT NULL,section text NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,operation_id)
);
ALTER TABLE native_store_settings_receipts ENABLE ROW LEVEL SECURITY;
CREATE TABLE IF NOT EXISTS native_store_brand_images(
 id text PRIMARY KEY,user_id text NOT NULL,brand_id text NOT NULL,
 mime text NOT NULL CHECK(mime='image/webp'),bytes bytea NOT NULL CHECK(octet_length(bytes) BETWEEN 1 AND 460800),
 width integer NOT NULL CHECK(width BETWEEN 1 AND 1200),height integer NOT NULL CHECK(height BETWEEN 1 AND 1200),
 created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS native_store_brand_images_scope ON native_store_brand_images(user_id,brand_id);
ALTER TABLE native_store_brand_images ENABLE ROW LEVEL SECURITY;
COMMIT;
