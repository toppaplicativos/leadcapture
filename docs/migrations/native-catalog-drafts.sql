-- Optional native draft pilot; never enable on an unverified live tenant.
-- No pilot rows created by migration.
CREATE TABLE IF NOT EXISTS native_catalog_pilot_brands(
 user_id text NOT NULL, brand_id text NOT NULL, enabled boolean NOT NULL DEFAULT false,
 PRIMARY KEY(user_id,brand_id)
);
CREATE TABLE IF NOT EXISTS native_catalog_receipts(
 user_id text NOT NULL, brand_id text NOT NULL, operation_id text NOT NULL,
 fingerprint text NOT NULL, result jsonb NOT NULL, created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,operation_id)
);
ALTER TABLE native_catalog_pilot_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_catalog_receipts ENABLE ROW LEVEL SECURITY;

-- Private draft presentation images. Not exposed to storefront/legacy product URLs.
CREATE TABLE IF NOT EXISTS native_catalog_draft_media(
 user_id text NOT NULL, brand_id text NOT NULL, product_id text NOT NULL REFERENCES products(id) ON DELETE CASCADE,
 id text NOT NULL, position integer NOT NULL CHECK(position BETWEEN 0 AND 2),
 mime text NOT NULL CHECK(mime='image/webp'), payload bytea NOT NULL CHECK(octet_length(payload) BETWEEN 1 AND 460800),
 width integer NOT NULL CHECK(width BETWEEN 1 AND 1200),
 height integer NOT NULL CHECK(height BETWEEN 1 AND 1200),
 PRIMARY KEY(user_id,brand_id,product_id,id),
 UNIQUE(user_id,brand_id,product_id,position)
);
ALTER TABLE native_catalog_draft_media ENABLE ROW LEVEL SECURITY;
