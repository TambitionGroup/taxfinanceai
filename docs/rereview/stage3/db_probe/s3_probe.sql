-- TaxFinanceAI Stage 3 database probe. SYNTHETIC DATA ONLY. Verification spike, not product code.
-- Proves that the Architecture rev 0.2 controls need only native PostgreSQL features:
--   V-03 agent binding / replay / overlap / revocation (§4.1.1)
--   V-07 task handoff with stale-write refusal (§4.7)
--   V-08 settings: one input, one authority, material change waits, credentials rejected (§4.6)
--   V-09 company fiscal periods and historical intake window (§4.9)
-- Runs in its own schema s3p on a disposable database; it does not touch the R0 schema.
CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE EXTENSION IF NOT EXISTS btree_gist;
DROP SCHEMA IF EXISTS s3p CASCADE;
CREATE SCHEMA s3p;
SET search_path = s3p, public;

CREATE TABLE company (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), name text NOT NULL);

-- ------------------------------------------------------------------ V-03 agent binding
CREATE TABLE agent (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), key bytea NOT NULL,
                    status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE','REVOKED')));
CREATE TABLE agent_binding (agent_id uuid REFERENCES agent, company_id uuid REFERENCES company,
                            PRIMARY KEY (agent_id, company_id));
CREATE TABLE root (company_id uuid REFERENCES company, kind text CHECK (kind IN ('INBOX','PROCESSED')),
                   folder_id text NOT NULL, version int NOT NULL DEFAULT 1, PRIMARY KEY (company_id, kind));
CREATE TABLE agent_nonce (agent_id uuid, nonce text, seen_at timestamptz NOT NULL DEFAULT now(),
                          PRIMARY KEY (agent_id, nonce));
CREATE TABLE receipt (id bigserial PRIMARY KEY, company_id uuid NOT NULL, drive_file_id text NOT NULL,
                      head_revision text NOT NULL, sha256 text NOT NULL, inbox_root_version int NOT NULL,
                      verifier_kind text NOT NULL, created_at timestamptz NOT NULL DEFAULT now(),
                      UNIQUE (company_id, drive_file_id, head_revision));

-- One entry point for every agent call: signature, time window, single-use nonce, revocation,
-- company binding, current roots. Returns the receipt id; a repeat of the same file revision is a no-op.
CREATE FUNCTION agent_source_register(p_agent uuid, p_ts timestamptz, p_nonce text, p_sig text, p_body jsonb)
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE a agent; c uuid := (p_body->>'company_id')::uuid; rid bigint; inbox root; processed root;
BEGIN
  SELECT * INTO a FROM agent WHERE id = p_agent;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-AGENT-UNKNOWN'; END IF;
  IF encode(hmac(convert_to(p_ts::text || '|' || p_nonce || '|' || p_body::text, 'UTF8'), a.key, 'sha256'), 'hex') <> p_sig THEN
    RAISE EXCEPTION 'E-AGENT-SIGNATURE'; END IF;
  IF abs(extract(epoch FROM now() - p_ts)) > 300 THEN RAISE EXCEPTION 'E-AGENT-STALE-REQUEST'; END IF;
  BEGIN
    INSERT INTO agent_nonce(agent_id, nonce) VALUES (p_agent, p_nonce);
  EXCEPTION WHEN unique_violation THEN RAISE EXCEPTION 'E-AGENT-REPLAY'; END;
  IF a.status <> 'ACTIVE' THEN RAISE EXCEPTION 'E-AGENT-REVOKED'; END IF;
  IF NOT EXISTS (SELECT 1 FROM agent_binding WHERE agent_id = p_agent AND company_id = c) THEN
    RAISE EXCEPTION 'E-AGENT-COMPANY'; END IF;
  SELECT * INTO inbox FROM root WHERE company_id = c AND kind = 'INBOX';
  SELECT * INTO processed FROM root WHERE company_id = c AND kind = 'PROCESSED';
  IF inbox.folder_id IS DISTINCT FROM p_body->>'inbox_root' OR processed.folder_id IS DISTINCT FROM p_body->>'processed_root'
     OR inbox.version <> (p_body->>'inbox_root_version')::int THEN
    RAISE EXCEPTION 'E-ROOT-NOT-CURRENT'; END IF;
  INSERT INTO receipt(company_id, drive_file_id, head_revision, sha256, inbox_root_version, verifier_kind)
  VALUES (c, p_body->>'file_id', p_body->>'head_revision', p_body->>'sha256', inbox.version, 'APPS_SCRIPT')
  ON CONFLICT (company_id, drive_file_id, head_revision) DO NOTHING RETURNING id INTO rid;
  IF rid IS NULL THEN
    SELECT id INTO rid FROM receipt WHERE company_id = c AND drive_file_id = p_body->>'file_id'
                                      AND head_revision = p_body->>'head_revision';
    RETURN jsonb_build_object('receipt_id', rid, 'outcome', 'ALREADY_REGISTERED');
  END IF;
  RETURN jsonb_build_object('receipt_id', rid, 'outcome', 'REGISTERED');
