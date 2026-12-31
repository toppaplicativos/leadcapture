-- Opt-in checkout CEP reference. No buyer identity is sent to postal providers.
-- Run only on isolated staging after native-public-checkout/holds.
BEGIN;
CREATE TABLE native_checkout_postal_pilot_stores(
 store_id text PRIMARY KEY,user_id text NOT NULL,brand_id text NOT NULL,
 enabled boolean NOT NULL DEFAULT false,
 provider text NOT NULL CHECK(provider IN ('brasilapi','viacep')),
 policy text NOT NULL CHECK(policy IN ('verified_only','manual_review')),
 daily_limit integer NOT NULL DEFAULT 30 CHECK(daily_limit BETWEEN 1 AND 100)
);
-- Shared public reference cache, not a buyer/address history. Never store
-- number, complement, name, phone, IP, or geographic coordinates.
CREATE TABLE native_checkout_postal_cache(
 provider text NOT NULL CHECK(provider IN ('brasilapi','viacep')),
 cep text NOT NULL CHECK(cep ~ '^[0-9]{8}$'),
 status text NOT NULL CHECK(status IN ('found','not_found')),
 reference jsonb,
 expires_at timestamptz NOT NULL,
 PRIMARY KEY(provider,cep),
 CHECK((status='found')=(reference IS NOT NULL))
);
CREATE TABLE native_checkout_postal_budget(
 day date NOT NULL, scope_key text NOT NULL, requests integer NOT NULL CHECK(requests BETWEEN 1 AND 300),
 PRIMARY KEY(day,scope_key)
);
ALTER TABLE native_checkout_fulfillment ADD CONSTRAINT native_checkout_fulfillment_scope_unique UNIQUE(order_id,store_id,user_id,brand_id);
CREATE TABLE native_checkout_address_reviews(
 order_id text PRIMARY KEY,store_id text NOT NULL,user_id text NOT NULL,brand_id text NOT NULL,
 status text NOT NULL CHECK(status IN ('cep_matched','manual_review','merchant_confirmed')),
 confirmed_at timestamptz,confirmed_by text,
 FOREIGN KEY(order_id,store_id,user_id,brand_id) REFERENCES native_checkout_fulfillment(order_id,store_id,user_id,brand_id),
 CHECK((status='merchant_confirmed')=(confirmed_at IS NOT NULL AND confirmed_by IS NOT NULL))
);
ALTER TABLE native_checkout_postal_pilot_stores ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_checkout_postal_cache ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_checkout_postal_budget ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_checkout_address_reviews ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_checkout_postal_pilot_stores,native_checkout_postal_cache,native_checkout_postal_budget,native_checkout_address_reviews FROM PUBLIC,anon,authenticated;
COMMIT;
