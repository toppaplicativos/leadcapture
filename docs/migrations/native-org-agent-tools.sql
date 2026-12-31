-- Optional pilot. No canonical profile, skill, knowledge or channel writes.
BEGIN;
CREATE TABLE IF NOT EXISTS native_org_agent_tools_brands (
  user_id text NOT NULL, brand_id text NOT NULL,
  enabled boolean NOT NULL DEFAULT false,
  PRIMARY KEY (user_id, brand_id)
);
CREATE TABLE IF NOT EXISTS native_org_agent_tools_drafts (
  user_id text NOT NULL, brand_id text NOT NULL, section text NOT NULL,
  revision integer NOT NULL CHECK(revision > 0), document jsonb NOT NULL,
  fingerprint text NOT NULL, receipt text NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(user_id, brand_id, section),
  FOREIGN KEY(user_id, brand_id) REFERENCES native_org_agent_tools_brands(user_id, brand_id),
  CHECK(section IN ('profile','instagram','whatsapp','squad','knowledge') OR section ~ '^(skill|knowledge):[A-Za-z0-9_-]{1,100}$'),
  CHECK(octet_length(document::text) <= 60000),
  CHECK(fingerprint ~ '^[a-f0-9]{64}$'), CHECK(receipt ~ '^[a-f0-9]{32}$')
);
ALTER TABLE native_org_agent_tools_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_org_agent_tools_drafts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_org_agent_tools_brands,native_org_agent_tools_drafts FROM PUBLIC, anon, authenticated;
COMMIT;
