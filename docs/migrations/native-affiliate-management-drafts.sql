-- Private planning only. No canonical affiliate writes or publication. No enrolled brands.
BEGIN;
CREATE TABLE IF NOT EXISTS native_affiliate_management_pilot_brands (
 user_id VARCHAR(64) NOT NULL, brand_id VARCHAR(64) NOT NULL, enabled BOOLEAN NOT NULL DEFAULT FALSE,
 PRIMARY KEY(user_id,brand_id)
);
CREATE TABLE IF NOT EXISTS native_affiliate_management_drafts (
 user_id VARCHAR(64) NOT NULL, brand_id VARCHAR(64) NOT NULL, kind VARCHAR(40) NOT NULL, id VARCHAR(32) NOT NULL,
 source_id VARCHAR(64), source_revision VARCHAR(64), values_json JSONB NOT NULL, revision INTEGER NOT NULL CHECK(revision>0),
 status VARCHAR(16) NOT NULL CHECK(status IN ('draft','archived')), updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
 PRIMARY KEY(user_id,brand_id,kind,id), CHECK((source_id IS NULL)=(source_revision IS NULL))
);
CREATE TABLE IF NOT EXISTS native_affiliate_management_receipts (
 user_id VARCHAR(64) NOT NULL, brand_id VARCHAR(64) NOT NULL, operation_id VARCHAR(32) NOT NULL,
 payload_hash VARCHAR(64) NOT NULL,result_json JSONB NOT NULL,created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
 PRIMARY KEY(user_id,brand_id,operation_id)
);
ALTER TABLE native_affiliate_management_pilot_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_affiliate_management_drafts ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_affiliate_management_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_affiliate_management_pilot_brands,native_affiliate_management_drafts,native_affiliate_management_receipts FROM PUBLIC,anon,authenticated;
COMMIT;
