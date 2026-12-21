-- WP-05 increment E, K3: the reconciliation report and the close checklist's RECONCILIATION item (FSD 1.0 Part B
-- FU-17, Annex B §20; BNK-010, BNK-014; CLS-001 as WP-04 left it; TFAI-DEC-R1B-001).
--
-- reconciliation_report(account_id, month) reads the latest reconciliation run of one account and month: the
-- statement closing balance, the ledger balance at the same date with the snapshot it comes from (as-of and age), the
-- counts and amounts of each result class, the timing differences, bank-only, ledger-only and match-difference items,
-- the FX section (each line's foreign-currency basis, the exchange differences, the lines without a value) and the
-- unexplained difference:
--
--   unexplained = (statement closing - ledger balance) - sum of the explained part of each item
--
-- where the explained part of an item is its bank amount less its ledger amount dated by the month end, except that
-- the difference of a tolerance match counts only once the user confirmed or dispositioned it, the difference of a
-- MATCH_DIFFERENCE only once dispositioned, and a ledger-only item only once dispositioned. A timing difference is
-- explained; it is never shown as unexplained (BNK-014). An account in a foreign currency is compared item by item
-- (its statement balance is in that currency): its unexplained difference is the sum of the unexplained parts.
--
-- State: STALE when the run's inputs changed since (a rerun is due; never exportable as final); COMPLETE when the
-- unexplained difference is 0.00, both balances are known, every amount is in the comparison currency and none of the
-- gates below names a reason; otherwise INCOMPLETE with its reasons. Correction requests (FU-18, LED-008) come with
-- WP-06.
--
-- Gates (R1B-REV-001, R1B-REV-002, R1B-REV-004), each a reason that keeps the report INCOMPLETE; none is netted away:
--   STATEMENT_COVERAGE_GAP       a day of the month, from the account's first statement on, that no statement covers
--   STATEMENT_BALANCE_MISMATCH   a statement of the month whose declared closing differs from its opening and lines
--   STATEMENT_CONTINUITY         two consecutive statements of the month where the closing is not the next opening
--   STATEMENT_EXCEPTIONS         a balance, continuity, changed or overlapping statement exception on a statement of the
--                                month or its source that is not RESOLVED: open or only dispositioned, with its ids
--   STATEMENT_SUPERSEDED         a statement whose source has a newer version (identity CHANGED) not yet imported
--   UNCONFIRMED_MATCHES          a proposed match not yet confirmed or rejected
--   OPEN_ITEMS                   an open bank-only, ledger-only or match-difference item, of the month or outstanding
--                                from an earlier month, that is neither paired, dispositioned nor resolved later
--   LEDGER_CURRENCY_MIXED        ledger rows in another currency than the comparison currency
--   LEDGER_CURRENCY_UNSUPPORTED  no ledger row in the functional currency or the account's currency
-- The arithmetic stays as BNK-014 states it (an identified bank-only item is shown, not unexplained); finality is
-- gated item by item, so open items of opposite sign never net to a COMPLETE report. Items outstanding from earlier
-- months are listed apart from the month's own items with their origin month; items resolved in a later month are
-- listed with it.
--
-- The close checklist (WP-04) now fills each account's RECONCILIATION item from these states, month by month of its
-- dates: SATISFIED when every month is COMPLETE. The WP-04 function is kept under the name tfai_close_checklist_wp04
-- and the item is replaced in its answer, so the reverse restores WP-04 exactly. Schema head 26.

-- ---------------------------------------------------------------------------- 1. functions
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the report of one run; p_stale says whether the run's inputs changed since
CREATE FUNCTION public.tfai_recon_report_of(p_company uuid, p_run uuid, p_stale boolean) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_recon_run;
  acct public.tfai_account;
  snap public.tfai_ledger_snapshot;
  v_func text;
  v_foreign boolean;
  it record;
  v_part bigint;
  v_expl bigint := 0;
  v_open bigint := 0;           -- the unexplained parts of the items
  v_unexpl bigint;
  v_reasons text[] := '{}';
  v_unvalued jsonb := '[]'::jsonb;
  v_xd jsonb := '[]'::jsonb;    -- exchange differences
  v_xd_total bigint := 0;
  v_fxlines jsonb := '[]'::jsonb;
  v_state text;
  v_rule jsonb;
  v_trans jsonb;
  v_exp int;
  v_fexp int;
  v_cmp text;
  v_me date;
  v_from date;
  v_gaps jsonb;
  v_exc jsonb;
  v_ids jsonb;
  v_open_items jsonb;
  v_unconf jsonb;
BEGIN
  SELECT * INTO r FROM public.tfai_recon_run WHERE company_id = p_company AND id = p_run;
  SELECT * INTO acct FROM public.tfai_account WHERE company_id = p_company AND id = r.account_id;
  SELECT * INTO snap FROM public.tfai_ledger_snapshot WHERE company_id = p_company AND id = r.snapshot_id;
  v_func := coalesce(r.input ->> 'functional_currency', 'CAD');
  v_cmp := coalesce(r.input ->> 'comparison_currency', v_func);  -- R1B-REV-002
  v_foreign := acct.currency <> v_cmp;  -- the statement balance is not in the comparison currency: item by item
  v_me := (r.month + interval '1 month')::date - 1;
  FOR it IN SELECT i.*, public.tfai_recon_item_state(i.company_id, i.id, i.class) AS st
              FROM public.tfai_recon_item i WHERE i.company_id = p_company AND i.run_id = p_run ORDER BY i.item_no LOOP
    IF it.evidence ? 'fx' THEN
      v_fxlines := v_fxlines || (SELECT jsonb_agg(f || jsonb_build_object('item_id', it.id))
                                   FROM jsonb_array_elements(it.evidence -> 'fx') f);
    END IF;
    IF it.currency <> v_cmp THEN  -- a line or row without a value in the comparison currency (R1B-REV-002)
      v_unvalued := v_unvalued || jsonb_build_object('item_id', it.id, 'class', it.class, 'currency', it.currency,
                                                     'amount', public.tfai_minor_decimal(
                                                       CASE WHEN it.class = 'LEDGER_ONLY' THEN -it.ledger_minor
                                                            ELSE it.bank_minor END, it.currency));
      CONTINUE;
    END IF;
    IF it.class = 'MATCHED_TOLERANCE' AND it.reason_class = 'FX_ROUNDING' THEN
      v_xd := v_xd || jsonb_build_object('item_id', it.id, 'state', it.st, 'difference_minor', it.difference_minor,
                                         'difference', public.tfai_minor_decimal(it.difference_minor, it.currency));
      v_xd_total := v_xd_total + it.difference_minor;
    END IF;
    v_part := CASE
      WHEN it.st = 'REJECTED' THEN 0
      WHEN it.st IN ('DISPOSITIONED', 'PAIRED') OR it.evidence ? 'resolved_later' THEN it.bank_minor - it.ledger_in_minor
      WHEN it.class = 'LEDGER_ONLY' THEN 0
      WHEN it.class = 'MATCH_DIFFERENCE' OR (it.class = 'MATCHED_TOLERANCE' AND it.st <> 'CONFIRMED')
        THEN it.bank_minor - it.ledger_in_minor - it.difference_minor
      ELSE it.bank_minor - it.ledger_in_minor END;
    v_expl := v_expl + v_part;
    v_open := v_open + (it.bank_minor - it.ledger_in_minor - v_part);
  END LOOP;
  IF v_foreign THEN
    v_unexpl := v_open;
    -- the statement closing in the functional currency at the confirmed rate rule of the month end, for information
    SELECT x INTO v_rule FROM jsonb_array_elements(coalesce(
             (SELECT q.fx_rates FROM public.tfai_recon_rules q WHERE q.company_id = p_company
               AND q.version_no = r.rules_version), '[]'::jsonb)) x
     WHERE x ->> 'currency' = acct.currency AND (x ->> 'rate_date')::date <= (r.month + interval '1 month - 1 day')::date
     ORDER BY (x ->> 'rate_date')::date DESC LIMIT 1;
    IF v_rule IS NOT NULL AND r.statement_closing_minor IS NOT NULL THEN
      SELECT exponent INTO v_exp FROM public.tfai_currency WHERE code = acct.currency;
      SELECT exponent INTO v_fexp FROM public.tfai_currency WHERE code = v_func;
      v_trans := jsonb_build_object('rate', v_rule ->> 'rate', 'rate_date', v_rule ->> 'rate_date',
                                    'source', v_rule ->> 'source',
                                    'closing', public.tfai_minor_decimal(round(r.statement_closing_minor
                                      * (v_rule ->> 'rate')::numeric * power(10::numeric, v_fexp - v_exp))::bigint, v_func));
    END IF;
  ELSIF r.statement_closing_minor IS NOT NULL AND r.ledger_balance_minor IS NOT NULL THEN
    v_unexpl := (r.statement_closing_minor - r.ledger_balance_minor) - v_expl;
  END IF;
  IF r.statement_closing_minor IS NULL THEN v_reasons := v_reasons || 'STATEMENT_BALANCE_UNAVAILABLE'::text; END IF;
  IF NOT v_foreign AND r.ledger_balance_minor IS NULL THEN v_reasons := v_reasons || 'LEDGER_BALANCE_UNAVAILABLE'::text; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(v_unvalued) u WHERE u ->> 'class' <> 'LEDGER_ONLY') THEN
    v_reasons := v_reasons || 'FX_UNVALUED_LINES'::text;
  END IF;
  IF r.input ->> 'ledger_currency_state' = 'UNSUPPORTED' THEN
    v_reasons := v_reasons || 'LEDGER_CURRENCY_UNSUPPORTED'::text;
  ELSIF r.input ->> 'ledger_currency_state' = 'MIXED'
        OR EXISTS (SELECT 1 FROM jsonb_array_elements(v_unvalued) u WHERE u ->> 'class' = 'LEDGER_ONLY') THEN
    v_reasons := v_reasons || 'LEDGER_CURRENCY_MIXED'::text;
  END IF;
  -- R1B-REV-001: the statements of the month (the run's statements whose period meets the month)
  SELECT min(s.period_start) INTO v_from FROM public.tfai_statement s
   WHERE s.company_id = p_company AND s.id = ANY (r.statement_ids);
  SELECT coalesce(jsonb_agg(to_char(d, 'YYYY-MM-DD') ORDER BY d), '[]') INTO v_gaps
    FROM generate_series(greatest(r.month, coalesce(v_from, r.month)), v_me, interval '1 day') g(d)
   WHERE NOT EXISTS (SELECT 1 FROM public.tfai_statement s WHERE s.company_id = p_company AND s.id = ANY (r.statement_ids)
                        AND g.d::date BETWEEN s.period_start AND s.period_end);
  IF jsonb_array_length(v_gaps) > 0 THEN v_reasons := v_reasons || 'STATEMENT_COVERAGE_GAP'::text; END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_statement s WHERE s.company_id = p_company AND s.id = ANY (r.statement_ids)
                AND s.period_start <= v_me AND s.period_end >= r.month AND s.balance_state <> 'BALANCED') THEN
    v_reasons := v_reasons || 'STATEMENT_BALANCE_MISMATCH'::text;
  END IF;
  IF EXISTS (SELECT 1 FROM (SELECT s.period_start, s.period_end, s.opening_minor, s.closing_minor,
                                   lag(s.closing_minor) OVER (ORDER BY s.period_start, s.imported_at, s.id) prev_close,
                                   lag(s.period_end) OVER (ORDER BY s.period_start, s.imported_at, s.id) prev_end
                              FROM public.tfai_statement s WHERE s.company_id = p_company AND s.id = ANY (r.statement_ids)) q
              WHERE q.period_start <= v_me AND q.period_end >= r.month AND q.prev_end >= r.month - 1
                AND q.prev_close <> q.opening_minor) THEN
    v_reasons := v_reasons || 'STATEMENT_CONTINUITY'::text;
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('exception_id', e.id, 'code', e.code, 'subject_type', e.subject_type,
                                               'subject_id', e.subject_id, 'statement_id', s.id, 'source_id', s.source_id,
                                               'status', public.tfai_exc_status(p_company, e.id, e.status))
                            ORDER BY e.raised_at, e.id), '[]')
    INTO v_exc
    FROM public.tfai_statement s
    JOIN public.tfai_exception e ON e.company_id = s.company_id AND e.status = 'OPEN'
     AND e.code IN ('BALANCE_MISMATCH', 'CONTINUITY_GAP', 'STATEMENT_CHANGED', 'STATEMENT_OVERLAP')
     AND ((e.subject_type = 'STATEMENT' AND e.subject_id = s.id) OR (e.subject_type = 'SOURCE' AND e.subject_id = s.source_id))
   WHERE s.company_id = p_company AND s.id = ANY (r.statement_ids) AND s.period_start <= v_me AND s.period_end >= r.month;
  IF jsonb_array_length(v_exc) > 0 THEN v_reasons := v_reasons || 'STATEMENT_EXCEPTIONS'::text; END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_statement s JOIN public.tfai_source_record n
                ON n.company_id = s.company_id AND n.related_source_id = s.source_id AND n.identity_state = 'CHANGED'
              WHERE s.company_id = p_company AND s.id = ANY (r.statement_ids) AND s.period_start <= v_me
                AND s.period_end >= r.month) THEN
    v_reasons := v_reasons || 'STATEMENT_SUPERSEDED'::text;
  END IF;
  SELECT coalesce(jsonb_agg(i.id ORDER BY i.item_no), '[]') INTO v_unconf FROM public.tfai_recon_item i
   WHERE i.company_id = p_company AND i.run_id = p_run
     AND public.tfai_recon_item_state(i.company_id, i.id, i.class) = 'PROPOSED';
  IF jsonb_array_length(v_unconf) > 0 THEN v_reasons := v_reasons || 'UNCONFIRMED_MATCHES'::text; END IF;
  SELECT coalesce(jsonb_agg(i.id ORDER BY i.item_no), '[]') INTO v_open_items FROM public.tfai_recon_item i
   WHERE i.company_id = p_company AND i.run_id = p_run AND i.class IN ('BANK_ONLY', 'LEDGER_ONLY', 'MATCH_DIFFERENCE')
     AND NOT i.evidence ? 'resolved_later' AND public.tfai_recon_item_state(i.company_id, i.id, i.class) = 'OPEN';
  IF jsonb_array_length(v_open_items) > 0 THEN v_reasons := v_reasons || 'OPEN_ITEMS'::text; END IF;
  IF v_unexpl IS NOT NULL AND v_unexpl <> 0 THEN v_reasons := v_reasons || 'UNEXPLAINED_DIFFERENCE'::text; END IF;
  v_state := CASE WHEN p_stale THEN 'STALE' WHEN cardinality(v_reasons) = 0 AND v_unexpl = 0 THEN 'COMPLETE'
                  ELSE 'INCOMPLETE' END;
  RETURN jsonb_build_object(
    'account_id', r.account_id, 'month', to_char(r.month, 'YYYY-MM'), 'account_currency', acct.currency,
    'functional_currency', v_func, 'run_id', r.id, 'run_no', r.run_no, 'run_at', r.created_at,
    'state', v_state, 'exportable_as_final', v_state = 'COMPLETE', 'reasons', to_jsonb(v_reasons),
    'comparison_currency', v_cmp,
    'gates', jsonb_build_object('coverage_gap_days', v_gaps, 'statement_exceptions', v_exc,
                                'unconfirmed_matches', v_unconf, 'open_items', v_open_items,
                                'held_imports', (SELECT coalesce(jsonb_agg(jsonb_build_object('exception_id', e.id,
                                                   'source_id', e.subject_id) ORDER BY e.raised_at, e.id), '[]')
                                                   FROM public.tfai_exception e WHERE e.company_id = p_company
                                                    AND e.code = 'INCOMPLETE_STATEMENT' AND e.status = 'OPEN')),
    'statement', jsonb_build_object('closing', public.tfai_minor_decimal(r.statement_closing_minor, acct.currency),
                                    'closing_minor', r.statement_closing_minor, 'currency', acct.currency,
                                    'statement_ids', to_jsonb(r.statement_ids)),
    'ledger', jsonb_build_object('account_code', r.ledger_account_code,
                                 'balance', public.tfai_minor_decimal(r.ledger_balance_minor, v_cmp),
                                 'currency', v_cmp,
                                 'balance_minor', r.ledger_balance_minor, 'balance_state', r.ledger_balance_state,
                                 'snapshot_id', r.snapshot_id, 'as_of', snap.as_of,
                                 'age_days', current_date - snap.as_of::date),
    'balance_difference', CASE WHEN NOT v_foreign THEN public.tfai_minor_decimal(
                            r.statement_closing_minor - r.ledger_balance_minor, v_cmp) END,
    'classes', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                   'class', q.class, 'currency', q.currency, 'count', q.n,
                   'bank', public.tfai_minor_decimal(q.b, q.currency), 'ledger', public.tfai_minor_decimal(q.l, q.currency),
                   'difference', public.tfai_minor_decimal(q.d, q.currency)) ORDER BY q.class, q.currency), '[]')
                  FROM (SELECT i.class, i.currency, count(*) n, sum(i.bank_minor)::bigint b, sum(i.ledger_minor)::bigint l,
                               sum(i.difference_minor)::bigint d
                          FROM public.tfai_recon_item i WHERE i.company_id = p_company AND i.run_id = p_run
                         GROUP BY i.class, i.currency) q),
    'timing_differences', public.tfai_recon_report_items(p_company, p_run, 'TIMING_DIFFERENCE'),
    'bank_only', public.tfai_recon_report_items(p_company, p_run, 'BANK_ONLY'),
    'ledger_only', public.tfai_recon_report_items(p_company, p_run, 'LEDGER_ONLY'),
    'outstanding_prior', (SELECT coalesce(jsonb_agg(public.tfai_recon_item_json(i.company_id, i.id) ORDER BY i.item_no), '[]')
                            FROM public.tfai_recon_item i WHERE i.company_id = p_company AND i.run_id = p_run
                             AND i.evidence ? 'outstanding'),
    'resolved_later', (SELECT coalesce(jsonb_agg(public.tfai_recon_item_json(i.company_id, i.id) ORDER BY i.item_no), '[]')
                         FROM public.tfai_recon_item i WHERE i.company_id = p_company AND i.run_id = p_run
                          AND i.evidence ? 'resolved_later'),
    'match_differences', public.tfai_recon_report_items(p_company, p_run, 'MATCH_DIFFERENCE'),
    'tolerance_matches', public.tfai_recon_report_items(p_company, p_run, 'MATCHED_TOLERANCE'),
    'fx', jsonb_build_object('lines', v_fxlines, 'exchange_differences', v_xd,
                             'exchange_difference', public.tfai_minor_decimal(v_xd_total, v_func),
                             'unvalued', v_unvalued, 'statement_translation', v_trans),
    'explained', public.tfai_minor_decimal(v_expl, v_cmp),
    'unexplained', public.tfai_minor_decimal(v_unexpl, v_cmp), 'unexplained_minor', v_unexpl,
    'correction_requests', '[]'::jsonb, 'correction_requests_delivered_by', 'WP-06');
