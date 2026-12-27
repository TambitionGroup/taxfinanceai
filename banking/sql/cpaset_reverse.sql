-- Reverse of cpaset_base.sql, cpaset_papers.sql, cpaset_t2.sql and cpaset_out.sql. Refused once a list was changed, a text or the firm was entered, a reason was given or
-- a paper was made, or an entry of the CPA was typed in: these are part of the history of the company.
SET LOCAL ROLE tfai_svc;
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_paper_event) OR EXISTS (SELECT 1 FROM public.tfai_cpa_firm) OR EXISTS (SELECT 1 FROM public.tfai_letter_text) OR EXISTS (SELECT 1 FROM public.tfai_tax_reason)
     OR EXISTS (SELECT 1 FROM public.tfai_cpa_adjustment a WHERE a.record_id IS NULL)
     OR EXISTS (SELECT 1 FROM public.tfai_output o JOIN public.tfai_output_kinds() k ON k.report = o.report WHERE k.basis = 'PAPER') THEN
    RAISE EXCEPTION 'E-PAPER-HISTORY: papers of a fiscal year were chosen or made here, or an entry was typed in; this migration is not taken back';
  END IF;
END
$guard$;
RESET ROLE;
DELETE FROM public.tfai_user_decision_tool WHERE delivered_by = 'NEXT-5-PAPERS';
DELETE FROM public.tfai_tool WHERE name = ANY ('{paper_list,paper_propose,paper_choose,paper_make,cpa_firm_set,letter_text_set,tax_compare,tax_difference_explain}');
UPDATE public.tfai_tool SET params = ARRAY(SELECT x FROM unnest(params) WITH ORDINALITY u (x, n) WHERE x <> ALL ('{entry_date,description,reference,lines,amount}') ORDER BY n), types = types - 'lines', description = replace(description, ' action ENTER: an entry typed in by hand, with kind, entry_date, reference (what it rests on, for example a notice of the CRA) and description; BOOK with lines (account, debit or credit), TAX_ONLY with amount; evidence_source_id names the document.', '') WHERE name = 'cpa_adjustment_record';
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_output_kinds()',
$a$    ('ARCHIVE_ZIP', '00', 'Archive', '90-Archive/YYYY', '{ZIP}', 'EVENT', NULL),
    ('FINANCIAL_STATEMENTS', 'P01', 'Financial statements', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('ADJUSTED_TRIAL_BALANCE', 'P02', 'Trial balance and adjusting entries', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('SHAREHOLDER_ADVANCES', 'P03', 'Shareholder advances', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('T2_RETURN', 'P04', 'T2 return with T183', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('LETTER_T2', 'P05', 'Letter - T2 filing and payment', '40-CPA-Worksheets/YYYY', '{PDF}', 'PAPER', NULL),
    ('LETTER_TAX_INSTALMENTS', 'P06', 'Letter - corporate tax instalments', '40-CPA-Worksheets/YYYY', '{PDF}', 'PAPER', NULL),
    ('HST_INSTALMENT_INSTRUCTIONS', 'P07', 'Letter - HST instalment instructions', '40-CPA-Worksheets/YYYY', '{PDF}', 'PAPER', NULL),
    ('LETTER_HST_INSTALMENTS', 'P08', 'Letter - HST instalments', '40-CPA-Worksheets/YYYY', '{PDF}', 'PAPER', NULL),
    ('LETTER_HST_PAYMENT', 'P09', 'Letter - payment of the HST return', '40-CPA-Worksheets/YYYY', '{PDF}', 'PAPER', NULL),
    ('GST_WORKING_COPY', 'P10', 'GST-HST return working copy', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('ENGAGEMENT_LETTERS', 'P11', 'Engagement and representation letters', '40-CPA-Worksheets/YYYY', '{PDF}', 'PAPER', NULL),
    ('COURTESY_LETTER', 'P12', 'Legal courtesy letter', '40-CPA-Worksheets/YYYY', '{PDF}', 'PAPER', NULL),
    ('PAPER_INVENTORY', 'P21', 'Inventory and cost of sales', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_RECEIVABLES', 'P22', 'Receivables and doubtful accounts', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_INVESTMENTS', 'P23', 'Investments', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_LOANS', 'P24', 'Loans and interest', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_ASSETS', 'P25', 'Assets and capital cost allowance', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_LEASES', 'P26', 'Leases', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_PREPAID', 'P27', 'Prepaid and accrued costs', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_PAYROLL', 'P28', 'Payroll against ledger and CRA payments', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_GST', 'P29', 'GST-HST against ledger and returns', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_RELATED_PARTIES', 'P30', 'Transactions with related parties', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_CURRENCY', 'P31', 'Foreign currency', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_DIVIDENDS', 'P32', 'Dividends', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('PAPER_PAYABLES', 'P33', 'Payables and accrued liabilities', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL),
    ('FREE_PAPER', 'P40', 'Paper', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'PAPER', NULL)$a$,
$a$    ('ARCHIVE_ZIP', '00', 'Archive', '90-Archive/YYYY', '{ZIP}', 'EVENT', NULL)$a$],
    ['public.tfai_output_request_do(uuid,bigint,jsonb)',
$a$FROM public.tfai_output_kinds() x WHERE x.basis NOT IN ('EVENT', 'PAPER')))::text;$a$,
$a$FROM public.tfai_output_kinds() x WHERE x.basis <> 'EVENT'))::text;$a$],
    ['public.tfai_output_request_do(uuid,bigint,jsonb)',
$a$WHERE x.report = p ->> 'report' AND x.basis NOT IN ('EVENT', 'PAPER');$a$,
$a$WHERE x.report = p ->> 'report' AND x.basis <> 'EVENT';$a$],
    ['public.tfai_output_order(uuid,bigint,text,integer,text,jsonb,uuid)',
$a$CASE WHEN k.basis IN ('FISCAL', 'CALENDAR', 'PAPER') THEN v_year END$a$,
$a$CASE WHEN k.basis IN ('FISCAL', 'CALENDAR') THEN v_year END$a$],
    ['public.tfai_output_list_do(uuid,bigint,jsonb)',
$a$FROM public.tfai_output_kinds() k WHERE k.basis NOT IN ('EVENT', 'PAPER')),$a$,
$a$FROM public.tfai_output_kinds() k WHERE k.basis <> 'EVENT'),$a$],
    ['public.tfai_year_relabel(uuid,jsonb)',
$a$CASE WHEN k.basis IN ('FISCAL', 'PAPER') AND o.state = 'REQUESTED' AND o.tries = 0$a$,
$a$CASE WHEN k.basis = 'FISCAL' AND o.state = 'REQUESTED' AND o.tries = 0$a$],
    ['public.tfai_year_relabel(uuid,jsonb)',
$a$k.report = o.report AND k.basis IN ('FISCAL', 'EVENT', 'PAPER') AND f.company_id = p_company$a$,
$a$k.report = o.report AND k.basis IN ('FISCAL', 'EVENT') AND f.company_id = p_company$a$],
    ['public.tfai_year_relabel(uuid,jsonb)',
$a$AND k.report = o.report AND k.basis IN ('FISCAL', 'EVENT', 'PAPER');$a$,
$a$AND k.report = o.report AND k.basis IN ('FISCAL', 'EVENT');$a$],
    ['public.tfai_output_totals(jsonb)',
$a$       OR jsonb_array_length(sh -> 'rows') > 20000 OR (sh ? 'page' AND jsonb_typeof(sh -> 'page') <> 'boolean')
       OR (sh ? 'text' AND (sh -> 'text' <> 'true'::jsonb OR jsonb_array_length(sh -> 'columns') <> 1 OR sh #>> '{columns,0,type}' IS DISTINCT FROM 'TEXT'))
       OR (sh ? 'marks' AND CASE WHEN jsonb_typeof(sh -> 'marks') = 'array' THEN jsonb_array_length(sh -> 'marks') <> jsonb_array_length(sh -> 'rows') OR EXISTS (SELECT 1 FROM jsonb_array_elements(sh -> 'marks') m WHERE m NOT IN ('""', '"H"', '"S"', '"T"')) ELSE true END)$a$,
$a$       OR jsonb_array_length(sh -> 'rows') > 20000$a$],
    ['public.tfai_output_totals(jsonb)',
$a$     OR coalesce(s ->> 'layout', 'SLIP') NOT IN ('FORM', 'SLIP', 'PAPER', 'LETTER') OR (s ->> 'layout' = 'FORM' AND jsonb_array_length(s -> 'sheets') <> 1)
     OR (s ->> 'layout' IN ('PAPER', 'LETTER') AND (coalesce(btrim(s ->> 'draft'), '') = '' OR jsonb_typeof(s -> 'head') IS DISTINCT FROM 'object' OR coalesce(btrim(s #>> '{head,company}'), '') = '')) THEN$a$,
$a$     OR coalesce(s ->> 'layout', 'SLIP') NOT IN ('FORM', 'SLIP') OR (s ->> 'layout' = 'FORM' AND jsonb_array_length(s -> 'sheets') <> 1) THEN$a$],
    ['public.tfai_cpa_collect(uuid,bigint,public.tfai_fiscal_period)',
$a$  v_out := v_out || public.tfai_paper_package(p_company, p_user, per);  -- the papers of the year stand first
  FOR k IN SELECT q.*, o.title, o.basis FROM public.tfai_cpa_papers() q JOIN$a$,
$a$  FOR k IN SELECT q.*, o.title, o.basis FROM public.tfai_cpa_papers() q JOIN$a$],
    ['public.tfai_cpa_step(uuid[])',
$a$WHERE (x.id IS NULL AND (q.n > 0 OR p ->> 'reason' IS DISTINCT FROM 'NO_DATA')) OR x.state = 'FAILED';
$a$,
$a$WHERE x.id IS NULL OR x.state = 'FAILED';
$a$],
    ['public.tfai_cpa_step(uuid[])',
$a$INTO v_gaps FROM jsonb_array_elements(k.papers) p
              JOIN (SELECT y.report, y.n FROM public.tfai_cpa_papers() y WHERE y.needed UNION ALL SELECT y.code, y.n - 100 FROM public.tfai_paper_catalogue() y) q ON q.report = p ->> 'report'
$a$,
$a$INTO v_gaps FROM jsonb_array_elements(k.papers) p JOIN public.tfai_cpa_papers() q ON q.report = p ->> 'report' AND q.needed
$a$],
    ['public.tfai_cpa_why(text)',
$a$WHEN 'YEAR_END' THEN 'No trial balance of the last day of the fiscal year' WHEN 'PAPER_WAITS' THEN 'Waits for an open point of the year'$a$,
$a$WHEN 'YEAR_END' THEN 'No trial balance of the last day of the fiscal year'$a$],
    ['public.tfai_year_open(uuid,public.tfai_fiscal_period)',
$a$FROM public.tfai_year_invoice_rates(p_company, per) v WHERE public.tfai_invoice_rate(p_company, v.currency, v.day) ? 'provisional'
    UNION ALL SELECT 12, x FROM public.tfai_paper_points(p_company, per) x)$a$,
$a$FROM public.tfai_year_invoice_rates(p_company, per) v WHERE public.tfai_invoice_rate(p_company, v.currency, v.day) ? 'provisional')$a$],
    ['public.tfai_ai_steps_do(uuid,bigint,jsonb)',
$a$(7, 'DIFFERENCES', '{2,3,5}'), (8, 'PAPER_LIST', '{5}'), (9, 'PAPER_MAKE', '{7,8}')),$a$,
$a$(7, 'DIFFERENCES', '{2,3,5}')),$a$],
    ['public.tfai_ai_steps_do(uuid,bigint,jsonb)',
$a$AND i ->> 'state' = 'OPEN' AND NOT i ? 'with' AND NOT i ? 'back'
    UNION ALL SELECT k.step, k.what, k.id, k.name FROM public.tfai_paper_steps(p_company, per) k),$a$,
$a$AND i ->> 'state' = 'OPEN' AND NOT i ? 'with' AND NOT i ? 'back'),$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'difference_propose', 'ledger_account_link', 'paper_list', 'paper_propose', 'paper_choose', 'paper_make', 'cpa_firm_set', 'letter_text_set', 'tax_compare', 'tax_difference_explain', 'coa_gifi_set', 'cpa_adjustment_record', $a$,
$a$'difference_propose', 'ledger_account_link', $a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('PAPER_LIST_PROPOSED', 'EVENT', true, 'The list of the CPA papers of fiscal year ' || coalesce(d ->> 'year', '') || ' was worked out: ' || coalesce(d ->> 'items', '0') || ' entries.'),
      ('PAPERS_CHOSEN', 'EVENT', true, 'CPA papers of fiscal year ' || coalesce(d ->> 'year', '') || ': ' || coalesce(d ->> 'items', '0') || CASE d ->> 'state' WHEN 'NEEDED' THEN ' added' WHEN 'NOT_NEEDED' THEN ' set to not needed' ELSE ' left to the list again' END || coalesce(': ' || (d ->> 'reason'), '.')),
      ('CPA_FIRM_SET', 'EVENT', true, 'The details of the CPA firm were changed' || coalesce(': ' || (d ->> 'name'), '') || '.'),
      ('LETTER_TEXT_SET', 'EVENT', true, 'The text of the letter ' || coalesce(d ->> 'name', '') || CASE WHEN d ->> 'standard' = 'true' THEN ' is the standard text again.' ELSE ' was changed, version ' || coalesce(d ->> 'version', '') || '.' END),
      ('TAX_DIFFERENCES_EXPLAINED', 'EVENT', true, 'Comparison with the filed return, fiscal year ' || coalesce(d ->> 'year', '') || ': the reason of ' || coalesce(d ->> 'items', '0') || CASE WHEN d ? 'reason_code' THEN ' lines was recorded.' ELSE ' lines was taken back.' END),
      ('LINES_CONFIRMED', 'EVENT', true, $a$,
$a$      ('LINES_CONFIRMED', 'EVENT', true, $a$],
    ['public.tfai_cpa_adjustment_json(public.tfai_cpa_adjustment)',
$a$    'description', nullif(a.description, ''), 'reference', a.reference,
$a$,
$a$    'description', nullif(a.description, ''),
$a$],
    ['public.tfai_cpa_adjustment_state_of(public.tfai_cpa_adjustment)',
$a$              WHEN a.record_id IS NULL THEN 'IN_TAX_WORKPAPER'  -- typed in: it stands in Schedule 1
              ELSE w.state END
$a$,
$a$              ELSE w.state END
$a$],
    ['public.tfai_cpa_adjustment_withdraw_do(uuid,bigint,jsonb)',
$a$  IF v_state NOT IN ('IDENTIFIED', 'REQUEST_CANCELLED') AND NOT (v_state = 'IN_TAX_WORKPAPER' AND a.record_id IS NULL) THEN
$a$,
$a$  IF v_state NOT IN ('IDENTIFIED', 'REQUEST_CANCELLED') THEN
$a$],
    ['public.tfai_tool_cpa_adjustment_record(jsonb)',
$a$  IF v_action = 'ENTER' THEN RETURN public.tfai_cpa_adjustment_enter_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END IF;
  IF v_action = 'WITHDRAW' THEN  -- R1B-REV-009
$a$,
$a$  IF v_action = 'WITHDRAW' THEN  -- R1B-REV-009
$a$],
    ['public.tfai_tool_cpa_adjustment_record(jsonb)',
$a$  IF v_action NOT IN ('RECORD', 'ENTER', 'WITHDRAW', 'DECLARE_NONE') THEN
$a$,
$a$  IF v_action NOT IN ('RECORD', 'WITHDRAW', 'DECLARE_NONE') THEN
$a$],
    ['public.tfai_calendar_deadline_json(public.tfai_deadline,boolean)',
$a$    || CASE WHEN d.state = 'OPEN' THEN public.tfai_instalment_due(d.company_id, d.rule_id, d.to_date) ELSE '{}'::jsonb END
    || CASE WHEN p_full THEN jsonb_build_object('changes',$a$,
$a$    || CASE WHEN p_full THEN jsonb_build_object('changes',$a$],
    ['public.tfai_home_waits(uuid)',
$a$'due', r.due, 'days', r.due - public.tfai_today(), 'amount', r.open_minor)$a$,
$a$'due', r.due, 'days', r.due - public.tfai_today())$a$],
    ['public.tfai_home_waits(uuid)',
$a$'due', d.due, 'days', d.due - public.tfai_today()) || public.tfai_instalment_due(p_company, d.rule_id, d.to_date) AS j$a$,
$a$'due', d.due, 'days', d.due - public.tfai_today()) AS j$a$],
    ['public.tfai_adjustment_place(uuid,public.tfai_cpa_adjustment,uuid)',
$a$(c.marks > 0 OR c.other_side))) OR (SELECT part.back FROM part) OR bool_and(h.is_now > h.was)$a$,
$a$(c.marks > 0 OR c.other_side))) OR bool_and(h.is_now > h.was)$a$],
    ['public.tfai_adjustment_place(uuid,public.tfai_cpa_adjustment,uuid)',
$a$AND (EXISTS (SELECT 1 FROM c WHERE c.other_side AND c.more <> 0) OR (SELECT part.back FROM part))) AS fits,$a$,
$a$AND EXISTS (SELECT 1 FROM c WHERE c.other_side AND c.more <> 0)) AS fits,$a$],
    ['public.tfai_adjustment_place(uuid,public.tfai_cpa_adjustment,uuid)',
$a$WHERE (l.k, l.debit, l.credit) = (w.k, w.credit, w.debit)) AS other_side,
               (SELECT CASE WHEN w.debit > 0 THEN sum(l.n * (l.debit - l.credit)) < 0 ELSE sum(l.n * (l.debit - l.credit)) > 0 END FROM l WHERE l.k = w.k) AS back FROM w GROUP BY 1, 2, 3, 4),
  -- new rows of one day the other way round on both sides of the entry, whatever their amounts: it may be taken back in part. With no rows of then, only from the day of the entry on
  part AS (SELECT EXISTS (SELECT 1 FROM c WHERE c.more > 0 AND c.back AND (v_had OR c.day >= a.entry_date) GROUP BY c.day HAVING bool_or(c.debit > 0) AND bool_or(c.credit > 0)) AS back)
