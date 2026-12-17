-- WP-09a part 2, increment D3 (FSD 1.0 FU-33 (b) steps 3 and 7, (c); FU-11 item 0 status view; FU-7; OPS-015,
-- OPS-016, OPS-013). The records of a reset, archive or deletion request outside K3:
--   * the readable copy (FU-33 (b): "the ZIP is still written beside the set as a readable copy"): the Operator's
--     tfai_recover verify-company --reset-request writes the company's rows from the decrypted, restore-verified set in
--     the R0 full_export layout as <set>.<company>.readable.zip beside the set's folder, and its name, size and SHA-256
--     are part of the restore verification record. K3 verifies a request only with that copy named
--     (E-RESET-VERIFY-COPY: the record is refused and the request waits); the reset log and the status show it. The
--     copy is never a recovery basis (Annex A §7.7);
--   * the Daily Log copy of the reset log (step 7): when a request ends (confirmed, cancelled or aborted), the same
--     transaction queues one Daily Log entry composed by K3 (time, company, action, scope, user, outcome, backup set and
--     its Drive location, manifest hash, restore verification record, readable copy, counts cleared). The Daily Log is
--     a Google Doc in the Owner's Drive: K4, the backup agent in the Owner's Google account, appends the entry and
--     acknowledges it through two signed tools (agent_daily_log_next, agent_daily_log_ack). Until then the entry waits
--     and the status view shows it. The queue is append-only: an entry is never changed or removed; only its
--     acknowledgement (time and agent) is set, once, by the backup layer;
--   * the status view (FU-11 item 0: "backup sets with their verification state, and the reset log"): the read-only
--     tool backup_status lists the installation's backup sets (to the Owner of a company) and the reset log of the
--     user's own requests with each request's Daily Log entry, the requests of deleted companies included.
-- Executed by tfai_migrator: tables owned by tfai_migrator; product functions owned by tfai_svc; tfai_bk definers owned
-- by tfai_bk_owner; Operator functions owned by tfai_migrator.

-- ---------------------------------------------------------------------------- the Daily Log queue
-- One entry per reset log row that ends a request. Global, no row level security: like the reset log it outlives the
-- company it describes. A business-history table: every backup set carries it.
CREATE TABLE public.tfai_daily_log_queue (
  entry_no bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  queued_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  source text NOT NULL CHECK (source = 'RESET_LOG'),
  log_no bigint NOT NULL UNIQUE,
  request_id uuid NOT NULL,
  subject_company uuid NOT NULL,
  user_id bigint NOT NULL,
  entry text NOT NULL CHECK (length(entry) > 0),
  entry_sha256 text NOT NULL,
  appended_at timestamptz,
  appended_by uuid,
  CHECK (entry_sha256 = encode(sha256(convert_to(entry, 'UTF8')), 'hex')),
  CHECK ((appended_at IS NULL) = (appended_by IS NULL))
);
CREATE INDEX tfai_daily_log_queue_pending ON public.tfai_daily_log_queue (entry_no) WHERE appended_at IS NULL;
CREATE INDEX tfai_daily_log_queue_request ON public.tfai_daily_log_queue (request_id);
REVOKE ALL ON public.tfai_daily_log_queue FROM PUBLIC;
GRANT SELECT, INSERT ON public.tfai_daily_log_queue TO tfai_svc;
GRANT SELECT, UPDATE (appended_at, appended_by) ON public.tfai_daily_log_queue TO tfai_bk_owner;

-- BDR §9: exported with every set
INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES ('tfai_daily_log_queue', 'BUSINESS_HISTORY', NULL);

