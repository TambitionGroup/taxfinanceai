-- WP-07 (TFAI-DEC-R1B-002; FU-6, FU-12, FU-22, FU-23 as detailed in TFAI_R1B_Full_Functional_Design.md, WP-07): the durable work
-- task an AI host hands to another, the write control of a task, the test of a Skill and the instructions as versions.
-- The R0 provider runtime (tfai_task, tfai_task_run, tfai_task_checkpoint) stays frozen and unchanged.
-- ---------------------------------------------------------------------------- 0. tables
CREATE TABLE public.tfai_work_task (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  task_no integer NOT NULL CHECK (task_no >= 1),
  purpose text NOT NULL CHECK (length(purpose) BETWEEN 1 AND 500),
  period_id uuid,
  skill_version_id uuid NOT NULL,                                  -- SKL-005: no execution without a Skill version
  state text NOT NULL CHECK (state IN ('OPEN', 'RUNNING', 'WAITING_OPERATOR', 'CANCELLED', 'TIMED_OUT', 'DONE')),
  version integer NOT NULL DEFAULT 1 CHECK (version >= 1),         -- raised by every accepted write, switch, stop and restart
  host_label text CHECK (length(host_label) BETWEEN 1 AND 40),     -- recorded, not proof of a host
  minutes integer NOT NULL CHECK (minutes BETWEEN 5 AND 1440),
  deadline_at timestamptz,
  pins jsonb NOT NULL CHECK (jsonb_typeof(pins) = 'object'),       -- {sources: [{source_id, sha256}], rules: {...}, instructions_version}
  checkpoint_no integer NOT NULL DEFAULT 0,
  checkpoint jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(checkpoint) = 'object'),
  question text,
  outcome text,
  output jsonb,
  cost text CHECK (length(cost) <= 40),
  calls_max integer NOT NULL CHECK (calls_max >= 1),
  calls_used integer NOT NULL DEFAULT 0 CHECK (calls_used BETWEEN 0 AND calls_max),
  retries_max integer NOT NULL CHECK (retries_max >= 0),
  retries_used integer NOT NULL DEFAULT 0 CHECK (retries_used BETWEEN 0 AND retries_max),
  items_used integer NOT NULL DEFAULT 0 CHECK (items_used >= 0),
  writing_txid bigint,                                             -- the transaction in which this task writes now; NULL outside it
  created_by_id bigint NOT NULL,
  created_at timestamptz NOT NULL,
  started_at timestamptz,
  ended_at timestamptz,
  PRIMARY KEY (company_id, id),
  UNIQUE (id),
  UNIQUE (company_id, task_no),
  FOREIGN KEY (company_id, period_id) REFERENCES public.tfai_fiscal_period (company_id, id),
  FOREIGN KEY (company_id, skill_version_id) REFERENCES public.tfai_skill_version (company_id, id),
  CHECK ((state IN ('CANCELLED', 'TIMED_OUT', 'DONE')) = (ended_at IS NOT NULL)),
  CHECK ((state = 'WAITING_OPERATOR') = (question IS NOT NULL)),
  CHECK (state <> 'RUNNING' OR (host_label IS NOT NULL AND deadline_at IS NOT NULL))
);

-- what the task looked like at each step, and who did it through which connection (AI-018)
CREATE TABLE public.tfai_work_checkpoint (
  company_id uuid NOT NULL,
  task_id uuid NOT NULL,
  no integer NOT NULL CHECK (no >= 1),
  event text NOT NULL CHECK (event IN ('CREATED', 'STARTED', 'CHECKPOINT', 'WAITING', 'SWITCHED', 'CANCELLED', 'TIMED_OUT', 'RESTARTED', 'DONE')),
  task_version integer NOT NULL,
  host_label text,
  channel text NOT NULL,
  connection_id uuid,
  content jsonb NOT NULL CHECK (jsonb_typeof(content) = 'object'),
  by_id bigint NOT NULL,
  at timestamptz NOT NULL,
  PRIMARY KEY (company_id, task_id, no),
  FOREIGN KEY (company_id, task_id) REFERENCES public.tfai_work_task (company_id, id)
);

