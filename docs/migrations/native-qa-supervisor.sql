BEGIN;
-- Explicitly enrolled isolated QA organizations only.
CREATE TABLE native_qa_supervisors (
 user_id text NOT NULL,brand_id text NOT NULL,enabled boolean NOT NULL DEFAULT false,
 desired text NOT NULL DEFAULT 'stopped' CHECK(desired IN ('stopped','running','paused')),
 revision integer NOT NULL DEFAULT 1 CHECK(revision>0),epoch integer NOT NULL DEFAULT 0 CHECK(epoch>=0),
 leader_token text,leader_until timestamptz,heartbeat_at timestamptz,
 pulses integer NOT NULL DEFAULT 0 CHECK(pulses>=0),last_pulse_at timestamptz,
 last_result text CHECK(last_result IN ('checked','retrying')),
 updated_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,brand_id),
 FOREIGN KEY(user_id,brand_id) REFERENCES native_qa_worker_pilot(user_id,brand_id),
 CHECK((leader_token IS NULL)=(leader_until IS NULL)),
 CHECK(desired='running' OR leader_token IS NULL)
);
CREATE TABLE native_qa_supervisor_commands (
 user_id text NOT NULL,brand_id text NOT NULL,operation_id text NOT NULL CHECK(operation_id ~ '^[a-f0-9]{32}$'),
 action text NOT NULL CHECK(action IN ('start','pause','resume','stop')),expected_revision integer NOT NULL CHECK(expected_revision>0),
 PRIMARY KEY(user_id,brand_id,operation_id),
 FOREIGN KEY(user_id,brand_id) REFERENCES native_qa_supervisors(user_id,brand_id)
);
ALTER TABLE native_qa_worker_jobs ADD COLUMN evidence_checks integer NOT NULL DEFAULT 0 CHECK(evidence_checks>=0);
ALTER TABLE native_qa_supervisors ENABLE ROW LEVEL SECURITY;
ALTER TABLE native_qa_supervisor_commands ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON native_qa_supervisors,native_qa_supervisor_commands FROM PUBLIC,anon,authenticated;
COMMIT;
