-- The way back of real_year_out.sql.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
-- Each piece replaces one place of the function as it is at schema head 80; a place that is not there exactly once stops the migration.
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_rec_open(uuid, public.tfai_fiscal_period)',
$a$r.kind NOT IN ('COMPANY_PAPER', 'CRA_LETTER', 'INVOICE', 'BILL', 'RECEIPT', 'OTHER')$a$,
$a$r.kind NOT IN ('COMPANY_PAPER', 'CRA_LETTER', 'INVOICE', 'BILL', 'RECEIPT')$a$],
    ['public.tfai_rec_open(uuid, public.tfai_fiscal_period)',
$a$FROM public.tfai_invoice_review_rows(p_company, NULL, per) r WHERE r.state = 'WAITING'
       AND NOT coalesce(r.issue < (SELECT min(f.start_date) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN'), false) HAVING count(*) > 0  -- one dated before the first fiscal year belongs to no year: it stays on the page of the review$a$,
$a$FROM public.tfai_invoice_review_rows(p_company, NULL, per) r WHERE r.state = 'WAITING' HAVING count(*) > 0$a$],
    ['public.tfai_rec_open(uuid, public.tfai_fiscal_period)',
$a$(public.tfai_source_folder(p_company, w.source_id) ->> 'year')::int = y.no
       AND (w.kind IS NULL OR w.kind = 'GL_DETAIL' OR (w.kind = 'TRIAL_BALANCE' AND coalesce(w.period_to BETWEEN per.start_date AND per.end_date, true))) HAVING count(*) > 0  -- only a report whose figures the reconciliation uses
    UNION ALL SELECT 11,$a$,
$a$(public.tfai_source_folder(p_company, w.source_id) ->> 'year')::int = y.no HAVING count(*) > 0
    UNION ALL SELECT 11,$a$],
    ['public.tfai_rec_open(uuid, public.tfai_fiscal_period)',
$a$jsonb_build_object('code', 'EARLY_ROWS', 'count', count(*), 'year', coalesce(per.year_name, public.tfai_fiscal_year_no(per)::text))$a$,
$a$jsonb_build_object('code', 'EARLY_ROWS', 'count', count(*))$a$],
    ['public.tfai_invoice_roles(uuid)',
$a$coalesce(nullif(c.account_type, ''), (SELECT CASE m.grp WHEN 'EXPENSE' THEN 'Expense' WHEN 'INCOME' THEN 'Income' END FROM matched m WHERE m.source_key = lower(a.account)), '') AS type,$a$,
$a$coalesce(c.account_type, '') AS type,$a$],
    ['public.tfai_invoice_roles(uuid)',
$a$  -- the account of the own chart that a name of the ledger was given to: its group, and the bank account or card it stands for
  matched AS MATERIALIZED (SELECT q.source_key, k.grp, k.bank_account_id FROM (SELECT DISTINCT ON (m.source_key) m.source_key, m.account_id FROM public.tfai_account_match m WHERE m.company_id = p_company ORDER BY m.source_key, m.version_no DESC) q
                             JOIN public.tfai_chart_account k ON k.company_id = p_company AND k.id = q.account_id),
  n AS (SELECT a.account, coalesce(c.account_name, '')$a$,
$a$  n AS (SELECT a.account, coalesce(c.account_name, '')$a$],
    ['public.tfai_invoice_roles(uuid)',
$a$FROM jsonb_each_text((public.tfai_recon_rules_current(p_company)).ledger_accounts)
           UNION SELECT m.source_key FROM matched m WHERE m.bank_account_id IS NOT NULL),$a$,
$a$FROM jsonb_each_text((public.tfai_recon_rules_current(p_company)).ledger_accounts)),$a$],
    ['public.tfai_invoice_roles(uuid)',
$a$subcontract\w*|office|legal|accounting|parking|allowances?(?! for)|mileage|fuel|gas|gasoline|maintenance|leases?|leasing|subscriptions?|internet|phone|postage|courier|training|dues|licen[cs]es?)\M') THEN 'COST'$a$,
$a$subcontract\w*|office|legal|accounting)\M') THEN 'COST'$a$],
    ['public.tfai_tax_returns(uuid, public.tfai_fiscal_period)',
$a$  g AS (SELECT * FROM public.tfai_gst_registration(p_company)),
  -- without the review and the check of the invoices nobody knows whom the company paid: then the answer is open, not no
  inv AS MATERIALIZED (SELECT i.issue, i.state FROM public.tfai_invoice_review_rows(p_company, 'EXPENSE', NULL::public.tfai_fiscal_period) i),
  w AS MATERIALIZED (SELECT c.y, (SELECT count(*) FROM inv WHERE inv.state = 'WAITING' AND coalesce(extract(year FROM inv.issue)::int, c.y) = c.y) AS waits,
        EXISTS (SELECT 1 FROM inv JOIN public.tfai_fiscal_period f ON f.company_id = p_company AND f.status <> 'WITHDRAWN' AND inv.issue BETWEEN f.start_date AND f.end_date
                 WHERE inv.state = 'ACCEPTED' AND extract(year FROM inv.issue)::int = c.y AND (public.tfai_invoice_latest(p_company, 'EXPENSE', f.id)).id IS NULL) AS unchecked FROM c),
$a$,
$a$  g AS (SELECT * FROM public.tfai_gst_registration(p_company)),
$a$],
    ['public.tfai_tax_returns(uuid, public.tfai_fiscal_period)',
$a$WHEN q.open > 0 OR c.waits > 0 OR c.unchecked THEN 'UNCERTAIN' ELSE 'NO' END, CASE WHEN q.yes > 0 THEN$a$,
$a$WHEN q.open > 0 THEN 'UNCERTAIN' ELSE 'NO' END, CASE WHEN q.yes > 0 THEN$a$],
    ['public.tfai_tax_returns(uuid, public.tfai_fiscal_period)',
$a$q.open || ' supplier(s) not answered.' WHEN c.waits > 0 THEN c.waits || ' invoice(s) wait for the review.' WHEN c.unchecked THEN 'The invoices are not checked yet.' ELSE 'No supplier$a$,
$a$q.open || ' supplier(s) not answered.' ELSE 'No supplier$a$],
    ['public.tfai_tax_returns(uuid, public.tfai_fiscal_period)',
$a$CASE WHEN q.yes + q.open > 0 OR c.waits > 0 OR c.unchecked THEN public.tfai_cra_due(make_date(c.y + 1, 3, 1) - 1) END, 'T4A drafts' FROM w c CROSS$a$,
$a$CASE WHEN q.yes + q.open > 0 THEN public.tfai_cra_due(make_date(c.y + 1, 3, 1) - 1) END, 'T4A drafts' FROM c CROSS$a$],
    ['public.tfai_tax_returns(uuid, public.tfai_fiscal_period)',
$a$SELECT 5, 'T4A_NR', c.y, c.y::text, CASE WHEN q.n > 0 OR c.waits > 0 OR c.unchecked THEN 'UNCERTAIN' ELSE 'NO' END, CASE WHEN q.n > 0 THEN 'Whether a supplier is outside Canada and worked in Canada is not recorded.' WHEN c.waits > 0 THEN c.waits || ' invoice(s) wait for the review.' WHEN c.unchecked THEN 'The invoices are not checked yet.' ELSE 'No supplier above $500.' END, CASE WHEN q.n > 0 OR c.waits > 0 OR c.unchecked THEN public.tfai_cra_due(make_date(c.y + 1, 3, 1) - 1) END, ''
      FROM w c CROSS$a$,
$a$SELECT 5, 'T4A_NR', c.y, c.y::text, CASE WHEN q.n > 0 THEN 'UNCERTAIN' ELSE 'NO' END, CASE WHEN q.n > 0 THEN 'Whether a supplier is outside Canada and worked in Canada is not recorded.' ELSE 'No supplier above $500.' END, CASE WHEN q.n > 0 THEN public.tfai_cra_due(make_date(c.y + 1, 3, 1) - 1) END, ''
      FROM c CROSS$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)',
$a$(o.supplier_key = d.party_key AND ((o.number_key = d.number_key AND NOT (abs(d.issue_date - o.issue_date) > 300 AND o.total_minor <> d.total_minor))  -- the number of a policy or an account comes back each year with another amount
$a$,
$a$(o.supplier_key = d.party_key AND (o.number_key = d.number_key
$a$],
    ['public.tfai_supdoc_duplicates(uuid, public.tfai_supplier_document)',
$a$AND o.number_key = d.number_key AND NOT (abs(o.issue_date - d.issue_date) > 300 AND o.total_minor <> d.total_minor) THEN 'SAME_NUMBER' END)$a$,
$a$AND o.number_key = d.number_key THEN 'SAME_NUMBER' END)$a$],
    ['public.tfai_supplier_key(text)',
$a$  -- a name without any Latin letter or digit has its own key: X and 32 digits of the hash of its letters
  SELECT coalesce(nullif(left(regexp_replace(upper(coalesce(p_text, '')), '[^A-Z0-9]', '', 'g'), 200), ''),
    (SELECT 'X' || upper(left(encode(sha256(convert_to(z.w, 'UTF8')), 'hex'), 32)) FROM (SELECT regexp_replace(upper(coalesce(p_text, '')), '[\u0001-\u00BF\u2000-\u2BFF\u3000-\u303F\uFE30-\uFE4F\uFF00-\uFF0F\uFF1A-\uFF20\uFF3B-\uFF40\uFF5B-\uFF65\uFFE0-\uFFFF]', '', 'g') AS w) z WHERE z.w <> ''))$a$,
$a$  SELECT nullif(left(regexp_replace(upper(coalesce(p_text, '')), '[^A-Z0-9]', '', 'g'), 200), '')$a$],
    ['public.tfai_ai_steps_do(uuid, bigint, jsonb)',
$a$     WHERE x.kind = 'TIMESHEET_PAYROLL' AND EXISTS (SELECT 1 FROM public.tfai_employee m WHERE m.company_id = p_company)  -- a timesheet belongs to an employee
       AND NOT EXISTS (SELECT 1 FROM public.tfai_timesheet_reading g$a$,
$a$     WHERE x.kind = 'TIMESHEET_PAYROLL' AND NOT EXISTS (SELECT 1 FROM public.tfai_timesheet_reading g$a$],
    ['public.tfai_check_ledger(uuid, bigint, public.tfai_fiscal_period)',
$a$'account', (SELECT string_agg(z.a ->> 'account', ', ' ORDER BY z.n) FROM jsonb_array_elements(q.accounts) WITH ORDINALITY z (a, n))$a$,
$a$'account', q.accounts #>> '{0,account}'$a$],
    ['public.tfai_report_trial_balance(uuid, integer, public.tfai_fiscal_period)',
$a$' does not agree with the trial balance of ' || q.day || '. Accounts that differ: ' || (SELECT string_agg(z.a ->> 'account', ', ' ORDER BY z.n) FROM jsonb_array_elements(q.accounts) WITH ORDINALITY z (a, n)) || '.' END$a$,
$a$' does not agree with the trial balance of ' || q.day || '.' END$a$],
    ['public.tfai_tax_compare_do(uuid, bigint, jsonb)',
$a$'compared', public.tfai_tax_compared(p_company, per, x),
      'trial_balance', CASE WHEN x #>> '{tb,source_id}' IS NOT NULL THEN jsonb_build_object('source_id', x #> '{tb,source_id}', 'day', x #> '{tb,day}', 'name', (SELECT s.original_filename FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = (x #>> '{tb,source_id}')::uuid)) END,$a$,
$a$'compared', public.tfai_tax_compared(p_company, per, x),$a$],
    ['public.tfai_year_import_list_do(uuid, bigint, jsonb)',
$a$    -- rows before the first fiscal year without an answer, and the year in which they are answered
    'early_open', (SELECT jsonb_build_object('rows', n.n, 'fiscal_year', public.tfai_fiscal_year_no(f.y), 'period_end', (f.y).end_date) FROM (SELECT q AS y FROM public.tfai_fiscal_period q WHERE q.company_id = p_company AND q.status <> 'WITHDRAWN' ORDER BY q.start_date LIMIT 1) f
                     CROSS JOIN (SELECT count(*) AS n FROM public.tfai_early_rows(p_company) e WHERE e.answer IS NULL) n WHERE n.n > 0),
    'early', CASE WHEN per.start_date$a$,
$a$    'early', CASE WHEN per.start_date$a$],
    ['public.tfai_invoice_decide_do(uuid, bigint, jsonb)',
$a$     WHERE NOT p ? 'in_list' AND (public.tfai_invoice_latest(p_company, d.side, f0.id)).id IS NOT NULL ORDER BY d.side, f0.end_date LOOP  -- a list makes them once, at its end$a$,
$a$     WHERE (public.tfai_invoice_latest(p_company, d.side, f0.id)).id IS NOT NULL ORDER BY d.side, f0.end_date LOOP$a$],
    ['public.tfai_invoice_decide_do(uuid, bigint, jsonb)',
$a$jsonb_strip_nulls(jsonb_build_object('mark', v_mark, 'list', p -> 'in_list', 'title', left(v_title, 120)$a$,
$a$jsonb_strip_nulls(jsonb_build_object('mark', v_mark, 'title', left(v_title, 120)$a$],
    ['public.tfai_tool_invoice_mark(jsonb)',
$a$  IF p ? 'invoices' THEN RETURN public.tfai_invoice_accept_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END IF;
  RETURN public.tfai_invoice_decide_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p - 'in_list');$a$,
$a$  RETURN public.tfai_invoice_decide_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);$a$],
    ['public.tfai_invoice_review_page(uuid, bigint, text, public.tfai_fiscal_period, jsonb)',
$a$  v_only boolean := coalesce(p ->> 'filter', '') = 'QUESTION';
  v_clear jsonb := '[]'::jsonb;
  v_more boolean := false;
  k record;$a$,
$a$  v_only boolean := coalesce(p ->> 'filter', '') = 'QUESTION';$a$],
    ['public.tfai_invoice_review_page(uuid, bigint, text, public.tfai_fiscal_period, jsonb)',
$a$  IF p ->> 'filter' = 'CLEAR' THEN  -- the list of those without any question: at most 50 at a time
    FOR k IN SELECT q.x FROM jsonb_array_elements(v_rows) WITH ORDINALITY q (x, n) WHERE q.x ->> 'state' = 'WAITING' AND q.x ->> 'ai' = 'OK' ORDER BY q.n LOOP
      CONTINUE WHEN public.tfai_invoice_not_clear(p_company, (k.x ->> 'source_id')::uuid, (k.x ->> 'record_id')::uuid) IS NOT NULL;
      IF jsonb_array_length(v_clear) = 50 THEN v_more := true; EXIT; END IF;
      v_clear := v_clear || jsonb_build_array(k.x - '{state,ai,question,given}'::text[] || jsonb_strip_nulls(jsonb_build_object(
        'account', (SELECT w.account FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.source_id = (k.x ->> 'source_id')::uuid AND w.actor = 'AI' ORDER BY w.seq DESC LIMIT 1),
        'copy_file_id', (SELECT r.copy_file_id FROM public.tfai_extraction_record r WHERE r.company_id = p_company AND r.id = (k.x ->> 'record_id')::uuid))));
    END LOOP;
    RETURN jsonb_build_object('rows', v_rows, 'filter', 'CLEAR', 'clear', v_clear, 'clear_more', v_more,
      'accounts', (SELECT coalesce(jsonb_agg(jsonb_build_object('account', a.account, 'name', a.name) ORDER BY a.account), '[]'::jsonb) FROM public.tfai_invoice_roles(p_company) a WHERE a.account IN (SELECT z ->> 'account' FROM jsonb_array_elements(v_clear) z)));
  END IF;
  IF v_pick IS NULL OR p ? 'after' THEN$a$,
$a$  IF v_pick IS NULL OR p ? 'after' THEN$a$],
    ['public.tfai_tax_tb(uuid, public.tfai_fiscal_period)',
$a$FROM public.tfai_gifi_map(p_company) m ORDER BY lower(m.account_code), m.line_no)$a$,
$a$FROM public.tfai_coa_map(p_company) m ORDER BY lower(m.account_code), m.line_no)$a$],
    ['public.tfai_paper_list_do(uuid, bigint, jsonb)',
$a$FROM public.tfai_gifi_map(p_company) m WHERE m.active)$a$,
$a$FROM public.tfai_coa_map(p_company) m WHERE m.active)$a$],
    ['public.tfai_coa_map_get_do(uuid, jsonb)',
$a$  IF r.id IS NULL THEN r := public.tfai_ledger_report_current(p_company, 'TRIAL_BALANCE', NULL); END IF;  -- without a chart the accounts of the trial balances
  IF r.id IS NULL THEN
$a$,
$a$  IF r.id IS NULL THEN
$a$],
    ['public.tfai_coa_map_get_do(uuid, jsonb)',
$a$INTO v_accts FROM public.tfai_gifi_map(p_company) m;$a$,
$a$INTO v_accts FROM public.tfai_coa_map(p_company) m;$a$],
    ['public.tfai_coa_map_get_do(uuid, jsonb)',
$a$    'state', CASE r.kind WHEN 'TRIAL_BALANCE' THEN 'TRIAL_BALANCE' ELSE 'MAPPED' END,$a$,
$a$    'state', 'MAPPED',$a$],
    ['public.tfai_coa_map_get_do(uuid, jsonb)',
$a$FROM public.tfai_gifi_map(p_company) m));$a$,
$a$FROM public.tfai_coa_map(p_company) m));$a$],
    ['public.tfai_coa_gifi_set_do(uuid, bigint, jsonb)',
$a$  PERFORM public.tfai_call_guard(p_company, p_user);
  IF p ? 'codes' THEN RETURN public.tfai_coa_gifi_list(p_company, p_user, p); END IF;
$a$,
$a$  PERFORM public.tfai_call_guard(p_company, p_user);
$a$],
    ['public.tfai_coa_gifi_set_do(uuid, bigint, jsonb)',
$a$  SELECT * INTO m FROM public.tfai_gifi_map(p_company) x WHERE x.account_code = v_code;
  IF NOT FOUND THEN PERFORM public.tfai_refuse('E-ACCOUNT-UNMAPPED', jsonb_build_object('field', 'account_code')); END IF;
  r.id := m.report_id;
$a$,
$a$  r := public.tfai_ledger_report_current(p_company, 'CHART_OF_ACCOUNTS', NULL);
  IF r.id IS NULL THEN PERFORM public.tfai_refuse('E-ACCOUNT-UNMAPPED', jsonb_build_object('field', 'account_code')); END IF;
  SELECT * INTO m FROM public.tfai_coa_map(p_company) x WHERE x.account_code = v_code;
  IF NOT FOUND THEN PERFORM public.tfai_refuse('E-ACCOUNT-UNMAPPED', jsonb_build_object('field', 'account_code')); END IF;
$a$],
    ['public.tfai_decision_subject_coa_gifi(uuid, jsonb)',
$a$  SELECT CASE WHEN jsonb_typeof(p -> 'codes') = 'array' THEN jsonb_build_object('codes', (
    SELECT jsonb_agg(jsonb_build_array(x.v ->> 'account_code', m.report_id, m.active, m.gifi_code, m.gifi_basis, (SELECT max(g.version_no) FROM public.tfai_coa_gifi g WHERE g.company_id = p_company AND g.account_code = m.account_code)) ORDER BY x.n)
      FROM jsonb_array_elements(p -> 'codes') WITH ORDINALITY x (v, n) LEFT JOIN public.tfai_gifi_map(p_company) m ON m.account_code = btrim(coalesce(x.v ->> 'account_code', '')))) ELSE jsonb_build_object('account_code', p ->> 'account_code',$a$,
$a$  SELECT jsonb_build_object('account_code', p ->> 'account_code',$a$],
    ['public.tfai_decision_subject_coa_gifi(uuid, jsonb)',
$a$FROM public.tfai_gifi_map(p_company) m
$a$,
$a$FROM public.tfai_coa_map(p_company) m
$a$],
    ['public.tfai_decision_subject_coa_gifi(uuid, jsonb)',
$a$AND g.account_code = btrim(coalesce(p ->> 'account_code', '')))) END$a$,
$a$AND g.account_code = btrim(coalesce(p ->> 'account_code', ''))))$a$],
    ['public.tfai_tax_figures(jsonb)',
$a$t AS (SELECT x -> 'totals' AS t WHERE public.tfai_tax_tb_known(x -> 'tb'))$a$,
$a$t AS (SELECT x -> 'totals' AS t WHERE x #>> '{tb,state}' = 'OK')$a$],
    ['public.tfai_tax_figures(jsonb)',
$a$WHERE l ->> 'code' ~ '^[0-9]' AND public.tfai_tax_tb_known(x -> 'tb'))$a$,
$a$WHERE l ->> 'code' ~ '^[0-9]' AND x #>> '{tb,state}' = 'OK')$a$],
    ['public.tfai_tax_figures(jsonb)',
$a$FROM g WHERE public.tfai_tax_tb_known(x -> 'tb') AND g.code NOT IN$a$,
$a$FROM g WHERE x #>> '{tb,state}' = 'OK' AND g.code NOT IN$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$  v_ok boolean := tb ->> 'state' = 'OK';
  v_part boolean := tb ->> 'state' = 'OK' AND NOT public.tfai_tax_tb_known(tb);  -- an account of unknown kind: the figures below rest on a part of the books, none of them is shown$a$,
$a$  v_ok boolean := tb ->> 'state' = 'OK';$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$  IF v_ok AND NOT v_part AND v_net < 0 THEN$a$,
$a$  IF v_ok AND v_net < 0 THEN$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$    IF NOT v_part THEN v_ask := v_ask || public.tfai_tax_point('DONATION_LIMIT', NULL, v_donation); END IF; v_donation$a$,
$a$    v_ask := v_ask || public.tfai_tax_point('DONATION_LIMIT', NULL, v_donation); v_donation$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$IF NOT v_part THEN v_ask := v_ask || public.tfai_tax_point('LOSS_ABOVE_INCOME', public.tfai_tax_word('NET_CAPITAL_LOSS'), v_caploss - v_left); END IF;$a$,
$a$v_ask := v_ask || public.tfai_tax_point('LOSS_ABOVE_INCOME', public.tfai_tax_word('NET_CAPITAL_LOSS'), v_caploss - v_left);$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$IF NOT v_part THEN v_ask := v_ask || public.tfai_tax_point('LOSS_ABOVE_INCOME', public.tfai_tax_word('NON_CAPITAL_LOSS'), v_loss - v_left); END IF;$a$,
$a$v_ask := v_ask || public.tfai_tax_point('LOSS_ABOVE_INCOME', public.tfai_tax_word('NON_CAPITAL_LOSS'), v_loss - v_left);$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$  IF v_ok AND NOT v_part AND v_more > 0 THEN$a$,
$a$  IF v_ok AND v_more > 0 THEN$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$(t ->> 'assets')::bigint >= 1000000000)),
      (8, 'KIND_UNKNOWN', v_part)) q (n, code, bad)$a$,
