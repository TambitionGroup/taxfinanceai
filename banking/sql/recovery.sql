-- WP-09b (TFAI-DEC-R1B-002; FU-7, FU-8; TFAI-BDR-S3-001 §11 steps 12 to 17, §12; OPS-003, OPS-009, NFR-006, NFR-015): what a
-- restored database says about itself after the restore of WP-09a. Every function only reads and is for the Operator alone
-- (tfai_migrator, manage.py tfai_recovery_run); it reads every company, a quarantined one too. No answer holds a name, a description or an
-- amount: records are named by their ids and compared by hashes. Only tfai_bk.drill_record writes: the mark RESTORE_VERIFIED of a set.
--
-- The sign-in after a restore: the restore revokes every connection, and a revoked connection kept its Google identity for good, so
-- the user of a restored installation could never be bound again (E-SIGNIN-REVOKED, E-IDENTITY-TAKEN). Now the Operator binds the
-- same identity to the same account again: a new connection with a new id, so a token of the old one stays without effect.
ALTER TABLE public.tfai_connection DROP CONSTRAINT tfai_connection_provider_subject_sha256_key;
CREATE UNIQUE INDEX tfai_connection_subject ON public.tfai_connection (provider, subject_sha256) WHERE revoked_at IS NULL;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DO $do$
DECLARE
  x text[];
  v_def text;
BEGIN
  FOREACH x SLICE 1 IN ARRAY ARRAY[
    ['public.tfai_api_signin(text, text, text)',
$a$WHERE provider = 'GOOGLE' AND subject_sha256 = p_subject_sha256;$a$,
$a$WHERE provider = 'GOOGLE' AND subject_sha256 = p_subject_sha256
   ORDER BY revoked_at DESC NULLS FIRST LIMIT 1;  -- WP-09b: bound again after a restore$a$],
    ['public.tfai_op_identity_bind(jsonb)',
$a$WHERE provider = 'GOOGLE' AND subject_sha256 = v_sub) THEN$a$,
$a$WHERE provider = 'GOOGLE' AND subject_sha256 = v_sub
              AND (revoked_at IS NULL OR user_id <> v_uid)) THEN  -- WP-09b: the same account may be bound again$a$],
    ['public.tfai_op_identity_bind(jsonb)',
$a$WHERE user_id = v_uid AND provider = 'GOOGLE') THEN$a$,
$a$WHERE user_id = v_uid AND provider = 'GOOGLE' AND (revoked_at IS NULL OR subject_sha256 <> v_sub)) THEN$a$]
  ] LOOP
    v_def := pg_get_functiondef(x[1]::regprocedure);
    IF (length(v_def) - length(replace(v_def, x[2], ''))) / length(x[2]) <> 1 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: %', x[1]; END IF;
    EXECUTE replace(v_def, x[2], x[3]);
  END LOOP;
END
$do$;

-- Step 12: what the installation still needs before the user and the agent can work with it. sin_keys: the marks of the keys that
-- encrypted stored numbers; the Worker of the restored installation needs exactly that key (SIN_KEY).
CREATE FUNCTION public.tfai_op_recovery_config() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object(
    'instance', (SELECT jsonb_build_object('mode', i.mode, 'backup_id', i.backup_id, 'deploy_epoch', i.deploy_epoch, 'schema_head', i.schema_head, 'restored_at', i.restored_at)
                   FROM public.tfai_instance i WHERE i.id = 1),
    'channel_key', EXISTS (SELECT 1 FROM public.tfai_channel_key),
    'identities', (SELECT count(*) FROM public.tfai_connection c WHERE c.provider = 'GOOGLE' AND c.revoked_at IS NULL),
    'agents', (SELECT count(*) FROM public.tfai_agent a WHERE a.status = 'ACTIVE' AND EXISTS (SELECT 1 FROM public.tfai_agent_secret s WHERE s.agent_id = a.id)),
    'companies', (SELECT coalesce(jsonb_agg(jsonb_build_object('company_id', c.id,
                           'agent', EXISTS (SELECT 1 FROM public.tfai_agent_binding b JOIN public.tfai_agent a ON a.id = b.agent_id WHERE b.company_id = c.id AND b.status = 'ACTIVE' AND a.status = 'ACTIVE'),
                           'folders', (SELECT coalesce(jsonb_agg(r.role ORDER BY r.role), '[]') FROM public.tfai_drive_root r WHERE r.company_id = c.id AND r.valid_to IS NULL)) ORDER BY c.id), '[]')
                    FROM public.tfai_company c),
    'sin_keys', (SELECT coalesce(jsonb_agg(DISTINCT e.sin_key), '[]') FROM public.tfai_employee e WHERE e.sin_key IS NOT NULL))
