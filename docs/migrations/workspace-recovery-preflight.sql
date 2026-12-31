-- DRAFT ONLY. Never run automatically; separate operator review and backup.
-- One explicitly enrolled active owner/brand. No migration of legacy rows.
BEGIN;
CREATE ROLE leadcapture_recovery_runtime NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
CREATE SCHEMA workspace_recovery_private;
REVOKE ALL ON SCHEMA workspace_recovery_private FROM PUBLIC,anon,authenticated;
GRANT USAGE ON SCHEMA workspace_recovery_private TO leadcapture_recovery_runtime;
CREATE TABLE workspace_recovery_private.enrollment(
 owner_id text PRIMARY KEY, brand_id text NOT NULL, enabled boolean NOT NULL DEFAULT false
);
CREATE TABLE workspace_recovery_private.attempts(
 bucket timestamptz NOT NULL, rate_key text NOT NULL, attempts integer NOT NULL CHECK(attempts>0),
 PRIMARY KEY(bucket,rate_key)
);
CREATE TABLE workspace_recovery_private.sessions(
 token_hash text PRIMARY KEY CHECK(token_hash ~ '^[a-f0-9]{64}$'),
 owner_id text NOT NULL, brand_id text NOT NULL, password_fingerprint text NOT NULL,
 expires_at timestamptz NOT NULL
);
REVOKE ALL ON ALL TABLES IN SCHEMA workspace_recovery_private FROM PUBLIC,anon,authenticated;
-- Views are intentionally owner-executed to expose only explicitly enrolled,
-- currently active owner + active selected brand. No generic public endpoints.
CREATE VIEW workspace_recovery_private.identity AS
 SELECT u.id::text AS id, u.email, u.password_hash, u.name, u.role, u.account_kind,
 b.id::text AS brand_id,b.name AS brand_name,b.logo_url,b.secondary_color,b.status AS brand_status
 FROM public.users u JOIN workspace_recovery_private.enrollment e ON e.owner_id=u.id::text AND e.enabled
 JOIN public.brand_units b ON b.id::text=e.brand_id AND b.user_id=u.id
 JOIN public.user_brand_context ctx ON ctx.user_id=u.id AND ctx.active_brand_id=b.id
 WHERE u.is_active AND NOT coalesce(u.is_super_admin,false) AND u.account_kind='org'
 AND u.role IN ('org','admin') AND b.status='active';
CREATE VIEW workspace_recovery_private.platform AS
 SELECT value->'maintenance_mode' AS maintenance_mode,value->'modules' AS modules
 FROM public.master_settings WHERE key='platform_tools';
CREATE VIEW workspace_recovery_private.plans AS SELECT slug,name,tagline,price_cents,interval,billing_type,features,limits,is_featured,is_active,sort_order
 FROM public.plans WHERE is_active;
CREATE VIEW workspace_recovery_private.subscriptions AS
 SELECT i.id AS owner_id,i.brand_id, s.id,s.status,s.plan_id,p.slug AS plan_slug,p.name AS plan_name,p.limits AS plan_limits,s.current_period_end,s.updated_at,s.brand_id AS subscription_brand_id
 FROM workspace_recovery_private.identity i
 JOIN public.subscriptions s ON (s.user_id=i.id OR s.account_id=i.id OR s.brand_id=i.brand_id)
 AND (s.brand_id=i.brand_id OR s.brand_id IS NULL OR s.brand_id='')
 LEFT JOIN public.plans p ON p.id=s.plan_id
 WHERE s.status IN ('active','trialing','past_due');
CREATE VIEW workspace_recovery_private.crm AS
 SELECT c.id::text,c.owner_user_id::text,c.brand_id::text,c.name,c.trade_name,c.phone,c.email,c.website,c.address,c.city,c.state,c.category,c.subcategory,
 c.google_rating,c.google_reviews_count,c.tags,c.notes,c.source,c.status,c.has_whatsapp,c.whatsapp_validated_at AS whatsapp_checked_at,c.created_at,c.updated_at
 FROM public.customers c JOIN workspace_recovery_private.identity i ON i.id=c.owner_user_id AND i.brand_id=c.brand_id;
REVOKE ALL ON ALL TABLES IN SCHEMA workspace_recovery_private FROM PUBLIC,anon,authenticated;
GRANT SELECT ON workspace_recovery_private.identity,workspace_recovery_private.platform,workspace_recovery_private.plans,workspace_recovery_private.subscriptions,workspace_recovery_private.crm TO leadcapture_recovery_runtime;
GRANT SELECT,INSERT,UPDATE ON workspace_recovery_private.attempts TO leadcapture_recovery_runtime;
-- Own-session revocation by opaque token hash only in the handler.
GRANT SELECT,INSERT,DELETE ON workspace_recovery_private.sessions TO leadcapture_recovery_runtime;
-- Do not grant enrollment writes or base table access; bind LOGIN separately.
COMMIT;
