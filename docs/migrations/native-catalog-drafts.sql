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
