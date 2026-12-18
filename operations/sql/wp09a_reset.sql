-- WP-09a part 2, increment D1 (FSD 1.0 FU-33 (b) steps 1 to 5 and the stale check of step 6; OPS-015, OPS-016;
-- TFAI-BDR-S3-001 §§3, 4, 11; RB-DV-001 implementation order). A reset, archive or deletion request of one company:
--   1. request (tool reset_request, web app only, sign-in no older than five minutes, scope COMPANY only: F-131). The
--      company is frozen for writes from the request on (the call contract refuses every other writer with
--      E-COMPANY-FROZEN) until the request ends;
--   2. snapshot and backup: the next K4 night (tfai_bk.begin) records, under the snapshot of the TFAI-BACKUP-3 set it
--      materializes, the company's tables with row counts and content hashes; a set that does not list every recorded
--      table aborts the request (E-BK-COVERAGE);
--   3. restore verification: tfai_recover verify-company --reset-request restores the set into a fresh isolated
--      database and submits the record (Operator function tfai_bk.reset_verify); a difference, a decryption or restore
--      error, or no verification within 24 hours aborts the request (ABORTED_BACKUP_UNVERIFIED);
--   4. preview (reset_preview): row counts per table and class from the verified snapshot;
--   5. second confirmation (reset_confirm): the legal name typed exactly (F-133), bound to the request, the set and the
--      preview hash, within 15 minutes of the preview, with a sign-in no older than five minutes (F-134); the company's
--      counts and hashes are computed again first and any difference ends the request (E-RESET-STALE-BACKUP).
-- Nothing is cleared here: a confirmed request ends CONFIRMED with "cleared": false. The clearing of step 6 is written
-- only after the gate G part 2 evidence of these steps (increment D2). Every step is logged in the append-only reset
-- log, which survives a reset (step 7).
-- Times: the request's deadlines use tfai_clock() (test clock); the sign-in age uses the real clock, as the session.
-- Executed by tfai_migrator: tables owned by tfai_migrator; product functions owned by tfai_svc; tfai_bk definers owned
-- by tfai_bk_owner; the Operator functions tfai_bk.reset_verify and tfai_bk.reset_abort owned by tfai_migrator.

-- ---------------------------------------------------------------------------- catalogue and authority
-- The reset tools keep running while their company is frozen; every other writer is refused (api/sql/wp09a_api_call.sql).
ALTER TABLE public.tfai_tool ADD COLUMN while_frozen boolean NOT NULL DEFAULT false;

-- FU-33: reset, archive and delete belong to the one user (OWNER); never in a pending workspace
INSERT INTO public.tfai_authority (action, roles, pending_allowed) VALUES ('RESET_COMPANY', '{OWNER}', false);

-- ---------------------------------------------------------------------------- tables
-- One request per company at a time (open states REQUESTED, BACKED_UP, VERIFIED). The company is referenced by its id
-- without a foreign key: the request and its log outlive a deleted company (OPS-016). Global, no row level security,
-- no runtime grant: written and read only through the functions below.
CREATE TABLE public.tfai_reset_request (
  request_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  subject_company uuid NOT NULL,
  legal_name text NOT NULL,
  action text NOT NULL CHECK (action IN ('RESET', 'ARCHIVE', 'DELETE')),
  scope text NOT NULL CHECK (scope = 'COMPANY'),
  user_id bigint NOT NULL,
  instance_epoch uuid,
  state text NOT NULL CHECK (state IN ('REQUESTED', 'BACKED_UP', 'VERIFIED', 'CONFIRMED', 'CANCELLED',
                                       'ABORTED_BACKUP_UNVERIFIED', 'ABORTED_STALE')),
  requested_at timestamptz NOT NULL,
  set_id uuid,
  snapshot jsonb,
  snapshot_sha256 text,
  audit_max_id bigint,
  backed_up_at timestamptz,
  verification jsonb,
  verification_sha256 text,
  verified_at timestamptz,
  preview jsonb,
  preview_sha256 text,
  preview_at timestamptz,
  confirmed_at timestamptz,
  closed_at timestamptz,
  detail jsonb NOT NULL DEFAULT '{}'::jsonb CHECK (jsonb_typeof(detail) = 'object'),
  CHECK (snapshot_sha256 IS NULL OR snapshot_sha256 = encode(sha256(convert_to(snapshot::text, 'UTF8')), 'hex')),
  CHECK (verification_sha256 IS NULL
         OR verification_sha256 = encode(sha256(convert_to(verification::text, 'UTF8')), 'hex')),
  CHECK (preview_sha256 IS NULL OR preview_sha256 = encode(sha256(convert_to(preview::text, 'UTF8')), 'hex')),
  CHECK (state NOT IN ('BACKED_UP', 'VERIFIED', 'CONFIRMED', 'ABORTED_STALE')
         OR (set_id IS NOT NULL AND snapshot_sha256 IS NOT NULL AND audit_max_id IS NOT NULL AND backed_up_at IS NOT NULL)),
  CHECK (state NOT IN ('VERIFIED', 'CONFIRMED', 'ABORTED_STALE') OR (verification_sha256 IS NOT NULL AND verified_at IS NOT NULL)),
  CHECK (state <> 'CONFIRMED' OR (preview_sha256 IS NOT NULL AND confirmed_at IS NOT NULL)),
  CHECK ((state IN ('REQUESTED', 'BACKED_UP', 'VERIFIED')) = (closed_at IS NULL))
);
CREATE UNIQUE INDEX tfai_reset_request_open ON public.tfai_reset_request (subject_company)
  WHERE state IN ('REQUESTED', 'BACKED_UP', 'VERIFIED');
CREATE INDEX tfai_reset_request_set ON public.tfai_reset_request (set_id);

-- FU-33 (b) step 7: one row per step of a request (time, scope, user, backup set and its Drive location, manifest hash,
-- restore verification record hash). Append-only, also against the table owner; it is a business-history table, so
-- every backup set carries it and it survives the reset of the company it describes.
CREATE TABLE public.tfai_reset_log (
  log_no bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  at timestamptz NOT NULL DEFAULT clock_timestamp(),
  request_id uuid NOT NULL,
  subject_company uuid NOT NULL,
  legal_name text NOT NULL,
  action text NOT NULL,
  scope text NOT NULL,
  user_id bigint NOT NULL,
  step text NOT NULL CHECK (step IN ('REQUESTED', 'BACKED_UP', 'VERIFIED', 'PREVIEWED', 'CONFIRMED', 'CANCELLED',
                                     'ABORTED_BACKUP_UNVERIFIED', 'ABORTED_STALE')),
  set_id uuid,
  drive_location text,
  manifest_sha256 text,
  verification_sha256 text,
  detail jsonb NOT NULL DEFAULT '{}'::jsonb
);
CREATE INDEX tfai_reset_log_request ON public.tfai_reset_log (request_id);

REVOKE ALL ON public.tfai_reset_request, public.tfai_reset_log FROM PUBLIC;
GRANT SELECT, INSERT, UPDATE ON public.tfai_reset_request TO tfai_svc;
GRANT SELECT, UPDATE ON public.tfai_reset_request TO tfai_bk_owner;
GRANT SELECT, INSERT ON public.tfai_reset_log TO tfai_svc;

-- BDR §9: both are exported with every set
INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES
  ('tfai_reset_request', 'BUSINESS_HISTORY', NULL),
  ('tfai_reset_log', 'BUSINESS_HISTORY', NULL);

