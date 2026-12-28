-- Section 2: the approval of a pay run, the pay slips and the payment notice (R-131, R-173, R-174), timesheets of every form (R-082, R-083), wages paid outside (R-134), office and vehicle costs (R-084, R-085).
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the pay run of one period: what an approval refers to, and its fingerprint
CREATE FUNCTION public.tfai_pay_run_state(p_company uuid, p_period uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH e AS (SELECT x.code, l.id, coalesce(l.state, 'NONE') AS state, l.version_no, l.pack, l.result, coalesce(l.returned ->> 'result' = 'DIFFERENT', false) AS other
               FROM public.tfai_pay_period t CROSS JOIN LATERAL public.tfai_period_employees(t) x
               LEFT JOIN public.tfai_pay_line l ON l.company_id = p_company AND l.period_id = t.id AND l.employee_id = x.id AND l.state IN ('DRAFT', 'STALE', 'FINAL')
              WHERE t.company_id = p_company AND t.id = p_period)
  SELECT jsonb_build_object('state', CASE WHEN count(*) = 0 OR bool_or(e.state IN ('NONE', 'STALE')) THEN 'NOT_READY' WHEN bool_and(e.state = 'FINAL') THEN 'APPROVED' ELSE 'READY' END,
    'content_sha256', encode(sha256(convert_to(coalesce(jsonb_agg(jsonb_build_array(e.code, e.id, e.version_no, e.state, e.pack, e.result) ORDER BY e.code), '[]'::jsonb)::text, 'UTF8')), 'hex'),
    'missing', coalesce(jsonb_agg(e.code ORDER BY e.code) FILTER (WHERE e.state IN ('NONE', 'STALE')), '[]'::jsonb),
    'different', coalesce(jsonb_agg(e.code ORDER BY e.code) FILTER (WHERE e.state = 'DRAFT' AND e.other), '[]'::jsonb)) FROM e
$fn$;

-- the pay slip of a line that is final: written into the Inbox folder of the timesheets, where it stays
CREATE FUNCTION public.tfai_payroll_slip(p_company uuid, p_line uuid, p_user bigint) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  l public.tfai_pay_line;
  t public.tfai_pay_period;
  v_variant text;
BEGIN
  SELECT * INTO l FROM public.tfai_pay_line x WHERE x.company_id = p_company AND x.id = p_line;
  SELECT * INTO t FROM public.tfai_pay_period x WHERE x.company_id = p_company AND x.id = l.period_id;
  v_variant := (SELECT e.code FROM public.tfai_employee e WHERE e.company_id = p_company AND e.id = l.employee_id) || ' ' || t.start_date || ' to ' || t.end_date;
  UPDATE public.tfai_output o SET folder = replace(k.folder, 'YYYY', o.year_name) FROM public.tfai_output_kinds() k
   WHERE o.company_id = p_company AND o.report = 'PAYSLIP' AND k.report = 'PAYSLIP' AND o.variant = v_variant AND o.state = 'REQUESTED' AND o.tries = 0;
  PERFORM public.tfai_output_order(p_company, coalesce(p_user, l.calculated_by_id), 'PAYSLIP', public.tfai_payroll_fiscal_year(p_company, t.pay_date), v_variant, public.tfai_payslip_spec(l, t),
                                   (public.tfai_fiscal_period_at(p_company, t.pay_date)).id);
END
$fn$;

-- what is to be paid after an approved pay run: the employees on the pay date, the CRA on the due date. It is a notice and starts no payment.
CREATE FUNCTION public.tfai_payment_facts(p_company uuid, p_period uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH t AS (SELECT * FROM public.tfai_pay_period x WHERE x.company_id = p_company AND x.id = p_period),
  l AS (SELECT e.code, l.inputs #>> '{record,name}' AS name, (l.result ->> 'net')::bigint AS net FROM public.tfai_pay_line l JOIN public.tfai_employee e ON e.company_id = l.company_id AND e.id = l.employee_id
         WHERE l.company_id = p_company AND l.period_id = p_period AND l.state = 'FINAL')
  SELECT jsonb_build_object('pay_date', t.pay_date, 'net_total', public.tfai_minor_decimal((SELECT coalesce(sum(l.net), 0)::bigint FROM l), 'CAD'),
    'employees', (SELECT coalesce(jsonb_agg(jsonb_build_object('employee_code', l.code, 'name', l.name, 'net', public.tfai_minor_decimal(l.net, 'CAD'), 'net_minor', l.net) ORDER BY l.code), '[]'::jsonb) FROM l),
    'cra', (SELECT jsonb_build_object('period_from', r.period_from, 'period_to', r.period_to, 'remitter', r.remitter, 'due', r.due, 'amount', public.tfai_minor_decimal(q.run, 'CAD'), 'amount_minor', q.run,
                     'period_amount', public.tfai_minor_decimal(r.total, 'CAD'), 'period_minor', r.total)
              FROM public.tfai_payroll_remit(p_company, extract(year FROM t.pay_date)::int) r,
                   LATERAL (SELECT coalesce(sum(x.credit), 0)::bigint AS run FROM public.tfai_payroll_entry(p_company, t.id) x WHERE x.role = 'cra_account') q
             WHERE t.pay_date BETWEEN r.period_from AND r.period_to)) FROM t
$fn$;

CREATE FUNCTION public.tfai_payment_notice_spec(t public.tfai_pay_period) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH f AS (SELECT public.tfai_payment_facts(t.company_id, t.id) AS f)
  SELECT jsonb_build_object('title', 'Payment notice',
    'lines', jsonb_build_array((SELECT c.legal_name FROM public.tfai_company c WHERE c.id = t.company_id), 'Period ' || t.start_date || ' to ' || t.end_date || ', pay date ' || t.pay_date),
    'notes', '["This notice starts no payment. The company makes the payments to the employees and to the Canada Revenue Agency itself."]'::jsonb,
    'sheets', jsonb_build_array(
      public.tfai_cost_sheet('Net pay', 'Employee:TEXT|Name:TEXT|Net pay:MONEY+|Due:DATE',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(e -> 'employee_code', e -> 'name', e -> 'net_minor', t.pay_date) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(f.f -> 'employees') WITH ORDINALITY q (e, n))),
      public.tfai_cost_sheet('Canada Revenue Agency', 'Pay dates from:DATE|To:DATE|Remitter type:TEXT|Due:DATE|From this pay run:MONEY|Of the remitting period so far:MONEY',
        jsonb_build_array(jsonb_build_array(f.f #> '{cra,period_from}', f.f #> '{cra,period_to}', f.f #> '{cra,remitter}', f.f #> '{cra,due}', f.f #> '{cra,amount_minor}', f.f #> '{cra,period_minor}')))),
    'trace', '[{"figure": "Net pay", "sources": "The approved pay slips of the period", "rule": "Gross pay less the deductions; due on the pay date"},
               {"figure": "Canada Revenue Agency", "sources": "The approved pay slips of the period, employee and employer amounts", "rule": "CPP, CPP2, EI and income tax with the employer contributions; due date of the remitter type, on the next business day. https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/payroll/remitting-source-deductions/how-when-remit-due-dates.html"}]'::jsonb) FROM f
$fn$;

CREATE FUNCTION public.tfai_payroll_approve_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  t public.tfai_pay_period;
  s jsonb;
  l record;
  v_end date;
  v_reason text;
  v_n int := 0;
  v_list jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  t := public.tfai_pay_period_row(p_company, p);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-payroll:' || p_company, 0));
  v_end := public.tfai_year_locked(p_company, t.pay_date);
  IF v_end IS NOT NULL THEN PERFORM public.tfai_refuse('E-YEAR-LOCKED', jsonb_build_object('field', 'period_id', 'period_end', v_end)); END IF;
  s := public.tfai_pay_run_state(p_company, t.id);
  IF s ->> 'state' = 'NOT_READY' THEN
    PERFORM public.tfai_refuse('E-PAYROLL-PERIOD', CASE WHEN s -> 'missing' = '[]'::jsonb THEN '{"rule": "NO_EMPLOYEE"}'::jsonb ELSE jsonb_build_object('rule', 'CALCULATE', 'employees', s -> 'missing') END);
  END IF;
  IF p ->> 'content_sha256' IS DISTINCT FROM s ->> 'content_sha256' THEN RAISE EXCEPTION 'E-VALUE-CHANGED' USING ERRCODE = 'TFA01'; END IF;
  v_reason := public.tfai_note_text(p, 'reason', 400, s -> 'different' = '[]'::jsonb);  -- a pay slip whose figures differed needs a reason
  IF s ->> 'state' = 'READY' THEN
    FOR l IN SELECT x.* FROM public.tfai_pay_line x WHERE x.company_id = p_company AND x.period_id = t.id AND x.state = 'DRAFT' ORDER BY x.employee_id LOOP
      UPDATE public.tfai_pay_line SET returned = jsonb_strip_nulls(jsonb_build_object('by', 'APPROVED', 'result', 'MATCH', 'at', public.tfai_clock(), 'reason', v_reason, 'before', l.returned))
       WHERE company_id = p_company AND id = l.id;
      PERFORM public.tfai_payroll_settle(p_company, l.employee_id, extract(year FROM t.pay_date)::int, p_user);
      v_n := v_n + 1;
    END LOOP;
    -- the year to date of a pay slip needs the earlier ones: they are approved first
    SELECT jsonb_agg(DISTINCT jsonb_build_object('employee', e.code, 'start_date', b.start_date)) INTO v_list
      FROM public.tfai_pay_line x JOIN public.tfai_pay_line y ON y.company_id = x.company_id AND y.employee_id = x.employee_id AND y.state IN ('DRAFT', 'STALE')
      JOIN public.tfai_pay_period b ON b.company_id = y.company_id AND b.id = y.period_id AND b.pay_date < t.pay_date AND extract(year FROM b.pay_date) = extract(year FROM t.pay_date)
      JOIN public.tfai_employee e ON e.company_id = x.company_id AND e.id = x.employee_id
     WHERE x.company_id = p_company AND x.period_id = t.id AND x.state = 'DRAFT';
    IF v_list IS NOT NULL THEN PERFORM public.tfai_refuse('E-PAYROLL-PERIOD', jsonb_build_object('rule', 'EARLIER', 'periods', v_list)); END IF;
    PERFORM public.tfai_audit(p_company, p_user, 'PAY_RUN_APPROVED', 'pay_period:' || t.id, jsonb_strip_nulls(jsonb_build_object('from', t.start_date, 'to', t.end_date, 'pay_slips', v_n, 'reason', v_reason)));
  ELSE  -- approved already: a pay slip that could not be written is ordered again
    FOR l IN SELECT x.id FROM public.tfai_pay_line x JOIN public.tfai_employee e ON e.company_id = x.company_id AND e.id = x.employee_id WHERE x.company_id = p_company AND x.period_id = t.id AND x.state = 'FINAL'
                AND (SELECT o.state FROM public.tfai_output o WHERE o.company_id = p_company AND o.report = 'PAYSLIP' AND o.variant = e.code || ' ' || t.start_date || ' to ' || t.end_date ORDER BY o.version_no DESC LIMIT 1) = 'FAILED' LOOP
      PERFORM public.tfai_payroll_slip(p_company, l.id, p_user);
      v_n := v_n + 1;
    END LOOP;
  END IF;
  PERFORM public.tfai_output_order(p_company, p_user, 'PAYMENT_NOTICE', public.tfai_payroll_fiscal_year(p_company, t.pay_date), lower(replace(t.frequency, '_', ' ')) || ' ' || t.start_date || ' to ' || t.end_date,
                                   public.tfai_payment_notice_spec(t), (public.tfai_fiscal_period_at(p_company, t.pay_date)).id);
  RETURN jsonb_build_object('period_id', t.id, 'pay_date', t.pay_date, 'state', CASE WHEN s ->> 'state' = 'READY' THEN 'APPROVED' ELSE 'UNCHANGED' END, 'pay_slips', v_n, 'notice', public.tfai_payment_facts(p_company, t.id));
END
$fn$;

-- all pay slips of an approved run in one ZIP file: ordered when the last of them is written, and again after a corrected one
CREATE FUNCTION public.tfai_payslip_zips(p_companies uuid[]) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  t public.tfai_pay_period;
  m record;
  v_variant text;
BEGIN
  FOR t IN SELECT x.* FROM public.tfai_pay_period x WHERE x.company_id = ANY (p_companies) AND x.pay_date > public.tfai_payroll_today() - 800
              AND EXISTS (SELECT 1 FROM public.tfai_pay_line l WHERE l.company_id = x.company_id AND l.period_id = x.id AND l.state = 'FINAL')
              AND NOT EXISTS (SELECT 1 FROM public.tfai_pay_line l WHERE l.company_id = x.company_id AND l.period_id = x.id AND l.state IN ('DRAFT', 'STALE'))
              ORDER BY x.company_id, x.pay_date, x.id LOOP
    v_variant := lower(replace(t.frequency, '_', ' ')) || ' ' || t.start_date || ' to ' || t.end_date;
    SELECT count(*) AS n, count(o.id) AS written, min(o.requested_by_id) AS who,
           jsonb_agg(jsonb_build_object('path', f.f ->> 'name', 'file_id', f.f ->> 'file_id', 'sha256', f.f ->> 'sha256', 'size', f.f -> 'size_bytes') ORDER BY e.code) FILTER (WHERE o.id IS NOT NULL) AS members INTO m
      FROM public.tfai_pay_line l JOIN public.tfai_employee e ON e.company_id = l.company_id AND e.id = l.employee_id
      LEFT JOIN LATERAL (SELECT x.* FROM public.tfai_output x WHERE x.company_id = l.company_id AND x.report = 'PAYSLIP' AND x.state = 'WRITTEN' AND x.folder LIKE 'Inbox/%'
                            AND x.variant = e.code || ' ' || t.start_date || ' to ' || t.end_date AND strpos(x.spec::text, 'Reference TFAI-' || l.id || '-v1') > 0 ORDER BY x.version_no DESC LIMIT 1) o ON true
      LEFT JOIN LATERAL (SELECT o.files -> 0 AS f) f ON true
     WHERE l.company_id = t.company_id AND l.period_id = t.id AND l.state = 'FINAL';
    CONTINUE WHEN m.n <> m.written OR EXISTS (SELECT 1 FROM public.tfai_output z WHERE z.company_id = t.company_id AND z.report = 'PAYSLIP_ZIP' AND z.variant = v_variant
                                                 AND z.spec -> 'members' = m.members AND (z.state <> 'FAILED' OR z.requested_at > public.tfai_clock() - interval '1 day'));
    PERFORM public.tfai_output_order(t.company_id, m.who, 'PAYSLIP_ZIP', public.tfai_payroll_fiscal_year(t.company_id, t.pay_date), v_variant,
      jsonb_build_object('title', 'Pay slips', 'lines', jsonb_build_array((SELECT c.legal_name FROM public.tfai_company c WHERE c.id = t.company_id), 'Period ' || t.start_date || ' to ' || t.end_date || ', pay date ' || t.pay_date),
        'notes', '[]'::jsonb, 'sheets', jsonb_build_array(public.tfai_cost_sheet('Manifest', 'File:TEXT|Bytes:INT+|SHA-256:TEXT',
          (SELECT jsonb_agg(jsonb_build_array(x -> 'path', x -> 'size', x -> 'sha256') ORDER BY i) FROM jsonb_array_elements(m.members) WITH ORDINALITY q (x, i)))),
        'members', m.members, 'trace', '[{"figure": "Manifest", "sources": "The pay slips named in it, read byte for byte", "rule": "Each file is compared with its recorded SHA-256 before it goes in"}]'::jsonb),
      (public.tfai_fiscal_period_at(t.company_id, t.pay_date)).id);
  END LOOP;
END
$fn$;

-- the empty form: one sheet with the columns of the timesheet, to be filled in by hand. It has no reference, so it is read by the AI and confirmed by a person.
CREATE FUNCTION public.tfai_timesheet_empty_spec(p_company uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_build_object('layout', 'FORM', 'title', 'Timesheet form',
    'lines', jsonb_build_array((SELECT c.legal_name FROM public.tfai_company c WHERE c.id = p_company), 'Employee: ____________________', 'Period: ____________________', 'Approved by: ____________________'),
    'notes', '["Enter one row for each day, with the date as YYYY-MM-DD and hours with at most two decimals.", "Overtime: hours above 44 in a work week, Sunday to Saturday. Public holiday: hours worked on a public holiday. Unpaid: hours missed and not paid."]'::jsonb,
    'sheets', jsonb_build_array(public.tfai_cost_sheet('Timesheet', 'Date:DATE|Day:TEXT|Regular:DECIMAL|Overtime:DECIMAL|Public holiday:DECIMAL|Vacation:DECIMAL|Unpaid:DECIMAL',
      (SELECT jsonb_agg('[null, null, null, null, null, null, null]'::jsonb) FROM generate_series(1, 31)))),
    'trace', '[{"figure": "Rows", "sources": "Empty form", "rule": "One row for each day"}]'::jsonb)
$fn$;

-- a file of the Inbox that the system made itself (R-174): known by its Drive ID, by its name while it is being written, or by its content when a person puts it there a second time
CREATE FUNCTION public.tfai_system_seen(p_company uuid, p_file text, p_name text, p_folder text, p_sha text) RETURNS boolean
LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_id uuid;
  v_again boolean := false;
BEGIN
  SELECT o.id INTO v_id FROM public.tfai_output o WHERE o.company_id = p_company AND o.folder LIKE 'Inbox/%' AND o.files @> jsonb_build_array(jsonb_build_object('file_id', p_file)) LIMIT 1;
  IF v_id IS NULL AND p_folder ~ '(^|/)Pay-Slips$' THEN
    SELECT o.id INTO v_id FROM public.tfai_output o WHERE o.company_id = p_company AND o.report = 'PAYSLIP' AND o.folder LIKE 'Inbox/%' AND o.state = 'REQUESTED' AND o.tries > 0
       AND public.tfai_clean_filename(o.name || '.pdf') = p_name LIMIT 1;
  END IF;
  IF v_id IS NULL AND p_sha IS NOT NULL THEN
    SELECT o.id INTO v_id FROM public.tfai_output o WHERE o.company_id = p_company AND o.report = 'PAYSLIP' AND o.folder LIKE 'Inbox/%' AND o.files @> jsonb_build_array(jsonb_build_object('sha256', p_sha)) ORDER BY o.version_no DESC LIMIT 1;
    v_again := v_id IS NOT NULL;
  END IF;
  IF v_id IS NULL THEN RETURN false; END IF;
  INSERT INTO public.tfai_system_file AS f (company_id, file_id, output_id, name, folder, again, first_seen, last_seen)
  VALUES (p_company, p_file, v_id, coalesce(p_name, ''), coalesce(p_folder, ''), v_again, public.tfai_clock(), public.tfai_clock())
  ON CONFLICT (company_id, file_id) DO UPDATE SET name = excluded.name, folder = excluded.folder, output_id = excluded.output_id, again = excluded.again, last_seen = excluded.last_seen;
  RETURN true;
END
$fn$;

CREATE FUNCTION public.tfai_system_files(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('file_id', f.file_id, 'name', f.name, 'folder', f.folder, 'again', f.again, 'version', o.version_no, 'replaced', o.state = 'SUPERSEDED') ORDER BY f.folder, f.name, f.file_id), '[]'::jsonb)
    FROM public.tfai_system_file f JOIN public.tfai_output o ON o.company_id = f.company_id AND o.id = f.output_id
   WHERE f.company_id = p_company AND f.last_seen >= coalesce((SELECT max(r.requested_at) FROM public.tfai_intake_request r WHERE r.company_id = p_company AND r.scope = 'INBOX' AND r.state = 'DONE'), '-infinity')
     AND NOT EXISTS (SELECT 1 FROM public.tfai_inbox_file i WHERE i.company_id = p_company AND i.file_id = f.file_id AND i.gone_at IS NULL)
     AND (nullif(p ->> 'year', '') IS NULL OR coalesce(public.tfai_folder_hint(f.folder) ->> 'year', 'none') = p ->> 'year')
     AND (nullif(p ->> 'kind', '') IS NULL OR starts_with(public.tfai_folder_hint(f.folder) ->> 'kind', p ->> 'kind'))
     AND (nullif(p ->> 'folder', '') IS NULL OR f.folder = p ->> 'folder' OR starts_with(f.folder, (p ->> 'folder') || '/'))
$fn$;

-- the hours of the confirmed papers, day by day: a day that is written on a paper counts before a day a paper only covers, then the newest confirmation
CREATE FUNCTION public.tfai_timesheet_days(p_company uuid, p_employee uuid, p_from date, p_to date) RETURNS TABLE (day date, hours jsonb, paper_id uuid, source_id uuid)
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT DISTINCT ON (g.g) g.g::date, coalesce(d.e, jsonb_build_object('date', g.g::date, 'regular', '0', 'overtime', '0', 'holiday', '0', 'vacation', '0', 'unpaid', '0')), x.id, x.source_id
    FROM generate_series(p_from::timestamp, p_to::timestamp, interval '1 day') g (g)
    JOIN public.tfai_timesheet_paper x ON x.company_id = p_company AND x.employee_id = p_employee AND x.state = 'CONFIRMED' AND g.g::date BETWEEN x.from_date AND x.to_date
    LEFT JOIN LATERAL (SELECT q.e FROM jsonb_array_elements(x.days) q (e) WHERE (q.e ->> 'date')::date = g.g::date) d ON true
   ORDER BY g.g, (d.e IS NOT NULL) DESC, x.decided_at DESC, x.id
$fn$;

-- the confirmed days go to the pay periods they belong to (R-082): a period whose days are all known gets its hours; for another one the missing days are named
CREATE FUNCTION public.tfai_timesheet_spread(p_company uuid, p_user bigint, p_employee uuid, p_from date, p_to date) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  t public.tfai_pay_period;
  s record;
  m record;
  v jsonb;
  v_out jsonb := '[]'::jsonb;
BEGIN
  FOR t IN SELECT x.* FROM public.tfai_pay_period x WHERE x.company_id = p_company AND x.start_date <= p_to AND x.end_date >= p_from ORDER BY x.start_date, x.id LOOP
    SELECT h.id, e.code, e.rec INTO s FROM public.tfai_period_employees(t) e JOIN public.tfai_timesheet h ON h.company_id = p_company AND h.period_id = t.id AND h.employee_id = e.id WHERE e.id = p_employee;
    CONTINUE WHEN s.id IS NULL;
    v := jsonb_build_object('period_id', t.id, 'start_date', t.start_date, 'end_date', t.end_date);
    IF EXISTS (SELECT 1 FROM public.tfai_pay_line l WHERE l.company_id = p_company AND l.period_id = t.id AND l.employee_id = p_employee AND l.state = 'FINAL') THEN
      v_out := v_out || (v || '{"state": "FINAL"}'::jsonb);
      CONTINUE;
    END IF;
    IF public.tfai_year_locked(p_company, t.pay_date) IS NOT NULL THEN
      v_out := v_out || (v || '{"state": "LOCKED"}'::jsonb);
      CONTINUE;
    END IF;
    -- the papers first, then the hours accepted before, then the days on which the person was not employed
    SELECT jsonb_agg(q.hours ORDER BY q.day) FILTER (WHERE q.hours IS NOT NULL) AS rows, jsonb_agg(q.day ORDER BY q.day) FILTER (WHERE q.hours IS NULL) AS missing,
           CASE WHEN count(DISTINCT q.source_id) = 1 THEN min(q.source_id::text)::uuid END AS source_id INTO m
      FROM (SELECT g.g::date AS day, d.source_id, coalesce(d.hours, h.hours, CASE WHEN g.g::date < (s.rec ->> 'start_date')::date OR g.g::date > (s.rec ->> 'end_date')::date
                     THEN jsonb_build_object('date', g.g::date, 'regular', '0', 'overtime', '0', 'holiday', '0', 'vacation', '0', 'unpaid', '0') END) AS hours
              FROM generate_series(t.start_date::timestamp, t.end_date::timestamp, interval '1 day') g (g)
              LEFT JOIN public.tfai_timesheet_days(p_company, p_employee, t.start_date, t.end_date) d ON d.day = g.g::date
              LEFT JOIN (SELECT k.day, jsonb_build_object('date', k.day, 'regular', k.regular::text, 'overtime', k.overtime::text, 'holiday', k.holiday::text, 'vacation', k.vacation::text, 'unpaid', k.unpaid::text) AS hours
                           FROM public.tfai_hours(p_company, p_employee, t.start_date, t.end_date) k) h ON h.day = g.g::date) q;
    IF m.missing IS NOT NULL THEN
      v_out := v_out || (v || jsonb_build_object('state', 'DAYS_MISSING', 'missing', m.missing));
    ELSE
      v_out := v_out || (v || (public.tfai_timesheet_take(p_company, s.id, m.source_id, m.rows, s.code, p_user, 'Confirmed timesheets') - 'timesheet_id'));
    END IF;
  END LOOP;
  RETURN v_out;
END
$fn$;

-- what does not fit on a paper that waits: with one of the first four it is confirmed only with a reason
CREATE FUNCTION public.tfai_timesheet_paper_findings(x public.tfai_timesheet_paper) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH d AS (SELECT (e ->> 'date')::date AS day, e FROM jsonb_array_elements(x.days) e),
  k AS (SELECT day, sum((e ->> f)::numeric) AS total, jsonb_object_agg(f, (e ->> f)::numeric) AS h FROM d, unnest('{regular,overtime,holiday,vacation,unpaid}'::text[]) f GROUP BY day),
  o AS (SELECT q.day, sum(q.v) AS total, jsonb_object_agg(q.f, q.v) AS h
          FROM (SELECT z.day, f, (z.hours ->> f)::numeric AS v FROM public.tfai_timesheet_days(x.company_id, x.employee_id, x.from_date, x.to_date) z, unnest('{regular,overtime,holiday,vacation,unpaid}'::text[]) f
                UNION ALL
                SELECT z.day, u.f, u.v FROM public.tfai_hours(x.company_id, x.employee_id, x.from_date, x.to_date) z, LATERAL (VALUES ('regular', z.regular), ('overtime', z.overtime), ('holiday', z.holiday), ('vacation', z.vacation), ('unpaid', z.unpaid)) u (f, v)
                 WHERE NOT EXISTS (SELECT 1 FROM public.tfai_timesheet_days(x.company_id, x.employee_id, z.day, z.day))) q GROUP BY q.day),
  r AS (SELECT public.tfai_employee_at(x.company_id, x.employee_id, x.to_date) AS rec)
  SELECT CASE WHEN x.state <> 'WAITING' THEN '[]'::jsonb ELSE
    CASE WHEN x.printed_total IS NOT NULL AND x.printed_total <> x.days_total THEN jsonb_build_array(jsonb_build_object('code', 'TOTAL_DIFFERS', 'days_total', trim_scale(x.days_total)::text, 'printed_total', trim_scale(x.printed_total)::text)) ELSE '[]'::jsonb END
    || CASE WHEN x.approval = 'NOT_APPROVED' THEN '[{"code": "NOT_APPROVED"}]'::jsonb ELSE '[]'::jsonb END
    || coalesce((SELECT jsonb_agg(jsonb_build_object('code', 'DAY_DIFFERS', 'date', k.day, 'here', trim_scale(k.total)::text, 'there', trim_scale(o.total)::text) ORDER BY k.day) FROM k JOIN o USING (day) WHERE k.h <> o.h), '[]'::jsonb)
    || coalesce((SELECT jsonb_agg(jsonb_build_object('code', 'NOT_EMPLOYED', 'date', k.day) ORDER BY k.day) FROM k, r WHERE k.total > 0 AND (k.day < (r.rec ->> 'start_date')::date OR k.day > (r.rec ->> 'end_date')::date)), '[]'::jsonb)
    || CASE WHEN x.approval = 'NOT_STATED' THEN '[{"code": "APPROVAL_NOT_STATED"}]'::jsonb ELSE '[]'::jsonb END
    || CASE WHEN (SELECT bool_and(o.h IS NOT DISTINCT FROM k.h) FROM k LEFT JOIN o USING (day)) THEN '[{"code": "SAME_HOURS"}]'::jsonb ELSE '[]'::jsonb END END
$fn$;

CREATE FUNCTION public.tfai_timesheet_paper_json(x public.tfai_timesheet_paper) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('paper_id', x.id, 'employee_code', e.code, 'name', public.tfai_employee_at(x.company_id, x.employee_id, x.to_date) ->> 'name', 'source_id', x.source_id,
    'file_name', (SELECT s.original_filename FROM public.tfai_source_record s WHERE s.company_id = x.company_id AND s.id = x.source_id),
    'file_id', (SELECT s.copy_file_id FROM public.tfai_source_record s WHERE s.company_id = x.company_id AND s.id = x.source_id), 'origin', x.origin, 'medium', x.medium, 'from_date', x.from_date, 'to_date', x.to_date,
    'days', x.days, 'days_total', trim_scale(x.days_total)::text, 'printed_total', trim_scale(x.printed_total)::text, 'approval', x.approval, 'approved_by', x.approved_by, 'note', x.note, 'state', x.state, 'same_as_id', x.same_as_id,
    'content_sha256', x.content_sha256, 'created_at', x.created_at, 'decided_at', x.decided_at, 'reason', x.reason, 'findings', public.tfai_timesheet_paper_findings(x)))
    FROM public.tfai_employee e WHERE e.company_id = x.company_id AND e.id = x.employee_id
$fn$;

CREATE FUNCTION public.tfai_timesheet_submit_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  e public.tfai_employee;
  x public.tfai_timesheet_paper;
  n public.tfai_timesheet_paper;
  v_ai boolean := session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP';
  d jsonb;
  k text;
  v_no int := 0;
  v_day date;
  v_row jsonb;
  v_sum numeric;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_payroll_input(p);
  e := public.tfai_employee_row(p_company, p);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-payroll:' || p_company, 0));
  n.company_id := p_company; n.employee_id := e.id; n.days := '[]'::jsonb; n.days_total := 0; n.state := 'WAITING';
  n.origin := CASE WHEN v_ai THEN 'AI' ELSE 'USER' END;
  IF p ? 'source_id' THEN n.source_id := public.tfai_payroll_source(p_company, p);
  ELSIF v_ai THEN PERFORM public.tfai_refuse('E-INPUT-MISSING', '{"field": "source_id"}'); END IF;
  n.approval := public.tfai_pay_choice(p, 'approval', '{APPROVED,NOT_APPROVED,NOT_STATED}');
  n.approved_by := public.tfai_note_text(p, 'approved_by', 120, true);
  n.medium := public.tfai_note_text(p, 'medium', 60, true);
  n.note := public.tfai_note_text(p, 'note', 400, true);
  IF jsonb_typeof(p -> 'days') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'days') NOT BETWEEN 1 AND 400 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "days"}'); END IF;
  FOR d IN SELECT q FROM jsonb_array_elements(p -> 'days') q ORDER BY q ->> 'date' LOOP
    v_no := v_no + 1;
    v_day := public.tfai_iso_date(d ->> 'date');
    IF v_day IS NULL OR extract(year FROM v_day) NOT BETWEEN 2000 AND 2200 THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'days', 'row', v_no, 'rule', 'DATE')); END IF;
    IF v_day = n.to_date THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'days', 'row', v_no, 'rule', 'DOUBLE_DAY')); END IF;
    n.from_date := coalesce(n.from_date, v_day); n.to_date := v_day;
    v_row := jsonb_build_object('date', v_day);
    v_sum := 0;
    FOREACH k IN ARRAY '{regular,overtime,holiday,vacation,unpaid}'::text[] LOOP
      IF coalesce(d ->> k, '') !~ '^([0-9]{1,2}(\.[0-9]{1,2})?)?$' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'days', 'row', v_no, 'rule', 'HOURS')); END IF;
      v_row := v_row || jsonb_build_object(k, trim_scale(coalesce(nullif(d ->> k, ''), '0')::numeric)::text);
      v_sum := v_sum + (v_row ->> k)::numeric;
    END LOOP;
    IF v_sum > 24 THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'days', 'row', v_no, 'rule', 'MORE_THAN_24')); END IF;
    n.days_total := n.days_total + v_sum - (v_row ->> 'unpaid')::numeric;
    n.days := n.days || v_row;
  END LOOP;
  n.from_date := coalesce(public.tfai_pay_date(p, 'from_date', true), n.from_date);
  n.to_date := coalesce(public.tfai_pay_date(p, 'to_date', true), n.to_date);
  IF n.from_date > (n.days -> 0 ->> 'date')::date OR n.to_date < v_day OR n.to_date - n.from_date > 400 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "from_date", "rule": "RANGE"}'); END IF;
  IF coalesce(p ->> 'printed_total', '') <> '' THEN
    IF (p ->> 'printed_total') !~ '^[0-9]{1,4}(\.[0-9]{1,2})?$' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "printed_total"}'); END IF;
    n.printed_total := (p ->> 'printed_total')::numeric;
  END IF;
  -- the form of the system was read without an AI: its hours are there already
  IF EXISTS (SELECT 1 FROM public.tfai_timesheet_reading g WHERE g.company_id = p_company AND g.source_id = n.source_id AND g.basis = 'FILE' AND g.state = 'ACCEPTED') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "source_id", "rule": "READ_ALREADY"}'); END IF;
  n.content_sha256 := encode(sha256(convert_to(jsonb_build_array(e.id, n.from_date, n.to_date, n.days, trim_scale(n.printed_total), n.approval, n.approved_by, n.note)::text, 'UTF8')), 'hex');
  SELECT * INTO x FROM public.tfai_timesheet_paper q WHERE q.company_id = p_company AND q.employee_id = e.id AND q.source_id IS NOT DISTINCT FROM n.source_id AND q.content_sha256 = n.content_sha256
     AND q.state IN ('WAITING', 'CONFIRMED', 'DUPLICATE') ORDER BY q.created_at DESC LIMIT 1;
  IF x.id IS NOT NULL THEN RETURN jsonb_build_object('state', 'UNCHANGED', 'paper', public.tfai_timesheet_paper_json(x)); END IF;
  -- the same hours on a second paper count once (R-082)
  SELECT q.id INTO n.same_as_id FROM public.tfai_timesheet_paper q WHERE q.company_id = p_company AND q.employee_id = e.id AND q.source_id IS DISTINCT FROM n.source_id AND q.from_date = n.from_date AND q.to_date = n.to_date
     AND q.days = n.days AND (q.state = 'CONFIRMED' OR (q.state = 'WAITING' AND (q.approval = n.approval OR q.approval = 'APPROVED'))) ORDER BY q.state, q.created_at LIMIT 1;
  IF n.same_as_id IS NOT NULL THEN n.state := 'DUPLICATE';
  ELSIF n.source_id IS NOT NULL THEN  -- the same paper read again
    UPDATE public.tfai_timesheet_paper SET state = 'REPLACED' WHERE company_id = p_company AND employee_id = e.id AND source_id = n.source_id AND state = 'WAITING' AND from_date <= n.to_date AND to_date >= n.from_date;
  END IF;
  INSERT INTO public.tfai_timesheet_paper (company_id, employee_id, source_id, origin, medium, from_date, to_date, days, days_total, printed_total, approval, approved_by, note, state, same_as_id, content_sha256, created_by_id, created_at)
  VALUES (p_company, e.id, n.source_id, n.origin, n.medium, n.from_date, n.to_date, n.days, n.days_total, n.printed_total, n.approval, n.approved_by, n.note, n.state, n.same_as_id, n.content_sha256, p_user, public.tfai_clock()) RETURNING * INTO x;
  PERFORM public.tfai_audit(p_company, p_user, 'TIMESHEET_SUBMITTED', 'timesheet_paper:' || x.id, jsonb_build_object('code', e.code, 'from', x.from_date, 'to', x.to_date, 'state', x.state));
  RETURN jsonb_build_object('state', x.state, 'paper', public.tfai_timesheet_paper_json(x));