$fn$;

-- Step 13: the last restore sweep of every company (tfai_source_sweep --restore reads the originals in Google Drive).
CREATE FUNCTION public.tfai_op_recovery_references() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('company_id', q.company_id,
           'sources', (SELECT count(*) FROM public.tfai_source_record s WHERE s.company_id = q.company_id AND s.integrity_state = 'VERIFIED'),
           'complete', coalesce(w.complete, false), 'finished_at', w.finished_at, 'counts', w.counts,
           'problems', (SELECT coalesce(jsonb_agg(jsonb_build_object('source_id', o.source_id, 'result', o.result) ORDER BY o.source_id), '[]')
                          FROM public.tfai_custody_observation o WHERE o.sweep_run_id = w.id AND o.result <> 'AVAILABLE')) ORDER BY q.company_id), '[]')
    FROM public.tfai_company_quarantine q JOIN public.tfai_instance i ON i.id = 1 AND i.backup_id = q.backup_id
    LEFT JOIN LATERAL (SELECT * FROM public.tfai_sweep_run r WHERE r.company_id = q.company_id AND r.mode = 'RESTORE' AND r.backup_id = q.backup_id AND r.finished_at IS NOT NULL
                        ORDER BY r.finished_at DESC, r.id LIMIT 1) w ON true
$fn$;

