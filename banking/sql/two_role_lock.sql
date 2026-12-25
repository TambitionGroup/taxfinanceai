-- The lock of a fiscal year (Owner, 2026-12-25): after the return is filed and the notice of the CRA is back and reviewed, the CPA locks the
-- year. From then on no record of that year is added or changed, whoever asks and by whatever way it comes. An unlock needs its reason.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the end of the locked fiscal year that holds this day; NULL: not locked
CREATE FUNCTION public.tfai_year_locked(p_company uuid, p_day date) RETURNS date
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT q.year_end FROM (SELECT DISTINCT ON (l.year_end) l.year_end, l.act FROM public.tfai_year_lock l WHERE l.company_id = p_company AND p_day BETWEEN l.year_start AND l.year_end ORDER BY l.year_end, l.id DESC) q
   WHERE q.act = 'LOCK' LIMIT 1
$fn$;

-- the entries of a register as a day sees them: a locked year keeps the versions that stood when it was locked, whatever is recorded later
CREATE FUNCTION public.tfai_register_at(p_company uuid, p_kind text, p_day date) RETURNS SETOF public.tfai_register_entry
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH k AS MATERIALIZED (SELECT max(l.acted_at) AS at FROM public.tfai_year_lock l WHERE l.company_id = p_company AND l.act = 'LOCK' AND l.year_end = public.tfai_year_locked(p_company, p_day))
  SELECT e.* FROM k CROSS JOIN public.tfai_register_entry e WHERE e.company_id = p_company AND e.kind = p_kind AND e.state = 'ACTIVE' AND (k.at IS NULL OR e.set_at <= k.at)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_register_entry n WHERE n.company_id = p_company AND n.item_id = e.item_id AND n.version_no > e.version_no AND (k.at IS NULL OR n.set_at <= k.at))
   ORDER BY e.id
$fn$;