END
$fn$;

CREATE FUNCTION public.tfai_timesheet_decide_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  x public.tfai_timesheet_paper;
  v_do text;
  v_reason text;
  v_periods jsonb := '[]'::jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  v_do := public.tfai_pay_choice(p, 'decision', '{CONFIRM,REFUSE}');
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-payroll:' || p_company, 0));
  SELECT * INTO x FROM public.tfai_timesheet_paper q WHERE q.company_id = p_company AND q.id = public.tfai_uuid(p ->> 'paper_id');
  IF x.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "paper_id"}'); END IF;
  IF p ->> 'content_sha256' IS DISTINCT FROM x.content_sha256 THEN RAISE EXCEPTION 'E-VALUE-CHANGED' USING ERRCODE = 'TFA01'; END IF;
  IF x.state = (CASE v_do WHEN 'CONFIRM' THEN 'CONFIRMED' ELSE 'REFUSED' END) THEN RETURN jsonb_build_object('state', 'UNCHANGED', 'paper', public.tfai_timesheet_paper_json(x), 'periods', v_periods); END IF;
  IF x.state <> 'WAITING' THEN PERFORM public.tfai_refuse('E-STATE-TRANSITION', jsonb_build_object('field', 'paper_id', 'rule', x.state)); END IF;
  v_reason := public.tfai_note_text(p, 'reason', 400, v_do = 'CONFIRM' AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(public.tfai_timesheet_paper_findings(x)) f
                WHERE f ->> 'code' IN ('TOTAL_DIFFERS', 'NOT_APPROVED', 'DAY_DIFFERS', 'NOT_EMPLOYED')));
  UPDATE public.tfai_timesheet_paper SET state = CASE v_do WHEN 'CONFIRM' THEN 'CONFIRMED' ELSE 'REFUSED' END, decided_by_id = p_user, decided_at = public.tfai_clock(), reason = v_reason
   WHERE company_id = p_company AND id = x.id RETURNING * INTO x;
  PERFORM public.tfai_audit(p_company, p_user, 'TIMESHEET_PAPER_' || x.state, 'timesheet_paper:' || x.id, jsonb_strip_nulls(jsonb_build_object('from', x.from_date, 'to', x.to_date, 'reason', v_reason)));
  IF v_do = 'CONFIRM' THEN v_periods := public.tfai_timesheet_spread(p_company, p_user, x.employee_id, x.from_date, x.to_date); END IF;
  RETURN jsonb_build_object('state', x.state, 'paper', public.tfai_timesheet_paper_json(x), 'periods', v_periods);