-- ---------------------------------------------------------------------------- product functions (tfai_svc)
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- Append-only, also against the table owner: the one change is the acknowledgement of K4 (appended_at and appended_by
-- set once, nothing else), written by the backup layer (tfai_bk.daily_log_ack). SECURITY INVOKER: current_user is the
-- role that writes.
CREATE FUNCTION public.tfai_daily_log_queue_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF TG_OP = 'UPDATE' AND current_user = 'tfai_bk_owner' AND OLD.appended_at IS NULL AND NEW.appended_at IS NOT NULL
     AND (NEW.entry_no, NEW.queued_at, NEW.source, NEW.log_no, NEW.request_id, NEW.subject_company, NEW.user_id,
          NEW.entry, NEW.entry_sha256)
         IS NOT DISTINCT FROM (OLD.entry_no, OLD.queued_at, OLD.source, OLD.log_no, OLD.request_id, OLD.subject_company,
                               OLD.user_id, OLD.entry, OLD.entry_sha256) THEN
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'E-DAILY-LOG-APPEND-ONLY' USING ERRCODE = 'TFA01';
END
$fn$;

-- The Daily Log entry of a request that has ended (FU-33 (b) step 7): plain text, times in UTC. It names the request,
-- the company, the action and scope, the user, the outcome, the backup set and its Drive location, the manifest hash,
-- the restore verification record, the readable copy and what was cleared.
CREATE FUNCTION public.tfai_daily_log_entry(r public.tfai_reset_request) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT concat_ws(E'\n',
    format('%s UTC. %s of the company "%s" (%s), scope %s: %s.',
           to_char(coalesce(r.closed_at, r.requested_at) AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI:SS'),
           CASE r.action WHEN 'RESET' THEN 'Reset' WHEN 'ARCHIVE' THEN 'Archive' ELSE 'Deletion' END,
           r.legal_name, r.subject_company, r.scope,
           CASE r.state WHEN 'CONFIRMED' THEN 'done (CONFIRMED)'
                        WHEN 'CANCELLED' THEN 'cancelled (CANCELLED)'
                        WHEN 'ABORTED_STALE' THEN 'stopped, the company changed after the backup (ABORTED_STALE)'
                        ELSE 'stopped, the backup was not verified in time or did not verify (' || r.state || ')' END),
    format('Request %s, made %s UTC by user %s.', r.request_id,
           to_char(r.requested_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI:SS'), r.user_id),
    CASE WHEN r.set_id IS NULL THEN 'No backup set was made for it.'
         ELSE format('Backup set %s, Google Drive TFAI-Backups/%s/%s.', r.set_id, r.set_id,
                     CASE WHEN r.verification ->> 'manifest_sha256' IS NOT NULL
                          THEN ', manifest SHA-256 ' || (r.verification ->> 'manifest_sha256') ELSE '' END) END,
    CASE WHEN r.verification_sha256 IS NOT NULL
         THEN format('Restore verification record SHA-256 %s, verified %s UTC.', r.verification_sha256,
                     to_char(r.verified_at AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI:SS'))
         WHEN r.set_id IS NOT NULL THEN 'The backup set was not restore-verified.' END,
    CASE WHEN r.verification -> 'readable_copy' ->> 'file' IS NOT NULL
         THEN format('Readable copy Google Drive TFAI-Backups/%s, SHA-256 %s.',
                     r.verification -> 'readable_copy' ->> 'file', r.verification -> 'readable_copy' ->> 'sha256') END,
    CASE WHEN r.state = 'CONFIRMED' AND r.action = 'ARCHIVE'
           THEN 'Nothing was cleared; the company is archived: read-only and listed only on request.'
         WHEN r.state = 'CONFIRMED'
           THEN format('Cleared %s rows%s; %s', coalesce(r.detail ->> 'cleared_total', '0'),
                       coalesce(' (' || (SELECT string_agg(format('%s %s', c.key, c.value), ', ' ORDER BY c.key COLLATE "C")
                                           FROM jsonb_each_text(r.preview -> 'clears') c) || ')', ''),
                       CASE WHEN r.action = 'DELETE' THEN 'the company is deleted and kept only as a tombstone.'
                            ELSE 'the company and the user''s access stay, as a new empty company.' END)
         ELSE format('Nothing was cleared. %s', concat_ws(' ', r.detail ->> 'code', r.detail ->> 'reason')) END,
    'The reset log in TaxFinanceAI keeps every step of this request.')
$fn$;

-- Step 7 as in increment D2, the verification step and the end of the request also naming the readable copy; the row
-- that ends a request queues its Daily Log entry in the same transaction.
CREATE OR REPLACE FUNCTION public.tfai_reset_log_step() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_step text;
  v_log bigint;
  v_entry text;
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
            'readable_copy', CASE WHEN v_step IN ('VERIFIED', 'CONFIRMED')
                                  THEN public.tfai_reset_copy_json(NEW.verification -> 'readable_copy') END,
            'preview_sha256', CASE WHEN v_step IN ('PREVIEWED', 'CONFIRMED') THEN NEW.preview_sha256 END,
            'counts', CASE WHEN v_step IN ('PREVIEWED', 'CONFIRMED') THEN NEW.preview -> 'classes' END,
            'cleared', CASE WHEN v_step = 'CONFIRMED' THEN NEW.detail -> 'cleared' END,
            'cleared_rows', CASE WHEN v_step = 'CONFIRMED' THEN NEW.detail -> 'cleared_rows' END,
            'cleared_total', CASE WHEN v_step = 'CONFIRMED' THEN NEW.detail -> 'cleared_total' END,
            'company_state', CASE WHEN v_step = 'CONFIRMED' THEN NEW.detail -> 'company_state' END,
            'archived', CASE WHEN v_step = 'CONFIRMED' THEN NEW.detail -> 'archived' END)))
  RETURNING log_no INTO v_log;
  IF v_step IN ('CONFIRMED', 'CANCELLED', 'ABORTED_BACKUP_UNVERIFIED', 'ABORTED_STALE') THEN
    v_entry := public.tfai_daily_log_entry(NEW);
    INSERT INTO public.tfai_daily_log_queue (source, log_no, request_id, subject_company, user_id, entry, entry_sha256)
    VALUES ('RESET_LOG', v_log, NEW.request_id, NEW.subject_company, NEW.user_id, v_entry,
            encode(sha256(convert_to(v_entry, 'UTF8')), 'hex'));
  END IF;
  RETURN NULL;
END
$fn$;

-- The readable copy as the status and the log show it (the fields K3 checked in tfai_bk.reset_verify)
CREATE FUNCTION public.tfai_reset_copy_json(p jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN jsonb_typeof(p) = 'object' THEN jsonb_strip_nulls(jsonb_build_object(
           'file', p ->> 'file', 'location', 'TFAI-Backups/' || (p ->> 'file'), 'sha256', p ->> 'sha256',
           'bytes', p -> 'bytes', 'tables', p -> 'tables', 'rows', p -> 'rows')) END
$fn$;

-- A request as the tools show it (increment D1), with its readable copy and its Daily Log entry
CREATE OR REPLACE FUNCTION public.tfai_reset_json(p_request uuid) RETURNS jsonb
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
           'readable_copy', public.tfai_reset_copy_json(r.verification -> 'readable_copy'),
           'preview_sha256', r.preview_sha256, 'preview_at', r.preview_at,
           'confirm_by', CASE WHEN r.state = 'VERIFIED' THEN r.preview_at + interval '15 minutes' END,
           'confirmed_at', r.confirmed_at, 'closed_at', r.closed_at,
           'overdue', CASE WHEN r.state = 'REQUESTED' THEN public.tfai_clock() > r.requested_at + interval '24 hours'
                           WHEN r.state = 'BACKED_UP' THEN public.tfai_clock() > r.backed_up_at + interval '24 hours' END,
           'code', r.detail ->> 'code', 'reason', r.detail ->> 'reason', 'tables', r.detail -> 'tables',
           'cleared', r.detail -> 'cleared', 'cleared_total', r.detail -> 'cleared_total',
           'daily_log', (SELECT jsonb_strip_nulls(jsonb_build_object('entry_no', q.entry_no, 'queued_at', q.queued_at,
                                                                      'appended_at', q.appended_at))
                           FROM public.tfai_daily_log_queue q WHERE q.request_id = r.request_id
                          ORDER BY q.entry_no DESC LIMIT 1)))
    FROM public.tfai_reset_request r WHERE r.request_id = p_request
$fn$;

-- The status view (FU-11 item 0; FU-7, FU-33): the installation's backup sets with their state and restore
-- verification (shown to the Owner of a company: the installation's one user), and the reset log of the user's own
-- requests with each request's Daily Log entry, the requests of a deleted company included.
CREATE FUNCTION public.tfai_backup_status_json() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_uid bigint := public.tfai_ctx_user_id();
  v_owner boolean;
BEGIN
  v_owner := EXISTS (SELECT 1 FROM public.tfai_membership m
                      WHERE m.user_id = v_uid AND m.status = 'ACTIVE' AND m.role = 'OWNER');
  RETURN jsonb_build_object(
    'sets', CASE WHEN v_owner THEN tfai_bk.status_sets() ELSE '[]'::jsonb END,
    'reset_log', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                    'log_no', l.log_no, 'at', l.at, 'request_id', l.request_id, 'company_id', l.subject_company,
                    'legal_name', l.legal_name, 'action', l.action, 'scope', l.scope, 'step', l.step, 'set_id', l.set_id,
                    'drive_location', l.drive_location, 'manifest_sha256', l.manifest_sha256,
                    'verification_sha256', l.verification_sha256, 'detail', l.detail)) ORDER BY l.log_no DESC), '[]')
                    FROM (SELECT * FROM public.tfai_reset_log WHERE user_id = v_uid
                           ORDER BY log_no DESC LIMIT 100) l),
    'daily_log', jsonb_build_object(
      'pending', (SELECT count(*) FROM public.tfai_daily_log_queue WHERE user_id = v_uid AND appended_at IS NULL),
      'appended', (SELECT count(*) FROM public.tfai_daily_log_queue WHERE user_id = v_uid AND appended_at IS NOT NULL),
      'entries', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                    'entry_no', q.entry_no, 'queued_at', q.queued_at, 'request_id', q.request_id,
                    'company_id', q.subject_company, 'log_no', q.log_no, 'appended_at', q.appended_at,
                    'entry', q.entry)) ORDER BY q.entry_no DESC), '[]')
                    FROM (SELECT * FROM public.tfai_daily_log_queue WHERE user_id = v_uid
                           ORDER BY entry_no DESC LIMIT 20) q)));
