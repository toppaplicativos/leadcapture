BEGIN;
CREATE TABLE native_account_settings_pilot_users(
 user_id text PRIMARY KEY,enabled boolean NOT NULL DEFAULT false
);
CREATE TABLE native_account_password_rate(
 user_id text NOT NULL,bucket timestamptz NOT NULL,attempts integer NOT NULL CHECK(attempts>0),
 PRIMARY KEY(user_id,bucket)
);
CREATE TABLE native_account_password_receipts(
 user_id text NOT NULL,operation_id text NOT NULL,state text NOT NULL DEFAULT 'committed' CHECK(state IN ('committed','retired')),created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,operation_id)
);
-- No password, new/old hash or bearer in receipt/rate tables.
ALTER TABLE native_account_settings_pilot_users ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_account_password_rate ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_account_password_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_account_settings_pilot_users,native_account_password_rate,native_account_password_receipts FROM PUBLIC,anon,authenticated;
COMMIT;
