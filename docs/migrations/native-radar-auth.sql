-- Staging only. Prerequisites: reviewed native-radar-pilot.sql, existing RLS,
-- PostgreSQL pgcrypto and the legacy bcrypt cost-12 credential population.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA radar_pilot_private;
CREATE TABLE radar_pilot_private.login_enabled_brands(
 user_id text NOT NULL,brand_id text NOT NULL,enabled boolean NOT NULL DEFAULT false,
 PRIMARY KEY(user_id,brand_id)
);
CREATE TABLE radar_pilot_private.login_rate(
 bucket timestamptz NOT NULL,rate_key text NOT NULL,attempts integer NOT NULL CHECK(attempts>0),
 PRIMARY KEY(bucket,rate_key)
);
CREATE TABLE radar_pilot_private.radar_sessions(
 session_id text PRIMARY KEY CHECK(session_id ~ '^[a-f0-9]{32}$'),
 user_id text NOT NULL,brand_id text NOT NULL,
 password_fingerprint text NOT NULL CHECK(password_fingerprint ~ '^[a-f0-9]{64}$'),
 created_at timestamptz NOT NULL DEFAULT now(),expires_at timestamptz NOT NULL,
 revoked_at timestamptz NULL
);
CREATE INDEX radar_sessions_owner ON radar_pilot_private.radar_sessions(user_id,brand_id,expires_at);
ALTER TABLE radar_pilot_private.login_enabled_brands ENABLE ROW LEVEL SECURITY;
ALTER TABLE radar_pilot_private.login_rate ENABLE ROW LEVEL SECURITY;
ALTER TABLE radar_pilot_private.radar_sessions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON radar_pilot_private.login_enabled_brands,radar_pilot_private.login_rate,radar_pilot_private.radar_sessions FROM PUBLIC,anon,authenticated,leadcapture_radar_edge;

-- No SELECT grant on password_hash, emails or session registry. The definer
-- returns only a narrow, already enrolled identity after bcrypt verification.
-- Both buckets charge before verification, including wrong/unknown credentials.
CREATE FUNCTION radar_pilot_private.issue_radar_session(p_email text,p_password text,p_rate_key text,p_session_id text)
RETURNS TABLE(outcome text,owner_id text,active_brand_id text,session_expires timestamptz)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE
 bucket_time timestamptz; allowed integer; verified boolean:=false;
 matched_id text; matched_brand text; stored_hash text; normalized_hash text;
 crypto_schema text; expires timestamptz; matches bigint;
 -- Constant cost-12 dummy bcrypt hash; never a real user or credential.
 dummy_hash constant text := '$2a$12$JaC83OPPaT/d.WvO9AfPGOaZ1JHfUmkuJ5DzqaNtzxw/imwDMtV16';
