-- Opt-in staging migration. No store or worker enabled automatically.
BEGIN;
CREATE TABLE IF NOT EXISTS native_checkout_hold_pilot_stores (
 store_id text PRIMARY KEY,user_id text NOT NULL,brand_id text NOT NULL,
 enabled boolean NOT NULL DEFAULT false,
 hold_minutes integer NOT NULL DEFAULT 30 CHECK(hold_minutes BETWEEN 5 AND 60)
);
CREATE TABLE IF NOT EXISTS native_checkout_holds (
 order_id text PRIMARY KEY,store_id text NOT NULL,user_id text NOT NULL,brand_id text NOT NULL,
 expires_at timestamptz NOT NULL,
 state text NOT NULL DEFAULT 'held' CHECK(state IN ('held','settled','released')),
 release_reason text CHECK(release_reason IN ('expired','cancelled')),
 coupon_released_at timestamptz,
 created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS native_checkout_holds_due ON native_checkout_holds(expires_at)
 WHERE state='held';
CREATE INDEX IF NOT EXISTS native_checkout_holds_scope ON native_checkout_holds(user_id,brand_id,store_id,expires_at)
 WHERE state='held';
ALTER TABLE native_checkout_hold_pilot_stores ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_checkout_holds ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_checkout_hold_pilot_stores,native_checkout_holds FROM PUBLIC,anon,authenticated;
COMMIT;