END
$fn$;

-- R-083: the hours an approved run used against the timesheets, day by day. It names differences and changes nothing.
CREATE FUNCTION public.tfai_payroll_check(p_company uuid, p_from date, p_to date, p_one uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(DISTINCT jsonb_build_object('period_id', t.id, 'start_date', t.start_date, 'end_date', t.end_date, 'pay_date', t.pay_date, 'employee_code', e.code, 'name', l.inputs #>> '{record,name}',
      'date', z.day, 'kind', k.f, 'run', trim_scale(k.v)::text, 'sheet', trim_scale((z.hours ->> k.f)::numeric)::text, 'source_id', z.source_id)), '[]'::jsonb)
    FROM public.tfai_pay_period t JOIN public.tfai_pay_line l ON l.company_id = t.company_id AND l.period_id = t.id AND l.state = 'FINAL' JOIN public.tfai_employee e ON e.company_id = l.company_id AND e.id = l.employee_id
    CROSS JOIN LATERAL (
      SELECT d.day, d.hours, d.source_id FROM public.tfai_timesheet_days(p_company, l.employee_id, t.start_date, t.end_date) d
      UNION ALL
      SELECT (r.r ->> 'date')::date, r.r, g.source_id FROM public.tfai_timesheet s CROSS JOIN LATERAL (SELECT q.* FROM public.tfai_timesheet_reading q WHERE q.company_id = p_company AND q.timesheet_id = s.id ORDER BY q.id DESC LIMIT 1) g
        CROSS JOIN LATERAL jsonb_array_elements(g.rows) r (r) WHERE s.company_id = p_company AND s.period_id = t.id AND s.employee_id = l.employee_id AND g.state = 'REFUSED' AND g.findings @> '[{"code": "DUPLICATE"}]') z
    JOIN public.tfai_hours(p_company, l.employee_id, t.start_date, t.end_date) h ON h.day = z.day
    CROSS JOIN LATERAL (VALUES ('regular', h.regular), ('overtime', h.overtime), ('holiday', h.holiday), ('vacation', h.vacation), ('unpaid', h.unpaid)) k (f, v)
   WHERE t.company_id = p_company AND CASE WHEN p_one IS NOT NULL THEN t.id = p_one ELSE t.pay_date BETWEEN p_from AND p_to END AND k.v <> (z.hours ->> k.f)::numeric