END
$fn$;

-- The tool (no company: the user's own view; the definer function above reads only the user's rows)
CREATE FUNCTION public.tfai_tool_backup_status(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_backup_status_json()
$fn$;

-- The web channel's tool list (REV-024 entry point): increment D1's list plus the status view's backup_status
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
  -- WP-09a (FU-33, S12): the reset, archive and deletion requests of the selected company; the status view's backups
  -- and reset log (backup_status)
  IF coalesce(p_tool, '') NOT IN ('company_list', 'proposal_list', 'proposal_get', 'proposal_decide',
                                  'settings_get', 'settings_submit', 'settings_confirm', 'skill_list', 'skill_delta',
                                  'skill_activate', 'workpaper_template_list', 'workpaper_template_activate',
                                  'reset_request', 'reset_status', 'reset_preview', 'reset_confirm', 'reset_cancel',
                                  'backup_status') THEN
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

REVOKE ALL ON FUNCTION public.tfai_daily_log_queue_guard(), public.tfai_daily_log_entry(public.tfai_reset_request),
  public.tfai_reset_copy_json(jsonb), public.tfai_backup_status_json(), public.tfai_tool_backup_status(jsonb) FROM PUBLIC;
-- the web channel calls the tool as tfai_app (tfai_api_call), as the reset tools of increment D1
GRANT EXECUTE ON FUNCTION public.tfai_backup_status_json(), public.tfai_tool_backup_status(jsonb) TO tfai_app;
-- the Operator's restore verification (tfai_bk.reset_verify, as tfai_migrator) shows the copy as the status does
GRANT EXECUTE ON FUNCTION public.tfai_reset_copy_json(jsonb) TO tfai_migrator;
-- the table owner creates the queue's triggers below
GRANT EXECUTE ON FUNCTION public.tfai_daily_log_queue_guard() TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

CREATE TRIGGER tfai_daily_log_queue_append_only BEFORE UPDATE OR DELETE ON public.tfai_daily_log_queue
  FOR EACH ROW EXECUTE FUNCTION public.tfai_daily_log_queue_guard();
CREATE TRIGGER tfai_daily_log_queue_no_truncate BEFORE TRUNCATE ON public.tfai_daily_log_queue
  FOR EACH STATEMENT EXECUTE FUNCTION public.tfai_daily_log_queue_guard();

SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_daily_log_queue_guard() FROM tfai_migrator;
RESET ROLE;

-- ---------------------------------------------------------------------------- backup layer (tfai_bk_owner)
GRANT CREATE ON SCHEMA tfai_bk TO tfai_bk_owner;
SET LOCAL ROLE tfai_bk_owner;

-- The status view's backup sets: the newest 30, pruned ones included (FU-7: each pruning is listed); a set whose
-- pruning is authorized but not yet confirmed by the agent shows prune_authorized_at without pruned_at
CREATE FUNCTION tfai_bk.status_sets() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'set_id', s.set_id, 'state', s.state, 'created_at', s.created_at, 'completed_at', s.completed_at,
           'drive_verified_at', s.drive_verified_at, 'released_at', s.released_at, 'abandoned_at', s.abandoned_at,
           'restore_verified_at', s.restore_verified_at, 'prune_authorized_at', s.prune_authorized_at,
           'pruned_at', s.pruned_at, 'cipher_bytes', s.cipher_bytes,
           'manifest_sha256', s.manifest_sha256, 'drive_location', 'TFAI-Backups/' || s.set_id || '/'))
           ORDER BY s.created_at DESC, s.set_id), '[]'::jsonb)
    FROM (SELECT * FROM tfai_bk.backup_set ORDER BY created_at DESC, set_id LIMIT 30) s