-- in front of every table whose rows are figures of a year. The argument is the column with the day; without one the day comes from the record above.
CREATE FUNCTION public.tfai_year_lock_row() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  n jsonb := to_jsonb(NEW);
  c uuid := NEW.company_id;
  v_old jsonb;
  v_keys text[];
  v_from date;
  v_to date;
  v_days date[];
  v_end date;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.tfai_year_lock l WHERE l.company_id = c) THEN RETURN NEW; END IF;
  CASE TG_TABLE_NAME
    WHEN 'tfai_invoice_mark' THEN
      v_days := ARRAY(SELECT d.issue_date FROM public.tfai_supplier_document d WHERE d.company_id = c AND d.source_id = (n ->> 'source_id')::uuid
        UNION SELECT i.issue_date FROM public.tfai_customer_invoice i WHERE i.company_id = c AND i.source_id = (n ->> 'source_id')::uuid);
    WHEN 'tfai_invoice_answer' THEN
      v_days := ARRAY(SELECT d.issue_date FROM public.tfai_supplier_document d WHERE d.company_id = c AND n ->> 'subject' = 'DOC:' || d.id
        UNION SELECT i.issue_date FROM public.tfai_customer_invoice i WHERE i.company_id = c AND n ->> 'subject' = 'DOC:' || i.id);
    WHEN 'tfai_extraction_record' THEN  -- a new reading takes the place of this one: what was recorded from it leaves its year
      v_days := ARRAY(SELECT d.issue_date FROM public.tfai_supplier_document d WHERE d.company_id = c AND d.record_id = NEW.id
        UNION SELECT i.issue_date FROM public.tfai_customer_invoice i WHERE i.company_id = c AND i.record_id = NEW.id
        UNION SELECT s.period_end FROM public.tfai_statement s WHERE s.company_id = c AND s.record_id = NEW.id
        UNION SELECT r.as_of FROM public.tfai_ledger_report r WHERE r.company_id = c AND r.record_id = NEW.id
        UNION SELECT a.entry_date FROM public.tfai_cpa_adjustment a WHERE a.company_id = c AND a.record_id = NEW.id);
    WHEN 'tfai_line_class', 'tfai_line_fx' THEN
      v_days := ARRAY(SELECT t.posted_on FROM public.tfai_txn_line t WHERE t.company_id = c AND t.id = (n ->> 'line_id')::uuid);
    WHEN 'tfai_pay_line', 'tfai_pay_amount', 'tfai_timesheet' THEN
      v_days := ARRAY(SELECT t.pay_date FROM public.tfai_pay_period t WHERE t.company_id = c AND t.id = (n ->> 'period_id')::uuid);
    WHEN 'tfai_register_entry' THEN  -- what comes back from the CRA is recorded in a locked year too: it is the reason to open it again
      IF n ->> 'kind' IN ('CRA', 'RETURN') OR n #>> '{content,basis}' = 'ASSESSED' THEN RETURN NEW; END IF;
      SELECT CASE WHEN e.state = 'ACTIVE' AND n ->> 'state' = 'ACTIVE' THEN e.content END INTO v_old FROM public.tfai_register_entry e WHERE e.company_id = c AND e.item_id = (n ->> 'item_id')::uuid ORDER BY e.version_no DESC LIMIT 1;
      v_keys := ARRAY(SELECT k FROM (SELECT jsonb_object_keys(n -> 'content') UNION SELECT jsonb_object_keys(v_old)) q (k) WHERE v_old IS NOT NULL AND n #> ARRAY['content', k] IS DISTINCT FROM v_old -> k);
      IF v_keys <> '{}' AND v_keys <@ '{note,location,serial,percent,shares,lead_days,window}'::text[] THEN RETURN NEW; END IF;  -- no figure of any year
      IF v_keys <> '{}' AND n ->> 'kind' IN ('LOAN', 'INVESTMENT') THEN  -- they go on over the years, and a locked year keeps its own version (tfai_register_at)
        v_days := ARRAY(SELECT (n #>> ARRAY['content', k])::date FROM unnest(v_keys) k WHERE k IN ('start', 'bought', 'sold', 'balance_day', 'value_day')
          UNION SELECT (v_old ->> k)::date FROM unnest(v_keys) k WHERE k IN ('start', 'bought', 'sold'));
        IF v_days = '{}' THEN RETURN NEW; END IF;
      ELSE
      -- another item that is there already counts with the days that change (an asset of a locked year can be sold in an open one), else with the day it began
      v_days := ARRAY(SELECT x.value::date FROM (SELECT * FROM jsonb_each_text(n -> 'content') UNION ALL SELECT * FROM jsonb_each_text(coalesce(v_old, '{}'))) x WHERE x.value ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
        AND x.key NOT IN ('to', 'matures', 'first_payment', 'in_service') AND n -> 'content' -> x.key IS DISTINCT FROM v_old -> x.key);
      IF v_days = '{}' THEN
        v_days := ARRAY(SELECT x.value::date FROM jsonb_each_text(n -> 'content') x WHERE x.value ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' AND x.key IN ('year_end', 'day', 'acquired', 'bought', 'from', 'start', 'opening_day', 'declared'));
      END IF;
      END IF;
    WHEN 'tfai_gst_event' THEN
      IF n ->> 'kind' = 'VOID' THEN  -- it takes an entry back: the kind and the day of that entry count
        SELECT to_jsonb(e) INTO n FROM public.tfai_gst_event e WHERE e.company_id = c AND e.id = NEW.void_id;
      END IF;
      IF n ->> 'kind' IN ('ASSESSED', 'PAID', 'REFUND', 'BALANCE') THEN RETURN NEW; END IF;
      v_days := ARRAY[(n ->> 'to_date')::date];
    WHEN 'tfai_fiscal_period' THEN
      v_days := ARRAY[OLD.end_date];
    WHEN 'tfai_ledger_report', 'tfai_mileage_report', 'tfai_statement' THEN  -- a report counts for every day it covers: the newest one wins
      v_to := coalesce(n ->> 'coverage_to', n ->> TG_ARGV[0])::date;
      v_from := coalesce(n ->> 'coverage_from', n ->> 'from_date', n ->> 'period_start', v_to::text)::date;
      v_days := ARRAY[v_from, v_to, (n ->> TG_ARGV[0])::date] || ARRAY(SELECT l.year_end FROM public.tfai_year_lock l WHERE l.company_id = c AND l.year_end BETWEEN v_from AND v_to);
    ELSE v_days := ARRAY[(n ->> TG_ARGV[0])::date];
  END CASE;
  SELECT public.tfai_year_locked(c, d) INTO v_end FROM unnest(v_days) d WHERE d IS NOT NULL AND public.tfai_year_locked(c, d) IS NOT NULL LIMIT 1;
  IF v_end IS NOT NULL THEN
    RAISE EXCEPTION 'E-YEAR-LOCKED' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('fiscal_year', extract(year FROM v_end)::int, 'period_end', v_end)::text;
  END IF;
  RETURN NEW;
END
$fn$;

-- what a lock rests on: the filed T2 return, the notice of assessment, and the review of that notice (the check of the letters of the CRA after it came)
CREATE FUNCTION public.tfai_year_lock_json(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH filed AS (
    SELECT max(q.at) AS at, max(q.day) AS day FROM (
      SELECT e.set_at AS at, e.content ->> 'filed' AS day FROM public.tfai_register_now(p_company, 'RETURN') e
       WHERE e.content ->> 'type' = 'T2' AND e.content ->> 'year' = extract(year FROM per.end_date)::text AND e.content ->> 'state' IN ('FILED_BY_CPA', 'ACCEPTED', 'AMENDED')
      UNION ALL SELECT e.set_at, NULL FROM public.tfai_register_now(p_company, 'TAX_LINE') e WHERE e.content ->> 'year_end' = per.end_date::text AND e.content ->> 'basis' = 'FILED') q),
  notice AS (
    SELECT max(q.at) AS at, max(q.day) AS day FROM (
      SELECT e.set_at AS at, e.content ->> 'day' AS day FROM public.tfai_register_now(p_company, 'CRA') e
       WHERE e.content ->> 'account' = 'INCOME_TAX' AND e.content ->> 'what' IN ('ASSESSMENT', 'REASSESSMENT') AND e.content ->> 'period_end' = per.end_date::text
      UNION ALL SELECT e.set_at, NULL FROM public.tfai_register_now(p_company, 'TAX_LINE') e WHERE e.content ->> 'year_end' = per.end_date::text AND e.content ->> 'basis' = 'ASSESSED') q),
  review AS (
    SELECT k.run_at AS at, k.id, jsonb_array_length(k.items) AS open, jsonb_array_length(k.gaps) AS gaps FROM public.tfai_year_check k, notice
     WHERE k.company_id = p_company AND k.what = 'CRA' AND k.period_end = per.end_date AND k.run_at >= notice.at ORDER BY k.id DESC LIMIT 1),
  last AS (SELECT l.* FROM public.tfai_year_lock l WHERE l.company_id = p_company AND l.year_end = per.end_date ORDER BY l.id DESC LIMIT 1)
  SELECT jsonb_build_object('fiscal_year', extract(year FROM per.end_date)::int, 'period_start', per.start_date, 'period_end', per.end_date, 'locked', coalesce(last.act = 'LOCK', false),
      'ready', filed.at IS NOT NULL AND notice.at IS NOT NULL AND review.at IS NOT NULL,
      'filed', CASE WHEN filed.at IS NOT NULL THEN jsonb_strip_nulls(jsonb_build_object('recorded_at', filed.at, 'day', filed.day)) END,
      'notice', CASE WHEN notice.at IS NOT NULL THEN jsonb_strip_nulls(jsonb_build_object('recorded_at', notice.at, 'day', notice.day)) END,
      'review', CASE WHEN review.at IS NOT NULL THEN jsonb_build_object('check_id', review.id, 'run_at', review.at, 'open', review.open, 'not_compared', review.gaps) END,
      'history', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('act', l.act, 'note', l.note, 'at', l.acted_at)) ORDER BY l.id DESC), '[]'::jsonb) FROM public.tfai_year_lock l WHERE l.company_id = p_company AND l.year_end = per.end_date))
    FROM filed CROSS JOIN notice LEFT JOIN review ON true LEFT JOIN last ON true