$a$(t ->> 'assets')::bigint >= 1000000000))) q (n, code, bad)$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$'totals', CASE WHEN v_part THEN (SELECT jsonb_object_agg(e.key, CASE WHEN e.key = 'unknown' THEN e.value ELSE 'null'::jsonb END) FROM jsonb_each(t) e) ELSE t END,
    'sch1', CASE WHEN v_part THEN (SELECT jsonb_agg(CASE WHEN z ->> 'code' IN ('A', '101', '102', '104', '111', '112', '121', '401', '300') THEN z || '{"amount": null}'::jsonb ELSE z END ORDER BY n) FROM jsonb_array_elements(v_one) WITH ORDINALITY q (z, n)) ELSE v_one END,
    'net_income', CASE WHEN v_ok AND NOT v_part THEN v_net END,$a$,
$a$'totals', t, 'sch1', v_one, 'net_income', CASE WHEN v_ok THEN v_net END,$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$'tax_expense', CASE WHEN NOT v_part THEN (t ->> 'tax')::bigint END,$a$,
$a$'tax_expense', (t ->> 'tax')::bigint,$a$],
    ['public.tfai_tax_says()',
$a$    ('NEED_CAPITAL', 'Taxable capital of the year before'), ('KIND_UNKNOWN', 'An account with a balance has neither a known CRA code nor a type. Until it has one, no total and no tax is worked out.'),$a$,
$a$    ('NEED_CAPITAL', 'Taxable capital of the year before'),$a$],
    ['public.tfai_tax_applies(uuid, public.tfai_fiscal_period, jsonb)',
$a$coalesce(f.bcap, 0) > 0 THEN 'APPLICABLE' WHEN f.t ->> 'net' IS NULL THEN 'UNCERTAIN' ELSE 'NOT_APPLICABLE' END,
       CASE WHEN f.net < 0$a$,
$a$coalesce(f.bcap, 0) > 0 THEN 'APPLICABLE' ELSE 'NOT_APPLICABLE' END,
       CASE WHEN f.net < 0$a$],
    ['public.tfai_tax_applies(uuid, public.tfai_fiscal_period, jsonb)',
$a$WHEN f.t ->> 'net' IS NULL THEN 'The result of the year is not known.' ELSE 'No loss of this year and no confirmed loss of earlier years.' END$a$,
$a$ELSE 'No loss of this year and no confirmed loss of earlier years.' END$a$],
    ['public.tfai_tax_applies(uuid, public.tfai_fiscal_period, jsonb)',
$a$(510, '510', 'Ontario corporate minimum tax', CASE WHEN f.y ->> 'associated' = 'NO' AND f.t ->> 'assets' IS NOT NULL THEN$a$,
$a$(510, '510', 'Ontario corporate minimum tax', CASE WHEN f.y ->> 'associated' = 'NO' THEN$a$],
    ['public.tfai_tax_applies(uuid, public.tfai_fiscal_period, jsonb)',
$a$       CASE WHEN f.t ->> 'assets' IS NULL THEN 'The assets and the revenue of the year are not known.' WHEN f.y ->> 'associated' = 'NO' THEN CASE WHEN (f.t ->> 'assets')$a$,
$a$       CASE WHEN f.y ->> 'associated' = 'NO' THEN CASE WHEN (f.t ->> 'assets')$a$],
    ['public.tfai_form_totals(jsonb, bigint)',
$a$  -- an account with a balance and without a known code: the totals that its kind belongs to are not known, with an unknown kind none is
  h AS MATERIALIZED (SELECT DISTINCT CASE coalesce(z ->> 'side', CASE WHEN z ->> 'part' IN ('CA', 'FA') THEN 'ASSET' WHEN z ->> 'part' IN ('CL', 'LL') THEN 'LIABILITY' WHEN z ->> 'part' = 'EQ' THEN 'EQUITY' END)
                                                          WHEN 'ASSET' THEN '{1599,2008,2009,2178,2179,2589,2599}' WHEN 'LIABILITY' THEN '{3139,3450,3499,3640}' WHEN 'EQUITY' THEN '{3600,3620,3640,3660,3849}'
                                                          WHEN 'REVENUE' THEN '{8089,8299,8519,9369,9970}' WHEN 'EXPENSE' THEN '{8518,8519,9367,9368,9369,9970}' END::text[] AS codes FROM public.tfai_form_uncoded(p_rows) z),
  s AS (SELECT coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '1000' AND '1599'), 0)$a$,
$a$  s AS (SELECT coalesce(sum(k.b) FILTER (WHERE k.g BETWEEN '1000' AND '1599'), 0)$a$],
    ['public.tfai_form_totals(jsonb, bigint)',
$a$  SELECT v.c, v.l, CASE WHEN NOT EXISTS (SELECT 1 FROM h WHERE h.codes IS NULL OR v.c = ANY (h.codes)) THEN v.a END FROM s CROSS JOIN$a$,
$a$  SELECT v.c, v.l, v.a FROM s CROSS JOIN$a$],
    ['public.tfai_tax_figures(jsonb)',
$a$('3600', 'Retained earnings with the result of the year', (SELECT q.amount FROM public.tfai_form_totals(x #> '{tb,rows}', (t.t ->> 'net')::bigint) q WHERE q.code = '3600'), false)$a$,
$a$('3600', 'Retained earnings with the result of the year', coalesce((SELECT sum(g.amount) FROM g WHERE g.code BETWEEN '3600' AND '3849'), 0)::bigint + (t.t ->> 'net')::bigint, false)$a$],
    ['public.tfai_tax_figures(jsonb)',
$a$('3849', 'Retained earnings, end', (SELECT q.amount FROM public.tfai_form_totals(x #> '{tb,rows}', (t.t ->> 'net')::bigint) q WHERE q.code = '3849'), true)$a$,
$a$('3849', 'Retained earnings, end', coalesce((SELECT sum(g.amount) FROM g WHERE g.code BETWEEN '3600' AND '3849'), 0)::bigint + (t.t ->> 'net')::bigint, true)$a$],
    ['public.tfai_form_schedule_1(jsonb)',
$a$(SELECT CASE WHEN coalesce(bool_and(s.amount IS NOT NULL), true) THEN coalesce(sum(s.amount), 0)::bigint END FROM s WHERE s.code <> 'A' AND NOT s.less)$a$,
$a$(SELECT coalesce(sum(s.amount), 0)::bigint FROM s WHERE s.code <> 'A' AND NOT s.less)$a$],
    ['public.tfai_form_schedule_1(jsonb)',
$a$(SELECT CASE WHEN coalesce(bool_and(s.amount IS NOT NULL), true) THEN coalesce(-sum(s.amount), 0)::bigint END FROM s WHERE s.code <> 'A' AND s.less)$a$,
$a$(SELECT coalesce(-sum(s.amount), 0)::bigint FROM s WHERE s.code <> 'A' AND s.less)$a$],
    ['public.tfai_paper_t2(uuid, public.tfai_fiscal_period, jsonb)',
$a$public.tfai_form_sheet('Schedule 100', public.tfai_form_empty(x #> '{tb,rows}') || public.tfai_form_balance($a$,
$a$public.tfai_form_sheet('Schedule 100', public.tfai_form_balance($a$],
    ['public.tfai_paper_t2(uuid, public.tfai_fiscal_period, jsonb)',
$a$public.tfai_form_sheet('Schedule 125', public.tfai_form_empty(x #> '{tb,rows}') || public.tfai_form_income(x))$a$,
$a$public.tfai_form_sheet('Schedule 125', public.tfai_form_income(x))$a$],
    ['public.tfai_paper_t2(uuid, public.tfai_fiscal_period, jsonb)',
$a$THEN public.tfai_form_empty(v_open -> 'rows') || public.tfai_form_balance(v_open -> 'rows', 0)$a$,
$a$THEN public.tfai_form_balance(v_open -> 'rows', 0)$a$],
    ['public.tfai_form_opening(uuid, public.tfai_fiscal_period, jsonb)',
$a$a.r ->> 'part' NOT IN ('CA', 'FA', 'CL', 'LL', 'EQ') AND a.start <> 0$a$,
$a$a.r ->> 'part' IN ('RV', 'CS', 'EX', 'FM', 'TX') AND a.start <> 0$a$],
    ['public.tfai_invoice_review_rows(uuid, text, public.tfai_fiscal_period)',
$a$a.result, a.result IS DISTINCT FROM 'OK' OR a.points <> '[]'::jsonb$a$,
$a$a.result, a.result IS DISTINCT FROM 'OK'$a$],
    ['public.tfai_invoice_review_rows(uuid, text, public.tfai_fiscal_period)',
$a$LEFT JOIN LATERAL (SELECT w.result, w.points FROM public.tfai_invoice_review w$a$,
$a$LEFT JOIN LATERAL (SELECT w.result FROM public.tfai_invoice_review w$a$]];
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
DROP FUNCTION public.tfai_invoice_not_clear(uuid, uuid, uuid), public.tfai_invoice_accept_list_do(uuid, bigint, jsonb), public.tfai_gifi_map(uuid), public.tfai_coa_gifi_list(uuid, bigint, jsonb), public.tfai_tax_tb_known(jsonb), public.tfai_form_uncoded(jsonb), public.tfai_form_empty(jsonb);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

UPDATE public.tfai_tool SET params = '{source_id,mark,note,side,values,account,cost,document_kind,reason,reason_code,next_number}', types = '{"values": {"type": "object"}, "next_number": {"type": "boolean"}}',
  description = 'The decision of a person on one invoice, in the web app only: ACCEPTED (it counts and gets its number; values holds the fields that were corrected), REPLACE (a corrected one is requested), REJECTED or NOT_INVOICE with document_kind. A change after a decision needs a reason.' WHERE name = 'invoice_mark';
UPDATE public.tfai_tool SET description = 'The invoices of one fiscal year, or all of them, with the state of the review: waiting, accepted, rejected, to be replaced or not an invoice, and the number each one got. view REVIEW gives the invoices to review with one of them in full: the one of source_id, else the first that waits; after names the one before it, filter QUESTION leaves only those with a question.' WHERE name = 'invoice_documents';
UPDATE public.tfai_tool SET params = '{account_code,gifi_code,reason}', types = '{}',
  description = 'Record the GIFI code (four digits, or null to clear it) of one account of the map, with a reason. Each record is a new version; the ledger''s chart of accounts is not changed. The user''s decision, confirmed in the web app (over MCP it awaits that confirmation).' WHERE name = 'coa_gifi_set';
UPDATE public.tfai_tool SET description = 'The account map of the company from its newest chart-of-accounts export: every account with code, name, type, active and GIFI code (and whether the code is the export''s or the user''s), the snapshot it comes from, and the GIFI coverage: how many accounts have a code and which do not.' WHERE name = 'coa_map_get';

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 79;
UPDATE public.tfai_instance SET schema_head = 79;