$fn$;

-- R-134: employees whose first pay period here in a calendar year leaves room for an earlier pay date of that year, without opening figures and without the answer that nothing was paid
CREATE FUNCTION public.tfai_wage_outside_gaps(p_company uuid, p_year int) RETURNS TABLE (code text, first_pay date, answer text)
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT e.code, q.pay_date, a.answer
    FROM public.tfai_employee e
    CROSS JOIN LATERAL (SELECT t.* FROM public.tfai_timesheet s JOIN public.tfai_pay_period t ON t.company_id = s.company_id AND t.id = s.period_id WHERE s.company_id = p_company AND s.employee_id = e.id
                           AND extract(year FROM t.pay_date) = p_year ORDER BY t.pay_date LIMIT 1) q
    LEFT JOIN LATERAL (SELECT w.answer FROM public.tfai_wage_outside w WHERE w.company_id = p_company AND w.year = p_year ORDER BY w.version_no DESC LIMIT 1) a ON true
   WHERE e.company_id = p_company AND a.answer IS DISTINCT FROM 'NONE'
     AND q.pay_date - (q.end_date - q.start_date + 1) + 3 >= make_date(p_year, 1, 1)  -- three days, because a pay date before a holiday moves
     AND (public.tfai_employee_at(p_company, e.id, q.end_date) ->> 'start_date')::date < q.start_date
     AND NOT EXISTS (SELECT 1 FROM public.tfai_pay_opening o WHERE o.company_id = p_company AND o.employee_id = e.id AND o.year = p_year)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_timesheet s JOIN public.tfai_pay_period t ON t.company_id = s.company_id AND t.id = s.period_id WHERE s.company_id = p_company AND s.employee_id = e.id AND t.end_date = q.start_date - 1)
