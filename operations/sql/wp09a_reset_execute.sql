-- WP-09a part 2, increment D2 (FSD 1.0 FU-33 (b) step 6 and (c); OPS-015, OPS-016, NFR-013; TFAI-BDR-S3-001 §11).
-- The execution of a confirmed reset, archive or deletion request, written after the gate G part 2 evidence of steps 1
-- to 5 (RB-DV-001 implementation order: evidence/r1a/wp09a, records of commit 223926b).
--   * reset: in one transaction, after the stale check, the company's records that the verified snapshot holds are
--     cleared; the company row and the user's access (membership) stay, and the company is usable as a new, empty one.
--     The audit events written after the snapshot (the request's own trail) and the reset log stay;
--   * deletion: the records are cleared as by a reset, the access too, and the company row stays as a tombstone in the
--     state DELETED: no member, never listed, never reachable. The installation's own records of the company (Operator
--     operations, drills, rollback items: no row level security) and the reset log refer to it;
--   * archive: nothing is cleared; the company becomes read-only (every product writer is refused with
--     E-COMPANY-ARCHIVED) and is listed only on request (company_list include_archived). Only a deletion request may
--     follow an archive.
-- The executor tfai_bk.reset_execute (owner tfai_bk_owner, BYPASSRLS) is the one product function that clears rows of a
-- business table (allow-listed in tests/test_wp01_no_self_delete.py). It is reached only from the second confirmation
-- (tfai_reset_confirm_do), after the request is verified, the name, set and preview are bound, and the company's counts
-- and hashes equal the snapshot. The append-only guards of the company tables stay in force for every other
-- transaction: their row triggers on DELETE skip only the company of a verified request that this transaction is
-- executing (tfai_reset_clearing).
-- Executed by tfai_migrator: tables owned by tfai_migrator; product functions owned by tfai_svc; tfai_bk definers owned
-- by tfai_bk_owner.

-- ---------------------------------------------------------------------------- company states
-- DELETED: the tombstone of a deleted company. archived_at: the time an archive request was executed (kept on a later
-- deletion, as history).
ALTER TABLE public.tfai_company DROP CONSTRAINT tfai_company_state;
ALTER TABLE public.tfai_company ADD CONSTRAINT tfai_company_state
  CHECK (workspace_state IN ('OWNER_PENDING', 'ACTIVE', 'DELETED'));
ALTER TABLE public.tfai_company ADD COLUMN archived_at timestamptz;
ALTER TABLE public.tfai_company ADD CONSTRAINT tfai_company_archived_state
  CHECK (archived_at IS NULL OR workspace_state IN ('ACTIVE', 'DELETED'));

-- The transaction that executes a request (pg_current_xact_id): the guards of the company's tables let this
-- transaction, and no other, clear the company's rows while the request is still VERIFIED. The same transaction ends the
-- request CONFIRMED, or it rolls back with everything it did.
ALTER TABLE public.tfai_reset_request ADD COLUMN executed_xid xid8;
ALTER TABLE public.tfai_reset_request ADD CONSTRAINT tfai_reset_request_executed
  CHECK (executed_xid IS NULL OR (state IN ('VERIFIED', 'CONFIRMED') AND action IN ('RESET', 'DELETE')));

-- ---------------------------------------------------------------------------- product functions (tfai_svc)
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- The guards' exception: true only inside the transaction that executes a verified reset or deletion request of
-- p_company (tfai_bk.reset_execute).
CREATE FUNCTION public.tfai_reset_clearing(p_company uuid) RETURNS boolean
LANGUAGE sql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT p_company IS NOT NULL AND pg_current_xact_id_if_assigned() IS NOT NULL
     AND EXISTS (SELECT 1 FROM public.tfai_reset_request q
                  WHERE q.subject_company = p_company AND q.state = 'VERIFIED'
                    AND q.executed_xid = pg_current_xact_id_if_assigned())
$fn$;

-- What a request does to the rows of one company table (FU-33 (b) step 4 preview and step 6 execution): one rule for
-- both, so the preview names exactly what the execution clears.
CREATE FUNCTION public.tfai_reset_effect(p_action text, p_table text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE
    WHEN p_action = 'ARCHIVE' THEN 'KEPT'
    WHEN p_table = 'tfai_company' THEN CASE WHEN p_action = 'DELETE' THEN 'TOMBSTONE' ELSE 'KEPT' END
    WHEN p_table = 'tfai_membership' AND p_action = 'RESET' THEN 'KEPT'
    ELSE 'CLEARED' END
$fn$;

-- The call contract's refusal for a writer of the company of the call (tfai_ctx_company_id), checked after the company
-- lock: no company any more (E-NOT-FOUND: the access ended while the call waited, as when a deletion committed), an open
-- request (E-COMPANY-FROZEN), an archive (E-COMPANY-ARCHIVED), else none.
CREATE FUNCTION public.tfai_company_write_block(p_company uuid) RETURNS text
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF p_company IS NULL THEN
    RETURN 'E-NOT-FOUND';
  END IF;
  IF public.tfai_company_frozen(p_company) THEN
    RETURN 'E-COMPANY-FROZEN';
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_company WHERE id = p_company AND archived_at IS NOT NULL) THEN
    RETURN 'E-COMPANY-ARCHIVED';
  END IF;
  RETURN NULL;
