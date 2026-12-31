-- Organization-owned plans only; no DNS configuration, external provider call,
-- algorithm assignment, registration, or production credential changes.
CREATE TABLE IF NOT EXISTS native_org_infra_pilot_brands (
 user_id text NOT NULL, brand_id text NOT NULL, enabled boolean NOT NULL DEFAULT false,
 PRIMARY KEY(user_id,brand_id)
);
CREATE TABLE IF NOT EXISTS native_org_infra_drafts (
 user_id text NOT NULL, brand_id text NOT NULL, id text NOT NULL,
 kind text NOT NULL CHECK(kind IN ('domain','provider')),
 fingerprint text NOT NULL CHECK(length(fingerprint)=64),
 payload jsonb NOT NULL CHECK(jsonb_typeof(payload)='object'),
 status text NOT NULL CHECK(status IN ('draft','cancelled')),
 created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,id)
);
ALTER TABLE native_org_infra_pilot_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_org_infra_drafts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_org_infra_pilot_brands,native_org_infra_drafts FROM PUBLIC,anon,authenticated;