END
$fn$;

CREATE FUNCTION public.tfai_recon_report_items(p_company uuid, p_run uuid, p_class text) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(public.tfai_recon_item_json(i.company_id, i.id) ORDER BY i.item_no), '[]')
    FROM public.tfai_recon_item i WHERE i.company_id = p_company AND i.run_id = p_run AND i.class = p_class
$fn$;

-- whether the inputs of a run changed since: the inputs recomputed now give another hash (or cannot be read)
CREATE FUNCTION public.tfai_recon_run_stale(p_company uuid, p_run uuid) RETURNS boolean
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_recon_run;
BEGIN
  SELECT * INTO r FROM public.tfai_recon_run WHERE company_id = p_company AND id = p_run;
  BEGIN
    RETURN public.tfai_recon_input_sha(public.tfai_recon_inputs(p_company, r.account_id, r.month)) <> r.input_sha256;
  EXCEPTION WHEN OTHERS THEN
    RETURN true;  -- the account is no longer mapped, or no snapshot covers the month: the run is out of date
  END;
END
$fn$;

-- the state of one account and month for the close checklist: NO_RUN, STALE, INCOMPLETE or COMPLETE
CREATE FUNCTION public.tfai_recon_month_state(p_company uuid, p_account uuid, p_month date) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_recon_run := public.tfai_recon_latest(p_company, p_account, p_month);
  rep jsonb;
