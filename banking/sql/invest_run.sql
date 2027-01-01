-- Step 7, statements of investment accounts (R-274, OD-198, criterion 15.31): the cash lines are read, checked and confirmed like bank lines; a purchase or a sale of a security carries its units.
-- From the confirmed lines the program counts, each time anew, how many units there are, their average cost and the gain or loss of every sale. The register of investments shows the result, the books get the entry.
-- What a person wrote into the register before stays: units that were there before the first statement, or what units were worth that came or left without money.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------- 1. What a statement says about securities
-- the same security under the same name, whatever its spaces, points and capital letters
CREATE FUNCTION public.tfai_security_key(p_name text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT left(coalesce(nullif(regexp_replace(upper(p_name), '[[:space:][:punct:]]', '', 'g'), ''), upper(btrim(p_name))), 120)
$fn$;
CREATE FUNCTION public.tfai_security_name(p_name text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT left(btrim(public.tfai_mask_digits(btrim(coalesce(p_name, '')))), 120) $fn$;
CREATE FUNCTION public.tfai_security_type(p_name text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN p_name ~* '\mGIC\M|guaranteed investment' THEN 'GIC' WHEN p_name ~* 'term deposit' THEN 'TERM_DEPOSIT' WHEN p_name ~* '\m(bond|debenture|debentures|t-bill|treasury bill)s?\M' THEN 'BOND' WHEN p_name ~* '\m(fund|etf|index)s?\M' THEN 'FUND' ELSE 'SHARES' END
$fn$;
-- two numbers of units that differ only by rounding
CREATE FUNCTION public.tfai_units_same(p_one numeric, p_other numeric) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT abs(p_one - p_other) <= least(0.001, greatest(abs(p_one), abs(p_other)) * 0.0001) $fn$;
CREATE FUNCTION public.tfai_units_text(p_units numeric) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT trim_scale(p_units)::text $fn$;
-- the names of the values that do not fit together; NULL when the statement says nothing about securities. Called after the form of every value was found right.
CREATE FUNCTION public.tfai_security_faults(p jsonb) RETURNS text[] LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH l AS (SELECT DISTINCT substring(k.x FROM '^line\.([^.]+)\.') AS n FROM jsonb_object_keys(p) k (x) WHERE k.x ~ '^line\.[^.]+\.(action|security|units)$'),
  v AS (SELECT l.n, upper(btrim(coalesce(p ->> ('line.' || l.n || '.action'), ''))) AS action, btrim(coalesce(p ->> ('line.' || l.n || '.security'), '')) AS security, coalesce(p ->> ('line.' || l.n || '.units'), '0')::numeric AS units, (p ->> ('line.' || l.n || '.amount'))::numeric AS amount FROM l),
  h AS (SELECT DISTINCT substring(k.x FROM '^holding\.([^.]+)\.') AS n FROM jsonb_object_keys(p) k (x) WHERE k.x ~ '^holding\.[^.]+\.'),
  b AS (SELECT 'line.' || v.n || '.action' AS k FROM v WHERE v.action NOT IN ('BUY', 'SELL', 'IN', 'OUT')
    UNION ALL SELECT 'line.' || v.n || '.security' FROM v WHERE v.security = ''
    UNION ALL SELECT 'line.' || v.n || '.units' FROM v WHERE v.units <= 0
    UNION ALL SELECT 'line.' || v.n || '.amount' FROM v WHERE v.amount IS NULL OR CASE v.action WHEN 'BUY' THEN v.amount >= 0 WHEN 'SELL' THEN v.amount <= 0 WHEN 'IN' THEN v.amount <> 0 WHEN 'OUT' THEN v.amount <> 0 ELSE false END
    UNION ALL SELECT 'holding.' || h.n || '.name' FROM h WHERE btrim(coalesce(p ->> ('holding.' || h.n || '.name'), '')) = ''
    UNION ALL SELECT 'holding.' || h.n || '.units' FROM h WHERE NOT p ? ('holding.' || h.n || '.units')
    UNION ALL SELECT 'holdings' WHERE coalesce(btrim(p ->> 'holdings'), '') !~ '^[0-9]{1,3}$' OR btrim(p ->> 'holdings') <> (SELECT count(*) FROM h)::text)
  SELECT CASE WHEN p ? 'holdings' OR EXISTS (SELECT 1 FROM l) OR EXISTS (SELECT 1 FROM h) THEN ARRAY(SELECT b.k FROM b ORDER BY b.k) END
$fn$;
-- what the reading of a statement says about securities: each line that buys, sells, brings or takes units, and what the account held on the last day
CREATE FUNCTION public.tfai_security_put_do(p_company uuid, p_user bigint, p_statement uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE st public.tfai_statement; v jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  SELECT s.* INTO st FROM public.tfai_statement s WHERE s.company_id = p_company AND s.id = p_statement;
  IF st.record_id IS NULL OR EXISTS (SELECT 1 FROM public.tfai_security_trade x WHERE x.company_id = p_company AND x.statement_id = st.id) OR EXISTS (SELECT 1 FROM public.tfai_security_holding x WHERE x.company_id = p_company AND x.statement_id = st.id) THEN RETURN; END IF;
  v := public.tfai_statement_reading_do(p_company, st.record_id);
  IF v ->> 'kind' IS DISTINCT FROM 'INVESTMENT_STATEMENT' THEN RETURN; END IF;
  v := v -> 'values';
  INSERT INTO public.tfai_security_trade (company_id, statement_id, n, line_id, account_id, day, action, security, security_key, units)
  SELECT p_company, st.id, q.i, t.id, st.account_id, public.tfai_iso_date(v ->> ('line.' || q.n || '.date')), upper(btrim(v ->> ('line.' || q.n || '.action'))), public.tfai_security_name(v ->> ('line.' || q.n || '.security')),
         public.tfai_security_key(public.tfai_security_name(v ->> ('line.' || q.n || '.security'))), (v ->> ('line.' || q.n || '.units'))::numeric
    FROM (SELECT l.n, row_number() OVER (ORDER BY CASE WHEN l.n ~ '^[0-9]{1,9}$' THEN l.n::int END NULLS LAST, l.n)::int AS i  -- the numbers that the import gave the lines
            FROM (SELECT DISTINCT substring(k.x FROM '^line\.([^.]+)\.amount$') AS n FROM jsonb_object_keys(v) k (x) WHERE k.x ~ '^line\.[^.]+\.amount$') l) q
    LEFT JOIN public.tfai_txn_line t ON t.company_id = p_company AND t.statement_id = st.id AND t.line_no = q.i WHERE v ->> ('line.' || q.n || '.action') IS NOT NULL;
  INSERT INTO public.tfai_security_holding (company_id, statement_id, n, security, security_key, units, cost_minor, value_minor)
  SELECT p_company, st.id, 0, NULL, NULL, 0, NULL, NULL WHERE v ? 'holdings'
  UNION ALL
  SELECT p_company, st.id, row_number() OVER (ORDER BY CASE WHEN h.n ~ '^[0-9]{1,9}$' THEN h.n::int END NULLS LAST, h.n)::int, public.tfai_security_name(v ->> ('holding.' || h.n || '.name')), public.tfai_security_key(public.tfai_security_name(v ->> ('holding.' || h.n || '.name'))),
         (v ->> ('holding.' || h.n || '.units'))::numeric, abs(public.tfai_reading_minor(v ->> ('holding.' || h.n || '.cost'), st.currency)), abs(public.tfai_reading_minor(v ->> ('holding.' || h.n || '.value'), st.currency))
    FROM (SELECT DISTINCT substring(k.x FROM '^holding\.([^.]+)\.') AS n FROM jsonb_object_keys(v) k (x) WHERE k.x ~ '^holding\.[^.]+\.name$') h;
END $fn$;

-- ---------------------------------------------------------------- 2. Units, average cost, gain
-- the entries of the register as persons wrote them; without a day as they are now
CREATE FUNCTION public.tfai_register_kept(p_company uuid, p_kind text, p_day date) RETURNS SETOF public.tfai_register_entry LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH k AS MATERIALIZED (SELECT max(l.acted_at) AS at FROM public.tfai_year_lock l WHERE l.company_id = p_company AND l.act = 'LOCK' AND l.year_end = public.tfai_year_locked(p_company, p_day))
  SELECT e.* FROM k CROSS JOIN public.tfai_register_entry e WHERE e.company_id = p_company AND e.kind = p_kind AND e.state = 'ACTIVE' AND (k.at IS NULL OR e.set_at <= k.at)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_register_entry n WHERE n.company_id = p_company AND n.item_id = e.item_id AND n.version_no > e.version_no AND (k.at IS NULL OR n.set_at <= k.at))
   ORDER BY e.id
$fn$;
-- a statement all of whose lines a person confirmed: only then its list of securities and the units that came or left without money count
CREATE FUNCTION public.tfai_statement_settled(p_company uuid, p_statement uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_statement s WHERE s.company_id = p_company AND s.id = p_statement AND s.balance_state = 'BALANCED')
     AND NOT EXISTS (SELECT 1 FROM public.tfai_txn_line l WHERE l.company_id = p_company AND l.statement_id = p_statement AND l.duplicate_of_id IS NULL
                        AND NOT EXISTS (SELECT 1 FROM public.tfai_line_confirmation_item i WHERE i.company_id = p_company AND i.line_id = l.id AND i.line_version = l.version_no))
$fn$;
-- The purchases and sales that count: the line is confirmed as it stands, is not the copy of another one, and money goes the way the reading said. Units without money on two statements of one account that overlap count once.
CREATE FUNCTION public.tfai_invest_trades(p_company uuid) RETURNS TABLE (statement_id uuid, n int, line_id uuid, account_id uuid, day date, action text, security text, security_key text, currency text, units numeric, minor bigint, from_day date, source_id uuid, set_by_id bigint, set_at timestamptz)
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH t AS MATERIALIZED (SELECT x.*, s.currency, s.period_start, s.source_id, s.imported_by, s.imported_at, a.kind AS account_kind FROM public.tfai_security_trade x JOIN public.tfai_statement s ON s.company_id = x.company_id AND s.id = x.statement_id AND s.balance_state = 'BALANCED'
      JOIN public.tfai_account a ON a.company_id = x.company_id AND a.id = x.account_id WHERE x.company_id = p_company)
  SELECT t.statement_id, t.n, t.line_id, t.account_id, l.posted_on, t.action, t.security, t.security_key, t.currency, t.units, l.amount_minor, t.period_start, t.source_id, t.imported_by::bigint, t.imported_at
    FROM t JOIN public.tfai_txn_line l ON l.company_id = t.company_id AND l.id = t.line_id AND l.duplicate_of_id IS NULL
    JOIN public.tfai_line_confirmation_item i ON i.company_id = l.company_id AND i.line_id = l.id AND i.line_version = l.version_no
   WHERE public.tfai_line_out(t.account_kind, l.effect) = (t.action = 'BUY')
  UNION ALL
  SELECT q.statement_id, q.n, NULL, q.account_id, q.day, q.action, q.security, q.security_key, q.currency, q.units, NULL, q.period_start, q.source_id, q.imported_by::bigint, q.imported_at
    FROM (SELECT DISTINCT ON (z.account_id, z.day, z.action, z.security_key, z.units, z.k) z.* FROM (SELECT t.*, row_number() OVER (PARTITION BY t.statement_id, t.day, t.action, t.security_key, t.units ORDER BY t.n) AS k FROM t WHERE t.line_id IS NULL) z
           WHERE public.tfai_statement_settled(p_company, z.statement_id) ORDER BY z.account_id, z.day, z.action, z.security_key, z.units, z.k, z.imported_at, z.statement_id) q
$fn$;
-- The entries of the register by hand that the statements take over, one for one: the same security, the same units, within five days of the line. came: the line that brought the units (a purchase, or units without money), went: the one that took them.
-- An entry that is still held always goes into the count: without such a line its units were there before the statements. One that was sold goes in only when a statement shows the sale. It is decided over all lines, so that every year sees the same.
-- An entry that says what units were worth that left without money, and that was bought when the statements already knew the security, brings no units of its own: they came with several lines, as after a split.
CREATE FUNCTION public.tfai_invest_lots(p_company uuid, p_day date) RETURNS TABLE (item_id uuid, security_key text, currency text, name text, bought date, units numeric, content jsonb, came text, came_by text, went text, went_by text, source_id uuid, set_by_id bigint, set_at timestamptz)
LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb; r record; c jsonb; w jsonb; v_used text[] := '{}';
BEGIN
  SELECT jsonb_agg(jsonb_build_object('ref', t.statement_id || ':' || t.n, 'day', t.day, 'action', t.action, 'key', t.security_key, 'currency', t.currency, 'units', t.units) ORDER BY t.day, t.from_day, t.n, t.statement_id) INTO v FROM public.tfai_invest_trades(p_company) t;
  IF v IS NULL THEN RETURN; END IF;
  FOR r IN SELECT q.* FROM (SELECT e.id, e.item_id, e.content, e.source_id, e.set_by_id, e.set_at, public.tfai_security_key(e.content ->> 'name') AS k, e.content ->> 'currency' AS cur, (e.content ->> 'quantity')::numeric AS units, (e.content ->> 'bought')::date AS bought, (e.content ->> 'sold')::date AS sold
             FROM public.tfai_register_kept(p_company, 'INVESTMENT', p_day) e WHERE e.content ? 'quantity') q
            WHERE EXISTS (SELECT 1 FROM jsonb_array_elements(v) z WHERE z.value ->> 'key' = q.k AND z.value ->> 'currency' = q.cur) ORDER BY q.bought, q.id LOOP
    c := (SELECT z.value FROM jsonb_array_elements(v) WITH ORDINALITY z (value, n) WHERE z.value ->> 'action' IN ('BUY', 'IN') AND z.value ->> 'key' = r.k AND z.value ->> 'currency' = r.cur AND (z.value ->> 'units')::numeric = r.units
             AND abs((z.value ->> 'day')::date - r.bought) <= 5 AND NOT (z.value ->> 'ref') = ANY (v_used) ORDER BY abs((z.value ->> 'day')::date - r.bought), z.n LIMIT 1);
    w := (SELECT z.value FROM jsonb_array_elements(v) WITH ORDINALITY z (value, n) WHERE z.value ->> 'action' IN ('SELL', 'OUT') AND z.value ->> 'key' = r.k AND z.value ->> 'currency' = r.cur AND (z.value ->> 'units')::numeric = r.units
             AND abs((z.value ->> 'day')::date - r.sold) <= 5 AND NOT (z.value ->> 'ref') = ANY (v_used) ORDER BY abs((z.value ->> 'day')::date - r.sold), z.n LIMIT 1);
    CONTINUE WHEN r.sold IS NOT NULL AND w IS NULL;
    v_used := v_used || array_remove(ARRAY[c ->> 'ref', w ->> 'ref'], NULL);
    item_id := r.item_id; security_key := r.k; currency := r.cur; name := public.tfai_security_name(r.content ->> 'name'); bought := r.bought; units := r.units; content := r.content;
    came := c ->> 'ref'; came_by := coalesce(c ->> 'action', CASE WHEN w ->> 'action' = 'OUT' AND r.bought >= (SELECT min((z.value ->> 'day')::date) - 5 FROM jsonb_array_elements(v) z WHERE z.value ->> 'action' IN ('BUY', 'IN') AND z.value ->> 'key' = r.k AND z.value ->> 'currency' = r.cur) THEN 'BUY' END); went := w ->> 'ref'; went_by := w ->> 'action'; source_id := r.source_id; set_by_id := r.set_by_id; set_at := r.set_at;
    RETURN NEXT;
  END LOOP;
END $fn$;
-- The history of every security, one row for each thing that happened up to the day, with what was held after it. A sale takes its share of the whole cost, so the cost is the average of all units of that security in one currency, over all accounts of the company.
-- what: OPEN (held before the statements), BUY, SELL, IN, OUT. state: SHORT when more leaves than is held (nothing is taken off then), NO_RATE when a value in Canadian dollars is not known. Units that leave without money leave their cost behind, until a person enters what they were worth.
CREATE FUNCTION public.tfai_invest_walk(p_company uuid, p_day date) RETURNS TABLE (security_key text, currency text, name text, seq int, what text, state text, day date, line_id uuid, lot uuid, account_id uuid, units numeric, minor bigint, cad bigint,
  out_cost bigint, out_cad bigint, out_tax bigint, held numeric, cost bigint, cost_cad bigint, cost_tax bigint, since date, source_id uuid, set_by_id bigint, set_at timestamptz) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE g record; q jsonb; e jsonb; i int; v_all boolean;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.tfai_security_trade x WHERE x.company_id = p_company) THEN RETURN; END IF;
  seq := 0;
  FOR g IN
    WITH t AS MATERIALIZED (SELECT x.* FROM public.tfai_invest_trades(p_company) x), l AS MATERIALIZED (SELECT x.* FROM public.tfai_invest_lots(p_company, p_day) x),
    v AS (SELECT t.security_key AS k, t.currency AS cur, t.security AS name, t.day, CASE t.action WHEN 'IN' THEN 0 ELSE 1 END AS first, t.from_day, t.n AS place,
                 jsonb_build_object('what', t.action, 'line', t.line_id, 'account', t.account_id, 'units', t.units, 'minor', t.minor, 'source', t.source_id, 'by', t.set_by_id, 'at', t.set_at) AS e
            FROM t WHERE t.action IN ('BUY', 'SELL') OR NOT EXISTS (SELECT 1 FROM l WHERE t.statement_id || ':' || t.n IN (l.came, l.went))
      UNION ALL SELECT l.security_key, l.currency, l.name, l.bought, 0, NULL, 0, jsonb_build_object('what', 'OPEN', 'lot', l.item_id, 'units', l.units, 'minor', l.content -> 'cost', 'cad', l.content -> 'cost_cad', 'tax', l.content -> 'tax_cost', 'source', l.source_id, 'by', l.set_by_id, 'at', l.set_at)
            FROM l WHERE l.came_by IS DISTINCT FROM 'BUY'
      UNION ALL SELECT l.security_key, l.currency, l.name, t.day, 1, t.from_day, t.n, jsonb_build_object('what', 'SELL', 'lot', l.item_id, 'account', t.account_id, 'units', t.units, 'minor', l.content -> 'proceeds', 'cad', l.content -> 'proceeds_cad', 'source', t.source_id, 'by', l.set_by_id, 'at', l.set_at)
            FROM l JOIN t ON t.statement_id || ':' || t.n = l.went WHERE l.went_by = 'OUT')
    SELECT v.k, v.cur, v.day, (array_agg(v.name ORDER BY v.from_day DESC NULLS LAST, v.place DESC))[1] AS name, jsonb_agg(v.e ORDER BY v.first, v.from_day NULLS FIRST, v.place, v.e ->> 'line', v.e ->> 'lot') AS list FROM v WHERE p_day IS NULL OR v.day <= p_day GROUP BY v.k, v.cur, v.day ORDER BY v.k, v.cur, v.day
  LOOP
    IF (g.k, g.cur) IS DISTINCT FROM (security_key, currency) THEN security_key := g.k; currency := g.cur; held := 0; cost := 0; cost_cad := 0; cost_tax := 0; since := NULL; END IF;
    name := g.name; day := g.day; q := g.list; i := 0;
    WHILE i < jsonb_array_length(q) LOOP
      e := q -> i; i := i + 1; what := e ->> 'what'; units := (e ->> 'units')::numeric; state := 'OK';
      IF what IN ('SELL', 'OUT') AND units > held AND NOT public.tfai_units_same(units, held) THEN
        IF NOT e ? 'again' AND i < jsonb_array_length(q) THEN q := q || jsonb_build_array(e || '{"again": true}'::jsonb); CONTINUE; END IF;  -- the purchase of the same day may be printed after it
        state := 'SHORT';
      END IF;
      seq := seq + 1; line_id := (e ->> 'line')::uuid; lot := (e ->> 'lot')::uuid; account_id := (e ->> 'account')::uuid; minor := (e ->> 'minor')::bigint; cad := NULL; out_cost := NULL; out_cad := NULL; out_tax := NULL;
      source_id := (e ->> 'source')::uuid; set_by_id := (e ->> 'by')::bigint; set_at := (e ->> 'at')::timestamptz;
      IF minor IS NOT NULL THEN cad := CASE WHEN currency = 'CAD' THEN minor ELSE coalesce((e ->> 'cad')::bigint, (public.tfai_settle_value(p_company, line_id, currency, day, minor) ->> 'cad')::bigint) END; END IF;
      v_all := units >= held OR public.tfai_units_same(units, held);
      IF what IN ('OPEN', 'BUY') THEN
        held := held + units; cost := cost + minor; cost_cad := cost_cad + cad; cost_tax := cost_tax + coalesce((e ->> 'tax')::bigint, cad); since := coalesce(since, day);
        IF cad IS NULL THEN state := 'NO_RATE'; END IF;
      ELSIF what = 'IN' THEN held := held + units; since := coalesce(since, day);
      ELSIF state = 'OK' AND what = 'OUT' THEN held := CASE WHEN v_all THEN 0 ELSE held - units END;
      ELSIF state = 'OK' THEN
        out_cost := CASE WHEN v_all THEN cost ELSE round(cost * units / held)::bigint END; out_cad := CASE WHEN v_all THEN cost_cad ELSE round(cost_cad * units / held)::bigint END; out_tax := CASE WHEN v_all THEN cost_tax ELSE round(cost_tax * units / held)::bigint END;
        IF cad IS NULL OR out_cad IS NULL THEN state := 'NO_RATE'; END IF;
        IF v_all THEN held := 0; cost := 0; cost_cad := 0; cost_tax := 0; ELSE held := held - units; cost := cost - out_cost; cost_cad := cost_cad - out_cad; cost_tax := cost_tax - out_tax; END IF;
      END IF;
      RETURN NEXT;
      IF held = 0 AND cost = 0 THEN since := NULL; END IF;
    END LOOP;
  END LOOP;
END $fn$;
-- Where every security stands on a day: what is held and its cost, what the newest confirmed statements say that is held, and the last value they give. outside: the register has an entry of it without its number of units, so the two cannot be compared.
CREATE FUNCTION public.tfai_invest_state(p_company uuid, p_day date) RETURNS TABLE (security_key text, currency text, name text, units numeric, cost bigint, cost_cad bigint, stated numeric, value bigint, value_day date, short_day date, outside boolean) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH d AS (SELECT coalesce(p_day, 'infinity'::date) AS z),
  s AS MATERIALIZED (SELECT x.id, x.account_id, x.currency, x.period_start, x.period_end FROM public.tfai_security_holding h JOIN public.tfai_statement x ON x.company_id = h.company_id AND x.id = h.statement_id WHERE h.company_id = p_company AND h.n = 0 AND public.tfai_statement_settled(p_company, x.id)),
  t AS MATERIALIZED (SELECT x.*, CASE WHEN x.action IN ('BUY', 'IN') THEN x.units ELSE -x.units END AS net FROM public.tfai_invest_trades(p_company) x),
  w AS MATERIALIZED (SELECT x.* FROM public.tfai_invest_walk(p_company, p_day) x),
  k AS (SELECT DISTINCT ON (w.security_key, w.currency) w.* FROM w ORDER BY w.security_key, w.currency, w.seq DESC),
  o AS (SELECT q.k AS security_key, q.cur AS currency, min(q.name) AS name, sum(q.units) AS units, sum(q.cost)::bigint AS cost, sum(q.cad)::bigint AS cad, bool_or(q.units IS NULL) AS outside
          FROM (SELECT public.tfai_security_key(e.content ->> 'name') AS k, e.content ->> 'currency' AS cur, e.content ->> 'name' AS name, (e.content ->> 'quantity')::numeric AS units, (e.content ->> 'cost')::bigint AS cost, CASE WHEN e.content ->> 'currency' = 'CAD' THEN (e.content ->> 'cost')::bigint ELSE (e.content ->> 'cost_cad')::bigint END AS cad
                  FROM d, public.tfai_register_kept(p_company, 'INVESTMENT', p_day) e WHERE (e.content ->> 'bought')::date <= d.z AND NOT coalesce((e.content ->> 'sold')::date <= d.z, false)) q GROUP BY 1, 2),
  u AS (SELECT DISTINCT ON (s.account_id) s.* FROM d, s WHERE s.period_start <= d.z ORDER BY s.account_id, s.period_end DESC, s.id),
  y AS (SELECT DISTINCT ON (s.account_id) s.* FROM d, s WHERE s.period_end <= d.z ORDER BY s.account_id, s.period_end DESC, s.id),
  m AS (SELECT k.security_key, k.currency FROM k UNION SELECT h.security_key, u.currency FROM u JOIN public.tfai_security_holding h ON h.company_id = p_company AND h.statement_id = u.id AND h.n > 0),
  v AS (SELECT h.security_key, y.currency, CASE WHEN bool_and(h.value_minor IS NOT NULL) THEN sum(h.value_minor)::bigint END AS value, min(y.period_end) AS day FROM y JOIN public.tfai_security_holding h ON h.company_id = p_company AND h.statement_id = y.id AND h.n > 0 GROUP BY 1, 2)
  SELECT m.security_key, m.currency, coalesce(k.name, (SELECT h.security FROM u JOIN public.tfai_security_holding h ON h.company_id = p_company AND h.statement_id = u.id AND h.security_key = m.security_key ORDER BY u.period_end DESC LIMIT 1)),
         CASE WHEN j.traded THEN coalesce(k.held, 0) ELSE coalesce(o.units, 0) END, CASE WHEN j.traded THEN coalesce(k.cost, 0) ELSE coalesce(o.cost, 0) END, CASE WHEN j.traded THEN CASE WHEN k.security_key IS NULL THEN 0 ELSE k.cost_cad END ELSE CASE WHEN o.security_key IS NULL THEN 0 ELSE o.cad END END,
         (SELECT sum(coalesce((SELECT sum(h.units) FROM public.tfai_security_holding h WHERE h.company_id = p_company AND h.statement_id = u.id AND h.security_key = m.security_key), 0)
                     + coalesce((SELECT sum(t.net) FROM t WHERE t.account_id = u.account_id AND t.security_key = m.security_key AND t.day > u.period_end AND t.day <= d.z), 0)
                     - coalesce((SELECT sum(t.net) FROM t WHERE t.account_id = u.account_id AND t.security_key = m.security_key AND t.day > d.z AND t.day <= u.period_end), 0)) FROM u WHERE u.currency = m.currency),
         CASE WHEN v.value IS NOT NULL THEN v.value END, CASE WHEN v.value IS NOT NULL THEN v.day END, (SELECT min(w.day) FROM w WHERE w.security_key = m.security_key AND w.currency = m.currency AND w.state = 'SHORT'), coalesce(o.outside, false)
    FROM d CROSS JOIN m CROSS JOIN LATERAL (SELECT EXISTS (SELECT 1 FROM t WHERE t.security_key = m.security_key AND t.currency = m.currency) AS traded) j LEFT JOIN k ON k.security_key = m.security_key AND k.currency = m.currency
    LEFT JOIN o ON o.security_key = m.security_key AND o.currency = m.currency LEFT JOIN v ON v.security_key = m.security_key AND v.currency = m.currency
$fn$;

-- ---------------------------------------------------------------- 3. The register of investments
-- the account of the ledger that holds the cost, by the name the reports use; none while the books are kept elsewhere
CREATE FUNCTION public.tfai_invest_account(p_company uuid) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT b.account FROM public.tfai_book_accounts(p_company) b JOIN public.tfai_chart_account a ON a.company_id = p_company AND a.id = b.account_id
   WHERE public.tfai_sale_own_books(p_company) AND a.state = 'ACTIVE' AND a.grp = 'ASSET' AND (a.purpose = 'INVESTMENT' OR a.purpose IS NULL AND lower(a.name) = 'investments') ORDER BY a.purpose IS NOT NULL DESC, a.changed_at, a.id LIMIT 1
$fn$;
-- The securities as entries of the register: one for what is held, one for every sale. They have no row in the table, their numbers are negative, and nobody can change them; they change with the statements.
CREATE FUNCTION public.tfai_invest_items(p_company uuid, p_day date) RETURNS SETOF public.tfai_register_entry LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_account text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.tfai_security_trade x WHERE x.company_id = p_company) THEN RETURN; END IF;
  v_account := public.tfai_invest_account(p_company);
  RETURN QUERY
  WITH w AS MATERIALIZED (SELECT x.*, x.seq = max(x.seq) OVER (PARTITION BY x.security_key, x.currency) AS last FROM public.tfai_invest_walk(p_company, p_day) x),
  l AS MATERIALIZED (SELECT DISTINCT ON (x.security_key, x.currency) x.security_key, x.currency, x.content FROM public.tfai_invest_lots(p_company, p_day) x ORDER BY x.security_key, x.currency, x.bought DESC, x.item_id),
  a AS (SELECT w.security_key, w.currency, left(string_agg(DISTINCT nullif(btrim(z.institution), ''), ', '), 120) AS institution, left(string_agg(DISTINCT z.display_name, ', '), 60) AS holding FROM w JOIN public.tfai_account z ON z.company_id = p_company AND z.id = w.account_id GROUP BY 1, 2),
  f AS (SELECT DISTINCT ON (w.security_key, w.currency) w.security_key, w.currency, w.source_id FROM w WHERE w.source_id IS NOT NULL ORDER BY w.security_key, w.currency, w.seq DESC),
  s AS (SELECT x.* FROM public.tfai_invest_state(p_company, p_day) x WHERE x.value IS NOT NULL),
  r AS (SELECT w.security_key, w.currency, w.name, NULL::uuid AS ref, w.seq, w.since, w.held AS units, w.cost, w.cost_cad, w.cost_tax, NULL::date AS sold, NULL::bigint AS proceeds, NULL::bigint AS proceeds_cad, coalesce(f.source_id, w.source_id) AS source_id, w.set_by_id, w.set_at
          FROM w LEFT JOIN f ON f.security_key = w.security_key AND f.currency = w.currency WHERE w.last AND (w.held > 0 OR w.cost <> 0)
        UNION ALL SELECT w.security_key, w.currency, w.name, coalesce(w.line_id, w.lot), w.seq, w.since, w.units, w.out_cost, w.out_cad, w.out_tax, w.day, w.minor, w.cad, w.source_id, w.set_by_id, w.set_at FROM w WHERE w.what = 'SELL' AND w.state <> 'SHORT')
  SELECT p_company, -(row_number() OVER (ORDER BY r.ref IS NOT NULL DESC, r.seq))::bigint, 'INVESTMENT'::text, md5(concat_ws('|', p_company, r.security_key, r.currency, coalesce(r.ref::text, 'OPEN')))::uuid, 1, 'ACTIVE'::text,
         jsonb_strip_nulls(jsonb_build_object('type', coalesce(l.content ->> 'type', public.tfai_security_type(r.name)), 'institution', coalesce(a.institution, l.content ->> 'institution', a.holding, r.name), 'name', r.name, 'holding', coalesce(a.holding, l.content ->> 'holding'), 'currency', r.currency, 'bought', r.since,
           'quantity', public.tfai_units_text(r.units), 'cost', r.cost, 'cost_cad', CASE WHEN r.currency <> 'CAD' THEN r.cost_cad END, 'tax_cost', CASE WHEN r.cost_tax IS DISTINCT FROM r.cost_cad THEN r.cost_tax END, 'rate', l.content -> 'rate', 'interest', l.content -> 'interest', 'matures', l.content -> 'matures',
           'value', CASE WHEN r.ref IS NULL THEN s.value END, 'value_day', CASE WHEN r.ref IS NULL THEN s.value_day END, 'sold', r.sold, 'proceeds', r.proceeds, 'proceeds_cad', CASE WHEN r.currency <> 'CAD' THEN r.proceeds_cad END, 'account', coalesce(v_account, l.content ->> 'account'))),
         r.source_id, 'Counted from the confirmed lines of the investment accounts.'::text, r.set_by_id, r.set_at
    FROM r LEFT JOIN l ON l.security_key = r.security_key AND l.currency = r.currency LEFT JOIN a ON a.security_key = r.security_key AND a.currency = r.currency LEFT JOIN s ON s.security_key = r.security_key AND s.currency = r.currency;
END $fn$;
-- the register as every report reads it: what persons wrote, less what the statements took over, and what is counted from the statements
CREATE OR REPLACE FUNCTION public.tfai_register_at(p_company uuid, p_kind text, p_day date) RETURNS SETOF public.tfai_register_entry LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT q.* FROM (SELECT e.* FROM public.tfai_register_kept(p_company, p_kind, p_day) e WHERE p_kind <> 'INVESTMENT' OR NOT e.item_id = ANY (ARRAY(SELECT l.item_id FROM public.tfai_invest_lots(p_company, p_day) l))
    UNION ALL SELECT i.* FROM public.tfai_invest_items(p_company, p_day) i WHERE p_kind = 'INVESTMENT') q ORDER BY q.id
$fn$;
CREATE OR REPLACE FUNCTION public.tfai_register_now(p_company uuid, p_kind text) RETURNS SETOF public.tfai_register_entry LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT e.* FROM public.tfai_register_at(p_company, p_kind, NULL) e ORDER BY e.id $fn$;
-- What keeps a year from being marked as reviewed: more units sold than are held, units that differ from the statement, and units that left without money while their cost is still there. Each has its remedy in the register.
CREATE FUNCTION public.tfai_invest_points(p_company uuid, per public.tfai_fiscal_period) RETURNS SETOF jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH d AS (SELECT least(per.end_date, public.tfai_today()) AS z), s AS MATERIALIZED (SELECT x.* FROM d, public.tfai_invest_state(p_company, d.z) x)
  SELECT jsonb_build_object('code', 'SECURITY_SHORT', 'name', w.name, 'day', w.day, 'units', public.tfai_units_text(w.units), 'held', public.tfai_units_text(w.held)) FROM d, public.tfai_invest_walk(p_company, d.z) w WHERE w.state = 'SHORT' AND w.day >= per.start_date
  UNION ALL SELECT jsonb_build_object('code', 'HOLDING_DIFFERS', 'name', s.name, 'day', d.z, 'units', public.tfai_units_text(s.stated), 'held', public.tfai_units_text(s.units)) FROM d, s WHERE s.short_day IS NULL AND NOT s.outside AND s.stated IS NOT NULL AND NOT public.tfai_units_same(s.units, s.stated)
  UNION ALL SELECT jsonb_build_object('code', 'SECURITY_LEFT', 'name', s.name, 'day', d.z, 'amount_minor', s.cost, 'currency', s.currency) FROM d, s WHERE s.units = 0 AND s.cost <> 0
$fn$;
-- the securities of one year as the page Reconcile shows them
CREATE FUNCTION public.tfai_invest_shown(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('name', s.name, 'currency', s.currency, 'units', public.tfai_units_text(s.units), 'cost_minor', s.cost, 'cost_cad_minor', CASE WHEN s.currency <> 'CAD' THEN s.cost_cad END, 'average', CASE WHEN s.units > 0 THEN trim_scale(round(s.cost / 10::numeric ^ c.exponent / s.units, 4))::text END,
      'value_minor', s.value, 'value_day', s.value_day, 'stated', public.tfai_units_text(s.stated), 'state', CASE WHEN s.short_day IS NOT NULL THEN 'SHORT' WHEN s.units = 0 AND s.cost <> 0 THEN 'LEFT' WHEN s.outside OR s.stated IS NULL THEN 'OPEN' WHEN public.tfai_units_same(s.units, s.stated) THEN 'OK' ELSE 'DIFFERS' END, 'short_day', s.short_day)) ORDER BY lower(s.name), s.currency), '[]'::jsonb)
    FROM public.tfai_invest_state(p_company, least(per.end_date, public.tfai_today())) s JOIN public.tfai_currency c ON c.code = s.currency WHERE s.units <> 0 OR s.cost <> 0 OR s.stated <> 0 OR s.short_day IS NOT NULL
