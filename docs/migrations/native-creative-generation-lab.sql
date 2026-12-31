-- Isolated synthetic creative ledger. Never reads/debits legacy credits or calls Atlas.
BEGIN;
CREATE TABLE IF NOT EXISTS native_creative_lab_brands(
 user_id text NOT NULL,brand_id text NOT NULL,enabled boolean NOT NULL DEFAULT false,
 monthly_limit integer NOT NULL DEFAULT 48 CHECK(monthly_limit BETWEEN 1 AND 200),
 PRIMARY KEY(user_id,brand_id));
CREATE TABLE IF NOT EXISTS native_creative_lab_balances(
 user_id text NOT NULL,brand_id text NOT NULL,period text NOT NULL CHECK(period ~ '^[0-9]{4}-[0-9]{2}$'),
 quota integer NOT NULL CHECK(quota BETWEEN 1 AND 200),reserved integer NOT NULL DEFAULT 0 CHECK(reserved>=0),
 used integer NOT NULL DEFAULT 0 CHECK(used>=0),CHECK(reserved+used<=quota),
 PRIMARY KEY(user_id,brand_id,period));
CREATE TABLE IF NOT EXISTS native_creative_lab_jobs(
 user_id text NOT NULL,brand_id text NOT NULL,id text NOT NULL,operation_id text NOT NULL,
 fingerprint text NOT NULL,draft_id text NOT NULL,draft_revision integer NOT NULL CHECK(draft_revision>0),
 period text NOT NULL,snapshot jsonb NOT NULL,status text NOT NULL CHECK(status IN('queued','accepted','completed','partial','uncertain','cancelled','stale')),
 created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,id),UNIQUE(user_id,brand_id,operation_id),UNIQUE(user_id,brand_id,fingerprint),
 FOREIGN KEY(user_id,brand_id,period) REFERENCES native_creative_lab_balances(user_id,brand_id,period));
CREATE TABLE IF NOT EXISTS native_creative_lab_operations(
 user_id text NOT NULL,brand_id text NOT NULL,operation_id text NOT NULL,fingerprint text NOT NULL,job_id text NOT NULL,
 PRIMARY KEY(user_id,brand_id,operation_id),FOREIGN KEY(user_id,brand_id,job_id) REFERENCES native_creative_lab_jobs(user_id,brand_id,id));
CREATE TABLE IF NOT EXISTS native_creative_lab_outputs(
 user_id text NOT NULL,brand_id text NOT NULL,job_id text NOT NULL,ordinal integer NOT NULL CHECK(ordinal BETWEEN 1 AND 32),
 format text NOT NULL CHECK(format IN('1:1','4:5','9:16','16:9')),variation integer NOT NULL CHECK(variation BETWEEN 1 AND 4),
 with_text boolean NOT NULL,status text NOT NULL CHECK(status IN('reserved','accepted','completed','rejected','uncertain')),
 receipt text,reason text,attempts integer NOT NULL DEFAULT 0 CHECK(attempts BETWEEN 0 AND 1),
 PRIMARY KEY(user_id,brand_id,job_id,ordinal),FOREIGN KEY(user_id,brand_id,job_id) REFERENCES native_creative_lab_jobs(user_id,brand_id,id),
 CHECK((status IN('accepted','completed') AND receipt IS NOT NULL AND attempts=1) OR (status NOT IN('accepted','completed') AND receipt IS NULL)));
ALTER TABLE native_creative_lab_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_creative_lab_balances ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_creative_lab_jobs ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_creative_lab_outputs ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_creative_lab_operations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_creative_lab_brands,native_creative_lab_balances,native_creative_lab_jobs,native_creative_lab_outputs,native_creative_lab_operations FROM PUBLIC,anon,authenticated;
COMMIT;
