-- WP-06 increment F, K3: the as-of, age and coverage of every ledger figure (FSD 1.0 Part B FU-18 §21; LED-006,
-- NFR-021; decision TFAI-DEC-R1B-001).
--
--   ledger basis             one object for the ledger export a figure comes from, the same everywhere:
--                              {source: LEDGER_EXPORT, snapshot_id, form, ledger_identity, as_of, age_days,
--                               coverage: {from, to, basis}}                         for a journal export (R0 snapshot)
--                              {source: LEDGER_REPORT, report_id, kind, account_code, as_of, age_days,
--                               coverage: {from, to, basis}}                         for a report export (WP-04, WP-06 A)
--                            age_days is the Ontario calendar day (tfai_today) less the as-of day. A report export
--                            with a period (GL detail) has coverage basis EXPORT_HEADER or DECLARED; one at a single
--                            date (trial balance, aging, chart of accounts) has no from, to = as-of, basis
--                            POINT_IN_TIME; a key without a value is left out
--   check                    tfai_ledger_basis_check(basis, where): an output whose ledger basis lacks the export, the
--                            as-of, the age or the coverage is refused with E-TRACE-MISSING (field = where,
--                            rule = LED-006); nothing incomplete reaches the caller. R1B-REV-010: a range (any basis
--                            but POINT_IN_TIME) needs both endpoints, from and to
--   outputs                  each output that shows a ledger figure takes the basis of its export, checked:
--                              reconciliation report (ledger block; as_of and age_days from the basis)
--                              reconciliation run (top level)
--                              close checklist, reconciliation item (R1B-REV-010): each month's unexplained amount
--                              with the basis of its run's export
--                              opening baseline as opening_baseline_get shows it (each row with a trial-balance
--                              figure; the stored rows the evaluation compares stay unchanged; R1B-REV-010: a row with
--                              a ledger amount but no trial balance is refused, a row without a ledger amount has
--                              no basis)
--                              ledger compare (old and new snapshot)
--                              ledger report as the tools show it (report import, snapshot status, chart-of-accounts
--                              map; age_days from the basis)
--                              ledger correction request history (each state observed in a compare: its new snapshot)
--                              R0 snapshot as the tools show it (snapshot_get, readback_list)
--                              R0 readback results (each names its snapshot_id and basis)
--                            each is the earlier function renamed (suffix of the packet that made it) and a wrapper
--                            under the old name, so every caller gets the basis without a change of its own; the
--                            opening baseline tool is patched at one anchor to show the rows with their basis
--
-- Executed by tfai_migrator; functions owned by tfai_svc. No table, no tool, nothing deleted. Schema head 33.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------------------- 1. the basis and its check
CREATE FUNCTION public.tfai_ledger_basis_snapshot(s public.tfai_ledger_snapshot) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN s.id IS NOT NULL THEN jsonb_build_object(
    'source', 'LEDGER_EXPORT', 'snapshot_id', s.id, 'form', s.form, 'ledger_identity', s.ledger_identity,
    'as_of', s.as_of, 'age_days', public.tfai_today() - (s.as_of AT TIME ZONE 'America/Toronto')::date,
    'coverage', jsonb_build_object('from', s.period_start, 'to', s.period_end, 'basis', s.coverage_basis)) END
$fn$;

CREATE FUNCTION public.tfai_ledger_basis_report(r public.tfai_ledger_report) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN r.id IS NOT NULL THEN jsonb_strip_nulls(jsonb_build_object(
    'source', 'LEDGER_REPORT', 'report_id', r.id, 'kind', r.kind, 'account_code', r.account_code,
    'as_of', r.as_of, 'age_days', public.tfai_today() - r.as_of,
    'coverage', CASE WHEN r.coverage_from IS NOT NULL
                     THEN jsonb_build_object('from', r.coverage_from, 'to', coalesce(r.coverage_to, r.as_of),
                                             'basis', coalesce(r.asof_basis, 'DECLARED'))
                     ELSE jsonb_build_object('to', r.as_of, 'basis', 'POINT_IN_TIME') END)) END
$fn$;