$fn$;

-- ---------------------------------------------------------------- 4. The entries in the books
-- a bank line whose entry is the purchase or the sale itself, written by the program
CREATE FUNCTION public.tfai_line_trade(p_company uuid, p_line uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_security_trade t JOIN public.tfai_entry_source q ON q.company_id = t.company_id AND q.event = 'BANK' AND q.source_kind = 'STATEMENT_LINE' AND q.source_id = t.line_id::text
    CROSS JOIN LATERAL (SELECT x.kind, x.origin, x.state FROM public.tfai_entry x WHERE x.company_id = t.company_id AND x.entry_no = q.entry_no ORDER BY x.version_no DESC LIMIT 1) e WHERE t.company_id = p_company AND t.line_id = p_line AND e.kind = 'TRANSFER' AND e.origin = 'PROGRAM' AND e.state = 'POSTED')
$fn$;
-- Writes the entry of every confirmed purchase and sale: a purchase moves its amount from the account to "Investments", never to a cost; a sale takes the average cost off "Investments", and the rest is gain or loss (interest for a term deposit).
-- It is called after every change of the lines or of the register and writes only what is different. A line that does not fit waits as "To be clarified"; what a person booked otherwise stays, and so does a closed year.
CREATE FUNCTION public.tfai_invest_book(p_company uuid, p_user bigint) RETURNS int LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_user bigint := coalesce(p_user, public.tfai_holder(p_company)); r record; v_value jsonb; v_entry jsonb; v_lines jsonb; v_rest bigint; n int := 0;
BEGIN
  IF v_user IS NULL OR NOT EXISTS (SELECT 1 FROM public.tfai_security_trade x WHERE x.company_id = p_company AND x.line_id IS NOT NULL) OR NOT EXISTS (SELECT 1 FROM public.tfai_book_years(p_company)) THEN RETURN 0; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0));
  FOR r IN SELECT l.*, e.id AS entry_id, e.kind AS entry_kind, w.what, w.state AS fits, w.out_cad, w.name FROM public.tfai_bank_lines(p_company, ARRAY(SELECT x.line_id FROM public.tfai_security_trade x WHERE x.company_id = p_company AND x.line_id IS NOT NULL), true) l
      JOIN public.tfai_entry e ON e.company_id = p_company AND e.entry_no = l.entry_no AND e.version_no = l.entry_version AND e.origin = 'PROGRAM' AND e.kind IN ('CLARIFY', 'TRANSFER')
      LEFT JOIN public.tfai_invest_walk(p_company, NULL) w ON w.line_id = l.line_id WHERE l.counts AND l.entry_state = 'POSTED' ORDER BY l.day, l.statement_id, l.line_no LOOP
    v_value := public.tfai_settle_value(p_company, r.line_id, r.currency, r.day, r.minor);
    CONTINUE WHEN v_value IS NULL;
    v_entry := public.tfai_bank_waits(p_company, v_user, r, v_value);  -- the bank side is the same; "To be clarified" stays when the line does not fit
    IF r.fits = 'OK' THEN
      IF r.what = 'BUY' THEN v_lines := jsonb_build_array(jsonb_build_object('account_id', public.tfai_book_account(p_company, v_user, 'INVESTMENT'), 'debit_minor', v_value -> 'cad'));
      ELSE
        v_rest := (v_value ->> 'cad')::bigint - r.out_cad;
        v_lines := CASE WHEN r.out_cad > 0 THEN jsonb_build_array(jsonb_build_object('account_id', public.tfai_book_account(p_company, v_user, 'INVESTMENT'), 'credit_minor', r.out_cad)) ELSE '[]'::jsonb END
          || CASE WHEN v_rest <> 0 THEN jsonb_build_array(jsonb_build_object('account_id', public.tfai_book_account(p_company, v_user, CASE WHEN public.tfai_security_type(r.name) IN ('GIC', 'TERM_DEPOSIT') THEN 'INTEREST' ELSE 'INVEST_GAIN' END), CASE WHEN v_rest > 0 THEN 'credit_minor' ELSE 'debit_minor' END, abs(v_rest))) ELSE '[]'::jsonb END;
      END IF;
      v_entry := v_entry || jsonb_build_object('kind', 'TRANSFER', 'lines', jsonb_build_array(v_entry #> '{lines,0}') || v_lines);
    END IF;
    CONTINUE WHEN r.entry_kind = v_entry ->> 'kind' AND (r.entry_kind = 'CLARIFY'
      OR (SELECT jsonb_agg(jsonb_build_array(q.account_id, q.debit_minor, q.credit_minor, q.foreign_minor, q.rate) ORDER BY q.line_no) FROM public.tfai_entry_line q WHERE q.company_id = p_company AND q.entry_id = r.entry_id)
       = (SELECT jsonb_agg(jsonb_build_array(z.x ->> 'account_id', coalesce((z.x ->> 'debit_minor')::bigint, 0), coalesce((z.x ->> 'credit_minor')::bigint, 0), (z.x ->> 'foreign_minor')::bigint, round((z.x ->> 'rate')::numeric, 8)) ORDER BY z.k) FROM jsonb_array_elements(v_entry -> 'lines') WITH ORDINALITY z (x, k)));
    PERFORM public.tfai_entry_write(p_company, v_user, v_entry || jsonb_build_object('entry_no', r.entry_no, 'version_no', r.entry_version,
      'reason', CASE WHEN v_entry ->> 'kind' = 'CLARIFY' THEN 'The units of this line no longer fit.' WHEN r.entry_kind = 'CLARIFY' THEN CASE r.what WHEN 'BUY' THEN 'A purchase of securities.' ELSE 'A sale of securities.' END ELSE 'The average cost or the rate changed.' END));
    n := n + 1;
  END LOOP;
  RETURN n;
END $fn$;

DO $do$ DECLARE x text[]; f text; d text; pairs text[] := ARRAY[
  -- the values of an investment statement: units, and what the account holds
  ['public.tfai_extract_key_type(text)', $a$    WHEN p_key ~ '(^|\.)fx_rate$' THEN 'RATE'$a$, $a$    WHEN p_key ~ '(^|\.)fx_rate$' THEN 'RATE'
    WHEN p_key ~ '(^|\.)units$' THEN 'UNITS'
    WHEN p_key ~ '^holding\.[^.]+\.(cost|value)$' THEN 'AMOUNT'$a$],
  ['public.tfai_extract_validate(text,text,jsonb)', $a$            AND (x ->> 'value') !~ '^[0-9]{1,6}(\.[0-9]{1,10})?$' THEN
        bad := bad || (x ->> 'key');$a$, $a$            AND (x ->> 'value') !~ '^[0-9]{1,6}(\.[0-9]{1,10})?$' THEN
        bad := bad || (x ->> 'key');
      ELSIF public.tfai_extract_key_type(x ->> 'key') = 'UNITS' AND p_kind = 'INVESTMENT_STATEMENT' AND (x ->> 'value') !~ '^[0-9]{1,12}(\.[0-9]{1,10})?$' THEN
        bad := bad || (x ->> 'key');$a$],
  ['public.tfai_extract_validate(text,text,jsonb)', $a$  ELSIF p_kind IN ('INVOICE', 'BILL', 'RECEIPT') AND cardinality(bad) = 0 THEN$a$, $a$    IF p_kind = 'INVESTMENT_STATEMENT' AND cardinality(bad) = 0 THEN
      v_out := public.tfai_security_faults(vals);
      IF cardinality(v_out) = 0 THEN passed := passed || 'SECURITIES'::text;
      ELSIF v_out IS NOT NULL THEN failed := failed || jsonb_build_object('check', 'SECURITIES', 'keys', to_jsonb(v_out)); END IF;
    END IF;
  ELSIF p_kind IN ('INVOICE', 'BILL', 'RECEIPT') AND cardinality(bad) = 0 THEN$a$],
  ['public.tfai_statement_from_reading(jsonb)', $a$  IF rd ->> 'kind' NOT IN ('BANK_STATEMENT', 'CARD_STATEMENT') THEN$a$, $a$  IF rd ->> 'kind' NOT IN ('BANK_STATEMENT', 'CARD_STATEMENT', 'INVESTMENT_STATEMENT') THEN$a$],
  ['public.tfai_statement_from_reading(jsonb)', $a$  IF (rd ->> 'kind' = 'CARD_STATEMENT') <> (acct.kind = 'CARD') THEN$a$, $a$  IF (rd ->> 'kind' = 'CARD_STATEMENT') <> (acct.kind = 'CARD') OR (rd ->> 'kind' = 'INVESTMENT_STATEMENT' AND acct.kind NOT IN ('OTHER_ASSET', 'BANK')) THEN$a$],
  ['public.tfai_statement_from_reading(jsonb)', $a$    RETURNING id INTO v_lid;
  END LOOP;$a$, $a$    RETURNING id INTO v_lid;
  END LOOP;
  IF rd ->> 'kind' = 'INVESTMENT_STATEMENT' THEN PERFORM public.tfai_security_put_do(v_cid, public.tfai_ctx_user_id(), v_sid); END IF;$a$],
  -- it is entered by the same step as a bank statement, where the books are kept here
  ['public.tfai_ai_steps_do(uuid,bigint,jsonb)', $a$        WHEN x.read_kind IN ('BANK_STATEMENT', 'CARD_STATEMENT') AND x.method LIKE 'AI:%' AND s.accepted_at IS NOT NULL THEN 'ENTER' END AS what$a$,
    $a$        WHEN (x.read_kind IN ('BANK_STATEMENT', 'CARD_STATEMENT') OR x.read_kind = 'INVESTMENT_STATEMENT' AND public.tfai_sale_own_books(p_company)) AND x.method LIKE 'AI:%' AND s.accepted_at IS NOT NULL THEN 'ENTER' END AS what$a$],
  ['public.tfai_rec_compute(uuid,public.tfai_fiscal_period,boolean,jsonb,jsonb)', $a$WHEN x.read_kind IN ('BANK_STATEMENT', 'CARD_STATEMENT') THEN 'NOT_ENTERED' END$a$, $a$WHEN x.read_kind IN ('BANK_STATEMENT', 'CARD_STATEMENT') OR v_own AND x.read_kind = 'INVESTMENT_STATEMENT' THEN 'NOT_ENTERED' END$a$],
  ['public.tfai_line_extras(uuid,date,date,uuid,jsonb)', $a$e.method LIKE 'AI:%' AND e.kind IN ('BANK_STATEMENT', 'CARD_STATEMENT')$a$, $a$e.method LIKE 'AI:%' AND (e.kind IN ('BANK_STATEMENT', 'CARD_STATEMENT') OR e.kind = 'INVESTMENT_STATEMENT' AND public.tfai_sale_own_books(p_company))$a$],
  ['public.tfai_line_extras(uuid,date,date,uuid,jsonb)', $a$a.company_id = p_company AND a.kind IN ('BANK', 'CARD') AND EXISTS$a$, $a$a.company_id = p_company AND EXISTS$a$],
  -- the entry of a purchase or a sale is written by the program, so the line may be corrected
  ['public.tfai_line_correct_do(uuid,bigint,jsonb)', $a$      IF v_used IS NOT NULL THEN PERFORM public.tfai_refuse('E-LINE-USED',$a$, $a$      IF v_used IS NOT NULL AND NOT (v_used = 'BOOKED' AND public.tfai_line_trade(p_company, o.id)) THEN PERFORM public.tfai_refuse('E-LINE-USED',$a$],
  -- what was sold must have left its account of the ledger, also when nothing else is held there
  ['public.tfai_register_account_gaps(uuid,public.tfai_fiscal_period)', $a$UNION ALL SELECT 'INVESTMENT', e.content ->> 'account', CASE WHEN e.content ->> 'currency' = 'CAD'$a$, $a$UNION ALL SELECT 'INVESTMENT', e.content ->> 'account', CASE WHEN (e.content ->> 'sold')::date <= d.z THEN 0 WHEN e.content ->> 'currency' = 'CAD'$a$],
  ['public.tfai_register_account_gaps(uuid,public.tfai_fiscal_period)', $a$(e.content ->> 'bought')::date <= d.z AND NOT coalesce((e.content ->> 'sold')::date <= d.z, false)$a$, $a$(e.content ->> 'bought')::date <= d.z$a$],
  -- the register: counted entries are marked, entries that the statements took over are shown, and a change of one is booked at once
  ['public.tfai_register_json(uuid,public.tfai_register_entry,public.tfai_fiscal_period)', $a$'item_id', e.item_id, 'kind', e.kind, 'name'$a$, $a$'item_id', e.item_id, 'counted', CASE WHEN e.id < 0 THEN true END, 'kind', e.kind, 'name'$a$],
  ['public.tfai_register_list_do(uuid,bigint,jsonb)', $a$CASE WHEN k.kind NOT IN ('CRA', 'RETURN', 'TAX_LINE') THEN per.end_date END) e),$a$, $a$CASE WHEN k.kind NOT IN ('CRA', 'RETURN', 'TAX_LINE') THEN per.end_date END) e)
      || (SELECT coalesce(jsonb_agg(public.tfai_register_json(p_company, k, per) || '{"absorbed": true}'::jsonb ORDER BY k.id), '[]'::jsonb) FROM public.tfai_register_kept(p_company, 'INVESTMENT', per.end_date) k WHERE k.item_id = ANY (ARRAY(SELECT l.item_id FROM public.tfai_invest_lots(p_company, per.end_date) l))),$a$],
  ['public.tfai_register_set_do(uuid,bigint,jsonb)', $a$SELECT * INTO e FROM public.tfai_register_now(p_company, v_kind) z WHERE z.content = c$a$, $a$SELECT * INTO e FROM public.tfai_register_kept(p_company, v_kind, NULL) z WHERE z.content = c$a$],
  ['public.tfai_register_set_do(uuid,bigint,jsonb)', $a$  RETURN jsonb_build_object('entries', v_out, 'recorded', v_n);$a$, $a$  IF v_n > 0 AND v_out @> '[{"kind": "INVESTMENT"}]'::jsonb THEN PERFORM public.tfai_invest_book(p_company, p_user); END IF;
  RETURN jsonb_build_object('entries', v_out, 'recorded', v_n);$a$],
  ['public.tfai_year_open(uuid,public.tfai_fiscal_period)', $a$y (x) WHERE own.yes) z)$a$, $a$y (x) WHERE own.yes) z
    UNION ALL SELECT 14, x FROM public.tfai_invest_points(p_company, per) x)$a$]
]; BEGIN FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP IF x[1] IS DISTINCT FROM f THEN IF f IS NOT NULL THEN EXECUTE d; END IF; f := x[1]; EXIT WHEN f = ''; d := pg_get_functiondef(f::regprocedure); END IF; IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2]; END IF; d := replace(d, x[2], x[3]); END LOOP; END
$do$;

