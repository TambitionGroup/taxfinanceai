-- Reverse of inbox_change_base.sql, inbox_change_run.sql and inbox_change_out.sql: the other direction of the same pairs, then the functions, rules and tables.
-- A change that a person made in the Inbox is history: with one of them the migration is not reversed.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_inbox_change) THEN
    RAISE EXCEPTION 'E-INBOX-HISTORY: files of the Inbox were corrected or taken out; the migration of the Inbox changes is not reversed';
  END IF;
END
$guard$;
RESET ROLE;

DELETE FROM public.tfai_user_decision_tool WHERE tool = ANY ('{inbox_change,inbox_check}');
DELETE FROM public.tfai_tool WHERE name = ANY ('{inbox_change,inbox_check}');

UPDATE public.tfai_tool SET params = array_remove(params, 'kind'), description = replace(description, 'or with ACCEPT all true with a year, a folder and a kind: a document that something speaks against (see findings of inbox_list) is left and named in waiting;', 'or with ACCEPT all true with a year and a folder;') WHERE name = 'inbox_decide';
SET LOCAL ROLE tfai_svc;
UPDATE public.tfai_mail_message SET state = 'MOVED' WHERE state IN ('ASKED', 'OWN');
RESET ROLE;


GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_inbox_see(uuid,text,text,text,text,boolean)',
$a$         state = CASE WHEN f.state = 'REMOVED' AND f.revision = p_revision THEN f.state WHEN p_done THEN 'ACCEPTED'$a$,
$a$         state = CASE WHEN p_done THEN 'ACCEPTED'$a$],
    ['public.tfai_inbox_see(uuid,text,text,text,text,boolean)',
$a$folder = CASE WHEN p_name IS NULL OR f.drive_folder = coalesce(p_folder, '') THEN folder ELSE coalesce(p_folder, '') END,
         drive_folder = CASE WHEN p_name IS NULL OR f.drive_folder = coalesce(p_folder, '') THEN f.drive_folder END, sha256 = CASE WHEN f.revision = p_revision THEN sha256 END, last_seen$a$,
$a$folder = CASE WHEN p_name IS NULL THEN folder ELSE coalesce(p_folder, '') END, last_seen$a$],
    ['public.tfai_agent_intake_progress(uuid,jsonb)',
$a$AND NOT v_done AND NOT v_held AND n IS NOT NULL), '{}'::jsonb)
      || coalesce((SELECT jsonb_build_object('folder', f.folder) FROM public.tfai_inbox_file f WHERE NOT public.tfai_intake_gated(v_cid) AND f.company_id = v_cid AND f.file_id = v_file AND f.drive_folder IS NOT NULL), '{}'::jsonb));$a$,