END $$;

-- ------------------------------------------------------------------ V-07 task handoff
CREATE TABLE task (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), company_id uuid NOT NULL,
                   state text NOT NULL DEFAULT 'READY', version int NOT NULL DEFAULT 1,
                   host_label text, timeout interval NOT NULL DEFAULT '30 minutes',
                   touched_at timestamptz NOT NULL DEFAULT now(), checkpoint jsonb);
CREATE FUNCTION task_write(p_task uuid, p_expected int, p_host text, p_state text, p_checkpoint jsonb)
RETURNS int LANGUAGE plpgsql AS $$
DECLARE v int;
BEGIN
  UPDATE task SET state = p_state, checkpoint = coalesce(p_checkpoint, checkpoint), host_label = p_host,
                  version = version + 1, touched_at = now()
   WHERE id = p_task AND version = p_expected RETURNING version INTO v;
  IF v IS NULL THEN RAISE EXCEPTION 'E-TASK-STALE'; END IF;
  RETURN v;
END $$;
CREATE VIEW task_effective AS  -- lazy time-out: no scheduler
  SELECT t.*, CASE WHEN state = 'RUNNING' AND now() - touched_at > timeout THEN 'TIMED_OUT' ELSE state END AS effective_state
    FROM task t;

-- ------------------------------------------------------------------ V-08 settings
CREATE TABLE settings_version (id bigserial PRIMARY KEY, company_id uuid NOT NULL, file_sha256 text NOT NULL,
                               content jsonb NOT NULL, status text NOT NULL CHECK (status IN ('PENDING','ACCEPTED','REJECTED','SUPERSEDED')),
                               reason text, created_at timestamptz NOT NULL DEFAULT now(), UNIQUE (company_id, file_sha256));
