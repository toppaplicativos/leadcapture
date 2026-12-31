-- Isolated payment test intents. Never creates a user, organization, live subscription, or logs a password.
BEGIN;
CREATE TABLE IF NOT EXISTS native_signup_test_intents(
 operation_id text PRIMARY KEY CHECK(operation_id ~ '^[a-f0-9]{32}$'),
 fingerprint text NOT NULL CHECK(fingerprint ~ '^[a-f0-9]{64}$'),
 plan_id text NOT NULL, plan_slug text NOT NULL, price_cents integer NOT NULL CHECK(price_cents>0),
 billing_type text NOT NULL, attempted_at timestamptz NOT NULL DEFAULT now(),
 session_id text UNIQUE, checkout_url text,
 CHECK((session_id IS NULL)=(checkout_url IS NULL))
);
ALTER TABLE native_signup_test_intents ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_signup_test_intents FROM PUBLIC,anon,authenticated;
COMMIT;
