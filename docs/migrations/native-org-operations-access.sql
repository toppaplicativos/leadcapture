-- Opt-in reversible access changes; no invitation, user creation, password reset,
-- courier dispatch, billing or notification. Installation alone does not enable writes.
CREATE TABLE IF NOT EXISTS native_org_operations_pilot_brands (
  owner_user_id varchar(36) NOT NULL, brand_id varchar(36) NOT NULL,
  enabled boolean NOT NULL DEFAULT false, settings_enabled boolean NOT NULL DEFAULT false,
  PRIMARY KEY(owner_user_id,brand_id)
);
CREATE TABLE IF NOT EXISTS native_org_operations_receipts (
  owner_user_id varchar(36) NOT NULL, brand_id varchar(36) NOT NULL,
  operation_id varchar(64) NOT NULL, fingerprint varchar(64) NOT NULL,
  result jsonb NOT NULL, created_at timestamp NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY(owner_user_id,brand_id,operation_id)
);
ALTER TABLE native_org_operations_pilot_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_org_operations_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_org_operations_pilot_brands,native_org_operations_receipts FROM PUBLIC,anon,authenticated;
