-- Private, no-cost manual Video Studio / advanced creative briefs.
-- Opt-in in isolated QA; never consumed by billable legacy workers.
BEGIN;
CREATE TABLE IF NOT EXISTS native_generator_brands(
 user_id text NOT NULL,brand_id text NOT NULL,enabled boolean NOT NULL DEFAULT false,
 PRIMARY KEY(user_id,brand_id)
);
CREATE TABLE IF NOT EXISTS native_generator_drafts(
 user_id text NOT NULL,brand_id text NOT NULL,kind text NOT NULL CHECK(kind IN ('image','video')),
 id text NOT NULL,revision integer NOT NULL CHECK(revision>0),plan jsonb NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,kind,id)
);
CREATE TABLE IF NOT EXISTS native_generator_receipts(
 user_id text NOT NULL,brand_id text NOT NULL,kind text NOT NULL CHECK(kind IN ('image','video')),
 operation_id text NOT NULL,fingerprint text NOT NULL,result jsonb NOT NULL,
 PRIMARY KEY(user_id,brand_id,kind,operation_id)
);
ALTER TABLE native_generator_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_generator_drafts ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_generator_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_generator_brands,native_generator_drafts,native_generator_receipts FROM PUBLIC,anon,authenticated;
COMMIT;
