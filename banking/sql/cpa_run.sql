-- WP-16 (FU-74 to FU-78): what is worked out for the CPA: the trial balance by GIFI code, capital cost allowance, the figures of the T2 draft,
-- the comparison with the filed return, instalments, slips, and the steps of a package.
-- ---------------------------------------------------------------------------- 1. trial balance by GIFI code (FU-74)
CREATE FUNCTION public.tfai_tax_side(p_gifi text, p_type text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN p_gifi ~ '^[0-9]{4}$' THEN CASE WHEN p_gifi::int BETWEEN 1000 AND 2599 THEN 'ASSET' WHEN p_gifi::int BETWEEN 2600 AND 3499 THEN 'LIABILITY' WHEN p_gifi::int BETWEEN 3500 AND 3849 THEN 'EQUITY'
                WHEN p_gifi::int BETWEEN 7000 AND 8299 THEN 'REVENUE' WHEN p_gifi::int BETWEEN 8300 AND 9368 THEN 'EXPENSE' WHEN p_gifi::int BETWEEN 9370 AND 9899 THEN 'FARMING' WHEN p_gifi::int BETWEEN 9970 AND 9999 THEN 'TAX' ELSE 'UNKNOWN' END
              WHEN p_type ~* '\m(expenses?|cost of)\M' THEN 'EXPENSE' WHEN p_type ~* '\m(income|revenues?|sales|gains?)\M' THEN 'REVENUE' WHEN p_type ~* '\m(liabilit\w+|payables?|credit cards?|loans? payable)\M' THEN 'LIABILITY'
              WHEN p_type ~* '\m(equity|retained|share capital)\M' THEN 'EQUITY' WHEN p_type ~* '\m(assets?|cash|bank|receivables?|inventory|equipment|property)\M' THEN 'ASSET' ELSE 'UNKNOWN' END
$fn$;

-- rows: every account of the export with the entries of the CPA that the ledger does not hold yet; balance = debit less credit after them
CREATE FUNCTION public.tfai_tax_tb(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH r AS (SELECT x.* FROM public.tfai_ledger_report x WHERE x.company_id = p_company AND x.kind = 'TRIAL_BALANCE' AND x.as_of BETWEEN per.start_date AND per.end_date ORDER BY x.as_of DESC, x.seq DESC LIMIT 1),
  chart AS MATERIALIZED (SELECT DISTINCT ON (lower(m.account_code)) m.* FROM public.tfai_coa_map(p_company) m ORDER BY lower(m.account_code), m.line_no),
  adj AS (
    SELECT coalesce((SELECT c.account_code FROM chart c WHERE lower(c.account_code) = lower(btrim(l ->> 'account')) OR lower(c.account_name) = lower(btrim(l ->> 'account')) ORDER BY lower(c.account_code) = lower(btrim(l ->> 'account')) DESC LIMIT 1), btrim(l ->> 'account')) AS account,
           sum(coalesce((l ->> 'debit_minor')::bigint, 0) - coalesce((l ->> 'credit_minor')::bigint, 0))::bigint AS amount
      FROM public.tfai_cpa_adjustment a CROSS JOIN LATERAL jsonb_array_elements(a.lines) l
     WHERE a.company_id = p_company AND a.period_id = per.id AND a.kind = 'BOOK' AND public.tfai_cpa_adjustment_state_of(a) = 'IDENTIFIED' GROUP BY 1),
  tb AS (SELECT btrim(l.account_code) AS account, max(l.account_name) AS name, sum(l.debit_minor)::bigint AS debit, sum(l.credit_minor)::bigint AS credit, min(l.line_no) AS n
           FROM r JOIN public.tfai_ledger_report_line l ON l.company_id = p_company AND l.report_id = r.id GROUP BY 1),
  q AS (
    SELECT coalesce(tb.account, adj.account) AS account, coalesce(nullif(tb.name, ''), c.account_name, '') AS name, coalesce(c.account_type, '') AS type, c.gifi_code AS gifi, c.gifi_basis AS basis,
           coalesce(tb.debit, 0) AS debit, coalesce(tb.credit, 0) AS credit, coalesce(adj.amount, 0) AS adjusted, coalesce(tb.n, 100000) AS n
      FROM tb FULL JOIN adj ON lower(adj.account) = lower(tb.account) LEFT JOIN chart c ON lower(c.account_code) = lower(coalesce(tb.account, adj.account)) WHERE EXISTS (SELECT 1 FROM r))
  SELECT jsonb_build_object('state', CASE WHEN r.id IS NULL THEN 'NO_TRIAL_BALANCE' WHEN r.as_of <> per.end_date THEN 'TB_OTHER_DAY' ELSE 'OK' END, 'day', r.as_of, 'source_id', r.source_id, 'report_id', r.id,
    'rows', (SELECT coalesce(jsonb_agg(jsonb_build_object('account', q.account, 'name', q.name, 'type', q.type, 'gifi', q.gifi, 'basis', q.basis, 'debit', q.debit, 'credit', q.credit, 'adjusted', q.adjusted, 'balance', q.debit - q.credit + q.adjusted,
               'side', public.tfai_tax_side(q.gifi, q.type)) ORDER BY q.n, q.account), '[]'::jsonb) FROM q),
    'debit', (SELECT coalesce(sum(q.debit), 0)::bigint FROM q), 'credit', (SELECT coalesce(sum(q.credit), 0)::bigint FROM q))
    FROM (SELECT 1) one LEFT JOIN r ON true
$fn$;

-- the totals of Schedules 100 and 125; amounts stand as the forms show them (revenue, liabilities and equity positive when in credit)
CREATE FUNCTION public.tfai_tax_totals(tb jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('assets', q.a, 'liabilities', -q.l, 'equity', -q.e, 'revenue', -q.r, 'expenses', q.x, 'tax', q.t, 'farming', -q.f, 'net', -(q.r + q.x + q.t + q.f), 'difference', q.a + q.l + q.e + q.r + q.x + q.t + q.f, 'unknown', q.u)
    FROM (SELECT coalesce(sum(b) FILTER (WHERE s = 'ASSET'), 0)::bigint a, coalesce(sum(b) FILTER (WHERE s = 'LIABILITY'), 0)::bigint l, coalesce(sum(b) FILTER (WHERE s = 'EQUITY'), 0)::bigint e, coalesce(sum(b) FILTER (WHERE s = 'REVENUE'), 0)::bigint r,
                 coalesce(sum(b) FILTER (WHERE s = 'EXPENSE'), 0)::bigint x, coalesce(sum(b) FILTER (WHERE s = 'TAX'), 0)::bigint t, coalesce(sum(b) FILTER (WHERE s = 'FARMING'), 0)::bigint f, coalesce(sum(b) FILTER (WHERE s = 'UNKNOWN'), 0)::bigint u
            FROM (SELECT (z ->> 'balance')::bigint AS b, z ->> 'side' AS s FROM jsonb_array_elements(tb -> 'rows') z) w) q
$fn$;

-- the balance of a list of GIFI codes, debit less credit
CREATE FUNCTION public.tfai_tax_gifi(tb jsonb, p_codes text[]) RETURNS bigint
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT coalesce(sum((z ->> 'balance')::bigint), 0)::bigint FROM jsonb_array_elements(tb -> 'rows') z WHERE z ->> 'gifi' = ANY (p_codes) $fn$;

-- the words of the new kinds on papers, in questions and in the index
CREATE FUNCTION public.tfai_tax_word(p text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE p WHEN 'ERDTOH' THEN 'Eligible RDTOH' WHEN 'NERDTOH' THEN 'Non-eligible RDTOH' WHEN 'NON_CAPITAL_LOSS' THEN 'Non-capital loss' WHEN 'NET_CAPITAL_LOSS' THEN 'Net capital loss' WHEN 'T4A_NR' THEN 'T4A-NR' WHEN 'GST_HST' THEN 'GST/HST'
    WHEN 'CONFIRMED_BY_CPA' THEN 'Confirmed by the CPA' WHEN 'FILED_BY_CPA' THEN 'Filed by the CPA' WHEN 'CPA' THEN 'CPA'
    ELSE CASE WHEN p IN ('GRIP', 'LRIP', 'CDA', 'T2', 'T4', 'T4A', 'T5', 'NR4') THEN p ELSE upper(left(p, 1)) || lower(replace(substr(p, 2), '_', ' ')) END END
$fn$;

CREATE FUNCTION public.tfai_tax_answer(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT coalesce((SELECT e.content FROM public.tfai_register_now(p_company, 'TAX_YEAR') e WHERE e.content ->> 'year_end' = per.end_date::text ORDER BY e.id DESC LIMIT 1), '{}'::jsonb) $fn$;

-- a balance that counts: the newest day up to the start of the year; confirmed by the CPA or from a filed return
CREATE FUNCTION public.tfai_tax_balance(p_company uuid, p_type text, per public.tfai_fiscal_period) RETURNS bigint
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH b AS (SELECT (e.content ->> 'day')::date AS day, (e.content ->> 'amount')::bigint AS amount FROM public.tfai_register_now(p_company, 'TAX_BALANCE') e
              WHERE e.content ->> 'type' = p_type AND e.content ->> 'status' <> 'NOT_CONFIRMED' AND (e.content ->> 'day')::date <= per.start_date)
  SELECT sum(b.amount)::bigint FROM b WHERE b.day = (SELECT max(x.day) FROM b x)
$fn$;

-- ---------------------------------------------------------------------------- 2. capital cost allowance (FU-75, Schedule 8)
CREATE FUNCTION public.tfai_cca(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  prior public.tfai_fiscal_period := public.tfai_fiscal_period_prior(p_company, per);
  v_prev jsonb := '{"lines": []}'::jsonb;
  v_year jsonb := public.tfai_tax_answer(p_company, per);
  v_days int := per.end_date - per.start_date + 1;
  v_lines jsonb := '[]'::jsonb;
  v_ask jsonb := '[]'::jsonb;
  a record;
  k record;
  z record;
  w jsonb;
  p jsonb;
  v_open bigint; v_basis text; v_bad boolean; v_older boolean;
  v_add bigint; v_aiip bigint; v_riip bigint; v_out bigint; v_left int; v_sold int;
  f_aiip numeric; f_riip numeric;
  c10 bigint; c11 bigint; c12 bigint; c13 bigint; c14 bigint; c15 bigint; c16 bigint; c17 bigint;
  v_max bigint; v_recapture bigint; v_terminal bigint; v_claim bigint; v_said text; v_cost bigint;
  v_assets jsonb;
BEGIN
  IF prior.id IS NOT NULL THEN v_prev := public.tfai_cca(p_company, prior); END IF;
  -- what cannot be counted is listed first
  FOR a IN SELECT e.item_id, e.content AS c FROM public.tfai_register_now(p_company, 'ASSET') e WHERE (e.content ->> 'acquired')::date <= per.end_date AND NOT coalesce((e.content ->> 'disposed')::date < per.start_date, false) ORDER BY e.id LOOP
    IF NOT a.c ? 'tax_class' THEN v_ask := v_ask || public.tfai_tax_point('ASSET_NO_CLASS', a.c ->> 'name', (a.c ->> 'cost')::bigint);
    ELSIF NOT EXISTS (SELECT 1 FROM public.tfai_cca_classes() y WHERE y.class = a.c ->> 'tax_class') THEN v_ask := v_ask || public.tfai_tax_point('CLASS_UNKNOWN', (a.c ->> 'name') || ', class ' || (a.c ->> 'tax_class'), (a.c ->> 'cost')::bigint);
    ELSIF NOT a.c ? 'in_service' THEN v_ask := v_ask || public.tfai_tax_point('ASSET_NO_USE_DAY', a.c ->> 'name', (a.c ->> 'cost')::bigint); END IF;
  END LOOP;
  -- one line per class, one per vehicle of class 10.1
  FOR k IN
    WITH x AS (SELECT e.content ->> 'tax_class' AS class, CASE WHEN e.content ->> 'tax_class' = '10.1' THEN '10.1/' || e.item_id ELSE e.content ->> 'tax_class' END AS key, e.content ->> 'name' AS name, (e.content ->> 'in_service')::date AS used, (e.content ->> 'disposed')::date AS gone
                 FROM public.tfai_register_now(p_company, 'ASSET') e WHERE e.content ? 'tax_class' AND e.content ? 'in_service'),
    s AS (SELECT x.key, x.class, CASE WHEN x.class = '10.1' THEN x.name END AS name FROM x WHERE x.used <= per.end_date AND NOT coalesce(x.gone < per.start_date, false)
          UNION SELECT l ->> 'key', l ->> 'class', l ->> 'vehicle' FROM jsonb_array_elements(v_prev -> 'lines') l WHERE coalesce((l ->> 'close')::bigint, 1) <> 0
          UNION SELECT e.content ->> 'class', e.content ->> 'class', NULL FROM public.tfai_register_now(p_company, 'CCA_CLASS') e WHERE e.content ->> 'year_end' = per.end_date::text
                   AND (e.content ->> 'class' <> '10.1' OR NOT EXISTS (SELECT 1 FROM x WHERE x.class = '10.1')))
    SELECT s.key, s.class, max(s.name) AS name, y.rate, y.title FROM s JOIN public.tfai_cca_classes() y ON y.class = s.class GROUP BY s.key, s.class, y.rate, y.title ORDER BY s.class::numeric, s.key
  LOOP
    v_open := NULL; v_basis := NULL; v_bad := false; v_older := false; v_add := 0; v_aiip := 0; v_riip := 0; v_out := 0; v_left := 0; v_sold := 0; f_aiip := 0; f_riip := 0; v_assets := '[]'::jsonb;
    FOR a IN SELECT e.content AS c, (e.content ->> 'in_service')::date AS used, (e.content ->> 'acquired')::date AS got, (e.content ->> 'disposed')::date AS gone FROM public.tfai_register_now(p_company, 'ASSET') e
              WHERE e.content ->> 'tax_class' = k.class AND e.content ? 'in_service' AND (k.class <> '10.1' OR '10.1/' || e.item_id = k.key) AND (e.content ->> 'in_service')::date <= per.end_date ORDER BY e.id LOOP
      IF a.used < per.start_date THEN v_older := true; END IF;
      CONTINUE WHEN a.gone < per.start_date;
      v_cost := (a.c ->> 'cost')::bigint;
      IF k.class = '10.1' THEN
        IF public.tfai_cca_ceiling(a.got) IS NULL THEN v_bad := true; v_ask := v_ask || public.tfai_tax_point('CCA_CEILING', a.c ->> 'name', NULL, a.got);
        ELSIF v_cost <= public.tfai_cca_ceiling(a.got) THEN v_bad := true; v_ask := v_ask || public.tfai_tax_point('CCA_NOT_101', a.c ->> 'name', v_cost, a.got);
        ELSE v_cost := public.tfai_cca_ceiling(a.got); END IF;
      END IF;
      IF a.used >= per.start_date AND k.rate IS NOT NULL THEN
        SELECT * INTO z FROM public.tfai_cca_rule(k.class, k.rate, a.got, a.used, a.c ->> 'how');
        v_add := v_add + v_cost;
        IF z.kind = 'AIIP' THEN v_aiip := v_aiip + v_cost; f_aiip := f_aiip + v_cost * z.factor; ELSIF z.kind = 'RIIP' THEN v_riip := v_riip + v_cost; f_riip := f_riip + v_cost * z.factor; END IF;
        IF a.c ->> 'how' IN ('CONTRIBUTION', 'RELATED_PARTY') THEN v_ask := v_ask || public.tfai_tax_point('CCA_RELATED', a.c ->> 'name', v_cost); END IF;
        IF a.got >= '2026-09-15' THEN v_ask := v_ask || public.tfai_tax_point('CCA_PROPOSED', a.c ->> 'name', v_cost, a.got); END IF;
        IF k.class = '1' THEN v_ask := v_ask || public.tfai_tax_point('CCA_CLASS_1', a.c ->> 'name', v_cost); END IF;
        v_assets := v_assets || jsonb_build_array(jsonb_build_object('name', a.c -> 'name', 'what', 'ADDED', 'day', a.used, 'acquired', a.got, 'amount', v_cost, 'rule', z.kind, 'factor', round(z.factor, 4)::text));
      END IF;
      IF a.gone <= per.end_date THEN
        v_sold := v_sold + 1;
        IF a.c ->> 'disposal' IN ('SOLD', 'TO_OWNER') AND NOT a.c ? 'proceeds' THEN v_bad := true; v_ask := v_ask || public.tfai_tax_point('CCA_PROCEEDS', a.c ->> 'name', NULL, a.gone); END IF;
        v_out := v_out + least(coalesce((a.c ->> 'proceeds')::bigint, 0), v_cost);
        v_assets := v_assets || jsonb_build_array(jsonb_build_object('name', a.c -> 'name', 'what', 'DISPOSED', 'day', a.gone, 'acquired', a.got, 'amount', least(coalesce((a.c ->> 'proceeds')::bigint, 0), v_cost), 'rule', '', 'factor', NULL));
      ELSE v_left := v_left + 1; END IF;
    END LOOP;
    -- the start: what the CPA gave, else the end of the year before, else zero when no asset is older
    SELECT e.content INTO w FROM public.tfai_register_now(p_company, 'CCA_CLASS') e WHERE e.content ->> 'year_end' = per.end_date::text AND e.content ->> 'class' = k.class ORDER BY e.id DESC LIMIT 1;
    IF k.class = '10.1' AND w IS NOT NULL AND (SELECT count(*) FROM public.tfai_register_now(p_company, 'ASSET') e WHERE e.content ->> 'tax_class' = '10.1' AND (e.content ->> 'in_service')::date <= per.end_date AND NOT coalesce((e.content ->> 'disposed')::date < per.start_date, false)) > 1 THEN
      v_ask := v_ask || public.tfai_tax_point('CCA_OPENING_SEVERAL', k.name); w := NULL;
    END IF;
    SELECT l INTO p FROM jsonb_array_elements(v_prev -> 'lines') l WHERE l ->> 'key' = k.key;
    IF w ? 'claim' AND w ->> 'basis' = 'ESTIMATE' THEN v_ask := v_ask || public.tfai_tax_point('CCA_CLAIM_ESTIMATE', 'Class ' || k.class, (w ->> 'claim')::bigint); w := w - 'claim'; END IF;
    IF w ? 'opening' AND w ->> 'basis' = 'ESTIMATE' THEN v_ask := v_ask || public.tfai_tax_point('CCA_OPENING_ESTIMATE', 'Class ' || k.class, (w ->> 'opening')::bigint); END IF;
    IF w ? 'opening' AND coalesce(w ->> 'basis', '') <> 'ESTIMATE' THEN v_open := (w ->> 'opening')::bigint; v_basis := CASE w ->> 'basis' WHEN 'FILED_RETURN' THEN 'FILED_RETURN' ELSE 'CPA' END;
    ELSIF p IS NOT NULL AND p ->> 'state' = 'OK' THEN v_open := (p ->> 'close')::bigint; v_basis := CASE p ->> 'claim_basis' WHEN 'CPA' THEN 'YEAR_BEFORE' ELSE 'YEAR_BEFORE_PROPOSED' END;
    ELSIF NOT v_older AND p IS NULL THEN v_open := 0; v_basis := 'NO_OLDER_ASSET';
    ELSE v_bad := true; IF k.rate IS NOT NULL THEN v_ask := v_ask || public.tfai_tax_point('CCA_OPENING', 'Class ' || k.class || coalesce(', ' || k.name, '')); END IF; END IF;
    IF k.rate IS NULL THEN
      v_ask := v_ask || public.tfai_tax_point('CLASS_FOR_CPA', 'Class ' || k.class || ', ' || k.title);
      -- a class of the CPA still counts with the claim the CPA gave
      v_claim := CASE WHEN v_open IS NOT NULL AND w ? 'claim' THEN (w ->> 'claim')::bigint END;
      v_lines := v_lines || jsonb_build_array(jsonb_build_object('key', k.key, 'class', k.class, 'title', k.title, 'state', 'FOR_CPA', 'open', v_open, 'open_basis', v_basis, 'claim', v_claim, 'claim_basis', CASE WHEN v_claim IS NOT NULL THEN 'CPA' END, 'assets', v_assets));
      CONTINUE;
    END IF;
    IF v_bad THEN
      v_lines := v_lines || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('key', k.key, 'class', k.class, 'title', k.title, 'vehicle', k.name, 'state', 'OPEN', 'open', v_open, 'open_basis', v_basis, 'add', v_add, 'out', v_out, 'rate', trim_scale(k.rate * 100)::text, 'assets', v_assets)));
      CONTINUE;
    END IF;
    -- the columns of the schedule (adjustments, assistance and repaid assistance are zero: the registers do not hold them)
    c10 := v_open + v_add - v_out;
    c11 := greatest(v_out - v_add + v_aiip + v_riip, 0);
    c12 := greatest(v_aiip - c11, 0);
    c13 := greatest(c11 - v_aiip, 0);
    c14 := greatest(v_riip - c13, 0);
    c15 := CASE WHEN v_aiip > 0 THEN round(c12 * f_aiip / v_aiip) ELSE 0 END;
    c16 := CASE WHEN v_riip > 0 THEN round(c14 * f_riip / v_riip) ELSE 0 END;
    c17 := round(greatest(v_add - v_aiip - v_riip - v_out, 0) / 2.0);
    v_recapture := CASE WHEN k.class <> '10.1' THEN greatest(-c10, 0) ELSE 0 END;
    v_terminal := CASE WHEN c10 > 0 AND v_left = 0 AND v_sold > 0 AND k.class NOT IN ('10.1', '14.1') THEN c10 ELSE 0 END;
    IF k.class = '10.1' AND v_sold > 0 THEN
      v_max := 0; v_ask := v_ask || public.tfai_tax_point('CCA_101_SOLD', k.name);
    ELSE
      v_max := CASE WHEN v_recapture > 0 OR v_terminal > 0 OR c10 <= 0 THEN 0
                    ELSE least(round((c10 + c15 + c16 - c17) * k.rate * CASE WHEN v_days < 365 THEN v_days / 365.0 ELSE 1 END), c10) END;
    END IF;
    v_said := CASE WHEN w ? 'claim' THEN 'CPA' WHEN v_year ->> 'cca' = 'NONE' THEN 'CPA' WHEN v_year ->> 'cca' = 'MAXIMUM' THEN 'CPA' ELSE 'PROPOSAL' END;
    v_claim := CASE WHEN w ? 'claim' THEN least((w ->> 'claim')::bigint, v_max) WHEN v_year ->> 'cca' = 'NONE' THEN 0 ELSE v_max END;
    IF (w ->> 'claim')::bigint > v_max THEN v_ask := v_ask || public.tfai_tax_point('CCA_CLAIM_ABOVE', 'Class ' || k.class, (w ->> 'claim')::bigint); END IF;
    v_lines := v_lines || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('key', k.key, 'class', k.class, 'title', k.title, 'vehicle', k.name, 'state', 'OK', 'open', v_open, 'open_basis', v_basis, 'add', v_add, 'aiip', v_aiip, 'riip', v_riip, 'out', v_out,
      'c10', c10, 'c11', c11, 'c12', c12, 'c13', c13, 'c14', c14, 'c15', c15, 'c16', c16, 'c17', c17, 'rate', trim_scale(k.rate * 100)::text, 'recapture', v_recapture, 'terminal', v_terminal, 'max', v_max, 'claim', v_claim, 'claim_basis', v_said,
      'close', CASE WHEN v_recapture > 0 OR v_terminal > 0 OR (k.class = '10.1' AND v_sold > 0) THEN 0 ELSE c10 - v_claim END, 'assets', v_assets)));
  END LOOP;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(v_lines) l WHERE l ->> 'claim_basis' = 'PROPOSAL' AND l ->> 'max' <> '0') THEN v_ask := v_ask || public.tfai_tax_point('CLAIM_PROPOSED'); END IF;
  RETURN jsonb_build_object('lines', v_lines, 'questions', v_ask, 'days', v_days, 'short', v_days < 365,
    'claim', (SELECT coalesce(sum((l ->> 'claim')::bigint), 0) FROM jsonb_array_elements(v_lines) l), 'recapture', (SELECT coalesce(sum((l ->> 'recapture')::bigint), 0) FROM jsonb_array_elements(v_lines) l),
    'terminal', (SELECT coalesce(sum((l ->> 'terminal')::bigint), 0) FROM jsonb_array_elements(v_lines) l));
END
$fn$;

-- ---------------------------------------------------------------------------- 3. gains of the year (FU-76, Schedule 6)
CREATE FUNCTION public.tfai_tax_gains(p_company uuid, per public.tfai_fiscal_period) RETURNS TABLE (kind text, name text, day date, proceeds bigint, cost bigint, gain bigint, state text)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT 'INVESTMENT', public.tfai_register_name('INVESTMENT', c), (c ->> 'sold')::date, q.p, q.k, CASE WHEN c ->> 'type' <> 'LINKED_NOTE' THEN q.p - q.k END,
         CASE WHEN c ->> 'type' = 'LINKED_NOTE' THEN 'GAIN_NOTE' WHEN q.p IS NULL OR q.k IS NULL THEN 'GAIN_NO_CAD' ELSE 'OK' END
    FROM (SELECT e.content AS c, e.id FROM public.tfai_register_now(p_company, 'INVESTMENT') e) e
    CROSS JOIN LATERAL (SELECT CASE WHEN c ->> 'currency' = 'CAD' THEN (c ->> 'proceeds')::bigint ELSE (c ->> 'proceeds_cad')::bigint END AS p,
                               coalesce((c ->> 'tax_cost')::bigint, CASE WHEN c ->> 'currency' = 'CAD' THEN (c ->> 'cost')::bigint ELSE (c ->> 'cost_cad')::bigint END) AS k) q
   WHERE (c ->> 'sold')::date BETWEEN per.start_date AND per.end_date AND c ->> 'type' IN ('SHARES', 'FUND', 'BOND', 'OTHER', 'LINKED_NOTE')
  UNION ALL
  SELECT 'ASSET', c ->> 'name', (c ->> 'disposed')::date, (c ->> 'proceeds')::bigint, (c ->> 'cost')::bigint, (c ->> 'proceeds')::bigint - (c ->> 'cost')::bigint, 'OK'
    FROM (SELECT e.content AS c FROM public.tfai_register_now(p_company, 'ASSET') e) e
   WHERE (c ->> 'disposed')::date BETWEEN per.start_date AND per.end_date AND (c ->> 'proceeds')::bigint > (c ->> 'cost')::bigint
   ORDER BY 3, 2
$fn$;

-- what the year needs from the register of dividends: paid in the year and final, by designation
CREATE FUNCTION public.tfai_tax_dividends(p_company uuid, p_from date, p_to date) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('eligible', coalesce(sum(q.a) FILTER (WHERE q.d = 'ELIGIBLE' AND q.g), 0)::bigint, 'other', coalesce(sum(q.a) FILTER (WHERE q.d = 'NOT_ELIGIBLE' AND q.g), 0)::bigint, 'open', count(*) FILTER (WHERE NOT q.g))
    FROM (SELECT (e.content ->> 'amount')::bigint AS a, e.content ->> 'designation' AS d, cardinality(public.tfai_register_dividend_gaps(e)) = 0 AS g FROM public.tfai_register_now(p_company, 'DIVIDEND') e
           WHERE coalesce(e.content ->> 'paid', e.content ->> 'declared')::date BETWEEN p_from AND p_to AND (e.content ? 'paid' OR cardinality(public.tfai_register_dividend_gaps(e)) > 0)) q
$fn$;

-- ---------------------------------------------------------------------------- 4. the figures of the T2 draft (FU-76)
CREATE FUNCTION public.tfai_tax_calc(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  y jsonb := public.tfai_tax_answer(p_company, per);
  tb jsonb := public.tfai_tax_tb(p_company, per);
  t jsonb := public.tfai_tax_totals(tb);
  cca jsonb := public.tfai_cca(p_company, per);
  dv jsonb := public.tfai_tax_dividends(p_company, per.start_date, per.end_date);
  -- the first tax year is the one of the incorporation, not the first one the system knows; without the day it is not the first
  v_first boolean := coalesce(public.tfai_iso_date((public.tfai_settings_accepted(p_company)).content #>> '{profile,F-016}') >= per.start_date, false);
  v_days int := per.end_date - per.start_date + 1;
  v_ask jsonb := '[]'::jsonb;
  v_missing jsonb := '[]'::jsonb;
  v_unsupported jsonb := '[]'::jsonb;
  v_one jsonb := '[]'::jsonb;    -- Schedule 1
  v_steps jsonb := '[]'::jsonb;  -- the tax
  g jsonb;
  r record;
  v_state text;
  v_ok boolean := tb ->> 'state' = 'OK';
  v_ccpc boolean := (y ->> 'ccpc') = 'YES';
  v_psb boolean := (y ->> 'psb') = 'YES';
  v_net bigint; v_gain bigint; v_book bigint; v_meals bigint; v_gift bigint; v_amort bigint;
  v_div bigint; v_slip bigint; v_ded bigint; v_int bigint; v_aii bigint; v_active bigint;
  v_loss bigint; v_left bigint; v_caploss bigint; v_donation bigint; v_taxable bigint; v_worked boolean := false;
  v_limit bigint; v_l_fed bigint; v_l_on bigint; v_cap bigint; v_cut numeric;
  v_sbd_base bigint := 0; v_on_base bigint := 0; v_psb_income bigint := 0; v_ref_base bigint := 0;
  rt jsonb;      -- the rates of the year
  f numeric; v_basic bigint; v_abate bigint; v_sbd bigint; v_general bigint; v_refundable bigint; v_psbtax bigint; v_part1 bigint; v_part4 bigint; v_refund bigint; v_e bigint; v_n bigint; v_on bigint; v_on_sbd bigint; v_total bigint; v_paid bigint; v_ne bigint;
BEGIN
  SELECT jsonb_object_agg(q.code, public.tfai_tax_rate(q.code, per.start_date, per.end_date)) INTO rt FROM (SELECT DISTINCT x.code FROM public.tfai_tax_rates() x) q;
  -- the trial balance and its codes
  IF NOT v_ok THEN v_ask := v_ask || public.tfai_tax_point(tb ->> 'state', NULL, NULL, (tb ->> 'day')::date); END IF;
  IF tb ->> 'debit' <> tb ->> 'credit' THEN v_ask := v_ask || public.tfai_tax_point('TB_UNEQUAL', NULL, (tb ->> 'debit')::bigint - (tb ->> 'credit')::bigint); END IF;
  v_ask := v_ask || coalesce((SELECT jsonb_agg(public.tfai_tax_point(CASE WHEN z ->> 'gifi' IS NULL THEN CASE z ->> 'side' WHEN 'UNKNOWN' THEN 'NO_TYPE' ELSE 'NO_GIFI' END WHEN z ->> 'side' = 'FARMING' THEN 'GIFI_FARMING' ELSE 'GIFI_UNKNOWN' END,
      concat_ws(' ', nullif(z ->> 'account', z ->> 'name'), z ->> 'name'), (z ->> 'balance')::bigint) ORDER BY n) FROM jsonb_array_elements(tb -> 'rows') WITH ORDINALITY q (z, n) WHERE (z ->> 'gifi' IS NULL OR z ->> 'side' IN ('FARMING', 'UNKNOWN')) AND z ->> 'balance' <> '0'), '[]'::jsonb);
  IF v_ok AND t ->> 'difference' <> '0' THEN v_ask := v_ask || public.tfai_tax_point('SHEET_UNEQUAL', NULL, (t ->> 'difference')::bigint); END IF;
  v_ask := v_ask || coalesce((SELECT jsonb_agg(public.tfai_tax_point('ADJUSTMENT_CANCELLED', coalesce(nullif(a.description, ''), a.locator), NULL, a.entry_date) ORDER BY a.entry_date, a.id) FROM public.tfai_cpa_adjustment a
      WHERE a.company_id = p_company AND a.period_id = per.id AND a.kind = 'BOOK' AND public.tfai_cpa_adjustment_state_of(a) = 'REQUEST_CANCELLED'), '[]'::jsonb) || (cca -> 'questions');

  -- gains
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.day, x.name), '[]'::jsonb), coalesce(sum(x.gain) FILTER (WHERE x.state = 'OK'), 0)::bigint INTO g, v_gain FROM public.tfai_tax_gains(p_company, per) x;
  v_ask := v_ask || coalesce((SELECT jsonb_agg(public.tfai_tax_point(x ->> 'state', x ->> 'name', NULL, (x ->> 'day')::date)) FROM jsonb_array_elements(g) x WHERE x ->> 'state' <> 'OK'), '[]'::jsonb);
  IF v_gain < 0 THEN v_ask := v_ask || public.tfai_tax_point('CAPITAL_LOSS', NULL, -v_gain); END IF;
  v_book := -public.tfai_tax_gifi(tb, '{8210,8211}');  -- a gain is positive
  IF v_book <> 0 AND g = '[]'::jsonb AND NOT EXISTS (SELECT 1 FROM public.tfai_register_now(p_company, 'ASSET') e WHERE (e.content ->> 'disposed')::date BETWEEN per.start_date AND per.end_date) THEN v_ask := v_ask || public.tfai_tax_point('BOOK_GAIN', NULL, v_book); END IF;

  -- Schedule 1
  v_amort := public.tfai_tax_gifi(tb, '{8570,8670}'); v_gift := public.tfai_tax_gifi(tb, '{8522}');
  v_meals := round(public.tfai_tax_gifi(tb, '{8523}') * 0.5);
  FOR r IN
    SELECT * FROM (VALUES
      (1, 'A', 'Net income or loss after tax and extraordinary items', (t ->> 'net')::bigint, 'Schedule 125, revenue less expenses and tax'),
      (2, '101', 'Provision for income tax, current', public.tfai_tax_gifi(tb, '{9990}'), 'GIFI 9990, added'), (3, '102', 'Provision for income tax, deferred', public.tfai_tax_gifi(tb, '{9995}'), 'GIFI 9995, added'),
      (4, '104', 'Amortization of tangible and intangible assets', v_amort, 'GIFI 8570 and 8670, added'), (5, '111', 'Loss on disposal of assets', greatest(-v_book, 0), 'GIFI 8210 and 8211, a loss is added'),
      (6, '112', 'Charitable donations', v_gift, 'GIFI 8522, added; deducted from taxable income when claimed'), (7, '121', 'Non-deductible meals and entertainment', v_meals, 'GIFI 8523, one half added'),
      (8, '107', 'Recapture of capital cost allowance', (cca ->> 'recapture')::bigint, 'Schedule 8, added'), (9, '113', 'Taxable capital gains', round(greatest(v_gain, 0) * 0.5)::bigint, 'Schedule 6, one half of the net gain'),
      (10, '401', 'Gain on disposal of assets', -greatest(v_book, 0), 'GIFI 8210 and 8211, a gain is deducted'), (11, '403', 'Capital cost allowance', -(cca ->> 'claim')::bigint, 'Schedule 8, deducted'), (12, '404', 'Terminal loss', -(cca ->> 'terminal')::bigint, 'Schedule 8, deducted')) v (n, code, label, amount, rule)
    UNION ALL
    SELECT 100 + (row_number() OVER (ORDER BY a.entry_date, a.id))::int, CASE WHEN a.amount_minor < 0 THEN '396' ELSE '296' END, left(coalesce(nullif(a.description, ''), a.locator), 200), a.amount_minor, 'Tax-only adjustment of the CPA'
      FROM public.tfai_cpa_adjustment a WHERE a.company_id = p_company AND a.period_id = per.id AND a.kind = 'TAX_ONLY' AND public.tfai_cpa_adjustment_state_of(a) <> 'WITHDRAWN'
    ORDER BY 1
  LOOP
    v_one := v_one || jsonb_build_array(jsonb_build_object('form', 'S1', 'code', r.code, 'label', r.label, 'amount', r.amount, 'rule', r.rule));
  END LOOP;
  SELECT sum((x ->> 'amount')::bigint) INTO v_net FROM jsonb_array_elements(v_one) x;
  v_one := v_one || jsonb_build_array(jsonb_build_object('form', 'T2', 'code', '300', 'label', 'Net income or loss for income tax purposes', 'amount', v_net, 'rule', 'Sum of the lines above'));
  IF v_ok AND v_net < 0 THEN v_ask := v_ask || public.tfai_tax_point('LOSS_THIS_YEAR', NULL, v_net); END IF;

  -- investment income: from the accounts that the registers know as such; dividends only as far as a T5 slip confirms them
  SELECT coalesce(-sum((z ->> 'balance')::bigint) FILTER (WHERE a.name || ' ' || a.account ~* '\mdividends?\M'), 0)::bigint, coalesce(-sum((z ->> 'balance')::bigint) FILTER (WHERE a.name || ' ' || a.account !~* '\m(dividends?|gains?)\M'), 0)::bigint INTO v_div, v_int
    FROM public.tfai_register_income_accounts(p_company) a JOIN jsonb_array_elements(tb -> 'rows') z ON lower(z ->> 'account') = lower(a.account);
  SELECT coalesce(sum(coalesce((e.content #>> '{boxes,10}')::bigint, 0) + coalesce((e.content #>> '{boxes,24}')::bigint, 0)), 0)::bigint INTO v_slip FROM public.tfai_register_now(p_company, 'SLIP') e
    WHERE e.content ->> 'type' = 'T5' AND e.content ->> 'currency' = 'CAD' AND (e.content ->> 'tax_year')::int BETWEEN extract(year FROM per.start_date) AND extract(year FROM per.end_date);
  v_ded := greatest(least(v_div, v_slip), 0);
  IF v_div > 0 AND v_slip = 0 THEN v_ask := v_ask || public.tfai_tax_point('DIVIDENDS_NO_SLIP', NULL, v_div); ELSIF v_div <> v_slip THEN v_ask := v_ask || public.tfai_tax_point('DIVIDENDS_DIFFER', NULL, v_div - v_slip); END IF;
  IF v_ded > 0 THEN v_ask := v_ask || public.tfai_tax_point('PART_IV_PRIVATE', NULL, v_ded); END IF;

  -- losses and donations: what the CPA wants to use, and never more than a confirmed balance
  FOR r IN SELECT q.type, q.want, coalesce(public.tfai_tax_balance(p_company, q.type, per), 0) + q.more AS have FROM (VALUES ('NON_CAPITAL_LOSS', (y ->> 'loss_applied')::bigint, 0), ('NET_CAPITAL_LOSS', (y ->> 'capital_loss_applied')::bigint, 0), ('DONATIONS', (y ->> 'donations_claimed')::bigint, v_gift)) q (type, want, more) WHERE q.want > 0 LOOP
    IF r.want > r.have THEN v_ask := v_ask || public.tfai_tax_point('LOSS_ABOVE', public.tfai_tax_word(r.type), r.want); END IF;
  END LOOP;
  v_ask := v_ask || coalesce((SELECT jsonb_agg(public.tfai_tax_point('BALANCE_NOT_CONFIRMED', public.tfai_tax_word(e.content ->> 'type'), (e.content ->> 'amount')::bigint, (e.content ->> 'day')::date) ORDER BY e.id) FROM public.tfai_register_now(p_company, 'TAX_BALANCE') e
      WHERE e.content ->> 'status' = 'NOT_CONFIRMED' AND (e.content ->> 'day')::date <= per.end_date), '[]'::jsonb);
  v_caploss := least(coalesce((y ->> 'capital_loss_applied')::bigint, 0), coalesce(public.tfai_tax_balance(p_company, 'NET_CAPITAL_LOSS', per), 0), round(greatest(v_gain, 0) * 0.5)::bigint);
  v_donation := least(coalesce((y ->> 'donations_claimed')::bigint, 0), coalesce(public.tfai_tax_balance(p_company, 'DONATIONS', per), 0) + v_gift);
  IF v_donation > greatest(v_net, 0) * 0.75 THEN
    v_ask := v_ask || public.tfai_tax_point('DONATION_LIMIT', NULL, v_donation); v_donation := floor(greatest(v_net, 0) * 0.75);
  END IF;
  -- a loss of another year is used up to the income that is left; the rest stays for the CPA to carry
  v_left := greatest(v_net - v_donation - v_ded, 0);
  IF v_caploss > v_left THEN v_ask := v_ask || public.tfai_tax_point('LOSS_ABOVE_INCOME', public.tfai_tax_word('NET_CAPITAL_LOSS'), v_caploss - v_left); v_caploss := v_left; END IF;
  v_left := v_left - v_caploss;
  v_loss := least(coalesce((y ->> 'loss_applied')::bigint, 0), coalesce(public.tfai_tax_balance(p_company, 'NON_CAPITAL_LOSS', per), 0));
  IF v_loss > v_left THEN v_ask := v_ask || public.tfai_tax_point('LOSS_ABOVE_INCOME', public.tfai_tax_word('NON_CAPITAL_LOSS'), v_loss - v_left); v_loss := v_left; END IF;
  v_taxable := greatest(v_net - v_donation - v_ded - v_loss - v_caploss, 0);
  -- a dividend that is not deducted stays investment income; a capital loss of another year lowers the investment income, never raises the active income
  v_aii := greatest(v_int + greatest(v_div - v_ded, 0) + round(greatest(v_gain, 0) * 0.5)::bigint - v_caploss, 0);
  v_active := (y ->> 'active_income')::bigint;
  IF v_active IS NULL THEN v_active := greatest(v_net - v_int - greatest(v_div, 0) - round(greatest(v_gain, 0) * 0.5)::bigint, 0); v_worked := v_active > 0; END IF;
  v_active := greatest(v_active, 0);

  -- dividends paid
  v_ne := public.tfai_tax_balance(p_company, 'GRIP', per);
  IF (dv ->> 'eligible')::bigint > coalesce(v_ne, 0) AND (dv ->> 'eligible')::bigint > 0 THEN v_ask := v_ask || public.tfai_tax_point('EXCESS_DIVIDEND', NULL, (dv ->> 'eligible')::bigint - coalesce(v_ne, 0)); END IF;
  IF (dv ->> 'open')::int > 0 THEN v_ask := v_ask || public.tfai_tax_point('DIVIDEND_OPEN'); END IF;

  -- may the tax be shown?
  IF per.start_date < '2022-04-07' OR per.end_date > '2027-12-31' THEN v_unsupported := v_unsupported || public.tfai_tax_point('DAYS_OUTSIDE', per.start_date || ' to ' || per.end_date); END IF;
  IF y ->> 'establishments' = 'OTHER' THEN v_unsupported := v_unsupported || public.tfai_tax_point('OTHER_PROVINCE'); END IF;
  SELECT coalesce(jsonb_agg(public.tfai_tax_point(q.code) ORDER BY q.n), '[]'::jsonb) INTO v_missing FROM (VALUES
      (1, 'NEED_CCPC', NOT y ? 'ccpc'), (2, 'NEED_ASSOCIATED', NOT y ? 'associated'), (3, 'NEED_PSB', NOT y ? 'psb'), (4, 'NEED_ESTABLISHMENTS', NOT y ? 'establishments'), (5, 'NEED_AAII', NOT y ? 'aaii' AND coalesce(y ->> 'ccpc', 'YES') = 'YES' AND NOT (v_first AND coalesce(y ->> 'associated', 'NO') = 'NO')),
      (6, 'NEED_LIMIT', y ->> 'associated' = 'YES' AND NOT y ? 'business_limit' AND coalesce(y ->> 'ccpc', 'YES') = 'YES'),
      (7, 'NEED_CAPITAL', NOT y ? 'taxable_capital' AND coalesce(y ->> 'ccpc', 'YES') = 'YES' AND (y ->> 'associated' = 'YES' OR (t ->> 'assets')::bigint >= 1000000000))) q (n, code, bad) WHERE q.bad;
  v_state := CASE WHEN NOT v_ok THEN 'NO_TRIAL_BALANCE' WHEN v_unsupported <> '[]'::jsonb THEN 'UNSUPPORTED' WHEN v_missing <> '[]'::jsonb THEN 'CPA_CONFIRMATION_REQUIRED' ELSE 'CALCULATED' END;

  IF v_state = 'CALCULATED' THEN
    IF v_worked THEN v_ask := v_ask || public.tfai_tax_point('ACTIVE_WORKED_OUT', NULL, v_active); END IF;
    -- the business limit: by days for a year under 51 weeks, then the larger of the two reductions; Ontario follows the capital only
    f := CASE WHEN v_days < 357 THEN v_days / 365.0 ELSE 1 END;
    v_limit := round(coalesce((y ->> 'business_limit')::bigint, (rt ->> 'LIMIT')::numeric * 100) * f);
    v_cap := coalesce((y ->> 'taxable_capital')::bigint, 0);
    v_cut := least(greatest(v_cap / 100.0 - (rt ->> 'CAPITAL_FROM')::numeric, 0) / ((rt ->> 'CAPITAL_TO')::numeric - (rt ->> 'CAPITAL_FROM')::numeric), 1);
    v_l_on := round(v_limit * (1 - v_cut));
    v_l_fed := round(v_limit * greatest(1 - greatest(v_cut, greatest(coalesce((y ->> 'aaii')::bigint, 0) / 100.0 - (rt ->> 'PASSIVE_FROM')::numeric, 0) / ((rt ->> 'PASSIVE_TO')::numeric - (rt ->> 'PASSIVE_FROM')::numeric)), 0));
    IF v_psb THEN v_psb_income := least(v_active, v_taxable);
    ELSIF v_ccpc THEN v_sbd_base := least(v_active, v_taxable, v_l_fed); v_on_base := least(v_active, v_taxable, v_l_on); END IF;
    IF v_ccpc THEN v_ref_base := least(v_aii, greatest(v_taxable - v_sbd_base, 0)); END IF;
    v_basic := round(v_taxable * (rt ->> 'FED_BASIC')::numeric); v_abate := round(v_taxable * (rt ->> 'FED_ABATEMENT')::numeric); v_sbd := round(v_sbd_base * (rt ->> 'FED_SMALL')::numeric);
    v_general := round(greatest(v_taxable - v_sbd_base - v_ref_base - v_psb_income, 0) * (rt ->> 'FED_GENERAL')::numeric);
    v_refundable := round(v_ref_base * (rt ->> 'FED_REFUNDABLE')::numeric); v_psbtax := round(v_psb_income * (rt ->> 'FED_PSB')::numeric);
    v_part1 := v_basic + v_refundable + v_psbtax - v_abate - v_sbd - v_general;
    v_part4 := round(v_ded * (rt ->> 'PART_IV')::numeric);
    -- the refund rests on confirmed balances at the start; eligible dividends draw on ERDTOH, the others on NERDTOH and then on what is left
    v_e := public.tfai_tax_balance(p_company, 'ERDTOH', per); v_n := public.tfai_tax_balance(p_company, 'NERDTOH', per); f := (rt ->> 'REFUND')::numeric;
    v_refund := least(round((dv ->> 'eligible')::bigint * f), coalesce(v_e, 0));
    v_refund := v_refund + least(round((dv ->> 'other')::bigint * f), coalesce(v_n, 0) + coalesce(v_e, 0) - v_refund);
    IF (dv ->> 'eligible')::bigint + (dv ->> 'other')::bigint > 0 THEN v_ask := v_ask || public.tfai_tax_point(CASE WHEN v_e IS NULL AND v_n IS NULL THEN 'REFUND_NO_BALANCE' ELSE 'RDTOH_YEAR' END, NULL, (dv ->> 'eligible')::bigint + (dv ->> 'other')::bigint); END IF;
    v_on := round(v_taxable * (rt ->> 'ON_BASIC')::numeric);
    v_on_sbd := round(v_on_base * ((rt ->> 'ON_BASIC')::numeric - (rt ->> 'ON_SMALL')::numeric));
    v_total := v_part1 + v_part4 + v_on - v_on_sbd;
    SELECT coalesce(-sum(c.amount), 0)::bigint INTO v_paid FROM public.tfai_register_cra(p_company, 'INCOME_TAX', public.tfai_today()) c WHERE c.period_end = per.end_date AND c.what IN ('INSTALMENT', 'PAYMENT', 'REFUND');
    SELECT jsonb_agg(jsonb_build_object('form', q.form, 'code', q.code, 'label', q.label, 'amount', q.amount, 'rule', q.rule) ORDER BY q.n) INTO v_steps FROM (VALUES
      (1, 'T2', '300', 'Net income or loss for income tax purposes', v_net, 'Schedule 1'), (2, 'T2', '311', 'Donations claimed', -v_donation, 'The answer for the year, at most the confirmed balance, the donations of the year and 75% of net income'),
      (3, 'T2', '320', 'Dividends deductible', -v_ded, 'Dividends in the ledger that a T5 slip confirms'), (4, 'T2', '331', 'Non-capital losses of other years', -v_loss, 'The answer for the year, at most the confirmed balance and the income left'),
      (5, 'T2', '332', 'Net capital losses of other years', -v_caploss, 'The answer for the year, at most the confirmed balance and the taxable gain'), (6, 'T2', '360', 'Taxable income', v_taxable, 'Line 300 less the four lines, not below zero'),
      (10, 'T2', '400', 'Active business income', CASE WHEN v_ccpc THEN v_active ELSE 0 END, CASE WHEN y ? 'active_income' THEN 'Given by the CPA' ELSE 'Net income less investment income and dividends' END),
      (11, 'T2', '410', 'Business limit', CASE WHEN v_ccpc THEN v_limit ELSE 0 END, CASE WHEN y ? 'business_limit' THEN 'Given for the year' ELSE '500,000' END || CASE WHEN v_days < 357 THEN ', times ' || v_days || ' days over 365' ELSE '' END),
      (12, 'T2', '426', 'Reduced business limit', CASE WHEN v_ccpc THEN v_l_fed ELSE 0 END, 'Less the larger reduction: taxable capital from 10 to 50 million, or passive income from 50,000 to 150,000'),
      (13, 'T2', '430', 'Small business deduction', v_sbd, '19% of the least of active income, taxable income and the reduced limit'),
      (20, 'T2', '550', 'Basic federal tax', v_basic, '38% of taxable income'), (21, 'T2', '560', 'Additional tax on a personal services business', v_psbtax, '5% of that income'), (22, 'T2', '604', 'Refundable tax on investment income', v_refundable, '10 2/3% of ' || public.tfai_minor_decimal(v_ref_base, 'CAD')),
      (23, 'T2', '608', 'Federal tax abatement', -v_abate, '10% of taxable income'), (24, 'T2', '638', 'General tax reduction', -v_general, '13% of income without small business deduction, refundable tax or personal services'),
      (25, 'T2', '700', 'Part I tax', v_part1, 'Lines 550, 560 and 604 less 430, 608 and 638'), (26, 'T2', '712', 'Part IV tax', v_part4, '38 1/3% of the dividends of line 320'),
      (30, 'S5', '270', 'Ontario basic income tax', v_on, '11.5% of taxable income'), (31, 'S5', '402', 'Ontario small business deduction', -v_on_sbd, trim_scale(round(((rt ->> 'ON_BASIC')::numeric - (rt ->> 'ON_SMALL')::numeric) * 100, 4)) || '% of ' || public.tfai_minor_decimal(v_on_base, 'CAD')
         || CASE WHEN per.start_date <= '2026-06-30' AND per.end_date > '2026-06-30' THEN ', the rate weighted by days before and after 2026-07-01' ELSE '' END),
      (32, 'T2', '760', 'Ontario tax', v_on - v_on_sbd, 'Schedule 5'), (33, 'T2', '770', 'Total tax payable', v_total, 'Lines 700, 712 and 760'), (34, 'T2', '784', 'Dividend refund', -v_refund, '38 1/3% of taxable dividends paid, at most the confirmed RDTOH'),
      (35, 'T2', '840', 'Instalments and payments', -v_paid, 'Register of the CRA account for this tax year'), (36, 'T2', 'B', 'Balance: owed, or refund with a minus', v_total - v_refund - v_paid, 'Lines 770, 784 and 840')) q (n, form, code, label, amount, rule);
  END IF;
  RETURN jsonb_build_object('state', v_state, 'missing', v_missing, 'unsupported', v_unsupported, 'answers', y, 'tb', tb, 'totals', t, 'sch1', v_one, 'net_income', CASE WHEN v_ok THEN v_net END, 'gains', g, 'net_gain', v_gain, 'cca', cca,
    'steps', v_steps, 'dividends', dv, 'investment_income', v_aii, 'tax_expense', (t ->> 'tax')::bigint, 'sbd', v_sbd, 'sbd_base', v_sbd_base, 'taxable', CASE WHEN v_state = 'CALCULATED' THEN v_taxable END,
    'federal', v_part1 + v_part4, 'ontario', v_on - v_on_sbd, 'first_year', v_first, 'days', v_days, 'questions', v_ask);
END
$fn$;

-- ---------------------------------------------------------------------------- 5. what applies, and the comparison with the return (FU-76)
CREATE FUNCTION public.tfai_tax_applies(p_company uuid, per public.tfai_fiscal_period, x jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH f AS (
    SELECT x -> 'answers' AS y, x -> 'tb' AS tb, x -> 'totals' AS t, x ->> 'state' = 'CALCULATED' AS calc, (x #>> '{dividends,eligible}')::bigint AS de, (x #>> '{dividends,other}')::bigint AS dn, (x #>> '{dividends,open}')::int AS dopen,
           EXISTS (SELECT 1 FROM jsonb_array_elements(x -> 'questions') q WHERE q ->> 'code' IN ('DIVIDENDS_NO_SLIP', 'DIVIDENDS_DIFFER')) AS din,
           EXISTS (SELECT 1 FROM jsonb_array_elements(x -> 'questions') q WHERE q ->> 'code' = 'BOOK_GAIN') AS bookgain,
           EXISTS (SELECT 1 FROM jsonb_array_elements(x #> '{cca,questions}') q WHERE q ->> 'code' IN ('ASSET_NO_USE_DAY', 'ASSET_NO_CLASS', 'CLASS_UNKNOWN', 'CCA_OPENING')) AS ccaopen,
           (SELECT count(*) FROM public.tfai_register_now(p_company, 'ASSOCIATE') e WHERE e.content ->> 'relation' = 'ASSOCIATED') AS ass, (SELECT count(*) FROM public.tfai_register_now(p_company, 'SHAREHOLDER')) AS sh,
           (SELECT count(*) FROM public.tfai_register_now(p_company, 'SHAREHOLDER') e WHERE (e.content ->> 'percent')::numeric >= 10) AS sh10, (SELECT count(*) FROM public.tfai_register_now(p_company, 'SHAREHOLDER') e WHERE NOT e.content ? 'percent') AS shno,
           (SELECT count(*) FROM public.tfai_register_movements(p_company, per.end_date) m WHERE m.day >= per.start_date) AS moves,
           public.tfai_tax_gifi(x -> 'tb', '{8522}') AS gift, public.tfai_tax_balance(p_company, 'DONATIONS', per) AS bgift, public.tfai_tax_balance(p_company, 'NON_CAPITAL_LOSS', per) AS bloss, public.tfai_tax_balance(p_company, 'NET_CAPITAL_LOSS', per) AS bcap,
           public.tfai_tax_balance(p_company, 'GRIP', per) AS grip, (x ->> 'net_income')::bigint AS net, (x ->> 'investment_income')::bigint AS aii),
  r AS (SELECT v.* FROM f CROSS JOIN LATERAL (VALUES
    (1, '1', 'Net income for income tax purposes', 'APPLICABLE', 'Every return with a difference between the books and the tax rules.'),
    (2, '2', 'Charitable donations and gifts', CASE WHEN f.gift <> 0 OR coalesce(f.bgift, 0) > 0 OR coalesce((f.y ->> 'donations_claimed')::bigint, 0) > 0 THEN 'APPLICABLE' ELSE 'NOT_APPLICABLE' END,
       CASE WHEN f.gift <> 0 THEN 'The ledger shows donations.' WHEN coalesce(f.bgift, 0) > 0 THEN 'Donations of earlier years are carried forward.' WHEN coalesce((f.y ->> 'donations_claimed')::bigint, 0) > 0 THEN 'Donations are claimed.' ELSE 'No donation in the ledger (GIFI 8522), claimed or carried forward.' END),
    (3, '3', 'Dividends received, taxable dividends paid, Part IV tax', CASE WHEN f.de + f.dn > 0 OR f.din OR EXISTS (SELECT 1 FROM jsonb_array_elements(x -> 'steps') s WHERE s ->> 'code' = '320' AND s ->> 'amount' <> '0') THEN 'APPLICABLE' WHEN f.dopen > 0 THEN 'UNCERTAIN' ELSE 'NOT_APPLICABLE' END,
       CASE WHEN f.de + f.dn > 0 THEN 'Taxable dividends were paid.' WHEN f.dopen > 0 THEN 'A dividend is not final.' WHEN f.din THEN 'The ledger or a T5 slip shows dividends received.' WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(x -> 'steps') s WHERE s ->> 'code' = '320' AND s ->> 'amount' <> '0') THEN 'Dividends were received.' ELSE 'No dividend received or paid.' END),
    (4, '4', 'Loss continuity and application', CASE WHEN f.net < 0 OR (x ->> 'net_gain')::bigint < 0 OR coalesce(f.bloss, 0) > 0 OR coalesce(f.bcap, 0) > 0 THEN 'APPLICABLE' ELSE 'NOT_APPLICABLE' END,
       CASE WHEN f.net < 0 THEN 'The year ends with a loss.' WHEN (x ->> 'net_gain')::bigint < 0 THEN 'The year has a net capital loss.' WHEN coalesce(f.bloss, 0) > 0 OR coalesce(f.bcap, 0) > 0 THEN 'A confirmed loss of earlier years is carried forward.' ELSE 'No loss of this year and no confirmed loss of earlier years.' END),
    (5, '5', 'Tax calculation supplementary, corporations', CASE f.y ->> 'establishments' WHEN 'ONTARIO' THEN 'APPLICABLE' WHEN 'OTHER' THEN 'APPLICABLE' ELSE 'UNCERTAIN' END,
       CASE f.y ->> 'establishments' WHEN 'ONTARIO' THEN 'Ontario basic tax and small business deduction are entered on lines 270 and 402.' WHEN 'OTHER' THEN 'Income is allocated between provinces.' ELSE 'The answer on establishments is missing.' END),
    (6, '6', 'Summary of dispositions of capital property', CASE WHEN x -> 'gains' <> '[]'::jsonb THEN 'APPLICABLE' WHEN f.bookgain THEN 'UNCERTAIN' ELSE 'NOT_APPLICABLE' END,
       CASE WHEN x -> 'gains' <> '[]'::jsonb THEN 'The registers show a disposal.' WHEN f.bookgain THEN 'The ledger shows a gain or loss that the registers do not explain.' ELSE 'No disposal with a gain or loss in the registers.' END),
    (7, '7', 'Aggregate investment income and active business income', CASE WHEN f.y ->> 'ccpc' = 'NO' OR coalesce(f.aii, 0) = 0 THEN 'NOT_APPLICABLE' WHEN f.y ->> 'ccpc' = 'YES' THEN 'APPLICABLE' ELSE 'UNCERTAIN' END,
       CASE WHEN f.y ->> 'ccpc' = 'NO' THEN 'The company was not a Canadian-controlled private corporation all year.' WHEN coalesce(f.aii, 0) = 0 THEN 'No investment income.' WHEN f.y ->> 'ccpc' = 'YES' THEN 'Investment income of a Canadian-controlled private corporation.' ELSE 'The answer on the kind of corporation is missing.' END),
    (8, '8', 'Capital cost allowance', CASE WHEN x #> '{cca,lines}' <> '[]'::jsonb THEN 'APPLICABLE' WHEN f.ccaopen THEN 'UNCERTAIN' ELSE 'NOT_APPLICABLE' END,
       CASE WHEN x #> '{cca,lines}' <> '[]'::jsonb THEN 'Depreciable property is in the register.' WHEN f.ccaopen THEN 'An asset has no tax class or no day of first use.' ELSE 'No depreciable property in the register.' END),
    (9, '9', 'Related and associated corporations', CASE WHEN f.y ->> 'associated' = 'YES' OR f.ass > 0 OR EXISTS (SELECT 1 FROM public.tfai_register_now(p_company, 'ASSOCIATE')) THEN 'APPLICABLE' WHEN f.y ->> 'associated' = 'NO' THEN 'NOT_APPLICABLE' ELSE 'UNCERTAIN' END,
       CASE WHEN f.y ->> 'associated' = 'YES' THEN 'An associated corporation is stated for the year.' WHEN EXISTS (SELECT 1 FROM public.tfai_register_now(p_company, 'ASSOCIATE')) THEN 'A related or associated corporation is in the register.' WHEN f.y ->> 'associated' = 'NO' THEN 'No associated corporation, by the answer for the year.' ELSE 'The answer on associated corporations is missing.' END),
    (11, '11', 'Transactions with shareholders, officers or employees', CASE WHEN f.moves > 0 OR f.sh = 0 THEN 'UNCERTAIN' ELSE 'NOT_APPLICABLE' END,
       CASE WHEN f.moves > 0 THEN 'The shareholder accounts moved in the year. The CPA decides which movements are reported.' WHEN f.sh = 0 THEN 'No shareholder is in the register.' ELSE 'No movement on the shareholder accounts.' END),
    (23, '23', 'Agreement among associated corporations on the business limit', CASE f.y ->> 'associated' WHEN 'YES' THEN 'APPLICABLE' WHEN 'NO' THEN 'NOT_APPLICABLE' ELSE 'UNCERTAIN' END,
       CASE f.y ->> 'associated' WHEN 'YES' THEN 'The business limit is shared with an associated corporation.' WHEN 'NO' THEN 'No associated corporation, by the answer for the year.' ELSE 'The answer on associated corporations is missing.' END),
    (50, '50', 'Shareholder information', CASE WHEN f.sh10 > 0 THEN 'APPLICABLE' ELSE 'UNCERTAIN' END, CASE WHEN f.sh10 > 0 THEN f.sh10 || ' shareholder(s) with 10% or more.' WHEN f.sh = 0 THEN 'No shareholder is in the register.' ELSE 'The share in percent is missing.' END),
    (53, '53', 'General rate income pool (GRIP)', CASE WHEN f.y ->> 'ccpc' = 'NO' THEN 'NOT_APPLICABLE' WHEN f.de > 0 OR coalesce(f.grip, 0) > 0 THEN 'APPLICABLE' WHEN f.calc AND (x ->> 'taxable')::bigint > (x ->> 'sbd_base')::bigint + coalesce(f.aii, 0) THEN 'APPLICABLE' WHEN f.dopen > 0 OR NOT f.calc THEN 'UNCERTAIN' ELSE 'NOT_APPLICABLE' END,
       CASE WHEN f.y ->> 'ccpc' = 'NO' THEN 'Only for a Canadian-controlled private corporation.' WHEN f.de > 0 THEN 'An eligible dividend was paid.' WHEN coalesce(f.grip, 0) > 0 THEN 'A GRIP balance is carried forward.' WHEN f.calc AND (x ->> 'taxable')::bigint > (x ->> 'sbd_base')::bigint + coalesce(f.aii, 0) THEN 'Income taxed at the general rate changes the GRIP.'
            WHEN f.dopen > 0 THEN 'A dividend is not final.' WHEN NOT f.calc THEN 'The tax of the year is not worked out.' ELSE 'No eligible dividend, no GRIP balance and no income at the general rate.' END),
    (55, '55', 'Part III.1 tax on excessive eligible dividend designations', CASE WHEN f.de + f.dn > 0 THEN 'APPLICABLE' WHEN f.dopen > 0 THEN 'UNCERTAIN' ELSE 'NOT_APPLICABLE' END, CASE WHEN f.de + f.dn > 0 THEN 'A taxable dividend was paid.' WHEN f.dopen > 0 THEN 'A dividend is not final.' ELSE 'No taxable dividend was paid.' END),
    (100, '100', 'Balance sheet information', 'APPLICABLE', 'Every return.'), (125, '125', 'Income statement information', 'APPLICABLE', 'Every return.'), (141, '141', 'General index of financial information, additional information', 'APPLICABLE', 'Every return. The CPA answers its questions on the financial statements.'),
    (500, '500', 'Ontario corporation tax calculation', CASE f.y ->> 'establishments' WHEN 'ONTARIO' THEN 'APPLICABLE' WHEN 'OTHER' THEN 'UNCERTAIN' ELSE 'UNCERTAIN' END,
       CASE f.y ->> 'establishments' WHEN 'ONTARIO' THEN 'Worksheet for lines 270 and 402 of Schedule 5. It is kept, not sent in.' WHEN 'OTHER' THEN 'It depends on the income allocated to Ontario.' ELSE 'The answer on establishments is missing.' END),
    (510, '510', 'Ontario corporate minimum tax', CASE WHEN f.y ->> 'associated' = 'NO' THEN CASE WHEN (f.t ->> 'assets')::bigint >= 5000000000 AND (f.t ->> 'revenue')::bigint >= 10000000000 THEN 'APPLICABLE' ELSE 'NOT_APPLICABLE' END ELSE 'UNCERTAIN' END,
       CASE WHEN f.y ->> 'associated' = 'NO' THEN CASE WHEN (f.t ->> 'assets')::bigint >= 5000000000 AND (f.t ->> 'revenue')::bigint >= 10000000000 THEN 'Assets of 50 million and revenue of 100 million or more.' ELSE 'Assets are below 50 million or revenue is below 100 million.' END ELSE 'The assets and revenue of associated corporations count and are not known.' END))
    v (n, schedule, title, state, why))
  SELECT jsonb_agg(jsonb_build_object('schedule', r.schedule, 'title', r.title, 'state', r.state, 'why', r.why) ORDER BY r.n) FROM r
$fn$;

-- the figures as the forms show them, for the comparison; soft: compared when a line was typed, never listed as missing
CREATE FUNCTION public.tfai_tax_figures(x jsonb) RETURNS TABLE (form text, code text, label text, amount bigint, soft boolean)
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH g AS (SELECT z ->> 'gifi' AS code, min(z ->> 'name') || CASE WHEN count(*) > 1 THEN ' and ' || count(*) - 1 || ' more' ELSE '' END AS label, sum((z ->> 'balance')::bigint * CASE WHEN z ->> 'side' IN ('LIABILITY', 'EQUITY', 'REVENUE', 'FARMING') THEN -1 ELSE 1 END)::bigint AS amount
               FROM jsonb_array_elements(x #> '{tb,rows}') z WHERE z ->> 'gifi' IS NOT NULL GROUP BY 1),
  t AS (SELECT x -> 'totals' AS t WHERE x #>> '{tb,state}' = 'OK'),
  s AS (SELECT l ->> 'form' AS form, l ->> 'code' AS code, l ->> 'label' AS label, (l ->> 'amount')::bigint * CASE WHEN l ->> 'code' IN ('311', '320', '331', '332', '608', '638', '784', '840', '402') OR (l ->> 'form' = 'S1' AND (l ->> 'code' = '396' OR l ->> 'code' BETWEEN '400' AND '499')) THEN -1 ELSE 1 END AS amount
          FROM jsonb_array_elements((x -> 'sch1') || CASE WHEN x -> 'steps' = '[]'::jsonb THEN '[]'::jsonb ELSE (SELECT jsonb_agg(e) FROM jsonb_array_elements(x -> 'steps') e WHERE e ->> 'code' <> '300') END) l WHERE l ->> 'code' ~ '^[0-9]' AND x #>> '{tb,state}' = 'OK')
  SELECT 'GIFI', g.code, g.label, g.amount, false FROM g WHERE x #>> '{tb,state}' = 'OK' AND g.code NOT IN ('2599', '3499', '3600', '3620', '3849', '8299', '9368', '9999') AND g.amount <> 0
  UNION ALL
  SELECT 'GIFI', v.code, v.label, v.amount, v.soft FROM t CROSS JOIN LATERAL (VALUES ('2599', 'Total assets', (t.t ->> 'assets')::bigint, false), ('3499', 'Total liabilities', (t.t ->> 'liabilities')::bigint, false),
      ('3600', 'Retained earnings with the result of the year', coalesce((SELECT sum(g.amount) FROM g WHERE g.code IN ('3600', '3849')), 0)::bigint + (t.t ->> 'net')::bigint, false), ('3849', 'Retained earnings, end', coalesce((SELECT sum(g.amount) FROM g WHERE g.code IN ('3600', '3849')), 0)::bigint + (t.t ->> 'net')::bigint, true),
      ('3620', 'Total shareholder equity', (t.t ->> 'equity')::bigint + (t.t ->> 'net')::bigint, false), ('8299', 'Total revenue', (t.t ->> 'revenue')::bigint, false), ('9368', 'Total expenses', (t.t ->> 'expenses')::bigint, false), ('9999', 'Net income after taxes', (t.t ->> 'net')::bigint, false)) v (code, label, amount, soft)
  UNION ALL
  SELECT s.form, s.code, min(s.label), sum(s.amount)::bigint, false FROM s GROUP BY 1, 2 HAVING sum(s.amount) <> 0 OR (s.form = 'T2' AND s.code IN ('300', '360', '700', '770'))
  UNION ALL
  SELECT 'S8', '217', 'Capital cost allowance, all classes', (x #>> '{cca,claim}')::bigint, false WHERE x #> '{cca,lines}' <> '[]'::jsonb
$fn$;

-- p_basis: FILED or ASSESSED. A line that was typed is never changed; both sides stand beside each other.
CREATE FUNCTION public.tfai_tax_compare(p_company uuid, per public.tfai_fiscal_period, x jsonb, p_basis text)
RETURNS TABLE (form text, code text, label text, stated bigint, calculated bigint, difference bigint, state text, source_id uuid, day date)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH f AS (SELECT e.content ->> 'form' AS form, e.content ->> 'code' AS code, (e.content ->> 'amount')::bigint AS amount, e.source_id, (e.set_at AT TIME ZONE 'America/Toronto')::date AS day FROM public.tfai_register_now(p_company, 'TAX_LINE') e WHERE e.content ->> 'year_end' = per.end_date::text AND e.content ->> 'basis' = p_basis),
  c AS (SELECT * FROM public.tfai_tax_figures(x))
  SELECT coalesce(f.form, c.form), coalesce(f.code, c.code), coalesce(c.label, 'Line ' || f.code), f.amount, c.amount, CASE WHEN f.amount IS NOT NULL AND c.amount IS NOT NULL THEN f.amount - c.amount END,
         CASE WHEN f.amount IS NULL THEN 'NOT_FILED' WHEN c.amount IS NULL THEN 'NOT_CALCULATED' WHEN f.amount = c.amount THEN 'EQUAL' WHEN abs(f.amount - c.amount) <= 100 THEN 'ROUNDING' ELSE 'DIFFERENT' END, f.source_id, f.day
    FROM f FULL JOIN c ON c.form = f.form AND c.code = f.code
   WHERE f.amount IS NOT NULL OR (p_basis = 'FILED' AND NOT c.soft AND c.amount <> 0 AND EXISTS (SELECT 1 FROM f))
   ORDER BY array_position('{GIFI,S1,S8,T2,S5}'::text[], coalesce(f.form, c.form)) NULLS LAST, 1, 2
$fn$;

-- ---------------------------------------------------------------------------- 6. instalments (FU-77)
-- the tax of a year that instalments rest on: Part I (line 700) and Ontario (line 760); the assessment, else the filed return, else what is worked out here
CREATE FUNCTION public.tfai_tax_base(p_company uuid, per public.tfai_fiscal_period, x jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH l AS (SELECT e.content ->> 'basis' AS basis, max((e.content ->> 'amount')::bigint) FILTER (WHERE e.content ->> 'code' = '700') AS fed, max((e.content ->> 'amount')::bigint) FILTER (WHERE e.content ->> 'code' = '760') AS prov
               FROM public.tfai_register_now(p_company, 'TAX_LINE') e WHERE per.id IS NOT NULL AND e.content ->> 'form' = 'T2' AND e.content ->> 'year_end' = per.end_date::text GROUP BY 1),
  q AS (SELECT CASE l.basis WHEN 'ASSESSED' THEN 1 ELSE 2 END AS n, l.basis, l.fed, l.prov FROM l WHERE l.fed IS NOT NULL AND l.prov IS NOT NULL
        UNION ALL SELECT 3, 'CALCULATED', max((s ->> 'amount')::bigint) FILTER (WHERE s ->> 'code' = '700'), max((s ->> 'amount')::bigint) FILTER (WHERE s ->> 'code' = '760') FROM jsonb_array_elements(x -> 'steps') s WHERE x ->> 'state' = 'CALCULATED' HAVING count(*) > 0)
  SELECT jsonb_build_object('basis', q.basis, 'federal', q.fed, 'provincial', q.prov, 'days', per.end_date - per.start_date + 1) FROM q ORDER BY q.n LIMIT 1
$fn$;

-- the instalments of one tax year. t1, t2: the bases of the year before and of two years back; t0: the tax of the year itself, in its two parts, or only a total.
CREATE FUNCTION public.tfai_tax_schedule(p_start date, p_end date, p_first boolean, t0 jsonb, t1 jsonb, t2 jsonb, p_quarterly text) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_floor bigint := 300000;
  p_own bigint := coalesce((t0 ->> 'total')::bigint, (t0 ->> 'federal')::bigint + (t0 ->> 'provincial')::bigint);
  v_fed boolean; v_prov boolean;
  v_one bigint; v_two bigint;
  v_rows jsonb := '[]'::jsonb;
  v_basis jsonb;
  s record;
  i int; n int; m int;
  v_day date; v_nominal date;
  a bigint; b bigint; c bigint;
  sa bigint := 0; sb bigint := 0; sc bigint := 0;
BEGIN
  IF p_first THEN RETURN jsonb_build_object('start', p_start, 'end', p_end, 'required', 'NO', 'why', 'The first tax year has no instalments.'); END IF;
  IF t1 IS NULL AND p_own IS NULL THEN RETURN jsonb_build_object('start', p_start, 'end', p_end, 'required', 'UNKNOWN', 'why', 'The tax of the year before is not known.'); END IF;
  IF p_own <= v_floor THEN RETURN jsonb_build_object('start', p_start, 'end', p_end, 'required', 'NO', 'why', 'The tax expected for the year is $3,000 or less.'); END IF;
  -- the federal and the provincial part are tested one by one, each in this year and in the year before; a part that is not known counts as above
  v_fed := coalesce((t0 ->> 'federal')::bigint > v_floor, true) AND coalesce((t1 ->> 'federal')::bigint > v_floor, true);
  v_prov := coalesce((t0 ->> 'provincial')::bigint > v_floor, true) AND coalesce((t1 ->> 'provincial')::bigint > v_floor, true);
  IF NOT v_fed AND NOT v_prov THEN RETURN jsonb_build_object('start', p_start, 'end', p_end, 'required', 'NO', 'why', 'Federal and provincial tax are each $3,000 or less, in this year or the year before.'); END IF;
  IF t0 ? 'federal' THEN p_own := CASE WHEN v_fed THEN (t0 ->> 'federal')::bigint ELSE 0 END + CASE WHEN v_prov THEN (t0 ->> 'provincial')::bigint ELSE 0 END; END IF;
  v_one := CASE WHEN t1 IS NOT NULL THEN CASE WHEN v_fed THEN (t1 ->> 'federal')::bigint ELSE 0 END + CASE WHEN v_prov THEN (t1 ->> 'provincial')::bigint ELSE 0 END END;
  v_two := CASE WHEN t2 IS NOT NULL THEN CASE WHEN v_fed THEN (t2 ->> 'federal')::bigint ELSE 0 END + CASE WHEN v_prov THEN (t2 ->> 'provincial')::bigint ELSE 0 END END;
  -- a short year before counts for 365 days; under 183 days the year before it counts when it gives more
  IF (t1 ->> 'days')::int < 365 THEN
    v_one := round(v_one * 365.0 / (t1 ->> 'days')::int);
    IF (t1 ->> 'days')::int < 183 AND (t2 ->> 'days')::int > 182 THEN v_one := greatest(v_one, round(v_two * 365.0 / least((t2 ->> 'days')::int, 365))::bigint); END IF;
  END IF;
  IF (t2 ->> 'days')::int < 365 THEN v_two := round(v_two * 365.0 / (t2 ->> 'days')::int); END IF;
  FOR s IN SELECT * FROM (VALUES ('MONTHLY', 1, 12, 2), ('QUARTERLY', 3, 4, 1)) q (every, step, parts, early) WHERE q.every = 'MONTHLY' OR p_quarterly = 'YES' LOOP
    SELECT count(*) INTO n FROM generate_series(1, s.parts) g WHERE (p_start + make_interval(months => g * s.step))::date - 1 <= p_end;
    sa := 0; sb := 0; sc := 0;
    FOR i IN 1 .. n LOOP
      v_nominal := (p_start + make_interval(months => i * s.step))::date - 1; v_day := public.tfai_cra_due(v_nominal);
      a := CASE WHEN i = s.parts THEN p_own - sa ELSE round(p_own / s.parts::numeric) END;
      b := CASE WHEN i = s.parts THEN v_one - sb ELSE round(v_one / s.parts::numeric) END;
      m := s.parts - s.early;
      c := CASE WHEN i <= s.early THEN round(v_two / s.parts::numeric) WHEN i = s.parts THEN greatest(v_one - sc, 0) ELSE greatest(round((v_one - s.early * round(v_two / s.parts::numeric)) / m), 0) END;
      sa := sa + a; sb := sb + b; sc := sc + c;
      v_rows := v_rows || jsonb_build_array(jsonb_build_object('every', s.every, 'no', i, 'day', v_day, 'one', a, 'two', b, 'three', CASE WHEN v_two IS NOT NULL THEN c END));
    END LOOP;
  END LOOP;
  RETURN jsonb_build_object('start', p_start, 'end', p_end, 'required', 'YES', 'why', CASE WHEN NOT v_prov THEN 'The federal tax is above $3,000. The provincial tax is not, in this year or the year before, and is left out.' WHEN NOT v_fed THEN 'The provincial tax is above $3,000. The federal tax is not, in this year or the year before, and is left out.' WHEN t1 IS NULL THEN 'The tax expected for the year is above $3,000. The tax of the year before is not known.' ELSE 'Federal and provincial tax are each above $3,000.' END,
    'own', p_own, 'before', v_one, 'two_before', v_two, 'before_basis', t1 ->> 'basis', 'two_before_basis', t2 ->> 'basis', 'rows', v_rows);
END
$fn$;

CREATE FUNCTION public.tfai_tax_instalments(p_company uuid, per public.tfai_fiscal_period, x jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  p1 public.tfai_fiscal_period := public.tfai_fiscal_period_prior(p_company, per);
  p2 public.tfai_fiscal_period;
  t0 jsonb := public.tfai_tax_base(p_company, per, x);
  t1 jsonb; t2 jsonb; x1 jsonb;
  y jsonb := x -> 'answers';
  v_cond jsonb;
  v_quarterly text;
  v_ask jsonb := '[]'::jsonb;
  v_this jsonb; v_next jsonb;
  v_first boolean := (x ->> 'first_year')::boolean;
BEGIN
  IF p1.id IS NOT NULL THEN
    x1 := public.tfai_tax_calc(p_company, p1); t1 := public.tfai_tax_base(p_company, p1, x1);
    p2 := public.tfai_fiscal_period_prior(p_company, p1);
    IF p2.id IS NOT NULL THEN t2 := public.tfai_tax_base(p_company, p2, public.tfai_tax_calc(p_company, p2)); END IF;
  END IF;
  SELECT jsonb_agg(jsonb_build_object('name', q.name, 'state', q.state) ORDER BY q.n) INTO v_cond FROM (VALUES
    (1, 'Canadian-controlled private corporation all year', coalesce(y ->> 'ccpc', 'UNKNOWN')),
    (2, 'Small business deduction in this year or the year before', CASE WHEN (x ->> 'sbd')::bigint > 0 OR (x1 ->> 'sbd')::bigint > 0 THEN 'YES' WHEN x ->> 'state' = 'CALCULATED' AND (x1 IS NULL OR x1 ->> 'state' = 'CALCULATED') THEN 'NO' ELSE 'UNKNOWN' END),
    (3, 'Every tax account in order for twelve months', coalesce(y ->> 'compliance', 'UNKNOWN')),
    (4, 'Taxable income with associated corporations of $500,000 or less', CASE WHEN x ->> 'state' <> 'CALCULATED' THEN 'UNKNOWN' WHEN (x ->> 'taxable')::bigint > 50000000 THEN CASE WHEN (x1 ->> 'taxable')::bigint <= 50000000 AND y ->> 'associated' = 'NO' THEN 'YES' ELSE 'NO' END WHEN y ->> 'associated' = 'NO' THEN 'YES' ELSE 'UNKNOWN' END),
    (5, 'Taxable capital with associated corporations of $10 million or less', CASE WHEN y ? 'taxable_capital' THEN CASE WHEN (y ->> 'taxable_capital')::bigint <= 1000000000 THEN 'YES' ELSE 'NO' END WHEN y ->> 'associated' = 'NO' AND (x #>> '{totals,assets}')::bigint < 1000000000 THEN 'YES' ELSE 'UNKNOWN' END)) q (n, name, state);
  v_quarterly := CASE WHEN v_cond @> '[{"state": "NO"}]' THEN 'NO' WHEN v_cond @> '[{"state": "UNKNOWN"}]' THEN 'UNKNOWN' ELSE 'YES' END;
  v_this := public.tfai_tax_schedule(per.start_date, per.end_date, v_first, t0, t1, t2, v_quarterly);
  v_next := public.tfai_tax_schedule(per.end_date + 1, public.tfai_months_after(per.end_date, 12), false, CASE WHEN y ? 'next_tax' THEN jsonb_build_object('total', (y ->> 'next_tax')::bigint) END, t0, t1, v_quarterly);
  IF v_quarterly = 'UNKNOWN' AND 'YES' IN (v_this ->> 'required', v_next ->> 'required') THEN v_ask := v_ask || public.tfai_tax_point('QUARTERLY_UNKNOWN'); END IF;
  IF t0 IS NULL THEN v_ask := v_ask || public.tfai_tax_point('INSTALMENT_TAX_UNKNOWN', 'Tax year to ' || per.end_date); END IF;
  IF t1 IS NULL AND NOT v_first THEN v_ask := v_ask || public.tfai_tax_point('INSTALMENT_TAX_UNKNOWN', 'Tax year to ' || per.start_date - 1); END IF;
  RETURN jsonb_build_object('quarterly', v_quarterly, 'conditions', v_cond, 'this', v_this, 'next', v_next, 'bases', jsonb_build_array(jsonb_build_object('end', per.end_date) || coalesce(t0, '{}'::jsonb))
    || CASE WHEN p1.id IS NOT NULL THEN jsonb_build_array(jsonb_build_object('end', p1.end_date) || coalesce(t1, '{}'::jsonb)) ELSE '[]'::jsonb END || CASE WHEN p2.id IS NOT NULL THEN jsonb_build_array(jsonb_build_object('end', p2.end_date) || coalesce(t2, '{}'::jsonb)) ELSE '[]'::jsonb END, 'questions', v_ask);
END
$fn$;

-- ---------------------------------------------------------------------------- 7. information returns (FU-77)
-- the calendar years of a fiscal year: each December 31 inside it, else the year of its end
CREATE FUNCTION public.tfai_tax_calendar_years(per public.tfai_fiscal_period) RETURNS SETOF int
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH q AS (SELECT g AS y FROM generate_series(extract(year FROM per.start_date)::int, extract(year FROM per.end_date)::int) g WHERE make_date(g, 12, 31) BETWEEN per.start_date AND per.end_date)
  SELECT q.y FROM q UNION ALL SELECT extract(year FROM per.end_date)::int WHERE NOT EXISTS (SELECT 1 FROM q)
$fn$;

CREATE FUNCTION public.tfai_tax_returns(p_company uuid, per public.tfai_fiscal_period)
RETURNS TABLE (type text, year int, period text, applies text, why text, due date, draft text, outcome text, outcome_day date, confirmation text, open boolean)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH c AS (SELECT y FROM public.tfai_tax_calendar_years(per) y),
  g AS (SELECT * FROM public.tfai_gst_registration(p_company)),
  r (n, type, year, period, applies, why, due, draft) AS (
    SELECT 1, 'T2', extract(year FROM per.end_date)::int, per.start_date || ' to ' || per.end_date, 'YES', 'Every corporation, also without tax.', public.tfai_cra_due(public.tfai_months_after(per.end_date, 6)), 'T2 draft'
    UNION ALL SELECT 2, 'GST_HST', z.fiscal_year, z.from_date || ' to ' || z.to_date, 'YES', 'The company is registered.', public.tfai_cra_due(z.due), 'GST-HST return' FROM public.tfai_gst_periods(p_company) z WHERE z.fiscal_id = per.id
    UNION ALL SELECT 2, 'GST_HST', extract(year FROM per.end_date)::int, per.start_date || ' to ' || per.end_date, CASE WHEN g.registered IS FALSE THEN 'NO' ELSE 'UNCERTAIN' END, CASE WHEN g.registered IS FALSE THEN 'The company is not registered.' WHEN g.registered THEN 'No reporting period is known.' ELSE 'The registration is not answered on Settings.' END, NULL, ''
      FROM g WHERE NOT EXISTS (SELECT 1 FROM public.tfai_gst_periods(p_company) z WHERE z.fiscal_id = per.id)
    UNION ALL SELECT 3, 'T4', c.y, c.y::text, CASE WHEN q.n > 0 THEN 'YES' ELSE 'NO' END, CASE WHEN q.n > 0 THEN 'Pay was recorded for ' || q.n || ' employee(s).' ELSE 'No pay was recorded.' END, CASE WHEN q.n > 0 THEN public.tfai_cra_due(make_date(c.y + 1, 3, 1) - 1) END, 'T4 drafts'
      FROM c CROSS JOIN LATERAL (SELECT count(*) AS n FROM public.tfai_payroll_year(p_company, c.y, true)) q
    UNION ALL SELECT 4, 'T4A', c.y, c.y::text, CASE WHEN q.yes > 0 THEN 'YES' WHEN q.open > 0 THEN 'UNCERTAIN' ELSE 'NO' END, CASE WHEN q.yes > 0 THEN q.yes || ' supplier(s) answered yes' || CASE WHEN q.open > 0 THEN ', ' || q.open || ' not answered' ELSE '' END || '.' WHEN q.open > 0 THEN q.open || ' supplier(s) not answered.' ELSE 'No supplier above $500 with the answer yes.' END,
        CASE WHEN q.yes + q.open > 0 THEN public.tfai_cra_due(make_date(c.y + 1, 3, 1) - 1) END, 'T4A drafts' FROM c CROSS JOIN LATERAL (SELECT count(*) FILTER (WHERE p.answer = 'YES') AS yes, count(*) FILTER (WHERE p.answer IS NULL) AS open FROM public.tfai_register_payees(p_company, c.y) p) q
    UNION ALL SELECT 5, 'T4A_NR', c.y, c.y::text, CASE WHEN q.n > 0 THEN 'UNCERTAIN' ELSE 'NO' END, CASE WHEN q.n > 0 THEN 'Whether a supplier is outside Canada and worked in Canada is not recorded.' ELSE 'No supplier above $500.' END, CASE WHEN q.n > 0 THEN public.tfai_cra_due(make_date(c.y + 1, 3, 1) - 1) END, ''
      FROM c CROSS JOIN LATERAL (SELECT count(*) AS n FROM public.tfai_register_payees(p_company, c.y) p) q
    UNION ALL SELECT 6, 'T5', c.y, c.y::text, CASE WHEN q.paid > 0 THEN 'YES' WHEN q.open > 0 THEN 'UNCERTAIN' ELSE 'NO' END, CASE WHEN q.paid > 0 THEN 'Taxable dividends were paid.' WHEN q.open > 0 THEN 'A dividend is not final.' ELSE 'No dividend was paid.' END, CASE WHEN q.paid + q.open > 0 THEN public.tfai_cra_due(make_date(c.y + 1, 3, 1) - 1) END, 'T5 drafts'
      FROM c CROSS JOIN LATERAL (SELECT (d ->> 'eligible')::bigint + (d ->> 'other')::bigint AS paid, (d ->> 'open')::bigint AS open FROM public.tfai_tax_dividends(p_company, make_date(c.y, 1, 1), make_date(c.y, 12, 31)) d) q
    UNION ALL SELECT 7, 'NR4', c.y, c.y::text, CASE WHEN q.paid > 0 THEN 'UNCERTAIN' ELSE 'NO' END, CASE WHEN q.paid > 0 THEN 'Whether a recipient of dividends lives outside Canada is not recorded.' ELSE 'No dividend was paid.' END, NULL, ''
      FROM c CROSS JOIN LATERAL (SELECT (d ->> 'eligible')::bigint + (d ->> 'other')::bigint + (d ->> 'open')::bigint AS paid FROM public.tfai_tax_dividends(p_company, make_date(c.y, 1, 1), make_date(c.y, 12, 31)) d) q),
  o AS (SELECT r.*, e.content AS c, f.day AS gst_day FROM r LEFT JOIN LATERAL (SELECT x.content FROM public.tfai_register_now(p_company, 'RETURN') x WHERE x.content ->> 'type' = r.type AND (x.content ->> 'year')::int = r.year ORDER BY x.id DESC LIMIT 1) e ON true
        LEFT JOIN LATERAL (SELECT ev.day FROM public.tfai_gst_events(p_company) ev WHERE r.type = 'GST_HST' AND ev.kind = 'FILED' AND ev.from_date || ' to ' || ev.to_date = r.period ORDER BY ev.id DESC LIMIT 1) f ON true)
  SELECT o.type, o.year, o.period, CASE WHEN o.c ->> 'state' = 'NOT_NEEDED' THEN 'NO' ELSE o.applies END, CASE WHEN o.c ->> 'state' = 'NOT_NEEDED' THEN 'Not needed, by the entry in the register of returns.' ELSE o.why END, o.due, o.draft,
         coalesce(o.c ->> 'state', CASE WHEN o.gst_day IS NOT NULL THEN 'RECORDED_AS_FILED' END), coalesce((o.c ->> 'filed')::date, o.gst_day), o.c ->> 'confirmation',
         o.applies <> 'NO' AND coalesce(o.due < public.tfai_today(), false) AND o.gst_day IS NULL AND coalesce(o.c ->> 'state', '') NOT IN ('NOT_NEEDED', 'FILED_BY_CPA', 'ACCEPTED', 'AMENDED')
    FROM o ORDER BY o.n, o.period
$fn$;

-- ---------------------------------------------------------------------------- 8. source documents of the year (FU-78, part H)
-- One row per source document, in the first category that names it. pack: goes into a ZIP. zip: the number of the ZIP.
CREATE FUNCTION public.tfai_cpa_documents(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  c_max constant bigint := 40000000;  -- an Apps Script file object holds about 50 MB
  c_files constant int := 100;  -- the agent reads one file after the other, and one run lasts minutes
  v_from date := per.start_date; v_to date := per.end_date;
  v_years int[] := ARRAY(SELECT generate_series(extract(year FROM per.start_date)::int, extract(year FROM per.end_date)::int));
  r record;
  v_out jsonb := '[]'::jsonb;
  v_zip int := 0; v_size bigint := 0; v_n int := 0;
  v_state text; v_path text; v_name text;
  v_paths text[] := '{}'; v_files text[] := '{}';
BEGIN
  FOR r IN
    WITH s (n, category, source_id, day, what) AS (
      SELECT 1, 'Bank and card statements', x.source_id, x.period_end, 'Statement ' || x.period_start || ' to ' || x.period_end FROM public.tfai_statement x WHERE x.company_id = p_company AND x.period_start <= v_to AND x.period_end >= v_from
      UNION ALL SELECT 2, 'Ledger exports', x.source_id, coalesce(x.coverage_to, x.as_of), CASE x.kind WHEN 'GL_DETAIL' THEN 'General ledger detail' ELSE upper(left(x.kind, 1)) || lower(replace(substr(x.kind, 2), '_', ' ')) END || ' to ' || coalesce(x.coverage_to, x.as_of)
        FROM public.tfai_ledger_report x WHERE x.company_id = p_company AND coalesce(x.coverage_from, x.as_of) <= v_to AND coalesce(x.coverage_to, x.as_of) >= v_from
      UNION ALL SELECT 3, 'Supplier invoices', x.source_id, x.issue_date, concat_ws(' ', x.supplier, x.document_number) FROM public.tfai_supplier_document x WHERE x.company_id = p_company AND x.issue_date BETWEEN v_from AND v_to
      UNION ALL SELECT 4, 'Customer invoices', x.source_id, x.issue_date, concat_ws(' ', x.customer, x.document_number) FROM public.tfai_customer_invoice x WHERE x.company_id = p_company AND x.issue_date BETWEEN v_from AND v_to
      UNION ALL SELECT 5, 'Registers and slips', e.source_id, (e.set_at AT TIME ZONE 'America/Toronto')::date, public.tfai_register_word(e.kind) || ': ' || public.tfai_register_name(e.kind, e.content)
        FROM unnest('{SLIP,ASSET,DEFERRAL,INVESTMENT,LOAN,SHAREHOLDER,DIVIDEND,CRA,TAX_YEAR,TAX_BALANCE,CCA_CLASS,TAX_LINE,ASSOCIATE,RETURN}'::text[]) k CROSS JOIN LATERAL public.tfai_register_now(p_company, k) e
       WHERE e.source_id IS NOT NULL AND CASE k WHEN 'SLIP' THEN (e.content ->> 'tax_year')::int = ANY (v_years) WHEN 'RETURN' THEN (e.content ->> 'year')::int = ANY (v_years) WHEN 'ASSET' THEN e.content ->> 'acquired' <= v_to::text WHEN 'CRA' THEN (e.content ->> 'day')::date BETWEEN v_from AND v_to OR e.content ->> 'period_end' = v_to::text
             WHEN 'DIVIDEND' THEN (e.content ->> 'declared')::date BETWEEN v_from AND v_to OR (e.content ->> 'paid')::date BETWEEN v_from AND v_to WHEN 'TAX_YEAR' THEN e.content ->> 'year_end' = v_to::text WHEN 'CCA_CLASS' THEN e.content ->> 'year_end' = v_to::text WHEN 'TAX_LINE' THEN e.content ->> 'year_end' = v_to::text ELSE true END
      UNION ALL SELECT 6, 'GST-HST', x.source_id, x.day, public.tfai_register_word(x.kind) || ' ' || x.from_date || ' to ' || x.to_date FROM public.tfai_gst_events(p_company) x WHERE x.source_id IS NOT NULL AND (x.to_date BETWEEN v_from AND v_to OR x.day BETWEEN v_from AND v_to)
      UNION ALL SELECT 7, 'Mileage', x.source_id, x.to_date, 'Mileage report ' || x.from_date || ' to ' || x.to_date FROM public.tfai_mileage_report x WHERE x.company_id = p_company AND x.source_id IS NOT NULL AND x.from_date <= v_to AND x.to_date >= v_from
      UNION ALL SELECT 8, 'CPA documents and references', x.source_id, x.period_end, upper(left(x.document_type, 1)) || lower(replace(substr(x.document_type, 2), '_', ' ')) FROM public.tfai_reference_document x WHERE x.company_id = p_company AND (x.period_id = per.id OR x.period_end = v_to)
      UNION ALL SELECT 8, 'CPA documents and references', x.source_id, x.entry_date, 'Adjusting entry: ' || coalesce(nullif(x.description, ''), x.locator) FROM public.tfai_cpa_adjustment x WHERE x.company_id = p_company AND x.period_id = per.id
      UNION ALL SELECT 9, 'Payroll timesheets', x.source_id, NULL, 'Private: listed only' FROM public.tfai_timesheet_reading x WHERE x.company_id = p_company AND x.source_id IS NOT NULL AND x.recorded_at::date BETWEEN v_from AND v_to + 60),
    u AS (SELECT DISTINCT ON (s.source_id) s.*, count(*) OVER (PARTITION BY s.source_id, s.n) AS times FROM s WHERE s.source_id IS NOT NULL ORDER BY s.source_id, s.n, s.day, s.what),
    f AS (SELECT u.*, y.original_filename AS file, coalesce(b.copy_file_id, y.copy_file_id) AS fid, coalesce(b.copy_sha256, y.blob_sha256) AS sha, coalesce(b.copy_size, y.size_bytes) AS size, public.tfai_source_folder_kind(p_company, u.source_id) = 'TIMESHEET_PAYROLL' AS hidden
            FROM u JOIN public.tfai_source_record y ON y.company_id = p_company AND y.id = u.source_id
            LEFT JOIN LATERAL (SELECT z.* FROM public.tfai_custody_binding z WHERE z.company_id = p_company AND z.source_id = u.source_id AND z.copy_file_id IS NOT NULL ORDER BY z.binding_no DESC LIMIT 1) b ON true)
    -- a part of a file (a message in a mail, a page of a scan) has no copy of its own: the file it came out of is packed
    SELECT f.n, f.category, f.source_id, f.day, f.what || CASE WHEN f.times > 1 THEN ' and ' || f.times - 1 || ' more' ELSE '' END AS what, coalesce(CASE WHEN f.fid IS NULL THEN w.file END, f.file) AS file, coalesce(f.fid, w.fid) AS fid,
           CASE WHEN f.fid IS NULL THEN w.sha ELSE f.sha END AS sha, CASE WHEN f.fid IS NULL THEN w.size ELSE f.size END AS size, coalesce(f.hidden, false) OR f.n = 9 AS hidden
      FROM f LEFT JOIN LATERAL (SELECT y.original_filename AS file, coalesce(b.copy_file_id, y.copy_file_id) AS fid, coalesce(b.copy_sha256, y.blob_sha256) AS sha, coalesce(b.copy_size, y.size_bytes) AS size
                                  FROM public.tfai_derivation d CROSS JOIN LATERAL unnest(ARRAY[d.container_source_id, d.parent_source_id]) o (id) JOIN public.tfai_source_record y ON y.company_id = p_company AND y.id = o.id
                                  LEFT JOIN LATERAL (SELECT z.* FROM public.tfai_custody_binding z WHERE z.company_id = p_company AND z.source_id = y.id AND z.copy_file_id IS NOT NULL ORDER BY z.binding_no DESC LIMIT 1) b ON true
                                 WHERE f.fid IS NULL AND d.company_id = p_company AND d.source_id = f.source_id AND coalesce(b.copy_file_id, y.copy_file_id) IS NOT NULL LIMIT 1) w ON true
     ORDER BY f.n, f.day NULLS LAST, f.what, f.source_id
  LOOP
    v_state := CASE WHEN r.hidden THEN 'PRIVATE' WHEN r.fid IS NULL OR r.sha IS NULL OR r.size IS NULL THEN 'NO_COPY' WHEN r.fid = ANY (v_files) THEN 'SAME_FILE' WHEN r.size > c_max THEN 'TOO_LARGE' ELSE 'PACKED' END;
    v_path := NULL;
    IF v_state = 'PACKED' THEN
      IF v_zip = 0 OR v_size + r.size > c_max OR v_n = c_files THEN v_zip := v_zip + 1; v_size := 0; v_n := 0; END IF;
      v_size := v_size + r.size; v_n := v_n + 1; v_files := v_files || r.fid;
      v_name := r.category || '/' || CASE WHEN r.day IS NOT NULL THEN r.day || ' ' ELSE '' END || left(btrim(regexp_replace(coalesce(nullif(r.file, ''), 'document'), '[\\/:*?"<>|[:cntrl:]]+', '_', 'g')), 140);
      v_path := v_name;
      FOR i IN 2 .. 1000 LOOP
        EXIT WHEN lower(v_path) <> ALL (v_paths);
        v_path := regexp_replace(v_name, '(\.[A-Za-z0-9]{1,5})?$', ' (' || i || ')\1');
      END LOOP;
      v_paths := v_paths || lower(v_path);
    END IF;
    v_out := v_out || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('category', r.category, 'day', r.day, 'what', left(r.what, 200), 'file', r.file, 'state', v_state, 'sha256', r.sha, 'size', r.size, 'file_id', CASE WHEN v_state = 'PACKED' THEN r.fid END,
      'path', v_path, 'zip', CASE WHEN v_state = 'PACKED' THEN v_zip END)));
  END LOOP;
  RETURN v_out;
END
$fn$;

-- ---------------------------------------------------------------------------- 9. the package (FU-78, FU-79)
CREATE FUNCTION public.tfai_cpa_papers() RETURNS TABLE (n int, part text, report text, needed boolean)
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  VALUES (1, 'B Ledger', 'TRIAL_BALANCE', true), (2, 'B Ledger', 'GL_DETAIL', true), (3, 'B Ledger', 'ADJUSTMENTS', false), (4, 'B Ledger', 'MONTHLY_RESULTS', false),
    (10, 'C Reconciliations', 'RECONCILIATION_SUMMARY', true), (11, 'C Reconciliations', 'INCOME_INVOICES', false), (12, 'C Reconciliations', 'EXPENSE_INVOICES', false), (13, 'C Reconciliations', 'PARTIES', false), (14, 'C Reconciliations', 'SHAREHOLDER_ACCOUNTS', false),
    (15, 'C Reconciliations', 'OWNER_PAID', false), (16, 'C Reconciliations', 'DIVIDENDS', false), (17, 'C Reconciliations', 'INVESTMENTS', false), (18, 'C Reconciliations', 'MISSING_DOCUMENTS', false),
    (20, 'D Schedules', 'FIXED_ASSETS', false), (21, 'D Schedules', 'DEFERRALS', false), (22, 'D Schedules', 'LOANS', false), (23, 'D Schedules', 'FOREIGN_CURRENCY', false), (24, 'D Schedules', 'OFFICE_RENT', false), (25, 'D Schedules', 'UTILITIES', false), (26, 'D Schedules', 'VEHICLE_COSTS', false),
    (30, 'E T2 draft', 'T2_DRAFT', true), (31, 'E T2 draft', 'CCA_SCHEDULE', false), (32, 'E T2 draft', 'T2_COMPARISON', false),
    (40, 'F Other returns', 'INFORMATION_RETURNS', false), (41, 'F Other returns', 'GST_ACCOUNT', false), (42, 'F Other returns', 'GST_RETURN', false), (43, 'F Other returns', 'CRA_ACCOUNTS', false), (44, 'F Other returns', 'T4_DRAFTS', false), (45, 'F Other returns', 'PAYROLL_REGISTER', false),
    (46, 'F Other returns', 'PAYROLL_REMITTANCES', false), (47, 'F Other returns', 'T5_DRAFTS', false), (48, 'F Other returns', 'T4A_DRAFTS', false),
    (50, 'G Next year', 'INSTALMENTS', false), (60, 'H Evidence', 'EVIDENCE_INDEX', false)
$fn$;

-- orders every paper of a fiscal year; a paper that is up to date is not written again
CREATE FUNCTION public.tfai_cpa_collect(p_company uuid, p_user bigint, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_year int := extract(year FROM per.end_date)::int;
  v_several boolean := (SELECT count(*) > 1 FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND extract(year FROM f.end_date) = extract(year FROM per.end_date));
  k record;
  y int;
  g record;
  r jsonb;
  v_out jsonb := '[]'::jsonb;
BEGIN
  FOR k IN SELECT q.*, o.title, o.basis FROM public.tfai_cpa_papers() q JOIN public.tfai_output_kinds() o ON o.report = q.report ORDER BY q.n LOOP
    IF k.basis = 'EVENT' THEN  -- written by an action of its own: the newest version of each belongs to the package
      FOR g IN SELECT DISTINCT ON (x.variant) x.id, x.name FROM public.tfai_output x WHERE x.company_id = p_company AND x.report = k.report AND x.fiscal_year = v_year AND x.state IN ('REQUESTED', 'WRITTEN') ORDER BY x.variant, x.version_no DESC LOOP
        v_out := v_out || jsonb_build_array(jsonb_build_object('part', k.part, 'report', k.report, 'title', g.name, 'output_id', g.id));
      END LOOP;
      IF NOT EXISTS (SELECT 1 FROM public.tfai_output x WHERE x.company_id = p_company AND x.report = k.report AND x.fiscal_year = v_year AND x.state IN ('REQUESTED', 'WRITTEN')) THEN
        v_out := v_out || jsonb_build_array(jsonb_build_object('part', k.part, 'report', k.report, 'title', k.title, 'reason', 'NOT_PREPARED'));
      END IF;
      CONTINUE;
    END IF;
    FOR y IN SELECT t FROM public.tfai_tax_calendar_years(per) t WHERE k.basis = 'CALENDAR' UNION ALL SELECT v_year WHERE k.basis <> 'CALENDAR' LOOP
      BEGIN
        r := public.tfai_output_request_do(p_company, p_user, jsonb_build_object('report', k.report, 'fiscal_year', y) || CASE WHEN v_several AND k.basis = 'FISCAL' THEN jsonb_build_object('period_end', per.end_date) ELSE '{}'::jsonb END);
      EXCEPTION WHEN SQLSTATE 'TFA01' THEN r := jsonb_build_object('state', SQLERRM);
      END;
      v_out := v_out || jsonb_build_array(jsonb_build_object('part', k.part, 'report', k.report, 'title', coalesce(r ->> 'name', k.title || ' ' || y)) || CASE WHEN r ? 'output_id' THEN jsonb_build_object('output_id', r -> 'output_id') ELSE jsonb_build_object('reason', CASE WHEN r ->> 'state' = 'NOT_APPLICABLE' THEN 'NO_DATA' ELSE r ->> 'state' END) END);
    END LOOP;
  END LOOP;
  RETURN v_out;
END
$fn$;

CREATE FUNCTION public.tfai_cpa_why(p text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT CASE p WHEN 'NO_DATA' THEN 'No data of this kind for the year' WHEN 'NOT_PREPARED' THEN 'Not prepared yet for this year' WHEN 'YEAR_END' THEN 'No trial balance of the last day of the fiscal year' ELSE 'Could not be written: ' || p END $fn$;

-- the files of a package with their part, as they stand in the ZIP
CREATE FUNCTION public.tfai_cpa_members(p_company uuid, p_papers jsonb) RETURNS TABLE (n bigint, part text, title text, report text, state text, reason text, file jsonb)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT x.n, x.p ->> 'part', coalesce(o.name, x.p ->> 'title'), x.p ->> 'report', o.state, CASE WHEN o.id IS NULL THEN coalesce(x.p ->> 'reason', 'NO_DATA') WHEN o.state = 'FAILED' THEN o.code END, f.f
    FROM jsonb_array_elements(p_papers) WITH ORDINALITY x (p, n) LEFT JOIN public.tfai_output o ON o.company_id = p_company AND o.id = (x.p ->> 'output_id')::uuid
    LEFT JOIN LATERAL jsonb_array_elements(CASE WHEN o.state IN ('WRITTEN', 'SUPERSEDED') THEN o.files ELSE '[]'::jsonb END) f (f) ON true
   ORDER BY x.n, f.f ->> 'format'
$fn$;

CREATE FUNCTION public.tfai_cpa_kept(per public.tfai_fiscal_period) RETURNS date
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT public.tfai_months_after(per.end_date, 72) $fn$;

CREATE FUNCTION public.tfai_cpa_index_spec(k public.tfai_cpa_package, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_files jsonb; v_open jsonb; v_docs jsonb; v_cover jsonb;
  v_archive boolean := k.type = 'ARCHIVE';
  v_lines jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(jsonb_build_array(m.part, m.title, m.file ->> 'name', (m.file ->> 'size_bytes')::bigint, m.file ->> 'sha256', coalesce(public.tfai_cpa_why(m.reason), '')) ORDER BY m.n, m.file ->> 'format'), '[]'::jsonb) INTO v_files FROM public.tfai_cpa_members(k.company_id, k.papers) m;
  -- the open points of the papers themselves, so that the index says what the papers say
  SELECT coalesce(jsonb_agg(jsonb_build_array(o.name) || CASE jsonb_array_length(s -> 'columns') WHEN 4 THEN r.r ELSE jsonb_build_array(r.r -> 2, concat_ws(', ', nullif(r.r ->> 1, ''), nullif(r.r ->> 0, '')), NULL, NULL) END ORDER BY x.n, r.n), '[]'::jsonb) INTO v_open
    FROM jsonb_array_elements(k.papers) WITH ORDINALITY x (p, n) JOIN public.tfai_output o ON o.company_id = k.company_id AND o.id = (x.p ->> 'output_id')::uuid
    CROSS JOIN LATERAL jsonb_array_elements(o.spec -> 'sheets') s CROSS JOIN LATERAL jsonb_array_elements(s -> 'rows') WITH ORDINALITY r (r, n) WHERE s ->> 'name' = 'Open points' AND jsonb_array_length(s -> 'columns') IN (3, 4);  -- the T4 drafts say kind, employee, point
  SELECT coalesce((SELECT o.spec -> 'documents' FROM jsonb_array_elements(k.papers) p JOIN public.tfai_output o ON o.company_id = k.company_id AND o.id = (p ->> 'output_id')::uuid WHERE o.report = 'EVIDENCE_INDEX' LIMIT 1), '[]'::jsonb) INTO v_docs;
  SELECT coalesce(jsonb_agg(jsonb_build_array(q.c, q.n, q.packed, q.n - q.packed) ORDER BY q.c), '[]'::jsonb) INTO v_cover FROM (SELECT d ->> 'category' AS c, count(*) AS n, count(*) FILTER (WHERE d ->> 'state' IN ('PACKED', 'SAME_FILE')) AS packed FROM jsonb_array_elements(v_docs) d GROUP BY 1) q;
  v_lines := jsonb_build_array((SELECT c.legal_name FROM public.tfai_company c WHERE c.id = k.company_id), 'Fiscal year ' || per.start_date || ' to ' || per.end_date, 'DRAFT - prepared for CPA review - not filed');
  IF v_archive THEN
    v_lines := v_lines || jsonb_build_array('Archive of a closed year. Keep until ' || public.tfai_cpa_kept(per) || ', six years after the end of the last tax year these records relate to.');
  ELSE
    v_lines := v_lines || jsonb_build_array(CASE WHEN k.gaps = '[]'::jsonb THEN 'Every paper that the year needs is here. Papers left out are listed with the reason.' ELSE 'NOT COMPLETE. Missing: ' || (SELECT string_agg(g ->> 'title', ', ') FROM jsonb_array_elements(k.gaps) g) || '.' END);
  END IF;
  RETURN jsonb_build_object('title', CASE WHEN v_archive THEN 'Archive index' ELSE 'CPA package index' END, 'lines', v_lines,
    'notes', CASE WHEN v_archive THEN '["The papers stay where they are. This archive holds copies.", "Share records and papers of long-term property are kept longer than six years.", "The folder of the year holds the original papers; files of earlier versions lie beside this index."]'::jsonb
                  ELSE '["For the CPA only: the T4 drafts hold complete social insurance numbers.", "Documents lie in ZIP files of their own. Payroll timesheets are listed and not packed. The private employee list is not part of the package."]'::jsonb END,
    'sheets', jsonb_build_array(public.tfai_cost_sheet('Contents', 'Part:TEXT|Paper:TEXT|File:TEXT|Bytes:INT+|SHA-256:TEXT|Left out because:TEXT', v_files), public.tfai_cost_sheet('Open points', 'Paper:TEXT|Point:TEXT|What:TEXT|Amount:MONEY|Day:DATE', v_open))
              || CASE WHEN v_archive THEN '[]'::jsonb ELSE jsonb_build_array(public.tfai_cost_sheet('Documents', 'Category:TEXT|Documents:INT+|In a ZIP:INT+|Listed only:INT+', v_cover)) END,
    'trace', '[{"figure": "Contents", "sources": "The files as written to Google Drive, with the SHA-256 that was read back", "rule": "Functional design R1b, FU-78 and FU-79"},
               {"figure": "Open points and documents", "sources": "The papers named beside each point and the index of source documents", "rule": "Functional design R1b, FU-78"}]'::jsonb);
END
$fn$;

CREATE FUNCTION public.tfai_cpa_zip_spec(k public.tfai_cpa_package, per public.tfai_fiscal_period, p_title text, p_members jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('title', p_title, 'lines', jsonb_build_array((SELECT c.legal_name FROM public.tfai_company c WHERE c.id = k.company_id), 'Fiscal year ' || per.start_date || ' to ' || per.end_date, 'DRAFT - prepared for CPA review - not filed'), 'notes', '[]'::jsonb,
    'sheets', jsonb_build_array(public.tfai_cost_sheet('Manifest', 'File:TEXT|Bytes:INT+|SHA-256:TEXT', (SELECT coalesce(jsonb_agg(jsonb_build_array(m -> 'path', m -> 'size', m -> 'sha256') ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(p_members) WITH ORDINALITY q (m, n)))),
    'members', p_members, 'trace', '[{"figure": "Manifest", "sources": "The files named in it, read byte for byte", "rule": "Functional design R1b, FU-78: each file is compared with its recorded SHA-256 before it goes in"}]'::jsonb)
$fn$;

-- The step from papers to index to ZIP, for the open packages of these companies. It runs when the agent asks for work and after an order.
CREATE FUNCTION public.tfai_cpa_step(p_companies uuid[]) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k public.tfai_cpa_package;
  per public.tfai_fiscal_period;
  o public.tfai_output;
  z record;
  v_id bigint;
  v_company uuid;
  v_year int;
  v_idx text; v_zip text;
  v_members jsonb; v_docs jsonb; v_zips jsonb; v_gaps jsonb;
  v_wait boolean; v_code text;
BEGIN
  FOR v_id, v_company IN SELECT x.id, x.company_id FROM public.tfai_cpa_package x WHERE x.company_id = ANY (p_companies) AND x.closed_at IS NULL ORDER BY x.company_id, x.id LOOP
    PERFORM pg_advisory_xact_lock(hashtextextended('tfai-cpa-package:' || v_company, 0));  -- the same lock as an order, before the row and before the output lock
    BEGIN
      FOR i IN 1 .. 4 LOOP
        SELECT * INTO k FROM public.tfai_cpa_package x WHERE x.id = v_id FOR UPDATE;
        EXIT WHEN k.closed_at IS NOT NULL;
        SELECT * INTO per FROM public.tfai_fiscal_period f WHERE f.company_id = k.company_id AND f.id = k.period_id;
        v_year := extract(year FROM per.end_date)::int;
        v_idx := CASE k.type WHEN 'ARCHIVE' THEN 'ARCHIVE_INDEX' ELSE 'CPA_INDEX' END; v_zip := CASE k.type WHEN 'ARCHIVE' THEN 'ARCHIVE_ZIP' ELSE 'CPA_ZIP' END;
        IF k.stage = 'COLLECT' THEN
          EXIT WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(k.papers) p JOIN public.tfai_output x ON x.company_id = k.company_id AND x.id = (p ->> 'output_id')::uuid WHERE x.state = 'REQUESTED');
          v_gaps := '[]'::jsonb;
          IF k.type = 'PACKAGE' THEN
            SELECT coalesce(jsonb_agg(jsonb_build_object('report', p ->> 'report', 'title', p ->> 'title') ORDER BY q.n), '[]'::jsonb) INTO v_gaps FROM jsonb_array_elements(k.papers) p JOIN public.tfai_cpa_papers() q ON q.report = p ->> 'report' AND q.needed
              LEFT JOIN public.tfai_output x ON x.company_id = k.company_id AND x.id = (p ->> 'output_id')::uuid WHERE x.id IS NULL OR x.state = 'FAILED';
            IF public.tfai_tax_tb(k.company_id, per) ->> 'state' <> 'OK' AND NOT v_gaps @> '[{"report": "TRIAL_BALANCE"}]' THEN v_gaps := v_gaps || jsonb_build_array(jsonb_build_object('report', 'TRIAL_BALANCE', 'title', 'Trial balance of ' || per.end_date)); END IF;
          END IF;
          k.gaps := v_gaps;
          o := public.tfai_output_order(k.company_id, k.requested_by_id, v_idx, v_year, per.end_date::text, public.tfai_cpa_index_spec(k, per));
          UPDATE public.tfai_cpa_package SET stage = 'INDEX', gaps = v_gaps, index_id = o.id WHERE id = k.id;
        ELSIF k.stage = 'INDEX' THEN
          SELECT * INTO o FROM public.tfai_output x WHERE x.company_id = k.company_id AND x.id = k.index_id;
          EXIT WHEN o.state = 'REQUESTED';
          IF o.state = 'FAILED' THEN PERFORM public.tfai_refuse(o.code, '{}'::jsonb); END IF;
          v_zips := '[]'::jsonb;
          -- the papers; the index goes into the first ZIP
          FOR z IN
            WITH RECURSIVE m AS (
              SELECT row_number() OVER (ORDER BY q.o, q.n, q.fmt) AS i, q.* FROM (
                SELECT 0 AS o, 0::bigint AS n, f ->> 'format' AS fmt, CASE k.type WHEN 'ARCHIVE' THEN '' ELSE 'A Index/' END || (f ->> 'name') AS path, f FROM jsonb_array_elements(o.files) f
                UNION ALL SELECT 1, x.n, x.file ->> 'format', x.part || '/' || (x.file ->> 'name'), x.file FROM public.tfai_cpa_members(k.company_id, k.papers) x WHERE x.file IS NOT NULL) q),
            b AS (SELECT m.i, 1 AS zip, 1 AS files, (m.f ->> 'size_bytes')::bigint AS total FROM m WHERE m.i = 1
                  UNION ALL SELECT m.i, b.zip + g.next::int, CASE WHEN g.next THEN 1 ELSE b.files + 1 END, CASE WHEN g.next THEN 0 ELSE b.total END + (m.f ->> 'size_bytes')::bigint FROM b JOIN m ON m.i = b.i + 1
                    CROSS JOIN LATERAL (SELECT b.files = 100 OR b.total + (m.f ->> 'size_bytes')::bigint > 40000000 AS next) g)
            SELECT b.zip, jsonb_agg(jsonb_build_object('path', m.path, 'file_id', m.f -> 'file_id', 'sha256', m.f -> 'sha256', 'size', m.f -> 'size_bytes') ORDER BY m.i) AS members FROM b JOIN m USING (i) GROUP BY b.zip ORDER BY b.zip
          LOOP
            o := public.tfai_output_order(k.company_id, k.requested_by_id, v_zip, v_year, per.end_date || CASE WHEN z.zip > 1 THEN ' part ' || z.zip ELSE '' END, public.tfai_cpa_zip_spec(k, per, CASE k.type WHEN 'ARCHIVE' THEN 'Archive' ELSE 'CPA package' END, z.members));
            v_zips := v_zips || to_jsonb(o.id);
          END LOOP;
          IF k.type = 'PACKAGE' THEN
            SELECT coalesce((SELECT x.spec -> 'documents' FROM jsonb_array_elements(k.papers) p JOIN public.tfai_output x ON x.company_id = k.company_id AND x.id = (p ->> 'output_id')::uuid WHERE x.report = 'EVIDENCE_INDEX' LIMIT 1), '[]'::jsonb) INTO v_docs;
            FOR z IN SELECT (d ->> 'zip')::int AS zip, jsonb_agg(jsonb_build_object('path', d -> 'path', 'file_id', d -> 'file_id', 'sha256', d -> 'sha256', 'size', d -> 'size') ORDER BY n) AS members FROM jsonb_array_elements(v_docs) WITH ORDINALITY q (d, n) WHERE d ->> 'state' = 'PACKED' GROUP BY 1 ORDER BY 1 LOOP
              o := public.tfai_output_order(k.company_id, k.requested_by_id, v_zip, v_year, per.end_date || ' documents ' || z.zip, public.tfai_cpa_zip_spec(k, per, 'CPA package, documents ' || z.zip, z.members));
              v_zips := v_zips || to_jsonb(o.id);
            END LOOP;
          END IF;
          UPDATE public.tfai_cpa_package SET stage = 'ZIP', zips = v_zips WHERE id = k.id;
        ELSE
          SELECT bool_or(x.state = 'REQUESTED'), min(x.code) FILTER (WHERE x.state = 'FAILED') INTO v_wait, v_code FROM jsonb_array_elements_text(k.zips) q JOIN public.tfai_output x ON x.company_id = k.company_id AND x.id = q::uuid;
          EXIT WHEN v_wait;
          IF v_code IS NOT NULL THEN PERFORM public.tfai_refuse(v_code, '{}'::jsonb); END IF;
          UPDATE public.tfai_cpa_package SET stage = 'DONE', closed_at = public.tfai_clock() WHERE id = k.id;
          INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
          VALUES (k.company_id, NULL, 'SYSTEM', CASE k.type WHEN 'ARCHIVE' THEN 'CPA_ARCHIVE_DONE' ELSE 'CPA_PACKAGE_DONE' END, 'cpa_package:' || k.id, jsonb_build_object('year', v_year, 'period_end', per.end_date, 'missing', jsonb_array_length(k.gaps)));
        END IF;
      END LOOP;
    EXCEPTION WHEN SQLSTATE 'TFA01' OR data_exception OR integrity_constraint_violation OR syntax_error_or_access_rule_violation THEN  -- one package that fails stops no other order
      v_code := CASE WHEN SQLSTATE = 'TFA01' AND SQLERRM ~ '^E-[A-Z0-9-]{1,60}$' THEN SQLERRM ELSE 'E-PACKAGE-STEP' END;
      UPDATE public.tfai_cpa_package SET stage = 'FAILED', code = v_code, closed_at = public.tfai_clock() WHERE id = v_id AND closed_at IS NULL RETURNING * INTO k;
      INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail) VALUES (k.company_id, NULL, 'SYSTEM', 'CPA_PACKAGE_FAILED', 'cpa_package:' || v_id, jsonb_build_object('code', v_code));
    END;
  END LOOP;
END
$fn$;

CREATE FUNCTION public.tfai_cpa_json(k public.tfai_cpa_package) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('package_id', k.id, 'type', k.type, 'stage', k.stage, 'code', k.code, 'complete', CASE WHEN k.stage = 'DONE' THEN k.gaps = '[]'::jsonb END, 'missing', k.gaps, 'requested_at', k.requested_at, 'closed_at', k.closed_at,
    'papers', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('part', p ->> 'part', 'title', coalesce(o.name, p ->> 'title'), 'state', coalesce(o.state, 'LEFT_OUT'), 'why', CASE WHEN o.id IS NULL THEN public.tfai_cpa_why(coalesce(p ->> 'reason', 'NO_DATA')) WHEN o.state = 'FAILED' THEN public.tfai_cpa_why(o.code) END,
                 'files', (SELECT jsonb_agg(jsonb_build_object('format', f -> 'format', 'name', f -> 'name', 'file_id', f -> 'file_id')) FROM jsonb_array_elements(o.files) f))) ORDER BY n), '[]'::jsonb)
                 FROM jsonb_array_elements(k.papers) WITH ORDINALITY q (p, n) LEFT JOIN public.tfai_output o ON o.company_id = k.company_id AND o.id = (p ->> 'output_id')::uuid),
    'files', (SELECT coalesce(jsonb_agg(jsonb_build_object('name', o.name, 'state', o.state, 'files', o.files) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements_text(CASE WHEN k.index_id IS NULL THEN '[]'::jsonb ELSE to_jsonb(ARRAY[k.index_id]) END || k.zips) WITH ORDINALITY q (id, n) JOIN public.tfai_output o ON o.company_id = k.company_id AND o.id = q.id::uuid)))
$fn$;

-- the order of the user: PACKAGE for any year, ARCHIVE for a FINALIZED one
CREATE FUNCTION public.tfai_cpa_package_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  k public.tfai_cpa_package;
  v_type text := coalesce(p ->> 'type', 'PACKAGE');
  v_papers jsonb;
  v_year int;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF v_type NOT IN ('PACKAGE', 'ARCHIVE') THEN PERFORM public.tfai_refuse('E-PACKAGE-TYPE', '{"field": "type"}'::jsonb); END IF;
  per := public.tfai_output_period(p_company, p);
  v_year := extract(year FROM per.end_date)::int;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-cpa-package:' || p_company, 0));
  SELECT * INTO k FROM public.tfai_cpa_package x WHERE x.company_id = p_company AND x.period_id = per.id AND x.type = v_type AND x.closed_at IS NULL;
  IF k.id IS NOT NULL THEN  -- one at a time: the running one is shown
    PERFORM public.tfai_cpa_step(ARRAY[p_company]);
    SELECT * INTO k FROM public.tfai_cpa_package x WHERE x.id = k.id;
    RETURN public.tfai_cpa_json(k) || jsonb_build_object('running', true, 'fiscal_year', v_year, 'period_end', per.end_date);
  END IF;
  IF v_type = 'ARCHIVE' THEN
    IF public.tfai_year_state(p_company, per) <> 'FINALIZED' THEN PERFORM public.tfai_refuse('E-PACKAGE-YEAR', jsonb_build_object('state', public.tfai_year_state(p_company, per))); END IF;
    SELECT coalesce(jsonb_agg(jsonb_build_object('part', o.folder, 'report', o.report, 'title', o.name, 'output_id', o.id) ORDER BY o.folder, o.name), '[]'::jsonb) INTO v_papers FROM public.tfai_output o
      WHERE o.company_id = p_company AND o.fiscal_year = v_year AND o.state IN ('WRITTEN', 'REQUESTED') AND (o.folder LIKE '40-CPA-Worksheets/%' OR o.folder LIKE '50-Corp-Reports/%') AND o.report <> 'CPA_ZIP';
    IF v_papers = '[]'::jsonb THEN PERFORM public.tfai_refuse('E-PACKAGE-EMPTY', '{}'::jsonb); END IF;
  ELSE
    v_papers := public.tfai_cpa_collect(p_company, p_user, per);
  END IF;
  INSERT INTO public.tfai_cpa_package (company_id, period_id, type, stage, papers, requested_by_id, requested_at) VALUES (p_company, per.id, v_type, 'COLLECT', v_papers, p_user, public.tfai_clock()) RETURNING * INTO k;
  PERFORM public.tfai_audit(p_company, p_user, CASE v_type WHEN 'ARCHIVE' THEN 'CPA_ARCHIVE_ORDERED' ELSE 'CPA_PACKAGE_ORDERED' END, 'cpa_package:' || k.id, jsonb_build_object('year', v_year, 'period_end', per.end_date));
  PERFORM public.tfai_cpa_step(ARRAY[p_company]);
  SELECT * INTO k FROM public.tfai_cpa_package x WHERE x.id = k.id;
  RETURN public.tfai_cpa_json(k) || jsonb_build_object('running', false, 'fiscal_year', v_year, 'period_end', per.end_date, 'blocked', (public.tfai_desk_home(p_company)).code);
END
$fn$;

-- What a page or an AI host shows for a year: the figures, what is missing, what applies, the packages
CREATE FUNCTION public.tfai_tax_worksheets_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  x jsonb;
  i jsonb;
  q jsonb := p;
  v_years jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  SELECT coalesce(jsonb_agg(jsonb_build_object('period_end', f.end_date, 'start', f.start_date, 'state', public.tfai_year_state(p_company, f)) ORDER BY f.end_date DESC), '[]'::jsonb) INTO v_years FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN';
  IF v_years = '[]'::jsonb THEN RETURN jsonb_build_object('years', v_years); END IF;
  IF p ? 'fiscal_year' THEN per := public.tfai_output_period(p_company, p);
  ELSE  -- the newest year that is over, else the newest
    SELECT f.* INTO per FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' ORDER BY f.end_date > public.tfai_today(), CASE WHEN f.end_date <= public.tfai_today() THEN f.end_date END DESC, f.end_date LIMIT 1;
  END IF;
  x := public.tfai_tax_calc(p_company, per);
  i := public.tfai_tax_instalments(p_company, per, x);
  RETURN jsonb_build_object('years', v_years, 'fiscal_year', extract(year FROM per.end_date)::int, 'period_end', per.end_date, 'start', per.start_date, 'year_state', public.tfai_year_state(p_company, per), 'draft', 'DRAFT - prepared for CPA review - not filed',
    'state', x -> 'state', 'missing', x -> 'missing', 'unsupported', x -> 'unsupported', 'questions', (x -> 'questions') || (i -> 'questions'), 'trial_balance', jsonb_build_object('state', x #> '{tb,state}', 'day', x #> '{tb,day}', 'debit', x #> '{tb,debit}', 'credit', x #> '{tb,credit}'),
    'totals', x -> 'totals', 'schedule_1', x -> 'sch1', 'net_income', x -> 'net_income', 'tax', x -> 'steps', 'cca', jsonb_build_object('claim', x #> '{cca,claim}', 'lines', (SELECT coalesce(jsonb_agg(l - 'assets'), '[]'::jsonb) FROM jsonb_array_elements(x #> '{cca,lines}') l)), 'applies', public.tfai_tax_applies(p_company, per, x),
    'instalments', jsonb_build_object('this', (i -> 'this') - 'rows', 'next', (i -> 'next') - 'rows', 'quarterly', i -> 'quarterly'),
    'compared', (SELECT coalesce(jsonb_agg(jsonb_build_object('basis', b.b, 'form', c.form, 'code', c.code, 'label', c.label, 'stated', c.stated, 'calculated', c.calculated, 'difference', c.difference, 'state', c.state)), '[]'::jsonb) FROM unnest('{FILED,ASSESSED}'::text[]) b (b) CROSS JOIN LATERAL public.tfai_tax_compare(p_company, per, x, b.b) c),
    'returns', (SELECT coalesce(jsonb_agg(to_jsonb(r)), '[]'::jsonb) FROM public.tfai_tax_returns(p_company, per) r),
    'packages', (SELECT coalesce(jsonb_agg(public.tfai_cpa_json(k) ORDER BY k.id DESC), '[]'::jsonb) FROM (SELECT * FROM public.tfai_cpa_package z WHERE z.company_id = p_company AND z.period_id = per.id ORDER BY z.id DESC LIMIT 4) k), 'blocked', (public.tfai_desk_home(p_company)).code);
END
$fn$;