$fn$;

CREATE FUNCTION public.tfai_wage_outside_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  w public.tfai_wage_outside;
  v_year int;
  v_answer text;
  v_note text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  IF NOT public.tfai_intake_int(p -> 'year', 2000, 2200) THEN PERFORM public.tfai_refuse('E-OUTPUT-YEAR', '{"field": "year"}'); END IF;
  v_year := (p ->> 'year')::int;
  v_answer := public.tfai_pay_choice(p, 'answer', '{NONE,SOME}');
  v_note := public.tfai_note_text(p, 'note', 400, true);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-payroll:' || p_company, 0));
  SELECT * INTO w FROM public.tfai_wage_outside x WHERE x.company_id = p_company AND x.year = v_year ORDER BY x.version_no DESC LIMIT 1;
  IF w.answer = v_answer AND w.note IS NOT DISTINCT FROM v_note THEN RETURN jsonb_build_object('state', 'UNCHANGED', 'year', v_year, 'answer', v_answer); END IF;
  INSERT INTO public.tfai_wage_outside (company_id, year, version_no, answer, note, set_by_id, set_at) VALUES (p_company, v_year, coalesce(w.version_no, 0) + 1, v_answer, v_note, p_user, public.tfai_clock());
  PERFORM public.tfai_audit(p_company, p_user, 'WAGE_OUTSIDE_SET', 'pay_year:' || v_year, jsonb_strip_nulls(jsonb_build_object('answer', v_answer, 'note', v_note)));
  RETURN jsonb_build_object('state', 'SET', 'year', v_year, 'answer', v_answer);