BEGIN
  IF r.id IS NULL THEN
    RETURN jsonb_build_object('month', to_char(p_month, 'YYYY-MM'), 'state', 'NO_RUN', 'run_id', NULL,
                              'unexplained', NULL);
  END IF;
  rep := public.tfai_recon_report_of(p_company, r.id, public.tfai_recon_run_stale(p_company, r.id));
  RETURN jsonb_build_object('month', to_char(p_month, 'YYYY-MM'), 'state', rep ->> 'state', 'run_id', r.id,
                            'unexplained', rep -> 'unexplained');
END
$fn$;

CREATE FUNCTION public.tfai_recon_report_do(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_acct uuid := public.tfai_uuid(p ->> 'account_id');
  v_month date;
  r public.tfai_recon_run;
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  IF coalesce(p ->> 'month', '') !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'month'));
  END IF;
  v_month := (p ->> 'month' || '-01')::date;
  PERFORM 1 FROM public.tfai_account WHERE company_id = p_company AND id = v_acct;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  r := public.tfai_recon_latest(p_company, v_acct, v_month);
  IF r.id IS NULL THEN  -- no reconciliation_run for the account and month yet
    PERFORM public.tfai_refuse('E-RECON-NONE', jsonb_build_object('field', 'month'));
  END IF;
  RETURN public.tfai_recon_report_of(p_company, r.id, public.tfai_recon_run_stale(p_company, r.id))
         || jsonb_build_object('items', (public.tfai_recon_run_json(p_company, r.id)) -> 'items');
