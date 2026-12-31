-- Staged migration only. Do not apply to production until the existing
-- schema and permissions have been audited. Enrollment defaults to empty.
BEGIN;
CREATE TABLE IF NOT EXISTS public.radar_pilot_brands (
  user_id text NOT NULL,
  brand_id text NOT NULL,
  enabled boolean NOT NULL DEFAULT false,
  daily_provider_requests integer NOT NULL DEFAULT 10 CHECK (daily_provider_requests BETWEEN 1 AND 100),
  daily_capture_limit integer NOT NULL DEFAULT 10 CHECK (daily_capture_limit BETWEEN 1 AND 50),
  PRIMARY KEY(user_id,brand_id)
);
CREATE TABLE IF NOT EXISTS public.radar_pilot_provider_usage (
  user_id text NOT NULL,
  brand_id text NOT NULL,
  day date NOT NULL,
  requests integer NOT NULL CHECK (requests > 0),
  last_request timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(user_id,brand_id,day)
);
-- Exact existing operation contract shared with the original Radar.
CREATE TABLE IF NOT EXISTS public.radar_capture_operations (
  user_id text NOT NULL, brand_id text NOT NULL, operation_id text NOT NULL,
  fingerprint text NOT NULL, claim_token text NOT NULL,
  status text NOT NULL CHECK(status IN ('running','completed','review','acknowledged','cancelled')),
  place_ids jsonb NOT NULL, requested_count integer NOT NULL,
  run_id text, run_limit integer, run_signature text, receipt jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(user_id,brand_id,operation_id)
);
CREATE UNIQUE INDEX IF NOT EXISTS radar_one_unresolved ON public.radar_capture_operations(user_id,brand_id)
  WHERE status IN ('running','review');
CREATE INDEX IF NOT EXISTS radar_operations_run ON public.radar_capture_operations(user_id,brand_id,run_id);
CREATE INDEX IF NOT EXISTS radar_operations_recent ON public.radar_capture_operations(user_id,brand_id,updated_at DESC);
ALTER TABLE public.radar_pilot_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.radar_pilot_provider_usage ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.radar_capture_operations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.radar_pilot_brands,public.radar_pilot_provider_usage,public.radar_capture_operations FROM PUBLIC,anon,authenticated;
-- Dedicated group role; staging operator provisions a separate LOGIN with
-- a generated password, membership in this role only, and no other grants.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='leadcapture_radar_edge') THEN
    CREATE ROLE leadcapture_radar_edge NOLOGIN NOBYPASSRLS;
  END IF;
END $$;
GRANT USAGE ON SCHEMA public TO leadcapture_radar_edge;
GRANT SELECT(id,is_active,account_kind,role) ON public.users TO leadcapture_radar_edge;
GRANT SELECT(id,user_id,status,name) ON public.brand_units TO leadcapture_radar_edge;
GRANT SELECT(user_id,active_brand_id) ON public.user_brand_context TO leadcapture_radar_edge;
GRANT SELECT(user_id,account_id,brand_id,status,current_period_end,trial_ends_at,plan_id,updated_at) ON public.subscriptions TO leadcapture_radar_edge;
GRANT SELECT(id,limits) ON public.plans TO leadcapture_radar_edge;
GRANT SELECT(id,owner_user_id,user_id,brand_id,google_place_id,phone,source_details,created_at)
  ON public.customers TO leadcapture_radar_edge;
GRANT INSERT(id,owner_user_id,user_id,brand_id,google_place_id,name,phone,address,website,latitude,longitude,category,
  google_rating,google_reviews_count,google_maps_uri,business_status,source,status,source_details,tags)
  ON public.customers TO leadcapture_radar_edge;
-- These policies only affect the new dedicated role if the underlying table
-- already has RLS enabled. Do not toggle RLS on the legacy tables.
CREATE POLICY radar_edge_user ON public.users FOR SELECT TO leadcapture_radar_edge
 USING (id=current_setting('leadcapture.radar_user',true));
CREATE POLICY radar_edge_brand ON public.brand_units FOR SELECT TO leadcapture_radar_edge
 USING (user_id=current_setting('leadcapture.radar_user',true));
CREATE POLICY radar_edge_context ON public.user_brand_context FOR SELECT TO leadcapture_radar_edge
 USING (user_id=current_setting('leadcapture.radar_user',true));