-- the records a task made; one record belongs to one task
CREATE TABLE public.tfai_work_object (
  company_id uuid NOT NULL,
  object_id uuid NOT NULL,
  object_type text NOT NULL CHECK (object_type IN ('PROPOSAL', 'EXTRACTION_RECORD', 'SUPPLIER_DOCUMENT', 'WORKPAPER', 'WORKPAPER_LINE', 'RECONCILIATION')),
  task_id uuid NOT NULL,
  made_at_version integer NOT NULL,                                -- the task version that the write made
  object_version integer NOT NULL DEFAULT 1,                       -- for the kinds without a version of their own
  detached_task_version integer,                                   -- NULL while the task goes on
  checked_skill_version_id uuid NOT NULL,                          -- the Skill version the record was made or checked under
  needs_check boolean NOT NULL DEFAULT false,                      -- after a switch or a restart, until the host has looked again
  created_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, object_id),
  FOREIGN KEY (company_id, task_id) REFERENCES public.tfai_work_task (company_id, id),
  FOREIGN KEY (company_id, checked_skill_version_id) REFERENCES public.tfai_skill_version (company_id, id)
);
CREATE INDEX tfai_work_object_task ON public.tfai_work_object (company_id, task_id);

-- a step outside this system whose effect the database cannot see; its key makes it happen once (AI-030, AI-031)
CREATE TABLE public.tfai_work_operation (
  company_id uuid NOT NULL,
  task_id uuid NOT NULL,
  key text NOT NULL CHECK (key ~ '^[A-Za-z0-9._:-]{8,80}$'),
  what text NOT NULL CHECK (length(what) BETWEEN 1 AND 500),
  object_id uuid,
  depends_on text[] NOT NULL DEFAULT '{}',
  state text NOT NULL CHECK (state IN ('PENDING', 'DONE', 'FAILED', 'UNKNOWN')),
  attempts integer NOT NULL DEFAULT 1 CHECK (attempts >= 1),
  result text,
  evidence text,
  registered_at timestamptz NOT NULL,
  changed_at timestamptz NOT NULL,
  changed_by_id bigint NOT NULL,
  PRIMARY KEY (company_id, task_id, key),
  FOREIGN KEY (company_id, task_id) REFERENCES public.tfai_work_task (company_id, id)
);
CREATE INDEX tfai_work_operation_object ON public.tfai_work_operation (company_id, object_id) WHERE state = 'UNKNOWN';

-- the first answer to a write that carried an idempotency key
CREATE TABLE public.tfai_work_call (
  company_id uuid NOT NULL,
  task_id uuid NOT NULL,
  key text NOT NULL CHECK (key ~ '^[A-Za-z0-9._:-]{8,80}$'),
  tool text NOT NULL,
  input_sha256 text NOT NULL,
  result jsonb NOT NULL,
  at timestamptz NOT NULL,
  PRIMARY KEY (company_id, task_id, key),
  FOREIGN KEY (company_id, task_id) REFERENCES public.tfai_work_task (company_id, id)
);

-- SKL-002: a test run belongs to one Skill version and its exact content
CREATE TABLE public.tfai_skill_test (
  company_id uuid NOT NULL,
  id bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
  skill_version_id uuid NOT NULL,
  spec_sha256 text NOT NULL CHECK (spec_sha256 ~ '^[0-9a-f]{64}$'),
  passed boolean NOT NULL,
  cases jsonb NOT NULL CHECK (jsonb_typeof(cases) = 'array'),
  by_id bigint NOT NULL,
  at timestamptz NOT NULL,
  FOREIGN KEY (company_id, skill_version_id) REFERENCES public.tfai_skill_version (company_id, id)
);

DO $rls$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_work_task', 'tfai_work_checkpoint', 'tfai_work_object', 'tfai_work_operation', 'tfai_work_call', 'tfai_skill_test'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO tfai_svc USING (true) WITH CHECK (true)', t || '_svc_all', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
    EXECUTE format('GRANT SELECT, INSERT ON public.%I TO tfai_svc', t);
    EXECUTE format('GRANT DELETE ON public.%I TO tfai_bk_owner', t);  -- FU-33 (b) step 6: the Owner's reset only
    INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES (t, 'BUSINESS_HISTORY', NULL);
  END LOOP;
END
$rls$;
GRANT UPDATE (state, version, host_label, deadline_at, pins, checkpoint_no, checkpoint, question, outcome, output, cost, calls_used, retries_used, items_used, writing_txid,
              started_at, ended_at) ON public.tfai_work_task TO tfai_svc;
GRANT UPDATE (object_version, detached_task_version, checked_skill_version_id, needs_check) ON public.tfai_work_object TO tfai_svc;
GRANT UPDATE (state, attempts, result, evidence, changed_at, changed_by_id) ON public.tfai_work_operation TO tfai_svc;

-- the K3 functions draft and test the Skill packages of the AI hosts; the activation stays with the R0 function and its rules
GRANT INSERT ON public.tfai_skill_version TO tfai_svc;
CREATE POLICY tfai_skill_version_svc_insert ON public.tfai_skill_version FOR INSERT TO tfai_svc WITH CHECK (status = 'DRAFT');

-- the types a tool takes other than text; what is not named here is text (NFR-019)
ALTER TABLE public.tfai_tool ADD COLUMN types jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(types) = 'object');
