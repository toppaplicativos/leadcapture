-- Isolated QA only. Requires native-checkout-holds.sql. No gateway account,
-- store enrollment, real charge or worker is activated by this migration.
BEGIN;
ALTER TABLE native_checkout_holds ADD COLUMN IF NOT EXISTS kind text NOT NULL DEFAULT 'manual'
 CHECK(kind IN ('manual','gateway_test'));
ALTER TABLE native_order_control DROP CONSTRAINT IF EXISTS native_order_control_stage_check;
ALTER TABLE native_order_control ADD CONSTRAINT native_order_control_stage_check
 CHECK(stage IN ('awaiting_payment','paid_manual','paid_gateway_test','preparing','ready','in_transit','delivered','cancelled'));
CREATE TABLE native_gateway_test_stores(
 store_id text PRIMARY KEY,user_id text NOT NULL,brand_id text NOT NULL,
 enabled boolean NOT NULL DEFAULT false,
 provider_account text NOT NULL CHECK(provider_account ~ '^acct_[A-Za-z0-9]+$')
);
CREATE TABLE native_gateway_test_intents(
 id text PRIMARY KEY,order_id text NOT NULL UNIQUE,store_id text NOT NULL,user_id text NOT NULL,brand_id text NOT NULL,
 provider_account text NOT NULL,amount_cents integer NOT NULL CHECK(amount_cents>0),
 currency text NOT NULL CHECK(currency='brl'),method text NOT NULL CHECK(method='card'),
 expires_at timestamptz NOT NULL,return_url text NOT NULL,
 state text NOT NULL DEFAULT 'reserved' CHECK(state IN ('reserved','starting','open','paid_test','expired','review')),
 provider_session_id text UNIQUE,provider_payment_id text UNIQUE,hosted_url text,
 started_at timestamptz,last_attempt_at timestamptz,last_checked_at timestamptz,error_code text,
 created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX native_gateway_test_due ON native_gateway_test_intents(expires_at) WHERE state IN ('reserved','starting','open','review');
CREATE TABLE native_gateway_test_events(
 event_id text PRIMARY KEY,intent_id text NOT NULL,received_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE native_gateway_test_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_gateway_test_events FROM PUBLIC,anon,authenticated;
ALTER TABLE native_gateway_test_stores ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_gateway_test_intents ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_gateway_test_stores,native_gateway_test_intents FROM PUBLIC,anon,authenticated;
COMMIT;
