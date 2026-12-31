-- QA-only gate. Never auto-applied by a request. No pilot is enabled by this migration.
CREATE TABLE IF NOT EXISTS native_club_reviews_pilot_brands(
  user_id VARCHAR(64) NOT NULL,
  brand_id VARCHAR(64) NOT NULL,
  enabled BOOLEAN NOT NULL DEFAULT FALSE,
  PRIMARY KEY(user_id,brand_id)
);
ALTER TABLE native_club_reviews_pilot_brands ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_club_reviews_pilot_brands FROM PUBLIC,anon,authenticated;