$a$,
$a$WHERE (l.k, l.debit, l.credit) = (w.k, w.credit, w.debit)) AS other_side FROM w GROUP BY 1, 2, 3, 4)
$a$],
    ['public.tfai_tax_rates()',
$a$('T5_OTHER_CREDIT', '2022-01-01', '2027-12-31', 0.090301, 'S'), ('RDTOH_PART', '2022-04-07', '2027-12-31', 92.0 / 300, 'L')) v (code, f, t, value, k)$a$,
$a$('T5_OTHER_CREDIT', '2022-01-01', '2027-12-31', 0.090301, 'S')) v (code, f, t, value, k)$a$],
    ['public.tfai_tax_rates()',
$a$s.url, CASE WHEN k = 'L' THEN date '2026-12-27' ELSE date '2026-12-24' END FROM (VALUES$a$,
$a$s.url, date '2026-12-24' FROM (VALUES$a$],
    ['public.tfai_tax_rates()',
$a$completing-t5-slip.html'),
    ('L', 'https://laws-lois.justice.gc.ca/eng/acts/I-3.3/section-129.html'))$a$,
$a$completing-t5-slip.html'))$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$'first_year', v_first, 'days', v_days, 'questions', v_ask,
    'work', jsonb_build_object('interest', v_int, 'dividends', v_div, 'deducted', v_ded, 'caploss', v_caploss, 'caploss_open', public.tfai_tax_balance(p_company, 'NET_CAPITAL_LOSS', per), 'loss', v_loss, 'loss_open', public.tfai_tax_balance(p_company, 'NON_CAPITAL_LOSS', per),
      'loss_year', greatest(v_ded + v_caploss - v_net, 0), 'loss_back', to_jsonb(v_back), 'donation', v_donation, 'active', v_active, 'fed_limit', v_l_fed, 'on_limit', v_l_on, 'on_base', v_on_base, 'ref_base', v_ref_base, 'psb_income', v_psb_income, 'rates', rt,
      'rdtoh', CASE WHEN v_state = 'CALCULATED' THEN jsonb_build_object('part1', v_r1, 'part4_e', v_p4e, 'part4_n', v_p4n, 'e_open', v_e, 'n_open', v_n, 'e_end', CASE WHEN v_first OR v_e IS NOT NULL OR v_n IS NOT NULL THEN v_re END, 'n_end', CASE WHEN v_first OR v_e IS NOT NULL OR v_n IS NOT NULL THEN v_rn END) END));$a$,
$a$'first_year', v_first, 'days', v_days, 'questions', v_ask);$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$'38 1/3% of taxable dividends paid, at most the RDTOH at the end of the year'$a$,
$a$'38 1/3% of taxable dividends paid, at most the confirmed RDTOH'$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$CASE WHEN v_ccpc THEN 'Lines 550, 560 and 604 less 430, 608 and 638' ELSE 'Lines 550, 560 and 604 less 430, 608 and 639' END$a$,
$a$'Lines 550, 560 and 604 less 430, 608 and 638'$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$(24, 'T2', CASE WHEN v_ccpc THEN '638' ELSE '639' END, 'General tax reduction', -v_general,$a$,
$a$(24, 'T2', '638', 'General tax reduction', -v_general,$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$    IF v_ccpc THEN v_r1 := greatest(least(round(v_aii * (rt ->> 'RDTOH_PART')::numeric), round(greatest(v_taxable - v_sbd_base, 0) * (rt ->> 'RDTOH_PART')::numeric), v_part1), 0); END IF;
    v_p4e := CASE WHEN v_slip > 0 THEN round(v_part4 * v_se::numeric / v_slip) ELSE 0 END; v_p4n := v_part4 - v_p4e;
    v_re := coalesce(v_e, 0) + v_p4e; v_rn := coalesce(v_n, 0) + v_r1 + v_p4n;
    IF v_first OR v_e IS NOT NULL OR v_n IS NOT NULL THEN
      v_refund := least(round((dv ->> 'eligible')::bigint * f), v_re);
      v_refund := v_refund + least(round((dv ->> 'other')::bigint * f), v_rn + v_re - v_refund);
    ELSE v_refund := 0; END IF;
    IF (dv ->> 'eligible')::bigint + (dv ->> 'other')::bigint > 0 AND NOT (v_first AND v_e IS NULL AND v_n IS NULL) THEN$a$,
$a$    v_refund := least(round((dv ->> 'eligible')::bigint * f), coalesce(v_e, 0));
    v_refund := v_refund + least(round((dv ->> 'other')::bigint * f), coalesce(v_n, 0) + coalesce(v_e, 0) - v_refund);
    IF (dv ->> 'eligible')::bigint + (dv ->> 'other')::bigint > 0 THEN$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$    -- the refund rests on the balances at the end of the year: the confirmed ones at the start with the refundable tax of this year. Eligible dividends draw on ERDTOH, the others on NERDTOH and then on what is left
$a$,
$a$    -- the refund rests on confirmed balances at the start; eligible dividends draw on ERDTOH, the others on NERDTOH and then on what is left
$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$  v_taxable := greatest(v_net - v_donation - v_ded - v_loss - v_caploss, 0);
  -- a loss of this year goes back at most as far as it reaches, the first year before first
  v_left := greatest(v_ded + v_caploss - v_net, 0);
  FOR i IN 1..3 LOOP
    v_have := greatest(coalesce((y ->> ('loss_back_' || i))::bigint, 0), 0);
    v_back[i] := least(v_have, v_left); v_more := v_more + v_have - v_back[i]; v_left := v_left - v_back[i];
  END LOOP;
  IF v_ok AND v_more > 0 THEN v_ask := v_ask || public.tfai_tax_point('LOSS_BACK_ABOVE', NULL, v_more); END IF;
$a$,
$a$  v_taxable := greatest(v_net - v_donation - v_ded - v_loss - v_caploss, 0);
$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$coalesce((e.content #>> '{boxes,24}')::bigint, 0)), 0)::bigint, coalesce(sum((e.content #>> '{boxes,24}')::bigint), 0)::bigint INTO v_slip, v_se FROM$a$,
$a$coalesce((e.content #>> '{boxes,24}')::bigint, 0)), 0)::bigint INTO v_slip FROM$a$],
    ['public.tfai_tax_calc(uuid, public.tfai_fiscal_period)',
$a$v_total bigint; v_paid bigint; v_ne bigint;
  v_se bigint; v_p4e bigint := 0; v_p4n bigint := 0; v_r1 bigint := 0; v_re bigint; v_rn bigint; v_back bigint[] := '{0,0,0}'; v_have bigint; v_more bigint := 0;$a$,
$a$v_total bigint; v_paid bigint; v_ne bigint;$a$],
    ['public.tfai_tax_figures(jsonb)',
$a$('9999', 'Net income after taxes', (t.t ->> 'net')::bigint, false)) v (code, label, amount, soft)
  UNION ALL  -- the other totals of the GIFI: compared when the filed return names them
  SELECT 'GIFI', q.code, q.label, q.amount, NOT EXISTS (SELECT 1 FROM g WHERE g.code = q.code AND g.amount <> 0) FROM t CROSS JOIN LATERAL public.tfai_form_totals(x #> '{tb,rows}', (t.t ->> 'net')::bigint) q
   WHERE q.code NOT IN ('2599', '3499', '3600', '3620', '3849', '8299', '9368', '9999')
  UNION ALL  -- lines that repeat or lead to another one
  SELECT v.form, v.code, v.label, v.amount, true FROM t CROSS JOIN LATERAL (SELECT x -> 'work' AS w, x ->> 'state' = 'CALCULATED' AS calc, x #>> '{answers,ccpc}' = 'YES' AS ccpc, CASE WHEN (x ->> 'first_year')::boolean THEN 0 END::bigint AS none) c CROSS JOIN LATERAL (VALUES
      ('S1', '500', 'Total added to the net income of the books', (SELECT coalesce(sum((l ->> 'amount')::bigint), 0)::bigint FROM jsonb_array_elements(x -> 'sch1') l WHERE l ->> 'form' = 'S1' AND l ->> 'code' <> 'A' AND l ->> 'code' NOT BETWEEN '396' AND '499')),
      ('S1', '510', 'Total deducted from the net income of the books', (SELECT coalesce(-sum((l ->> 'amount')::bigint), 0)::bigint FROM jsonb_array_elements(x -> 'sch1') l WHERE l ->> 'form' = 'S1' AND l ->> 'code' BETWEEN '396' AND '499')),
      ('T2', '405', 'Taxable income for the small business deduction', CASE WHEN c.calc THEN CASE WHEN c.ccpc THEN (x ->> 'taxable')::bigint ELSE 0 END END), ('T2', '428', 'Reduced business limit after an assignment', CASE WHEN c.calc THEN CASE WHEN c.ccpc THEN (c.w ->> 'fed_limit')::bigint ELSE 0 END END),
      ('T2', '440', 'Aggregate investment income', CASE WHEN c.calc THEN CASE WHEN c.ccpc THEN (x ->> 'investment_income')::bigint ELSE 0 END END), ('T2', '450', 'Refundable portion of Part I tax', (c.w #>> '{rdtoh,part1}')::bigint),
      ('T2', '530', 'Eligible refundable dividend tax on hand at the end of the year', (c.w #>> '{rdtoh,e_end}')::bigint), ('T2', '545', 'Non-eligible refundable dividend tax on hand at the end of the year', (c.w #>> '{rdtoh,n_end}')::bigint),
      ('S4', '102', 'Non-capital losses at the start of the year', coalesce((c.w ->> 'loss_open')::bigint, c.none)), ('S4', '110', 'Non-capital loss of the year', CASE WHEN c.calc THEN (c.w ->> 'loss_year')::bigint END), ('S4', '130', 'Non-capital losses used in the year', CASE WHEN c.calc THEN (c.w ->> 'loss')::bigint END),
      ('S4', '180', 'Non-capital losses at the end of the year', CASE WHEN c.calc THEN coalesce((c.w ->> 'loss_open')::bigint, c.none) + (c.w ->> 'loss_year')::bigint - (c.w ->> 'loss')::bigint - (c.w #>> '{loss_back,0}')::bigint - (c.w #>> '{loss_back,1}')::bigint - (c.w #>> '{loss_back,2}')::bigint END),
      ('S4', '901', 'Loss carried back to the first year before', CASE WHEN c.calc THEN (c.w #>> '{loss_back,0}')::bigint END), ('S4', '902', 'Loss carried back to the second year before', CASE WHEN c.calc THEN (c.w #>> '{loss_back,1}')::bigint END), ('S4', '903', 'Loss carried back to the third year before', CASE WHEN c.calc THEN (c.w #>> '{loss_back,2}')::bigint END),
      ('S7', '002', 'Taxable capital gains', round(greatest((x ->> 'net_gain')::bigint, 0) * 0.5)::bigint), ('S7', '022', 'Net capital losses of other years', CASE WHEN c.calc THEN (c.w ->> 'caploss')::bigint END), ('S7', '032', 'Income from property', (c.w ->> 'interest')::bigint + greatest((c.w ->> 'dividends')::bigint, 0)),
      ('S7', '062', 'Taxable dividends deductible', (c.w ->> 'deducted')::bigint), ('S7', '092', 'Aggregate investment income', CASE WHEN c.calc THEN (x ->> 'investment_income')::bigint END)) v (form, code, label, amount) WHERE v.amount IS NOT NULL
$a$,
$a$('9999', 'Net income after taxes', (t.t ->> 'net')::bigint, false)) v (code, label, amount, soft)
$a$],
    ['public.tfai_tax_figures(jsonb)',
$a$('3849', 'Retained earnings, end', coalesce((SELECT sum(g.amount) FROM g WHERE g.code BETWEEN '3600' AND '3849'), 0)$a$,
$a$('3849', 'Retained earnings, end', coalesce((SELECT sum(g.amount) FROM g WHERE g.code IN ('3600', '3849')), 0)$a$],
    ['public.tfai_tax_figures(jsonb)',
$a$('3600', 'Retained earnings with the result of the year', coalesce((SELECT sum(g.amount) FROM g WHERE g.code BETWEEN '3600' AND '3849'), 0)$a$,
$a$('3600', 'Retained earnings with the result of the year', coalesce((SELECT sum(g.amount) FROM g WHERE g.code IN ('3600', '3849')), 0)$a$],
    ['public.tfai_tax_figures(jsonb)',
$a$  SELECT 'GIFI', g.code, g.label, CASE WHEN g.code BETWEEN '3700' AND '3702' THEN -g.amount ELSE g.amount END, false FROM g WHERE x #>> '{tb,state}' = 'OK' AND g.code NOT IN (SELECT q.code FROM public.tfai_form_totals('[]'::jsonb, 0) q) AND g.amount <> 0
$a$,
$a$  SELECT 'GIFI', g.code, g.label, g.amount, false FROM g WHERE x #>> '{tb,state}' = 'OK' AND g.code NOT IN ('2599', '3499', '3600', '3620', '3849', '8299', '9368', '9999') AND g.amount <> 0
$a$],
    ['public.tfai_tax_figures(jsonb)',
$a$'608', '638', '639', '784', '840', '402')$a$,
$a$'608', '638', '784', '840', '402')$a$],
    ['public.tfai_tax_says()',
$a$    ('LOSS_BACK_ABOVE', 'More is carried back to earlier years than the loss of this year. The amount above it is not used.'), ('OPENING_SHEET', 'The opening balance sheet of the first year is not known from the ledger. The CPA enters Schedule 101.'),
    ('DIVIDEND_OPEN', 'A dividend is not final and is not counted.'),$a$,
$a$    ('DIVIDEND_OPEN', 'A dividend is not final and is not counted.'),$a$],
    ['public.tfai_tax_says()',
$a$('RDTOH_YEAR', 'The dividend refund rests on the confirmed RDTOH at the start of the year, after the refund of the year before, with the refundable tax of this year. The CPA confirms the balance.')$a$,
$a$('RDTOH_YEAR', 'The refundable tax of this year is not added to the RDTOH. The dividend refund rests on the confirmed balance at the start.')$a$],
    ['public.tfai_report_t2_draft(uuid, integer, public.tfai_fiscal_period)',
$a$WHEN 'next_tax' THEN 'Tax expected for the next year' WHEN 'loss_back_1' THEN 'Loss carried back to the first year before' WHEN 'loss_back_2' THEN 'Loss carried back to the second year before' WHEN 'loss_back_3' THEN 'Loss carried back to the third year before' ELSE 'Note'$a$,
$a$WHEN 'next_tax' THEN 'Tax expected for the next year' ELSE 'Note'$a$],
    ['public.tfai_register_fields()',
$a$('TAX_YEAR', 15, 'next_tax', 'MONEY', false), ('TAX_YEAR', 16, 'loss_back_1', 'MONEY', false), ('TAX_YEAR', 17, 'loss_back_2', 'MONEY', false), ('TAX_YEAR', 18, 'loss_back_3', 'MONEY', false), $a$,
$a$('TAX_YEAR', 15, 'next_tax', 'MONEY', false), $a$],
    ['public.tfai_tax_applies(uuid, public.tfai_fiscal_period, jsonb)',
$a$           CASE WHEN nullif((public.tfai_settings_accepted(p_company)).content #>> '{profile,F-016}', '') IS NULL THEN 'UNCERTAIN' WHEN (x ->> 'first_year')::boolean THEN 'APPLICABLE' ELSE 'NOT_APPLICABLE' END AS first,
           CASE WHEN nullif((public.tfai_settings_accepted(p_company)).content #>> '{profile,F-016}', '') IS NULL THEN 'The day of incorporation is missing in the settings.' WHEN (x ->> 'first_year')::boolean THEN 'The first tax year after the incorporation.' ELSE 'Not the first tax year after the incorporation.' END AS firstwhy,
           public.tfai_tax_balance(p_company, 'GRIP', per) AS grip,$a$,
$a$           public.tfai_tax_balance(p_company, 'GRIP', per) AS grip,$a$],
    ['public.tfai_tax_applies(uuid, public.tfai_fiscal_period, jsonb)',
$a$ELSE 'The assets and revenue of associated corporations count and are not known.' END),
    (524, '524', 'Ontario specialty types', f.first, f.firstwhy))
$a$,
$a$ELSE 'The assets and revenue of associated corporations count and are not known.' END))
$a$],
    ['public.tfai_tax_applies(uuid, public.tfai_fiscal_period, jsonb)',
$a$    (100, '100', 'Balance sheet information', 'APPLICABLE', 'Every return.'), (101, '101', 'Opening balance sheet information', f.first, f.firstwhy), (125,$a$,
$a$    (100, '100', 'Balance sheet information', 'APPLICABLE', 'Every return.'), (125,$a$],
    ['public.tfai_tax_applies(uuid, public.tfai_fiscal_period, jsonb)',
$a$       CASE f.y ->> 'associated' WHEN 'YES' THEN 'The business limit is shared with an associated corporation.' WHEN 'NO' THEN 'No associated corporation, by the answer for the year.' ELSE 'The answer on associated corporations is missing.' END),
    (24, '24', 'First-time filer after incorporation, amalgamation or winding-up', f.first, f.firstwhy),
$a$,
$a$       CASE f.y ->> 'associated' WHEN 'YES' THEN 'The business limit is shared with an associated corporation.' WHEN 'NO' THEN 'No associated corporation, by the answer for the year.' ELSE 'The answer on associated corporations is missing.' END),
$a$]];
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
DROP FUNCTION public.tfai_tool_tax_difference_explain(jsonb);
DROP FUNCTION public.tfai_tool_tax_compare(jsonb);
DROP FUNCTION public.tfai_tool_letter_text_set(jsonb);
DROP FUNCTION public.tfai_tool_cpa_firm_set(jsonb);
DROP FUNCTION public.tfai_tool_paper_make(jsonb);
DROP FUNCTION public.tfai_tool_paper_choose(jsonb);
DROP FUNCTION public.tfai_tool_paper_propose(jsonb);
DROP FUNCTION public.tfai_tool_paper_list(jsonb);
DROP FUNCTION public.tfai_instalment_due(uuid, text, date);
DROP FUNCTION public.tfai_cpa_adjustment_enter_do(uuid, bigint, jsonb);
DROP FUNCTION public.tfai_tax_difference_explain_do(uuid, bigint, jsonb);
DROP FUNCTION public.tfai_tax_compare_do(uuid, bigint, jsonb);
DROP FUNCTION public.tfai_paper_make_do(uuid, bigint, jsonb);
DROP FUNCTION public.tfai_decision_subject_letter_text(uuid, jsonb);
DROP FUNCTION public.tfai_letter_text_set_do(uuid, bigint, jsonb);
DROP FUNCTION public.tfai_cpa_firm_set_do(uuid, bigint, jsonb);
DROP FUNCTION public.tfai_paper_choose_do(uuid, bigint, jsonb);
DROP FUNCTION public.tfai_paper_propose_do(uuid, bigint, jsonb);
DROP FUNCTION public.tfai_paper_list_do(uuid, bigint, jsonb);
DROP FUNCTION public.tfai_paper_unlocked(uuid, public.tfai_fiscal_period);
DROP FUNCTION public.tfai_paper_picked(jsonb, jsonb, int);
DROP FUNCTION public.tfai_paper_words(jsonb, text, int, int);
DROP FUNCTION public.tfai_paper_steps(uuid, public.tfai_fiscal_period);
DROP FUNCTION public.tfai_tax_noticed(uuid, public.tfai_fiscal_period);
DROP FUNCTION public.tfai_tax_compared(uuid, public.tfai_fiscal_period, jsonb);
DROP FUNCTION public.tfai_tax_reasons(uuid, public.tfai_fiscal_period);
DROP FUNCTION public.tfai_paper_t2(uuid, public.tfai_fiscal_period, jsonb);
DROP FUNCTION public.tfai_form_schedule_141(jsonb);
DROP FUNCTION public.tfai_form_schedule_500(jsonb);
DROP FUNCTION public.tfai_form_schedule_50(uuid, public.tfai_fiscal_period);
DROP FUNCTION public.tfai_form_schedule_8(jsonb);
DROP FUNCTION public.tfai_form_schedule_7(jsonb);
DROP FUNCTION public.tfai_form_schedule_4(jsonb);
DROP FUNCTION public.tfai_form_schedule_1(jsonb);
DROP FUNCTION public.tfai_form_pages(public.tfai_fiscal_period, jsonb, jsonb);
DROP FUNCTION public.tfai_form_t183(public.tfai_fiscal_period, jsonb);
DROP FUNCTION public.tfai_form_income(jsonb);
DROP FUNCTION public.tfai_form_retained(jsonb, bigint);
DROP FUNCTION public.tfai_form_balance(jsonb, bigint);
DROP FUNCTION public.tfai_form_totals(jsonb, bigint);
DROP FUNCTION public.tfai_form_opening(uuid, public.tfai_fiscal_period, jsonb);
DROP FUNCTION public.tfai_form_gifi(jsonb, text, text, int);
DROP FUNCTION public.tfai_form_step(jsonb, text, text, text, text);
DROP FUNCTION public.tfai_form_sheet(text, jsonb);
DROP FUNCTION public.tfai_form_row(text, text, text, text, bigint, text);
DROP FUNCTION public.tfai_paper_package(uuid, bigint, public.tfai_fiscal_period);
DROP FUNCTION public.tfai_paper_order(uuid, bigint, public.tfai_fiscal_period, jsonb, jsonb);
DROP FUNCTION public.tfai_paper_spec(uuid, public.tfai_fiscal_period, jsonb, text, jsonb);
DROP FUNCTION public.tfai_paper_waits(jsonb, text);
DROP FUNCTION public.tfai_paper_lead(uuid, public.tfai_fiscal_period, jsonb, text, jsonb);
DROP FUNCTION public.tfai_rec_word(text);
DROP FUNCTION public.tfai_paper_gst(uuid, public.tfai_fiscal_period, jsonb);
DROP FUNCTION public.tfai_paper_letter(uuid, public.tfai_fiscal_period, jsonb, text);
DROP FUNCTION public.tfai_paper_shareholder(uuid, public.tfai_fiscal_period, jsonb);
DROP FUNCTION public.tfai_paper_statements(uuid, public.tfai_fiscal_period, jsonb);
DROP FUNCTION public.tfai_statement_rows(jsonb);
DROP FUNCTION public.tfai_paper_trial(uuid, public.tfai_fiscal_period, jsonb);
DROP FUNCTION public.tfai_paper_entries(uuid, public.tfai_fiscal_period, jsonb);
DROP FUNCTION public.tfai_marked_sheet(text, text, jsonb);
DROP FUNCTION public.tfai_letter_values(public.tfai_fiscal_period, jsonb);
DROP FUNCTION public.tfai_letter_money(bigint);
DROP FUNCTION public.tfai_letter_day(date);
DROP FUNCTION public.tfai_letter_doc(jsonb, text, jsonb, jsonb);
DROP FUNCTION public.tfai_paper_doc(public.tfai_fiscal_period, jsonb, text, text, text[], jsonb, jsonb);
DROP FUNCTION public.tfai_paper_facts_sha(jsonb);
DROP FUNCTION public.tfai_paper_facts(uuid, public.tfai_fiscal_period, jsonb);
DROP FUNCTION public.tfai_paper_points(uuid, public.tfai_fiscal_period);
DROP FUNCTION public.tfai_paper_uncovered(uuid, public.tfai_fiscal_period, jsonb, jsonb);
DROP FUNCTION public.tfai_paper_schedules(uuid, public.tfai_fiscal_period, jsonb);
DROP FUNCTION public.tfai_schedule_calculated(text);
DROP FUNCTION public.tfai_paper_list(uuid, public.tfai_fiscal_period, jsonb);
DROP FUNCTION public.tfai_paper_base(uuid, public.tfai_fiscal_period);
DROP FUNCTION public.tfai_paper_light(uuid, public.tfai_fiscal_period, jsonb);
DROP FUNCTION public.tfai_paper_gate(uuid, public.tfai_fiscal_period, jsonb);
DROP FUNCTION public.tfai_cpa_firm_now(uuid);
DROP FUNCTION public.tfai_letter_sheets(text, text, jsonb);
DROP FUNCTION public.tfai_letter_fill(text, jsonb);
DROP FUNCTION public.tfai_letter_body(uuid, text);
DROP FUNCTION public.tfai_letter_standard(text);
DROP FUNCTION public.tfai_letter_codes();
DROP FUNCTION public.tfai_paper_accounts(uuid, jsonb, jsonb);
DROP FUNCTION public.tfai_paper_cover(text, text, text, text, text, boolean);
DROP FUNCTION public.tfai_paper_catalogue();
DROP FUNCTION public.tfai_lead_line(text, text);
DROP FUNCTION public.tfai_lead_group(text, text);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DELETE FROM tfai_bk.table_class WHERE tbl = ANY ('{tfai_paper_event,tfai_cpa_firm,tfai_letter_text,tfai_tax_reason}');
DROP TABLE public.tfai_tax_reason;
DROP TABLE public.tfai_letter_text;
DROP TABLE public.tfai_cpa_firm;
DROP TABLE public.tfai_paper_event;
DROP INDEX public.tfai_cpa_adjustment_hand;
ALTER TABLE public.tfai_cpa_adjustment DROP CONSTRAINT tfai_cpa_adjustment_basis, DROP CONSTRAINT tfai_cpa_adjustment_tax, DROP COLUMN reference;
ALTER TABLE public.tfai_cpa_adjustment ALTER COLUMN record_id SET NOT NULL, ALTER COLUMN source_id SET NOT NULL, ADD CONSTRAINT tfai_cpa_adjustment_value_ids_check CHECK (cardinality(value_ids) BETWEEN 1 AND 200),
  ADD CONSTRAINT tfai_cpa_adjustment_check1 CHECK ((kind = 'TAX_ONLY') = (workpaper_id IS NOT NULL AND amount_minor IS NOT NULL));
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 77;
UPDATE public.tfai_instance SET schema_head = 77;
DO $cls$ DECLARE v jsonb := tfai_bk.class_check(); BEGIN IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v; END IF; END $cls$;