-- ---------------------------------------------------------------------------- product functions (tfai_svc)
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- step 7: a state change, or a new preview, appends one log row
CREATE FUNCTION public.tfai_reset_log_step() RETURNS trigger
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
            'cleared', CASE WHEN v_step = 'CONFIRMED' THEN NEW.detail -> 'cleared' END)));
  RETURN NULL;
END
$fn$;

CREATE FUNCTION public.tfai_reset_log_immutable() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  RAISE EXCEPTION 'E-RESET-LOG-APPEND-ONLY' USING ERRCODE = 'TFA01';
END
$fn$;

-- The sign-in time of the web session of this call, as the call contract recorded it (seconds since the epoch; empty
-- on any other channel). It is a context value like the user and the company of the call.
CREATE FUNCTION public.tfai_ctx_signin_at() RETURNS timestamptz
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN coalesce(current_setting('app.signin_at', true), '') ~ '^[0-9]{1,12}(\.[0-9]{1,6})?$'
              THEN to_timestamp(current_setting('app.signin_at', true)::double precision) END
$fn$;

-- For the call contract: the creation time of the web session that made the channel entry e (the sign-in), '' when
-- the entry is not of the web app.
CREATE FUNCTION public.tfai_call_signin_at(e jsonb) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce((SELECT extract(epoch FROM ws.created_at)::text FROM public.tfai_web_session ws
                    WHERE e ->> 'kind' = 'APP' AND ws.token_sha256 = e ->> 'session_token_sha256'
                      AND ws.user_id::text = e ->> 'user_id' AND ws.connection_id::text = e ->> 'connection_id'), '')
$fn$;

-- Deadlines (FU-33 (b) step 3): no backup within 24 hours of the request, or no restore verification within 24 hours of
-- the backup, aborts the request (ABORTED_BACKUP_UNVERIFIED); a request of an earlier instance epoch (the installation
-- was restored from a set) is cancelled. Applied when the company is next used and by every reset step. A caller in a
-- REPEATABLE READ transaction (tfai_bk.begin) leaves a row changed after its snapshot to a later call.
CREATE FUNCTION public.tfai_reset_expire(p_company uuid) RETURNS integer
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r record;
  v_now timestamptz := public.tfai_clock();
  v_epoch uuid;
  v_state text;
  v_d jsonb;
  v_n integer := 0;
BEGIN
  SELECT instance_epoch INTO v_epoch FROM public.tfai_instance WHERE id = 1;
  FOR r IN SELECT q.request_id, q.state, q.instance_epoch FROM public.tfai_reset_request q
            WHERE q.state IN ('REQUESTED', 'BACKED_UP', 'VERIFIED')
              AND (p_company IS NULL OR q.subject_company = p_company)
              AND (q.instance_epoch IS DISTINCT FROM v_epoch
                   OR (q.state = 'REQUESTED' AND q.requested_at <= v_now - interval '24 hours')
                   OR (q.state = 'BACKED_UP' AND q.backed_up_at <= v_now - interval '24 hours'))
            ORDER BY q.request_id LOOP
    IF r.instance_epoch IS DISTINCT FROM v_epoch THEN
      v_state := 'CANCELLED';
      v_d := jsonb_build_object('code', 'E-RESET-INSTANCE-RESTORED', 'reason', 'the installation was restored from a backup set');
    ELSIF r.state = 'REQUESTED' THEN
      v_state := 'ABORTED_BACKUP_UNVERIFIED';
      v_d := jsonb_build_object('code', 'E-RESET-BACKUP-TIMEOUT', 'reason', 'no backup set within 24 hours of the request');
    ELSE
      v_state := 'ABORTED_BACKUP_UNVERIFIED';
      v_d := jsonb_build_object('code', 'E-RESET-VERIFY-TIMEOUT', 'reason', 'no restore verification within 24 hours of the backup');
    END IF;
    BEGIN
      UPDATE public.tfai_reset_request SET state = v_state, closed_at = v_now, detail = detail || v_d
       WHERE request_id = r.request_id AND state = r.state;
      IF FOUND THEN v_n := v_n + 1; END IF;
    EXCEPTION WHEN serialization_failure THEN
      NULL;
    END;
  END LOOP;
  RETURN v_n;
END
$fn$;

-- FU-33 (b) step 1: a company with an open request of this instance epoch is frozen for writes
CREATE FUNCTION public.tfai_company_frozen(p_company uuid) RETURNS boolean
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF p_company IS NULL THEN
    RETURN false;
  END IF;
  PERFORM public.tfai_reset_expire(p_company);
  RETURN EXISTS (SELECT 1 FROM public.tfai_reset_request
                  WHERE subject_company = p_company AND state IN ('REQUESTED', 'BACKED_UP', 'VERIFIED'));
END
$fn$;

-- The channel of a reset step: the web app only (E-RESET-WEB-ONLY), and for the request and the final confirmation a
-- sign-in no older than five minutes (E-SIGNIN-RECENT; FU-33 (b) step 1, F-134)
CREATE FUNCTION public.tfai_reset_channel(p_recent boolean) RETURNS void
LANGUAGE plpgsql VOLATILE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v timestamptz := public.tfai_ctx_signin_at();
BEGIN
  IF v IS NULL THEN
    RAISE EXCEPTION 'E-RESET-WEB-ONLY' USING ERRCODE = 'TFA01';
  END IF;
  IF p_recent AND clock_timestamp() - v > interval '5 minutes' THEN
    RAISE EXCEPTION 'E-SIGNIN-RECENT' USING ERRCODE = 'TFA01';
  END IF;
END
$fn$;

