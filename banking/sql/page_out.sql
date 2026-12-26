-- One request for a page, the year switch, the originals and the reasons in the functions that were there before, then the tools and the schema head.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
-- Each piece replaces one place of the function as it is at schema head 64; a place that is not there exactly once stops the migration.
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_client_count(bigint)',
$a$
  IF public$a$,
$a$
  IF u.counted_txid = txid_current() THEN RETURN true; END IF;  -- the other calls of one page, or a page that asked again by itself
  IF public$a$],
    ['public.tfai_client_count(bigint)',
$a$calls + 1, last_at = v_now WHERE company_id = u.company_id$a$,
$a$calls + 1, last_at = v_now, counted_txid = txid_current() WHERE company_id = u.company_id$a$],
    ['public.tfai_client_count(bigint)',
$a$quarters + 1, last_at = v_now WHERE company_id = u.company_id$a$,
$a$quarters + 1, last_at = v_now, counted_txid = txid_current() WHERE company_id = u.company_id$a$],
    ['public.tfai_cost_list_do(uuid, bigint, jsonb)',
$a$v_docs, 'waiting$a$,
$a$v_docs, 'originals', public.tfai_originals(p_company, v_docs) || (SELECT coalesce(jsonb_object_agg(s.id, jsonb_build_object('file_id', s.copy_file_id, 'name', s.original_filename)), '{}'::jsonb)
        FROM public.tfai_mileage_reports(p_company) q JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = q.source_id WHERE s.copy_file_id IS NOT NULL), 'waiting$a$],
    ['public.tfai_cpa_adjustment_record_do(uuid, bigint, jsonb)',
$a$k text;
BEGIN$a$,
$a$k text;
  v_why text := public.tfai_change_reason(p, true);
  v_filed jsonb;
BEGIN$a$],
    ['public.tfai_cpa_adjustment_record_do(uuid, bigint, jsonb)',
$a$not
  v_desc$a$,
$a$not
  v_filed := public.tfai_filed_of(p_company, ARRAY[v_date]);
  IF v_filed ? 'filed' AND v_why IS NULL THEN PERFORM public.tfai_reason_needed(v_filed); END IF;
  v_desc$a$],
    ['public.tfai_cpa_adjustment_record_do(uuid, bigint, jsonb)',
$a$, c.id)));
 $a$,
