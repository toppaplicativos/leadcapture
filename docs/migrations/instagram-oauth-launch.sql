-- Requires preceding instagram-oauth-durable migration. No account connected.
BEGIN;
CREATE TABLE IF NOT EXISTS instagram_oauth_browser_launches(
 ticket_hash text PRIMARY KEY CHECK(ticket_hash ~ '^[0-9a-f]{64}$'),
 user_id text NOT NULL,brand_id text NOT NULL,app_id text NOT NULL,redirect_uri text NOT NULL,
 status text NOT NULL CHECK(status IN ('pending','consumed','superseded')),
 expires_at timestamptz NOT NULL,created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS instagram_oauth_browser_launches_scope ON instagram_oauth_browser_launches(user_id,brand_id,expires_at);
ALTER TABLE instagram_oauth_browser_launches ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON instagram_oauth_browser_launches FROM PUBLIC,anon,authenticated;
COMMIT;
