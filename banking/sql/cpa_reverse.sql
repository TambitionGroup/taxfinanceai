-- Reverse of cpa_base.sql, cpa_run.sql and cpa_out.sql: the functions as they were at schema head 56.
-- An answer for a tax year, a package and a written working paper are history of the company: with one of them the migration is not reversed.
SET LOCAL ROLE tfai_svc;  -- forced RLS: the table is visible to the K3 role
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_register_entry e WHERE e.kind IN ('TAX_YEAR', 'TAX_BALANCE', 'CCA_CLASS', 'TAX_LINE', 'ASSOCIATE', 'RETURN')) OR EXISTS (SELECT 1 FROM public.tfai_cpa_package)
     OR EXISTS (SELECT 1 FROM public.tfai_output o WHERE o.report IN ('TRIAL_BALANCE', 'GL_DETAIL', 'ADJUSTMENTS', 'CCA_SCHEDULE', 'T2_DRAFT', 'T2_COMPARISON', 'INFORMATION_RETURNS', 'T5_DRAFTS', 'T4A_DRAFTS', 'INSTALMENTS', 'EVIDENCE_INDEX', 'CPA_INDEX', 'CPA_ZIP', 'ARCHIVE_INDEX', 'ARCHIVE_ZIP')) THEN
    RAISE EXCEPTION 'E-CPA-HISTORY: answers for a tax year, packages or working papers exist; the WP-16 migration is not reversed';
  END IF;
END
$guard$;
RESET ROLE;
DELETE FROM public.tfai_tool WHERE name = ANY ('{cpa_package,tax_worksheets}'::text[]);
UPDATE public.tfai_tool SET description = left(description, strpos(description, ' kind also takes the answers for a tax year:') - 1) WHERE name = 'register_set';

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_output_kinds()',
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
    ('ARCHIVE_ZIP', '00', 'Archive', '90-Archive/YYYY', '{ZIP}', 'EVENT', NULL)$a$,
$a$    ('CASH_FORECAST', '20', 'Cash forecast 13 weeks', '50-Corp-Reports/YYYY', '{PDF,XLSX}', 'FISCAL', 'tfai_report_forecast')$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('CPA_PACKAGE_ORDERED', 'EVENT', true, 'CPA package ordered for the fiscal year ' || coalesce(d ->> 'year', '') || '.'),
      ('CPA_PACKAGE_DONE', 'EVENT', true, 'CPA package of the fiscal year ' || coalesce(d ->> 'year', '') || ' written' || CASE WHEN coalesce(d ->> 'missing', '0') <> '0' THEN '; not complete, ' || (d ->> 'missing') || ' needed paper(s) missing' ELSE '' END || '.'),
      ('CPA_ARCHIVE_ORDERED', 'EVENT', true, 'Archive ordered for the fiscal year ' || coalesce(d ->> 'year', '') || '.'),
      ('CPA_ARCHIVE_DONE', 'EVENT', true, 'Archive of the fiscal year ' || coalesce(d ->> 'year', '') || ' written.'),
      ('CPA_PACKAGE_FAILED', 'FAULT', false, 'A CPA package or archive was not written: ' || coalesce(d ->> 'code', '') || '.'),
      ('REGISTERS_SET', 'EVENT', true,$a$,
$a$      ('REGISTERS_SET', 'EVENT', true,$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'register_set', 'register_list', 'tax_worksheets', 'cpa_package') THEN$a$,
$a$'register_set', 'register_list') THEN$a$],
    ['public.tfai_register_fields()',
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
    ('RETURN', 5, 'confirmation', 'TEXT:120', false), ('RETURN', 30, 'note', 'TEXT:300', false)$a$,
$a$('CRA', 30, 'note', 'TEXT:300', false), ('SLIP', 30, 'note', 'TEXT:300', false)$a$],
    ['public.tfai_register_value(text, text, text, jsonb, text, integer)',
$a$    WHEN 'CODE' THEN
      IF x !~ '^[0-9]{3,4}$' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', p_field, 'row', p_row)); END IF;
      RETURN to_jsonb(x);
    WHEN 'BN' THEN  -- a business number with its corporation tax account
      IF upper(x) !~ '^[0-9]{9} ?RC ?[0-9]{4}$' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', p_field, 'row', p_row)); END IF;
      RETURN to_jsonb(regexp_replace(upper(x), '^([0-9]{9}) ?RC ?([0-9]{4})$', '\1 RC\2'));
    WHEN 'KEY' THEN$a$,
$a$    WHEN 'KEY' THEN$a$],
    ['public.tfai_register_check(uuid, uuid, text, jsonb, integer)',
$a$(28, 'SLIP', 'tax_year', 'YEAR_NOT_ENDED', (c ->> 'tax_year')::int > extract(year FROM public.tfai_today())),
    (29, p_kind, 'year_end', 'NOT_A_YEAR_END', p_kind IN ('TAX_YEAR', 'CCA_CLASS', 'TAX_LINE') AND NOT EXISTS (SELECT 1 FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND f.end_date::text = c ->> 'year_end')),
    (30, 'CCA_CLASS', 'opening', 'CCA_NEEDS', NOT c ? 'opening' AND NOT c ? 'claim'),
    (31, 'TAX_YEAR', 'business_limit', 'ABOVE_LIMIT', (c ->> 'business_limit')::bigint > 50000000),
    (32, 'ASSOCIATE', 'limit', 'ABOVE_LIMIT', (c ->> 'limit')::bigint > 50000000),
    (33, 'TAX_LINE', 'code', 'CODE_FORM', length(c ->> 'code') <> CASE c ->> 'form' WHEN 'GIFI' THEN 4 ELSE 3 END),
    (34, 'RETURN', 'filed', 'PAIR', c ? 'filed' <> (c ->> 'state' IN ('FILED_BY_CPA', 'ACCEPTED', 'REJECTED', 'AMENDED'))),
    (35, p_kind, CASE p_kind WHEN 'CCA_CLASS' THEN 'class' WHEN 'TAX_LINE' THEN 'code' WHEN 'RETURN' THEN 'type' WHEN 'TAX_BALANCE' THEN 'day' ELSE 'year_end' END, 'ALREADY_THERE', p_kind IN ('TAX_YEAR', 'TAX_BALANCE', 'CCA_CLASS', 'TAX_LINE', 'RETURN')
       AND EXISTS (SELECT 1 FROM public.tfai_register_now(p_company, p_kind) e WHERE e.item_id <> p_item AND public.tfai_register_key(p_kind, e.content) = public.tfai_register_key(p_kind, c)))) r (n, kind, field, rule, bad)$a$,
