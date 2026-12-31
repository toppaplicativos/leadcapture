BEGIN;
-- Planning metadata only. Never consumed by the legacy scheduler.
ALTER TABLE native_campaign_plans ADD COLUMN IF NOT EXISTS strategy jsonb
 CHECK (strategy IS NULL OR jsonb_typeof(strategy)='object');
COMMIT;