$a$AND NOT v_done AND NOT v_held AND n IS NOT NULL), '{}'::jsonb));$a$],
    ['public.tfai_agent_intake_progress(uuid,jsonb)',
$a$    IF NOT public.tfai_intake_gated(v_cid) THEN
      UPDATE public.tfai_inbox_file f SET sha256 = it ->> 'sha256' WHERE f.company_id = v_cid AND f.file_id = v_file AND f.revision = v_rev AND it ? 'sha256' AND f.sha256 IS DISTINCT FROM it ->> 'sha256';
      v_folder := coalesce((SELECT f.folder FROM public.tfai_inbox_file f WHERE f.company_id = v_cid AND f.file_id = v_file AND f.drive_folder IS NOT NULL), v_folder);  -- the place a person corrected
    END IF;
    INSERT INTO public.tfai_intake_item (company_id, request_id, file_id, revision, name, kind, step, state, error_code,
$a$,
$a$    INSERT INTO public.tfai_intake_item (company_id, request_id, file_id, revision, name, kind, step, state, error_code,
$a$],
    ['public.tfai_inbox_decide_do(uuid,bigint,jsonb)',
$a$  RETURN jsonb_strip_nulls(jsonb_build_object('decision', v_what, 'files', v_n, 'waiting', nullif(v_waiting, '[]'::jsonb))) || v_filed;$a$,
$a$  RETURN jsonb_build_object('decision', v_what, 'files', v_n) || v_filed;$a$],
    ['public.tfai_inbox_decide_do(uuid,bigint,jsonb)',
$a$  IF v_n = 0 AND v_waiting <> '[]'::jsonb THEN RETURN jsonb_build_object('decision', v_what, 'files', 0, 'waiting', v_waiting); END IF;
  IF v_n = 0 THEN PERFORM public.tfai_refuse($a$,
$a$  IF v_n = 0 THEN PERFORM public.tfai_refuse($a$],
    ['public.tfai_inbox_decide_do(uuid,bigint,jsonb)',
$a$    IF NOT v_no THEN
      v_found := public.tfai_inbox_findings(f);
      IF v_all AND v_found <> '[]'::jsonb THEN  -- something speaks against it: a person looks at it by itself
        v_waiting := v_waiting || jsonb_build_array(jsonb_build_object('name', f.name, 'file_id', f.file_id, 'findings', v_found));
        CONTINUE;
      END IF;
      IF v_found @> '[{"code": "DUPLICATE"}]'::jsonb THEN PERFORM public.tfai_refuse('E-INBOX-DUPLICATE', jsonb_build_object('field', 'files', 'name', f.name)); END IF;
    END IF;
    per := public.tfai_folder_period(p_company, f.folder);
$a$,
$a$    per := public.tfai_folder_period(p_company, f.folder);
$a$],
    ['public.tfai_inbox_decide_do(uuid,bigint,jsonb)',
$a$    IF f.state = 'REMOVED' THEN  -- a person took it out: it is taken back first
      CONTINUE WHEN v_all;
      PERFORM public.tfai_refuse('E-INBOX-REMOVED', jsonb_build_object('field', 'files', 'name', f.name));
    END IF;
    IF public.tfai_inbox_receipt(p_company, f.file_id, f.revision) THEN
$a$,
$a$    IF public.tfai_inbox_receipt(p_company, f.file_id, f.revision) THEN
$a$],
    ['public.tfai_inbox_decide_do(uuid,bigint,jsonb)',
$a$  v_names text[] := '{}';
  v_found jsonb;
  v_waiting jsonb := '[]'::jsonb;
BEGIN$a$,
$a$  v_names text[] := '{}';
BEGIN$a$],
    ['public.tfai_inbox_json(public.tfai_inbox_file)',
$a$    'drive_folder', f.drive_folder, 'findings', nullif(public.tfai_inbox_findings(f), '[]'::jsonb),
    'checked', CASE WHEN EXISTS (SELECT 1 FROM public.tfai_inbox_check c WHERE c.company_id = f.company_id AND c.file_id = f.file_id AND c.revision = f.revision) THEN true END,
    'locked', (SELECT CASE WHEN public.tfai_year_locked(f.company_id, (t.p).end_date) IS NOT NULL THEN true END FROM (SELECT public.tfai_folder_period(f.company_id, f.folder) AS p) t WHERE (t.p).id IS NOT NULL),
    'mail', (SELECT jsonb_build_object('sender'$a$,
$a$    'mail', (SELECT jsonb_build_object('sender'$a$],
    ['public.tfai_inbox_list_do(uuid,bigint,jsonb)',
$a$'ACCEPTED', count(*) FILTER (WHERE f.state = 'ACCEPTED'), 'REMOVED', count(*) FILTER (WHERE f.state = 'REMOVED'),
$a$,
$a$'ACCEPTED', count(*) FILTER (WHERE f.state = 'ACCEPTED'),
$a$],
    ['public.tfai_agent_mail(uuid,jsonb)',
$a$state = CASE WHEN v_code = 'E-MAIL-MOVED' THEN 'MOVED' WHEN v_code = 'E-MAIL-TWO' THEN 'ASKED' WHEN v_code = 'E-MAIL-OWN' THEN 'OWN' WHEN$a$,
$a$state = CASE WHEN v_code = 'E-MAIL-MOVED' THEN 'MOVED' WHEN$a$],
    ['public.tfai_agent_mail(uuid,jsonb)',
$a$code = NULL WHERE t.state IN ('MOVED', 'ASKED');$a$,
$a$code = NULL WHERE t.state = 'MOVED';$a$],
    ['public.tfai_agent_mail(uuid,jsonb)',
$a$'folders', public.tfai_mail_folders(v_cid),
      'others', (SELECT coalesce(jsonb_agg(q.label ORDER BY q.label), '[]'::jsonb) FROM (SELECT DISTINCT public.tfai_mail_label(g.company_id) AS label FROM public.tfai_agent_binding g WHERE g.agent_id = p_agent AND g.status = 'ACTIVE' AND g.company_id <> v_cid) q
                  WHERE q.label IS NOT NULL AND lower(q.label) IS DISTINCT FROM lower(v_label)));$a$,
$a$'folders', public.tfai_mail_folders(v_cid));$a$],
    ['public.tfai_mail_json(uuid)',
$a$AND (m.state = 'FAILED' OR m.skipped > 0 OR (m.state = 'ASKED' AND m.tried_at > coalesce(x.looked_at, '-infinity') - interval '10 minutes') OR$a$,
$a$AND (m.state = 'FAILED' OR m.skipped > 0 OR$a$],
    ['public.tfai_mail_json(uuid)',
$a$jsonb_build_object('saved', q.state = 'SAVED', 'asked', nullif(q.state = 'ASKED', false), 'sender'$a$,
$a$jsonb_build_object('saved', q.state = 'SAVED', 'sender'$a$],
    ['public.tfai_client_job_next(uuid[])',
$a$  SELECT z.*, CASE WHEN z.archive THEN (public.tfai_desk_home(z.company_id)).home ELSE d.folder_id END AS root INTO q FROM public.tfai_copy_move_due(p_ok) z
    JOIN public.tfai_drive_root d ON d.company_id = z.company_id AND d.role = 'PROCESSED' AND d.valid_to IS NULL ORDER BY z.asked_at, z.copy_file_id LIMIT 1;
  IF q.root IS NOT NULL THEN  -- the copy of a file that a person corrected or took out follows
    UPDATE public.tfai_copy_move SET tries = tries + 1, tried_at = v_now WHERE company_id = q.company_id AND copy_file_id = q.copy_file_id;
    RETURN jsonb_build_object('kind', 'MOVE', 'id', q.copy_file_id, 'company_id', q.company_id, 'folder_id', q.root,
      'path', to_jsonb(array_remove(CASE WHEN q.archive THEN ARRAY['90-Archive', q.year_name] ELSE ARRAY[q.year_name] END, NULL)));
  END IF;
  FOR m IN SELECT * FROM public.tfai_client_mail_due(p_ok) ORDER BY id LOOP
$a$,
$a$  FOR m IN SELECT * FROM public.tfai_client_mail_due(p_ok) ORDER BY id LOOP
$a$],
    ['public.tfai_client_job_ack(uuid,jsonb)',
$a$WHEN 'NAME' THEN 'COPY_NAMED' WHEN 'MOVE' THEN 'COPY_MOVED' ELSE$a$,
$a$WHEN 'NAME' THEN 'COPY_NAMED' ELSE$a$],
    ['public.tfai_client_job_ack(uuid,jsonb)',
$a$  ELSIF v_kind = 'MOVE' THEN
    UPDATE public.tfai_copy_move SET code = v_code, moved_at = CASE WHEN v_code IS NULL THEN v_now END WHERE copy_file_id = v_id AND moved_at IS NULL AND tries > 0 RETURNING company_id, tries INTO v_cid, v_tries;
    v_what := 'The copy of a file was not put into the folder of its corrected year';
  ELSE
    UPDATE public.tfai_client_mail SET code$a$,
$a$  ELSE
    UPDATE public.tfai_client_mail SET code$a$],
    ['public.tfai_client_job_ok(jsonb)',
$a$x ->> 'kind' IN ('COPY', 'NAME', 'MOVE') THEN$a$,
$a$x ->> 'kind' IN ('COPY', 'NAME') THEN$a$],
    ['public.tfai_client_job_ok(jsonb)',
$a$IN ('SHARE', 'UNSHARE', 'COPY', 'NAME', 'MOVE', 'MAIL')$a$,
$a$IN ('SHARE', 'UNSHARE', 'COPY', 'NAME', 'MAIL')$a$],
    ['public.tfai_output_outdated(public.tfai_output)',
$a$AND f.id = o.period_id AND l.acted_at >= o.requested_at)
      OR o.period_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.tfai_inbox_change c WHERE c.company_id = o.company_id AND o.period_id = ANY (c.periods) AND c.changed_at > o.requested_at)$a$,
$a$AND f.id = o.period_id AND l.acted_at >= o.requested_at)$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$  PERFORM public.tfai_outdated_remake(v_ok);  -- papers of a year in which a file was corrected or taken out
  PERFORM public.tfai_payslip_zips(v_ok);$a$,
$a$  PERFORM public.tfai_payslip_zips(v_ok);$a$],
    ['public.tfai_full_export_body()',
$a$  PERFORM public.tfai_export_rows(false);
  RETURN jsonb_build_object('label', v_label,$a$,
$a$  RETURN jsonb_build_object('label', v_label,$a$],
    ['public.tfai_full_export_body()',
$a$BEGIN
  PERFORM public.tfai_export_rows(true);  -- also what a person took out: the export holds every row
  FOR t IN SELECT c.relname$a$,
$a$BEGIN
  FOR t IN SELECT c.relname$a$],
    ['public.tfai_source_folder_kind(uuid,uuid)',
$a$public.tfai_folder_hint(public.tfai_item_folder(p_company, i.file_id, i.folder))$a$,
$a$public.tfai_folder_hint(i.folder)$a$],
    ['public.tfai_source_folder(uuid,uuid)',
$a$(SELECT jsonb_build_object('path', w.at) || public.tfai_folder_hint(w.at) FROM (SELECT public.tfai_item_folder(p_company, i.file_id, i.folder) AS at) w)$a$,
$a$jsonb_build_object('path', i.folder) || public.tfai_folder_hint(i.folder)$a$],
    ['public.tfai_ledger_files_open(uuid,date,date)',
$a$public.tfai_folder_hint(public.tfai_item_folder(p_company, i.file_id, i.folder))$a$,
$a$public.tfai_folder_hint(i.folder)$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'cost_item_enter', 'cost_item_review', 'inbox_check', 'inbox_change', $a$,
$a$'cost_item_enter', 'cost_item_review', $a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('INBOX_CHANGED', 'EVENT', true, 'File corrected: ' || coalesce(d ->> 'name', '') || ', from ' || coalesce(nullif(d ->> 'from', ''), 'Inbox') || ' to ' || coalesce(nullif(d ->> 'to', ''), 'Inbox') || '.'),
    ('INBOX_REMOVED', 'EVENT', true, 'File taken out: ' || coalesce(d ->> 'name', '') || '.'),
    ('INBOX_TAKEN_BACK', 'EVENT', true, 'File taken back: ' || coalesce(d ->> 'name', '') || '.'),
      ('LINES_CONFIRMED', 'EVENT', true, $a$,
$a$      ('LINES_CONFIRMED', 'EVENT', true, $a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1];
      EXIT WHEN f = '';
      d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN
      RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

RESET ROLE;
DROP TRIGGER tfai_source_out ON public.tfai_statement;
DROP TRIGGER tfai_source_out ON public.tfai_txn_line;
DROP TRIGGER tfai_source_out ON public.tfai_customer_invoice;
DROP TRIGGER tfai_source_out ON public.tfai_supplier_document;
DROP TRIGGER tfai_source_out ON public.tfai_ledger_report;
DROP TRIGGER tfai_source_out ON public.tfai_wave_report;
DROP TRIGGER tfai_source_out ON public.tfai_ledger_snapshot;
DROP TRIGGER tfai_source_out ON public.tfai_reference_document;
DROP TRIGGER tfai_source_out ON public.tfai_timesheet_paper;
DROP TRIGGER tfai_source_out ON public.tfai_mileage_report;
DROP TRIGGER tfai_source_out ON public.tfai_extraction_record;
DROP POLICY tfai_statement_out ON public.tfai_statement;
DROP POLICY tfai_txn_line_out ON public.tfai_txn_line;
DROP POLICY tfai_customer_invoice_out ON public.tfai_customer_invoice;
DROP POLICY tfai_supplier_document_out ON public.tfai_supplier_document;
DROP POLICY tfai_ledger_report_out ON public.tfai_ledger_report;
DROP POLICY tfai_wave_report_out ON public.tfai_wave_report;
DROP POLICY tfai_ledger_snapshot_out ON public.tfai_ledger_snapshot;
DROP POLICY tfai_reference_document_out ON public.tfai_reference_document;
DROP POLICY tfai_timesheet_paper_out ON public.tfai_timesheet_paper;
DROP POLICY tfai_mileage_report_out ON public.tfai_mileage_report;
DROP POLICY tfai_source_record_out ON public.tfai_source_record;
DROP POLICY tfai_extraction_record_out ON public.tfai_extraction_record;
DROP POLICY tfai_extracted_value_out ON public.tfai_extracted_value;
SET LOCAL ROLE tfai_svc;

DROP FUNCTION
  public.tfai_tool_inbox_change(jsonb),
  public.tfai_tool_inbox_check(jsonb),
  public.tfai_copy_move_due(uuid[]),
  public.tfai_outdated_remake(uuid[]),
  public.tfai_inbox_change_do(uuid, bigint, jsonb),
  public.tfai_figures_of(uuid, uuid[]),
  public.tfai_source_days(uuid, uuid[]),
  public.tfai_source_family(uuid, text),
  public.tfai_inbox_check_do(uuid, bigint, jsonb),
  public.tfai_inbox_findings(public.tfai_inbox_file),
  public.tfai_inbox_place(uuid, text, integer, text),
  public.tfai_reading_family(text),
  public.tfai_inbox_kinds(),
  public.tfai_item_folder(uuid, text, text),
  public.tfai_export_rows(boolean),
  public.tfai_source_out_open(uuid, boolean);

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DELETE FROM tfai_bk.table_class WHERE tbl = ANY ('{tfai_source_out,tfai_inbox_check,tfai_inbox_change,tfai_copy_move}');
DROP TABLE public.tfai_copy_move, public.tfai_inbox_change, public.tfai_inbox_check, public.tfai_source_out;

ALTER TABLE public.tfai_mail_message DROP CONSTRAINT tfai_mail_message_state_check;
ALTER TABLE public.tfai_mail_message ADD CONSTRAINT tfai_mail_message_state_check CHECK (state IN ('NEW', 'SAVED', 'FAILED', 'MOVED'));
ALTER TABLE public.tfai_inbox_file DROP CONSTRAINT tfai_inbox_file_state_check;
ALTER TABLE public.tfai_inbox_file ADD CONSTRAINT tfai_inbox_file_state_check CHECK (state IN ('WAITING', 'ACCEPTED', 'REJECTED', 'CORRECTION'));
DROP INDEX public.tfai_inbox_file_content;
ALTER TABLE public.tfai_inbox_file DROP COLUMN sha256, DROP COLUMN drive_folder;

SET LOCAL ROLE tfai_svc;
DROP FUNCTION
  public.tfai_source_out_guard();
RESET ROLE;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 71;
UPDATE public.tfai_instance SET schema_head = 71;
