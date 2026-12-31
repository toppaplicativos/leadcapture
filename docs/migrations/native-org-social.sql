-- Organization social studio private proposals. No legacy publish/send worker consumes these rows.
BEGIN;
CREATE TABLE IF NOT EXISTS native_org_social_brands (
  user_id text NOT NULL, brand_id text NOT NULL, enabled boolean NOT NULL DEFAULT false,
  PRIMARY KEY (user_id,brand_id)
);
CREATE TABLE IF NOT EXISTS native_org_social_drafts (
  user_id text NOT NULL, brand_id text NOT NULL, id text NOT NULL,
  kind text NOT NULL CHECK(kind IN ('facebook_post','facebook_automation','facebook_reply','email_template')),
  revision integer NOT NULL CHECK(revision>0),
  payload jsonb NOT NULL CHECK(jsonb_typeof(payload)='object'),
  archived boolean NOT NULL DEFAULT false, updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(user_id,brand_id,id)
);
CREATE TABLE IF NOT EXISTS native_org_social_receipts (
  user_id text NOT NULL, brand_id text NOT NULL, operation_id text NOT NULL,
  payload_hash text NOT NULL, result jsonb NOT NULL CHECK(jsonb_typeof(result)='object'),
  PRIMARY KEY(user_id,brand_id,operation_id)
);
ALTER TABLE native_org_social_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_org_social_drafts ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_org_social_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_org_social_brands,native_org_social_drafts,native_org_social_receipts FROM PUBLIC,anon,authenticated;
COMMIT;