CREATE FUNCTION public.tfai_ledger_basis_of_snapshot(p_company uuid, p_snapshot uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_ledger_basis_snapshot(s) FROM public.tfai_ledger_snapshot s
   WHERE s.company_id = p_company AND s.id = p_snapshot
$fn$;

CREATE FUNCTION public.tfai_ledger_basis_of_report(p_company uuid, p_report uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_ledger_basis_report(r) FROM public.tfai_ledger_report r
   WHERE r.company_id = p_company AND r.id = p_report
$fn$;

-- LED-006 / NFR-021: a ledger figure is shown only with its export, as-of, age and coverage
CREATE FUNCTION public.tfai_ledger_basis_check(p_basis jsonb, p_where text) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF p_basis IS NULL OR jsonb_typeof(p_basis) <> 'object'
     OR coalesce(p_basis ->> 'snapshot_id', p_basis ->> 'report_id') IS NULL
     OR p_basis ->> 'as_of' IS NULL OR p_basis ->> 'age_days' IS NULL
     OR jsonb_typeof(p_basis -> 'coverage') IS DISTINCT FROM 'object'
     OR p_basis -> 'coverage' ->> 'to' IS NULL OR p_basis -> 'coverage' ->> 'basis' IS NULL
     OR (p_basis -> 'coverage' ->> 'basis' <> 'POINT_IN_TIME' AND p_basis -> 'coverage' ->> 'from' IS NULL) THEN
    PERFORM public.tfai_refuse('E-TRACE-MISSING', jsonb_build_object('field', p_where, 'rule', 'LED-006'));
  END IF;
  RETURN p_basis;
END
$fn$;

-- ---------------------------------------------------------------------------- 2. the outputs
-- the reconciliation report (WP-05): the ledger block's as-of and age come from the basis
ALTER FUNCTION public.tfai_recon_report_of(uuid, uuid, boolean) RENAME TO tfai_recon_report_of_wp05;
CREATE FUNCTION public.tfai_recon_report_of(p_company uuid, p_run uuid, p_stale boolean) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v jsonb := public.tfai_recon_report_of_wp05(p_company, p_run, p_stale);
  b jsonb;
BEGIN
  IF v IS NULL THEN RETURN v; END IF;
  b := public.tfai_ledger_basis_check(public.tfai_ledger_basis_of_snapshot(p_company,
         public.tfai_uuid(v -> 'ledger' ->> 'snapshot_id')), 'reconciliation_report.ledger');
  RETURN jsonb_set(v, '{ledger}', (v -> 'ledger')
    || jsonb_build_object('as_of', b -> 'as_of', 'age_days', b -> 'age_days', 'ledger_basis', b));
END
$fn$;

-- the reconciliation run (WP-05)
ALTER FUNCTION public.tfai_recon_run_json(uuid, uuid) RENAME TO tfai_recon_run_json_wp05;
CREATE FUNCTION public.tfai_recon_run_json(p_company uuid, p_run uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT v || jsonb_build_object('ledger_basis', public.tfai_ledger_basis_check(
                public.tfai_ledger_basis_of_snapshot(p_company, public.tfai_uuid(v ->> 'snapshot_id')),
                'reconciliation_run'))
    FROM (SELECT public.tfai_recon_run_json_wp05(p_company, p_run) AS v) q
   WHERE v IS NOT NULL
$fn$;

-- the close checklist's reconciliation item (WP-05): a month's unexplained amount is a ledger-derived figure, shown with
-- the basis of the export its run compared (R1B-REV-010); a month without a run shows no figure
ALTER FUNCTION public.tfai_recon_month_state(uuid, uuid, date) RENAME TO tfai_recon_month_state_wp05;
CREATE FUNCTION public.tfai_recon_month_state(p_company uuid, p_account uuid, p_month date) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN v ->> 'run_id' IS NULL THEN v
              ELSE v || jsonb_build_object('ledger_basis', public.tfai_ledger_basis_check(
                     (SELECT public.tfai_ledger_basis_of_snapshot(r.company_id, r.snapshot_id) FROM public.tfai_recon_run r
                       WHERE r.company_id = p_company AND r.id = public.tfai_uuid(v ->> 'run_id')),
                     'close_checklist.reconciliation.' || (v ->> 'month'))) END
    FROM (SELECT public.tfai_recon_month_state_wp05(p_company, p_account, p_month) AS v) q
$fn$;

-- the opening baseline (WP-04) as opening_baseline_get shows it: each row with a trial-balance figure. The stored
-- rows (tfai_opening_baseline_rows) stay as they are: the evaluation compares them with a new computation
CREATE FUNCTION public.tfai_opening_baseline_rows_shown(p_company uuid, p_period uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  -- R1B-REV-010: a ledger amount is shown only with its trial balance (a missing report id is refused by the check);
  -- a row without a ledger amount (absent from the trial balance) shows no figure and so no basis
  SELECT coalesce(jsonb_agg(CASE WHEN nullif(x -> 'ledger_opening_minor', 'null'::jsonb) IS NULL
                                      AND x ->> 'ledger_report_id' IS NULL THEN x
                                 ELSE x || jsonb_build_object('ledger_basis', public.tfai_ledger_basis_check(
                                        public.tfai_ledger_basis_of_report(p_company,
                                          public.tfai_uuid(x ->> 'ledger_report_id')),
                                        'opening_baseline.rows.' || (x ->> 'account_code'))) END ORDER BY o),
                  '[]'::jsonb)
    FROM jsonb_array_elements(public.tfai_opening_baseline_rows(p_company, p_period)) WITH ORDINALITY t(x, o)
$fn$;

DO $do$
DECLARE
  a text := $a$'rows', public.tfai_opening_baseline_rows(p_company, per.id),$a$;
  b text := $a$'rows', public.tfai_opening_baseline_rows_shown(p_company, per.id),$a$;
  d text := pg_get_functiondef('public.tfai_opening_baseline_get_do(uuid, jsonb)'::regprocedure);
BEGIN
  IF (length(d) - length(replace(d, a, ''))) / length(a) <> 1 THEN
    RAISE EXCEPTION 'wp06_basis: anchor not found once in tfai_opening_baseline_get_do';
  END IF;
  EXECUTE replace(d, a, b);
END
$do$;

-- the ledger compare (WP-06 C): both snapshots
ALTER FUNCTION public.tfai_ledger_compare_json(public.tfai_ledger_compare, text) RENAME TO tfai_ledger_compare_json_wp06c;
CREATE FUNCTION public.tfai_ledger_compare_json(c public.tfai_ledger_compare, p_outcome text) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v jsonb := public.tfai_ledger_compare_json_wp06c(c, p_outcome);
  k text;
  b jsonb;
BEGIN
  FOREACH k IN ARRAY ARRAY['old_snapshot', 'new_snapshot'] LOOP
    b := public.tfai_ledger_basis_check(public.tfai_ledger_basis_of_snapshot(c.company_id,
           CASE k WHEN 'old_snapshot' THEN c.old_snapshot_id ELSE c.new_snapshot_id END), 'ledger_compare.' || k);
    v := jsonb_set(v, ARRAY[k], coalesce(v -> k, '{}'::jsonb)
           || jsonb_build_object('as_of', b -> 'as_of', 'age_days', b -> 'age_days', 'ledger_basis', b));
  END LOOP;
  RETURN v;
END
$fn$;

-- a ledger report as the tools show it (WP-06 A): report import, snapshot status, chart-of-accounts map
ALTER FUNCTION public.tfai_ledger_report_json(public.tfai_ledger_report) RENAME TO tfai_ledger_report_json_wp06a;
CREATE FUNCTION public.tfai_ledger_report_json(r public.tfai_ledger_report) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN r.id IS NULL THEN public.tfai_ledger_report_json_wp06a(r)  -- no report: no figure
              ELSE public.tfai_ledger_report_json_wp06a(r) || jsonb_build_object('age_days', b -> 'age_days',
                                                                                'ledger_basis', b) END
    FROM (SELECT CASE WHEN r.id IS NOT NULL
                      THEN public.tfai_ledger_basis_check(public.tfai_ledger_basis_report(r), 'ledger_report') END AS b) q
$fn$;

-- a ledger correction request (WP-06 D): each state observed in a compare names the export it was observed in
ALTER FUNCTION public.tfai_ledger_change_json(public.tfai_ledger_change_request) RENAME TO tfai_ledger_change_json_wp06d;
CREATE FUNCTION public.tfai_ledger_change_json(c public.tfai_ledger_change_request) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN v ? 'history' THEN jsonb_set(v, '{history}', (
           SELECT coalesce(jsonb_agg(CASE WHEN h ->> 'compare_id' IS NULL THEN h
                    ELSE h || jsonb_build_object('ledger_basis', public.tfai_ledger_basis_check(
                           (SELECT public.tfai_ledger_basis_of_snapshot(m.company_id, m.new_snapshot_id)
                              FROM public.tfai_ledger_compare m
                             WHERE m.company_id = c.company_id AND m.id = public.tfai_uuid(h ->> 'compare_id')),
                           'ledger_change_request.history.' || (h ->> 'version_no'))) END ORDER BY o), '[]'::jsonb)
             FROM jsonb_array_elements(v -> 'history') WITH ORDINALITY t(h, o)))
         ELSE v END
    FROM (SELECT public.tfai_ledger_change_json_wp06d(c) AS v) q
$fn$;

-- an R0 snapshot as the tools show it (snapshot_get, readback_list)
ALTER FUNCTION public.tfai_snapshot_json(public.tfai_ledger_snapshot) RENAME TO tfai_snapshot_json_r0;
CREATE FUNCTION public.tfai_snapshot_json(s public.tfai_ledger_snapshot) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN s.id IS NULL THEN public.tfai_snapshot_json_r0(s)
              ELSE public.tfai_snapshot_json_r0(s) || jsonb_build_object('age_days', b -> 'age_days',
                                                                         'coverage', b -> 'coverage', 'ledger_basis', b) END
    FROM (SELECT CASE WHEN s.id IS NOT NULL
                      THEN public.tfai_ledger_basis_check(public.tfai_ledger_basis_snapshot(s), 'snapshot') END AS b) q
$fn$;

-- R0 readback results: each names the snapshot it was evaluated against, with the basis
ALTER FUNCTION public.tfai_readback_run(uuid) RENAME TO tfai_readback_run_r0;
CREATE FUNCTION public.tfai_readback_run(p_snapshot uuid) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v jsonb := public.tfai_readback_run_r0(p_snapshot);
  b jsonb;
BEGIN
  IF jsonb_array_length(v) = 0 THEN RETURN v; END IF;
  b := public.tfai_ledger_basis_check((SELECT public.tfai_ledger_basis_snapshot(s) FROM public.tfai_ledger_snapshot s
                                        WHERE s.id = p_snapshot), 'readbacks');
  RETURN (SELECT jsonb_agg(x || jsonb_build_object('snapshot_id', p_snapshot, 'ledger_basis', b) ORDER BY o)
            FROM jsonb_array_elements(v) WITH ORDINALITY t(x, o));
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_ledger_basis_snapshot(public.tfai_ledger_snapshot),
  public.tfai_ledger_basis_report(public.tfai_ledger_report), public.tfai_ledger_basis_of_snapshot(uuid, uuid),
  public.tfai_ledger_basis_of_report(uuid, uuid), public.tfai_ledger_basis_check(jsonb, text),
  public.tfai_recon_report_of(uuid, uuid, boolean), public.tfai_recon_run_json(uuid, uuid),
  public.tfai_recon_month_state(uuid, uuid, date), public.tfai_opening_baseline_rows_shown(uuid, uuid), public.tfai_ledger_compare_json(public.tfai_ledger_compare, text),
  public.tfai_ledger_report_json(public.tfai_ledger_report),
  public.tfai_ledger_change_json(public.tfai_ledger_change_request),
  public.tfai_snapshot_json(public.tfai_ledger_snapshot), public.tfai_readback_run(uuid) FROM PUBLIC;
-- the R0 snapshot tools are invoker functions of tfai_app (b07): the snapshot and readback chain stays callable
GRANT EXECUTE ON FUNCTION public.tfai_ledger_basis_snapshot(public.tfai_ledger_snapshot),
  public.tfai_ledger_basis_check(jsonb, text), public.tfai_snapshot_json(public.tfai_ledger_snapshot),
  public.tfai_readback_run(uuid) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 33;
UPDATE public.tfai_instance SET schema_head = 33;
