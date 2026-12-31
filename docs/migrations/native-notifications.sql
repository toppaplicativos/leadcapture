-- Isolated preview, after notification hub columns and native order migration.
BEGIN;
CREATE TABLE native_notifications_pilot_brands(
 user_id text NOT NULL,brand_id text NOT NULL,enabled boolean NOT NULL DEFAULT false,
 PRIMARY KEY(user_id,brand_id)
);
-- Keep original order notices immutable; read/archive belongs to the owner
-- viewing them, never to customer/order state.
CREATE TABLE native_notification_order_state(
 user_id text NOT NULL,brand_id text NOT NULL,notice_id text NOT NULL REFERENCES native_order_notices(id),
 is_read boolean NOT NULL DEFAULT false,is_archived boolean NOT NULL DEFAULT false,
 read_at timestamptz,updated_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,notice_id)
);
CREATE INDEX native_notifications_brand_created ON notifications(user_id,brand_id,app_target,is_archived,created_at DESC,id DESC);
CREATE INDEX native_order_notices_scope_created ON native_order_notices(user_id,brand_id,created_at DESC,id DESC);
ALTER TABLE native_notifications_pilot_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_notification_order_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_notifications_pilot_brands,native_notification_order_state FROM PUBLIC,anon,authenticated;
COMMIT;
