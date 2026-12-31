CREATE TABLE IF NOT EXISTS native_affiliate_portal_pilots (
 owner_user_id text NOT NULL, brand_id text NOT NULL, enabled boolean NOT NULL DEFAULT false,
 PRIMARY KEY(owner_user_id,brand_id)
);
CREATE TABLE IF NOT EXISTS native_affiliate_portal_drafts (
 id text PRIMARY KEY, owner_user_id text NOT NULL, brand_id text NOT NULL,
 affiliate_user_id text NOT NULL, credential_id text NOT NULL, kind text NOT NULL,
 payload jsonb NOT NULL, revision text NOT NULL UNIQUE, operation_id text NOT NULL,
 updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS native_affiliate_portal_drafts_scope ON native_affiliate_portal_drafts(owner_user_id,brand_id,affiliate_user_id,credential_id,kind,updated_at DESC);
CREATE TABLE IF NOT EXISTS native_affiliate_portal_receipts (
 owner_user_id text NOT NULL, brand_id text NOT NULL, affiliate_user_id text NOT NULL,
 credential_id text NOT NULL, operation_id text NOT NULL, request_hash text NOT NULL,
 result jsonb NOT NULL, created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(owner_user_id,brand_id,affiliate_user_id,credential_id,operation_id)
);
ALTER TABLE native_affiliate_portal_pilots ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_affiliate_portal_drafts ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_affiliate_portal_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_affiliate_portal_pilots,native_affiliate_portal_drafts,native_affiliate_portal_receipts FROM PUBLIC,anon,authenticated;
