-- QA artifacts only. No real provider assets or customer media; opt-in lab and exact owner/brand.
BEGIN;
CREATE TABLE IF NOT EXISTS native_creative_lab_results(
 user_id text NOT NULL, brand_id text NOT NULL, job_id text NOT NULL,
 ordinal integer NOT NULL, receipt text NOT NULL CHECK(receipt ~ '^qa-[a-f0-9]{24}$'),
 sha256 text NOT NULL CHECK(sha256 ~ '^[a-f0-9]{64}$'),
 width integer NOT NULL CHECK(width BETWEEN 540 AND 960),
 height integer NOT NULL CHECK(height BETWEEN 540 AND 960),
 bytes bytea NOT NULL CHECK(octet_length(bytes) BETWEEN 16 AND 262144),
 created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,job_id,ordinal),
 FOREIGN KEY(user_id,brand_id,job_id,ordinal) REFERENCES native_creative_lab_outputs(user_id,brand_id,job_id,ordinal));
ALTER TABLE native_creative_lab_results ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_creative_lab_results FROM PUBLIC,anon,authenticated;
COMMIT;
