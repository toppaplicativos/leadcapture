-- Preview only; depends on existing platform_actions/action_logs and native-notifications.sql.
BEGIN;
CREATE TABLE native_platform_action_receipts(
 user_id text NOT NULL,brand_id text NOT NULL,operation_id text NOT NULL,
 fingerprint text NOT NULL,result jsonb NOT NULL,created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id,operation_id)
);
CREATE INDEX native_platform_actions_scope ON platform_actions(assigned_to_user_id,organization_id,app_context,status,due_at,created_at);
ALTER TABLE native_platform_action_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_platform_action_receipts FROM PUBLIC,anon,authenticated;
COMMIT;
