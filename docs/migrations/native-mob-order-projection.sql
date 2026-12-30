-- Staging only, after native-order-operations and native-public-checkout.
-- No brand enrollment; no automatic historic backfill.
BEGIN;
CREATE TABLE native_mob_projection_pilot_brands(
 user_id text NOT NULL,brand_id text NOT NULL,enabled boolean NOT NULL DEFAULT false,
 PRIMARY KEY(user_id,brand_id)
);
CREATE TABLE native_mob_projection_receipts(
 event_id text PRIMARY KEY,order_id text NOT NULL,user_id text NOT NULL,brand_id text NOT NULL,delivery_id text NOT NULL,
 mob_status text NOT NULL,outcome text NOT NULL,projected_stage text CHECK(projected_stage IN ('in_transit','delivered')),
 event_at timestamp NOT NULL,created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX native_mob_projection_scope ON native_mob_projection_receipts(user_id,brand_id,order_id,event_at);
ALTER TABLE native_mob_projection_pilot_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_mob_projection_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_mob_projection_pilot_brands,native_mob_projection_receipts FROM PUBLIC,anon,authenticated;
COMMIT;