DO $own$ DECLARE f regprocedure; BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ '^tfai_(security_|units_|invest_|register_kept$|statement_settled$|line_trade$)' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    IF f::text ~ '^(public\.)?tfai_security_put_do\(' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f); END IF;
  END LOOP;
END $own$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

UPDATE public.tfai_tool SET description = replace(description, 'A bank or card statement needs no confirmation once extraction_verify accepted it.', 'A bank or card statement needs no confirmation once extraction_verify accepted it. A statement of an investment account (kind INVESTMENT_STATEMENT) is read like a bank statement of its cash: opening_balance, closing_balance, period_start, period_end and every line in the printed order with date, description and amount, money out with a minus sign. A line that buys or sells a security also has line.1.action (BUY or SELL), line.1.security and line.1.units; units that come or leave without money, as in a split, have the action IN or OUT and the amount 0.00. A distribution that is reinvested is two lines, the distribution and the purchase. holdings is the number of securities held at the end (0 when there is none), with holding.1.name, holding.1.units, holding.1.cost and holding.1.value for each. Use one and the same name for a security everywhere.')
 WHERE name = 'extraction_submit';
UPDATE public.tfai_tool SET description = replace(description, 'A confirmed reading of a PDF bank or card statement is imported with record_id.', 'A confirmed reading of a PDF bank, card or investment statement is imported with record_id.') WHERE name = 'statement_import';
DO $says$ BEGIN
  IF (SELECT count(*) FROM public.tfai_tool t WHERE t.name = 'extraction_submit' AND t.description LIKE '%holding.1.name%' OR t.name = 'statement_import' AND t.description LIKE '%card or investment statement%') <> 2 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: tfai_tool'; END IF;
END $says$;
