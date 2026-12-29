BEGIN;
-- Deliberately not campaign_history, which the dispatch engine consumes.
CREATE TABLE native_campaign_plan_pilot_brands(
 user_id text NOT NULL,brand_id text NOT NULL,enabled boolean NOT NULL DEFAULT false,
 PRIMARY KEY(user_id,brand_id)
);
CREATE TABLE native_campaign_plans(
 user_id text NOT NULL,brand_id text NOT NULL,id text NOT NULL,
 version integer NOT NULL DEFAULT 1 CHECK(version>0),
 title text NOT NULL,goal text NOT NULL,audience_note text NOT NULL,
 blocks jsonb NOT NULL CHECK(jsonb_typeof(blocks)='array'),
 archived boolean NOT NULL DEFAULT false,
 updated_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,id)
);
CREATE INDEX native_campaign_plans_recent ON native_campaign_plans(user_id,brand_id,archived,updated_at DESC,id);
CREATE TABLE native_campaign_plan_receipts(
 user_id text NOT NULL,brand_id text NOT NULL,operation_id text NOT NULL,
 fingerprint text NOT NULL,plan_id text NOT NULL,version integer NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,operation_id)
);
ALTER TABLE native_campaign_plan_pilot_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_campaign_plans ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_campaign_plan_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_campaign_plan_pilot_brands,native_campaign_plans,native_campaign_plan_receipts FROM PUBLIC,anon,authenticated;
COMMIT;
