-- Optional, isolated native inventory pilot. Apply only after native-order-operations.sql.
-- No activation by migration. Register exact verified products only after role/concurrency audit.
CREATE TABLE IF NOT EXISTS native_inventory_pilot_products(
 product_id text PRIMARY KEY, user_id text NOT NULL, brand_id text NOT NULL,
 enabled boolean NOT NULL DEFAULT false
);
CREATE TABLE IF NOT EXISTS native_inventory_receipts(
 user_id text NOT NULL,brand_id text NOT NULL,operation_id text NOT NULL,
 fingerprint text NOT NULL,result jsonb NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,operation_id)
);
ALTER TABLE native_inventory_pilot_products ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_inventory_receipts ENABLE ROW LEVEL SECURITY;

-- Prevent all uncoordinated legacy writes to enrolled product projections and ledgers.
-- This is a consistency fence, not authorization for a privileged DB role.
CREATE OR REPLACE FUNCTION enforce_native_stock_guard() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public AS $$
DECLARE oldj jsonb; newj jsonb; oldpid text; newpid text; pp record; j jsonb; oid text;
BEGIN
 oldj := CASE WHEN TG_OP='INSERT' THEN NULL ELSE to_jsonb(OLD) END;
 newj := CASE WHEN TG_OP='DELETE' THEN NULL ELSE to_jsonb(NEW) END;
 oldpid := CASE WHEN TG_TABLE_NAME IN ('products','commerce_products') THEN oldj->>'id' ELSE oldj->>'product_id' END;
 newpid := CASE WHEN TG_TABLE_NAME IN ('products','commerce_products') THEN newj->>'id' ELSE newj->>'product_id' END;
 FOR pp IN SELECT * FROM public.native_inventory_pilot_products WHERE enabled AND product_id IN (oldpid,newpid)
 LOOP
   IF TG_OP='DELETE' OR (TG_OP='UPDATE' AND oldpid IS DISTINCT FROM newpid) THEN
      RAISE EXCEPTION 'native stock identity protected';
   END IF;
   FOREACH j IN ARRAY ARRAY[oldj,newj] LOOP
     IF j IS NOT NULL AND (j->>'user_id' IS DISTINCT FROM pp.user_id OR
         (CASE WHEN TG_TABLE_NAME='stock_movements' THEN j->'meta_json'->>'brand_id' ELSE j->>'brand_id' END) IS DISTINCT FROM pp.brand_id) THEN
       RAISE EXCEPTION 'native stock scope protected';
     END IF;
   END LOOP;
   IF TG_TABLE_NAME IN ('stock_movements','inventory_movements') AND TG_OP<>'INSERT' THEN
      RAISE EXCEPTION 'native stock ledger immutable';
   END IF;
   IF NULLIF(current_setting('leadcapture.native_inventory_product_id',true),'')=pp.product_id THEN
     -- Manual inventory moves cannot mutate reservation ownership or create an order-linked stock move.
     IF TG_TABLE_NAME='stock_reservations' OR (TG_TABLE_NAME='stock_movements' AND newj->>'order_id' IS NOT NULL) THEN
       RAISE EXCEPTION 'native reservation protected';
     END IF;
     CONTINUE;
   END IF;
   oid := NULLIF(current_setting('leadcapture.native_order_id',true),'');
   IF oid IS NULL OR NOT EXISTS (
      SELECT 1 FROM public.native_order_allocations a JOIN public.native_order_control c
      ON c.order_id=a.order_id AND c.user_id=a.user_id AND c.brand_id=a.brand_id
      WHERE a.order_id=oid AND a.product_id=pp.product_id AND a.user_id=pp.user_id AND a.brand_id=pp.brand_id AND a.tracked
   ) THEN RAISE EXCEPTION 'native stock writer required'; END IF;
   IF (TG_TABLE_NAME IN ('stock_reservations','stock_movements') AND newj->>'order_id' IS DISTINCT FROM oid)
      OR (TG_TABLE_NAME='inventory_movements' AND newj->>'reference_id' IS DISTINCT FROM oid) THEN
       RAISE EXCEPTION 'native stock order protected';
   END IF;
 END LOOP;
 IF TG_OP='DELETE' THEN RETURN OLD; ELSE RETURN NEW; END IF;
END $$;
REVOKE ALL ON FUNCTION enforce_native_stock_guard() FROM PUBLIC;
DO $$ DECLARE t text; BEGIN
 FOREACH t IN ARRAY ARRAY['products','commerce_products','inventory','stock_reservations','stock_movements','inventory_movements'] LOOP
   EXECUTE format('DROP TRIGGER IF EXISTS native_stock_guard ON %I',t);
   EXECUTE format('CREATE TRIGGER native_stock_guard BEFORE INSERT OR UPDATE OR DELETE ON %I FOR EACH ROW EXECUTE FUNCTION enforce_native_stock_guard()',t);
 END LOOP;
END $$;