END
$fn$;

-- the additions of the payroll page: the approval of each run, its files, and what the timesheets ask for
CREATE FUNCTION public.tfai_pay_run_files(p_company uuid, p_period uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('report', o.report, 'employee_code', CASE WHEN o.report IN ('PAYSLIP', 'TIMESHEET') THEN split_part(o.variant, ' ', 1) END, 'version', o.version_no, 'name', o.name, 'state', o.state,
      'code', o.code, 'replaced', o.state = 'SUPERSEDED', 'folder', o.folder, 'files', (SELECT jsonb_agg(jsonb_build_object('format', f ->> 'format', 'file_id', f ->> 'file_id', 'name', f ->> 'name')) FROM jsonb_array_elements(o.files) f)))
      ORDER BY o.report, o.variant, o.version_no DESC), '[]'::jsonb)
    FROM public.tfai_output o, public.tfai_pay_period t WHERE t.company_id = p_company AND t.id = p_period AND o.company_id = p_company
     AND ((o.report IN ('PAYSLIP', 'TIMESHEET') AND EXISTS (SELECT 1 FROM public.tfai_timesheet s JOIN public.tfai_employee e ON e.company_id = s.company_id AND e.id = s.employee_id WHERE s.company_id = p_company AND s.period_id = t.id AND o.variant = e.code || ' ' || t.start_date || ' to ' || t.end_date))
       OR (o.report IN ('PAYSLIP_ZIP', 'PAYMENT_NOTICE', 'PAY_PERIOD_SUMMARY') AND o.variant = lower(replace(t.frequency, '_', ' ')) || ' ' || t.start_date || ' to ' || t.end_date AND o.state <> 'SUPERSEDED')
       OR (o.report = 'TIMESHEET_EMPTY' AND o.state <> 'SUPERSEDED'))
$fn$;

CREATE FUNCTION public.tfai_pay_runs(p_company uuid, p_periods jsonb, p_one uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(x || jsonb_build_object('approval', public.tfai_pay_run_state(p_company, (x ->> 'period_id')::uuid))
      || CASE WHEN p_one IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('files', public.tfai_pay_run_files(p_company, p_one),
           'notice', CASE WHEN public.tfai_pay_run_state(p_company, p_one) ->> 'state' = 'APPROVED' THEN public.tfai_payment_facts(p_company, p_one) END) END ORDER BY n), '[]'::jsonb)
    FROM jsonb_array_elements(p_periods) WITH ORDINALITY q (x, n)
$fn$;

CREATE FUNCTION public.tfai_payroll_more(p_company uuid, p_one uuid, p_from date, p_to date, p_today date, p_open jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_diff jsonb := public.tfai_payroll_check(p_company, p_from, p_to, p_one);
  a date := coalesce((SELECT t.start_date FROM public.tfai_pay_period t WHERE t.company_id = p_company AND t.id = p_one), p_from);
  b date := coalesce((SELECT t.end_date FROM public.tfai_pay_period t WHERE t.company_id = p_company AND t.id = p_one), p_to);
BEGIN
  RETURN jsonb_build_object(
    'open', p_open
      || coalesce((SELECT jsonb_agg(jsonb_build_object('code', CASE q.answer WHEN 'SOME' THEN 'OUTSIDE_WAGES_AMOUNT' ELSE 'OUTSIDE_WAGES' END, 'pay_year', q.y, 'employees', q.codes) ORDER BY q.y)
           FROM (SELECT y.y, g.answer, jsonb_agg(g.code ORDER BY g.code) AS codes FROM generate_series(extract(year FROM p_today)::int - 1, extract(year FROM p_today)::int + 1) y (y), public.tfai_wage_outside_gaps(p_company, y.y) g GROUP BY y.y, g.answer) q), '[]'::jsonb)
      || coalesce((SELECT jsonb_agg(jsonb_build_object('code', 'TIMESHEET_PAPER', 'employees', q.codes, 'papers', q.n)) FROM (SELECT jsonb_agg(DISTINCT e.code) AS codes, count(*) AS n FROM public.tfai_timesheet_paper x
           JOIN public.tfai_employee e ON e.company_id = x.company_id AND e.id = x.employee_id WHERE x.company_id = p_company AND x.state = 'WAITING') q WHERE q.n > 0), '[]'::jsonb)
      || CASE WHEN v_diff = '[]'::jsonb THEN '[]'::jsonb ELSE jsonb_build_array(jsonb_build_object('code', 'HOURS_DIFFER', 'employees', (SELECT jsonb_agg(DISTINCT d -> 'employee_code') FROM jsonb_array_elements(v_diff) d))) END,
    'papers', (SELECT coalesce(jsonb_agg(public.tfai_timesheet_paper_json(x) ORDER BY x.state <> 'WAITING', x.from_date DESC, x.created_at DESC), '[]'::jsonb)
                 FROM (SELECT z.* FROM public.tfai_timesheet_paper z WHERE z.company_id = p_company AND z.state <> 'REPLACED' AND (z.state = 'WAITING' OR (z.from_date <= b AND z.to_date >= a)) ORDER BY z.state <> 'WAITING', z.from_date DESC, z.created_at DESC LIMIT 200) x),
    'differences', v_diff,
    -- papers of the timesheet folder that nobody has read yet: work for the AI assistant
    'unread', (SELECT coalesce(jsonb_agg(jsonb_build_object('source_id', x.id, 'name', x.original_filename, 'file_id', x.copy_file_id) ORDER BY x.uploaded_at, x.id), '[]'::jsonb)
         FROM (SELECT r.id, r.original_filename, r.copy_file_id, r.uploaded_at FROM public.tfai_source_record r WHERE r.company_id = p_company AND r.integrity_state = 'VERIFIED' AND r.uploaded_at > public.tfai_clock() - interval '400 days'
                  AND public.tfai_source_folder_kind(p_company, r.id) = 'TIMESHEET_PAYROLL'
                  AND NOT EXISTS (SELECT 1 FROM public.tfai_timesheet_paper g WHERE g.company_id = p_company AND g.source_id = r.id)
                  AND NOT EXISTS (SELECT 1 FROM public.tfai_timesheet_reading g WHERE g.company_id = p_company AND g.source_id = r.id)
                  AND NOT EXISTS (SELECT 1 FROM public.tfai_pay_line l WHERE l.company_id = p_company AND l.returned ->> 'source_id' = r.id::text)
                  AND NOT EXISTS (SELECT 1 FROM public.tfai_output o WHERE o.company_id = p_company AND o.files @> jsonb_build_array(jsonb_build_object('sha256', r.blob_sha256)))
                ORDER BY r.uploaded_at, r.id LIMIT 40) x));
END
$fn$;

-- office and vehicle costs that are entered by themselves (R-084, R-085)
CREATE FUNCTION public.tfai_cost_item_now(p_company uuid) RETURNS SETOF public.tfai_cost_item
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT DISTINCT ON (i.item_id) i.* FROM public.tfai_cost_item i WHERE i.company_id = p_company ORDER BY i.item_id, i.version_no DESC
$fn$;

-- the document of a cost is an accepted invoice: it counts there and not a second time here
CREATE FUNCTION public.tfai_cost_in_invoices(p_company uuid, p_source uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT p_source IS NOT NULL AND public.tfai_invoice_state(p_company, p_source) = 'ACCEPTED' AND (public.tfai_invoice_reading(p_company, p_source)).id IS NOT NULL
$fn$;

-- another cost of the same amount within three days: a document of the last check, or an accepted item; an accepted item of the same document whatever its amount and day
CREATE FUNCTION public.tfai_cost_double(i public.tfai_cost_item) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_agg(q.x) FROM (
    SELECT jsonb_build_object('party', o.party, 'issue', o.issued_on, 'item_id', o.item_id) AS x FROM public.tfai_cost_item_now(i.company_id) o
     WHERE o.item_id <> i.item_id AND o.state = 'ACCEPTED' AND (o.source_id = i.source_id OR (o.total_minor = i.total_minor AND abs(o.issued_on - i.issued_on) <= 3))
    UNION
    SELECT jsonb_build_object('party', d -> 'party', 'issue', d -> 'issue', 'source_id', d -> 'source_id') FROM public.tfai_fiscal_period f, LATERAL public.tfai_invoice_latest(i.company_id, 'EXPENSE', f.id) r, LATERAL jsonb_array_elements(r.result -> 'documents') d
     WHERE f.company_id = i.company_id AND f.status <> 'WITHDRAWN' AND i.issued_on BETWEEN f.start_date - 3 AND f.end_date + 3 AND d ->> 'kind' <> 'COST_ITEM' AND d ->> 'cur' = 'CAD' AND NOT (d ->> 'dup')::boolean
       AND (d ->> 'total')::bigint = i.total_minor AND abs((d ->> 'issue')::date - i.issued_on) <= 3) q
$fn$;

CREATE FUNCTION public.tfai_cost_item_json(i public.tfai_cost_item) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('item_id', i.item_id, 'version_no', i.version_no, 'state', i.state, 'use', i.use, 'from_date', i.from_date, 'to_date', i.to_date, 'date', i.issued_on, 'total', i.total_minor, 'tax', i.tax_minor,
    'payer', i.payer, 'paid_by', i.paid_by, 'party', i.party, 'source_id', i.source_id, 'note', i.note, 'origin', i.origin, 'reason', i.reason, 'set_at', i.set_at, 'share', c.share, 'findings', c.findings,
    'double', CASE WHEN i.state = 'ENTERED' THEN public.tfai_cost_double(i) END)) FROM public.tfai_cost_check(i.company_id, i.party, i.use, NULL, i.issued_on, i.from_date, i.to_date) c
$fn$;

CREATE FUNCTION public.tfai_cost_items(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(public.tfai_cost_item_json(i) ORDER BY i.state <> 'ENTERED', i.issued_on, i.item_id), '[]'::jsonb) FROM public.tfai_cost_item_now(p_company) i WHERE i.issued_on BETWEEN per.start_date AND per.end_date
$fn$;

-- for each kind of cost: what is entered and waits, and what a person reviewed. Only the reviewed costs reach the papers.
CREATE FUNCTION public.tfai_cost_totals(p_company uuid, per public.tfai_fiscal_period, p_result jsonb) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH x AS (
    SELECT i.use, i.state = 'ACCEPTED' AS ok, i.total_minor AS v FROM public.tfai_cost_item_now(p_company) i WHERE i.state <> 'REJECTED' AND i.issued_on BETWEEN per.start_date AND per.end_date AND NOT public.tfai_cost_in_invoices(p_company, i.source_id)
    UNION ALL SELECT d ->> 'use', true, (d ->> 'total')::bigint FROM jsonb_array_elements(p_result -> 'documents') d
               WHERE d ->> 'use' IS NOT NULL AND d ->> 'kind' <> 'COST_ITEM' AND d ->> 'cur' = 'CAD' AND NOT (d ->> 'dup')::boolean AND (d ->> 'issue')::date BETWEEN per.start_date AND per.end_date
    UNION ALL SELECT public.tfai_cost_use(w.party), false, round(w.total::numeric * 100)::bigint FROM public.tfai_invoice_review_rows(p_company, 'EXPENSE', per) w
               WHERE w.state = 'WAITING' AND w.currency = 'CAD' AND w.total ~ '^[0-9]{1,12}(\.[0-9]{1,4})?$' AND public.tfai_cost_use(w.party) IS NOT NULL)
  SELECT coalesce(jsonb_agg(jsonb_build_object('use', q.use, 'entered', q.a, 'entered_total', q.av, 'reviewed', q.b, 'reviewed_total', q.bv) ORDER BY q.use), '[]'::jsonb)
    FROM (SELECT x.use, count(*) FILTER (WHERE NOT x.ok) AS a, coalesce(sum(x.v) FILTER (WHERE NOT x.ok), 0)::bigint AS av, count(*) FILTER (WHERE x.ok) AS b, coalesce(sum(x.v) FILTER (WHERE x.ok), 0)::bigint AS bv FROM x GROUP BY x.use) q
$fn$;

-- the documents of the folder of the expense invoices that are neither an invoice nor a cost yet: a person enters them on the page Office and vehicle
CREATE FUNCTION public.tfai_cost_sources(p_company uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object('source_id', x.id, 'name', x.original_filename) ORDER BY x.original_filename, x.id), '[]'::jsonb)
    FROM (SELECT r.id, r.original_filename FROM public.tfai_source_record r WHERE r.company_id = p_company AND r.integrity_state = 'VERIFIED' AND r.uploaded_at > public.tfai_clock() - interval '800 days'
             AND public.tfai_source_folder_kind(p_company, r.id) = 'INVOICE_EXPENSE'
             AND NOT EXISTS (SELECT 1 FROM public.tfai_extraction_record k WHERE k.company_id = p_company AND k.source_id = r.id AND k.state = 'ACTIVE' AND k.kind IN ('INVOICE', 'BILL', 'RECEIPT'))
             AND NOT EXISTS (SELECT 1 FROM public.tfai_mileage_report m WHERE m.company_id = p_company AND m.source_id = r.id)
             AND NOT EXISTS (SELECT 1 FROM public.tfai_cost_item_now(p_company) i WHERE i.source_id = r.id AND i.state <> 'REJECTED')
           ORDER BY r.uploaded_at DESC, r.id LIMIT 60) x