$a$(28, 'SLIP', 'tax_year', 'YEAR_NOT_ENDED', (c ->> 'tax_year')::int > extract(year FROM public.tfai_today()))) r (n, kind, field, rule, bad)$a$],
    ['public.tfai_register_name(text, jsonb)',
$a$WHEN 'DIVIDEND' THEN (c ->> 'recipient') || ' ' || (c ->> 'declared')
  WHEN 'TAX_YEAR' THEN 'Tax year to ' || (c ->> 'year_end') WHEN 'TAX_BALANCE' THEN public.tfai_tax_word(c ->> 'type') || ' ' || (c ->> 'day') || coalesce(', of ' || (c ->> 'origin'), '') WHEN 'CCA_CLASS' THEN 'Class ' || (c ->> 'class') || ', ' || (c ->> 'year_end')
  WHEN 'TAX_LINE' THEN public.tfai_tax_word(c ->> 'basis') || ' ' || (c ->> 'form') || ' ' || (c ->> 'code') || ', ' || (c ->> 'year_end') WHEN 'RETURN' THEN public.tfai_tax_word(c ->> 'type') || ' ' || (c ->> 'year') END$a$,
$a$WHEN 'DIVIDEND' THEN (c ->> 'recipient') || ' ' || (c ->> 'declared') END$a$],
    ['public.tfai_register_set_do(uuid, bigint, jsonb)',
$a$      IF old.id IS NULL AND public.tfai_register_key(v_kind, c) IS NOT NULL THEN
        SELECT * INTO old FROM public.tfai_register_entry z WHERE z.company_id = p_company AND z.kind = v_kind AND public.tfai_register_key(v_kind, z.content) = public.tfai_register_key(v_kind, c)
           AND NOT EXISTS (SELECT 1 FROM public.tfai_register_entry w WHERE w.company_id = p_company AND w.item_id = z.item_id AND w.version_no > z.version_no) ORDER BY z.state = 'ACTIVE' DESC, z.id DESC LIMIT 1;
        IF old.state = 'ACTIVE' THEN  -- what the new answer leaves out stays, what it empties goes
          c := (old.content - ARRAY(SELECT z.key FROM jsonb_each_text(x -> 'values') z WHERE coalesce(btrim(z.value), '') = '')) || c;
        END IF;
        IF old.id IS NOT NULL THEN v_src := coalesce(v_src, old.source_id); END IF;
      END IF;$a$,
$a$      IF old.id IS NULL AND v_kind IN ('MOVEMENT', 'PAYEE') THEN
        SELECT * INTO old FROM public.tfai_register_entry z WHERE z.company_id = p_company AND z.kind = v_kind
           AND CASE v_kind WHEN 'MOVEMENT' THEN z.content ->> 'key' = c ->> 'key' ELSE public.tfai_supplier_key(z.content ->> 'name') = public.tfai_supplier_key(c ->> 'name') END ORDER BY z.id DESC LIMIT 1;
        IF old.id IS NOT NULL THEN c := old.content || c; v_src := coalesce(v_src, old.source_id); END IF;
      END IF;$a$],
    ['public.tfai_register_set_do(uuid, bigint, jsonb)',
$a$CASE WHEN public.tfai_register_key(v_kind, c) IS NOT NULL AND nullif(x ->> 'item_id', '') IS NULL THEN 'Answered by the user' ELSE '' END$a$,
$a$CASE WHEN v_kind IN ('MOVEMENT', 'PAYEE') THEN 'Answered by the user' ELSE '' END$a$],
    ['public.tfai_register_list_do(uuid, bigint, jsonb)',
$a$INVESTMENT,SLIP,CRA,PAYEE,TAX_YEAR,TAX_BALANCE,CCA_CLASS,TAX_LINE,ASSOCIATE,RETURN}'$a$,
$a$INVESTMENT,SLIP,CRA,PAYEE}'$a$],
    ['public.tfai_output_order(uuid, bigint, text, int, text, jsonb)',
$a$o.state IN ('REQUESTED', 'WRITTEN')
     -- WP-16: a paper of a package that found a changed file is written anew, because its own file can be the changed one
     AND NOT EXISTS (SELECT 1 FROM public.tfai_cpa_package q WHERE q.company_id = p_company AND q.code = 'E-PACKAGE-MEMBER' AND o.state = 'WRITTEN' AND (q.index_id = o.id OR q.papers @> jsonb_build_array(jsonb_build_object('output_id', o.id))))
  THEN RETURN o; END IF;$a$,
$a$o.state IN ('REQUESTED', 'WRITTEN') THEN RETURN o; END IF;$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$  PERFORM public.tfai_cpa_step(v_ok);  -- WP-16: papers, then the index, then the ZIP files
  v_folders := public.tfai_desk_folders(v_ok, v_main);$a$,
$a$  v_folders := public.tfai_desk_folders(v_ok, v_main);$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$v_old.id IS NOT NULL AND o.fiscal_year > 0 AND o.folder NOT LIKE '90-Archive%' THEN$a$,
$a$v_old.id IS NOT NULL AND o.fiscal_year > 0 THEN$a$],
    ['public.tfai_agent_desk_ack(uuid, jsonb)',
$a$CASE WHEN o.fiscal_year = 0 OR o.folder LIKE '90-Archive%' THEN 'KEPT'$a$,
$a$CASE WHEN o.fiscal_year = 0 THEN 'KEPT'$a$],
    ['public.tfai_desk_ack_ok(jsonb)',
$a$NOT IN ('XLSX', 'PDF', 'CSV', 'ZIP')$a$,
$a$NOT IN ('XLSX', 'PDF')$a$],
    ['public.tfai_close_checklist(uuid, tfai_fiscal_period, date, date)',
$a$IN ('AR_AGING', 'AP_AGING', 'CPA_ADJUSTMENTS', 'CPA_PACKAGE')$a$,
$a$IN ('AR_AGING', 'AP_AGING', 'CPA_ADJUSTMENTS')$a$],
    ['public.tfai_ledger_close_item(uuid, tfai_fiscal_period, jsonb)',
$a$  IF p_item ->> 'item' = 'CPA_PACKAGE' THEN RETURN public.tfai_cpa_close_item(p_company, per, p_item); END IF;
  IF p_item ->> 'item' IN ('AR_AGING', 'AP_AGING') THEN$a$,
$a$  IF p_item ->> 'item' IN ('AR_AGING', 'AP_AGING') THEN$a$]];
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

DROP FUNCTION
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
  public.tfai_cpa_close_item(uuid, public.tfai_fiscal_period, jsonb), public.tfai_tool_cpa_package(jsonb), public.tfai_tool_tax_worksheets(jsonb);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

DELETE FROM tfai_bk.table_class WHERE tbl = 'tfai_cpa_package';
DROP TABLE public.tfai_cpa_package;
ALTER TABLE public.tfai_register_entry DROP CONSTRAINT tfai_register_entry_kind_check;
ALTER TABLE public.tfai_register_entry ADD CONSTRAINT tfai_register_entry_kind_check CHECK (kind IN ('ASSET', 'DEFERRAL', 'INVESTMENT', 'LOAN', 'SHAREHOLDER', 'MOVEMENT', 'DIVIDEND', 'PAYEE', 'CRA', 'SLIP'));

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 56;
UPDATE public.tfai_instance SET schema_head = 56;
