BEGIN;
CREATE TABLE native_flow_plan_pilot_brands(
 user_id text NOT NULL,brand_id text NOT NULL,enabled boolean NOT NULL DEFAULT false,
 PRIMARY KEY(user_id,brand_id)
);
-- A design laboratory is never a published/scheduled flow_automations row.
CREATE TABLE native_flow_plans(
 user_id text NOT NULL,brand_id text NOT NULL,id text NOT NULL,version integer NOT NULL DEFAULT 1 CHECK(version>0),
 title text NOT NULL,description text NOT NULL,nodes jsonb NOT NULL,edges jsonb NOT NULL,
 archived boolean NOT NULL DEFAULT false,updated_at timestamptz NOT NULL DEFAULT now(),
 CHECK(jsonb_typeof(nodes)='array' AND jsonb_typeof(edges)='array'),
 PRIMARY KEY(user_id,brand_id,id)
);
CREATE INDEX native_flow_plans_recent ON native_flow_plans(user_id,brand_id,archived,updated_at DESC,id);
CREATE TABLE native_flow_plan_receipts(
 user_id text NOT NULL,brand_id text NOT NULL,operation_id text NOT NULL,fingerprint text NOT NULL,
 plan_id text NOT NULL,version integer NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,operation_id)
);
ALTER TABLE native_flow_plan_pilot_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_flow_plans ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_flow_plan_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_flow_plan_pilot_brands,native_flow_plans,native_flow_plan_receipts FROM PUBLIC,anon,authenticated;
COMMIT;