CREATE UNIQUE INDEX one_accepted ON settings_version(company_id) WHERE status = 'ACCEPTED';
CREATE UNIQUE INDEX one_pending ON settings_version(company_id) WHERE status = 'PENDING';
CREATE FUNCTION settings_import(p_company uuid, p_sha text, p_content jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE cur settings_version; material text[] := ARRAY['fiscal_year','roots','mail_folders','designated_ledger'];
        k text; changed text[] := '{}'; sid bigint;
BEGIN
  IF EXISTS (SELECT 1 FROM settings_version WHERE company_id = p_company AND file_sha256 = p_sha) THEN
    RETURN jsonb_build_object('outcome', 'UNCHANGED'); END IF;
  IF p_content::text ~* '(password|secret|api[_-]?key|token|BEGIN [A-Z ]*PRIVATE KEY|refresh_token)' THEN
    INSERT INTO settings_version(company_id, file_sha256, content, status, reason)
    VALUES (p_company, p_sha, '{}'::jsonb, 'REJECTED', 'E-SETTINGS-CREDENTIAL') RETURNING id INTO sid;
    RETURN jsonb_build_object('outcome', 'REJECTED', 'id', sid); END IF;
  SELECT * INTO cur FROM settings_version WHERE company_id = p_company AND status = 'ACCEPTED';
  FOREACH k IN ARRAY material LOOP
    IF cur.id IS NOT NULL AND (cur.content->k) IS DISTINCT FROM (p_content->k) THEN changed := changed || k; END IF;
  END LOOP;
  UPDATE settings_version SET status = 'SUPERSEDED' WHERE company_id = p_company AND status = 'PENDING';
  IF cur.id IS NULL OR cardinality(changed) = 0 THEN
    UPDATE settings_version SET status = 'SUPERSEDED' WHERE id = cur.id;
    INSERT INTO settings_version(company_id, file_sha256, content, status) VALUES (p_company, p_sha, p_content, 'ACCEPTED') RETURNING id INTO sid;
    RETURN jsonb_build_object('outcome', 'ACCEPTED', 'id', sid);
  END IF;
  INSERT INTO settings_version(company_id, file_sha256, content, status, reason)
  VALUES (p_company, p_sha, p_content, 'PENDING', array_to_string(changed, ',')) RETURNING id INTO sid;
  RETURN jsonb_build_object('outcome', 'PENDING_CONFIRMATION', 'id', sid, 'material', changed);
END $$;
CREATE FUNCTION settings_confirm(p_id bigint) RETURNS void LANGUAGE plpgsql AS $$
DECLARE c uuid;
BEGIN
  SELECT company_id INTO c FROM settings_version WHERE id = p_id AND status = 'PENDING';
  IF c IS NULL THEN RAISE EXCEPTION 'E-SETTINGS-NOT-PENDING'; END IF;
  UPDATE settings_version SET status = 'SUPERSEDED' WHERE company_id = c AND status = 'ACCEPTED';
  UPDATE settings_version SET status = 'ACCEPTED' WHERE id = p_id;
END $$;
CREATE VIEW settings_effective AS SELECT company_id, id, file_sha256, content FROM settings_version WHERE status = 'ACCEPTED';

-- ------------------------------------------------------------------ V-09 fiscal periods and intake window
CREATE TABLE fiscal_period (company_id uuid REFERENCES company, label text NOT NULL,
                            start_date date NOT NULL, end_date date NOT NULL,
                            kind text NOT NULL CHECK (kind IN ('REGULAR','SHORT','SPECIAL')),
                            CHECK (end_date >= start_date),
                            CHECK (end_date = (date_trunc('month', end_date) + interval '1 month - 1 day')::date OR kind = 'SPECIAL'),
                            CHECK (kind <> 'REGULAR' OR end_date <= (start_date + interval '1 year - 1 day')::date),
                            EXCLUDE USING gist (company_id WITH =, daterange(start_date, end_date, '[]') WITH &&),
                            PRIMARY KEY (company_id, label));
CREATE TABLE intake_run (id bigserial PRIMARY KEY, company_id uuid NOT NULL, period_label text NOT NULL,
                         retrieve_from date NOT NULL, retrieve_to date NOT NULL,
                         FOREIGN KEY (company_id, period_label) REFERENCES fiscal_period(company_id, label));
CREATE TABLE fact (id bigserial PRIMARY KEY, company_id uuid NOT NULL, source_sha256 text NOT NULL, line_no int NOT NULL,
                   txn_date date NOT NULL, amount numeric(14,2) NOT NULL, period_label text NOT NULL,
                   UNIQUE (company_id, source_sha256, line_no));
-- Attribution by transaction date, independent of the retrieval window; a fact outside every period is refused.
CREATE FUNCTION fact_record(p_company uuid, p_sha text, p_line int, p_date date, p_amount numeric) RETURNS jsonb
LANGUAGE plpgsql AS $$
DECLARE lbl text; fid bigint;
BEGIN
  SELECT label INTO lbl FROM fiscal_period WHERE company_id = p_company AND p_date BETWEEN start_date AND end_date;
  IF lbl IS NULL THEN RAISE EXCEPTION 'E-PERIOD-NONE'; END IF;
  INSERT INTO fact(company_id, source_sha256, line_no, txn_date, amount, period_label)
  VALUES (p_company, p_sha, p_line, p_date, p_amount, lbl) ON CONFLICT DO NOTHING RETURNING id INTO fid;
  RETURN jsonb_build_object('period', lbl, 'outcome', CASE WHEN fid IS NULL THEN 'DUPLICATE_IGNORED' ELSE 'RECORDED' END);
END $$;
-- A posting proposal may draw only on facts of its own period.
CREATE FUNCTION proposal_check(p_company uuid, p_period text, p_fact_ids bigint[]) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM fact WHERE id = ANY(p_fact_ids) AND (company_id <> p_company OR period_label <> p_period)) THEN
    RAISE EXCEPTION 'E-CROSS-PERIOD'; END IF;
END $$;