END
$fn$;

-- Step 7: as in increment D1, and the confirmed step records what was cleared (table counts and total) and the action
CREATE OR REPLACE FUNCTION public.tfai_reset_log_step() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_step text;
BEGIN
  IF TG_OP = 'INSERT' OR NEW.state IS DISTINCT FROM OLD.state THEN
    v_step := NEW.state;
  ELSIF NEW.preview_at IS DISTINCT FROM OLD.preview_at THEN
    v_step := 'PREVIEWED';
  ELSE
    RETURN NULL;
  END IF;
  INSERT INTO public.tfai_reset_log (request_id, subject_company, legal_name, action, scope, user_id, step, set_id,
                                     drive_location, manifest_sha256, verification_sha256, detail)
  VALUES (NEW.request_id, NEW.subject_company, NEW.legal_name, NEW.action, NEW.scope, NEW.user_id, v_step, NEW.set_id,
          CASE WHEN NEW.set_id IS NOT NULL THEN 'TFAI-Backups/' || NEW.set_id || '/' END,
          NEW.verification ->> 'manifest_sha256', NEW.verification_sha256,
          jsonb_strip_nulls(jsonb_build_object(
            'code', CASE WHEN v_step IN ('CANCELLED', 'ABORTED_BACKUP_UNVERIFIED', 'ABORTED_STALE') THEN NEW.detail ->> 'code' END,
            'reason', CASE WHEN v_step IN ('CANCELLED', 'ABORTED_BACKUP_UNVERIFIED', 'ABORTED_STALE') THEN NEW.detail ->> 'reason' END,
            'tables', CASE WHEN v_step IN ('ABORTED_BACKUP_UNVERIFIED', 'ABORTED_STALE') THEN NEW.detail -> 'tables' END,
            'snapshot_sha256', NEW.snapshot_sha256, 'audit_max_id', NEW.audit_max_id,
            'preview_sha256', CASE WHEN v_step IN ('PREVIEWED', 'CONFIRMED') THEN NEW.preview_sha256 END,
            'counts', CASE WHEN v_step IN ('PREVIEWED', 'CONFIRMED') THEN NEW.preview -> 'classes' END,
            'cleared', CASE WHEN v_step = 'CONFIRMED' THEN NEW.detail -> 'cleared' END,
            'cleared_rows', CASE WHEN v_step = 'CONFIRMED' THEN NEW.detail -> 'cleared_rows' END,
            'cleared_total', CASE WHEN v_step = 'CONFIRMED' THEN NEW.detail -> 'cleared_total' END,
            'company_state', CASE WHEN v_step = 'CONFIRMED' THEN NEW.detail -> 'company_state' END,
            'archived', CASE WHEN v_step = 'CONFIRMED' THEN NEW.detail -> 'archived' END)));
  RETURN NULL;
END
$fn$;

-- The status view also says whether the company is archived
CREATE OR REPLACE FUNCTION public.tfai_reset_status_json() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object(
    'company_id', public.tfai_ctx_company_id(),
    'frozen', EXISTS (SELECT 1 FROM public.tfai_reset_request r WHERE r.subject_company = public.tfai_ctx_company_id()
                         AND r.state IN ('REQUESTED', 'BACKED_UP', 'VERIFIED')),
    'archived', EXISTS (SELECT 1 FROM public.tfai_company c WHERE c.id = public.tfai_ctx_company_id()
                           AND c.archived_at IS NOT NULL),
    'requests', (SELECT coalesce(jsonb_agg(public.tfai_reset_json(q.request_id) ORDER BY q.requested_at DESC, q.request_id), '[]')
                   FROM (SELECT r.request_id, r.requested_at FROM public.tfai_reset_request r
                          WHERE r.subject_company = public.tfai_ctx_company_id()
                          ORDER BY r.requested_at DESC, r.request_id LIMIT 20) q))
$fn$;