$f$;

-- K4's next Daily Log entries, oldest first, with the marker line K4 writes before each (it finds an entry already
-- appended by its marker, so a repeated night appends nothing twice).
CREATE FUNCTION tfai_bk.daily_log_next(p_agent uuid, p_limit integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
BEGIN
  PERFORM tfai_bk.agent_ok(p_agent);
  RETURN jsonb_build_object(
    'entries', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                  'entry_no', q.entry_no, 'marker', format('[TFAI reset log, Daily Log entry %s, %s]', q.entry_no,
                                                          left(q.entry_sha256, 16)),
                  'entry', q.entry, 'entry_sha256', q.entry_sha256) ORDER BY q.entry_no), '[]')
                  FROM (SELECT * FROM public.tfai_daily_log_queue WHERE appended_at IS NULL
                         ORDER BY entry_no LIMIT p_limit) q),
    'pending', (SELECT count(*) FROM public.tfai_daily_log_queue WHERE appended_at IS NULL));
END
$f$;

-- K4 has appended one entry: its text hash must be the entry's. A second acknowledgement changes nothing.
CREATE FUNCTION tfai_bk.daily_log_ack(p_agent uuid, p_entry bigint, p_sha256 text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE q public.tfai_daily_log_queue; v_now timestamptz := public.tfai_clock();
BEGIN
  PERFORM tfai_bk.agent_ok(p_agent);
  SELECT * INTO q FROM public.tfai_daily_log_queue WHERE entry_no = p_entry FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-DAILY-LOG-UNKNOWN: no Daily Log entry %', p_entry;
  END IF;
  IF q.entry_sha256 IS DISTINCT FROM p_sha256 THEN
    RAISE EXCEPTION 'E-DAILY-LOG-MISMATCH: the acknowledged text is not entry %', p_entry;
  END IF;
  IF q.appended_at IS NOT NULL THEN
    RETURN jsonb_build_object('outcome', 'ALREADY_APPENDED', 'entry_no', q.entry_no, 'appended_at', q.appended_at);
  END IF;
  UPDATE public.tfai_daily_log_queue SET appended_at = v_now, appended_by = p_agent WHERE entry_no = p_entry;
  RETURN jsonb_build_object('outcome', 'APPENDED', 'entry_no', q.entry_no, 'appended_at', v_now);
END
$f$;

-- The argument shapes of the eight tools (increment C's six and the two Daily Log tools; strict: no other key)
CREATE OR REPLACE FUNCTION tfai_bk.agent_args_ok(p_method text, p_body text) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE b jsonb; v_allowed text[];
BEGIN
  IF p_body IS NULL THEN RETURN false; END IF;
  BEGIN
    b := p_body::jsonb;
  EXCEPTION WHEN invalid_text_representation OR untranslatable_character OR character_not_in_repertoire THEN
    RETURN false;
  END;
  IF jsonb_typeof(b) IS DISTINCT FROM 'object' THEN RETURN false; END IF;
  v_allowed := CASE p_method
    WHEN 'agent_backup_begin' THEN ARRAY['company_id', 'batch']
    WHEN 'agent_backup_part' THEN ARRAY['company_id', 'set_id', 'table', 'part_no']
    WHEN 'agent_backup_manifest' THEN ARRAY['company_id', 'set_id']
    WHEN 'agent_backup_complete' THEN ARRAY['company_id', 'set_id', 'report']
    WHEN 'agent_backup_release' THEN ARRAY['company_id', 'set_id', 'drive']
    WHEN 'agent_backup_prune' THEN ARRAY['company_id', 'set_id', 'manifest_sha256', 'trashed']
    WHEN 'agent_daily_log_next' THEN ARRAY['company_id', 'limit']
    WHEN 'agent_daily_log_ack' THEN ARRAY['company_id', 'entry_no', 'entry_sha256'] END;
  IF v_allowed IS NULL OR EXISTS (SELECT 1 FROM jsonb_object_keys(b) k WHERE k <> ALL (v_allowed)) THEN
    RETURN false;
  END IF;
  IF p_method = 'agent_backup_begin' THEN
    RETURN tfai_bk.json_int(b -> 'batch');
  ELSIF p_method = 'agent_backup_part' THEN
    RETURN tfai_bk.json_uuid(b -> 'set_id') AND jsonb_typeof(b -> 'table') IS NOT DISTINCT FROM 'string'
           AND coalesce((b ->> 'table') ~ '^[a-z_][a-z0-9_]{0,62}$', false) AND tfai_bk.json_int(b -> 'part_no');
  ELSIF p_method = 'agent_backup_manifest' THEN
    RETURN jsonb_typeof(b -> 'set_id') IS NOT DISTINCT FROM 'null' OR tfai_bk.json_uuid(b -> 'set_id');
  ELSIF p_method = 'agent_backup_complete' THEN
    RETURN tfai_bk.json_uuid(b -> 'set_id') AND jsonb_typeof(b -> 'report') IS NOT DISTINCT FROM 'object';
  ELSIF p_method = 'agent_backup_prune' THEN
    -- "trashed", when present, is true: K4 reports that it moved the authorized set's folder to the Drive trash
    RETURN tfai_bk.json_uuid(b -> 'set_id') AND jsonb_typeof(b -> 'manifest_sha256') IS NOT DISTINCT FROM 'string'
           AND coalesce((b ->> 'manifest_sha256') ~ '^[0-9a-f]{64}$', false)
           AND coalesce(b -> 'trashed', 'true'::jsonb) = 'true'::jsonb;
  ELSIF p_method = 'agent_daily_log_next' THEN
    RETURN CASE WHEN tfai_bk.json_int(b -> 'limit') THEN (b ->> 'limit')::integer BETWEEN 1 AND 50 ELSE false END;
  ELSIF p_method = 'agent_daily_log_ack' THEN
    RETURN tfai_bk.json_int(b -> 'entry_no') AND jsonb_typeof(b -> 'entry_sha256') IS NOT DISTINCT FROM 'string'
           AND coalesce((b ->> 'entry_sha256') ~ '^[0-9a-f]{64}$', false);
  ELSE
    RETURN tfai_bk.json_uuid(b -> 'set_id') AND jsonb_typeof(b -> 'drive') IS NOT DISTINCT FROM 'object';
  END IF;
END
$f$;

-- One signed tool call (increment C), with the two Daily Log tools
CREATE OR REPLACE FUNCTION tfai_bk.agent_entry(p_method text, p_binding jsonb, p_env jsonb, p_body text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET TimeZone = 'UTC'
AS $f$
DECLARE v_chk jsonb; v_agent uuid; b jsonb; v_res jsonb; v_c bytea; v_msg text; v_code text;
BEGIN
  v_chk := public.tfai_agent_check(p_binding, p_method, 'INSTALLATION', p_env, p_body,
                                   tfai_bk.agent_args_ok(p_method, p_body));
  IF (v_chk ->> 'ok') IS DISTINCT FROM 'true' THEN RETURN v_chk; END IF;
  v_agent := (v_chk ->> 'agent_id')::uuid;
  b := v_chk -> 'body';
  IF p_method = 'agent_backup_begin' THEN PERFORM tfai_bk.abandon_revoked(v_agent); END IF;
  BEGIN
    IF p_method = 'agent_backup_begin' THEN
      v_res := tfai_bk.begin(v_agent, (b ->> 'batch')::integer);
    ELSIF p_method = 'agent_backup_part' THEN
      v_c := tfai_bk.part(v_agent, (b ->> 'set_id')::uuid, b ->> 'table', (b ->> 'part_no')::integer);
      v_res := jsonb_build_object('set_id', b ->> 'set_id', 'table', b ->> 'table', 'part_no', (b ->> 'part_no')::integer,
                                  'cipher_sha256', encode(sha256(v_c), 'hex'),
                                  'cipher_b64', translate(encode(v_c, 'base64'), E'\n', ''));
    ELSIF p_method = 'agent_backup_manifest' THEN
      IF jsonb_typeof(b -> 'set_id') = 'string' THEN
        v_res := jsonb_build_object('set_id', b ->> 'set_id',
                                    'manifest_text', tfai_bk.manifest(v_agent, (b ->> 'set_id')::uuid));
      ELSE
        v_res := tfai_bk.staged(v_agent);
      END IF;
    ELSIF p_method = 'agent_backup_complete' THEN
      v_res := jsonb_build_object('outcome', tfai_bk.complete(v_agent, (b ->> 'set_id')::uuid, b -> 'report'));
    ELSIF p_method = 'agent_backup_release' THEN
      v_res := jsonb_build_object('outcome', tfai_bk.release(v_agent, (b ->> 'set_id')::uuid, b -> 'drive'));
    ELSIF p_method = 'agent_backup_prune' THEN
      v_res := jsonb_build_object('outcome', tfai_bk.prune(v_agent, (b ->> 'set_id')::uuid, b ->> 'manifest_sha256',
                                                           coalesce((b ->> 'trashed')::boolean, false)));
    ELSIF p_method = 'agent_daily_log_next' THEN
      v_res := tfai_bk.daily_log_next(v_agent, (b ->> 'limit')::integer);
    ELSIF p_method = 'agent_daily_log_ack' THEN
      v_res := tfai_bk.daily_log_ack(v_agent, (b ->> 'entry_no')::bigint, b ->> 'entry_sha256');
    ELSE
      RAISE EXCEPTION 'E-AGENT-MALFORMED: unknown tool %', p_method;  -- not reachable: agent_args_ok
    END IF;
  EXCEPTION WHEN raise_exception THEN
    GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
    v_code := btrim(split_part(v_msg, ':', 1));
    INSERT INTO tfai_bk.backup_run (agent_id, outcome, set_id, detail)
    VALUES (v_agent, 'REFUSED', CASE WHEN tfai_bk.json_uuid(b -> 'set_id') THEN (b ->> 'set_id')::uuid END,
            jsonb_build_object('code', v_code, 'method', p_method));
    RETURN jsonb_build_object('ok', false, 'code', v_code,
                              'detail', nullif(btrim(substr(v_msg, length(split_part(v_msg, ':', 1)) + 2)), ''));
  END;
  RETURN jsonb_build_object('ok', true, 'result', v_res);
END
$f$;

CREATE FUNCTION tfai_bk.agent_daily_log_next(p_binding jsonb, p_env jsonb, p_body text) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp
AS $f$ SELECT tfai_bk.agent_entry('agent_daily_log_next', p_binding, p_env, p_body) $f$;
CREATE FUNCTION tfai_bk.agent_daily_log_ack(p_binding jsonb, p_env jsonb, p_body text) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp
AS $f$ SELECT tfai_bk.agent_entry('agent_daily_log_ack', p_binding, p_env, p_body) $f$;

REVOKE ALL ON FUNCTION tfai_bk.status_sets(), tfai_bk.daily_log_next(uuid, integer),
  tfai_bk.daily_log_ack(uuid, bigint, text), tfai_bk.agent_daily_log_next(jsonb, jsonb, text),
  tfai_bk.agent_daily_log_ack(jsonb, jsonb, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION tfai_bk.status_sets() TO tfai_svc;
GRANT EXECUTE ON FUNCTION tfai_bk.agent_daily_log_next(jsonb, jsonb, text), tfai_bk.agent_daily_log_ack(jsonb, jsonb, text)
  TO tfai_backup;
RESET ROLE;
REVOKE CREATE ON SCHEMA tfai_bk FROM tfai_bk_owner;

-- ---------------------------------------------------------------------------- Operator function (tfai_migrator)
-- Step 3 as in increment D1; a record that would verify the request must also name the readable copy that
-- verify-company wrote beside the set (E-RESET-VERIFY-COPY: refused, the request waits). A record that is not a clean,
-- equal restore aborts the request as before, whatever it says about the copy.
CREATE OR REPLACE FUNCTION tfai_bk.reset_verify(p_request uuid, p_record jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE
  r public.tfai_reset_request; s record; v_comp jsonb; v_bad jsonb; v_why text; v_now timestamptz := public.tfai_clock();
  v_res jsonb; v_copy jsonb := p_record -> 'readable_copy'; v_form text;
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
  IF v_why IS NULL AND (jsonb_typeof(v_copy) IS DISTINCT FROM 'object'
                        OR (v_copy ->> 'format') IS DISTINCT FROM 'TFAI-READABLE-COPY-1'
                        OR (v_copy ->> 'set_id') IS DISTINCT FROM r.set_id::text
                        OR (v_copy ->> 'company_id') IS DISTINCT FROM r.subject_company::text
                        OR (v_copy ->> 'file') IS DISTINCT FROM (r.set_id || '.' || r.subject_company || '.readable.zip')
                        OR NOT coalesce((v_copy ->> 'sha256') ~ '^[0-9a-f]{64}$', false)
                        OR jsonb_typeof(v_copy -> 'bytes') IS DISTINCT FROM 'number'
                        OR NOT coalesce((v_copy ->> 'bytes') ~ '^[1-9][0-9]{0,14}$', false)) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-RESET-VERIFY-COPY',
                              'file', r.set_id || '.' || r.subject_company || '.readable.zip');
  END IF;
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
                                'verification_sha256', encode(sha256(convert_to(p_record::text, 'UTF8')), 'hex'),
                                'readable_copy', public.tfai_reset_copy_json(v_copy));
  END IF;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, NULL, 'OPERATOR', 'RESET_VERIFY', 'reset_request:' || p_request, v_res);
  RETURN v_res || jsonb_build_object('request_id', p_request);
END
$f$;
REVOKE ALL ON FUNCTION tfai_bk.reset_verify(uuid, jsonb) FROM PUBLIC;

-- ---------------------------------------------------------------------------- tool catalogue
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description, while_frozen, needs_company) VALUES
  ('backup_status', 'tfai_tool_backup_status', 'DENY_BACKUP_STATUS_READ', NULL, NULL, true, NULL, false, false, '{}',
   'The installation''s backup sets with their state and restore verification, and the log of your reset, archive '
   || 'and deletion requests with each one''s Daily Log entry (waiting or appended).', false, false);
UPDATE public.tfai_tool SET description = 'The company''s reset, archive and deletion requests: state, backup set, '
  || 'restore verification and readable copy, preview, deadlines and the Daily Log entry.' WHERE name = 'reset_status';

-- Install check (BDR §9): the class list covers exactly the release's public tables.
DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