$a$, c.id, 'reason', v_why)));
 $a$],
    ['public.tfai_cpa_adjustment_record_do(uuid, bigint, jsonb)',
$a$RECORDED');
END
$a$,
$a$RECORDED') || v_filed;
END
$a$],
    ['public.tfai_fiscal_period_list_do(uuid, jsonb)',
$a$tfai_fiscal_period;
BEGIN$a$,
$a$tfai_fiscal_period;
  v_wait boolean := coalesce(p->>'waiting', 'false') = 'true';
  v_now uuid;
BEGIN$a$],
    ['public.tfai_fiscal_period_list_do(uuid, jsonb)',
$a$END IF;
  IF $a$,
$a$END IF;
  IF p ? 'waiting' AND jsonb_typeof(p->'waiting') <> 'boolean' THEN
    RAISE EXCEPTION 'E-INPUT' USING ERRCODE = 'TFA01', DETAIL = '{"field": "waiting"}';
  END IF;
  IF v_wait THEN v_now := public.tfai_year_present(p_company); END IF;  -- the year switch: what waits in each year, which one is present, filed or closed
  IF $a$],
    ['public.tfai_fiscal_period_list_do(uuid, jsonb)',
$a$tfai_fiscal_period_json(f) ORDER$a$,
$a$tfai_fiscal_period_json(f)
                             || CASE WHEN v_wait THEN jsonb_build_object('waiting', coalesce(w.waiting, 0), 'present', f.id = v_now, 'closed', public.tfai_year_locked(p_company, f.end_date) IS NOT NULL,
                                                                         'filed', public.tfai_year_filed(p_company, f)) ELSE '{}'::jsonb END ORDER$a$],
    ['public.tfai_fiscal_period_list_do(uuid, jsonb)',
$a$tfai_fiscal_period f
     $a$,
$a$tfai_fiscal_period f
                           LEFT JOIN LATERAL (SELECT x.period_id, x.waiting FROM public.tfai_year_waiting(p_company, public.tfai_is_client(public.tfai_ctx_user_id())) x WHERE v_wait AND x.period_id = f.id) w ON true
     $a$],
    ['public.tfai_inbox_decide_do(uuid, bigint, jsonb)',
$a$v_reason text;
  v_all$a$,
$a$v_reason text;
  v_why text;
  per public.tfai_fiscal_period;
  v_days date[] := '{}';
  v_filed jsonb;
  v_all$a$],
    ['public.tfai_inbox_decide_do(uuid, bigint, jsonb)',
$a$', 400, NOT $a$,
$a$', 400, NOT v_no);
  v_why := public.tfai_change_reason(p, NOT $a$],
    ['public.tfai_inbox_decide_do(uuid, bigint, jsonb)',
$a$;
    v_n :=$a$,
$a$;
    per := public.tfai_folder_period(p_company, f.folder);
    IF per.id IS NOT NULL THEN
      IF NOT v_no AND public.tfai_year_locked(p_company, per.end_date) IS NOT NULL THEN  -- a closed year takes no further file
        CONTINUE WHEN v_all;
        PERFORM public.tfai_refuse('E-YEAR-LOCKED', jsonb_build_object('field', 'files', 'name', f.name, 'year', public.tfai_fiscal_year_no(per), 'period_end', per.end_date));
      END IF;
      v_days := v_days || per.end_date;
    END IF;
    v_n :=$a$],
    ['public.tfai_inbox_decide_do(uuid, bigint, jsonb)',
$a$IF;
  PERFORM$a$,
$a$IF;
  v_filed := public.tfai_filed_of(p_company, v_days);  -- the return of this year is filed: a reason, and the filed lines that differ from today's figures
  IF v_filed ? 'filed' AND v_why IS NULL THEN PERFORM public.tfai_reason_needed(v_filed); END IF;
  PERFORM$a$],
    ['public.tfai_inbox_decide_do(uuid, bigint, jsonb)',
$a$reason', v_reason)));$a$,
$a$reason', v_why)));$a$],
    ['public.tfai_inbox_decide_do(uuid, bigint, jsonb)',
$a$, v_n);
END
$a$,
$a$, v_n) || v_filed;
END
$a$],
    ['public.tfai_invoice_list_do(uuid, bigint, jsonb)',
$a$jsonb_build_object('names'$a$,
$a$jsonb_build_object('originals', public.tfai_originals(p_company, v_out), 'names'$a$],
    ['public.tfai_line_classify_do(uuid, bigint, jsonb)',
$a$   IF length$a$,
$a$   IF p ? 'reason_code' THEN v_reason := public.tfai_change_reason(p); END IF;
    IF length$a$],
    ['public.tfai_line_classify_do(uuid, bigint, jsonb)',
$a$tfai_line_class_json(t)));
  $a$,
$a$tfai_line_class_json(t)))
      || public.tfai_filed_of(p_company, ARRAY(SELECT l.posted_on FROM public.tfai_txn_line l WHERE l.company_id = p_company AND l.id = v_line));
  $a$],
    ['public.tfai_line_confirm_list_do(uuid, bigint, jsonb)',
$a$statement_id, 'line_no', t$a$,
$a$statement_id, 'source_id', (SELECT x.source_id FROM public.tfai_statement x WHERE x.company_id = p_company AND x.id = t.statement_id), 'line_no', t$a$],
    ['public.tfai_line_confirm_list_do(uuid, bigint, jsonb)',
$a$RETURN v;
  END$a$,
$a$RETURN v || jsonb_build_object('originals', public.tfai_originals(p_company, v));
  END$a$],
    ['public.tfai_line_confirm_list_do(uuid, bigint, jsonb)',
$a$jsonb_build_object('missing$a$,
$a$jsonb_build_object('originals', public.tfai_originals(p_company, v), 'missing$a$],
    ['public.tfai_line_correct_do(uuid, bigint, jsonb)',
$a$tfai_note_text(p, 'reason', 400$a$,
$a$tfai_change_reason(p$a$],
    ['public.tfai_line_correct_do(uuid, bigint, jsonb)',
$a$v_chk);
END
$a$,
$a$v_chk)
    || public.tfai_filed_of(p_company, ARRAY(SELECT DISTINCT t.posted_on FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.id = ANY (v_ids)));
END
$a$],
    ['public.tfai_mileage_record_do(uuid, bigint, jsonb)',
$a$trips), 'findings$a$,
$a$trips), 'distance_km', (SELECT trim_scale(coalesce(sum((q ->> 'km')::numeric), 0)) FROM jsonb_array_elements(r.trips) q), 'findings$a$],
    ['public.tfai_payroll_opening_set_do(uuid, bigint, jsonb)',
$a$v_until);
END
$a$,
$a$v_until,
    'employer_cpp_minor', d -> 'employer_cpp', 'employer_cpp2_minor', d -> 'employer_cpp2', 'employer_ei_minor', d -> 'employer_ei');  -- worked out when they were not given
END
$a$],
    ['public.tfai_tool_worklist(jsonb)',
$a$tfai_ctx_company_id()))  -- $a$,
$a$tfai_ctx_company_id())
         || CASE WHEN p ?| ARRAY['fiscal_year', 'period_end'] THEN jsonb_build_object('year', public.tfai_worklist_year_do(public.tfai_ctx_company_id(), p)) ELSE '{}'::jsonb END)  -- $a$],
    ['public.tfai_user_decision_list_do(uuid, jsonb)',
$a$' END) ORDER$a$,
$a$' END)
             || (SELECT jsonb_build_object('about', b.about, 'originals', public.tfai_originals(p_company, jsonb_build_array(d.input, b.about))) FROM (SELECT public.tfai_decision_about(p_company, d.input) AS about) b) ORDER$a$],
    ['public.tfai_worklist_overview(uuid)',
$a$ f record;
BEGIN$a$,
$a$ f public.tfai_fiscal_period;
BEGIN$a$],
    ['public.tfai_worklist_overview(uuid)',
$a$jsonb_build_object('period_id', f.id, 'start', f.start_date, 'end', f.end_date, 'status', f.status,
      'rows', coalesce((SELECT jsonb_agg(jsonb_build_object('kind', g.kind, 'account_id', g.account_id, 'name', g.name,
                                                            'slots', g.slots) ORDER BY g.kind <> 'STATEMENT', g.name, g.kind)
        FROM (SELECT s ->> 'kind' AS kind, s ->> 'account_id' AS account_id,
                     (SELECT a.display_name FROM public.tfai_account a WHERE a.company_id = p_company
                        AND a.id = public.tfai_uuid(s ->> 'account_id')) AS name,
                     jsonb_agg(jsonb_build_object('start', s ->> 'slot_start', 'end', s ->> 'slot_end', 'state',
                       CASE WHEN s ->> 'state' = 'MISSING' AND (s ->> 'slot_end')::date >= public.tfai_today() THEN 'NOT_DUE'
                            ELSE s ->> 'state' END) ORDER BY s ->> 'slot_start') AS slots
                FROM jsonb_array_elements(public.tfai_expected_slots(p_company, f.id)) s
               GROUP BY 1, 2, 3) g), '[]'::jsonb)$a$,
$a$public.tfai_overview_year(p_company, f$a$],
    ['public.tfai_year_review_json(uuid, tfai_fiscal_period)',
$a$p_company, per),
    'review$a$,
$a$p_company, per),
    'filed', CASE WHEN public.tfai_year_filed(p_company, per) THEN public.tfai_filed_differs(p_company, per) END,
    'review$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'year_review', 'year_review_set') THEN$a$,
$a$'year_review', 'year_review_set', 'fiscal_period_list') THEN$a$]];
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

