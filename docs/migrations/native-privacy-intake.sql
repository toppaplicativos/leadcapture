BEGIN;
-- Intake only. No DDL deletes or anonymizes accounts, organizations, or content.
CREATE TABLE native_privacy_pilot_users(user_id text PRIMARY KEY,enabled boolean NOT NULL DEFAULT false);
CREATE TABLE native_privacy_requests(
 id text PRIMARY KEY,user_id text NOT NULL,request_type text NOT NULL DEFAULT 'delete_account' CHECK(request_type='delete_account'),
 operation_id text NOT NULL,status text NOT NULL CHECK(status IN ('pending','acknowledged','withdrawn','retired')),
 revision int NOT NULL DEFAULT 1 CHECK(revision>0),created_at timestamptz NOT NULL DEFAULT now(),
 updated_at timestamptz NOT NULL DEFAULT now(),acknowledged_by text,
 UNIQUE(user_id,operation_id)
);
CREATE UNIQUE INDEX native_privacy_one_open ON native_privacy_requests(user_id) WHERE status IN ('pending','acknowledged');
CREATE INDEX native_privacy_queue ON native_privacy_requests(status,created_at,id);
CREATE TABLE native_privacy_rate(
 user_id text NOT NULL,bucket timestamptz NOT NULL,attempts int NOT NULL CHECK(attempts>0),
 PRIMARY KEY(user_id,bucket)
);
ALTER TABLE native_privacy_pilot_users ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_privacy_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_privacy_rate ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_privacy_pilot_users,native_privacy_requests,native_privacy_rate FROM PUBLIC,anon,authenticated;
COMMIT;
