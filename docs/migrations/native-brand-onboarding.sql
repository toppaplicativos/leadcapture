-- Optional public intake pilot; run only on isolated/staging until backup and RLS verified.
BEGIN;
CREATE TABLE IF NOT EXISTS brand_onboarding_submissions (
 id VARCHAR(36) PRIMARY KEY,
 customer_name VARCHAR(160) NOT NULL, customer_phone VARCHAR(40) NOT NULL,
 customer_email VARCHAR(160) NOT NULL, brand_name VARCHAR(160) NOT NULL,
 brand_slug VARCHAR(140), product_name VARCHAR(160) NOT NULL,
 payload JSONB NOT NULL, status VARCHAR(20) NOT NULL DEFAULT 'new',
 created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP, updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);
CREATE TABLE IF NOT EXISTS native_brand_onboarding_operations(
 operation_id text PRIMARY KEY CHECK(operation_id ~ '^[0-9a-f]{32}$'),
 fingerprint text CHECK(fingerprint ~ '^[0-9a-f]{64}$'),
 submission_id varchar(36) UNIQUE REFERENCES brand_onboarding_submissions(id) DEFERRABLE INITIALLY DEFERRED,
 outcome text NOT NULL DEFAULT 'committed' CHECK(outcome IN ('committed','retired')),
 created_at timestamptz NOT NULL DEFAULT now(),
 CHECK((outcome='committed' AND fingerprint IS NOT NULL AND submission_id IS NOT NULL) OR (outcome='retired' AND fingerprint IS NULL AND submission_id IS NULL))
);
ALTER TABLE native_brand_onboarding_operations ENABLE ROW LEVEL SECURITY;
ALTER TABLE brand_onboarding_submissions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_brand_onboarding_operations,brand_onboarding_submissions FROM PUBLIC,anon,authenticated;
COMMIT;
