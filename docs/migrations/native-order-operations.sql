-- Explicit PostgreSQL staging migration. Do not apply automatically at startup.
-- No brand is enabled by this migration. Only enable an isolated QA brand after
-- checking existing schemas, stock projections, backup and all legacy writers.
BEGIN;
CREATE TABLE IF NOT EXISTS native_order_pilot_brands (
 user_id text NOT NULL, brand_id text NOT NULL, enabled boolean NOT NULL DEFAULT FALSE,
 PRIMARY KEY(user_id,brand_id)
);
CREATE TABLE IF NOT EXISTS native_order_control (
 order_id text PRIMARY KEY,user_id text NOT NULL,brand_id text NOT NULL,
 stage text NOT NULL CHECK(stage IN ('awaiting_payment','paid_manual','preparing','ready','in_transit','delivered','cancelled')),
 revision integer NOT NULL DEFAULT 1, payment_reference text NULL, updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS native_order_manual_reference_unique ON native_order_control(user_id,brand_id,lower(btrim(payment_reference))) WHERE payment_reference IS NOT NULL;
CREATE TABLE IF NOT EXISTS native_order_receipts (
 user_id text NOT NULL,brand_id text NOT NULL,operation_id text NOT NULL,
 fingerprint text NOT NULL,order_id text NOT NULL,result jsonb NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,operation_id)
);
CREATE TABLE IF NOT EXISTS native_order_allocations (
 order_id text NOT NULL,user_id text NOT NULL,brand_id text NOT NULL,product_id text NOT NULL,
 quantity integer NOT NULL CHECK(quantity>0),tracked boolean NOT NULL,
 PRIMARY KEY(order_id,product_id)
);
-- Operational timeline and notifications become durable in the same transaction.
-- No background sender consumes these records. External push, automation, customer
-- WhatsApp and e-mail require a separately homologated delivery adapter.
CREATE TABLE IF NOT EXISTS native_order_notices (
 id text PRIMARY KEY,user_id text NOT NULL,brand_id text NOT NULL,order_id text NOT NULL,
 event text NOT NULL,created_at timestamptz DEFAULT now()
);
ALTER TABLE native_order_pilot_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_order_control ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_order_receipts ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_order_allocations ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_order_notices ENABLE ROW LEVEL SECURITY;
-- Existing owner-wide/legacy mutation routes must not silently overwrite specifically
-- managed orders or their reserved stock, including legacy GET metadata backfills.
-- Transaction-local guard is not an authorization boundary for privileged DB roles;
-- exact scope and RBAC are checked by the API. Protected legacy rows fail loudly.
CREATE OR REPLACE FUNCTION guard_native_order_write() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE k text; old_key text; new_key text;
BEGIN
 IF TG_OP <> 'INSERT' THEN
   old_key := CASE WHEN TG_TABLE_NAME='commerce_orders' THEN to_jsonb(OLD)->>'id' ELSE to_jsonb(OLD)->>'order_id' END;
 END IF;
 IF TG_OP <> 'DELETE' THEN
   new_key := CASE WHEN TG_TABLE_NAME='commerce_orders' THEN to_jsonb(NEW)->>'id' ELSE to_jsonb(NEW)->>'order_id' END;
 END IF;
 FOREACH k IN ARRAY ARRAY[old_key,new_key] LOOP
   IF k IS NOT NULL AND EXISTS (SELECT 1 FROM native_order_control WHERE order_id=k)
      AND current_setting('leadcapture.native_order_id',true) IS DISTINCT FROM k THEN
     RAISE EXCEPTION 'Pedido gerenciado pelo PDV nativo; use a operação específica.' USING ERRCODE='55000';
   END IF;
 END LOOP;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF;
 RETURN NEW;
END $$;
DO $$
DECLARE t text;
BEGIN
 FOREACH t IN ARRAY ARRAY['commerce_orders','commerce_order_items','commerce_order_events','order_management_meta','order_management_timeline','order_dispatch_status','stock_reservations','stock_movements'] LOOP
   EXECUTE format('DROP TRIGGER IF EXISTS native_order_guard ON %I',t);
   EXECUTE format('CREATE TRIGGER native_order_guard BEFORE INSERT OR UPDATE OR DELETE ON %I FOR EACH ROW EXECUTE FUNCTION guard_native_order_write()',t);
 END LOOP;
END $$;
COMMIT;