-- Step 1 as in increment D1; an archived company takes only a deletion request (FU-33 (c))
CREATE OR REPLACE FUNCTION public.tfai_reset_open(p_action text, p_scope text) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  v_id uuid;
BEGIN
  IF v_cid IS NULL THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  -- the backup of step 2 needs a registered public key and an active backup agent (FU-7)
  IF NOT tfai_bk.reset_ready() THEN
    RAISE EXCEPTION 'E-RESET-NO-BACKUP' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM public.tfai_lock_company_for_membership();
  PERFORM public.tfai_reset_expire(v_cid);
  IF EXISTS (SELECT 1 FROM public.tfai_reset_request
              WHERE subject_company = v_cid AND state IN ('REQUESTED', 'BACKED_UP', 'VERIFIED')) THEN
    RAISE EXCEPTION 'E-RESET-OPEN' USING ERRCODE = 'TFA01';
  END IF;
  IF p_action <> 'DELETE' AND EXISTS (SELECT 1 FROM public.tfai_company WHERE id = v_cid AND archived_at IS NOT NULL) THEN
    RAISE EXCEPTION 'E-COMPANY-ARCHIVED' USING ERRCODE = 'TFA01';
  END IF;
  INSERT INTO public.tfai_reset_request (subject_company, legal_name, action, scope, user_id, instance_epoch, state,
                                         requested_at)
  SELECT v_cid, c.legal_name, p_action, p_scope, public.tfai_ctx_user_id(), i.instance_epoch, 'REQUESTED',
         public.tfai_clock()
    FROM public.tfai_company c CROSS JOIN public.tfai_instance i WHERE c.id = v_cid AND i.id = 1
  RETURNING request_id INTO v_id;
  PERFORM public.tfai_audit('RESET_REQUESTED', 'reset_request:' || v_id,
                            jsonb_build_object('action', p_action, 'scope', p_scope));
  RETURN jsonb_build_object('request', public.tfai_reset_json(v_id));
END
$fn$;

-- Step 4 as in increment D1, with the effect of the request on each table (tfai_reset_effect) and the rows it clears
-- per record class ("clears") and in total. The company's audit events after the snapshot are not in it and stay.
CREATE OR REPLACE FUNCTION public.tfai_reset_preview_make(p_request uuid) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_reset_request;
  v_now timestamptz := public.tfai_clock();
  v jsonb;
BEGIN
  PERFORM public.tfai_reset_expire(public.tfai_ctx_company_id());
  SELECT * INTO r FROM public.tfai_reset_request
   WHERE request_id = p_request AND subject_company = public.tfai_ctx_company_id() FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  IF r.state NOT IN ('REQUESTED', 'BACKED_UP', 'VERIFIED') THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-RESET-CLOSED', 'request', public.tfai_reset_json(r.request_id));
  END IF;
  IF r.state <> 'VERIFIED' THEN
    RAISE EXCEPTION 'E-RESET-NOT-VERIFIED' USING ERRCODE = 'TFA01';
  END IF;
  SELECT jsonb_build_object(
           'request_id', r.request_id, 'company_id', r.subject_company, 'legal_name', r.legal_name, 'action', r.action,
           'scope', r.scope, 'set_id', r.set_id, 'drive_location', 'TFAI-Backups/' || r.set_id || '/',
           'snapshot_sha256', r.snapshot_sha256, 'verification_sha256', r.verification_sha256,
           'clears_records', r.action IN ('RESET', 'DELETE'), 'removes_company', r.action = 'DELETE',
           'read_only_after', r.action = 'ARCHIVE', 'drive_originals', 'KEPT', 'reset_log', 'KEPT',
           'audit_after_snapshot', 'KEPT',
           'tables', coalesce(jsonb_agg(jsonb_build_object('table', t.k, 'class', t.v ->> 'class',
                                                           'rows', (t.v ->> 'rows')::bigint,
                                                           'effect', public.tfai_reset_effect(r.action, t.k))
                                        ORDER BY t.k COLLATE "C"), '[]'),
           'classes', (SELECT coalesce(jsonb_object_agg(c.class, c.n), '{}') FROM (
                         SELECT x.v ->> 'class' AS class, sum((x.v ->> 'rows')::bigint) AS n
                           FROM jsonb_each(r.snapshot -> 'tables') x(k, v) GROUP BY 1) c),
           'total_rows', coalesce(sum((t.v ->> 'rows')::bigint), 0),
           'clears', (SELECT coalesce(jsonb_object_agg(c.class, c.n), '{}') FROM (
                        SELECT x.v ->> 'class' AS class, sum((x.v ->> 'rows')::bigint) AS n
                          FROM jsonb_each(r.snapshot -> 'tables') x(k, v)
                         WHERE public.tfai_reset_effect(r.action, x.k) = 'CLEARED' AND (x.v ->> 'rows')::bigint > 0
                         GROUP BY 1) c),
           'clears_total', coalesce(sum((t.v ->> 'rows')::bigint)
                                      FILTER (WHERE public.tfai_reset_effect(r.action, t.k) = 'CLEARED'), 0),
           'prepared_at', v_now)
    INTO v FROM jsonb_each(r.snapshot -> 'tables') t(k, v);
  UPDATE public.tfai_reset_request
     SET preview = v, preview_sha256 = encode(sha256(convert_to(v::text, 'UTF8')), 'hex'), preview_at = v_now
   WHERE request_id = p_request;
  PERFORM public.tfai_audit('RESET_PREVIEWED', 'reset_request:' || p_request,
                            jsonb_build_object('preview_sha256', encode(sha256(convert_to(v::text, 'UTF8')), 'hex')));
  RETURN jsonb_build_object('preview', v, 'preview_sha256', encode(sha256(convert_to(v::text, 'UTF8')), 'hex'),
                            'confirm_by', v_now + interval '15 minutes');
