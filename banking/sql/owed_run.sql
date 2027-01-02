-- SPDX-FileCopyrightText: 2026 TambitionGroup
-- SPDX-License-Identifier: Apache-2.0
-- Step 7 of the next version: an approved pay run and a filed GST/HST return book themselves, and the bank lines that pay them find them (R-265, R-266).
-- The entry of an act is written in the same step as the act: when the books refuse it, the act is not stored either. An act has one entry; approved again after a change it gets the next version, never a second entry.
-- What a bank line pays is said in one place, whatever page a person used: the entry of the line carries the mark {what, key, account, line}, and the payment on the page Payroll or GST/HST follows it, in both directions.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---- one act, one entry
-- the lines as the ledger stores them, to see whether anything changed
CREATE FUNCTION public.tfai_act_lines(p_company uuid, p_entry uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('account_id', l.account_id, 'debit_minor', nullif(l.debit_minor, 0), 'credit_minor', nullif(l.credit_minor, 0), 'foreign_minor', l.foreign_minor, 'currency', l.currency, 'rate', l.rate, 'rate_source', l.rate_source, 'party', l.party, 'note', l.note, 'tag', l.tag, 'tax_code', l.tax_code)) ORDER BY l.line_no)
    FROM public.tfai_entry_line l WHERE l.company_id = p_company AND l.entry_id = p_entry
$fn$;
-- a day whose year is kept here and not closed
CREATE FUNCTION public.tfai_act_day(p_company uuid, p_day date) RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE p_day BETWEEN y.start_date AND y.end_date) AND public.tfai_year_locked(p_company, p_day) IS NULL
$fn$;
-- No AI causes an entry. What an AI asks for and a person confirms later is tried out first, and that trial is rolled back as a whole (tfai_user_act): it may pass here, and the person who confirms it writes the entry.
CREATE FUNCTION public.tfai_act_person() RETURNS void LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.tfai_user_decision d WHERE d.state = 'PREVIEW' AND d.preview_txid = txid_current()) THEN PERFORM public.tfai_web_only(); END IF;
END $fn$;
-- Writes the entry of an act, its next version when something is different, or takes it out when p_lines is empty. p_lines: account (a purpose or the id of an account), debit_minor or credit_minor, and what else a line carries. The answer is the number of the entry; NULL when the books of that day are not kept here.
-- No AI causes an entry: a call of an AI ends here with E-USER-ACTION-REQUIRED, and with it the act.
CREATE FUNCTION public.tfai_act_book(p_company uuid, p_user bigint, p_act text, p_key text, p_kind text, p_day date, p_says text, p_lines jsonb, p_sources jsonb, p_reason text) RETURNS bigint LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE e public.tfai_entry; v_lines jsonb; v_go boolean := coalesce(jsonb_array_length(p_lines), 0) >= 2; v_reason text; r jsonb;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0));
  e := public.tfai_act_entry(p_company, p_act, p_key);
  IF e.id IS NULL AND NOT (v_go AND public.tfai_act_day(p_company, p_day)) THEN RETURN NULL; END IF;
  IF NOT v_go THEN
    IF e.state = 'VOID' THEN RETURN e.entry_no; END IF;
    PERFORM public.tfai_act_person();
    PERFORM public.tfai_booking_year(p_company, p_user, ARRAY[e.entry_date], p_reason, true);
    PERFORM public.tfai_entry_write(p_company, p_user, jsonb_build_object('entry_no', e.entry_no, 'version_no', e.version_no, 'void', true, 'reason', p_reason));
    RETURN e.entry_no;
  END IF;
  SELECT jsonb_agg(jsonb_strip_nulls((q.value - 'account') || jsonb_build_object('account_id', coalesce(public.tfai_uuid(q.value ->> 'account'), public.tfai_book_account(p_company, p_user, q.value ->> 'account')))) ORDER BY q.n) INTO v_lines FROM jsonb_array_elements(p_lines) WITH ORDINALITY q (value, n);
  IF e.state = 'POSTED' AND e.entry_date = p_day AND e.description = p_says AND public.tfai_act_lines(p_company, e.id) = v_lines THEN RETURN e.entry_no; END IF;
  PERFORM public.tfai_act_person();
  v_reason := CASE WHEN length(coalesce(btrim(p_reason), '')) >= 3 THEN btrim(p_reason) ELSE 'The act was recorded again.' END;
  PERFORM public.tfai_booking_year(p_company, p_user, ARRAY[p_day, coalesce(e.entry_date, p_day)], v_reason, true);
  r := public.tfai_entry_write(p_company, p_user, jsonb_strip_nulls(jsonb_build_object('kind', p_kind, 'date', p_day, 'description', p_says, 'origin', 'PROGRAM', 'lines', v_lines, 'sources', p_sources))
    || CASE WHEN e.id IS NOT NULL THEN jsonb_build_object('entry_no', e.entry_no, 'version_no', e.version_no, 'reason', v_reason) ELSE '{}'::jsonb END);
  IF e.id IS NULL THEN INSERT INTO public.tfai_book_act (company_id, act, key, entry_no, made_by_id, made_at) VALUES (p_company, p_act, p_key, (r ->> 'entry_no')::bigint, p_user, public.tfai_clock()); END IF;
  RETURN (r ->> 'entry_no')::bigint;
