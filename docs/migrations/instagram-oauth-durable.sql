-- Explicit staging migration. No account is connected, no token is created.
BEGIN;
CREATE TABLE instagram_oauth_pilot_brands(
 user_id text NOT NULL,brand_id text NOT NULL,enabled boolean NOT NULL DEFAULT false,
 PRIMARY KEY(user_id,brand_id)
);
CREATE TABLE instagram_oauth_intents(
 state_hash text PRIMARY KEY CHECK(state_hash ~ '^[0-9a-f]{64}$'),
 browser_hash text NOT NULL CHECK(browser_hash ~ '^[0-9a-f]{64}$'),
 user_id text NOT NULL,brand_id text NOT NULL,app_id text NOT NULL,redirect_uri text NOT NULL,
 status text NOT NULL CHECK(status IN ('pending','claimed','completed','failed','superseded')),
 expires_at timestamptz NOT NULL,created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX instagram_oauth_intents_scope ON instagram_oauth_intents(user_id,brand_id,expires_at);
ALTER TABLE instagram_oauth_pilot_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE instagram_oauth_intents ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON instagram_oauth_pilot_brands,instagram_oauth_intents FROM PUBLIC,anon,authenticated;
COMMIT;