$fn$;

-- the accepted items as documents of the expense check, beside the rent and the vehicle allowance
CREATE FUNCTION public.tfai_cost_item_documents(p_company uuid, p_docs jsonb, p_from date, p_to date) RETURNS SETOF jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  i public.tfai_cost_item;
  c record;
  g record;
  v_ans jsonb;
  v_cost text;
  v_share numeric;
  v_reg boolean;
BEGIN
  g := public.tfai_gst_registration(p_company);
  FOR i IN SELECT * FROM public.tfai_cost_item_now(p_company) x WHERE x.state = 'ACCEPTED' AND x.issued_on BETWEEN p_from AND p_to AND x.issued_on <= public.tfai_today()
              AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(p_docs) o WHERE o ->> 'source_id' = x.source_id::text) AND NOT public.tfai_cost_in_invoices(p_company, x.source_id) ORDER BY x.issued_on, x.item_id LOOP
    SELECT * INTO c FROM public.tfai_cost_check(p_company, i.party, i.use, NULL, i.issued_on, i.from_date, i.to_date);
    SELECT coalesce(jsonb_object_agg(a.question || ':' || a.target, jsonb_build_object('answer', a.answer, 'value', a.value)), '{}'::jsonb) INTO v_ans FROM public.tfai_invoice_answers(p_company, 'EXPENSE') a WHERE a.subject = 'DOC:' || i.item_id;
    v_reg := coalesce(g.registered AND (g.since IS NULL OR i.issued_on >= g.since), true);
    v_cost := v_ans #>> '{COST:,answer}';
    v_share := CASE WHEN v_cost IS NULL THEN coalesce(c.share, 100) WHEN v_cost = 'COMPANY' THEN 100 WHEN v_cost = 'PERSONAL' THEN 0 ELSE (v_ans #>> '{COST:,value,percent}')::numeric END;
    RETURN NEXT jsonb_build_object('id', i.item_id, 'record_id', NULL, 'source_id', i.source_id, 'kind', 'COST_ITEM', 'party', i.party, 'pkey', public.tfai_supplier_key(i.party), 'number', 'COST-' || upper(left(i.item_id::text, 8)), 'nkey', NULL,
      'issue', i.issued_on, 'due', NULL, 'cur', 'CAD', 'sub', i.total_minor - i.tax_minor, 'tax', i.tax_minor, 'other_tax', 0, 'tip', 0, 'total', i.total_minor, 'fx', 1, 'rate', NULL,
      'cost', CASE v_share WHEN 100 THEN 'COMPANY' WHEN 0 THEN 'PERSONAL' ELSE 'MIXED' END, 'share', v_share, 'cost_kind', 'EXPENSE', 'itc_share', CASE WHEN i.tax_minor > 0 THEN v_share / 100 ELSE 0 END, 'registered', v_reg, 'tax_computed', false,
      'owner_paid', i.payer = 'OWNER', 'owner_pays', false, 'paid_mark', false, 'no_entry', false, 'dup', false, 'status', nullif(v_ans #>> '{STATUS:,answer}', 'NORMAL'), 'registry', NULL, 'token', v_ans #>> '{INSTRUCTION:,value,token}',
      'findings', c.findings, 'use', i.use, 'service_from', i.from_date, 'service_to', i.to_date, 'share_basis', CASE WHEN v_cost IS NULL AND c.share IS NOT NULL THEN 'OFFICE' END);
  END LOOP;
END
$fn$;

CREATE FUNCTION public.tfai_cost_recheck(p_company uuid, p_user bigint, p_days date[]) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  k record;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  FOR k IN SELECT f.id FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND EXISTS (SELECT 1 FROM unnest(p_days) d WHERE d BETWEEN f.start_date - 185 AND f.end_date + 270)
              AND (public.tfai_invoice_latest(p_company, 'EXPENSE', f.id)).id IS NOT NULL ORDER BY f.start_date LOOP
    PERFORM public.tfai_invoice_store(p_company, p_user, 'EXPENSE', z) FROM public.tfai_fiscal_period z WHERE z.company_id = p_company AND z.id = k.id;
  END LOOP;
END
$fn$;

CREATE FUNCTION public.tfai_cost_item_open(p_company uuid, p_field text, p_days date[]) RETURNS jsonb  -- refuses for a locked year; answers with the filed years
LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  d date;
  v_end date;
BEGIN
  FOREACH d IN ARRAY p_days LOOP
    v_end := public.tfai_year_locked(p_company, d);
    IF v_end IS NOT NULL THEN PERFORM public.tfai_refuse('E-YEAR-LOCKED', jsonb_build_object('field', p_field, 'period_end', v_end)); END IF;
  END LOOP;
  RETURN public.tfai_filed_of(p_company, p_days);
END
$fn$;

CREATE FUNCTION public.tfai_cost_item_enter_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  o public.tfai_cost_item;
  n public.tfai_cost_item;
  v_ai boolean := session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP';
  v_filed jsonb;
  v_days date[];
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  IF p ? 'item_id' THEN
    SELECT * INTO o FROM public.tfai_cost_item_now(p_company) x WHERE x.item_id = public.tfai_uuid(p ->> 'item_id');
    IF o.item_id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "item_id"}'); END IF;
    IF v_ai AND o.state = 'ACCEPTED' THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;  -- an AI never takes back what a person accepted
  END IF;
  n.use := public.tfai_pay_choice(p, 'use', '{ELECTRICITY,GAS,WATER,INTERNET,HOME_INSURANCE,OTHER_UTILITY,TOLL,PARKING,VEHICLE_COST}');
  n.from_date := public.tfai_pay_date(p, 'from_date');
  n.to_date := public.tfai_pay_date(p, 'to_date');
  IF n.from_date > n.to_date OR n.to_date - n.from_date > 800 THEN PERFORM public.tfai_refuse('E-INPUT-DATE', '{"field": "to_date"}'); END IF;
  n.issued_on := coalesce(public.tfai_pay_date(p, 'date', true), n.to_date);
  n.total_minor := public.tfai_pay_money(p, 'total');
  n.tax_minor := public.tfai_pay_money(p, 'tax');
  IF n.total_minor = 0 THEN PERFORM public.tfai_refuse('E-INPUT-AMOUNT', '{"field": "total"}'); END IF;
  IF n.tax_minor >= n.total_minor THEN PERFORM public.tfai_refuse('E-INPUT-AMOUNT', '{"field": "tax"}'); END IF;
  n.payer := public.tfai_pay_choice(p, 'payer', '{COMPANY,OWNER}');
  n.paid_by := public.tfai_note_text(p, 'paid_by', 120, n.payer = 'COMPANY');
  IF n.payer = 'COMPANY' THEN n.paid_by := NULL; END IF;
  n.party := public.tfai_note_text(p, 'party', 160);
  n.note := public.tfai_note_text(p, 'note', 400, true);
  IF p ? 'source_id' THEN
    SELECT r.id INTO n.source_id FROM public.tfai_source_record r WHERE r.company_id = p_company AND r.id = public.tfai_uuid(p ->> 'source_id') AND r.integrity_state = 'VERIFIED';
    IF n.source_id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "source_id"}'); END IF;
    IF EXISTS (SELECT 1 FROM public.tfai_extraction_record x WHERE x.company_id = p_company AND x.source_id = n.source_id AND x.state = 'ACTIVE' AND x.kind IN ('INVOICE', 'BILL', 'RECEIPT')) THEN
      PERFORM public.tfai_refuse('E-INPUT', '{"field": "source_id", "rule": "IN_INVOICES"}');  -- it is reviewed with the invoices, and counts once
    END IF;
  ELSIF v_ai THEN PERFORM public.tfai_refuse('E-INPUT-MISSING', '{"field": "source_id"}'); END IF;
  IF o.item_id IS NOT NULL AND (o.use, o.from_date, o.to_date, o.issued_on, o.total_minor, o.tax_minor, o.payer, o.party) = (n.use, n.from_date, n.to_date, n.issued_on, n.total_minor, n.tax_minor, n.payer, n.party)
     AND o.paid_by IS NOT DISTINCT FROM n.paid_by AND o.source_id IS NOT DISTINCT FROM n.source_id AND o.note IS NOT DISTINCT FROM n.note THEN
    RETURN jsonb_build_object('state', 'UNCHANGED', 'item', public.tfai_cost_item_json(o));
  END IF;
  v_days := array_remove(ARRAY[n.issued_on, o.issued_on], NULL);
  v_filed := public.tfai_cost_item_open(p_company, 'date', v_days);
  IF o.state = 'ACCEPTED' AND v_filed <> '{}'::jsonb AND NOT p ?| ARRAY['reason', 'reason_code'] THEN PERFORM public.tfai_reason_needed(v_filed); END IF;
  n.reason := public.tfai_change_reason(p, o.item_id IS NULL OR o.state = 'ENTERED');
  INSERT INTO public.tfai_cost_item (company_id, item_id, version_no, state, use, from_date, to_date, issued_on, total_minor, tax_minor, payer, paid_by, party, source_id, note, origin, reason, set_by_id, set_at)
  VALUES (p_company, coalesce(o.item_id, gen_random_uuid()), coalesce(o.version_no, 0) + 1, 'ENTERED', n.use, n.from_date, n.to_date, n.issued_on, n.total_minor, n.tax_minor, n.payer, n.paid_by, n.party, n.source_id, n.note,
          CASE WHEN v_ai THEN 'AI' ELSE 'USER' END, n.reason, p_user, public.tfai_clock()) RETURNING * INTO n;
  PERFORM public.tfai_audit(p_company, p_user, 'COST_ITEM_ENTERED', 'cost_item:' || n.item_id, jsonb_strip_nulls(jsonb_build_object('use', n.use, 'date', n.issued_on, 'version', n.version_no, 'reason', n.reason)));
  IF o.state = 'ACCEPTED' THEN PERFORM public.tfai_cost_recheck(p_company, p_user, v_days); END IF;
  RETURN jsonb_build_object('state', 'ENTERED', 'item', public.tfai_cost_item_json(n));