END
$fn$;

-- Steps 5 and 6 under the company lock: the bindings of increment D1, the stale check, then the execution
-- (tfai_bk.reset_execute) in this same transaction, which ends the request CONFIRMED. A difference from the snapshot
-- ends it ABORTED_STALE before anything is cleared (committed: the answer is a result, not a refusal). After a deletion
-- the company has no member any more, so this function's audit event names the company explicitly.
CREATE OR REPLACE FUNCTION public.tfai_reset_confirm_do(p jsonb) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_reset_request;
  v_now timestamptz := public.tfai_clock();
  v_bad jsonb;
  v_res jsonb;
  v_uid bigint := public.tfai_ctx_user_id();
  v_id uuid := public.tfai_reset_id(p -> 'request_id');
BEGIN
  PERFORM public.tfai_lock_company_for_membership();
  PERFORM public.tfai_reset_expire(public.tfai_ctx_company_id());
  SELECT * INTO r FROM public.tfai_reset_request
   WHERE request_id = v_id AND subject_company = public.tfai_ctx_company_id() FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  IF r.state NOT IN ('REQUESTED', 'BACKED_UP', 'VERIFIED') THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-RESET-CLOSED', 'request', public.tfai_reset_json(r.request_id));
  END IF;
  IF r.state <> 'VERIFIED' THEN
    RAISE EXCEPTION 'E-RESET-NOT-VERIFIED' USING ERRCODE = 'TFA01';
  END IF;
  IF p ->> 'set_id' IS DISTINCT FROM r.set_id::text THEN
    PERFORM public.tfai_refuse('E-RESET-BINDING', jsonb_build_object('field', 'set_id'));
  END IF;
  IF r.preview_sha256 IS NULL OR p ->> 'preview_sha256' IS DISTINCT FROM r.preview_sha256 THEN
    PERFORM public.tfai_refuse('E-RESET-PREVIEW-CHANGED', jsonb_build_object('field', 'preview_sha256'));
  END IF;
  IF v_now > r.preview_at + interval '15 minutes' THEN
    RAISE EXCEPTION 'E-RESET-CONFIRM-EXPIRED' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM public.tfai_field_require('F-133', p -> 'typed_name');
  IF p ->> 'typed_name' IS DISTINCT FROM r.legal_name THEN
    PERFORM public.tfai_refuse('E-RESET-NAME-MISMATCH', jsonb_build_object('rule', 'F-133'));
  END IF;
  v_bad := tfai_bk.reset_stale(v_id);
  IF jsonb_array_length(v_bad) > 0 THEN
    UPDATE public.tfai_reset_request SET state = 'ABORTED_STALE', closed_at = v_now,
           detail = detail || jsonb_build_object('code', 'E-RESET-STALE-BACKUP', 'tables', v_bad,
                                                 'reason', 'the company''s data differs from the backup snapshot')
     WHERE request_id = v_id;
    PERFORM public.tfai_audit('RESET_STALE', 'reset_request:' || v_id, jsonb_build_object('tables', v_bad));
    RETURN jsonb_build_object('ok', false, 'code', 'E-RESET-STALE-BACKUP', 'tables', v_bad,
                              'request', public.tfai_reset_json(v_id));
  END IF;
  -- step 6: the execution, in this transaction (the request ends CONFIRMED there)
  v_res := tfai_bk.reset_execute(v_id);
  PERFORM public.tfai_audit(r.subject_company, v_uid, 'RESET_CONFIRMED', 'reset_request:' || v_id,
                            jsonb_build_object('set_id', r.set_id, 'preview_sha256', r.preview_sha256,
                                               'action', r.action, 'cleared', v_res -> 'cleared',
                                               'cleared_total', v_res -> 'cleared_total',
                                               'company_state', v_res -> 'company_state'));
  RETURN jsonb_build_object('outcome', 'CONFIRMED', 'action', r.action, 'cleared', v_res -> 'cleared',
                            'cleared_rows', v_res -> 'cleared_rows', 'cleared_total', v_res -> 'cleared_total',
                            'company_state', v_res -> 'company_state', 'archived', v_res -> 'archived',
                            'request', public.tfai_reset_json(v_id));
END
$fn$;

