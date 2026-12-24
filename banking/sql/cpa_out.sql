-- WP-16 (FU-74 to FU-79): the papers of 40-CPA-Worksheets, the hooks in the older functions and the tools.
-- ---------------------------------------------------------------------------- 1. shared parts of a paper
CREATE FUNCTION public.tfai_cpa_spec(p_company uuid, per public.tfai_fiscal_period, p_title text, p_notes text[], p_sheets jsonb, p_trace jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_set(s, '{lines}', (s -> 'lines') || '["DRAFT - prepared for CPA review - not filed"]'::jsonb) FROM public.tfai_register_spec(p_company, per, p_title, p_notes, p_sheets, p_trace) s
$fn$;

-- the same for a paper of a calendar year
CREATE FUNCTION public.tfai_cpa_slip_spec(p_company uuid, p_year int, p_title text, p_notes jsonb, p_sheets jsonb, p_trace jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('title', p_title, 'lines', jsonb_build_array((SELECT x.legal_name FROM public.tfai_company x WHERE x.id = p_company),
           coalesce(nullif(concat_ws(', ', s #>> '{profile,F-017}', s #>> '{profile,F-018}', s #>> '{profile,F-019}', s #>> '{profile,F-020}'), ''), 'Address not on Settings'),
           'Calendar year ' || p_year, 'DRAFT - prepared for CPA review - not filed', 'Due ' || public.tfai_cra_due(make_date(p_year + 1, 3, 1) - 1)), 'notes', p_notes, 'sheets', p_sheets, 'trace', p_trace)
    FROM (SELECT (public.tfai_settings_accepted(p_company)).content AS s) q
$fn$;

-- the open points of a paper; the index of a package reads this sheet of every paper
CREATE FUNCTION public.tfai_cpa_points(p_questions jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_cost_sheet('Open points', 'Point:TEXT|What:TEXT|Amount:MONEY|Day:DATE',
    (SELECT coalesce(jsonb_agg(jsonb_build_array(coalesce(q ->> 'says', q ->> 'code'), coalesce(q ->> 'name', ''), q -> 'amount', q -> 'day') ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(p_questions) WITH ORDINALITY z (q, n)))
$fn$;

-- ---------------------------------------------------------------------------- 2. part B: trial balance, general ledger, adjusting entries (FU-74)
CREATE FUNCTION public.tfai_report_trial_balance(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  tb jsonb := public.tfai_tax_tb(p_company, per);
  v_ask jsonb;
BEGIN
  IF tb ->> 'state' = 'NO_TRIAL_BALANCE' THEN RETURN NULL; END IF;
  -- the questions of the calculation that are about the trial balance itself
  SELECT coalesce(jsonb_agg(q ORDER BY n), '[]'::jsonb) INTO v_ask FROM jsonb_array_elements(public.tfai_tax_calc(p_company, per) -> 'questions') WITH ORDINALITY z (q, n)
   WHERE q ->> 'code' IN ('TB_OTHER_DAY', 'TB_UNEQUAL', 'NO_GIFI', 'NO_TYPE', 'GIFI_FARMING', 'GIFI_UNKNOWN', 'SHEET_UNEQUAL', 'ADJUSTMENT_CANCELLED');
  RETURN public.tfai_cpa_spec(p_company, per, 'Trial balance', ARRAY['Trial balance of ' || (tb ->> 'day') || ', from the file ' || public.tfai_register_file(p_company, (tb ->> 'source_id')::uuid) || '.',
      CASE WHEN tb ->> 'debit' = tb ->> 'credit' THEN 'Debits equal credits.' ELSE 'Debits and credits differ by ' || public.tfai_minor_decimal((tb ->> 'debit')::bigint - (tb ->> 'credit')::bigint, 'CAD') || '.' END,
      'The column CPA entries holds the entries of the CPA that the ledger does not show yet. An account without a GIFI code is an open point and is never put under another code.'],
    jsonb_build_array(
      public.tfai_cost_sheet('Trial balance', 'Account:TEXT|Name:TEXT|Type:TEXT|GIFI:TEXT|Code from:TEXT|Debit:MONEY+|Credit:MONEY+|CPA entries, debit less credit:MONEY+|Balance, debit less credit:MONEY+',
        (SELECT jsonb_agg(jsonb_build_array(z ->> 'account', z ->> 'name', z ->> 'type', coalesce(z ->> 'gifi', ''), CASE WHEN z ->> 'gifi' IS NULL THEN 'No code' WHEN z ->> 'basis' IS NULL THEN 'Export' ELSE public.tfai_register_word(z ->> 'basis') END, z -> 'debit', z -> 'credit', z -> 'adjusted', z -> 'balance') ORDER BY n)
           FROM jsonb_array_elements(tb -> 'rows') WITH ORDINALITY q (z, n))),
      public.tfai_cpa_points(v_ask)),
    '[{"figure": "Debit, credit", "sources": "The trial balance exported from the ledger, line by line", "rule": "Functional design R1b, FU-74"},
      {"figure": "GIFI code", "sources": "The chart of accounts exported from the ledger, or the code the user set", "rule": "CRA, General Index of Financial Information (RC4088)"},
      {"figure": "CPA entries", "sources": "Entries of the CPA recorded for the year that no ledger export shows yet", "rule": "Functional design R1b, FU-74"}]'::jsonb);
END
$fn$;

CREATE FUNCTION public.tfai_report_gl_detail(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_rows int;
  v_sheets jsonb := '[]'::jsonb;
  v_exports jsonb;
  v_ask jsonb := '[]'::jsonb;
  v_long boolean;
  s jsonb;
BEGIN
  SELECT count(*) INTO v_rows FROM public.tfai_invoice_gl(p_company, per.start_date, per.end_date);
  IF v_rows = 0 THEN RETURN NULL; END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_array(public.tfai_register_file(p_company, r.source_id), r.coverage_from, coalesce(r.coverage_to, r.as_of), coalesce(r.account_code, 'All accounts'), r.row_count) ORDER BY r.seq), '[]'::jsonb) INTO v_exports
    FROM public.tfai_ledger_report r WHERE r.company_id = p_company AND r.kind = 'GL_DETAIL' AND coalesce(r.coverage_from, r.coverage_to, r.as_of) <= per.end_date AND coalesce(r.coverage_to, r.as_of) >= per.start_date;
  v_long := v_rows > 30000;
  FOR i IN 1 .. 2 LOOP
    v_sheets := '[]'::jsonb; v_ask := '[]'::jsonb;
    IF NOT v_long THEN
      FOR k IN 0 .. (v_rows - 1) / 20000 LOOP
        v_sheets := v_sheets || jsonb_build_array(public.tfai_cost_sheet(CASE WHEN v_rows <= 20000 THEN 'General ledger' ELSE 'General ledger ' || k + 1 END, 'Account:TEXT|Name:TEXT|Day:DATE|Description:TEXT|Debit:MONEY+|Credit:MONEY+',
          (SELECT jsonb_agg(jsonb_build_array(q.account, q.name, q.entry_date, q.description, q.debit, q.credit) ORDER BY q.n) FROM (
             SELECT g.account, coalesce(c.name, '') AS name, g.entry_date, coalesce(g.description, '') AS description, coalesce(g.debit, 0) AS debit, coalesce(g.credit, 0) AS credit, row_number() OVER (ORDER BY g.account, g.entry_date, g.ord) AS n
               FROM public.tfai_invoice_gl(p_company, per.start_date, per.end_date) g LEFT JOIN (SELECT lower(m.account_code) AS code, min(m.account_name) AS name FROM public.tfai_coa_map(p_company) m GROUP BY 1) c ON c.code = lower(g.account)) q
            WHERE q.n > k * 20000 AND q.n <= (k + 1) * 20000)));
      END LOOP;
    ELSE v_ask := jsonb_build_array(public.tfai_tax_point('GL_TOO_LONG', v_rows || ' rows')); END IF;
    s := public.tfai_cpa_spec(p_company, per, 'General ledger detail', ARRAY['Every entry of the fiscal year, by account and day, as the ledger exports give it. Where two exports cover the same days, the later export counts.'],
      v_sheets || jsonb_build_array(public.tfai_cost_sheet('Ledger exports', 'File:TEXT|From:DATE|To:DATE|Account:TEXT|Rows:INT+', v_exports), public.tfai_cpa_points(v_ask)),
      '[{"figure": "Debit, credit", "sources": "The general ledger exports named on the sheet Ledger exports", "rule": "Functional design R1b, FU-74: a year that does not fit is named and not cut"}]'::jsonb);
    EXIT WHEN v_long OR length(s::text) <= 3800000;
    v_long := true;  -- few rows with long texts: the same way out
  END LOOP;
  RETURN s;
END
$fn$;

CREATE FUNCTION public.tfai_report_adjustments(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_book jsonb; v_tax jsonb; v_fix jsonb;
  v_own jsonb := '[]'::jsonb;
  v_alloc jsonb := '[]'::jsonb;
  k record;
  s jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(jsonb_build_array(a.entry_date, coalesce(nullif(a.description, ''), a.locator), l ->> 'account', coalesce((l ->> 'debit_minor')::bigint, 0), coalesce((l ->> 'credit_minor')::bigint, 0),
           CASE public.tfai_cpa_adjustment_state_of(a) WHEN 'IDENTIFIED' THEN 'Not in the ledger yet' WHEN 'VERIFIED_IN_LEDGER' THEN 'In the ledger' WHEN 'REQUEST_CANCELLED' THEN 'Request cancelled' ELSE 'Withdrawn' END, public.tfai_register_file(p_company, a.source_id)) ORDER BY a.entry_date, a.locator, a.id, n), '[]'::jsonb) INTO v_book
    FROM public.tfai_cpa_adjustment a CROSS JOIN LATERAL jsonb_array_elements(a.lines) WITH ORDINALITY z (l, n) WHERE a.company_id = p_company AND a.period_id = per.id AND a.kind = 'BOOK';
  SELECT coalesce(jsonb_agg(jsonb_build_array(a.entry_date, coalesce(nullif(a.description, ''), a.locator), a.amount_minor, public.tfai_register_word(public.tfai_cpa_adjustment_state_of(a)), public.tfai_register_file(p_company, a.source_id)) ORDER BY a.entry_date, a.locator, a.id), '[]'::jsonb) INTO v_tax
    FROM public.tfai_cpa_adjustment a WHERE a.company_id = p_company AND a.period_id = per.id AND a.kind = 'TAX_ONLY';
  -- the proposals stand in the reports they come from; this paper repeats them and works out nothing of its own
  FOR k IN SELECT o.report, o.title, o.fn FROM public.tfai_output_kinds() o WHERE o.report IN ('FIXED_ASSETS', 'DEFERRALS', 'OFFICE_RENT', 'UTILITIES', 'VEHICLE_COSTS') ORDER BY o.no LOOP
    EXECUTE format('SELECT public.%I($1, $2, $3)', k.fn) INTO s USING p_company, p_year, per;
    v_own := v_own || coalesce((SELECT jsonb_agg(jsonb_build_array(k.title) || r ORDER BY n) FROM jsonb_array_elements(s -> 'sheets') x CROSS JOIN LATERAL jsonb_array_elements(x -> 'rows') WITH ORDINALITY q (r, n) WHERE x ->> 'name' IN ('Proposed entry', 'Proposed entries')), '[]'::jsonb);
    v_alloc := v_alloc || coalesce((SELECT jsonb_agg(jsonb_build_array(k.title, r -> 0, r -> 1, r -> 2, r -> 8, r -> 10, r -> 11, r -> 13) ORDER BY n) FROM jsonb_array_elements(s -> 'sheets') x CROSS JOIN LATERAL jsonb_array_elements(x -> 'rows') WITH ORDINALITY q (r, n) WHERE x ->> 'name' = 'Allocation'), '[]'::jsonb);
  END LOOP;
  SELECT coalesce(jsonb_agg(jsonb_build_array(c.entry_date, c.token, coalesce(c.reason, ''), coalesce(l ->> 'account', l ->> 'account_code', ''), coalesce((l ->> 'debit_minor')::bigint, 0), coalesce((l ->> 'credit_minor')::bigint, 0), public.tfai_register_word(public.tfai_ledger_change_state_of(p_company, c.id))) ORDER BY c.entry_date, c.token, n), '[]'::jsonb) INTO v_fix
    FROM public.tfai_ledger_change_request c CROSS JOIN LATERAL jsonb_array_elements(c.lines) WITH ORDINALITY z (l, n) WHERE c.company_id = p_company AND c.origin_kind <> 'CPA_ADJUSTMENT' AND c.entry_date BETWEEN per.start_date AND per.end_date;
  IF v_book = '[]'::jsonb AND v_tax = '[]'::jsonb AND v_own = '[]'::jsonb AND v_alloc = '[]'::jsonb AND v_fix = '[]'::jsonb THEN RETURN NULL; END IF;
  RETURN public.tfai_cpa_spec(p_company, per, 'Adjusting entries', ARRAY['First the entries the CPA gave, with their state in the ledger. Then the proposals of the system, which the CPA accepts or changes.', 'A finding about a closed year stands in the year in which it was found.'],
    jsonb_build_array(
      public.tfai_cost_sheet('CPA entries', 'Day:DATE|Description:TEXT|Account:TEXT|Debit:MONEY+|Credit:MONEY+|Ledger:TEXT|Document:TEXT', v_book),
      public.tfai_cost_sheet('CPA tax only', 'Day:DATE|Description:TEXT|Amount:MONEY+|State:TEXT|Document:TEXT', v_tax),
      public.tfai_cost_sheet('Proposals', 'From report:TEXT|Day:DATE|For:TEXT|Debit:TEXT|Credit:TEXT|Amount:MONEY+|Status:TEXT', v_own),
      public.tfai_cost_sheet('Office and vehicle costs', 'From report:TEXT|Month:TEXT|Cost:TEXT|Supplier:TEXT|Business share:MONEY+|Ledger account:TEXT|Ledger entry:TEXT|Status:TEXT', v_alloc),
      public.tfai_cost_sheet('Corrections requested', 'Day:DATE|Reference:TEXT|Reason:TEXT|Account:TEXT|Debit:MONEY+|Credit:MONEY+|State:TEXT', v_fix)),
    '[{"figure": "CPA entries", "sources": "Entries read from the document of the CPA and confirmed; the state comes from the ledger exports", "rule": "Functional design R1b, FU-74"},
      {"figure": "Proposals, office and vehicle costs", "sources": "The reports of 50-Corp-Reports named in the first column", "rule": "Functional design R1b, FU-65 and FU-74"},
      {"figure": "Corrections requested", "sources": "Ledger change requests of the year", "rule": "Functional design R1b, FU-50"}]'::jsonb);
END
$fn$;

-- ---------------------------------------------------------------------------- 3. part E: capital cost allowance, T2 draft, comparison (FU-75, FU-76)
CREATE FUNCTION public.tfai_report_cca(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE c jsonb := public.tfai_cca(p_company, per);
BEGIN
  IF c -> 'lines' = '[]'::jsonb AND c -> 'questions' = '[]'::jsonb THEN RETURN NULL; END IF;
  RETURN public.tfai_cpa_spec(p_company, per, 'Capital cost allowance (Schedule 8)', ARRAY['The largest claim is shown as a proposal until the CPA states the claim. Nothing is booked.',
      CASE WHEN (c ->> 'short')::boolean THEN 'A tax year of ' || (c ->> 'days') || ' days: the claim is counted by days over 365.' ELSE 'A full tax year.' END,
      'Government assistance and other adjustments are not in the registers and are zero here. Columns in brackets carry the numbers of the T2 guide.'],
    jsonb_build_array(
      public.tfai_cost_sheet('Schedule 8', 'Class:TEXT|Property:TEXT|UCC at start:MONEY+|Start from:TEXT|Additions:MONEY+|Of these accelerated:MONEY+|Of these reaccelerated:MONEY+|Disposals:MONEY+|(10) UCC after both:MONEY+|(11) Disposals for the incentive:MONEY+|(12) Net accelerated:MONEY+|(13) Rest of disposals:MONEY+|(14) Net reaccelerated:MONEY+|(15) Added for accelerated:MONEY+|(16) Added for reaccelerated:MONEY+|(17) Half-year reduction:MONEY+|Rate %:DECIMAL|Recapture:MONEY+|Terminal loss:MONEY+|Largest claim:MONEY+|Claim:MONEY+|Claim from:TEXT|UCC at end:MONEY+|State:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(l ->> 'class', coalesce(l ->> 'vehicle', l ->> 'title'), l -> 'open',
            CASE l ->> 'open_basis' WHEN 'FILED_RETURN' THEN 'Filed return' WHEN 'CPA' THEN 'The CPA' WHEN 'YEAR_BEFORE' THEN 'Year before, claim of the CPA' WHEN 'YEAR_BEFORE_PROPOSED' THEN 'Year before, proposed claim' WHEN 'NO_OLDER_ASSET' THEN 'No older asset' ELSE 'Not known' END,
            l -> 'add', l -> 'aiip', l -> 'riip', l -> 'out', l -> 'c10', l -> 'c11', l -> 'c12', l -> 'c13', l -> 'c14', l -> 'c15', l -> 'c16', l -> 'c17', l ->> 'rate', l -> 'recapture', l -> 'terminal', l -> 'max', l -> 'claim',
            CASE l ->> 'claim_basis' WHEN 'CPA' THEN 'The CPA' WHEN 'PROPOSAL' THEN 'Proposal' ELSE '' END, l -> 'close', CASE l ->> 'state' WHEN 'OK' THEN 'Calculated' WHEN 'FOR_CPA' THEN 'Left to the CPA' ELSE 'Open question' END) ORDER BY n), '[]'::jsonb)
           FROM jsonb_array_elements(c -> 'lines') WITH ORDINALITY q (l, n))),
      public.tfai_cost_sheet('Assets of the year', 'Class:TEXT|Asset:TEXT|What:TEXT|Acquired:DATE|Day used or gone:DATE|Amount:MONEY|First-year rule:TEXT|Factor:DECIMAL',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(l ->> 'class', a ->> 'name', CASE a ->> 'what' WHEN 'ADDED' THEN 'Added' ELSE 'Disposed' END, a -> 'acquired', a -> 'day', a -> 'amount',
            CASE a ->> 'rule' WHEN 'AIIP' THEN 'Accelerated investment incentive' WHEN 'RIIP' THEN 'Reaccelerated investment incentive' WHEN 'PLAIN' THEN 'Half-year rule' ELSE '' END, a ->> 'factor') ORDER BY n, m), '[]'::jsonb)
           FROM jsonb_array_elements(c -> 'lines') WITH ORDINALITY q (l, n) CROSS JOIN LATERAL jsonb_array_elements(l -> 'assets') WITH ORDINALITY w (a, m))),
      public.tfai_cpa_points(c -> 'questions')),
    '[{"figure": "Additions and disposals", "sources": "The register of fixed assets, day of first use and day of disposal", "rule": "Functional design R1b, FU-75: disposals at no more than cost"},
      {"figure": "Rates and first-year factors", "sources": "https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/sole-proprietorships-partnerships/report-business-income-expenses/claiming-capital-cost-allowance/classes-depreciable-property.html (read 2026-12-24)", "rule": "CRA, classes of depreciable property"},
      {"figure": "Columns", "sources": "https://www.canada.ca/en/revenue-agency/services/forms-publications/publications/t4012/ (read 2026-12-24)", "rule": "CRA, T2 guide T4012, Schedule 8"}]'::jsonb);
END
$fn$;

CREATE FUNCTION public.tfai_report_t2_draft(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  x jsonb := public.tfai_tax_calc(p_company, per);
  t jsonb := x -> 'totals';
  v_ok boolean := x #>> '{tb,state}' = 'OK';
  v_balance jsonb; v_income jsonb; v_tax jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(jsonb_build_array(q.part, q.gifi, q.name, q.amount) ORDER BY q.o, q.gifi, q.name), '[]'::jsonb) INTO v_balance FROM (
    SELECT array_position('{ASSET,LIABILITY,EQUITY}'::text[], z ->> 'side') * 2 AS o, CASE z ->> 'side' WHEN 'ASSET' THEN 'Assets' WHEN 'LIABILITY' THEN 'Liabilities' ELSE 'Equity' END AS part, coalesce(z ->> 'gifi', 'No code') AS gifi, concat_ws(' ', z ->> 'account', z ->> 'name') AS name,
           (z ->> 'balance')::bigint * CASE WHEN z ->> 'side' = 'ASSET' THEN 1 ELSE -1 END AS amount FROM jsonb_array_elements(x #> '{tb,rows}') z WHERE z ->> 'side' IN ('ASSET', 'LIABILITY', 'EQUITY') AND z ->> 'balance' <> '0'
    UNION ALL SELECT * FROM (VALUES (3, 'Total', '2599', 'Total assets', (t ->> 'assets')::bigint), (5, 'Total', '3499', 'Total liabilities', (t ->> 'liabilities')::bigint), (7, 'Equity', '3680', 'Net income of the year', (t ->> 'net')::bigint),
      (8, 'Total', '3620', 'Total shareholder equity', (t ->> 'equity')::bigint + (t ->> 'net')::bigint), (9, 'Total', '3640', 'Total liabilities and shareholder equity', (t ->> 'liabilities')::bigint + (t ->> 'equity')::bigint + (t ->> 'net')::bigint), (10, 'Check', '', 'Difference, zero when the sheet balances', (t ->> 'difference')::bigint)) v WHERE x #>> '{tb,state}' <> 'NO_TRIAL_BALANCE') q (o, part, gifi, name, amount);
  SELECT coalesce(jsonb_agg(jsonb_build_array(q.part, q.gifi, q.name, q.amount) ORDER BY q.o, q.gifi, q.name), '[]'::jsonb) INTO v_income FROM (
    SELECT array_position('{REVENUE,EXPENSE,FARMING,TAX,UNKNOWN}'::text[], z ->> 'side') * 2 AS o, CASE z ->> 'side' WHEN 'REVENUE' THEN 'Revenue' WHEN 'EXPENSE' THEN 'Expenses' WHEN 'FARMING' THEN 'Farming' WHEN 'TAX' THEN 'Tax' ELSE 'In no total' END AS part, coalesce(z ->> 'gifi', 'No code') AS gifi, concat_ws(' ', z ->> 'account', z ->> 'name') AS name,
           (z ->> 'balance')::bigint * CASE WHEN z ->> 'side' IN ('REVENUE', 'FARMING') THEN -1 ELSE 1 END AS amount FROM jsonb_array_elements(x #> '{tb,rows}') z WHERE z ->> 'side' NOT IN ('ASSET', 'LIABILITY', 'EQUITY') AND z ->> 'balance' <> '0'
    UNION ALL SELECT * FROM (VALUES (3, 'Total', '8299', 'Total revenue', (t ->> 'revenue')::bigint), (5, 'Total', '9368', 'Total expenses', (t ->> 'expenses')::bigint), (9, 'Total', '9999', 'Net income after taxes', (t ->> 'net')::bigint)) v WHERE x #>> '{tb,state}' <> 'NO_TRIAL_BALANCE') q (o, part, gifi, name, amount);
  SELECT coalesce(jsonb_agg(jsonb_build_array(s ->> 'form', s ->> 'code', s ->> 'label', s -> 'amount', s ->> 'rule') ORDER BY n), '[]'::jsonb) INTO v_tax FROM jsonb_array_elements(x -> 'steps') WITH ORDINALITY q (s, n);
  RETURN public.tfai_cpa_spec(p_company, per, 'T2 draft worksheets', ARRAY[
      CASE x ->> 'state' WHEN 'CALCULATED' THEN 'The tax is calculated from the answers for the year.' WHEN 'NO_TRIAL_BALANCE' THEN 'NO TRIAL BALANCE of the last day of the fiscal year: the tax is not calculated.' WHEN 'UNSUPPORTED' THEN 'UNSUPPORTED: the worksheets are written, the tax is not calculated. The reason stands on the sheet Tax status.'
        ELSE 'CPA_CONFIRMATION_REQUIRED: the tax is not calculated. The missing answers stand on the sheet Tax status.' END,
      'The CPA confirms the meaning of each GIFI code and each line number on the form itself. The system decides no status, election, designation or claim.', 'Not checked: schedules that the sheet Schedules does not name.'],
    jsonb_build_array(
      public.tfai_cost_sheet('Tax status', 'What:TEXT|State or answer:TEXT', jsonb_build_array(jsonb_build_array('Tax of the year', x ->> 'state')) ||
        coalesce((SELECT jsonb_agg(jsonb_build_array(q ->> 'says', 'Missing') ORDER BY n) FROM jsonb_array_elements(x -> 'missing') WITH ORDINALITY z (q, n)), '[]'::jsonb) || coalesce((SELECT jsonb_agg(jsonb_build_array(concat_ws(' ', q ->> 'says', q ->> 'name'), 'Not supported') ORDER BY n) FROM jsonb_array_elements(x -> 'unsupported') WITH ORDINALITY z (q, n)), '[]'::jsonb) ||
        coalesce((SELECT jsonb_agg(jsonb_build_array(q.label, CASE WHEN q.spec LIKE 'MONEY%' THEN public.tfai_minor_decimal((x #>> ARRAY['answers', q.field])::bigint, 'CAD') ELSE public.tfai_tax_word(x #>> ARRAY['answers', q.field]) END) ORDER BY q.n) FROM (
           SELECT f.n, f.field, f.spec, CASE f.field WHEN 'ccpc' THEN 'Canadian-controlled private corporation all year' WHEN 'associated' THEN 'Associated with another corporation' WHEN 'psb' THEN 'Personal services business' WHEN 'establishments' THEN 'Establishments' WHEN 'business_limit' THEN 'Business limit' WHEN 'taxable_capital' THEN 'Taxable capital of the year before'
             WHEN 'aaii' THEN 'Passive income of the year before' WHEN 'active_income' THEN 'Active business income' WHEN 'compliance' THEN 'Every tax account in order' WHEN 'loss_applied' THEN 'Non-capital losses to use' WHEN 'capital_loss_applied' THEN 'Net capital losses to use' WHEN 'donations_claimed' THEN 'Donations to claim' WHEN 'cca' THEN 'Capital cost allowance' WHEN 'next_tax' THEN 'Tax expected for the next year' ELSE 'Note' END AS label
             FROM public.tfai_register_fields() f WHERE f.kind = 'TAX_YEAR' AND f.field NOT IN ('year_end', 'note') AND (x -> 'answers') ? f.field) q), '[]'::jsonb)),
      public.tfai_cost_sheet('Tax', 'Form:TEXT|Line:TEXT|Description:TEXT|Amount:MONEY|Rule:TEXT', v_tax),
      public.tfai_cost_sheet('Schedule 1', 'Form:TEXT|Line:TEXT|Description:TEXT|Amount:MONEY|Rule:TEXT', (SELECT coalesce(jsonb_agg(jsonb_build_array(s ->> 'form', s ->> 'code', s ->> 'label', s -> 'amount', s ->> 'rule') ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(x -> 'sch1') WITH ORDINALITY q (s, n) WHERE v_ok)),
      public.tfai_cost_sheet('Schedule 100', 'Part:TEXT|GIFI:TEXT|Account:TEXT|Amount:MONEY', v_balance),
      public.tfai_cost_sheet('Schedule 125', 'Part:TEXT|GIFI:TEXT|Account:TEXT|Amount:MONEY', v_income),
      public.tfai_cost_sheet('Schedules', 'Schedule:TEXT|Title:TEXT|State:TEXT|Reason:TEXT', (SELECT jsonb_agg(jsonb_build_array(s ->> 'schedule', s ->> 'title', s ->> 'state', s ->> 'why') ORDER BY n) FROM jsonb_array_elements(public.tfai_tax_applies(p_company, per, x)) WITH ORDINALITY q (s, n))),
      public.tfai_cost_sheet('Balances carried', 'Balance:TEXT|Day:DATE|Year of origin:TEXT|Amount:MONEY|Status:TEXT|Used:TEXT|Document:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(public.tfai_tax_word(e.content ->> 'type'), e.content -> 'day', coalesce(e.content ->> 'origin', ''), e.content -> 'amount', public.tfai_tax_word(e.content ->> 'status'), CASE WHEN e.content ->> 'status' = 'NOT_CONFIRMED' THEN 'No, an estimate' WHEN (e.content ->> 'day')::date > per.start_date THEN 'No, a later day' ELSE 'Yes' END,
           public.tfai_register_file(p_company, e.source_id)) ORDER BY e.content ->> 'type', e.content ->> 'day', e.id), '[]'::jsonb) FROM public.tfai_register_now(p_company, 'TAX_BALANCE') e WHERE (e.content ->> 'day')::date <= per.end_date)),
      public.tfai_cost_sheet('Disposals', 'Kind:TEXT|Property:TEXT|Day:DATE|Proceeds:MONEY+|Cost:MONEY+|Gain, or loss with a minus:MONEY+|State:TEXT', (SELECT coalesce(jsonb_agg(jsonb_build_array(public.tfai_register_word(g ->> 'kind'), g ->> 'name', g -> 'day', g -> 'proceeds', g -> 'cost', g -> 'gain', CASE WHEN g ->> 'state' = 'OK' THEN 'Counted' ELSE 'Open question' END) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(x -> 'gains') WITH ORDINALITY q (g, n))),
      public.tfai_cost_sheet('Dividends paid', 'Designation:TEXT|Amount:MONEY+', jsonb_build_array(jsonb_build_array('Eligible', x #> '{dividends,eligible}'), jsonb_build_array('Not eligible', x #> '{dividends,other}'))),
      public.tfai_cost_sheet('Corporations', 'Name:TEXT|Relation:TEXT|Business number:TEXT|Limit allocated:MONEY', (SELECT coalesce(jsonb_agg(jsonb_build_array(e.content ->> 'name', public.tfai_tax_word(e.content ->> 'relation'), coalesce(e.content ->> 'number', ''), e.content -> 'limit') ORDER BY e.id), '[]'::jsonb) FROM public.tfai_register_now(p_company, 'ASSOCIATE') e)),
      public.tfai_cost_sheet('Rates', 'Rate:TEXT|From:DATE|To:DATE|Value:DECIMAL|Source:TEXT|Read:DATE', (SELECT coalesce(jsonb_agg(jsonb_build_array(r.code, r.from_date, r.to_date, trim_scale(round(r.value, 8))::text, r.source, r.read_on) ORDER BY r.code, r.from_date), '[]'::jsonb) FROM public.tfai_tax_rates() r WHERE r.from_date <= per.end_date AND r.to_date >= per.start_date AND r.code NOT LIKE 'T5%')),
      public.tfai_cpa_points(x -> 'questions')),
    jsonb_build_array(jsonb_build_object('figure', 'Schedules 100, 125 and 1', 'sources', 'The trial balance of ' || coalesce(x #>> '{tb,day}', per.end_date::text) || ' with the entries of the CPA, by GIFI code', 'rule', 'CRA, T2 guide T4012 and RC4088; functional design R1b, FU-76'),
      jsonb_build_object('figure', 'Tax', 'sources', 'The sheets Schedule 1, Tax status and Rates; each step names its own rule', 'rule', 'CRA corporation tax rates, T2 guide T4012, Ontario corporate income tax (read 2026-12-24)'),
      jsonb_build_object('figure', 'Balances, disposals, dividends', 'sources', 'The registers, each entry with its document', 'rule', 'Functional design R1b, FU-73 and FU-76: an estimate is never used'),
      jsonb_build_object('figure', 'Instalments and payments', 'sources', 'The register of the CRA income tax account for this tax year', 'rule', 'Functional design R1b, FU-70')));
END
$fn$;

CREATE FUNCTION public.tfai_report_t2_comparison(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  x jsonb;
  v_sheets jsonb := '[]'::jsonb;
  v_ask jsonb := '[]'::jsonb;
  b text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.tfai_register_now(p_company, 'TAX_LINE') e WHERE e.content ->> 'year_end' = per.end_date::text) THEN RETURN NULL; END IF;
  x := public.tfai_tax_calc(p_company, per);
  FOREACH b IN ARRAY '{FILED,ASSESSED}'::text[] LOOP
    v_sheets := v_sheets || jsonb_build_array(public.tfai_cost_sheet(CASE b WHEN 'FILED' THEN 'Filed return' ELSE 'Assessment' END, 'Form:TEXT|Line:TEXT|Description:TEXT|' || CASE b WHEN 'FILED' THEN 'Filed' ELSE 'Assessed' END || ':MONEY|Calculated here:MONEY|Difference:MONEY|State:TEXT|Document:TEXT|Recorded:DATE',
      (SELECT coalesce(jsonb_agg(jsonb_build_array(c.form, c.code, c.label, c.stated, c.calculated, c.difference, c.state, CASE WHEN c.state = 'NOT_FILED' THEN '' ELSE public.tfai_register_file(p_company, c.source_id) END, c.day) ORDER BY c.n), '[]'::jsonb) FROM (SELECT z.*, row_number() OVER () AS n FROM public.tfai_tax_compare(p_company, per, x, b) z) c)));
    v_ask := v_ask || coalesce((SELECT jsonb_agg(public.tfai_tax_point('FILED_DIFFERS', concat_ws(' ', public.tfai_tax_word(b), c.form, c.code, c.label), c.difference)) FROM public.tfai_tax_compare(p_company, per, x, b) c WHERE c.state = 'DIFFERENT'), '[]'::jsonb);
  END LOOP;
  RETURN public.tfai_cpa_spec(p_company, per, 'Comparison with the filed return', ARRAY['EQUAL, ROUNDING (one dollar or less), DIFFERENT, NOT_CALCULATED or NOT_FILED. A filed or assessed line is never changed here.', 'A difference is a question for the CPA. The system orders no amended return.'],
    v_sheets || jsonb_build_array(public.tfai_cpa_points(v_ask)),
    '[{"figure": "Filed, assessed", "sources": "Lines of the filed return or the notice of assessment as recorded in the registers, by the tax year they name", "rule": "Functional design R1b, FU-76"},
      {"figure": "Calculated here", "sources": "The paper T2 draft worksheets", "rule": "Functional design R1b, FU-76"}]'::jsonb);
END
$fn$;

-- ---------------------------------------------------------------------------- 4. parts F and G: returns, slips, instalments (FU-77)
CREATE FUNCTION public.tfai_report_returns(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_rows jsonb;
  v_ask jsonb;
  v_pay jsonb;
BEGIN
  SELECT jsonb_agg(jsonb_build_array(public.tfai_tax_word(r.type), r.period, CASE r.applies WHEN 'YES' THEN 'Applies' WHEN 'NO' THEN 'Does not apply' ELSE 'Uncertain' END, r.why, r.due, r.draft, CASE WHEN r.outcome IS NULL THEN 'Not recorded' WHEN r.outcome = 'RECORDED_AS_FILED' THEN 'Recorded as filed' ELSE public.tfai_tax_word(r.outcome) END, r.outcome_day, coalesce(r.confirmation, ''))),
         coalesce(jsonb_agg(public.tfai_tax_point('RETURN_OPEN', public.tfai_tax_word(r.type) || ' ' || r.period, NULL, r.due)) FILTER (WHERE r.open), '[]'::jsonb) INTO v_rows, v_ask FROM public.tfai_tax_returns(p_company, per) r;
  SELECT coalesce(jsonb_agg(jsonb_build_array(y, p.party, p.paid, p.documents, CASE p.answer WHEN 'YES' THEN 'Yes' WHEN 'NO' THEN 'No' ELSE 'Not answered' END) ORDER BY y, p.paid DESC, p.party), '[]'::jsonb),
         v_ask || coalesce(jsonb_agg(public.tfai_tax_point('PAYEE_OPEN', p.party || ', ' || y, p.paid) ORDER BY y, p.party) FILTER (WHERE p.answer IS NULL), '[]'::jsonb) INTO v_pay, v_ask FROM public.tfai_tax_calendar_years(per) y CROSS JOIN LATERAL public.tfai_register_payees(p_company, y) p;
  IF v_pay <> '[]'::jsonb THEN v_ask := v_ask || public.tfai_tax_point('PAYEE_ABROAD'); END IF;
  RETURN public.tfai_cpa_spec(p_company, per, 'Register of returns', ARRAY['The outcome is what you or the CPA recorded. Without an entry this paper never says that a return was filed.', 'The day an NR4 return is due stays empty: the CPA confirms it.'],
    jsonb_build_array(public.tfai_cost_sheet('Returns', 'Return:TEXT|Period:TEXT|Applies:TEXT|Reason:TEXT|Due:DATE|Draft:TEXT|Outcome:TEXT|Day:DATE|Confirmation:TEXT', v_rows),
      public.tfai_cost_sheet('Suppliers above 500', 'Year:INT|Supplier:TEXT|Paid without tax:MONEY+|Documents:INT+|T4A needed:TEXT', v_pay), public.tfai_cpa_points(v_ask)),
    '[{"figure": "Applies", "sources": "Payroll, the registers, the invoice check and Settings", "rule": "Functional design R1b, FU-77"},
      {"figure": "Due", "sources": "https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/payroll/file-information-returns-slip-summaries/when-to-file.html (read 2026-12-24)", "rule": "The last day of February for slips, six months after the year-end for the T2; a day on a weekend or public holiday moves to the next business day"},
      {"figure": "Outcome", "sources": "The register of returns and the GST/HST account", "rule": "Functional design R1b, FU-77"}]'::jsonb);
END
$fn$;

CREATE FUNCTION public.tfai_report_t5_drafts(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  f date := make_date(p_year, 1, 1);
  t date := make_date(p_year, 12, 31);
  ue numeric := public.tfai_tax_rate('T5_ELIGIBLE_UP', f, t); ce numeric := public.tfai_tax_rate('T5_ELIGIBLE_CREDIT', f, t); uo numeric := public.tfai_tax_rate('T5_OTHER_UP', f, t); co numeric := public.tfai_tax_rate('T5_OTHER_CREDIT', f, t);
  r record;
  v_slips jsonb := '[]'::jsonb;
  v_ask jsonb := '[]'::jsonb;
  b11 bigint; b12 bigint; b25 bigint; b26 bigint; v_person boolean;
  s jsonb := '{"10": 0, "11": 0, "12": 0, "24": 0, "25": 0, "26": 0}';
  n int := 0;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.tfai_register_now(p_company, 'DIVIDEND') e WHERE extract(year FROM coalesce(e.content ->> 'paid', e.content ->> 'declared')::date) = p_year) THEN RETURN NULL; END IF;
  FOR r IN SELECT e.content AS c, public.tfai_register_dividend_gaps(e) AS g FROM public.tfai_register_now(p_company, 'DIVIDEND') e WHERE extract(year FROM coalesce(e.content ->> 'paid', e.content ->> 'declared')::date) = p_year ORDER BY e.content ->> 'declared', e.id LOOP
    IF cardinality(r.g) > 0 THEN v_ask := v_ask || jsonb_build_array(jsonb_build_object('says', 'The dividend is not final and has no slip. Missing: ' || (SELECT string_agg(CASE g WHEN 'RESOLUTION' THEN 'the resolution' WHEN 'CLASS' THEN 'the class of shares' ELSE 'the designation' END, ', ') FROM unnest(r.g) g) || '.', 'name', r.c ->> 'recipient', 'amount', r.c -> 'amount', 'day', r.c -> 'declared'));
    ELSIF NOT r.c ? 'paid' THEN v_ask := v_ask || jsonb_build_array(jsonb_build_object('says', 'The day of payment is missing. The dividend has no slip.', 'name', r.c ->> 'recipient', 'amount', r.c -> 'amount', 'day', r.c -> 'declared')); END IF;
  END LOOP;
  FOR r IN SELECT min(e.content ->> 'recipient') AS name, coalesce(sum((e.content ->> 'amount')::bigint) FILTER (WHERE e.content ->> 'designation' = 'ELIGIBLE'), 0)::bigint AS e, coalesce(sum((e.content ->> 'amount')::bigint) FILTER (WHERE e.content ->> 'designation' = 'NOT_ELIGIBLE'), 0)::bigint AS o,
      (SELECT h.content ->> 'relation' FROM public.tfai_register_now(p_company, 'SHAREHOLDER') h WHERE lower(btrim(h.content ->> 'name')) = lower(btrim(min(e.content ->> 'recipient'))) LIMIT 1) AS relation
      FROM public.tfai_register_now(p_company, 'DIVIDEND') e WHERE extract(year FROM (e.content ->> 'paid')::date) = p_year AND cardinality(public.tfai_register_dividend_gaps(e)) = 0 GROUP BY lower(btrim(e.content ->> 'recipient')) ORDER BY 1 LOOP
    v_person := r.relation IS NOT NULL AND r.relation <> 'RELATED_COMPANY';
    IF r.relation IS NULL THEN v_ask := v_ask || jsonb_build_array(jsonb_build_object('says', 'The recipient is not in the register of shareholders: person or corporation is not known, box 23 and the taxable amounts are empty.', 'name', r.name)); END IF;
    IF ue IS NULL THEN v_ask := v_ask || public.tfai_tax_point('DAYS_OUTSIDE', r.name); v_person := false; END IF;
    b11 := CASE WHEN v_person AND r.o > 0 THEN round(r.o * (1 + uo)) END; b12 := round(b11 * co); b25 := CASE WHEN v_person AND r.e > 0 THEN round(r.e * (1 + ue)) END; b26 := round(b25 * ce);
    v_slips := v_slips || jsonb_build_array(jsonb_build_array(r.name, CASE WHEN r.relation IS NULL THEN '' WHEN r.relation = 'RELATED_COMPANY' THEN '3 Corporation' ELSE '1 Individual' END, 'To be entered by the CPA', 'O Original',
      nullif(r.o, 0), b11, b12, nullif(r.e, 0), b25, b26, 'CAD'));
    v_ask := v_ask || jsonb_build_array(jsonb_build_object('says', 'Address and identification number of the recipient (box 22) are not kept here.', 'name', r.name));
    n := n + 1;
    s := jsonb_build_object('10', (s ->> '10')::bigint + r.o, '11', (s ->> '11')::bigint + coalesce(b11, 0), '12', (s ->> '12')::bigint + coalesce(b12, 0), '24', (s ->> '24')::bigint + r.e, '25', (s ->> '25')::bigint + coalesce(b25, 0), '26', (s ->> '26')::bigint + coalesce(b26, 0));
  END LOOP;
  v_ask := v_ask || jsonb_build_array(jsonb_build_object('says', 'The RZ account number of the company for T5 returns is not kept here.'));
  RETURN public.tfai_cpa_slip_spec(p_company, p_year, 'T5 drafts', '["Only dividends that are final: with resolution, class of shares and designation, and paid in the calendar year.", "Taxable amount and credit are empty for a corporation."]'::jsonb,
    jsonb_build_array(
      public.tfai_cost_sheet('T5 slips', 'Recipient:TEXT|23 Type:TEXT|22 Number:TEXT|21 Report code:TEXT|10 Other dividends:MONEY+|11 Taxable amount:MONEY+|12 Tax credit:MONEY+|24 Eligible dividends:MONEY+|25 Taxable amount:MONEY+|26 Tax credit:MONEY+|27 Currency:TEXT', v_slips),
      public.tfai_cost_sheet('T5 Summary', 'Box:TEXT|Description:TEXT|Amount:MONEY|Value:TEXT', jsonb_build_array(jsonb_build_array('', 'Number of slips', NULL, n::text), jsonb_build_array('10', 'Actual amount of dividends other than eligible', s -> '10', ''), jsonb_build_array('11', 'Taxable amount of dividends other than eligible', s -> '11', ''), jsonb_build_array('12', 'Dividend tax credit, other than eligible', s -> '12', ''),
        jsonb_build_array('24', 'Actual amount of eligible dividends', s -> '24', ''), jsonb_build_array('25', 'Taxable amount of eligible dividends', s -> '25', ''), jsonb_build_array('26', 'Dividend tax credit, eligible', s -> '26', ''))),
      public.tfai_cpa_points(v_ask)),
    jsonb_build_array(jsonb_build_object('figure', 'Boxes 10 and 24', 'sources', 'The register of dividends, paid in the calendar year, each with its resolution', 'rule', 'Functional design R1b, FU-68 and FU-77'),
      jsonb_build_object('figure', 'Boxes 11, 12, 25 and 26', 'sources', (SELECT x.source FROM public.tfai_tax_rates() x WHERE x.code = 'T5_OTHER_UP' LIMIT 1) || ' (read 2026-12-24)', 'rule', '115% and 9.0301% of the taxable amount; 138% and 15.0198% of the taxable amount for eligible dividends')));
END
$fn$;

CREATE FUNCTION public.tfai_report_t4a_drafts(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s jsonb := (public.tfai_settings_accepted(p_company)).content;
  v_acct text := (s #>> '{profile,F-013}') || (s #>> '{tax,F-042}');
  v_slips jsonb; v_ask jsonb; v_n int; v_sum bigint;
BEGIN
  SELECT coalesce(jsonb_agg(jsonb_build_array(p.party, 'To be entered by the CPA', p.paid, p.documents) ORDER BY p.party) FILTER (WHERE p.answer = 'YES'), '[]'::jsonb), count(*) FILTER (WHERE p.answer = 'YES'), coalesce(sum(p.paid) FILTER (WHERE p.answer = 'YES'), 0),
         coalesce(jsonb_agg(public.tfai_tax_point('PAYEE_OPEN', p.party, p.paid) ORDER BY p.party) FILTER (WHERE p.answer IS NULL), '[]'::jsonb) || coalesce(jsonb_agg(public.tfai_tax_point('PAYEE_ABROAD', p.party, p.paid) ORDER BY p.party) FILTER (WHERE p.answer = 'YES'), '[]'::jsonb)
    INTO v_slips, v_n, v_sum, v_ask FROM public.tfai_register_payees(p_company, p_year) p;
  IF v_slips = '[]'::jsonb AND v_ask = '[]'::jsonb THEN RETURN NULL; END IF;
  IF v_acct IS NULL AND v_n > 0 THEN v_ask := v_ask || jsonb_build_array(jsonb_build_object('says', 'Business number or payroll account of the company is missing on Settings.')); END IF;
  RETURN public.tfai_cpa_slip_spec(p_company, p_year, 'T4A drafts', '["Fees for services, box 048, without GST/HST. Only suppliers with more than $500 in the calendar year and the answer yes."]'::jsonb,
    jsonb_build_array(public.tfai_cost_sheet('T4A slips', 'Recipient:TEXT|Business or social insurance number:TEXT|048 Fees for services:MONEY+|Documents:INT+', v_slips),
      public.tfai_cost_sheet('T4A Summary', 'Description:TEXT|Amount:MONEY|Value:TEXT', jsonb_build_array(jsonb_build_array('Payroll account', NULL, coalesce(v_acct, '')), jsonb_build_array('Number of slips', NULL, v_n::text), jsonb_build_array('Fees for services', v_sum, ''), jsonb_build_array('Income tax deducted', 0, ''))),
      public.tfai_cpa_points(v_ask)),
    '[{"figure": "Box 048", "sources": "Supplier invoices paid in the calendar year, by the invoice check", "rule": "Functional design R1b, FU-69 and FU-77; CRA, T4A slip"}]'::jsonb);
END
$fn$;

CREATE FUNCTION public.tfai_report_instalments(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  i jsonb := public.tfai_tax_instalments(p_company, per, public.tfai_tax_calc(p_company, per));
  v_sheet text := 'Every:TEXT|No:INT|Due:DATE|1 Tax of the year:MONEY|2 Year before:MONEY|3 Two years before:MONEY';
BEGIN
  RETURN public.tfai_cpa_spec(p_company, per, 'Instalments and days of the next year', ARRAY['Three ways to work out the instalments stand beside each other. The system chooses none: the CPA chooses.', 'Quarterly instalments are shown only when every condition is answered yes.'],
    jsonb_build_array(
      public.tfai_cost_sheet('Required', 'Tax year from:DATE|To:DATE|Required:TEXT|Reason:TEXT|1 Tax of the year:MONEY|2 Year before:MONEY|3 Two years before:MONEY', (SELECT jsonb_agg(jsonb_build_array(q -> 'start', q -> 'end', CASE q ->> 'required' WHEN 'YES' THEN 'Required' WHEN 'NO' THEN 'Not required' ELSE 'Not known' END, q ->> 'why', q -> 'own', q -> 'before', q -> 'two_before') ORDER BY q ->> 'start') FROM (VALUES (i -> 'this'), (i -> 'next')) v (q))),
      public.tfai_cost_sheet('This year', v_sheet, (SELECT coalesce(jsonb_agg(jsonb_build_array(public.tfai_tax_word(r ->> 'every'), r -> 'no', r -> 'day', r -> 'one', r -> 'two', r -> 'three') ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(coalesce(i #> '{this,rows}', '[]')) WITH ORDINALITY z (r, n))),
      public.tfai_cost_sheet('Next year', v_sheet, (SELECT coalesce(jsonb_agg(jsonb_build_array(public.tfai_tax_word(r ->> 'every'), r -> 'no', r -> 'day', r -> 'one', r -> 'two', r -> 'three') ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(coalesce(i #> '{next,rows}', '[]')) WITH ORDINALITY z (r, n))),
      public.tfai_cost_sheet('Tax they rest on', 'Tax year to:DATE|From:TEXT|Part I tax, line 700:MONEY|Ontario tax, line 760:MONEY|Days:INT', (SELECT jsonb_agg(jsonb_build_array(b -> 'end', CASE b ->> 'basis' WHEN 'ASSESSED' THEN 'Assessment' WHEN 'FILED' THEN 'Filed return' WHEN 'CALCULATED' THEN 'Calculated here' ELSE 'Not known' END, b -> 'federal', b -> 'provincial', b -> 'days') ORDER BY n) FROM jsonb_array_elements(i -> 'bases') WITH ORDINALITY z (b, n))),
      public.tfai_cost_sheet('Quarterly conditions', 'Condition:TEXT|Answer:TEXT', (SELECT jsonb_agg(jsonb_build_array(c ->> 'name', public.tfai_tax_word(c ->> 'state')) ORDER BY n) FROM jsonb_array_elements(i -> 'conditions') WITH ORDINALITY z (c, n))),
      public.tfai_cost_sheet('Calendar of the next year', 'Due:DATE|What:TEXT|Note:TEXT', (SELECT coalesce(jsonb_agg(jsonb_build_array(c.day, public.tfai_calendar_title(c.rule_id, c.period_key, c.from_date, c.to_date), coalesce(c.note, '')) ORDER BY c.day, c.rule_id, c.period_key), '[]'::jsonb)
         FROM public.tfai_calendar_expected(p_company, per.end_date + 1, public.tfai_months_after(per.end_date, 12)) c WHERE c.state <> 'NOT_APPLICABLE')),
      public.tfai_cpa_points(i -> 'questions')),
    '[{"figure": "Instalments", "sources": "Assessed or filed lines 700 and 760, else the tax calculated here", "rule": "CRA, T7B-CORP Corporation Instalment Guide (read 2026-12-24): the floor of $3,000 is tested for the federal and the provincial tax one by one"},
      {"figure": "Calendar", "sources": "The compliance calendar of the company", "rule": "Functional design R1b, FU-56 to FU-60"}]'::jsonb);
END
$fn$;

-- ---------------------------------------------------------------------------- 5. part H: the index of source documents (FU-78)
CREATE FUNCTION public.tfai_report_evidence(p_company uuid, p_year int, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE d jsonb := public.tfai_cpa_documents(p_company, per);
BEGIN
  IF d = '[]'::jsonb THEN RETURN NULL; END IF;
  RETURN public.tfai_cpa_spec(p_company, per, 'Index of source documents', ARRAY['Every document of the year that the system knows, in the first category that names it. The package holds copies, byte for byte.', 'Payroll timesheets are private: listed, not packed.'],
    jsonb_build_array(public.tfai_cost_sheet('Documents', 'Category:TEXT|Day:DATE|Document:TEXT|File:TEXT|Bytes:INT|SHA-256:TEXT|Where:TEXT',
      (SELECT jsonb_agg(jsonb_build_array(x ->> 'category', x -> 'day', x ->> 'what', coalesce(x ->> 'file', ''), x -> 'size', coalesce(x ->> 'sha256', ''),
         CASE x ->> 'state' WHEN 'PACKED' THEN 'Documents ' || (x ->> 'zip') || ': ' || (x ->> 'path') WHEN 'SAME_FILE' THEN 'In the same file as another document' WHEN 'PRIVATE' THEN 'Private, listed only' WHEN 'TOO_LARGE' THEN 'Larger than one ZIP holds, listed only' ELSE 'No copy on file, listed only' END) ORDER BY n)
         FROM jsonb_array_elements(d) WITH ORDINALITY z (x, n)))),
    '[{"figure": "Bytes, SHA-256", "sources": "The copy the system took when the document came in", "rule": "Functional design R1b, FU-78"}]'::jsonb) || jsonb_build_object('documents', d);
END
$fn$;

-- ---------------------------------------------------------------------------- 6. the places it hooks into
-- CLS-001: the last package that was finished; a package with a needed paper missing does not satisfy the item
CREATE FUNCTION public.tfai_cpa_close_item(p_company uuid, per public.tfai_fiscal_period, p_item jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT p_item || jsonb_build_object('state', CASE WHEN k.gaps = '[]'::jsonb THEN 'SATISFIED' ELSE 'UNSATISFIED' END, 'detail', CASE WHEN k.id IS NULL THEN 'NOT_PREPARED' WHEN k.gaps <> '[]'::jsonb THEN 'NOT_COMPLETE' END, 'delivered_by', NULL,
           'evidence', CASE WHEN k.id IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('package_id', k.id, 'day', (k.closed_at AT TIME ZONE 'America/Toronto')::date, 'missing', k.gaps) END)
    FROM (SELECT 1) one LEFT JOIN (SELECT * FROM public.tfai_cpa_package x WHERE x.company_id = p_company AND x.period_id = per.id AND x.type = 'PACKAGE' AND x.stage = 'DONE' ORDER BY x.id DESC LIMIT 1) k ON true
$fn$;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_output_kinds()',
$a$    ('CASH_FORECAST', '20', 'Cash forecast 13 weeks', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_forecast')$a$,
$a$    ('CASH_FORECAST', '20', 'Cash forecast 13 weeks', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_forecast'),
    ('TRIAL_BALANCE', '01', 'Trial balance with GIFI codes', '40-CPA-Worksheets/YYYY', '{CSV,PDF,XLSX}', 'FISCAL', 'tfai_report_trial_balance'),
    ('GL_DETAIL', '02', 'General ledger detail', '40-CPA-Worksheets/YYYY', '{CSV,XLSX}', 'FISCAL', 'tfai_report_gl_detail'),
    ('ADJUSTMENTS', '03', 'Adjusting entries', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_adjustments'),
    ('CCA_SCHEDULE', '04', 'Capital cost allowance', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_cca'),
    ('T2_DRAFT', '05', 'T2 draft worksheets', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_t2_draft'),
    ('T2_COMPARISON', '06', 'T2 comparison with the filed return', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_t2_comparison'),
    ('INFORMATION_RETURNS', '07', 'Register of returns', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_returns'),
    ('T5_DRAFTS', '08', 'T5 drafts', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'CALENDAR', 'tfai_report_t5_drafts'),
    ('T4A_DRAFTS', '09', 'T4A drafts', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'CALENDAR', 'tfai_report_t4a_drafts'),
    ('INSTALMENTS', '10', 'Instalments', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_instalments'),
    ('EVIDENCE_INDEX', '11', 'Index of source documents', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_evidence'),
    ('CPA_INDEX', '00', 'CPA package index', '40-CPA-Worksheets/YYYY', '{PDF,XLSX}', 'EVENT', NULL),
    ('CPA_ZIP', '00', 'CPA package', '40-CPA-Worksheets/YYYY', '{ZIP}', 'EVENT', NULL),
    ('ARCHIVE_INDEX', '00', 'Archive index', '90-Archive/YYYY', '{PDF,XLSX}', 'EVENT', NULL),
    ('ARCHIVE_ZIP', '00', 'Archive', '90-Archive/YYYY', '{ZIP}', 'EVENT', NULL)$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('REGISTERS_SET', 'EVENT', true,$a$,
$a$      ('CPA_PACKAGE_ORDERED', 'EVENT', true, 'CPA package ordered for the fiscal year ' || coalesce(d ->> 'year', '') || '.'),
      ('CPA_PACKAGE_DONE', 'EVENT', true, 'CPA package of the fiscal year ' || coalesce(d ->> 'year', '') || ' written' || CASE WHEN coalesce(d ->> 'missing', '0') <> '0' THEN '; not complete, ' || (d ->> 'missing') || ' needed paper(s) missing' ELSE '' END || '.'),
      ('CPA_ARCHIVE_ORDERED', 'EVENT', true, 'Archive ordered for the fiscal year ' || coalesce(d ->> 'year', '') || '.'),
      ('CPA_ARCHIVE_DONE', 'EVENT', true, 'Archive of the fiscal year ' || coalesce(d ->> 'year', '') || ' written.'),
      ('CPA_PACKAGE_FAILED', 'FAULT', false, 'A CPA package or archive was not written: ' || coalesce(d ->> 'code', '') || '.'),
      ('REGISTERS_SET', 'EVENT', true,$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'register_set', 'register_list') THEN$a$,
$a$'register_set', 'register_list', 'tax_worksheets', 'cpa_package') THEN$a$],
    ['public.tfai_register_fields()',
$a$('CRA', 30, 'note', 'TEXT:300', false), ('SLIP', 30, 'note', 'TEXT:300', false)$a$,
$a$('CRA', 30, 'note', 'TEXT:300', false), ('SLIP', 30, 'note', 'TEXT:300', false),
    ('TAX_YEAR', 1, 'year_end', 'DATE', true), ('TAX_YEAR', 2, 'ccpc', 'ENUM:YES,NO', false), ('TAX_YEAR', 3, 'associated', 'ENUM:YES,NO', false), ('TAX_YEAR', 4, 'psb', 'ENUM:YES,NO', false),
    ('TAX_YEAR', 5, 'establishments', 'ENUM:ONTARIO,OTHER', false), ('TAX_YEAR', 6, 'business_limit', 'MONEY', false), ('TAX_YEAR', 7, 'taxable_capital', 'MONEY', false), ('TAX_YEAR', 8, 'aaii', 'MONEY', false),
    ('TAX_YEAR', 9, 'active_income', 'MONEY:MINUS', false), ('TAX_YEAR', 10, 'compliance', 'ENUM:YES,NO', false), ('TAX_YEAR', 11, 'loss_applied', 'MONEY', false), ('TAX_YEAR', 12, 'capital_loss_applied', 'MONEY', false),
    ('TAX_YEAR', 13, 'donations_claimed', 'MONEY', false), ('TAX_YEAR', 14, 'cca', 'ENUM:MAXIMUM,NONE', false), ('TAX_YEAR', 15, 'next_tax', 'MONEY', false), ('TAX_YEAR', 30, 'note', 'TEXT:300', false),
    ('TAX_BALANCE', 1, 'type', 'ENUM:GRIP,LRIP,ERDTOH,NERDTOH,CDA,NON_CAPITAL_LOSS,NET_CAPITAL_LOSS,DONATIONS', true), ('TAX_BALANCE', 2, 'day', 'DATE:PAST', true), ('TAX_BALANCE', 3, 'amount', 'MONEY', true),
    ('TAX_BALANCE', 4, 'status', 'ENUM:CONFIRMED_BY_CPA,FROM_FILED_RETURN,NOT_CONFIRMED', true), ('TAX_BALANCE', 5, 'origin', 'INT:1990-2200', false), ('TAX_BALANCE', 30, 'note', 'TEXT:300', false),
    ('CCA_CLASS', 1, 'class', 'CLASS', true), ('CCA_CLASS', 2, 'year_end', 'DATE', true), ('CCA_CLASS', 3, 'opening', 'MONEY', false), ('CCA_CLASS', 4, 'claim', 'MONEY', false),
    ('CCA_CLASS', 5, 'basis', 'ENUM:FILED_RETURN,CPA,ESTIMATE', true), ('CCA_CLASS', 30, 'note', 'TEXT:300', false), ('TAX_LINE', 1, 'year_end', 'DATE', true),
    ('TAX_LINE', 2, 'form', 'ENUM:GIFI,T2,S1,S2,S3,S4,S5,S6,S7,S8,S50,S53,S55,S500', true), ('TAX_LINE', 3, 'code', 'CODE', true), ('TAX_LINE', 4, 'amount', 'MONEY:MINUS', true),
    ('TAX_LINE', 5, 'basis', 'ENUM:FILED,ASSESSED', true), ('TAX_LINE', 30, 'note', 'TEXT:300', false), ('ASSOCIATE', 1, 'name', 'TEXT:120', true), ('ASSOCIATE', 2, 'relation', 'ENUM:ASSOCIATED,RELATED', true),
    ('ASSOCIATE', 3, 'number', 'BN', false), ('ASSOCIATE', 4, 'limit', 'MONEY', false), ('ASSOCIATE', 30, 'note', 'TEXT:300', false), ('RETURN', 1, 'type', 'ENUM:T2,T4,T4A,T4A_NR,T5,NR4,GST_HST', true),
    ('RETURN', 2, 'year', 'INT:1990-2200', true), ('RETURN', 3, 'state', 'ENUM:NOT_NEEDED,PREPARED,FILED_BY_CPA,ACCEPTED,REJECTED,AMENDED', true), ('RETURN', 4, 'filed', 'DATE:PAST', false),
    ('RETURN', 5, 'confirmation', 'TEXT:120', false), ('RETURN', 30, 'note', 'TEXT:300', false)$a$],
    ['public.tfai_register_value(text, text, text, jsonb, text, integer)',
$a$    WHEN 'KEY' THEN$a$,
$a$    WHEN 'CODE' THEN
      IF x !~ '^[0-9]{3,4}$' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', p_field, 'row', p_row)); END IF;
      RETURN to_jsonb(x);
    WHEN 'BN' THEN  -- a business number with its corporation tax account
      IF upper(x) !~ '^[0-9]{9} ?RC ?[0-9]{4}$' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', p_field, 'row', p_row)); END IF;
      RETURN to_jsonb(regexp_replace(upper(x), '^([0-9]{9}) ?RC ?([0-9]{4})$', '\1 RC\2'));
    WHEN 'KEY' THEN$a$],
    ['public.tfai_register_check(uuid, uuid, text, jsonb, integer)',
$a$(28, 'SLIP', 'tax_year', 'YEAR_NOT_ENDED', (c ->> 'tax_year')::int > extract(year FROM public.tfai_today()))) r (n, kind, field, rule, bad)$a$,
$a$(28, 'SLIP', 'tax_year', 'YEAR_NOT_ENDED', (c ->> 'tax_year')::int > extract(year FROM public.tfai_today())),
    (29, p_kind, 'year_end', 'NOT_A_YEAR_END', p_kind IN ('TAX_YEAR', 'CCA_CLASS', 'TAX_LINE') AND NOT EXISTS (SELECT 1 FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND f.end_date::text = c ->> 'year_end')),
    (30, 'CCA_CLASS', 'opening', 'CCA_NEEDS', NOT c ? 'opening' AND NOT c ? 'claim'),
    (31, 'TAX_YEAR', 'business_limit', 'ABOVE_LIMIT', (c ->> 'business_limit')::bigint > 50000000),
    (32, 'ASSOCIATE', 'limit', 'ABOVE_LIMIT', (c ->> 'limit')::bigint > 50000000),
    (33, 'TAX_LINE', 'code', 'CODE_FORM', length(c ->> 'code') <> CASE c ->> 'form' WHEN 'GIFI' THEN 4 ELSE 3 END),
    (34, 'RETURN', 'filed', 'PAIR', c ? 'filed' <> (c ->> 'state' IN ('FILED_BY_CPA', 'ACCEPTED', 'REJECTED', 'AMENDED'))),
    (35, p_kind, CASE p_kind WHEN 'CCA_CLASS' THEN 'class' WHEN 'TAX_LINE' THEN 'code' WHEN 'RETURN' THEN 'type' WHEN 'TAX_BALANCE' THEN 'day' ELSE 'year_end' END, 'ALREADY_THERE', p_kind IN ('TAX_YEAR', 'TAX_BALANCE', 'CCA_CLASS', 'TAX_LINE', 'RETURN')
       AND EXISTS (SELECT 1 FROM public.tfai_register_now(p_company, p_kind) e WHERE e.item_id <> p_item AND public.tfai_register_key(p_kind, e.content) = public.tfai_register_key(p_kind, c)))) r (n, kind, field, rule, bad)$a$],
    ['public.tfai_register_name(text, jsonb)',
$a$WHEN 'DIVIDEND' THEN (c ->> 'recipient') || ' ' || (c ->> 'declared') END$a$,
$a$WHEN 'DIVIDEND' THEN (c ->> 'recipient') || ' ' || (c ->> 'declared')
  WHEN 'TAX_YEAR' THEN 'Tax year to ' || (c ->> 'year_end') WHEN 'TAX_BALANCE' THEN public.tfai_tax_word(c ->> 'type') || ' ' || (c ->> 'day') || coalesce(', of ' || (c ->> 'origin'), '') WHEN 'CCA_CLASS' THEN 'Class ' || (c ->> 'class') || ', ' || (c ->> 'year_end')
  WHEN 'TAX_LINE' THEN public.tfai_tax_word(c ->> 'basis') || ' ' || (c ->> 'form') || ' ' || (c ->> 'code') || ', ' || (c ->> 'year_end') WHEN 'RETURN' THEN public.tfai_tax_word(c ->> 'type') || ' ' || (c ->> 'year') END$a$],
    ['public.tfai_register_set_do(uuid, bigint, jsonb)',
$a$      IF old.id IS NULL AND v_kind IN ('MOVEMENT', 'PAYEE') THEN
        SELECT * INTO old FROM public.tfai_register_entry z WHERE z.company_id = p_company AND z.kind = v_kind
           AND CASE v_kind WHEN 'MOVEMENT' THEN z.content ->> 'key' = c ->> 'key' ELSE public.tfai_supplier_key(z.content ->> 'name') = public.tfai_supplier_key(c ->> 'name') END ORDER BY z.id DESC LIMIT 1;
        IF old.id IS NOT NULL THEN c := old.content || c; v_src := coalesce(v_src, old.source_id); END IF;
      END IF;$a$,
$a$      IF old.id IS NULL AND public.tfai_register_key(v_kind, c) IS NOT NULL THEN
        SELECT * INTO old FROM public.tfai_register_entry z WHERE z.company_id = p_company AND z.kind = v_kind AND public.tfai_register_key(v_kind, z.content) = public.tfai_register_key(v_kind, c)
           AND NOT EXISTS (SELECT 1 FROM public.tfai_register_entry w WHERE w.company_id = p_company AND w.item_id = z.item_id AND w.version_no > z.version_no) ORDER BY z.state = 'ACTIVE' DESC, z.id DESC LIMIT 1;
        IF old.state = 'ACTIVE' THEN  -- what the new answer leaves out stays, what it empties goes
          c := (old.content - ARRAY(SELECT z.key FROM jsonb_each_text(x -> 'values') z WHERE coalesce(btrim(z.value), '') = '')) || c;
        END IF;
        IF old.id IS NOT NULL THEN v_src := coalesce(v_src, old.source_id); END IF;
      END IF;$a$],
    ['public.tfai_register_set_do(uuid, bigint, jsonb)',
$a$CASE WHEN v_kind IN ('MOVEMENT', 'PAYEE') THEN 'Answered by the user' ELSE '' END$a$,
$a$CASE WHEN public.tfai_register_key(v_kind, c) IS NOT NULL AND nullif(x ->> 'item_id', '') IS NULL THEN 'Answered by the user' ELSE '' END$a$],
    ['public.tfai_register_list_do(uuid, bigint, jsonb)',
$a$INVESTMENT,SLIP,CRA,PAYEE}'$a$,
$a$INVESTMENT,SLIP,CRA,PAYEE,TAX_YEAR,TAX_BALANCE,CCA_CLASS,TAX_LINE,ASSOCIATE,RETURN}'$a$],
    ['public.tfai_output_order(uuid, bigint, text, int, text, jsonb)',
$a$o.state IN ('REQUESTED', 'WRITTEN') THEN RETURN o; END IF;$a$,
$a$o.state IN ('REQUESTED', 'WRITTEN')
     -- WP-16: a paper of a package that found a changed file is written anew, because its own file can be the changed one
     AND NOT EXISTS (SELECT 1 FROM public.tfai_cpa_package q WHERE q.company_id = p_company AND q.code = 'E-PACKAGE-MEMBER' AND o.state = 'WRITTEN' AND (q.index_id = o.id OR q.papers @> jsonb_build_array(jsonb_build_object('output_id', o.id))))
  THEN RETURN o; END IF;$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$  v_folders := public.tfai_desk_folders(v_ok, v_main);$a$,
$a$  PERFORM public.tfai_cpa_step(v_ok);  -- WP-16: papers, then the index, then the ZIP files
  v_folders := public.tfai_desk_folders(v_ok, v_main);$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$v_old.id IS NOT NULL AND o.fiscal_year > 0 THEN$a$,
$a$v_old.id IS NOT NULL AND o.fiscal_year > 0 AND o.folder NOT LIKE '90-Archive%' THEN$a$],
    ['public.tfai_agent_desk_ack(uuid, jsonb)',
$a$CASE WHEN o.fiscal_year = 0 THEN 'KEPT'$a$,
$a$CASE WHEN o.fiscal_year = 0 OR o.folder LIKE '90-Archive%' THEN 'KEPT'$a$],
    ['public.tfai_desk_ack_ok(jsonb)',
$a$NOT IN ('XLSX', 'PDF')$a$,
$a$NOT IN ('XLSX', 'PDF', 'CSV', 'ZIP')$a$],
    ['public.tfai_close_checklist(uuid, tfai_fiscal_period, date, date)',
$a$IN ('AR_AGING', 'AP_AGING', 'CPA_ADJUSTMENTS')$a$,
$a$IN ('AR_AGING', 'AP_AGING', 'CPA_ADJUSTMENTS', 'CPA_PACKAGE')$a$],
    ['public.tfai_ledger_close_item(uuid, tfai_fiscal_period, jsonb)',
$a$  IF p_item ->> 'item' IN ('AR_AGING', 'AP_AGING') THEN$a$,
$a$  IF p_item ->> 'item' = 'CPA_PACKAGE' THEN RETURN public.tfai_cpa_close_item(p_company, per, p_item); END IF;
  IF p_item ->> 'item' IN ('AR_AGING', 'AP_AGING') THEN$a$]];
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

-- ---------------------------------------------------------------------------- 7. tools
CREATE FUNCTION public.tfai_tool_cpa_package(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_cpa_package_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

CREATE FUNCTION public.tfai_tool_tax_worksheets(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_tax_worksheets_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

REVOKE ALL ON FUNCTION
  public.tfai_register_key(text, jsonb), public.tfai_tax_rates(), public.tfai_tax_rate(text, date, date), public.tfai_cca_classes(), public.tfai_cca_ceiling(date),
  public.tfai_cca_rule(text, numeric, date, date, text), public.tfai_tax_says(), public.tfai_tax_point(text, text, bigint, date), public.tfai_tax_side(text, text),
  public.tfai_tax_tb(uuid, public.tfai_fiscal_period), public.tfai_tax_totals(jsonb), public.tfai_tax_gifi(jsonb, text[]), public.tfai_tax_word(text),
  public.tfai_tax_answer(uuid, public.tfai_fiscal_period), public.tfai_tax_balance(uuid, text, public.tfai_fiscal_period),
  public.tfai_cca(uuid, public.tfai_fiscal_period), public.tfai_tax_gains(uuid, public.tfai_fiscal_period), public.tfai_tax_dividends(uuid, date, date),
  public.tfai_tax_calc(uuid, public.tfai_fiscal_period), public.tfai_tax_applies(uuid, public.tfai_fiscal_period, jsonb), public.tfai_tax_figures(jsonb),
  public.tfai_tax_compare(uuid, public.tfai_fiscal_period, jsonb, text), public.tfai_tax_base(uuid, public.tfai_fiscal_period, jsonb),
  public.tfai_tax_schedule(date, date, boolean, jsonb, jsonb, jsonb, text), public.tfai_tax_instalments(uuid, public.tfai_fiscal_period, jsonb),
  public.tfai_tax_calendar_years(public.tfai_fiscal_period), public.tfai_tax_returns(uuid, public.tfai_fiscal_period),
  public.tfai_cpa_documents(uuid, public.tfai_fiscal_period), public.tfai_cpa_papers(), public.tfai_cpa_collect(uuid, bigint, public.tfai_fiscal_period),
  public.tfai_cpa_why(text), public.tfai_cpa_members(uuid, jsonb), public.tfai_cpa_kept(public.tfai_fiscal_period),
  public.tfai_cpa_index_spec(public.tfai_cpa_package, public.tfai_fiscal_period),
  public.tfai_cpa_zip_spec(public.tfai_cpa_package, public.tfai_fiscal_period, text, jsonb), public.tfai_cpa_step(uuid[]), public.tfai_cpa_json(public.tfai_cpa_package),
  public.tfai_cpa_package_do(uuid, bigint, jsonb), public.tfai_tax_worksheets_do(uuid, bigint, jsonb),
  public.tfai_cpa_spec(uuid, public.tfai_fiscal_period, text, text[], jsonb, jsonb), public.tfai_cpa_slip_spec(uuid, int, text, jsonb, jsonb, jsonb),
  public.tfai_cpa_points(jsonb), public.tfai_report_trial_balance(uuid, int, public.tfai_fiscal_period),
  public.tfai_report_gl_detail(uuid, int, public.tfai_fiscal_period), public.tfai_report_adjustments(uuid, int, public.tfai_fiscal_period),
  public.tfai_report_cca(uuid, int, public.tfai_fiscal_period), public.tfai_report_t2_draft(uuid, int, public.tfai_fiscal_period),
  public.tfai_report_t2_comparison(uuid, int, public.tfai_fiscal_period), public.tfai_report_returns(uuid, int, public.tfai_fiscal_period),
  public.tfai_report_t5_drafts(uuid, int, public.tfai_fiscal_period), public.tfai_report_t4a_drafts(uuid, int, public.tfai_fiscal_period),
  public.tfai_report_instalments(uuid, int, public.tfai_fiscal_period), public.tfai_report_evidence(uuid, int, public.tfai_fiscal_period),
  public.tfai_cpa_close_item(uuid, public.tfai_fiscal_period, jsonb), public.tfai_tool_cpa_package(jsonb), public.tfai_tool_tax_worksheets(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  public.tfai_cpa_package_do(uuid, bigint, jsonb), public.tfai_tax_worksheets_do(uuid, bigint, jsonb), public.tfai_tool_cpa_package(jsonb),
  public.tfai_tool_tax_worksheets(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, description) VALUES
  ('cpa_package', 'tfai_tool_cpa_package', 'DENY_CPA_PACKAGE', NULL, NULL, false, 'IMPORT_SOURCES', false, false, '{fiscal_year,period_end,type}',
   'Prepare the CPA package of a fiscal year, or the archive of a closed one. type PACKAGE brings every working paper of 40-CPA-Worksheets and the reports of 50-Corp-Reports for that year up to date, then writes the index with the '
   || 'open points and the reason of every absent paper, then ZIP archives with the papers and with the source documents. type ARCHIVE is for a year with the status FINALIZED only: the papers as they stand, an index with checksums and '
   || 'one ZIP in 90-Archive. Nothing leaves the Drive of the user and nothing is changed or taken away. Only on the word of the user. The work goes on by itself; tax_worksheets shows its state.'),
  ('tax_worksheets', 'tfai_tool_tax_worksheets', 'DENY_TAX_WORKSHEETS', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{fiscal_year,period_end}',
   'The working papers for the CPA for a fiscal year, as a draft: what the CPA has to answer first (CCPC, associated corporations, personal services business, establishments, passive income), the open points, net income for tax '
   || 'purposes with every line of Schedule 1, the tax step by step with the rule of each line, capital cost allowance by class, which schedules apply and why, the lines of the filed return and of the assessment beside the figures worked '
   || 'out here, the register of returns with due days, instalments, and the state of the last CPA packages with their documents. Without the answers no tax is shown: ask the user to get them from the CPA and never assume one. Answers go '
   || 'into the registers with register_set, kinds TAX_YEAR, TAX_BALANCE, CCA_CLASS, TAX_LINE, ASSOCIATE and RETURN. The papers themselves are ordered one by one with output_request or together with cpa_package.');
UPDATE public.tfai_tool SET description = description
   || ' kind also takes the answers for a tax year: TAX_YEAR, TAX_BALANCE, CCA_CLASS (tax cost of a class at the start and the claim), TAX_LINE (a line of the filed re'
   || 'turn or of the assessment), ASSOCIATE (associated or related corporation) and RETURN (what became of a return). They come from the user or a document of the CPA, never from a guess.' WHERE name = 'register_set';

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 57;
UPDATE public.tfai_instance SET schema_head = 57;

DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