CREATE FUNCTION public.tfai_reset_id(p jsonb) RETURNS uuid
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF jsonb_typeof(p) = 'string'
     AND (p #>> '{}') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    RETURN (p #>> '{}')::uuid;
  END IF;
  RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
END
$fn$;

-- A request as the user sees it, with its deadlines (read only: an overdue request ends at the next step or write)
CREATE FUNCTION public.tfai_reset_json(p_request uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object(
           'request_id', r.request_id, 'company_id', r.subject_company, 'legal_name', r.legal_name, 'action', r.action,
           'scope', r.scope, 'state', r.state, 'requested_at', r.requested_at,
           'backup_due', CASE WHEN r.state = 'REQUESTED' THEN r.requested_at + interval '24 hours' END,
           'set_id', r.set_id,
           'drive_location', CASE WHEN r.set_id IS NOT NULL THEN 'TFAI-Backups/' || r.set_id || '/' END,
           'snapshot_sha256', r.snapshot_sha256, 'backed_up_at', r.backed_up_at,
           'verification_due', CASE WHEN r.state = 'BACKED_UP' THEN r.backed_up_at + interval '24 hours' END,
           'verification_sha256', r.verification_sha256, 'verified_at', r.verified_at,
           'preview_sha256', r.preview_sha256, 'preview_at', r.preview_at,
           'confirm_by', CASE WHEN r.state = 'VERIFIED' THEN r.preview_at + interval '15 minutes' END,
           'confirmed_at', r.confirmed_at, 'closed_at', r.closed_at,
           'overdue', CASE WHEN r.state = 'REQUESTED' THEN public.tfai_clock() > r.requested_at + interval '24 hours'
                           WHEN r.state = 'BACKED_UP' THEN public.tfai_clock() > r.backed_up_at + interval '24 hours' END,
           'code', r.detail ->> 'code', 'reason', r.detail ->> 'reason', 'tables', r.detail -> 'tables',
           'cleared', r.detail -> 'cleared'))
    FROM public.tfai_reset_request r WHERE r.request_id = p_request
$fn$;

CREATE FUNCTION public.tfai_reset_status_json() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object(
    'company_id', public.tfai_ctx_company_id(),
    'frozen', EXISTS (SELECT 1 FROM public.tfai_reset_request r WHERE r.subject_company = public.tfai_ctx_company_id()
                         AND r.state IN ('REQUESTED', 'BACKED_UP', 'VERIFIED')),
    'requests', (SELECT coalesce(jsonb_agg(public.tfai_reset_json(q.request_id) ORDER BY q.requested_at DESC, q.request_id), '[]')
                   FROM (SELECT r.request_id, r.requested_at FROM public.tfai_reset_request r
                          WHERE r.subject_company = public.tfai_ctx_company_id()
                          ORDER BY r.requested_at DESC, r.request_id LIMIT 20) q))
$fn$;

-- Step 1. The company row is locked FOR UPDATE: the company's writers in flight finish first, and every later writer
-- sees the request (E-COMPANY-FROZEN).
CREATE FUNCTION public.tfai_reset_open(p_action text, p_scope text) RETURNS jsonb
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

-- Preview, confirmation and cancellation first end an overdue request (tfai_reset_expire). A request that is closed
-- then, or was before, is answered with E-RESET-CLOSED and its state as a result, not as a refusal, so that the expiry
-- found by this step is kept.

-- Step 4: what the request would clear, from the verified snapshot (the company is frozen, so the snapshot is the
-- company's data unless the stale check of step 5 says otherwise). Drive originals are never cleared.
CREATE FUNCTION public.tfai_reset_preview_make(p_request uuid) RETURNS jsonb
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
           'drive_originals', 'KEPT',
           'tables', coalesce(jsonb_agg(jsonb_build_object('table', t.k, 'class', t.v ->> 'class',
                                                           'rows', (t.v ->> 'rows')::bigint) ORDER BY t.k COLLATE "C"), '[]'),
           'classes', (SELECT coalesce(jsonb_object_agg(c.class, c.n), '{}') FROM (
                         SELECT x.v ->> 'class' AS class, sum((x.v ->> 'rows')::bigint) AS n
                           FROM jsonb_each(r.snapshot -> 'tables') x(k, v) GROUP BY 1) c),
           'total_rows', coalesce(sum((t.v ->> 'rows')::bigint), 0),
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

-- Step 5 and the stale check of step 6, under the company lock. Increment D1 clears nothing: the request ends
-- CONFIRMED with "cleared": false. A difference from the snapshot ends it ABORTED_STALE (committed: the answer is a
-- result, not a refusal).
CREATE FUNCTION public.tfai_reset_confirm_do(p jsonb) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_reset_request;
  v_now timestamptz := public.tfai_clock();
  v_bad jsonb;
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
  UPDATE public.tfai_reset_request SET state = 'CONFIRMED', confirmed_at = v_now, closed_at = v_now,
         detail = detail || jsonb_build_object('cleared', false)
   WHERE request_id = v_id;
  PERFORM public.tfai_audit('RESET_CONFIRMED', 'reset_request:' || v_id,
                            jsonb_build_object('set_id', r.set_id, 'preview_sha256', r.preview_sha256, 'cleared', false));
  RETURN jsonb_build_object('outcome', 'CONFIRMED', 'cleared', false,
                            'note', 'This build ends the request at FSD FU-33 (b) step 5: nothing was cleared.',
                            'request', public.tfai_reset_json(v_id));
END
$fn$;

CREATE FUNCTION public.tfai_reset_cancel_do(p_request uuid) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_reset_request;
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
  UPDATE public.tfai_reset_request SET state = 'CANCELLED', closed_at = public.tfai_clock(),
         detail = detail || jsonb_build_object('code', 'CANCELLED_BY_USER', 'reason', 'cancelled by the user')
   WHERE request_id = p_request;
  PERFORM public.tfai_audit('RESET_CANCELLED', 'reset_request:' || p_request, '{}'::jsonb);
  RETURN jsonb_build_object('request', public.tfai_reset_json(p_request));
END
$fn$;

-- ---------------------------------------------------------------- tools (SECURITY INVOKER; S12 of the web app)
CREATE FUNCTION public.tfai_tool_reset_request(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  -- RB-REV-005: no function, tool or form offers installation scope, whatever the session (F-131 first)
  PERFORM public.tfai_field_require('F-131', p -> 'scope');
  PERFORM public.tfai_require('RESET_COMPANY');
  PERFORM public.tfai_field_require('F-130', p -> 'action');
  -- the recovery basis is a TFAI-BACKUP-3 set: never an R0 full_export ZIP or a TFAI-BACKUP-2 set (Annex A §7.7)
  IF p ? 'basis' AND p ->> 'basis' IS DISTINCT FROM 'TFAI-BACKUP-3' THEN
    PERFORM public.tfai_refuse('E-BK-FORMAT', jsonb_build_object('field', 'basis'));
  END IF;
  PERFORM public.tfai_reset_channel(true);
  RETURN public.tfai_reset_open(p ->> 'action', p ->> 'scope');
END
$fn$;

CREATE FUNCTION public.tfai_tool_reset_status(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('RESET_COMPANY');
  RETURN public.tfai_reset_status_json();
END
$fn$;

CREATE FUNCTION public.tfai_tool_reset_preview(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('RESET_COMPANY');
  PERFORM public.tfai_reset_channel(false);
  RETURN public.tfai_reset_preview_make(public.tfai_reset_id(p -> 'request_id'));
END
$fn$;

CREATE FUNCTION public.tfai_tool_reset_confirm(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('RESET_COMPANY');
  PERFORM public.tfai_field_require('F-134', p -> 'confirm');
  PERFORM public.tfai_reset_channel(true);
  RETURN public.tfai_reset_confirm_do(p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_reset_cancel(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('RESET_COMPANY');
  PERFORM public.tfai_reset_channel(false);
  RETURN public.tfai_reset_cancel_do(public.tfai_reset_id(p -> 'request_id'));
END
$fn$;

-- The web channel's tool list (REV-024 entry point): WP-01's list plus the five reset tools of S12
CREATE OR REPLACE FUNCTION public.tfai_call_entry_app(p_binding jsonb, p_token_sha256 text, p_tool text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'pg_temp'
AS $function$
DECLARE
  s public.tfai_web_session;
BEGIN
  IF NOT public.tfai_binding_ok(p_binding) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-BINDING-MISMATCH');
  END IF;
  -- WP-01 (FSD 1.0 FU-11 item 0): the R1a Settings view uses the settings, Skill activation and report choice tools;
  -- WP-09a (FU-33, S12): the reset, archive and deletion requests of the selected company
  IF coalesce(p_tool, '') NOT IN ('company_list', 'proposal_list', 'proposal_get', 'proposal_decide',
                                  'settings_get', 'settings_submit', 'settings_confirm', 'skill_list', 'skill_delta',
                                  'skill_activate', 'workpaper_template_list', 'workpaper_template_activate',
                                  'reset_request', 'reset_status', 'reset_preview', 'reset_confirm', 'reset_cancel') THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-UNKNOWN-TOOL');
  END IF;
  SELECT ws.* INTO s FROM public.tfai_web_session ws
    JOIN public.tfai_connection c ON c.id = ws.connection_id AND c.revoked_at IS NULL
    JOIN public.auth_user u ON u.id = ws.user_id AND u.is_active
    JOIN public.tfai_instance i ON i.id = 1 AND i.deploy_epoch = ws.deploy_epoch
   WHERE ws.token_sha256 = coalesce(p_token_sha256, '') AND ws.revoked_at IS NULL AND ws.expires_at > clock_timestamp();
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-WEB-SESSION'); END IF;
  DELETE FROM public.tfai_call_entry WHERE created_at < clock_timestamp() - interval '1 hour';
  INSERT INTO public.tfai_call_entry (txid, kind, tool, user_id, connection_id, client_id, binding, session_token_sha256)
  VALUES (txid_current(), 'APP', p_tool, s.user_id, s.connection_id, 'web-app', p_binding, p_token_sha256)
  ON CONFLICT (txid) DO NOTHING;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-CHANNEL'); END IF;
  RETURN jsonb_build_object('ok', true, 'cred', jsonb_build_object('user_id', s.user_id::text,
                                                                   'connection_id', s.connection_id));
END
$function$;

REVOKE ALL ON FUNCTION public.tfai_reset_log_step(), public.tfai_reset_log_immutable(), public.tfai_ctx_signin_at(),
  public.tfai_call_signin_at(jsonb), public.tfai_reset_expire(uuid), public.tfai_company_frozen(uuid),
  public.tfai_reset_channel(boolean), public.tfai_reset_id(jsonb), public.tfai_reset_json(uuid),
  public.tfai_reset_status_json(), public.tfai_reset_open(text, text), public.tfai_reset_preview_make(uuid),
  public.tfai_reset_confirm_do(jsonb), public.tfai_reset_cancel_do(uuid), public.tfai_tool_reset_request(jsonb),
  public.tfai_tool_reset_status(jsonb), public.tfai_tool_reset_preview(jsonb), public.tfai_tool_reset_confirm(jsonb),
  public.tfai_tool_reset_cancel(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_ctx_signin_at(), public.tfai_call_signin_at(jsonb), public.tfai_company_frozen(uuid),
  public.tfai_reset_channel(boolean), public.tfai_reset_id(jsonb), public.tfai_reset_json(uuid),
  public.tfai_reset_status_json(), public.tfai_reset_open(text, text), public.tfai_reset_preview_make(uuid),
  public.tfai_reset_confirm_do(jsonb), public.tfai_reset_cancel_do(uuid), public.tfai_tool_reset_request(jsonb),
  public.tfai_tool_reset_status(jsonb), public.tfai_tool_reset_preview(jsonb), public.tfai_tool_reset_confirm(jsonb),
  public.tfai_tool_reset_cancel(jsonb) TO tfai_app;
-- the K4 night (tfai_bk.begin) and the Operator's verification apply the deadlines and read the test clock
GRANT EXECUTE ON FUNCTION public.tfai_reset_expire(uuid), public.tfai_clock() TO tfai_bk_owner, tfai_migrator;
-- the table owner creates the triggers below
GRANT EXECUTE ON FUNCTION public.tfai_reset_log_step(), public.tfai_reset_log_immutable() TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

CREATE TRIGGER tfai_reset_request_log AFTER INSERT OR UPDATE ON public.tfai_reset_request
  FOR EACH ROW EXECUTE FUNCTION public.tfai_reset_log_step();
CREATE TRIGGER tfai_reset_log_no_update_delete BEFORE UPDATE OR DELETE ON public.tfai_reset_log
  FOR EACH ROW EXECUTE FUNCTION public.tfai_reset_log_immutable();
CREATE TRIGGER tfai_reset_log_no_truncate BEFORE TRUNCATE ON public.tfai_reset_log
  FOR EACH STATEMENT EXECUTE FUNCTION public.tfai_reset_log_immutable();

SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_reset_log_step(), public.tfai_reset_log_immutable() FROM tfai_migrator;
RESET ROLE;

-- ---------------------------------------------------------------------------- backup layer (tfai_bk_owner)
GRANT USAGE ON SCHEMA tfai_bk TO tfai_svc;  -- the request and the confirmation call two tfai_bk functions (below)
GRANT CREATE ON SCHEMA tfai_bk TO tfai_bk_owner;
SET LOCAL ROLE tfai_bk_owner;

-- Step 2: the company's audit rows up to one audit id. Later rows (the refusals and channel records of the frozen
-- company) are not part of the snapshot; a row with a lower id that commits after the snapshot changes the digest and
-- the stale check refuses (fail closed). With no later row it equals table_digest('tfai_audit_event', company).
CREATE FUNCTION tfai_bk.audit_digest(p_company uuid, p_audit_max bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET TimeZone = 'UTC'
SET IntervalStyle = 'postgres'
AS $f$
DECLARE v_order text := tfai_bk.pk_order('tfai_audit_event', 't'); v_n bigint; v_h text;
BEGIN
  EXECUTE format('SELECT count(*), encode(sha256(convert_to(coalesce(string_agg(encode(sha256(convert_to(to_jsonb(t)::text, '
                 '''UTF8'')), ''hex''), chr(10) ORDER BY %s), ''''), ''UTF8'')), ''hex'') FROM public.tfai_audit_event t '
                 'WHERE t.company_id = $1 AND t.id <= $2', v_order)
    INTO v_n, v_h USING p_company, coalesce(p_audit_max, 0);
  RETURN jsonb_build_object('rows', v_n, 'sha256', v_h);
END
$f$;

-- Step 2 (OPS-015): the company digest of tfai_bk.company_digest with the audit table cut at the set's last audit id;
-- under the set's snapshot both are equal, and so equal to what the restore of the set computes (FU-33 step 3).
CREATE FUNCTION tfai_bk.reset_digest(p_company uuid, p_audit_max bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET TimeZone = 'UTC'
AS $f$
DECLARE v_tables jsonb := '{}'::jsonb; r record; v_d jsonb; v_lines text := '';
BEGIN
  IF p_company IS NULL THEN RAISE EXCEPTION 'E-BK-COMPANY: a company id is required'; END IF;
  FOR r IN SELECT c.relname::text AS tbl, coalesce(k.class, 'UNCLASSIFIED') AS class
             FROM pg_class c LEFT JOIN tfai_bk.table_class k ON k.tbl = c.relname::text
            WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')
              AND (c.relname = 'tfai_company'
                   OR (c.relrowsecurity AND EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid = c.oid
                                                            AND a.attname = 'company_id' AND NOT a.attisdropped)))
            ORDER BY c.relname::text COLLATE "C" LOOP
    v_d := CASE WHEN r.tbl = 'tfai_audit_event' THEN tfai_bk.audit_digest(p_company, p_audit_max)
                ELSE tfai_bk.table_digest(r.tbl, p_company) END || jsonb_build_object('class', r.class);
    v_tables := v_tables || jsonb_build_object(r.tbl, v_d);
    v_lines := v_lines || r.tbl || ' ' || (v_d ->> 'rows') || ' ' || (v_d ->> 'sha256') || chr(10);
  END LOOP;
  RETURN jsonb_build_object('company_id', p_company, 'audit_max_id', p_audit_max, 'tables', v_tables,
                            'digest_sha256', encode(sha256(convert_to(v_lines, 'UTF8')), 'hex'));
END
$f$;

-- The tables whose row count or content hash differ between two company digests (either side missing included)
CREATE FUNCTION tfai_bk.digest_diff(p_a jsonb, p_b jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $f$
  SELECT coalesce(jsonb_agg(k ORDER BY k COLLATE "C"), '[]'::jsonb)
    FROM (SELECT jsonb_object_keys(coalesce(p_a -> 'tables', '{}'::jsonb)) AS k
          UNION SELECT jsonb_object_keys(coalesce(p_b -> 'tables', '{}'::jsonb))) q
   WHERE (p_a -> 'tables' -> k ->> 'rows') IS DISTINCT FROM (p_b -> 'tables' -> k ->> 'rows')
      OR (p_a -> 'tables' -> k ->> 'sha256') IS DISTINCT FROM (p_b -> 'tables' -> k ->> 'sha256')
$f$;

-- Step 1 precondition: a registered public key and an active agent with backup authority
CREATE FUNCTION tfai_bk.reset_ready() RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
  SELECT EXISTS (SELECT 1 FROM tfai_bk.backup_key WHERE active)
     AND EXISTS (SELECT 1 FROM public.tfai_agent WHERE status = 'ACTIVE' AND backup_authority)
$f$;

-- Step 6 stale check: the tables of the request's company whose counts or hashes differ from the snapshot now
CREATE FUNCTION tfai_bk.reset_stale(p_request uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE r record;
BEGIN
  SELECT subject_company, snapshot, audit_max_id INTO r FROM public.tfai_reset_request WHERE request_id = p_request;
  IF r.snapshot IS NULL THEN RAISE EXCEPTION 'E-RESET-STATE: the request has no snapshot'; END IF;
  RETURN tfai_bk.digest_diff(r.snapshot, tfai_bk.reset_digest(r.subject_company, r.audit_max_id));
END
$f$;

-- Step 2, called by begin under the snapshot of the set it materialized: every request of this instance epoch waiting
-- for its backup records its company's digest and the set; a set whose manifest lacks a recorded table aborts it.
CREATE FUNCTION tfai_bk.reset_backed_up(p_set uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE
  s record; r record; v_snap jsonb; v_missing jsonb; v_out jsonb := '[]'::jsonb; v_now timestamptz := public.tfai_clock();
BEGIN
  SELECT set_id, last_audit_id, manifest INTO s FROM tfai_bk.backup_set WHERE set_id = p_set;
  FOR r IN SELECT q.request_id, q.subject_company FROM public.tfai_reset_request q JOIN public.tfai_instance i ON i.id = 1
            WHERE q.state = 'REQUESTED' AND q.instance_epoch IS NOT DISTINCT FROM i.instance_epoch
            ORDER BY q.requested_at, q.request_id LOOP
    v_snap := tfai_bk.reset_digest(r.subject_company, s.last_audit_id);
    SELECT coalesce(jsonb_agg(k ORDER BY k COLLATE "C"), '[]'::jsonb) INTO v_missing
      FROM jsonb_object_keys(v_snap -> 'tables') k WHERE NOT ((s.manifest -> 'tables') ? k);
    BEGIN
      IF jsonb_array_length(v_missing) > 0 THEN
        UPDATE public.tfai_reset_request
           SET state = 'ABORTED_BACKUP_UNVERIFIED', set_id = p_set, snapshot = v_snap,
               snapshot_sha256 = encode(sha256(convert_to(v_snap::text, 'UTF8')), 'hex'), audit_max_id = s.last_audit_id,
               backed_up_at = v_now, closed_at = v_now,
               detail = detail || jsonb_build_object('code', 'E-BK-COVERAGE', 'tables', v_missing,
                                                     'reason', 'the backup set does not list every recorded table')
         WHERE request_id = r.request_id AND state = 'REQUESTED';
        v_out := v_out || jsonb_build_array(jsonb_build_object('request_id', r.request_id,
                   'state', 'ABORTED_BACKUP_UNVERIFIED', 'code', 'E-BK-COVERAGE'));
      ELSE
        UPDATE public.tfai_reset_request
           SET state = 'BACKED_UP', set_id = p_set, snapshot = v_snap,
               snapshot_sha256 = encode(sha256(convert_to(v_snap::text, 'UTF8')), 'hex'), audit_max_id = s.last_audit_id,
               backed_up_at = v_now
         WHERE request_id = r.request_id AND state = 'REQUESTED';
        v_out := v_out || jsonb_build_array(jsonb_build_object('request_id', r.request_id, 'state', 'BACKED_UP'));
      END IF;
    EXCEPTION WHEN serialization_failure THEN  -- changed after this snapshot (cancelled): left to the next night
      v_out := v_out || jsonb_build_array(jsonb_build_object('request_id', r.request_id, 'state', 'CHANGED'));
    END;
  END LOOP;
  RETURN v_out;
END
$f$;

-- K4 → K2 → K3: start the night's set (BDR §4 step 5). The caller's transaction must be REPEATABLE READ. WP-09a part 2:
-- a reset request waiting for its backup (FU-33 (b) step 2) disables the skip rule, and the set records it.
CREATE OR REPLACE FUNCTION tfai_bk.begin(p_agent uuid, p_batch integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'pg_temp'
 SET "TimeZone" TO 'UTC'
AS $function$
DECLARE
  v_open uuid; v_check jsonb; v_limit bigint; v_head integer; v_db bigint; v_est bigint; v_digest jsonb; v_prev record;
  v_fpr text; v_schema integer; v_res jsonb; v_waiting boolean;
BEGIN
  IF current_setting('transaction_isolation') <> 'repeatable read' THEN RAISE EXCEPTION 'E-BK-ISOLATION'; END IF;
  IF p_batch IS NULL OR p_batch < 1 OR p_batch > 10000 THEN RAISE EXCEPTION 'E-BK-LIMIT: batch rows 1 to 10000'; END IF;
  -- R0 fence in SHARED mode first (global lock order backup, bk_agent, bk_run: docs/design/TFAI_Lock_Order.json):
  -- waits for maintenance, a migration or a restore (exclusive), never blocks business writers (shared)
  PERFORM pg_advisory_xact_lock_shared(public.tfai_backup_lock_key());
  PERFORM tfai_bk.agent_ok(p_agent);
  IF NOT pg_try_advisory_xact_lock(hashtextextended('tfai-bk-run', 0)) THEN RAISE EXCEPTION 'E-BK-BUSY'; END IF;
  SELECT set_id INTO v_open FROM tfai_bk.backup_set WHERE state IN ('MATERIALIZED', 'UPLOADING');
  IF FOUND THEN RAISE EXCEPTION 'E-BK-OPEN-SET: %', v_open; END IF;
  -- steps 3 and 4 come first: a COMPLETE set is re-verified in Drive and released before anything else, also on a
  -- night that will skip, so Neon holds the staged copy only until the next run
  SELECT set_id INTO v_open FROM tfai_bk.backup_set WHERE state = 'COMPLETE';
  IF FOUND THEN RAISE EXCEPTION 'E-BK-RELEASE-FIRST: %', v_open; END IF;
  v_check := tfai_bk.class_check();
  IF jsonb_array_length(v_check -> 'missing') > 0 OR jsonb_array_length(v_check -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v_check;
  END IF;
  SELECT fingerprint INTO v_fpr FROM tfai_bk.backup_key WHERE active;
  IF v_fpr IS NULL THEN RAISE EXCEPTION 'E-BK-NO-KEY: no backup public key is registered (Operator: tfai_bk key-register)'; END IF;
  -- The snapshot of this REPEATABLE READ transaction was taken when its first statement began, before the fence was
  -- granted. A schema change committed in between would be read through the new table definitions with the old
  -- snapshot (a table rewrite reads as empty: PostgreSQL "MVCC caveats"), so the night is refused and K4 retries.
  PERFORM tfai_bk.snapshot_check();
  -- FU-33 (b) step 2: reset requests past their deadline end first; one still waiting needs this night's set
  PERFORM public.tfai_reset_expire(NULL);
  v_waiting := EXISTS (SELECT 1 FROM public.tfai_reset_request q JOIN public.tfai_instance i ON i.id = 1
                        WHERE q.state = 'REQUESTED' AND q.instance_epoch IS NOT DISTINCT FROM i.instance_epoch);
  -- skip rule: nothing exported changed since the newest complete set, under the same key and schema
  v_digest := tfai_bk.data_digest();
  SELECT schema_head INTO v_schema FROM public.tfai_instance WHERE id = 1;
  SELECT set_id, data_sha256, key_fingerprint, schema_head INTO v_prev FROM tfai_bk.backup_set
   WHERE state IN ('COMPLETE', 'RELEASED') ORDER BY created_at DESC LIMIT 1;
  IF FOUND AND v_prev.data_sha256 = v_digest ->> 'data_sha256' AND v_prev.key_fingerprint = v_fpr
     AND v_prev.schema_head = v_schema AND NOT v_waiting THEN
    INSERT INTO tfai_bk.backup_run (agent_id, outcome, set_id, detail)
    VALUES (p_agent, 'SKIPPED_UNCHANGED', v_prev.set_id, jsonb_build_object('data_sha256', v_digest ->> 'data_sha256'));
    RETURN jsonb_build_object('outcome', 'SKIPPED_UNCHANGED', 'set_id', v_prev.set_id);
  END IF;
  -- staging left by an ABANDONED set is cleared; any other staged row is an inconsistency
  IF EXISTS (SELECT 1 FROM tfai_bk.backup_part p JOIN tfai_bk.backup_set s USING (set_id) WHERE s.state <> 'ABANDONED') THEN
    RAISE EXCEPTION 'E-BK-STAGING-NOT-EMPTY';
  END IF;
  IF EXISTS (SELECT 1 FROM tfai_bk.backup_part) THEN
    INSERT INTO tfai_bk.backup_run (agent_id, outcome, detail)
    SELECT p_agent, 'STAGING_CLEARED', jsonb_build_object('abandoned_sets', jsonb_agg(DISTINCT set_id)) FROM tfai_bk.backup_part;
    TRUNCATE tfai_bk.backup_part;
  END IF;
  -- capacity before materializing: database size now + estimate of one set must stay under the headroom
  SELECT storage_limit_bytes, headroom_pct INTO v_limit, v_head FROM tfai_bk.config WHERE id = 1;
  v_db := pg_database_size(current_database());
  SELECT coalesce(sum(pg_relation_size(c.oid)), 0) INTO v_est FROM pg_class c
   WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'r';
  IF v_db + v_est > v_limit * v_head / 100 THEN
    RAISE EXCEPTION 'E-BK-CAPACITY: database % bytes + set estimate % bytes > % %% of % bytes; newest complete set %',
      v_db, v_est, v_head, v_limit,
      coalesce((SELECT max(completed_at)::text FROM tfai_bk.backup_set WHERE state IN ('COMPLETE', 'RELEASED')), 'none');
  END IF;
  v_res := tfai_bk.materialize(p_agent, p_batch, v_digest);
  IF v_waiting THEN
    v_res := v_res || jsonb_build_object('reset_requests', tfai_bk.reset_backed_up((v_res ->> 'set_id')::uuid));
  END IF;
  RETURN v_res || jsonb_build_object('db_bytes_before', v_db, 'estimate_bytes', v_est);
END
$function$;

-- FU-7 / BDR §5 retention over the sets that are in the Owner's Drive (COMPLETE or RELEASED, not pruned), by their
-- creation time in UTC. A class keeps the newest set of each of its most recent periods that hold a set (14 days, 8 ISO
-- weeks, 12 months, 7 years): periods without a set never push a set out. Always kept: the newest set, the newest
-- RESTORE_VERIFIED set and (WP-09a part 2, FU-33 and NFR-013 (3)) every set that is the backup of a reset request
-- that is open or confirmed (RESET_BASIS). "prune" lists the sets in no class, oldest first, with the rule that
-- selected them; "authorized" marks a set whose pruning K3 authorized and whose trash step K4 has not reported yet.
CREATE OR REPLACE FUNCTION tfai_bk.retention()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'pg_temp'
 SET "TimeZone" TO 'UTC'
AS $function$
DECLARE v_fye text := tfai_bk.installation_year_end(); v_rule text; v jsonb;
BEGIN
  v_rule := 'OD-055: in no retention class (14 daily, 8 weekly, 12 monthly, 7 yearly by '
            || coalesce('fiscal year end ' || v_fye, 'calendar year') || ', UTC) and not protected';
  WITH s AS (
    SELECT b.set_id, b.created_at, b.manifest_sha256, b.restore_verified_at, b.prune_authorized_at,
           (b.created_at AT TIME ZONE 'UTC')::date AS d,
           EXISTS (SELECT 1 FROM public.tfai_reset_request q WHERE q.set_id = b.set_id
                      AND q.state IN ('BACKED_UP', 'VERIFIED', 'CONFIRMED')) AS reset_basis
      FROM tfai_bk.backup_set b WHERE b.state IN ('COMPLETE', 'RELEASED') AND b.pruned_at IS NULL),
  k AS (
    SELECT s.*, to_char(d, 'YYYY-MM-DD') AS kd, to_char(d, 'IYYY-IW') AS kw, to_char(d, 'YYYY-MM') AS km,
           CASE WHEN v_fye IS NULL THEN extract(year FROM d)::int ELSE tfai_bk.fiscal_year(d, v_fye) END AS ky
      FROM s),
  r AS (
    SELECT k.*,
           row_number() OVER (PARTITION BY kd ORDER BY created_at DESC, set_id) AS nd, dense_rank() OVER (ORDER BY kd DESC) AS rd,
           row_number() OVER (PARTITION BY kw ORDER BY created_at DESC, set_id) AS nw, dense_rank() OVER (ORDER BY kw DESC) AS rw,
           row_number() OVER (PARTITION BY km ORDER BY created_at DESC, set_id) AS nm, dense_rank() OVER (ORDER BY km DESC) AS rm,
           row_number() OVER (PARTITION BY ky ORDER BY created_at DESC, set_id) AS ny, dense_rank() OVER (ORDER BY ky DESC) AS ry,
           row_number() OVER (ORDER BY created_at DESC, set_id) AS newest,
           row_number() OVER (ORDER BY restore_verified_at IS NULL, created_at DESC, set_id) AS newest_rv
      FROM k),
  c AS (
    SELECT r.*, array_remove(ARRAY[
             CASE WHEN nd = 1 AND rd <= 14 THEN 'DAILY' END, CASE WHEN nw = 1 AND rw <= 8 THEN 'WEEKLY' END,
             CASE WHEN nm = 1 AND rm <= 12 THEN 'MONTHLY' END, CASE WHEN ny = 1 AND ry <= 7 THEN 'YEARLY' END,
             CASE WHEN newest = 1 THEN 'NEWEST_COMPLETE' END,
             CASE WHEN newest_rv = 1 AND restore_verified_at IS NOT NULL THEN 'NEWEST_RESTORE_VERIFIED' END,
             CASE WHEN reset_basis THEN 'RESET_BASIS' END], NULL) AS classes
      FROM r)
  SELECT jsonb_build_object(
           'policy', jsonb_build_object('daily', 14, 'weekly', 8, 'monthly', 12, 'yearly', 7, 'timezone', 'UTC',
                                        'year', coalesce('FISCAL ' || v_fye, 'CALENDAR')),
           'keep', coalesce(jsonb_agg(jsonb_build_object('set_id', set_id, 'created_at', created_at, 'classes', classes)
                                      ORDER BY created_at DESC, set_id) FILTER (WHERE cardinality(classes) > 0), '[]'),
           'prune', coalesce(jsonb_agg(jsonb_build_object('set_id', set_id, 'created_at', created_at,
                                                          'manifest_sha256', manifest_sha256, 'rule', v_rule,
                                                          'authorized', prune_authorized_at IS NOT NULL)
                                       ORDER BY created_at, set_id) FILTER (WHERE cardinality(classes) = 0), '[]'))
    INTO v FROM c;
  RETURN v;
END
$function$;

REVOKE ALL ON FUNCTION tfai_bk.audit_digest(uuid, bigint), tfai_bk.reset_digest(uuid, bigint),
  tfai_bk.digest_diff(jsonb, jsonb), tfai_bk.reset_ready(), tfai_bk.reset_stale(uuid), tfai_bk.reset_backed_up(uuid)
  FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tfai_bk.reset_ready(), tfai_bk.reset_stale(uuid) TO tfai_svc;
-- the Operator's verification compares the restored company with the snapshot
GRANT EXECUTE ON FUNCTION tfai_bk.digest_diff(jsonb, jsonb), tfai_bk.reset_digest(uuid, bigint) TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA tfai_bk FROM tfai_bk_owner;

-- ---------------------------------------------------------------------------- Operator functions (tfai_migrator)
-- The form of a restore verification record (review TFAI-RR-R1A-WP09A2-001, W9A2-REV-001): NULL when it is complete,
-- else why not. Its checks are exactly the read-back checks of tfai_recover (operations/recover.py read_back), each
-- once and as true or false, no other; its result is VERIFIED or FAILED; it names the restore target (database, attempt
-- number and the target's new instance epoch, which is not this installation's), the preparation, and a restore
-- section of the same set with the same data hash and company digests as the record. A record that fails here is
-- refused and the request waits for the record verify-company writes. K3 still cannot prove that the restore ran
-- (reading 37): these checks make a truncated, hand-made or inconsistent record fail closed.
CREATE FUNCTION tfai_bk.reset_record_problem(p_record jsonb) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $f$
  SELECT CASE
    WHEN jsonb_typeof(p_record -> 'checks') IS DISTINCT FROM 'object' THEN 'the record has no restore checks'
    WHEN (SELECT array_agg(k ORDER BY k COLLATE "C") FROM jsonb_object_keys(p_record -> 'checks') k)
         IS DISTINCT FROM ARRAY['agents_revoked', 'attempt_restored', 'connections_revoked',
                  'every_company_quarantined', 'excluded_tables_empty', 'forced_rls_as_before',
                  'foreign_keys_validated', 'instance_quarantined', 'invitations_expired',
                  'owner_sees_no_rows_under_forced_rls', 'schema_fingerprint_equal', 'sequences_not_behind_the_set',
                  'triggers_as_before']::text[]
      THEN 'the restore checks are not the read-back checks'
    WHEN EXISTS (SELECT 1 FROM jsonb_each(p_record -> 'checks') c WHERE jsonb_typeof(c.value) <> 'boolean')
      THEN 'a restore check is not true or false'
    WHEN (p_record ->> 'result') IS NULL OR (p_record ->> 'result') NOT IN ('VERIFIED', 'FAILED')
      THEN 'the record has no result'
    WHEN jsonb_typeof(p_record -> 'target') IS DISTINCT FROM 'object'
      OR jsonb_typeof(p_record -> 'target' -> 'database') IS DISTINCT FROM 'string'
      OR NOT coalesce(length(p_record -> 'target' ->> 'database') BETWEEN 1 AND 63, false)
      OR jsonb_typeof(p_record -> 'target' -> 'attempt_no') IS DISTINCT FROM 'number'
      OR NOT coalesce((p_record -> 'target' ->> 'attempt_no') ~ '^[1-9][0-9]{0,8}$', false)
      OR NOT coalesce((p_record -> 'target' ->> 'instance_epoch')
                      ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', false)
      THEN 'the record names no restore target'
    WHEN (p_record -> 'target' ->> 'instance_epoch') IN (SELECT i.instance_epoch::text FROM public.tfai_instance i)
      THEN 'the record''s target is this installation'
    WHEN jsonb_typeof(p_record -> 'prepared') IS DISTINCT FROM 'object' THEN 'the record has no restore preparation'
    WHEN jsonb_typeof(p_record -> 'restore') IS DISTINCT FROM 'object'
      OR (p_record -> 'restore' ->> 'format') IS DISTINCT FROM 'TFAI-BACKUP-3'
      OR (p_record -> 'restore' ->> 'set_id') IS DISTINCT FROM (p_record ->> 'set_id')
      OR (p_record -> 'restore' ->> 'data_sha256') IS DISTINCT FROM (p_record ->> 'data_sha256')
      OR (p_record -> 'restore' -> 'company_digests') IS DISTINCT FROM (p_record -> 'company_digests')
      THEN 'the record''s restore section is not the restore it reports'
  END
$f$;
REVOKE ALL ON FUNCTION tfai_bk.reset_record_problem(jsonb) FROM PUBLIC;

-- Step 3: the restore verification record of tfai_recover verify-company (TFAI-RESTORE-VERIFICATION-1) for one
-- request. A record that cannot be this request's (another format, set or company, or a set not yet in Drive) is
-- refused and changes nothing. A record of this set and company that is not a clean, equal restore aborts the request
-- (ABORTED_BACKUP_UNVERIFIED): a failed check, another manifest, installation or data hash, or any recorded table
-- missing or different. Otherwise the request is VERIFIED and the set RESTORE_VERIFIED.
CREATE FUNCTION tfai_bk.reset_verify(p_request uuid, p_record jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE
  r public.tfai_reset_request; s record; v_comp jsonb; v_bad jsonb; v_why text; v_now timestamptz := public.tfai_clock();
  v_res jsonb; v_form text;
BEGIN
  PERFORM public.tfai_reset_expire(NULL);
  SELECT * INTO r FROM public.tfai_reset_request WHERE request_id = p_request FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-NOT-FOUND'); END IF;
  IF r.state <> 'BACKED_UP' THEN RETURN jsonb_build_object('ok', false, 'code', 'E-RESET-STATE', 'state', r.state); END IF;
  IF jsonb_typeof(p_record) IS DISTINCT FROM 'object'
     OR (p_record ->> 'format') IS DISTINCT FROM 'TFAI-RESTORE-VERIFICATION-1' THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-BK-FORMAT');
  END IF;
  IF (p_record ->> 'set_id') IS DISTINCT FROM r.set_id::text THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-RESET-VERIFY-SET', 'set_id', r.set_id);
  END IF;
  v_comp := p_record -> 'company_digests' -> (r.subject_company::text);
  IF jsonb_typeof(v_comp) IS DISTINCT FROM 'object' THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-RESET-VERIFY-COMPANY', 'company_id', r.subject_company);
  END IF;
  v_form := tfai_bk.reset_record_problem(p_record);
  IF v_form IS NOT NULL THEN  -- W9A2-REV-001: an incomplete record is refused; the request waits
    RETURN jsonb_build_object('ok', false, 'code', 'E-RESET-VERIFY-RECORD', 'reason', v_form);
  END IF;
  SELECT b.state, b.manifest_sha256, b.data_sha256, b.manifest -> 'instance' ->> 'instance_uid' AS uid INTO s
    FROM tfai_bk.backup_set b WHERE b.set_id = r.set_id;
  IF s.state IS NULL OR s.state NOT IN ('COMPLETE', 'RELEASED') THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-RESET-SET-NOT-IN-DRIVE', 'set_state', s.state);
  END IF;
  v_bad := tfai_bk.digest_diff(r.snapshot, v_comp);
  v_why := CASE
    WHEN (p_record ->> 'result') IS DISTINCT FROM 'VERIFIED' THEN 'the restore was not verified'
    WHEN EXISTS (SELECT 1 FROM jsonb_each(p_record -> 'checks') c WHERE c.value IS DISTINCT FROM 'true'::jsonb)
      THEN 'a restore check failed'
    WHEN (p_record ->> 'manifest_sha256') IS DISTINCT FROM s.manifest_sha256 THEN 'the restored manifest is not the set''s'
    WHEN (p_record ->> 'source_instance_uid') IS DISTINCT FROM s.uid THEN 'the restored set is of another installation'
    WHEN (p_record ->> 'data_sha256') IS DISTINCT FROM s.data_sha256 THEN 'the restored rows are not the set''s'
    WHEN jsonb_array_length(v_bad) > 0 THEN 'the restored company differs from the snapshot'
  END;
  IF v_why IS NOT NULL THEN
    UPDATE public.tfai_reset_request SET state = 'ABORTED_BACKUP_UNVERIFIED', closed_at = v_now,
           detail = detail || jsonb_build_object('code', 'E-RESET-VERIFY-MISMATCH', 'reason', v_why, 'tables', v_bad)
     WHERE request_id = p_request;
    v_res := jsonb_build_object('ok', false, 'code', 'E-RESET-VERIFY-MISMATCH', 'reason', v_why, 'tables', v_bad,
                                'state', 'ABORTED_BACKUP_UNVERIFIED');
  ELSE
    UPDATE public.tfai_reset_request SET state = 'VERIFIED', verification = p_record,
           verification_sha256 = encode(sha256(convert_to(p_record::text, 'UTF8')), 'hex'), verified_at = v_now
     WHERE request_id = p_request;
    UPDATE tfai_bk.backup_set SET restore_verified_at = coalesce(restore_verified_at, v_now) WHERE set_id = r.set_id;
    v_res := jsonb_build_object('ok', true, 'state', 'VERIFIED', 'set_id', r.set_id,
                                'verification_sha256', encode(sha256(convert_to(p_record::text, 'UTF8')), 'hex'));
  END IF;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, NULL, 'OPERATOR', 'RESET_VERIFY', 'reset_request:' || p_request, v_res);
  RETURN v_res || jsonb_build_object('request_id', p_request);
END
$f$;

-- Step 3: a backup or recovery failure found by the Operator (a decryption error such as a wrong key, a damaged part,
-- a failed restore) aborts a request that waits for its backup or its verification.
CREATE FUNCTION tfai_bk.reset_abort(p_request uuid, p_code text, p_reason text) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE
  r public.tfai_reset_request;
  v_code text := CASE WHEN p_code ~ '^E-[A-Z0-9-]{2,60}$' THEN p_code ELSE 'E-RESET-ABORTED' END;
  v_res jsonb;
BEGIN
  PERFORM public.tfai_reset_expire(NULL);
  SELECT * INTO r FROM public.tfai_reset_request WHERE request_id = p_request FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'code', 'E-NOT-FOUND'); END IF;
  IF r.state NOT IN ('REQUESTED', 'BACKED_UP') THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-RESET-STATE', 'state', r.state);
  END IF;
  UPDATE public.tfai_reset_request SET state = 'ABORTED_BACKUP_UNVERIFIED', closed_at = public.tfai_clock(),
         detail = detail || jsonb_build_object('code', v_code, 'reason', left(coalesce(p_reason, ''), 300), 'by', 'OPERATOR')
   WHERE request_id = p_request;
  v_res := jsonb_build_object('ok', true, 'state', 'ABORTED_BACKUP_UNVERIFIED', 'code', v_code);
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, NULL, 'OPERATOR', 'RESET_ABORTED', 'reset_request:' || p_request, v_res);
  RETURN v_res || jsonb_build_object('request_id', p_request);
END
$f$;
REVOKE ALL ON FUNCTION tfai_bk.reset_verify(uuid, jsonb), tfai_bk.reset_abort(uuid, text, text) FROM PUBLIC;

-- ---------------------------------------------------------------------------- tool catalogue
-- The reset tools run while their company is frozen (while_frozen); the request and the confirmation lock the company
-- row themselves (locks_company). No description names a deletion verb (T05-09).
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description, while_frozen) VALUES
  ('reset_request', 'tfai_tool_reset_request', 'DENY_RESET_REQUEST', NULL, NULL, false, 'RESET_COMPANY', true, false,
   '{action,scope,basis}',
   'Start a reset, archive or deletion request for the selected company (scope COMPANY only; web app with a sign-in '
   || 'of the last five minutes). The company is frozen for changes until the request ends; the next nightly backup '
   || 'records its snapshot.', true),
  ('reset_status', 'tfai_tool_reset_status', 'DENY_RESET_READ', NULL, NULL, true, 'RESET_COMPANY', false, false, '{}',
   'The company''s reset, archive and deletion requests: state, backup set, restore verification, preview and '
   || 'deadlines.', true),
  ('reset_preview', 'tfai_tool_reset_preview', 'DENY_RESET_PREVIEW', 'reset_request', 'request_id', false,
   'RESET_COMPANY', false, false, '{request_id}',
   'After the restore verification: the row counts per table and class that the request concerns, from the verified '
   || 'backup snapshot. The confirmation names this preview within 15 minutes.', true),
  ('reset_confirm', 'tfai_tool_reset_confirm', 'DENY_RESET_CONFIRM', 'reset_request', 'request_id', false,
   'RESET_COMPANY', true, false, '{request_id,set_id,preview_sha256,typed_name,confirm}',
   'Second confirmation of a verified request: the company''s legal name typed exactly, the backup set and preview '
   || 'hash, and a sign-in of the last five minutes; the company''s data is compared with the snapshot first. In this '
   || 'build the request ends here and nothing is cleared.', true),
  ('reset_cancel', 'tfai_tool_reset_cancel', 'DENY_RESET_CANCEL', 'reset_request', 'request_id', false,
   'RESET_COMPANY', false, false, '{request_id}',
   'Cancel an open reset, archive or deletion request of the company; the company is no longer frozen.', true);

-- Install check (BDR §9): the class list covers exactly the release's public tables.
DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;

-- ---------------------------------------------------------------------------- schema head 9
-- The tool catalogue changed (five reset tools) and the call contract refuses writes to a frozen company: a Worker
-- build is tested against head 9 (wrangler.toml).
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 9;
UPDATE public.tfai_instance SET schema_head = 9;
