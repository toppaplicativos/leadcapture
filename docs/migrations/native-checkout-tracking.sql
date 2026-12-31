-- Explicit staging migration after native-public-checkout.
-- Nothing is enabled by default; issued tokens are revocable and time bounded.
BEGIN;
CREATE TABLE native_checkout_tracking_pilot_stores(
 store_id text PRIMARY KEY,user_id text NOT NULL,brand_id text NOT NULL,
 enabled boolean NOT NULL DEFAULT false,
 ttl_days integer NOT NULL DEFAULT 90 CHECK(ttl_days BETWEEN 7 AND 90)
);
CREATE TABLE native_checkout_tracking(
 order_id text PRIMARY KEY,store_id text NOT NULL,user_id text NOT NULL,brand_id text NOT NULL,
 nonce text NOT NULL CHECK(nonce ~ '^[a-f0-9]{32}$'),
 token_hash text NOT NULL UNIQUE CHECK(token_hash ~ '^[a-f0-9]{64}$'),
 expires_at timestamptz NOT NULL,revoked_at timestamptz,
 created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX native_checkout_tracking_scope ON native_checkout_tracking(store_id,user_id,brand_id);
ALTER TABLE native_checkout_tracking_pilot_stores ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_checkout_tracking ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_checkout_tracking_pilot_stores,native_checkout_tracking FROM PUBLIC,anon,authenticated;
COMMIT;