$fn$;

CREATE FUNCTION public.tfai_year_lock_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE per public.tfai_fiscal_period;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF p ? 'fiscal_year' THEN per := public.tfai_output_period(p_company, p); END IF;
  RETURN jsonb_build_object('years', (SELECT coalesce(jsonb_agg(public.tfai_year_lock_json(p_company, f) ORDER BY f.end_date DESC), '[]'::jsonb)
    FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND (per.id IS NULL OR f.id = per.id)));
END
$fn$;

CREATE FUNCTION public.tfai_year_lock_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  s jsonb;
  v_act text := coalesce(p ->> 'act', '');
  v_note text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF v_act NOT IN ('LOCK', 'UNLOCK') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "act", "allowed": ["LOCK", "UNLOCK"]}'); END IF;
  per := public.tfai_output_period(p_company, p);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-year-lock:' || p_company, 0));
  s := public.tfai_year_lock_json(p_company, per);
  IF (s ->> 'locked')::boolean = (v_act = 'LOCK') THEN PERFORM public.tfai_refuse(CASE v_act WHEN 'LOCK' THEN 'E-YEAR-LOCKED' ELSE 'E-LOCK-OPEN' END, '{"field": "act"}'); END IF;
  IF v_act = 'LOCK' THEN
    IF s -> 'filed' = 'null' THEN PERFORM public.tfai_refuse('E-LOCK-NOT-FILED', '{"field": "fiscal_year"}'); END IF;
    IF s -> 'notice' = 'null' THEN PERFORM public.tfai_refuse('E-LOCK-NO-NOTICE', '{"field": "fiscal_year"}'); END IF;
    IF s -> 'review' = 'null' THEN PERFORM public.tfai_refuse('E-LOCK-NOT-REVIEWED', '{"field": "fiscal_year"}'); END IF;
  END IF;
  -- an unlock says why; so does a lock while the review still shows differences or lines that were not compared
  v_note := public.tfai_note_text(p, 'note', 400, v_act = 'LOCK' AND s #>> '{review,open}' = '0' AND s #>> '{review,not_compared}' = '0');
  INSERT INTO public.tfai_year_lock (company_id, year_start, year_end, act, note, proof, acted_by_id, acted_at)
  VALUES (p_company, per.start_date, per.end_date, v_act, v_note, s - 'history', p_user, public.tfai_clock());
  PERFORM public.tfai_audit(p_company, p_user, CASE v_act WHEN 'LOCK' THEN 'YEAR_LOCKED' ELSE 'YEAR_UNLOCKED' END, 'fiscal_period:' || per.id, jsonb_strip_nulls(jsonb_build_object('year', s -> 'fiscal_year', 'reason', v_note)));
  RETURN public.tfai_year_lock_json(p_company, per);
END
$fn$;

CREATE FUNCTION public.tfai_decision_subject_year_lock(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('year', (SELECT public.tfai_year_lock_json(p_company, f) - 'history' FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND extract(year FROM f.end_date)::text = p ->> 'fiscal_year'
     AND (p ->> 'period_end' IS NULL OR f.end_date::text = p ->> 'period_end') ORDER BY f.end_date DESC LIMIT 1))
$fn$;

RESET ROLE;
DO $trg$
DECLARE x text[];
BEGIN
  FOREACH x SLICE 1 IN ARRAY ARRAY[['tfai_supplier_document', 'issue_date'], ['tfai_customer_invoice', 'issue_date'], ['tfai_statement', 'period_end'], ['tfai_ledger_report', 'as_of'], ['tfai_ledger_snapshot', 'period_end'],
      ['tfai_manual_record', 'record_date'], ['tfai_mileage_report', 'to_date'], ['tfai_gst_return', 'to_date'], ['tfai_cpa_adjustment', 'entry_date'], ['tfai_cost_setting', 'effective_from'],
      ['tfai_office_area', 'valid_from'], ['tfai_pay_period', 'pay_date'], ['tfai_gst_event', ''], ['tfai_line_class', ''], ['tfai_line_fx', ''], ['tfai_pay_amount', ''], ['tfai_timesheet', ''], ['tfai_register_entry', ''], ['tfai_invoice_answer', '']] LOOP
    EXECUTE format('CREATE TRIGGER tfai_year_lock BEFORE INSERT ON public.%I FOR EACH ROW EXECUTE FUNCTION public.tfai_year_lock_row(%L)', x[1], x[2]);
  END LOOP;
END
$trg$;
CREATE TRIGGER tfai_year_lock BEFORE INSERT OR UPDATE ON public.tfai_invoice_mark FOR EACH ROW EXECUTE FUNCTION public.tfai_year_lock_row('');
CREATE TRIGGER tfai_year_lock BEFORE INSERT ON public.tfai_pay_line FOR EACH ROW EXECUTE FUNCTION public.tfai_year_lock_row('');
CREATE TRIGGER tfai_year_lock_reopen BEFORE UPDATE OF state ON public.tfai_pay_line FOR EACH ROW WHEN (NEW.state = 'FINAL' OR (OLD.state = 'FINAL' AND NEW.state <> 'STALE')) EXECUTE FUNCTION public.tfai_year_lock_row('');
CREATE TRIGGER tfai_year_lock_superseded BEFORE UPDATE OF state ON public.tfai_extraction_record FOR EACH ROW WHEN (OLD.state = 'ACTIVE' AND NEW.state <> 'ACTIVE') EXECUTE FUNCTION public.tfai_year_lock_row('');
CREATE TRIGGER tfai_year_lock BEFORE UPDATE ON public.tfai_fiscal_period FOR EACH ROW WHEN (NEW.end_date <> OLD.end_date OR NEW.status = 'WITHDRAWN') EXECUTE FUNCTION public.tfai_year_lock_row('');
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