-- The company list (UI.01, the company switcher): an archived company only when asked for (FU-33 (c), FU-35 item 4)
CREATE OR REPLACE FUNCTION public.tfai_tool_company_list(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('companies', coalesce(jsonb_agg(jsonb_build_object('company_id', c.id, 'legal_name', c.legal_name,
           'workspace_state', c.workspace_state, 'role', m.role, 'archived', c.archived_at IS NOT NULL)
           ORDER BY c.legal_name, c.id), '[]'))
    FROM public.tfai_company c JOIN public.tfai_membership m ON m.company_id = c.id
   WHERE m.user_id = public.tfai_ctx_user_id() AND m.status = 'ACTIVE'
     AND (c.archived_at IS NULL OR coalesce(p ->> 'include_archived', '') = 'true')
$fn$;

REVOKE ALL ON FUNCTION public.tfai_reset_clearing(uuid), public.tfai_reset_effect(text, text),
  public.tfai_company_write_block(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_company_write_block(uuid) TO tfai_app;
-- The key of the guards' exception is written by the executor only: no other role, the tables' owner included, sets or
-- changes executed_xid, and no request is inserted with one. SECURITY INVOKER: current_user is the role that writes.
CREATE FUNCTION public.tfai_reset_request_executed_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF (TG_OP = 'INSERT' AND NEW.executed_xid IS NOT NULL)
     OR (TG_OP = 'UPDATE' AND NEW.executed_xid IS DISTINCT FROM OLD.executed_xid AND current_user <> 'tfai_bk_owner') THEN
    RAISE EXCEPTION 'E-RESET-GUARD: only the reset executor records the transaction that executes a request'
      USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;
REVOKE ALL ON FUNCTION public.tfai_reset_request_executed_guard() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_reset_request_executed_guard() TO tfai_migrator;

-- the executor names its tables by the same rule as the preview; the guards' exception is evaluated by whoever deletes
-- (the executor, or the Operator role that owns the tables and is refused as before)
GRANT EXECUTE ON FUNCTION public.tfai_reset_effect(text, text), public.tfai_reset_clearing(uuid) TO tfai_bk_owner;
GRANT EXECUTE ON FUNCTION public.tfai_reset_clearing(uuid) TO tfai_migrator;
-- the table owner recreates the guards below with the functions they already execute
GRANT EXECUTE ON FUNCTION public.tfai_audit_immutable(), public.tfai_h2_append_only(), public.tfai_drive_root_guard(),
  public.tfai_sweep_run_guard(), public.tfai_source_blob_immutable() TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- ---------------------------------------------------------------------------- the guards on DELETE
-- Every row trigger that refuses a DELETE on a company table is split: the same trigger on UPDATE, and the same
-- function on DELETE unless this transaction executes a verified request of the row's company.
DROP TRIGGER tfai_audit_no_update_delete ON public.tfai_audit_event;
CREATE TRIGGER tfai_audit_no_update_delete BEFORE UPDATE ON public.tfai_audit_event
  FOR EACH ROW EXECUTE FUNCTION public.tfai_audit_immutable();
CREATE TRIGGER tfai_audit_no_delete BEFORE DELETE ON public.tfai_audit_event
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_audit_immutable();

DROP TRIGGER tfai_backup_attestation_immutable ON public.tfai_backup_attestation;
CREATE TRIGGER tfai_backup_attestation_immutable BEFORE UPDATE ON public.tfai_backup_attestation
  FOR EACH ROW EXECUTE FUNCTION public.tfai_export_immutable();
CREATE TRIGGER tfai_backup_attestation_no_delete BEFORE DELETE ON public.tfai_backup_attestation
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_export_immutable();

DROP TRIGGER tfai_backup_coverage_immutable ON public.tfai_backup_coverage;
CREATE TRIGGER tfai_backup_coverage_immutable BEFORE UPDATE ON public.tfai_backup_coverage
  FOR EACH ROW EXECUTE FUNCTION public.tfai_export_immutable();
CREATE TRIGGER tfai_backup_coverage_no_delete BEFORE DELETE ON public.tfai_backup_coverage
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_export_immutable();

DROP TRIGGER tfai_custody_binding_append_only ON public.tfai_custody_binding;
CREATE TRIGGER tfai_custody_binding_append_only BEFORE UPDATE ON public.tfai_custody_binding
  FOR EACH ROW EXECUTE FUNCTION public.tfai_h2_append_only();
CREATE TRIGGER tfai_custody_binding_no_delete BEFORE DELETE ON public.tfai_custody_binding
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_h2_append_only();

DROP TRIGGER tfai_custody_observation_append_only ON public.tfai_custody_observation;
CREATE TRIGGER tfai_custody_observation_append_only BEFORE UPDATE ON public.tfai_custody_observation
  FOR EACH ROW EXECUTE FUNCTION public.tfai_h2_append_only();
CREATE TRIGGER tfai_custody_observation_no_delete BEFORE DELETE ON public.tfai_custody_observation
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_h2_append_only();

DROP TRIGGER tfai_drive_root_guard ON public.tfai_drive_root;
CREATE TRIGGER tfai_drive_root_guard BEFORE UPDATE ON public.tfai_drive_root
  FOR EACH ROW EXECUTE FUNCTION public.tfai_drive_root_guard();
CREATE TRIGGER tfai_drive_root_no_delete BEFORE DELETE ON public.tfai_drive_root
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_drive_root_guard();

DROP TRIGGER tfai_export_immutable ON public.tfai_export;
CREATE TRIGGER tfai_export_immutable BEFORE UPDATE ON public.tfai_export
  FOR EACH ROW EXECUTE FUNCTION public.tfai_export_immutable();
CREATE TRIGGER tfai_export_no_delete BEFORE DELETE ON public.tfai_export
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_export_immutable();

DROP TRIGGER tfai_export_completion_immutable ON public.tfai_export_completion;
CREATE TRIGGER tfai_export_completion_immutable BEFORE UPDATE ON public.tfai_export_completion
  FOR EACH ROW EXECUTE FUNCTION public.tfai_export_immutable();
CREATE TRIGGER tfai_export_completion_no_delete BEFORE DELETE ON public.tfai_export_completion
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_export_immutable();

DROP TRIGGER tfai_export_destination_immutable ON public.tfai_export_destination;
CREATE TRIGGER tfai_export_destination_immutable BEFORE UPDATE ON public.tfai_export_destination
  FOR EACH ROW EXECUTE FUNCTION public.tfai_export_immutable();
CREATE TRIGGER tfai_export_destination_no_delete BEFORE DELETE ON public.tfai_export_destination
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_export_immutable();

DROP TRIGGER tfai_export_entry_immutable ON public.tfai_export_entry;
CREATE TRIGGER tfai_export_entry_immutable BEFORE UPDATE ON public.tfai_export_entry
  FOR EACH ROW EXECUTE FUNCTION public.tfai_export_immutable();
CREATE TRIGGER tfai_export_entry_no_delete BEFORE DELETE ON public.tfai_export_entry
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_export_immutable();

DROP TRIGGER tfai_export_item_immutable ON public.tfai_export_item;
CREATE TRIGGER tfai_export_item_immutable BEFORE UPDATE ON public.tfai_export_item
  FOR EACH ROW EXECUTE FUNCTION public.tfai_export_immutable();
CREATE TRIGGER tfai_export_item_no_delete BEFORE DELETE ON public.tfai_export_item
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_export_immutable();

DROP TRIGGER tfai_export_readback_immutable ON public.tfai_export_readback;
CREATE TRIGGER tfai_export_readback_immutable BEFORE UPDATE ON public.tfai_export_readback
  FOR EACH ROW EXECUTE FUNCTION public.tfai_export_immutable();
CREATE TRIGGER tfai_export_readback_no_delete BEFORE DELETE ON public.tfai_export_readback
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_export_immutable();

DROP TRIGGER tfai_source_batch_append_only ON public.tfai_source_batch;
CREATE TRIGGER tfai_source_batch_append_only BEFORE UPDATE ON public.tfai_source_batch
  FOR EACH ROW EXECUTE FUNCTION public.tfai_h2_append_only();
CREATE TRIGGER tfai_source_batch_no_delete BEFORE DELETE ON public.tfai_source_batch
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_h2_append_only();

DROP TRIGGER tfai_source_record_no_delete ON public.tfai_source_record;
CREATE TRIGGER tfai_source_record_no_delete BEFORE DELETE ON public.tfai_source_record
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_source_blob_immutable();

DROP TRIGGER tfai_sweep_run_guard ON public.tfai_sweep_run;
CREATE TRIGGER tfai_sweep_run_guard BEFORE UPDATE ON public.tfai_sweep_run
  FOR EACH ROW EXECUTE FUNCTION public.tfai_sweep_run_guard();
CREATE TRIGGER tfai_sweep_run_no_delete BEFORE DELETE ON public.tfai_sweep_run
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_sweep_run_guard();

DROP TRIGGER tfai_verification_receipt_append_only ON public.tfai_verification_receipt;
CREATE TRIGGER tfai_verification_receipt_append_only BEFORE UPDATE ON public.tfai_verification_receipt
  FOR EACH ROW EXECUTE FUNCTION public.tfai_h2_append_only();
CREATE TRIGGER tfai_verification_receipt_no_delete BEFORE DELETE ON public.tfai_verification_receipt
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_h2_append_only();

CREATE TRIGGER tfai_reset_request_executed BEFORE INSERT OR UPDATE ON public.tfai_reset_request
  FOR EACH ROW EXECUTE FUNCTION public.tfai_reset_request_executed_guard();

SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_audit_immutable(), public.tfai_h2_append_only(), public.tfai_drive_root_guard(),
  public.tfai_sweep_run_guard(), public.tfai_source_blob_immutable(), public.tfai_reset_request_executed_guard()
  FROM tfai_migrator;
RESET ROLE;

-- Install check: every row trigger on DELETE of a company table is a guard with the exception above, or the deferred
-- check that a company keeps an Owner (which ignores a deleted company).
DO $chk$
DECLARE v text;
BEGIN
  SELECT string_agg(c.relname || '.' || t.tgname, ', ' ORDER BY c.relname, t.tgname) INTO v
    FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
   WHERE NOT t.tgisinternal AND c.relnamespace = 'public'::regnamespace AND (t.tgtype & 8) <> 0
     AND c.relrowsecurity AND EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attname = 'company_id'
                                                                     AND NOT a.attisdropped)
     AND NOT ((t.tgtype & 2) <> 0 AND (t.tgtype & 1) <> 0 AND (t.tgtype & 16) = 0
              AND pg_get_triggerdef(t.oid) ~ 'WHEN \(\(NOT (public\.)?tfai_reset_clearing\(old\.company_id\)\)\)'
              OR t.tgname = 'tfai_membership_owner_present');
  IF v IS NOT NULL THEN
    RAISE EXCEPTION 'E-RESET-GUARD: a trigger on DELETE of a company table has no reset exception: %', v;
  END IF;
END
$chk$;

-- ---------------------------------------------------------------------------- the executor (tfai_bk_owner)
-- The company tables: every table with a company column under row level security, the same catalogue as the
-- snapshot (tfai_bk.reset_digest). The executor may clear them and change the company row's state; nothing else.
DO $grant$
DECLARE r record;
BEGIN
  FOR r IN SELECT c.relname::text AS tbl FROM pg_class c
            WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p') AND c.relrowsecurity
              AND EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attname = 'company_id'
                                                         AND NOT a.attisdropped)
            ORDER BY 1 LOOP
    EXECUTE format('GRANT DELETE ON public.%I TO tfai_bk_owner', r.tbl);
  END LOOP;
