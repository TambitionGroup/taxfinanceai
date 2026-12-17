-- Reverse of wp09a_reset.sql: the reset tools, the request and log tables, the freeze and sign-in helpers, the reset
-- steps of the backup layer and the Operator functions; tfai_bk.begin, tfai_bk.retention and the web tool list as
-- WP-09a increment C and WP-01 left them; schema head 8. Refused (E-RESET-LOG-HISTORY) once the reset log holds a row:
-- that log is kept (FU-33 (b) step 7), so such a database is not migrated back.
DO $chk$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_reset_log) THEN
    RAISE EXCEPTION 'E-RESET-LOG-HISTORY: public.tfai_reset_log holds rows; this database is not migrated back';
  END IF;
END
$chk$;
DELETE FROM public.tfai_tool
 WHERE name IN ('reset_request', 'reset_status', 'reset_preview', 'reset_confirm', 'reset_cancel');

DROP FUNCTION tfai_bk.reset_verify(uuid, jsonb), tfai_bk.reset_abort(uuid, text, text),
  tfai_bk.reset_record_problem(jsonb);

GRANT CREATE ON SCHEMA tfai_bk TO tfai_bk_owner;
SET LOCAL ROLE tfai_bk_owner;
CREATE OR REPLACE FUNCTION tfai_bk.begin(p_agent uuid, p_batch integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'pg_temp'
 SET "TimeZone" TO 'UTC'
AS $function$
DECLARE
  v_open uuid; v_check jsonb; v_limit bigint; v_head integer; v_db bigint; v_est bigint; v_digest jsonb; v_prev record;
  v_fpr text; v_schema integer; v_res jsonb;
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
  -- skip rule: nothing exported changed since the newest complete set, under the same key and schema
  v_digest := tfai_bk.data_digest();
  SELECT schema_head INTO v_schema FROM public.tfai_instance WHERE id = 1;
  SELECT set_id, data_sha256, key_fingerprint, schema_head INTO v_prev FROM tfai_bk.backup_set
   WHERE state IN ('COMPLETE', 'RELEASED') ORDER BY created_at DESC LIMIT 1;
  IF FOUND AND v_prev.data_sha256 = v_digest ->> 'data_sha256' AND v_prev.key_fingerprint = v_fpr
     AND v_prev.schema_head = v_schema THEN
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
  RETURN v_res || jsonb_build_object('db_bytes_before', v_db, 'estimate_bytes', v_est);
END
$function$;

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
    SELECT set_id, created_at, manifest_sha256, restore_verified_at, prune_authorized_at,
           (created_at AT TIME ZONE 'UTC')::date AS d
      FROM tfai_bk.backup_set WHERE state IN ('COMPLETE', 'RELEASED') AND pruned_at IS NULL),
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
             CASE WHEN newest_rv = 1 AND restore_verified_at IS NOT NULL THEN 'NEWEST_RESTORE_VERIFIED' END], NULL) AS classes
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

DROP FUNCTION tfai_bk.reset_backed_up(uuid), tfai_bk.reset_stale(uuid), tfai_bk.reset_ready(),
  tfai_bk.digest_diff(jsonb, jsonb), tfai_bk.reset_digest(uuid, bigint), tfai_bk.audit_digest(uuid, bigint);
RESET ROLE;
REVOKE CREATE ON SCHEMA tfai_bk FROM tfai_bk_owner;
REVOKE USAGE ON SCHEMA tfai_bk FROM tfai_svc;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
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
  -- WP-01 (FSD 1.0 FU-11 item 0): the R1a Settings view uses the settings, Skill activation and report choice tools
  IF coalesce(p_tool, '') NOT IN ('company_list', 'proposal_list', 'proposal_get', 'proposal_decide',
                                  'settings_get', 'settings_submit', 'settings_confirm', 'skill_list', 'skill_delta',
                                  'skill_activate', 'workpaper_template_list', 'workpaper_template_activate') THEN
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

REVOKE EXECUTE ON FUNCTION public.tfai_clock() FROM tfai_bk_owner, tfai_migrator;
DROP FUNCTION public.tfai_tool_reset_request(jsonb), public.tfai_tool_reset_status(jsonb),
  public.tfai_tool_reset_preview(jsonb), public.tfai_tool_reset_confirm(jsonb), public.tfai_tool_reset_cancel(jsonb),
  public.tfai_reset_cancel_do(uuid), public.tfai_reset_confirm_do(jsonb), public.tfai_reset_preview_make(uuid),
  public.tfai_reset_open(text, text), public.tfai_reset_status_json(), public.tfai_reset_json(uuid),
  public.tfai_reset_id(jsonb), public.tfai_reset_channel(boolean), public.tfai_company_frozen(uuid),
  public.tfai_reset_expire(uuid), public.tfai_call_signin_at(jsonb), public.tfai_ctx_signin_at();
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DROP TABLE public.tfai_reset_log, public.tfai_reset_request;
SET LOCAL ROLE tfai_svc;
DROP FUNCTION public.tfai_reset_log_step(), public.tfai_reset_log_immutable();
RESET ROLE;
DELETE FROM tfai_bk.table_class WHERE tbl IN ('tfai_reset_request', 'tfai_reset_log');
DELETE FROM public.tfai_authority WHERE action = 'RESET_COMPANY';
ALTER TABLE public.tfai_tool DROP COLUMN while_frozen;
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 8;
UPDATE public.tfai_instance SET schema_head = 8;
