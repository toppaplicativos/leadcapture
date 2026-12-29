-- Staging-only after native-order-operations and native-inventory-operations.
-- NEVER enroll real stores/products without reviewing legacy writers, abuse controls,
-- fulfillment policy and payments. No store enabled by default.
BEGIN;
CREATE TABLE IF NOT EXISTS native_checkout_pilot_stores (
 store_id text PRIMARY KEY,user_id text NOT NULL,brand_id text NOT NULL,
 enabled boolean NOT NULL DEFAULT false,
 pickup_address text,
 payment_methods jsonb NOT NULL DEFAULT '[]',
 delivery_prefixes jsonb NOT NULL DEFAULT '[]',
 delivery_cents integer CHECK(delivery_cents BETWEEN 0 AND 100000),
 pending_limit integer NOT NULL DEFAULT 5 CHECK(pending_limit BETWEEN 1 AND 20)
);
CREATE TABLE IF NOT EXISTS native_checkout_receipts (
 store_id text NOT NULL,user_id text NOT NULL,brand_id text NOT NULL,
 operation_hash text NOT NULL,fingerprint text NOT NULL,
 order_id text,result jsonb NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(store_id,operation_hash)
);
CREATE UNIQUE INDEX IF NOT EXISTS native_checkout_order_unique ON native_checkout_receipts(order_id) WHERE order_id IS NOT NULL;
CREATE TABLE IF NOT EXISTS native_checkout_fulfillment(
 order_id text PRIMARY KEY,store_id text NOT NULL,user_id text NOT NULL,brand_id text NOT NULL,
 method text NOT NULL CHECK(method IN ('pickup','delivery')),address_json jsonb NOT NULL,
 shipping_cents integer NOT NULL CHECK(shipping_cents>=0),coupon_id text,
 customer_consent_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE native_checkout_pilot_stores ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_checkout_receipts ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_checkout_fulfillment ENABLE ROW LEVEL SECURITY;
COMMIT;