-- Step 14: every statement, approval and report computed again from the restored rows. state holds, for each record whose result can
-- also be out of date for an ordinary reason, what the calculation says now: it is compared with the same answer from before the loss.
CREATE FUNCTION public.tfai_op_recovery_compute(p_company uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH st AS (
    SELECT s.id, s.balance_state = CASE WHEN s.opening_minor + x.moved = s.closing_minor THEN 'BALANCED' ELSE 'BALANCE_FAILED' END AND s.computed_closing_minor = s.opening_minor + x.moved AS same
      FROM public.tfai_statement s CROSS JOIN LATERAL (
        SELECT coalesce(sum(CASE l.effect WHEN 'INCREASE' THEN l.amount_minor ELSE -l.amount_minor END), 0) AS moved FROM public.tfai_txn_line l
         WHERE l.company_id = s.company_id AND l.statement_id = s.id) x
     WHERE s.company_id = p_company),
  ap AS (  -- an approval is bound to one version of its proposal, by number and by the hash of the content
    SELECT c.id, c.content_sha256 = encode(sha256(convert_to(v.content::text, 'UTF8')), 'hex') AND c.content_sha256 = v.content_sha256 AND c.profile_material_hash = v.profile_material_hash AS same
      FROM public.tfai_confirmation c JOIN public.tfai_proposal_version v ON v.company_id = c.company_id AND v.proposal_id = c.proposal_id AND v.version_no = c.version_no
     WHERE c.company_id = p_company),
  rp AS (
    SELECT o.id, o.spec_sha256 = encode(sha256(convert_to(o.spec::text, 'UTF8')), 'hex') AS same FROM public.tfai_output o WHERE o.company_id = p_company
    UNION ALL SELECT g.id, g.result_sha256 = encode(sha256(convert_to(g.result::text, 'UTF8')), 'hex') FROM public.tfai_gst_return g WHERE g.company_id = p_company
    UNION ALL SELECT r.id, r.result_sha256 = encode(sha256(convert_to(r.result::text, 'UTF8')), 'hex') FROM public.tfai_invoice_run r WHERE r.company_id = p_company),
  rc AS (  -- the last reconciliation of each account and month
    SELECT DISTINCT ON (r.account_id, r.month) r.id, r.input_sha256 = public.tfai_recon_input_sha(r.input) AS same, public.tfai_recon_run_current(p_company, r.id) AS now
      FROM public.tfai_recon_run r WHERE r.company_id = p_company ORDER BY r.account_id, r.month, r.run_no DESC)
  SELECT jsonb_build_object('company_id', p_company,
    'statements', (SELECT jsonb_build_object('checked', count(*), 'different', coalesce(jsonb_agg(id ORDER BY id) FILTER (WHERE same IS NOT TRUE), '[]')) FROM st),
    'approvals', (SELECT jsonb_build_object('checked', count(*), 'different', coalesce(jsonb_agg(id ORDER BY id) FILTER (WHERE same IS NOT TRUE), '[]')) FROM ap),
    'reports', (SELECT jsonb_build_object('checked', count(*), 'different', coalesce(jsonb_agg(id ORDER BY id) FILTER (WHERE same IS NOT TRUE), '[]')) FROM rp),
    'reconciliations', (SELECT jsonb_build_object('checked', count(*), 'different', coalesce(jsonb_agg(id ORDER BY id) FILTER (WHERE same IS NOT TRUE), '[]')) FROM rc),
    'state', jsonb_build_object(
      'statements', (SELECT coalesce(jsonb_object_agg(st.id, public.tfai_statement_verify_do(p_company, st.id, false)), '{}') FROM st),
      'reconciliations', (SELECT coalesce(jsonb_object_agg(rc.id, rc.now), '{}') FROM rc)))
$fn$;

-- Step 14 (NFR-006): the lineage of transactions, one query: the source file and its hash, the statement, the transaction, the
-- business event, the proposal versions and the approvals. p_ids: exactly these transactions (the ones recorded before the loss);
-- without it the sample: transactions with an approval first, then by the hash of their id, so that every run picks the same ones.
CREATE FUNCTION public.tfai_op_recovery_lineage(p_company uuid, p_n integer, p_ids uuid[] DEFAULT NULL) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH pick AS (
    SELECT l.*, EXISTS (SELECT 1 FROM public.tfai_proposal p JOIN public.tfai_confirmation c ON c.company_id = p.company_id AND c.proposal_id = p.id
                         WHERE p.company_id = l.company_id AND p.economic_event_id = l.economic_event_id) AS approved
      FROM public.tfai_txn_line l WHERE l.company_id = p_company AND (p_ids IS NULL OR l.id = ANY (p_ids))
     ORDER BY approved DESC, l.economic_event_id IS NULL, md5(l.id::text) LIMIT CASE WHEN p_ids IS NULL THEN greatest(p_n, 0) END)
  SELECT coalesce(jsonb_agg(jsonb_build_object(
           'transaction_id', l.id, 'approved', l.approved,
           'transaction_sha256', encode(sha256(convert_to(jsonb_build_array(l.account_id, l.line_no, l.posted_on, l.effect, l.amount_minor, l.currency, l.description, l.external_ref)::text, 'UTF8')), 'hex'),
           'source', jsonb_build_object('source_id', s.id, 'sha256', s.blob_sha256, 'integrity', s.integrity_state),
           'statement', jsonb_build_object('statement_id', st.id, 'source_id', st.source_id,
                          'sha256', encode(sha256(convert_to(jsonb_build_array(st.account_id, st.period_start, st.period_end, st.opening_minor, st.closing_minor, st.currency, st.balance_state)::text, 'UTF8')), 'hex')),
           'event_id', l.economic_event_id,
           'proposals', (SELECT coalesce(jsonb_agg(jsonb_build_object('proposal_id', p.id, 'version_no', v.version_no, 'content_sha256', v.content_sha256,
                                   'approvals', (SELECT coalesce(jsonb_agg(jsonb_build_object('approval_id', c.id, 'decision', c.decision, 'content_sha256', c.content_sha256, 'by', c.actor_id, 'at', to_char(c.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')) ORDER BY c.created_at, c.id), '[]')
                                                   FROM public.tfai_confirmation c WHERE c.company_id = v.company_id AND c.proposal_id = v.proposal_id AND c.version_no = v.version_no)) ORDER BY p.id, v.version_no), '[]')
                           FROM public.tfai_proposal p JOIN public.tfai_proposal_version v ON v.company_id = p.company_id AND v.proposal_id = p.id
                          WHERE p.company_id = l.company_id AND p.economic_event_id = l.economic_event_id)) ORDER BY l.id), '[]')
    FROM pick l JOIN public.tfai_source_record s ON s.company_id = l.company_id AND s.id = l.source_id
    JOIN public.tfai_statement st ON st.company_id = l.company_id AND st.id = l.statement_id
$fn$;

-- Step 15: what happened outside the system and is not known here. A PENDING step counts too: it may have been done after the snapshot.
CREATE FUNCTION public.tfai_op_recovery_open(p_company uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('company_id', p_company,
    'ledger', (SELECT coalesce(jsonb_agg(jsonb_build_object('kind', o.kind, 'proposal_id', o.proposal_id, 'version_no', o.version_no) ORDER BY o.kind, o.proposal_id), '[]')
                 FROM public.tfai_restore_obligation o JOIN public.tfai_instance i ON i.id = 1 AND i.backup_id = o.backup_id WHERE o.company_id = p_company),
    'operations', (SELECT coalesce(jsonb_agg(jsonb_build_object('task_id', o.task_id, 'key', o.key, 'state', o.state) ORDER BY o.task_id, o.key), '[]')
                     FROM public.tfai_work_operation o WHERE o.company_id = p_company AND o.state IN ('PENDING', 'UNKNOWN')),
    'tasks', (SELECT coalesce(jsonb_agg(jsonb_build_object('task_id', t.id, 'task_no', t.task_no, 'state', t.state) ORDER BY t.task_no), '[]')
                FROM public.tfai_work_task t WHERE t.company_id = p_company AND t.state IN ('OPEN', 'RUNNING', 'WAITING_OPERATOR')),
    'outputs', (SELECT coalesce(jsonb_agg(o.id ORDER BY o.id), '[]') FROM public.tfai_output o WHERE o.company_id = p_company AND o.state = 'REQUESTED'),
    'intakes', (SELECT coalesce(jsonb_agg(r.id ORDER BY r.seq), '[]') FROM public.tfai_intake_request r WHERE r.company_id = p_company AND r.closed_at IS NULL))
$fn$;

-- Step 16: the intake as a dry run. For the hash of each file: the source it is, or NEW. Two unrelated sources with the same bytes
-- are a duplicate, whether a file names them or not. p: {files: [{name, sha256}]}; the answer names a file by its place in the list.
CREATE FUNCTION public.tfai_op_recovery_intake(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF jsonb_typeof(p -> 'files') IS DISTINCT FROM 'array'
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(p -> 'files') f WHERE coalesce(f ->> 'sha256', '') !~ '^[0-9a-f]{64}$') THEN
    RAISE EXCEPTION 'E-RECOVER-INTAKE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN jsonb_build_object('company_id', p_company,
    'files', (SELECT coalesce(jsonb_agg(jsonb_build_object('no', f.no, 'outcome', CASE WHEN s.id IS NULL THEN 'NEW' ELSE 'ALREADY_REGISTERED' END, 'source_id', s.id) ORDER BY f.no), '[]')
                FROM jsonb_array_elements(p -> 'files') WITH ORDINALITY f(x, no)
                LEFT JOIN LATERAL (SELECT r.id FROM public.tfai_source_record r WHERE r.company_id = p_company AND r.integrity_state = 'VERIFIED' AND r.blob_sha256 = f.x ->> 'sha256'
                                    ORDER BY r.uploaded_at, r.id LIMIT 1) s ON true),
    'duplicates', (SELECT coalesce(jsonb_agg(d.ids), '[]') FROM (SELECT jsonb_agg(r.id ORDER BY r.uploaded_at, r.id) AS ids FROM public.tfai_source_record r
                     WHERE r.company_id = p_company AND r.integrity_state = 'VERIFIED' AND r.identity_state <> 'EXACT_DUPLICATE' GROUP BY r.blob_sha256 HAVING count(*) > 1) d));
END
$fn$;

-- Step 17: every company with its state after the restore.
CREATE FUNCTION public.tfai_op_recovery_companies() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('company_id', c.id, 'state', coalesce(q.state, 'NONE'), 'released_at', q.released_at) ORDER BY c.id), '[]')
    FROM public.tfai_company c CROSS JOIN public.tfai_instance i
    LEFT JOIN public.tfai_company_quarantine q ON q.company_id = c.id AND q.backup_id = i.backup_id WHERE i.id = 1
$fn$;

REVOKE ALL ON FUNCTION public.tfai_op_recovery_config(), public.tfai_op_recovery_references(), public.tfai_op_recovery_compute(uuid), public.tfai_op_recovery_lineage(uuid, integer, uuid[]),
  public.tfai_op_recovery_open(uuid), public.tfai_op_recovery_intake(uuid, jsonb), public.tfai_op_recovery_companies() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_op_recovery_config(), public.tfai_op_recovery_references(), public.tfai_op_recovery_compute(uuid), public.tfai_op_recovery_lineage(uuid, integer, uuid[]),
  public.tfai_op_recovery_open(uuid), public.tfai_op_recovery_intake(uuid, jsonb), public.tfai_op_recovery_companies() TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- §12: a drill of which steps 1 to 17 all passed marks its set RESTORE_VERIFIED in the installation that made it (the retention rule
-- keeps the newest such set). An older mark stays.
CREATE FUNCTION tfai_bk.drill_record(p_record jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE s tfai_bk.backup_set;
BEGIN
  IF p_record ->> 'format' IS DISTINCT FROM 'TFAI-RECOVERY-DRILL-1' OR p_record ->> 'result' IS DISTINCT FROM 'PASSED'
     OR EXISTS (SELECT 1 FROM generate_series(1, 17) n WHERE p_record -> 'steps' -> (n::text) ->> 'state' IS DISTINCT FROM 'PASSED') THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-RECOVER-DRILL');
  END IF;
  SELECT * INTO s FROM tfai_bk.backup_set b WHERE b.set_id::text = p_record ->> 'set_id' FOR UPDATE;
  IF s.set_id IS NULL OR s.state NOT IN ('COMPLETE', 'RELEASED') OR s.manifest_sha256 IS DISTINCT FROM p_record ->> 'manifest_sha256' THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-RECOVER-SET');
  END IF;
  UPDATE tfai_bk.backup_set SET restore_verified_at = coalesce(restore_verified_at, public.tfai_clock()) WHERE set_id = s.set_id RETURNING * INTO s;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, NULL, 'OPERATOR', 'BACKUP_RESTORE_VERIFIED', 'backup_set:' || s.set_id, jsonb_build_object('manifest_sha256', s.manifest_sha256, 'measured', p_record -> 'measured'));
  RETURN jsonb_build_object('ok', true, 'set_id', s.set_id, 'restore_verified_at', s.restore_verified_at);
END
$f$;
REVOKE ALL ON FUNCTION tfai_bk.drill_record(jsonb) FROM PUBLIC;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 59;
UPDATE public.tfai_instance SET schema_head = 59;