END
$fn$;

CREATE FUNCTION public.tfai_cost_item_review_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  o public.tfai_cost_item;
  v_do text;
  v_to text;
  v_filed jsonb;
  v_reason text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  v_do := public.tfai_pay_choice(p, 'decision', '{ACCEPT,REJECT}');
  v_to := CASE v_do WHEN 'ACCEPT' THEN 'ACCEPTED' ELSE 'REJECTED' END;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  SELECT * INTO o FROM public.tfai_cost_item_now(p_company) x WHERE x.item_id = public.tfai_uuid(p ->> 'item_id');
  IF o.item_id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "item_id"}'); END IF;
  IF o.state = v_to THEN RETURN jsonb_build_object('state', 'UNCHANGED', 'item', public.tfai_cost_item_json(o)); END IF;
  IF p ->> 'version_no' IS DISTINCT FROM o.version_no::text THEN RAISE EXCEPTION 'E-VALUE-CHANGED' USING ERRCODE = 'TFA01'; END IF;
  v_filed := public.tfai_cost_item_open(p_company, 'item_id', ARRAY[o.issued_on]);
  IF v_filed <> '{}'::jsonb AND (v_do = 'ACCEPT' OR o.state = 'ACCEPTED') AND NOT p ?| ARRAY['reason', 'reason_code'] THEN PERFORM public.tfai_reason_needed(v_filed); END IF;
  IF v_do = 'ACCEPT' AND public.tfai_cost_in_invoices(p_company, o.source_id) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "source_id", "rule": "IN_INVOICES"}'); END IF;  -- read and accepted as an invoice since
  v_reason := public.tfai_change_reason(p, v_do = 'ACCEPT' AND (o.state <> 'ENTERED' OR public.tfai_cost_double(o) IS NULL));  -- a second cost of the same amount or of the same document is accepted only with a reason
  INSERT INTO public.tfai_cost_item (company_id, item_id, version_no, state, use, from_date, to_date, issued_on, total_minor, tax_minor, payer, paid_by, party, source_id, note, origin, reason, set_by_id, set_at)
  VALUES (p_company, o.item_id, o.version_no + 1, v_to, o.use, o.from_date, o.to_date, o.issued_on, o.total_minor, o.tax_minor, o.payer, o.paid_by, o.party, o.source_id, o.note, o.origin, v_reason, p_user, public.tfai_clock());
  PERFORM public.tfai_audit(p_company, p_user, 'COST_ITEM_' || v_to, 'cost_item:' || o.item_id, jsonb_strip_nulls(jsonb_build_object('use', o.use, 'date', o.issued_on, 'version', o.version_no + 1, 'reason', v_reason)));
  IF v_do = 'ACCEPT' OR o.state = 'ACCEPTED' THEN PERFORM public.tfai_cost_recheck(p_company, p_user, ARRAY[o.issued_on]); END IF;
  SELECT * INTO o FROM public.tfai_cost_item_now(p_company) x WHERE x.item_id = o.item_id;
  RETURN jsonb_build_object('state', v_to, 'item', public.tfai_cost_item_json(o));
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