CREATE POLICY radar_edge_subscription ON public.subscriptions FOR SELECT TO leadcapture_radar_edge
 USING (user_id=current_setting('leadcapture.radar_user',true) OR account_id=current_setting('leadcapture.radar_user',true));
CREATE POLICY radar_edge_plan ON public.plans FOR SELECT TO leadcapture_radar_edge USING (true);
CREATE POLICY radar_edge_customer_read ON public.customers FOR SELECT TO leadcapture_radar_edge
 USING (owner_user_id=current_setting('leadcapture.radar_user',true) OR user_id=current_setting('leadcapture.radar_user',true));
CREATE POLICY radar_edge_customer_insert ON public.customers FOR INSERT TO leadcapture_radar_edge
 WITH CHECK (owner_user_id=current_setting('leadcapture.radar_user',true) AND user_id=owner_user_id
   AND brand_id=current_setting('leadcapture.radar_brand',true) AND source='google_places' AND status='new');
GRANT SELECT ON public.radar_pilot_brands TO leadcapture_radar_edge;
GRANT SELECT,INSERT,UPDATE ON public.radar_pilot_provider_usage TO leadcapture_radar_edge;
GRANT SELECT,INSERT ON public.radar_capture_operations TO leadcapture_radar_edge;
GRANT UPDATE(status,updated_at) ON public.radar_capture_operations TO leadcapture_radar_edge;
CREATE POLICY radar_pilot_enrollment_scope ON public.radar_pilot_brands FOR SELECT TO leadcapture_radar_edge
  USING (user_id=current_setting('leadcapture.radar_user',true) AND brand_id=current_setting('leadcapture.radar_brand',true));
CREATE POLICY radar_pilot_usage_scope ON public.radar_pilot_provider_usage TO leadcapture_radar_edge
  USING (user_id=current_setting('leadcapture.radar_user',true) AND brand_id=current_setting('leadcapture.radar_brand',true))
  WITH CHECK (user_id=current_setting('leadcapture.radar_user',true) AND brand_id=current_setting('leadcapture.radar_brand',true));
CREATE POLICY radar_pilot_operations_scope ON public.radar_capture_operations TO leadcapture_radar_edge
  USING (user_id=current_setting('leadcapture.radar_user',true) AND brand_id=current_setting('leadcapture.radar_brand',true))
  WITH CHECK (user_id=current_setting('leadcapture.radar_user',true) AND brand_id=current_setting('leadcapture.radar_brand',true));
-- The helper grants only the ability to hold a short SHARE lock; no opt-out
-- data or modification privilege is exposed. Scope is not caller-controlled SQL.
CREATE SCHEMA IF NOT EXISTS radar_pilot_private;
REVOKE ALL ON SCHEMA radar_pilot_private FROM PUBLIC;
GRANT USAGE ON SCHEMA radar_pilot_private TO leadcapture_radar_edge;
-- Narrow, read-only projection: do not grant direct access to master_settings
-- (may contain other private settings) or the global phone block list.
CREATE VIEW radar_pilot_private.platform_flags AS
 SELECT jsonb_build_object('maintenance_mode',value->'maintenance_mode',
   'modules',jsonb_build_object('prospect_radar',value->'modules'->'prospect_radar')) AS value
 FROM public.master_settings WHERE key='platform_tools';
REVOKE ALL ON radar_pilot_private.platform_flags FROM PUBLIC;
GRANT SELECT ON radar_pilot_private.platform_flags TO leadcapture_radar_edge;
CREATE FUNCTION radar_pilot_private.is_opted_out(p_phone text) RETURNS boolean
 LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM public.lgpd_optouts WHERE phone_normalized=p_phone)
 $$;
REVOKE ALL ON FUNCTION radar_pilot_private.is_opted_out(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION radar_pilot_private.is_opted_out(text) TO leadcapture_radar_edge;
CREATE FUNCTION radar_pilot_private.lock_optouts() RETURNS void LANGUAGE plpgsql
  SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
  LOCK TABLE public.lgpd_optouts IN SHARE MODE;
END $$;
REVOKE ALL ON FUNCTION radar_pilot_private.lock_optouts() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION radar_pilot_private.lock_optouts() TO leadcapture_radar_edge;
COMMIT;
