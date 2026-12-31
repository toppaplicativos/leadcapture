-- Apply ONLY after native-radar-pilot.sql in an isolated staging project.
-- No Cron job, HTTP hook, secrets, real organization or paid provider is created.
BEGIN;
CREATE TABLE public.radar_pilot_jobs (
  user_id text NOT NULL,
  brand_id text NOT NULL,
  job_id text NOT NULL CHECK(job_id ~ '^[a-f0-9]{32}$'),
  fingerprint text NOT NULL,
  query text NOT NULL CHECK(length(query) BETWEEN 2 AND 120),
  location_label text NOT NULL CHECK(length(location_label) BETWEEN 1 AND 200),
  latitude double precision NOT NULL CHECK(latitude BETWEEN -90 AND 90),
  longitude double precision NOT NULL CHECK(longitude BETWEEN -180 AND 180),
  radius integer NOT NULL CHECK(radius BETWEEN 100 AND 50000),
  max_results integer NOT NULL CHECK(max_results BETWEEN 1 AND 20),
  run_at timestamptz NOT NULL,
  status text NOT NULL DEFAULT 'scheduled'
    CHECK(status IN ('scheduled','running','completed','review','failed','cancelled','expired')),
  lease_token uuid,
  lease_until timestamptz,
  result jsonb,
  error_code text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(user_id,brand_id,job_id)
);
CREATE UNIQUE INDEX radar_pilot_jobs_payload ON public.radar_pilot_jobs(user_id,brand_id,fingerprint);
CREATE INDEX radar_pilot_jobs_due ON public.radar_pilot_jobs(run_at)
  WHERE status='scheduled';
CREATE INDEX radar_pilot_jobs_lease ON public.radar_pilot_jobs(lease_until)
  WHERE status='running';
CREATE INDEX radar_pilot_jobs_scope_recent ON public.radar_pilot_jobs(user_id,brand_id,created_at DESC);
ALTER TABLE public.radar_pilot_jobs ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.radar_pilot_jobs FROM PUBLIC,anon,authenticated;
GRANT SELECT,INSERT ON public.radar_pilot_jobs TO leadcapture_radar_edge;
GRANT UPDATE(status,lease_token,lease_until,result,error_code,updated_at) ON public.radar_pilot_jobs TO leadcapture_radar_edge;
CREATE POLICY radar_jobs_scope ON public.radar_pilot_jobs TO leadcapture_radar_edge
  USING (user_id=current_setting('leadcapture.radar_user',true) AND brand_id=current_setting('leadcapture.radar_brand',true))
  WITH CHECK (user_id=current_setting('leadcapture.radar_user',true) AND brand_id=current_setting('leadcapture.radar_brand',true));
-- Short-lived one-use signed worker tickets. pg_net queues only the ticket,
-- never the persistent worker secret. A stolen/replayed ticket cannot start
-- multiple jobs; ticket receipt and due-claim are one transaction.
CREATE TABLE radar_pilot_private.worker_invocations (
  nonce text PRIMARY KEY CHECK(nonce ~ '^[a-f0-9]{32}$'),
  seen_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON radar_pilot_private.worker_invocations FROM PUBLIC;
GRANT INSERT(nonce) ON radar_pilot_private.worker_invocations TO leadcapture_radar_edge;
GRANT SELECT(nonce) ON radar_pilot_private.worker_invocations TO leadcapture_radar_edge;
-- This narrow privileged function performs only queue housekeeping + claims;
-- cannot create contacts, send messages or enable an organization. Invoke
-- exclusively from the authenticated worker endpoint.
CREATE FUNCTION radar_pilot_private.claim_due_job() RETURNS SETOF public.radar_pilot_jobs
  LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE claimed public.radar_pilot_jobs%ROWTYPE;
BEGIN
  DELETE FROM radar_pilot_private.worker_invocations WHERE seen_at<now()-interval '1 day';
  -- A stale lease never triggers an automatic second provider call. Review is
  -- deliberately conservative after the external response may have been lost.
  UPDATE public.radar_pilot_jobs j SET status='review',error_code='worker_interrupted',updated_at=now()
    WHERE j.status='running' AND j.lease_until<now();
  UPDATE public.radar_pilot_jobs j SET status='expired',error_code='schedule_expired',updated_at=now()
    WHERE j.status='scheduled' AND j.run_at<now()-interval '30 minutes';
  SELECT j.* INTO claimed FROM public.radar_pilot_jobs j
    JOIN public.radar_pilot_brands p ON p.user_id=j.user_id AND p.brand_id=j.brand_id AND p.enabled
    WHERE j.status='scheduled' AND j.run_at<=now()
    ORDER BY j.run_at,j.job_id FOR UPDATE OF j SKIP LOCKED LIMIT 1;
  IF NOT FOUND THEN RETURN; END IF;
  UPDATE public.radar_pilot_jobs j SET status='running',lease_token=gen_random_uuid(),
    lease_until=now()+interval '2 minutes',updated_at=now()
    WHERE j.user_id=claimed.user_id AND j.brand_id=claimed.brand_id AND j.job_id=claimed.job_id
    RETURNING j.* INTO claimed;
  RETURN NEXT claimed;
END $$;
REVOKE ALL ON FUNCTION radar_pilot_private.claim_due_job() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION radar_pilot_private.claim_due_job() TO leadcapture_radar_edge;
COMMIT;