END
$fn$;

CREATE FUNCTION public.tfai_tool_reconciliation_report(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_recon_report_do(public.tfai_ctx_company_id(), p);
END
$fn$;

-- the close checklist: WP-04's, with each account's RECONCILIATION item filled from the reconciliation reports of
-- the months of its dates; an item blocked by an open statement check stays blocked
ALTER FUNCTION public.tfai_close_checklist(uuid, public.tfai_fiscal_period, date, date)
  RENAME TO tfai_close_checklist_wp04;

CREATE FUNCTION public.tfai_recon_close_item(p_company uuid, p_item jsonb, p_from date, p_to date) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH m AS (SELECT public.tfai_recon_month_state(p_company, public.tfai_uuid(p_item ->> 'account_id'), d::date) AS s
               FROM generate_series(date_trunc('month', p_from), p_to, interval '1 month') d),
       a AS (SELECT coalesce(jsonb_agg(m.s ORDER BY m.s ->> 'month'), '[]'::jsonb) AS months,
                    bool_and(m.s ->> 'state' = 'COMPLETE') AS done FROM m)
  SELECT p_item || jsonb_build_object(
           'state', CASE WHEN p_item ->> 'state' = 'BLOCKED' THEN 'BLOCKED' WHEN a.done THEN 'SATISFIED'
                         ELSE 'UNSATISFIED' END,
           'detail', CASE WHEN p_item ->> 'state' = 'BLOCKED' THEN p_item ->> 'detail' WHEN a.done THEN NULL
                          ELSE 'NOT_RECONCILED' END,
           'delivered_by', NULL,
           'evidence', (p_item -> 'evidence') || jsonb_build_object('months', a.months))
    FROM a
$fn$;

CREATE FUNCTION public.tfai_close_checklist(p_company uuid, per public.tfai_fiscal_period, p_from date, p_to date)
  RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(CASE WHEN i ->> 'item' = 'RECONCILIATION'
                                 THEN public.tfai_recon_close_item(p_company, i, p_from, p_to) ELSE i END ORDER BY o),
                  '[]'::jsonb)
    FROM jsonb_array_elements(public.tfai_close_checklist_wp04(p_company, per, p_from, p_to)) WITH ORDINALITY t(i, o)
