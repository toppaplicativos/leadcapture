-- Account-wide admin preference pilot: independent from any brand pilot.
BEGIN;
CREATE TABLE native_notification_preference_pilot_users(
 user_id text PRIMARY KEY,enabled boolean NOT NULL DEFAULT false
);
ALTER TABLE native_notification_preference_pilot_users ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_notification_preference_pilot_users FROM PUBLIC,anon,authenticated;
COMMIT;