END $fn$;

-- ---- an approved pay run
-- Wages and the share of the employer against what is owed to the CRA and to the employees, on the pay day. Opened again, the run keeps its entry until it is approved again.
CREATE FUNCTION public.tfai_pay_book(p_company uuid, p_user bigint, p_period uuid, p_reason text) RETURNS bigint LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE t public.tfai_pay_period; v_lines jsonb;
BEGIN
  SELECT x.* INTO t FROM public.tfai_pay_period x WHERE x.company_id = p_company AND x.id = p_period;
  IF NOT public.tfai_act_day(p_company, t.pay_date) OR public.tfai_pay_run_state(p_company, t.id) ->> 'state' <> 'APPROVED' THEN RETURN (public.tfai_act_entry(p_company, 'PAYROLL', p_period::text)).entry_no; END IF;
  SELECT jsonb_agg(jsonb_build_object('account', CASE q.role WHEN 'wages_account' THEN 'WAGES' WHEN 'employer_cost_account' THEN 'BENEFITS' WHEN 'vacation_account' THEN 'VACATION' WHEN 'cra_account' THEN 'PAYROLL' ELSE 'WAGES_OWED' END,
      CASE WHEN q.debit > 0 THEN 'debit_minor' ELSE 'credit_minor' END, greatest(q.debit, q.credit)) ORDER BY q.n) INTO v_lines FROM public.tfai_payroll_entry(p_company, t.id) q;
  RETURN public.tfai_act_book(p_company, p_user, 'PAYROLL', t.id::text, 'PAYROLL', t.pay_date, 'Payroll ' || t.start_date || ' to ' || t.end_date, v_lines, jsonb_build_array(jsonb_build_object('kind', 'PAY_PERIOD', 'id', t.id)),
                              coalesce(nullif(btrim(p_reason), ''), 'The pay run was approved.'));
END $fn$;

