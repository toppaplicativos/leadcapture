-- Synthetic-only durable queue. No production scheduler reads this table.
BEGIN;
CREATE TABLE IF NOT EXISTS native_instagram_publish_lab_brands(user_id text NOT NULL,brand_id text NOT NULL,enabled boolean NOT NULL DEFAULT false,PRIMARY KEY(user_id,brand_id));
CREATE TABLE IF NOT EXISTS native_instagram_publish_lab_jobs(
 user_id text NOT NULL,brand_id text NOT NULL,id text NOT NULL,draft_id text NOT NULL,draft_revision int NOT NULL,
 fingerprint text NOT NULL,payload jsonb NOT NULL,proposal_utc timestamptz,
 status text NOT NULL CHECK(status IN ('queued','accepted','confirmed','uncertain','stale','cancelled')),
 receipt text,attempts int NOT NULL DEFAULT 0 CHECK(attempts BETWEEN 0 AND 1),updated_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,id),UNIQUE(user_id,brand_id,draft_id,draft_revision)
);
CREATE TABLE IF NOT EXISTS native_instagram_publish_lab_receipts(user_id text NOT NULL,brand_id text NOT NULL,job_id text NOT NULL,receipt text NOT NULL,PRIMARY KEY(user_id,brand_id,job_id));
ALTER TABLE native_instagram_publish_lab_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_instagram_publish_lab_jobs ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_instagram_publish_lab_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_instagram_publish_lab_brands,native_instagram_publish_lab_jobs,native_instagram_publish_lab_receipts FROM PUBLIC,anon,authenticated;
COMMIT;