BEGIN
 IF p_email IS NULL OR length(p_email)>190 OR length(p_email)<3 OR p_email<>lower(trim(p_email))
   OR p_password IS NULL OR octet_length(p_password)<1 OR octet_length(p_password)>72
   OR p_rate_key IS NULL OR p_rate_key !~ '^[A-Za-z0-9_-]{43}$'
   OR p_session_id IS NULL OR p_session_id !~ '^[a-f0-9]{32}$'
 THEN RETURN QUERY SELECT 'invalid'::text,NULL::text,NULL::text,NULL::timestamptz;RETURN;END IF;
 bucket_time:=date_trunc('hour',now())+floor(extract(minute from now())/15)*interval '15 min';
 DELETE FROM radar_pilot_private.login_rate WHERE bucket<bucket_time-interval '2 days';
 allowed:=NULL;
 INSERT INTO radar_pilot_private.login_rate(bucket,rate_key,attempts) VALUES(bucket_time,'global',1)
 ON CONFLICT(bucket,rate_key) DO UPDATE SET attempts=login_rate.attempts+1 WHERE login_rate.attempts<60
 RETURNING attempts INTO allowed;
 IF allowed IS NULL THEN RETURN QUERY SELECT 'rate_limited'::text,NULL::text,NULL::text,NULL::timestamptz;RETURN;END IF;
 allowed:=NULL;
 INSERT INTO radar_pilot_private.login_rate(bucket,rate_key,attempts) VALUES(bucket_time,p_rate_key,1)
 ON CONFLICT(bucket,rate_key) DO UPDATE SET attempts=login_rate.attempts+1 WHERE login_rate.attempts<5
 RETURNING attempts INTO allowed;
 IF allowed IS NULL THEN RETURN QUERY SELECT 'rate_limited'::text,NULL::text,NULL::text,NULL::timestamptz;RETURN;END IF;

 -- Restrict to one matching existing owner and their exact active, opted-in
 -- brand; no creation, credential migration, platform/staff/affiliate login.
 SELECT u.id::text,b.id::text,u.password_hash,count(*) OVER()
 INTO matched_id,matched_brand,stored_hash,matches
 FROM public.users u
 JOIN public.user_brand_context c ON c.user_id=u.id
 JOIN public.brand_units b ON b.id=c.active_brand_id AND b.user_id=u.id AND b.status='active'
 JOIN public.radar_pilot_brands p ON p.user_id=u.id AND p.brand_id=b.id AND p.enabled=true
 JOIN radar_pilot_private.login_enabled_brands e ON e.user_id=u.id::text AND e.brand_id=b.id::text AND e.enabled=true
 WHERE lower(u.email)=p_email AND u.is_active=true AND u.account_kind='org'
 AND u.role IN ('org','admin') AND coalesce(u.is_super_admin,false)=false
 LIMIT 1;
 IF matches=1 AND stored_hash ~ '^\$2[ab]\$12\$[./A-Za-z0-9]{53}$' THEN
   -- pgcrypto recognizes the compatible 2a variant for bcryptjs 2b hashes;
   -- 72-byte ceiling, cost 12 and tested UTF-8 fixtures. Unsupported hashes
   -- fail closed, never authenticate using a fallback.
   normalized_hash:='$2a$'||substring(stored_hash from 5);
 ELSE normalized_hash:=dummy_hash;matched_id:=NULL;END IF;
 SELECT n.nspname INTO crypto_schema FROM pg_catalog.pg_extension e
 JOIN pg_catalog.pg_namespace n ON n.oid=e.extnamespace WHERE e.extname='pgcrypto';
 IF crypto_schema IS NULL THEN RETURN QUERY SELECT 'unavailable'::text,NULL::text,NULL::text,NULL::timestamptz;RETURN;END IF;
 BEGIN
  EXECUTE format('SELECT %I.crypt($1,$2)=$2',crypto_schema) INTO verified USING p_password,normalized_hash;
 EXCEPTION WHEN others THEN
  RETURN QUERY SELECT 'unavailable'::text,NULL::text,NULL::text,NULL::timestamptz;RETURN;
 END;
 IF matched_id IS NULL OR verified IS DISTINCT FROM true THEN
   RETURN QUERY SELECT 'invalid'::text,NULL::text,NULL::text,NULL::timestamptz;RETURN;
 END IF;
 -- Serialize the bounded session registry for this exact owner/brand.
 PERFORM pg_advisory_xact_lock(hashtext(matched_id),hashtext(matched_brand||':radar_auth'));
 DELETE FROM radar_pilot_private.radar_sessions WHERE expires_at<now()-interval '1 day';
 UPDATE radar_pilot_private.radar_sessions SET revoked_at=now() WHERE user_id=matched_id AND brand_id=matched_brand AND revoked_at IS NULL
   AND password_fingerprint<>encode(sha256(convert_to(stored_hash,'UTF8')),'hex');
 IF (SELECT count(*) FROM radar_pilot_private.radar_sessions x WHERE x.user_id=matched_id AND x.brand_id=matched_brand AND x.revoked_at IS NULL AND x.expires_at>now())>=5 THEN
   RETURN QUERY SELECT 'session_limit'::text,NULL::text,NULL::text,NULL::timestamptz;RETURN;
 END IF;
 expires:=clock_timestamp()+interval '8 hours';
 INSERT INTO radar_pilot_private.radar_sessions(session_id,user_id,brand_id,password_fingerprint,expires_at)
 VALUES(p_session_id,matched_id,matched_brand,encode(sha256(convert_to(stored_hash,'UTF8')),'hex'),expires);
 RETURN QUERY SELECT 'issued'::text,matched_id,matched_brand,expires;
END $$;
REVOKE ALL ON FUNCTION radar_pilot_private.issue_radar_session(text,text,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION radar_pilot_private.issue_radar_session(text,text,text,text) TO leadcapture_radar_edge;

CREATE FUNCTION radar_pilot_private.radar_session_active(p_id text,p_owner text,p_brand text)
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
 SELECT EXISTS(
  SELECT 1 FROM radar_pilot_private.radar_sessions x
  JOIN public.users u ON u.id::text=x.user_id AND u.is_active=true AND u.account_kind='org' AND u.role IN ('org','admin') AND coalesce(u.is_super_admin,false)=false
  JOIN public.brand_units b ON b.id::text=x.brand_id AND b.user_id=u.id AND b.status='active'
  JOIN public.user_brand_context c ON c.user_id=u.id AND c.active_brand_id=b.id
  JOIN public.radar_pilot_brands p ON p.user_id=u.id AND p.brand_id=b.id AND p.enabled=true
  JOIN radar_pilot_private.login_enabled_brands e ON e.user_id=x.user_id AND e.brand_id=x.brand_id AND e.enabled=true
  WHERE x.session_id=p_id AND x.user_id=p_owner AND x.brand_id=p_brand AND x.revoked_at IS NULL AND x.expires_at>now()
   AND x.password_fingerprint=encode(sha256(convert_to(u.password_hash,'UTF8')),'hex')
 )
$$;
REVOKE ALL ON FUNCTION radar_pilot_private.radar_session_active(text,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION radar_pilot_private.radar_session_active(text,text,text) TO leadcapture_radar_edge;

CREATE FUNCTION radar_pilot_private.revoke_radar_session(p_id text,p_owner text,p_brand text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 UPDATE radar_pilot_private.radar_sessions SET revoked_at=coalesce(revoked_at,now())
 WHERE session_id=p_id AND user_id=p_owner AND brand_id=p_brand;
 RETURN FOUND;
END $$;
REVOKE ALL ON FUNCTION radar_pilot_private.revoke_radar_session(text,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION radar_pilot_private.revoke_radar_session(text,text,text) TO leadcapture_radar_edge;
COMMIT;