-- ---- a filed GST/HST return
-- With the regular method nothing is left to book: what was collected and what was paid stand on the account HST already. Under the Quick Method the company keeps a part of the tax it collected. That part is income: the tax of the sales of the return, less the tax of assets that is claimed, less the net tax of the return.
-- Adjustments that a person entered on line 104 or 107 are no part of it; they are not in the books and are entered there as a journal entry. The entry stands on the last day of the return; when that year is closed, on the day of filing. A closed year keeps its entry.
CREATE FUNCTION public.tfai_gst_book(p_company uuid, p_user bigint, p_to date, p_reason text) RETURNS bigint LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE f public.tfai_gst_event; e public.tfai_entry := public.tfai_act_entry(p_company, 'GST', p_to::text); r jsonb; v_kept bigint; v_day date; v_lines jsonb;
BEGIN
  IF e.state = 'POSTED' AND public.tfai_year_locked(p_company, e.entry_date) IS NOT NULL THEN RETURN e.entry_no; END IF;
  SELECT x.* INTO f FROM public.tfai_gst_filed(p_company) x WHERE x.to_date = p_to;
  IF f.id IS NOT NULL AND p_to >= (SELECT min(y.start_date) FROM public.tfai_book_years(p_company) y) THEN
    r := coalesce((SELECT z.result FROM public.tfai_gst_return z WHERE z.company_id = p_company AND z.id = f.return_id), public.tfai_gst_compute(p_company, f.from_date, f.to_date, NULL));
    IF r ->> 'method' = 'QUICK' THEN
      SELECT coalesce((SELECT sum((z.value ->> 'tax')::bigint) FROM jsonb_array_elements(r -> 'sales') z), 0) + q.back
             - ((r #>> '{lines,106}')::bigint - coalesce((SELECT sum((z.value ->> 'credit')::numeric) FROM jsonb_array_elements(r -> 'rates') z), 0))
             - (f.amount_minor - ((r #>> '{lines,104}')::bigint - q.back) + ((r #>> '{lines,107}')::bigint - round((r ->> 'first_dollars')::numeric / 100)))
        INTO v_kept FROM (SELECT coalesce(sum((z.value ->> 'tax')::bigint) FILTER (WHERE z.value ->> 'what' = 'BACK'), 0) AS back FROM jsonb_array_elements(coalesce(r -> 'bad_debts', '[]')) z) q;
      v_lines := CASE WHEN v_kept > 0 THEN jsonb_build_array(jsonb_build_object('account', 'HST', 'debit_minor', v_kept, 'tax_code', 'QUICK_METHOD'), jsonb_build_object('account', 'OTHER_INCOME', 'credit_minor', v_kept))
                      WHEN v_kept < 0 THEN jsonb_build_array(jsonb_build_object('account', 'OTHER_INCOME', 'debit_minor', -v_kept), jsonb_build_object('account', 'HST', 'credit_minor', -v_kept, 'tax_code', 'QUICK_METHOD')) END;
    END IF;
  END IF;
  v_day := CASE WHEN public.tfai_act_day(p_company, p_to) THEN p_to WHEN public.tfai_act_day(p_company, f.day) THEN f.day END;
  IF v_lines IS NOT NULL AND v_day IS NULL THEN RETURN e.entry_no; END IF;
  RETURN public.tfai_act_book(p_company, p_user, 'GST', p_to::text, 'JOURNAL', v_day, 'Quick Method: part of the HST that the company keeps, ' || f.from_date || ' to ' || f.to_date, v_lines, NULL, coalesce(nullif(btrim(p_reason), ''), 'The return was filed.'));
END $fn$;
-- a fact on the page GST/HST was taken back: the entry of the return follows, and the bank line of a payment waits again
CREATE FUNCTION public.tfai_gst_unbook(p_company uuid, p_user bigint, p_event bigint, p_reason text) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE g public.tfai_gst_event;
BEGIN
  SELECT x.* INTO g FROM public.tfai_gst_event x WHERE x.company_id = p_company AND x.id = p_event;
  IF g.kind = 'FILED' THEN PERFORM public.tfai_gst_book(p_company, p_user, g.to_date, p_reason); END IF;
  IF g.line_id IS NOT NULL THEN PERFORM public.tfai_owed_undo(p_company, p_user, g.line_id, 'GST', p_reason); END IF;
END $fn$;

-- ---- what a bank line pays
-- The figures of an entry with the mark of what its bank line pays, or without one. A mark holds as long as the line and the account are the same. Else the account decides: a line of the exact amount on "Wages owed", "Payroll deductions owed", "HST" or "Dividends declared, not yet paid" pays what is open there, so a person who chooses the account says the same as one who takes the offer.
CREATE FUNCTION public.tfai_owed_mark(p_company uuid, p_kind text, p_content jsonb, p_figures jsonb, p_day date, p_currency text, p_minor bigint, p_old jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_want jsonb := p_figures -> 'owed'; v jsonb := p_figures - 'owed'; v_line text := p_figures #>> '{proofs,0,line}'; v_account text := p_content #>> '{parts,0,account}'; d record;
BEGIN
  IF p_kind NOT IN ('IN', 'OUT') OR p_currency IS DISTINCT FROM 'CAD' OR v_line IS NULL OR jsonb_array_length(p_content -> 'parts') <> 1 THEN RETURN v; END IF;
  IF p_old ->> 'line' = v_line AND p_old ->> 'account' = v_account THEN RETURN v || jsonb_build_object('owed', p_old); END IF;
  IF v_want ? 'what' AND (v_want ->> 'line' IS NULL OR (v_want ->> 'line', v_want ->> 'account') IS NOT DISTINCT FROM (v_line, v_account)) THEN RETURN v || jsonb_build_object('owed', v_want || jsonb_build_object('account', v_account, 'line', v_line)); END IF;
  IF NOT EXISTS (SELECT 1 FROM unnest('{WAGES_OWED,PAYROLL,HST,DIVIDEND_OWED}'::text[]) u WHERE public.tfai_owed_account(p_company, u)::text = v_account)
     OR NOT EXISTS (SELECT 1 FROM public.tfai_txn_line t JOIN public.tfai_account a ON a.company_id = t.company_id AND a.id = t.account_id AND a.kind = 'BANK' WHERE t.company_id = p_company AND t.id = v_line::uuid) THEN RETURN v; END IF;
  SELECT x.kind AS what, x.key INTO d FROM public.tfai_owed(p_company) x WHERE x.incoming = (p_kind = 'IN') AND x.minor = p_minor AND p_day BETWEEN x.lo AND x.hi AND public.tfai_owed_account(p_company, x.purpose)::text = v_account
   ORDER BY x.kind = 'DIVIDEND' AND coalesce(public.tfai_party_in(x.label, (SELECT t.description FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.id = v_line::uuid)), false) DESC, abs(p_day - x.day), x.key LIMIT 1;
  IF d.what IS NULL THEN RETURN v; END IF;
  RETURN v || jsonb_build_object('owed', jsonb_build_object('what', d.what, 'key', d.key, 'account', v_account, 'line', v_line));
END $fn$;
-- The pages Payroll and GST/HST and the register of dividends know of a payment what the entry of its bank line says: a new mark records the payment there, a mark that is gone takes it back. What a person recorded there first is not recorded twice.
CREATE FUNCTION public.tfai_owed_follow(p_company uuid, p_user bigint, o public.tfai_booking, n public.tfai_booking) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE a jsonb := CASE WHEN o.state = 'POSTED' THEN o.figures -> 'owed' END; z jsonb := CASE WHEN n.state = 'POSTED' THEN n.figures -> 'owed' END; v_line uuid; r record; v_id bigint;
BEGIN
  IF a IS NOT DISTINCT FROM z THEN RETURN; END IF;
  v_line := (a ->> 'line')::uuid;
  IF a ->> 'what' = 'REMITTANCE' THEN
    UPDATE public.tfai_payroll_payment y SET withdrawn_at = public.tfai_clock() WHERE y.company_id = p_company AND y.line_id = v_line AND y.withdrawn_at IS NULL RETURNING y.period_from, y.period_to INTO r;
    IF FOUND THEN PERFORM public.tfai_audit(p_company, p_user, 'PAYROLL_PAYMENT_WITHDRAWN', 'txn_line:' || v_line, jsonb_build_object('from', r.period_from, 'to', r.period_to)); END IF;
  ELSIF a ->> 'what' = 'GST' THEN
    FOR r IN SELECT g.id, g.to_date FROM public.tfai_gst_events(p_company) g WHERE g.line_id = v_line ORDER BY g.id LOOP
      INSERT INTO public.tfai_gst_event (company_id, kind, day, amount_minor, void_id, reason, recorded_by_id, recorded_at) VALUES (p_company, 'VOID', public.tfai_today(), 0, r.id, coalesce(n.reason, 'The bank line is something else.'), p_user, public.tfai_clock()) RETURNING id INTO v_id;
      PERFORM public.tfai_audit(p_company, p_user, 'GST_RECORDED', 'gst_event:' || v_id, jsonb_build_object('kind', 'VOID', 'day', public.tfai_today()));
    END LOOP;
  ELSIF a ->> 'what' = 'DIVIDEND' THEN PERFORM public.tfai_dividend_paid(p_company, p_user, a ->> 'key', NULL, coalesce(n.reason, 'The bank line is something else.'));
  END IF;
  v_line := (z ->> 'line')::uuid;
  IF z ->> 'what' = 'REMITTANCE' AND NOT EXISTS (SELECT 1 FROM public.tfai_payroll_payment y WHERE y.company_id = p_company AND y.line_id = v_line AND y.withdrawn_at IS NULL) THEN
    SELECT m.period_from, m.period_to INTO r FROM public.tfai_payroll_remit(p_company, extract(year FROM (z ->> 'key')::date)::int) m WHERE m.period_from = (z ->> 'key')::date;
    INSERT INTO public.tfai_payroll_payment (company_id, period_from, period_to, line_id, amount_minor, recorded_by_id, recorded_at) VALUES (p_company, r.period_from, r.period_to, v_line, n.amount_minor, p_user, public.tfai_clock());
    PERFORM public.tfai_audit(p_company, p_user, 'PAYROLL_PAYMENT_MATCHED', 'txn_line:' || v_line, jsonb_build_object('from', r.period_from, 'to', r.period_to));
  ELSIF z ->> 'what' = 'GST' AND NOT EXISTS (SELECT 1 FROM public.tfai_gst_events(p_company) g WHERE g.line_id = v_line) THEN
    SELECT g.from_date, g.to_date INTO r FROM public.tfai_gst_filed(p_company) g WHERE g.to_date = (z ->> 'key')::date;
    INSERT INTO public.tfai_gst_event (company_id, kind, from_date, to_date, day, amount_minor, line_id, reason, recorded_by_id, recorded_at)
    SELECT p_company, CASE n.kind WHEN 'IN' THEN 'REFUND' ELSE 'PAID' END, r.from_date, r.to_date, t.posted_on, n.amount_minor, v_line, 'Transaction ' || public.tfai_booking_number(n.no) || ' of the ledger', p_user, public.tfai_clock() FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.id = v_line RETURNING id INTO v_id;
    PERFORM public.tfai_audit(p_company, p_user, 'GST_RECORDED', 'gst_event:' || v_id, jsonb_build_object('kind', CASE n.kind WHEN 'IN' THEN 'REFUND' ELSE 'PAID' END, 'to', r.to_date, 'day', n.day));
  ELSIF z ->> 'what' = 'DIVIDEND' THEN PERFORM public.tfai_dividend_paid(p_company, p_user, z ->> 'key', (SELECT t.posted_on FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.id = v_line), 'Transaction ' || public.tfai_booking_number(n.no) || ' of the ledger');
  END IF;
END $fn$;
-- Gives a bank line its entry against what is owed. NULL when the line cannot be booked now: it has no rate, or an account was archived.
CREATE FUNCTION public.tfai_owed_book(p_company uuid, p_user bigint, p_line uuid, p_what text, p_key text, p_purpose text, p_reason text) RETURNS public.tfai_booking LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE l record; c record; v_old public.tfai_booking; v_kind text;
BEGIN
  PERFORM public.tfai_act_person();
  SELECT * INTO l FROM public.tfai_booking_line(p_company, p_user, p_line, true);
  v_kind := CASE WHEN l.incoming THEN 'IN' ELSE 'OUT' END;
  SELECT * INTO c FROM public.tfai_booking_plan(p_company, v_kind, jsonb_build_object('parts', jsonb_build_array(jsonb_build_object('account', public.tfai_book_account(p_company, p_user, p_purpose)))), public.tfai_booking_from(v_kind, l) || jsonb_build_object('owed', jsonb_build_object('what', p_what, 'key', p_key)), v_old);
  IF c.faults <> '[]'::jsonb THEN RETURN NULL; END IF;
  PERFORM public.tfai_booking_year(p_company, p_user, ARRAY[l.day], p_reason, true);
  RETURN public.tfai_booking_write(p_company, p_user, v_kind, gen_random_uuid(), v_old, c, p_reason, 'BANK', p_line, l.entry_no);
END $fn$;
-- a person takes the offer with this code for this line; NULL when it is not open any more or does not fit the line
CREATE FUNCTION public.tfai_owed_take(p_company uuid, p_user bigint, p_line uuid, p_code text, p_reason text) RETURNS public.tfai_booking LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE l record; d record;
BEGIN
  SELECT * INTO l FROM public.tfai_booking_line(p_company, p_user, p_line, false);
  IF l.line_id IS NULL THEN RETURN NULL; END IF;
  PERFORM public.tfai_settle_line_ok(p_company, p_line, l.incoming);
  SELECT x.* INTO d FROM public.tfai_owed(p_company) x WHERE x.code = p_code AND x.incoming = l.incoming AND x.minor = l.minor AND l.currency = 'CAD' AND l.day BETWEEN x.lo AND x.hi;
  IF d.code IS NULL THEN RETURN NULL; END IF;
  RETURN public.tfai_owed_book(p_company, p_user, p_line, d.kind, d.key, d.purpose, p_reason);
END $fn$;
-- Payments that were recorded on the page Payroll or GST/HST get their entry as soon as the bank line counts in the books. A line that a person gave another purpose before is left alone.
CREATE FUNCTION public.tfai_owed_lines(p_company uuid, p_user bigint, p_lines uuid[]) RETURNS int LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_user bigint := coalesce(p_user, public.tfai_holder(p_company)); r record; n int := 0;
BEGIN
  IF v_user IS NULL OR NOT EXISTS (SELECT 1 FROM public.tfai_payroll_payment y WHERE y.company_id = p_company AND y.withdrawn_at IS NULL UNION ALL SELECT 1 FROM public.tfai_gst_event g WHERE g.company_id = p_company AND g.line_id IS NOT NULL) OR NOT public.tfai_sale_own_books(p_company) THEN RETURN 0; END IF;
  FOR r IN SELECT l.line_id, q.what, q.key, q.purpose, q.why FROM public.tfai_bank_lines(p_company, p_lines) l
      JOIN (SELECT y.line_id, 'REMITTANCE' AS what, y.period_from::text AS key, 'PAYROLL' AS purpose, 'The payment was matched to the payroll deductions.' AS why FROM public.tfai_payroll_payment y WHERE y.company_id = p_company AND y.withdrawn_at IS NULL
        UNION ALL SELECT g.line_id, 'GST', g.to_date::text, 'HST', 'The payment was matched to the GST/HST return.' FROM public.tfai_gst_events(p_company) g WHERE g.line_id IS NOT NULL AND g.kind IN ('PAID', 'REFUND', 'INSTALMENT')) q ON q.line_id = l.line_id
      WHERE l.counts ORDER BY l.day, l.line_id LOOP
    n := n + ((public.tfai_owed_book(p_company, v_user, r.line_id, r.what, r.key, r.purpose, r.why)).id IS NOT NULL)::int;
  END LOOP;
  RETURN n;
END $fn$;
-- the payment was taken back on its own page: the bank line waits again as "To be clarified"
CREATE FUNCTION public.tfai_owed_undo(p_company uuid, p_user bigint, p_line uuid, p_what text, p_reason text) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE b public.tfai_booking; v_reason text := CASE WHEN length(coalesce(btrim(p_reason), '')) >= 3 THEN btrim(p_reason) ELSE 'The payment was taken back.' END;
BEGIN
  SELECT x.* INTO b FROM public.tfai_booking_now(p_company) x WHERE x.state = 'POSTED' AND x.figures #>> '{owed,line}' = p_line::text AND x.figures #>> '{owed,what}' = p_what LIMIT 1;
  IF b.id IS NULL THEN RETURN; END IF;
  PERFORM public.tfai_act_person();
  PERFORM public.tfai_booking_open(p_company, ARRAY[b.day]);
  PERFORM public.tfai_booking_year(p_company, p_user, ARRAY[b.day], v_reason, true);
  PERFORM public.tfai_booking_back(p_company, p_user, b, v_reason);
END $fn$;

-- The acts themselves. The lock of the books comes right after their own lock, so that a payment said on two pages at the same moment is one payment.
DO $do$ DECLARE x text[]; f text; d text; pairs text[] := ARRAY[
  ['public.tfai_payroll_approve_do(uuid,bigint,jsonb)', $a$RETURN jsonb_build_object('period_id', t.id, 'pay_date', t.pay_date, 'state', CASE$a$, $a$RETURN jsonb_strip_nulls(jsonb_build_object('entry_no', public.tfai_pay_book(p_company, p_user, t.id, v_reason))) || jsonb_build_object('period_id', t.id, 'pay_date', t.pay_date, 'state', CASE$a$],
  ['public.tfai_payroll_status_do(uuid,bigint,jsonb)', $a$'timesheets', x.sheets,$a$, $a$'own', EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE t.pay_date BETWEEN y.start_date AND y.end_date),
      'entry_no', (SELECT (z.e).entry_no FROM (SELECT public.tfai_act_entry(p_company, 'PAYROLL', t.id::text) AS e) z WHERE (z.e).state = 'POSTED'), 'timesheets', x.sheets,$a$],
  ['public.tfai_gst_list_do(uuid,bigint,jsonb)', $a$'source_id', e.source_id, 'detail',$a$, $a$'source_id', e.source_id, 'entry_no', CASE WHEN e.kind = 'FILED' THEN (SELECT (z.e).entry_no FROM (SELECT public.tfai_act_entry(p_company, 'GST', e.to_date::text) AS e) z WHERE (z.e).state = 'POSTED') END, 'detail',$a$],
  ['public.tfai_payroll_remittance_match_do(uuid,bigint,jsonb)', $a$PERFORM pg_advisory_xact_lock(hashtextextended('tfai-payroll:' || p_company, 0));$a$, $a$PERFORM pg_advisory_xact_lock(hashtextextended('tfai-payroll:' || p_company, 0));
  IF public.tfai_sale_own_books(p_company) THEN PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0)); END IF;$a$],
  ['public.tfai_payroll_remittance_match_do(uuid,bigint,jsonb)', $a$  RETURN public.tfai_payroll_remit_json(p_company, v_from);$a$, $a$  IF p -> 'withdraw' = 'true'::jsonb THEN PERFORM public.tfai_owed_undo(p_company, p_user, public.tfai_uuid(p ->> 'line_id'), 'REMITTANCE', NULL);
  ELSE PERFORM public.tfai_owed_lines(p_company, p_user, ARRAY[public.tfai_uuid(p ->> 'line_id')]); END IF;
  RETURN public.tfai_payroll_remit_json(p_company, v_from);$a$],
  ['public.tfai_gst_record_do(uuid,bigint,jsonb)', $a$PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));$a$, $a$PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  IF public.tfai_sale_own_books(p_company) THEN PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0)); END IF;$a$],
  ['public.tfai_gst_record_do(uuid,bigint,jsonb)', $a$jsonb_strip_nulls(jsonb_build_object('kind', ev.kind, 'to', ev.to_date, 'day', ev.day)));$a$, $a$jsonb_strip_nulls(jsonb_build_object('kind', ev.kind, 'to', ev.to_date, 'day', ev.day)));
      IF v_kind = 'VOID' THEN PERFORM public.tfai_gst_unbook(p_company, p_user, v_void, v_reason);
      ELSIF v_kind = 'FILED' THEN PERFORM public.tfai_gst_book(p_company, p_user, q.to_date, v_reason);
      ELSIF v_line IS NOT NULL THEN PERFORM public.tfai_owed_lines(p_company, p_user, ARRAY[ev.line_id]); END IF;$a$],
  ['public.tfai_gst_record_do(uuid,bigint,jsonb)', $a$'draft_minor', ev.detail -> 'draft')));$a$, $a$'draft_minor', ev.detail -> 'draft', 'entry_no', CASE WHEN ev.kind = 'FILED' THEN (SELECT a.entry_no FROM public.tfai_book_act a WHERE a.company_id = p_company AND a.act = 'GST' AND a.key = ev.to_date::text) END)));$a$],
  -- payroll that begins today, or the first dividend, asks for no slips of a year whose day has passed; slips of that year are asked for when pay or a dividend of it is recorded
  ['public.tfai_calendar_diff(uuid)', $a$WHEN d.state = 'DONE' AND d.done_by <> 'RECORD' THEN NULL$a$, $a$WHEN d.state = 'DONE' AND d.done_by <> 'RECORD' THEN NULL
           WHEN d.state = 'NOT_APPLICABLE' AND e.state = 'OPEN' AND e.rule_id IN ('T4', 'T5') AND e.day < w.t AND NOT CASE e.rule_id
             WHEN 'T4' THEN EXISTS (SELECT 1 FROM public.tfai_pay_line l JOIN public.tfai_pay_period p ON p.company_id = l.company_id AND p.id = l.period_id WHERE l.company_id = p_company AND l.state IN ('DRAFT', 'STALE', 'FINAL') AND extract(year FROM p.pay_date)::text = e.period_key)
             ELSE EXISTS (SELECT 1 FROM public.tfai_register_now(p_company, 'DIVIDEND') v WHERE extract(year FROM (v.content ->> 'paid')::date)::text = e.period_key) END THEN NULL$a$]
]; BEGIN FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP IF x[1] IS DISTINCT FROM f THEN IF f IS NOT NULL THEN EXECUTE d; END IF; f := x[1]; EXIT WHEN f = ''; d := pg_get_functiondef(f::regprocedure); END IF; IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2]; END IF; d := replace(d, x[2], x[3]); END LOOP; END
$do$;

DO $own$ DECLARE f regprocedure; BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ '^tfai_(act_(lines|entry|day|person|book)|pay_book|gst_(un)?book|owed(_.*)?|bank_follow)$' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
  END LOOP;
END $own$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