REVOKE ALL ON FUNCTION
  public.tfai_year_present(uuid),
  public.tfai_year_waiting(uuid, boolean),
  public.tfai_overview_year(uuid, public.tfai_fiscal_period),
  public.tfai_worklist_year_do(uuid, jsonb),
  public.tfai_originals(uuid, jsonb),
  public.tfai_decision_about(uuid, jsonb),
  public.tfai_change_reasons(),
  public.tfai_change_reason(jsonb, boolean),
  public.tfai_filed_differs(uuid, public.tfai_fiscal_period),
  public.tfai_year_filed(uuid, public.tfai_fiscal_period),
  public.tfai_filed_of(uuid, date[]),
  public.tfai_reason_needed(jsonb),
  public.tfai_folder_period(uuid, text),
  public.tfai_page_auto(jsonb, text),
  public.tfai_page_company(bigint),
  public.tfai_web_page(jsonb, text, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  public.tfai_worklist_year_do(uuid, jsonb),
  public.tfai_page_auto(jsonb, text),
  public.tfai_page_company(bigint),
  public.tfai_web_page(jsonb, text, jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

UPDATE public.tfai_tool SET client_use = 'READ', params = params || '{waiting}'::text[], types = types || '{"waiting": {"type": "boolean"}}', description = description || ' With waiting true: how much waits in each year, the present one, and whether its return is recorded with the CRA or it is closed.' WHERE name = 'fiscal_period_list';
UPDATE public.tfai_tool SET params = '{fiscal_year,period_end}', types = types || '{"fiscal_year": {"type": "integer"}}', description = description || ' With fiscal_year or period_end also the papers of that fiscal year.' WHERE name = 'worklist';
UPDATE public.tfai_tool SET params = params || '{reason_code}'::text[], description = description || ' reason_code: one of WRONG_ACCOUNT, WRONG_AMOUNT, WRONG_DATE, WRONG_TEXT, RECORDED_TWICE, LATE_DOCUMENT, WRONG_DOCUMENT, CPA_ENTRY, CRA_NOTICE, OTHER; a year whose return is recorded with the CRA needs a reason, and the answer lists the lines of the return that differ from today''s figures (filed).' WHERE name = ANY ('{inbox_decide,line_classify,line_correct,cpa_adjustment_record}');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 65;
UPDATE public.tfai_instance SET schema_head = 65;
DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v; END IF;
END
$cls$;