END
$grant$;
GRANT UPDATE (workspace_state, archived_at) ON public.tfai_company TO tfai_bk_owner;

GRANT CREATE ON SCHEMA tfai_bk TO tfai_bk_owner;
SET LOCAL ROLE tfai_bk_owner;

-- FU-33 (b) step 6 and (c), called only by tfai_reset_confirm_do after the stale check, in its transaction. Reset and
-- deletion clear, in one statement (so that the foreign keys between the cleared tables are checked once, at its end),
-- exactly the rows the verified snapshot holds: every row of the company in each table whose effect is CLEARED, and of
-- the audit table the rows up to the snapshot's last audit id. The cleared counts must equal the snapshot's and no row
-- of the company may remain in a cleared table (E-RESET-RESIDUE); either failure undoes the whole transaction. A
-- deletion then marks the company DELETED; a reset leaves the company row as it is (ACTIVE). An archive
-- clears nothing and sets archived_at. Every outcome ends the request CONFIRMED with what was done.
CREATE FUNCTION tfai_bk.reset_execute(p_request uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE
  r public.tfai_reset_request;
  t record;
  v_now timestamptz := public.tfai_clock();
  v_with text := '';
  v_sel text := '';
  v_n integer := 0;
  v_counts jsonb := '{}'::jsonb;
  v_bad jsonb := '[]'::jsonb;
  v_left bigint;
  v_total bigint := 0;
  v_state text;
  v_res jsonb;
BEGIN
  SELECT * INTO r FROM public.tfai_reset_request WHERE request_id = p_request FOR UPDATE;
  IF NOT FOUND OR r.state <> 'VERIFIED' OR r.executed_xid IS NOT NULL THEN
    RAISE EXCEPTION 'E-RESET-STATE' USING ERRCODE = 'TFA01';
  END IF;
  IF r.action = 'ARCHIVE' THEN
    UPDATE public.tfai_company SET archived_at = v_now
     WHERE id = r.subject_company AND workspace_state = 'ACTIVE' AND archived_at IS NULL;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'E-RESET-STATE' USING ERRCODE = 'TFA01';
    END IF;
    v_res := jsonb_build_object('cleared', false, 'cleared_rows', '{}'::jsonb, 'cleared_total', 0,
                                'company_state', 'ACTIVE', 'archived', true);
  ELSE
    UPDATE public.tfai_reset_request SET executed_xid = pg_current_xact_id() WHERE request_id = p_request;
    FOR t IN SELECT c.relname::text AS tbl FROM pg_class c
              WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p') AND c.relrowsecurity
                AND EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid AND a.attname = 'company_id'
                                                           AND NOT a.attisdropped)
                AND public.tfai_reset_effect(r.action, c.relname::text) = 'CLEARED'
              ORDER BY c.relname::text COLLATE "C" LOOP
      v_n := v_n + 1;
      v_with := v_with || CASE WHEN v_n > 1 THEN ', ' ELSE '' END
                || format('d%s AS (DELETE FROM public.%I WHERE company_id = $1%s RETURNING 1)', v_n, t.tbl,
                          CASE WHEN t.tbl = 'tfai_audit_event' THEN ' AND id <= $2' ELSE '' END);
      v_sel := v_sel || CASE WHEN v_n > 1 THEN ' UNION ALL ' ELSE '' END
               || format('SELECT %L AS k, count(*) AS n FROM d%s', t.tbl, v_n);
    END LOOP;
    IF v_n = 0 THEN
      RAISE EXCEPTION 'E-RESET-STATE' USING ERRCODE = 'TFA01';
    END IF;
    EXECUTE 'WITH ' || v_with || ' SELECT jsonb_object_agg(k, n) FROM (' || v_sel || ') q'
      INTO v_counts USING r.subject_company, coalesce(r.audit_max_id, 0);
    -- the rows cleared are the snapshot's rows, and none of the company's is left
    FOR t IN SELECT k AS tbl, (n #>> '{}')::bigint AS n FROM jsonb_each(v_counts) x(k, n) ORDER BY k COLLATE "C" LOOP
      EXECUTE format('SELECT count(*) FROM public.%I WHERE company_id = $1%s', t.tbl,
                     CASE WHEN t.tbl = 'tfai_audit_event' THEN ' AND id <= $2' ELSE '' END)
        INTO v_left USING r.subject_company, coalesce(r.audit_max_id, 0);
      IF v_left <> 0 OR t.n IS DISTINCT FROM (r.snapshot -> 'tables' -> t.tbl ->> 'rows')::bigint THEN
        v_bad := v_bad || to_jsonb(t.tbl);
      END IF;
      v_total := v_total + t.n;
    END LOOP;
    IF jsonb_array_length(v_bad) > 0 THEN
      RAISE EXCEPTION 'E-RESET-RESIDUE' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('fields', v_bad)::text;
    END IF;
    v_state := CASE WHEN r.action = 'DELETE' THEN 'DELETED' ELSE 'ACTIVE' END;
    IF r.action = 'DELETE' THEN
      UPDATE public.tfai_company SET workspace_state = 'DELETED' WHERE id = r.subject_company;
    END IF;
    v_res := jsonb_build_object('cleared', true, 'cleared_rows', v_counts, 'cleared_total', v_total,
                                'company_state', v_state, 'archived', false);
  END IF;
  UPDATE public.tfai_reset_request SET state = 'CONFIRMED', confirmed_at = v_now, closed_at = v_now,
         detail = detail || v_res
   WHERE request_id = p_request;
  RETURN v_res;
END
$f$;
REVOKE ALL ON FUNCTION tfai_bk.reset_execute(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tfai_bk.reset_execute(uuid) TO tfai_svc;

-- The installation's fiscal year end for retention (BDR §5) is read over the companies that exist: a deleted company
-- (its tombstone) no longer makes the installation mixed.
CREATE OR REPLACE FUNCTION tfai_bk.installation_year_end() RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
  SELECT CASE WHEN count(*) > 0 AND count(ye) = count(*) AND count(DISTINCT ye) = 1 THEN min(ye) END
    FROM (SELECT (SELECT lpad(v.content #>> '{fiscal,F-050}', 2, '0') || '-' || lpad(v.content #>> '{fiscal,F-051}', 2, '0')
                    FROM public.tfai_settings_version v
                   WHERE v.company_id = c.id AND v.state = 'ACCEPTED'
                     AND (v.content #>> '{fiscal,F-050}') ~ '^[0-9]{1,2}$' AND (v.content #>> '{fiscal,F-051}') ~ '^[0-9]{1,2}$') AS ye
            FROM public.tfai_company c WHERE c.purpose = 'ORDINARY' AND c.workspace_state <> 'DELETED') q
$f$;
RESET ROLE;
REVOKE CREATE ON SCHEMA tfai_bk FROM tfai_bk_owner;

-- ---------------------------------------------------------------------------- tool catalogue
-- No description names a deletion verb (T05-09).
UPDATE public.tfai_tool SET description =
  'Second confirmation of a verified request: the company''s legal name typed exactly, the backup set and preview '
  || 'hash, and a sign-in of the last five minutes. The company''s data is compared with the snapshot first; then, in '
  || 'one transaction, a reset clears the company''s records (the company and its access stay), a deletion clears '
  || 'them and closes the company, and an archive makes it read-only. The reset log keeps every step.'
 WHERE name = 'reset_confirm';
UPDATE public.tfai_tool SET description =
  'The caller''s companies (company switcher); archived companies only with include_archived.'
 WHERE name = 'company_list';