$fn$;

REVOKE ALL ON FUNCTION public.tfai_recon_report_of(uuid, uuid, boolean), public.tfai_recon_report_items(uuid, uuid, text),
  public.tfai_recon_run_stale(uuid, uuid), public.tfai_recon_month_state(uuid, uuid, date),
  public.tfai_recon_report_do(uuid, jsonb), public.tfai_tool_reconciliation_report(jsonb),
  public.tfai_recon_close_item(uuid, jsonb, date, date),
  public.tfai_close_checklist(uuid, public.tfai_fiscal_period, date, date) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_recon_report_do(uuid, jsonb), public.tfai_tool_reconciliation_report(jsonb)
  TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- ---------------------------------------------------------------------------- 2. tool catalogue
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('reconciliation_report', 'tfai_tool_reconciliation_report', 'DENY_RECON_REPORT', NULL, NULL, true,
   'IMPORT_SOURCES', false, true, '{account_id,month}',
   'The reconciliation report of one bank or card account for one month (YYYY-MM) from its latest reconciliation '
   || 'run: statement closing, ledger balance with its snapshot date and age, counts and amounts per result class, '
   || 'timing differences, bank-only and ledger-only items, the foreign-currency section and the unexplained '
   || 'difference; COMPLETE only at 0.00 with every line valued, STALE when the inputs changed since the run.');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 26;
UPDATE public.tfai_instance SET schema_head = 26;
