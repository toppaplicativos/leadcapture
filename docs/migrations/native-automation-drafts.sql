BEGIN;
-- Immutable plans, never consumed by automationDefinitionRunner/scheduler.
CREATE TABLE native_automation_draft_pilot_brands (
 user_id text NOT NULL, brand_id text NOT NULL, enabled boolean NOT NULL DEFAULT false,
 PRIMARY KEY(user_id,brand_id)
);
CREATE TABLE native_automation_draft_revisions (
 user_id text NOT NULL, brand_id text NOT NULL, id text NOT NULL,
 version integer NOT NULL CHECK(version BETWEEN 1 AND 100),
 definition jsonb NOT NULL CHECK(jsonb_typeof(definition)='object'),
 saved_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,id,version)
);
CREATE INDEX native_automation_draft_latest ON native_automation_draft_revisions(user_id,brand_id,id,version DESC);
CREATE TABLE native_automation_draft_receipts (
 user_id text NOT NULL, brand_id text NOT NULL, operation_id text NOT NULL,
 draft_id text NOT NULL, version integer NOT NULL, fingerprint text NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,operation_id),
 FOREIGN KEY(user_id,brand_id,draft_id,version)
 REFERENCES native_automation_draft_revisions(user_id,brand_id,id,version)
);
ALTER TABLE native_automation_draft_pilot_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_automation_draft_revisions ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_automation_draft_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_automation_draft_pilot_brands,native_automation_draft_revisions,native_automation_draft_receipts FROM PUBLIC,anon,authenticated;
COMMIT;
