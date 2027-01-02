-- TFAI-DEC-NEXT-007, block 7.4 (R-267, R-274): the accounts of the ledger, and the comparison of every bank and card account with its last statement.
-- An account below another one takes over its group and its CRA code; another code asks for a reason; an account with a balance is not archived (F-508).
-- The comparison never makes an entry: it shows the balance of the statement, the balance of the books on the same day, what no statement shows yet, what is not in the books yet, and the difference that is left.
-- A year with a difference cannot be marked as reviewed. Investment accounts, lines of credit and loans take part like bank accounts and cards when the books are kept here.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---- 1. the accounts
-- the balance of an account at the end of the last year that has begun and whose books are kept here; NULL: it is not known
CREATE FUNCTION public.tfai_acct_balance(p_company uuid, p_account uuid) RETURNS bigint LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_period uuid; v_sum numeric; n int; v_today date := public.tfai_today();
BEGIN
  SELECT y.period_id INTO v_period FROM public.tfai_book_years(p_company) y ORDER BY y.start_date <= v_today DESC, abs(y.start_date - v_today) LIMIT 1;
  IF v_period IS NULL THEN RETURN 0; END IF;
  SELECT count(*), CASE WHEN bool_and(b.closing IS NOT NULL) THEN sum(b.closing) END INTO n, v_sum FROM public.tfai_book_balance(p_company, v_period) b WHERE b.account_id = p_account;
  RETURN CASE WHEN n = 0 THEN 0 ELSE v_sum END;
END $fn$;
-- the accounts below an account, all levels
CREATE FUNCTION public.tfai_acct_below(p_company uuid, p_account uuid) RETURNS SETOF uuid LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH RECURSIVE t AS (SELECT c.id, 1 AS n FROM public.tfai_chart_account c WHERE c.company_id = p_company AND c.parent_id = p_account
    UNION ALL SELECT c.id, t.n + 1 FROM public.tfai_chart_account c JOIN t ON c.parent_id = t.id WHERE c.company_id = p_company AND t.n < 6)
  SELECT t.id FROM t
$fn$;
-- how many accounts stand above an account
CREATE FUNCTION public.tfai_acct_depth(p_company uuid, p_account uuid) RETURNS int LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH RECURSIVE t AS (SELECT c.parent_id, 0 AS n FROM public.tfai_chart_account c WHERE c.company_id = p_company AND c.id = p_account
    UNION ALL SELECT c.parent_id, t.n + 1 FROM public.tfai_chart_account c JOIN t ON c.id = t.parent_id WHERE c.company_id = p_company AND t.n < 6)
  SELECT max(t.n) FROM t
$fn$;
CREATE FUNCTION public.tfai_acct_group_name(p_group text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE p_group WHEN 'ASSET' THEN 'Assets' WHEN 'LIABILITY' THEN 'Liabilities' WHEN 'EQUITY' THEN 'Equity' WHEN 'INCOME' THEN 'Income' WHEN 'EXPENSE' THEN 'Costs' END
$fn$;
-- What is wrong with a CRA code for a group (F-508). The totals are written by the program and are no code of an account.
CREATE FUNCTION public.tfai_acct_code_says(p_code text, p_group text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN p_code !~ '^[0-9]{4}$' THEN 'A CRA code has four digits.'
              WHEN p_code IN ('2599', '3499', '3620', '3849', '8299', '9368', '9999') THEN 'The code ' || p_code || ' is a total of the CRA. Choose the code of one account.'
              WHEN g.grp IS NULL THEN 'The list of the CRA has no account with the code ' || p_code || '.'
              WHEN g.grp IS DISTINCT FROM p_group THEN p_code || ' is ' || CASE g.grp WHEN 'ASSET' THEN 'an asset code' WHEN 'LIABILITY' THEN 'a liability code' WHEN 'EQUITY' THEN 'an equity code' WHEN 'INCOME' THEN 'an income code' ELSE 'a cost code' END
                || '. The group is ' || public.tfai_acct_group_name(p_group) || '.' END
    FROM (SELECT CASE WHEN p_code ~ '^[0-9]{4}$' THEN public.tfai_chart_group(p_code, NULL) END AS grp) g
$fn$;

-- What a person wrote about an account, read against the accounts of the company: v holds name, group, parent and code as they would be stored, and left_out for an account that is left out of the return on purpose. o is the account as it is, empty for a new one.
CREATE FUNCTION public.tfai_acct_value(p_company uuid, o public.tfai_chart_account, p_values jsonb, p_reason text, OUT v jsonb, OUT faults jsonb, OUT asks boolean) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE u public.tfai_chart_account; x record; v_new boolean := o.id IS NULL; v_name text := o.name; v_group text := o.grp; v_code text := o.gifi_code; v_parent uuid := o.parent_id; t text; k text; v_moved boolean := false; v_left boolean;
BEGIN
  faults := '[]'; asks := false; v := '{}';
  p_values := coalesce(p_values, '{}');
  FOREACH k IN ARRAY '{group,parent,code,left_out}'::text[] LOOP
    IF p_values ? k AND jsonb_typeof(p_values -> k) NOT IN ('string', 'null') THEN faults := faults || public.tfai_trade_fault(k, 'F-508', 'A text is expected.'); END IF;
  END LOOP;
  IF jsonb_typeof(p_values -> 'left_out') = 'string' AND p_values ->> 'left_out' NOT IN ('', 'YES', 'NO') THEN faults := faults || public.tfai_trade_fault('left_out', 'F-508', 'Choose yes or no.'); END IF;
  IF faults <> '[]'::jsonb THEN RETURN; END IF;
  -- the name
  IF v_new OR p_values ? 'name' THEN
    SELECT q.v, q.faults INTO x FROM public.tfai_sale_value(p_company, 'name', 'LINE:80', 'F-508', p_values -> 'name') q;
    IF x.faults <> '[]'::jsonb THEN
      IF p_values ->> 'name' IS DISTINCT FROM o.name THEN faults := faults || x.faults; END IF;
    ELSIF coalesce(x.v #>> '{}', '') = '' THEN faults := faults || public.tfai_trade_fault('name', 'F-508', 'Enter the name of the account.');
    ELSE
      v_name := x.v #>> '{}';
      IF EXISTS (SELECT 1 FROM public.tfai_chart_account c WHERE c.company_id = p_company AND c.state = 'ACTIVE' AND lower(c.name) = lower(v_name) AND c.id IS DISTINCT FROM o.id) THEN
        faults := faults || public.tfai_trade_fault('name', 'F-508', 'There is an account with this name already.');
      END IF;
    END IF;
  END IF;
  -- the account above it, and with it the group
  IF p_values ? 'parent' THEN
    t := btrim(coalesce(p_values ->> 'parent', '')); v_parent := public.tfai_uuid(t);
    IF t <> '' AND v_parent IS NULL THEN faults := faults || public.tfai_trade_fault('parent', 'F-508', 'Choose an account of the same group.'); END IF;
  END IF;
  v_moved := v_parent IS DISTINCT FROM o.parent_id;
  t := nullif(btrim(coalesce(p_values ->> 'group', '')), '');
  IF v_parent IS NOT NULL THEN
    SELECT c.* INTO u FROM public.tfai_chart_account c WHERE c.company_id = p_company AND c.id = v_parent;
    IF u.id IS NULL OR v_moved AND (u.state <> 'ACTIVE' OR u.id = o.id OR u.id IN (SELECT public.tfai_acct_below(p_company, o.id)) OR public.tfai_acct_depth(p_company, u.id) > 3) OR t IS NOT NULL AND t <> u.grp THEN
      IF NOT faults @> '[{"field": "parent"}]' THEN faults := faults || public.tfai_trade_fault('parent', 'F-508', 'Choose an account of the same group.'); END IF;
    ELSE v_group := u.grp; END IF;
  ELSIF t IS NOT NULL THEN v_group := t; END IF;
  IF coalesce(v_group, '') <> ALL ('{ASSET,LIABILITY,EQUITY,INCOME,EXPENSE}'::text[]) THEN
    IF NOT faults @> '[{"field": "parent"}]' THEN faults := faults || public.tfai_trade_fault('group', 'F-508', 'Choose the group of the account.'); END IF;
    v_group := NULL;
  ELSIF NOT v_new AND v_group <> o.grp THEN
    t := CASE WHEN o.special IS NOT NULL OR o.purpose IS NOT NULL THEN 'The program uses this account. Its group stays.'
              WHEN EXISTS (SELECT 1 FROM public.tfai_entry_line l WHERE l.company_id = p_company AND l.account_id = o.id) THEN 'The account has entries. Its group stays.'
              WHEN EXISTS (SELECT 1 FROM public.tfai_acct_below(p_company, o.id)) THEN 'There are accounts below this one. Its group stays.' END;
    IF t IS NOT NULL THEN faults := faults || public.tfai_trade_fault('group', 'F-508', t); END IF;
  END IF;
  -- the code: the one of the account above, or another one of the same group
  IF u.id IS NOT NULL AND (v_new OR v_moved) THEN v_code := u.gifi_code; END IF;
  t := btrim(coalesce(p_values ->> 'code', ''));
  IF t <> '' THEN v_code := t; ELSIF p_values ? 'code' AND u.id IS NULL THEN v_code := NULL; ELSIF p_values ? 'code' THEN v_code := u.gifi_code; END IF;
  -- an account that belongs into no line of the return keeps the mark until it gets a code
  v_left := CASE WHEN p_values ? 'left_out' THEN coalesce(p_values ->> 'left_out', '') = 'YES' ELSE coalesce(o.no_code, false) AND t = '' END;
  IF v_left AND t <> '' THEN faults := faults || public.tfai_trade_fault('left_out', 'F-508', 'An account with a CRA code is not left out. Clear the code or this mark.'); ELSIF v_left THEN v_code := NULL; END IF;
  IF v_code IS NOT NULL AND v_group IS NOT NULL THEN
    t := public.tfai_acct_code_says(v_code, v_group);
    IF t IS NOT NULL AND (v_new OR (v_code, v_group) IS DISTINCT FROM (o.gifi_code, o.grp)) THEN faults := faults || public.tfai_trade_fault('code', 'F-508', t); END IF;
  END IF;
  asks := CASE WHEN v_new THEN u.id IS NOT NULL AND v_code IS DISTINCT FROM u.gifi_code ELSE v_group IS DISTINCT FROM o.grp OR (o.gifi_code IS NOT NULL AND v_code IS DISTINCT FROM o.gifi_code) END OR (v_left AND NOT coalesce(o.no_code, false));
  IF asks AND length(coalesce(p_reason, '')) < 3 THEN faults := faults || public.tfai_trade_fault('reason', 'F-507', 'Enter the reason, at least 3 characters.'); END IF;
  v := jsonb_build_object('name', v_name, 'group', v_group, 'parent', v_parent, 'code', v_code) || CASE WHEN v_left THEN '{"left_out": "YES"}'::jsonb ELSE '{}'::jsonb END;
END $fn$;

-- the accounts of a year with their balances, in the order of the list: by code and name, an account below another one right after it
CREATE FUNCTION public.tfai_acct_rows(p_company uuid, per public.tfai_fiscal_period) RETURNS TABLE (id uuid, name text, names jsonb, grp text, code text, parent uuid, depth int, path text[], currency text, special text, state text, origin text, version_no int, bank uuid, balance bigint, known boolean, entries bigint)
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH RECURSIVE t AS (
    SELECT c.id, 0 AS depth, ARRAY[coalesce(c.gifi_code, '9999'), lower(c.name), c.id::text] AS path FROM public.tfai_chart_account c WHERE c.company_id = p_company AND c.parent_id IS NULL
    UNION ALL SELECT c.id, t.depth + 1, t.path || ARRAY[coalesce(c.gifi_code, '9999'), lower(c.name), c.id::text] FROM public.tfai_chart_account c JOIN t ON c.parent_id = t.id WHERE c.company_id = p_company AND t.depth < 6),
  b AS MATERIALIZED (SELECT q.account_id, bool_and(q.closing IS NOT NULL) AS known, sum(q.closing)::bigint AS closing FROM public.tfai_book_balance(p_company, per.id) q WHERE q.account_id IS NOT NULL GROUP BY 1),
  n AS MATERIALIZED (SELECT r.account_id, count(DISTINCT coalesce(r.entry_no::text, r.evidence::text)) AS n FROM public.tfai_book_row(p_company, per.start_date, per.end_date) r WHERE r.account_id IS NOT NULL GROUP BY 1)
  SELECT c.id, c.name, c.names, c.grp, c.gifi_code, c.parent_id, t.depth, t.path, c.currency, c.special, c.state, c.origin, c.version_no, c.bank_account_id,
         CASE WHEN b.account_id IS NULL THEN 0 WHEN b.known THEN CASE WHEN c.grp IN ('ASSET', 'EXPENSE') THEN b.closing ELSE -b.closing END END, b.account_id IS NULL OR b.known, coalesce(n.n, 0)
    FROM t JOIN public.tfai_chart_account c ON c.company_id = p_company AND c.id = t.id LEFT JOIN b ON b.account_id = c.id LEFT JOIN n ON n.account_id = c.id
$fn$;

CREATE FUNCTION public.tfai_acct_record(p_company uuid, c public.tfai_chart_account) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('id', c.id, 'name', c.name, 'names', nullif(c.names, '{}'::jsonb), 'group', c.grp, 'code', c.gifi_code, 'left_out', nullif(c.no_code, false), 'currency', c.currency, 'special', c.special, 'state', c.state, 'origin', c.origin, 'version_no', c.version_no, 'bank', c.bank_account_id,
    'fixed', (c.special IS NOT NULL OR c.purpose IS NOT NULL) OR NULL, 'used', EXISTS (SELECT 1 FROM public.tfai_entry_line l WHERE l.company_id = p_company AND l.account_id = c.id) OR NULL,
    'parent', (SELECT jsonb_build_object('id', u.id, 'name', u.name, 'names', nullif(u.names, '{}'::jsonb), 'code', u.gifi_code) FROM public.tfai_chart_account u WHERE u.company_id = p_company AND u.id = c.parent_id),
    'below', (SELECT jsonb_agg(jsonb_build_object('id', u.id, 'name', u.name, 'names', nullif(u.names, '{}'::jsonb), 'code', u.gifi_code, 'state', u.state) ORDER BY lower(u.name)) FROM public.tfai_chart_account u WHERE u.company_id = p_company AND u.parent_id = c.id),
    'outside', (SELECT jsonb_agg(m.source_name ORDER BY m.source_name) FROM public.tfai_account_match m WHERE m.company_id = p_company AND m.account_id = c.id AND NOT EXISTS (SELECT 1 FROM public.tfai_account_match n WHERE n.company_id = m.company_id AND n.source_key = m.source_key AND n.version_no > m.version_no)),
    'versions', (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('version_no', v.version_no, 'name', v.content ->> 'name', 'code', v.content ->> 'gifi_code', 'left_out', nullif((v.content ->> 'no_code')::boolean, false), 'group', v.content ->> 'grp', 'state', v.content ->> 'state', 'reason', v.reason, 'by', public.tfai_person_name(v.changed_by_id), 'at', v.changed_at)) ORDER BY v.version_no DESC)
                   FROM public.tfai_chart_account_version v WHERE v.company_id = p_company AND v.account_id = c.id)))
$fn$;
-- why an account cannot be archived now: NEEDED, BELOW or BALANCE; NULL when it can be
CREATE FUNCTION public.tfai_acct_kept(p_company uuid, c public.tfai_chart_account) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_sum bigint;
BEGIN
  IF c.special IN ('CLARIFY', 'RETAINED') OR EXISTS (SELECT 1 FROM public.tfai_account a WHERE a.company_id = p_company AND a.id = c.bank_account_id AND a.status = 'ACTIVE') THEN RETURN '{"reason": "NEEDED"}'; END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_chart_account u WHERE u.company_id = p_company AND u.parent_id = c.id AND u.state = 'ACTIVE') THEN RETURN '{"reason": "BELOW"}'; END IF;
  v_sum := public.tfai_acct_balance(p_company, c.id);
  RETURN CASE WHEN v_sum IS NULL THEN '{"reason": "BALANCE"}'::jsonb WHEN v_sum <> 0 THEN jsonb_build_object('reason', 'BALANCE', 'number', public.tfai_sale_money(CASE WHEN c.grp IN ('ASSET', 'EXPENSE') THEN v_sum ELSE -v_sum END, 'CAD')) END;
END $fn$;

CREATE FUNCTION public.tfai_acct_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE per public.tfai_fiscal_period; c public.tfai_chart_account; x record; v_view text := coalesce(p ->> 'view', CASE WHEN p ? 'id' THEN 'RECORD' ELSE 'LIST' END); v_state text := coalesce(p ->> 'state', 'ACTIVE'); v_group text := p ->> 'group'; v_q text := lower(public.tfai_clean_line(coalesce(p ->> 'q', '')));
  v_out jsonb; v_year jsonb; v_vals jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF v_view <> ALL ('{LIST,RECORD,FORM}'::text[]) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "view", "allowed": ["LIST", "RECORD", "FORM"]}'); END IF;
  IF v_state <> ALL ('{ACTIVE,ARCHIVED,ALL}'::text[]) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "state", "allowed": ["ACTIVE", "ARCHIVED", "ALL"]}'); END IF;
  IF v_group IS NOT NULL AND v_group <> ALL ('{ASSET,LIABILITY,EQUITY,INCOME,EXPENSE}'::text[]) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "group"}'); END IF;
  IF p ? 'id' THEN
    SELECT q.* INTO c FROM public.tfai_chart_account q WHERE q.company_id = p_company AND q.id = public.tfai_uuid(p ->> 'id');
    IF c.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
  END IF;
  IF p ? 'fiscal_year' OR p ? 'period_end' THEN per := public.tfai_output_period(p_company, p);
  ELSE SELECT f.* INTO per FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' ORDER BY f.start_date <= public.tfai_today() DESC, abs(f.start_date - public.tfai_today()) LIMIT 1; END IF;
  v_year := CASE WHEN per.id IS NOT NULL THEN jsonb_build_object('fiscal_year', public.tfai_fiscal_year_no(per), 'from', per.start_date, 'to', per.end_date, 'own', EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE y.period_id = per.id)) END;
  v_out := jsonb_build_object('view', v_view, 'today', public.tfai_today(), 'may', public.tfai_line_confirm_right(p_company, p_user), 'own_books', public.tfai_sale_own_books(p_company), 'year', v_year);

  IF v_view = 'LIST' THEN
    RETURN v_out || (WITH r AS MATERIALIZED (SELECT * FROM public.tfai_acct_rows(p_company, per)), m AS MATERIALIZED (SELECT q.id FROM public.tfai_chart_account q WHERE q.company_id = p_company AND q.no_code),
      s AS (SELECT r.*, CASE WHEN EXISTS (SELECT 1 FROM r z WHERE z.parent = r.id) THEN (SELECT CASE WHEN bool_and(z.known) THEN sum(z.balance)::bigint END FROM r z WHERE z.path[1:cardinality(r.path)] = r.path) END AS whole FROM r
             WHERE (v_state = 'ALL' OR r.state = v_state) AND (v_group IS NULL OR r.grp = v_group) AND (v_q = '' OR strpos(lower(r.name), v_q) > 0 OR r.code = v_q OR EXISTS (SELECT 1 FROM jsonb_each_text(r.names) n WHERE strpos(lower(n.value), v_q) > 0)))
      SELECT jsonb_build_object('state', v_state,
        'accounts', coalesce((SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', s.id, 'name', s.name, 'names', nullif(s.names, '{}'::jsonb), 'group', s.grp, 'code', s.code, 'left_out', CASE WHEN s.id IN (SELECT m.id FROM m) THEN true END, 'parent', s.parent, 'depth', s.depth, 'currency', s.currency, 'special', s.special, 'state', s.state, 'origin', s.origin,
            'version_no', s.version_no, 'balance_minor', s.balance, 'whole_minor', CASE WHEN s.whole IS DISTINCT FROM s.balance THEN s.whole END, 'entries', s.entries)) ORDER BY array_position('{ASSET,LIABILITY,EQUITY,INCOME,EXPENSE}'::text[], s.grp), s.path) FROM s), '[]'::jsonb),
        'groups', (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('group', g.grp, 'count', (SELECT count(*) FROM r WHERE r.grp = g.grp AND r.state = 'ACTIVE'), 'balance_minor', (SELECT CASE WHEN coalesce(bool_and(r.known), true) THEN coalesce(sum(r.balance), 0) END FROM r WHERE r.grp = g.grp))) ORDER BY g.n)
                     FROM unnest('{ASSET,LIABILITY,EQUITY,INCOME,EXPENSE}'::text[]) WITH ORDINALITY g (grp, n)),
        'counts', (SELECT jsonb_build_object('ACTIVE', count(*) FILTER (WHERE r.state = 'ACTIVE'), 'ARCHIVED', count(*) FILTER (WHERE r.state = 'ARCHIVED'), 'NO_CODE', count(*) FILTER (WHERE r.state = 'ACTIVE' AND r.code IS NULL AND coalesce(r.special, '') <> 'CLARIFY' AND r.id NOT IN (SELECT m.id FROM m))) FROM r),
        -- a ledger kept outside may hold accounts that no account here stands for
        'outside', CASE WHEN NOT coalesce((v_year ->> 'own')::boolean, true) THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('name', b.account, 'balance_minor', b.closing) ORDER BY lower(b.account)), '[]'::jsonb) FROM public.tfai_book_balance(p_company, per.id) b WHERE b.account_id IS NULL) END));
  END IF;

  IF v_view = 'RECORD' THEN
    IF c.id IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "id"}'); END IF;
    SELECT r.* INTO x FROM public.tfai_acct_rows(p_company, per) r WHERE r.id = c.id;
    RETURN v_out || jsonb_build_object('account', public.tfai_acct_record(p_company, c) || jsonb_strip_nulls(jsonb_build_object('balance_minor', x.balance, 'entries', x.entries, 'kept', CASE WHEN c.state = 'ACTIVE' THEN public.tfai_acct_kept(p_company, c) END)));
  END IF;

  -- FORM: what a person would store, with every fault, and the choices of the form
  IF p ? 'values' AND jsonb_typeof(p -> 'values') <> 'object' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "values"}'); END IF;
  v_vals := coalesce(p -> 'values', '{}');
  IF c.id IS NULL AND NOT v_vals ? 'parent' AND p ? 'parent' THEN v_vals := v_vals || jsonb_build_object('parent', p -> 'parent'); END IF;
  SELECT * INTO x FROM public.tfai_acct_value(p_company, c, v_vals, nullif(btrim(coalesce(p ->> 'reason', '')), ''));
  RETURN v_out || jsonb_strip_nulls(jsonb_build_object('account', CASE WHEN c.id IS NOT NULL THEN public.tfai_acct_record(p_company, c) END)) || jsonb_build_object('form', x.v, 'asks', x.asks, 'faults', CASE WHEN p ? 'values' THEN x.faults ELSE '[]'::jsonb END,
    'parents', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', r.id, 'name', r.name, 'names', nullif(r.names, '{}'::jsonb), 'group', r.grp, 'code', r.gifi_code)) ORDER BY array_position('{ASSET,LIABILITY,EQUITY,INCOME,EXPENSE}'::text[], r.grp), lower(r.name)), '[]'::jsonb)
                  FROM public.tfai_chart_account r WHERE r.company_id = p_company AND (r.id = c.parent_id OR r.state = 'ACTIVE' AND r.id IS DISTINCT FROM c.id AND coalesce(r.special, '') <> ALL ('{BANK,CARD,CLARIFY,RETAINED}'::text[]) AND public.tfai_acct_depth(p_company, r.id) <= 3
                     AND (c.id IS NULL OR r.grp = c.grp) AND NOT EXISTS (SELECT 1 FROM public.tfai_acct_below(p_company, c.id) z WHERE z = r.id))),
    'codes', (SELECT jsonb_agg(jsonb_build_object('code', q.gifi_code, 'group', q.grp, 'name', q.name, 'names', jsonb_build_object('zh-Hans', q.zh_hans, 'zh-Hant', q.zh_hant)) ORDER BY q.gifi_code) FROM (SELECT DISTINCT ON (s.gifi_code) s.* FROM public.tfai_chart_standard() s WHERE s.gifi_code IS NOT NULL ORDER BY s.gifi_code, s.ord) q));
END $fn$;

-- A person adds an account, changes it, archives it or takes it back. The writing itself is the one of chart_account_set.
CREATE FUNCTION public.tfai_acct_act_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_action text := coalesce(p ->> 'action', ''); v_id uuid := public.tfai_uuid(p ->> 'id'); v_new uuid := public.tfai_uuid(p ->> 'new_id'); c public.tfai_chart_account; o public.tfai_chart_account; x record; z record; r jsonb; v_reason text; v_faults jsonb; v_put jsonb; v_followed jsonb := '[]';
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  IF v_action <> ALL ('{ADD,CHANGE,ARCHIVE,RESTORE}'::text[]) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "action", "allowed": ["ADD", "CHANGE", "ARCHIVE", "RESTORE"]}'); END IF;
  IF NOT public.tfai_line_confirm_right(p_company, p_user) THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-book:' || p_company, 0));
  IF NOT public.tfai_sale_own_books(p_company) THEN PERFORM public.tfai_refuse('E-BOOK-SOURCE', '{"reason": "NOT_OWN_BOOKS"}'); END IF;
  v_reason := public.tfai_note_text(p, 'reason', 400, true);
  IF p ? 'values' AND jsonb_typeof(p -> 'values') <> 'object' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "values"}'); END IF;
  IF v_action = 'ADD' THEN
    IF v_new IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "new_id"}'); END IF;
    SELECT q.* INTO c FROM public.tfai_chart_account q WHERE q.company_id = p_company AND q.id = v_new;
    IF c.id IS NOT NULL THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'action', v_action, 'account', public.tfai_acct_record(p_company, c)); END IF;
  ELSE
    SELECT q.* INTO o FROM public.tfai_chart_account q WHERE q.company_id = p_company AND q.id = v_id;
    IF o.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
    IF (v_action = 'ARCHIVE' AND o.state = 'ARCHIVED') OR (v_action = 'RESTORE' AND o.state = 'ACTIVE') THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'action', v_action, 'account', public.tfai_acct_record(p_company, o)); END IF;
    IF public.tfai_int_field(p, 'version_no', 1, 1000000) IS DISTINCT FROM o.version_no THEN PERFORM public.tfai_refuse('E-STATE-TRANSITION', jsonb_build_object('version_no', o.version_no)); END IF;
  END IF;
  IF v_action IN ('ADD', 'CHANGE') THEN
    IF v_action = 'CHANGE' AND o.state <> 'ACTIVE' THEN PERFORM public.tfai_refuse('E-ACCOUNT-ARCHIVED', '{"field": "id"}'); END IF;
    SELECT * INTO x FROM public.tfai_acct_value(p_company, o, p -> 'values', v_reason);
    v_faults := x.faults;
    IF v_faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', v_faults)); END IF;
    v_put := jsonb_build_object('name', x.v -> 'name', 'group', x.v -> 'group', 'parent_id', coalesce(x.v ->> 'parent', ''), 'gifi_code', coalesce(x.v ->> 'code', ''), 'left_out', x.v ? 'left_out',
      'reason', coalesce(CASE WHEN length(v_reason) >= 3 THEN v_reason END, CASE WHEN v_action = 'ADD' THEN 'Account added.' WHEN x.v ->> 'name' IS DISTINCT FROM o.name THEN 'Name changed.' ELSE 'Account changed.' END));
    IF v_action = 'ADD' THEN v_put := v_put || jsonb_build_object('new_id', v_new);
    ELSE
      v_put := v_put || jsonb_build_object('account_id', o.id, 'version_no', o.version_no);
      IF x.v ->> 'name' IS DISTINCT FROM o.name THEN v_put := v_put || '{"names": {}}'; END IF;  -- the names in Chinese belong to the old name
    END IF;
  ELSE v_put := jsonb_build_object('action', v_action, 'account_id', o.id, 'version_no', o.version_no, 'reason', coalesce(CASE WHEN length(v_reason) >= 3 THEN v_reason END, CASE v_action WHEN 'ARCHIVE' THEN 'Account archived.' ELSE 'Account in use again.' END)); END IF;
  r := public.tfai_chart_account_set_do(p_company, p_user, v_put);
  SELECT q.* INTO c FROM public.tfai_chart_account q WHERE q.company_id = p_company AND q.id = (r ->> 'account_id')::uuid;
  -- the accounts below that had the same code go with it
  IF v_action = 'CHANGE' AND c.gifi_code IS DISTINCT FROM o.gifi_code AND o.gifi_code IS NOT NULL THEN
    FOR z IN SELECT q.id, q.version_no, q.name FROM public.tfai_chart_account q WHERE q.company_id = p_company AND q.id IN (SELECT public.tfai_acct_below(p_company, o.id)) AND q.gifi_code = o.gifi_code ORDER BY public.tfai_acct_depth(p_company, q.id), q.id LOOP
      PERFORM public.tfai_chart_account_set_do(p_company, p_user, jsonb_build_object('account_id', z.id, 'version_no', z.version_no, 'gifi_code', coalesce(c.gifi_code, ''), 'left_out', c.no_code, 'reason', v_put ->> 'reason'));
      v_followed := v_followed || to_jsonb(z.name);
    END LOOP;
  END IF;
  RETURN jsonb_build_object('outcome', r ->> 'outcome', 'action', v_action, 'account', public.tfai_acct_record(p_company, c), 'followed', v_followed);
END $fn$;

-- ---- 2. each account against its last statement
-- The entries of the books on one bank or card account, newest version, in the currency of the account; money into the account is positive, a new debt is negative.
CREATE FUNCTION public.tfai_book_money(p_company uuid, p_chart uuid, p_currency text, p_from date, p_to date) RETURNS TABLE (entry_no bigint, day date, kind text, says text, party text, amount bigint) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT e.entry_no, e.entry_date, e.kind, e.description, max(l.party), sum(CASE WHEN p_currency = 'CAD' THEN l.debit_minor - l.credit_minor WHEN l.currency = p_currency THEN sign(l.debit_minor - l.credit_minor)::int * l.foreign_minor ELSE 0 END)::bigint
    FROM public.tfai_entry_line l JOIN public.tfai_entry e ON e.company_id = l.company_id AND e.id = l.entry_id AND e.state = 'POSTED' AND e.entry_date BETWEEN p_from AND p_to
    JOIN public.tfai_book_years(p_company) y ON y.period_id = e.period_id
   WHERE l.company_id = p_company AND l.account_id = p_chart AND NOT EXISTS (SELECT 1 FROM public.tfai_entry n WHERE n.company_id = e.company_id AND n.entry_no = e.entry_no AND n.version_no > e.version_no)
   GROUP BY e.entry_no, e.entry_date, e.kind, e.description
$fn$;
-- The comparison on one day. p_first: the first day of the books here. p_base: what the account held before p_since; entries count from p_since on. p_balance: the balance of the statement on the day, a debt negative.
-- An entry that no line proves yet is not on a statement; a line that no entry of that day or before holds is not in the books. What is left after both is the difference, and an entry by journal or one with another amount than its line stays in it.
CREATE FUNCTION public.tfai_book_check_day(p_company uuid, p_account uuid, p_chart uuid, p_currency text, p_sign int, p_first date, p_since date, p_base bigint, p_day date, p_balance bigint, p_lists boolean) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH o AS MATERIALIZED (SELECT q.* FROM public.tfai_book_money(p_company, p_chart, p_currency, p_first, greatest(p_day, p_since)) q WHERE q.day <= p_day OR q.kind = 'OPENING'),
  st AS MATERIALIZED (SELECT s.id FROM public.tfai_recon_statements(p_company, p_account) s),
  l AS MATERIALIZED (SELECT t.id, t.statement_id, t.line_no, t.posted_on, t.description, p_sign * CASE t.effect WHEN 'INCREASE' THEN t.amount_minor ELSE -t.amount_minor END AS amount, q.entry_no, i.line_id IS NOT NULL AS confirmed
      FROM public.tfai_txn_line t JOIN st ON st.id = t.statement_id LEFT JOIN public.tfai_entry_source q ON q.company_id = t.company_id AND q.event = 'BANK' AND q.source_kind = 'STATEMENT_LINE' AND q.source_id = t.id::text
      LEFT JOIN public.tfai_line_confirmation_item i ON i.company_id = t.company_id AND i.line_id = t.id AND i.line_version = t.version_no
     WHERE t.company_id = p_company AND t.account_id = p_account AND t.duplicate_of_id IS NULL AND t.posted_on BETWEEN p_first AND p_day),
  h AS MATERIALIZED (SELECT l.entry_no, sum(l.amount)::bigint AS shown FROM l WHERE l.entry_no IS NOT NULL GROUP BY 1),
  x AS MATERIALIZED (SELECT o.*, h.shown, CASE WHEN h.entry_no IS NULL AND o.kind NOT IN ('JOURNAL', 'OPENING', 'EXCHANGE') THEN 'OPEN' WHEN h.entry_no IS NOT NULL AND h.shown <> o.amount THEN 'AMOUNT' WHEN h.entry_no IS NULL AND o.kind IN ('JOURNAL', 'EXCHANGE') THEN 'JOURNAL' END AS what
      FROM o LEFT JOIN h ON h.entry_no = o.entry_no WHERE o.amount <> 0 OR h.shown <> 0),
  w AS MATERIALIZED (SELECT l.* FROM l WHERE l.entry_no IS NULL OR NOT EXISTS (SELECT 1 FROM o WHERE o.entry_no = l.entry_no)),
  n AS (SELECT p_base + coalesce((SELECT sum(o.amount) FROM o WHERE o.day >= p_since), 0) AS books, coalesce((SELECT sum(x.amount) FROM x WHERE x.what = 'OPEN'), 0) AS open, coalesce((SELECT sum(w.amount) FROM w), 0) AS waits)
  SELECT jsonb_build_object('books_minor', p_sign * n.books, 'open_minor', p_sign * n.open, 'taken_minor', -p_sign * n.open, 'waits_minor', p_sign * n.waits, 'expected_minor', p_sign * (n.books - n.open + n.waits), 'difference_minor', p_sign * (n.books - p_balance - n.open + n.waits))
    || CASE WHEN p_lists THEN jsonb_build_object('open_count', (SELECT count(*) FROM x WHERE x.what = 'OPEN'), 'old_count', (SELECT count(*) FROM x WHERE x.what = 'OPEN' AND p_day - x.day > 60), 'waits_count', (SELECT count(*) FROM w), 'confirmed_count', (SELECT count(*) FROM w WHERE w.confirmed),
         'waits_from', (SELECT min(w.posted_on) FROM w WHERE w.confirmed), 'waits_to', (SELECT max(w.posted_on) FROM w WHERE w.confirmed),
         'open', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('entry_no', q.entry_no, 'day', q.day, 'kind', q.kind, 'says', q.says, 'party', q.party, 'amount_minor', p_sign * q.amount, 'days', p_day - q.day, 'old', p_day - q.day > 60 OR NULL)) ORDER BY q.day, q.entry_no), '[]'::jsonb) FROM (SELECT * FROM x WHERE x.what = 'OPEN' ORDER BY x.day, x.entry_no LIMIT 200) q),
         'odd', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('entry_no', q.entry_no, 'day', q.day, 'kind', q.kind, 'says', q.says, 'party', q.party, 'why', q.what, 'amount_minor', p_sign * q.amount, 'shown_minor', p_sign * q.shown)) ORDER BY q.day, q.entry_no), '[]'::jsonb) FROM (SELECT * FROM x WHERE x.what IN ('AMOUNT', 'JOURNAL') ORDER BY x.day, x.entry_no LIMIT 200) q),
         'waits', (SELECT coalesce(jsonb_agg(jsonb_build_object('line_id', q.id, 'statement_id', q.statement_id, 'line_no', q.line_no, 'day', q.posted_on, 'says', q.description, 'amount_minor', p_sign * q.amount, 'confirmed', q.confirmed) ORDER BY q.posted_on, q.line_no), '[]'::jsonb) FROM (SELECT * FROM w ORDER BY w.posted_on, w.line_no LIMIT 200) q)) ELSE '{}'::jsonb END
    FROM n
$fn$;

-- What an account in another currency held when its books began here, in that currency, a debt with a minus sign. The balances that are carried into a year are in Canadian dollars only: the foreign amounts are counted from the last
-- opening that a person recorded (known), else from the beginning of the books with what the first statement says about that day.
CREATE FUNCTION public.tfai_book_base(p_company uuid, a public.tfai_account, p_chart uuid, p_first date, p_to date, OUT since date, OUT known boolean, OUT stated boolean, OUT base bigint) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE f public.tfai_statement;
BEGIN
  SELECT s.* INTO f FROM public.tfai_recon_statements(p_company, a.id) s WHERE s.period_end >= p_first ORDER BY s.period_start, s.period_end, s.id LIMIT 1;
  SELECT coalesce(max(q.day), p_first), max(q.day) IS NOT NULL INTO since, known FROM public.tfai_book_money(p_company, p_chart, a.currency, p_first, p_to) q WHERE q.kind = 'OPENING';
  stated := NOT known AND f.id IS NOT NULL;
  base := CASE WHEN stated THEN CASE WHEN a.kind IN ('BANK', 'OTHER_ASSET') THEN 1 ELSE -1 END * (f.opening_minor + coalesce((SELECT sum(CASE t.effect WHEN 'INCREASE' THEN t.amount_minor ELSE -t.amount_minor END) FROM public.tfai_txn_line t
            WHERE t.company_id = p_company AND t.statement_id = f.id AND t.posted_on < p_first), 0)) ELSE 0 END;
END $fn$;

-- Every bank account, card, investment account, line of credit and loan of the company in a year whose books are kept here. The balances have the sign of the statement: what is owed on a card is positive.
CREATE FUNCTION public.tfai_book_check_rows(p_company uuid, per public.tfai_fiscal_period, p_account uuid DEFAULT NULL) RETURNS SETOF jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE k record; a public.tfai_account; st public.tfai_statement; f public.tfai_statement; v_open jsonb; v_first date; v_since date; v_sign int; v_day date; v_bal bigint; v_then bigint; v_from text; v_base bigint; v_known boolean; v_stopped int; j jsonb; b jsonb; d0 date; v_state text;
BEGIN
  SELECT min(y.start_date) INTO v_first FROM public.tfai_book_years(p_company) y WHERE y.start_date <= per.start_date;
  IF v_first IS NULL OR NOT EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE y.period_id = per.id) THEN RETURN; END IF;
  v_open := public.tfai_book_carried(p_company, per);
  FOR k IN SELECT c.id AS chart, c.name, c.names, c.bank_account_id FROM public.tfai_chart_account c WHERE c.company_id = p_company AND c.bank_account_id IS NOT NULL AND (p_account IS NULL OR c.bank_account_id = p_account)
             AND NOT EXISTS (SELECT 1 FROM public.tfai_chart_account z WHERE z.company_id = p_company AND z.bank_account_id = c.bank_account_id AND z.id <> c.id AND (z.state = 'ACTIVE', z.id) > (c.state = 'ACTIVE', c.id)) ORDER BY c.special, lower(c.name), c.id LOOP
    SELECT x.* INTO a FROM public.tfai_account x WHERE x.company_id = p_company AND x.id = k.bank_account_id;
    CONTINUE WHEN a.id IS NULL;
    v_sign := CASE WHEN a.kind IN ('BANK', 'OTHER_ASSET') THEN 1 ELSE -1 END; v_from := NULL;
    SELECT s.* INTO st FROM public.tfai_recon_statements(p_company, a.id) s WHERE s.period_start <= per.end_date AND s.period_end >= per.start_date AND public.tfai_statement_wait(p_company, s.id) IS NULL ORDER BY s.period_end DESC, s.period_start DESC, s.id LIMIT 1;
    SELECT count(*) INTO v_stopped FROM public.tfai_recon_statements(p_company, a.id) s WHERE s.period_start <= per.end_date AND s.period_end >= per.start_date AND public.tfai_statement_wait(p_company, s.id) IS NOT NULL;
    v_day := least(coalesce(st.period_end, greatest(public.tfai_today(), per.start_date)), per.end_date);
    -- what the account held when its books began here
    IF a.currency = 'CAD' THEN
      v_since := per.start_date;
      SELECT coalesce(sum((o.value ->> 2)::bigint), 0), coalesce(bool_and(o.value ->> 2 IS NOT NULL), true) INTO v_base, v_known FROM jsonb_array_elements(v_open) o WHERE public.tfai_uuid(o.value ->> 0) = k.chart;
    ELSE
      SELECT x.since, x.base, CASE WHEN x.stated THEN 'STATEMENT' END INTO v_since, v_base, v_from FROM public.tfai_book_base(p_company, a, k.chart, v_first, per.end_date) x;
      v_known := true;
    END IF;
    v_bal := CASE WHEN st.id IS NULL THEN NULL WHEN st.period_end <= per.end_date THEN st.closing_minor
                  ELSE st.opening_minor + coalesce((SELECT sum(CASE t.effect WHEN 'INCREASE' THEN t.amount_minor ELSE -t.amount_minor END) FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.statement_id = st.id AND t.posted_on <= per.end_date), 0) END;
    j := public.tfai_book_check_day(p_company, a.id, k.chart, a.currency, v_sign, v_first, v_since, v_base, v_day, v_sign * coalesce(v_bal, 0), true);
    b := NULL;
    IF st.id IS NULL THEN j := j - 'difference_minor' - 'expected_minor'; v_state := 'NO_STATEMENT';
    ELSIF NOT v_known THEN j := j - 'difference_minor' - 'books_minor' - 'expected_minor'; v_state := 'OPENING_OPEN';
    ELSE
      v_state := CASE WHEN (j ->> 'difference_minor')::bigint <> 0 THEN 'DIFFERENCE' WHEN (j ->> 'waits_count')::int > 0 THEN 'WAITS' ELSE 'OK' END;
      IF v_state = 'DIFFERENCE' AND a.currency = 'CAD' THEN  -- was the difference there from the start?
        SELECT s.* INTO f FROM public.tfai_recon_statements(p_company, a.id) s WHERE s.period_end >= per.start_date ORDER BY s.period_start, s.period_end, s.id LIMIT 1;
        d0 := greatest(per.start_date, f.period_start);
        v_then := f.opening_minor + coalesce((SELECT sum(CASE t.effect WHEN 'INCREASE' THEN t.amount_minor ELSE -t.amount_minor END) FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.statement_id = f.id AND t.posted_on < d0), 0);
        b := public.tfai_book_check_day(p_company, a.id, k.chart, a.currency, v_sign, v_first, v_since, v_base, d0 - 1, v_sign * v_then, false);
        b := CASE WHEN (b ->> 'difference_minor')::bigint <> 0 THEN jsonb_build_object('day', d0, 'statement_minor', v_then, 'books_minor', b -> 'books_minor', 'difference_minor', b -> 'difference_minor') END;
      END IF;
    END IF;
    RETURN NEXT jsonb_strip_nulls(jsonb_build_object('account_id', a.id, 'chart_id', k.chart, 'name', k.name, 'names', nullif(k.names, '{}'::jsonb), 'kind', a.kind, 'currency', a.currency, 'institution', nullif(a.institution, ''), 'last4', right(a.masked_identifier, 4), 'state', v_state, 'day', v_day,
      'statement_id', st.id, 'statement_from', st.period_start, 'statement_to', st.period_end, 'source_id', st.source_id, 'balance_minor', v_bal, 'stopped', nullif(v_stopped, 0), 'opening_from', v_from, 'opening', b)) || j;
  END LOOP;
END $fn$;

-- what of all this keeps the year from being marked as reviewed
CREATE FUNCTION public.tfai_book_check_points(p_company uuid, per public.tfai_fiscal_period) RETURNS SETOF jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH k AS MATERIALIZED (SELECT x FROM public.tfai_book_check_rows(p_company, per) x)
  SELECT jsonb_build_object('code', 'BOOKS_DIFFERENCE', 'account_id', k.x -> 'account_id', 'name', k.x -> 'name', 'amount_minor', k.x -> 'difference_minor', 'currency', k.x -> 'currency', 'day', k.x -> 'day') FROM k WHERE k.x ->> 'state' = 'DIFFERENCE'
  UNION ALL SELECT jsonb_build_object('code', 'BOOKS_OPENING_OPEN', 'account_id', k.x -> 'account_id', 'name', k.x -> 'name') FROM k WHERE k.x ->> 'state' = 'OPENING_OPEN'
  UNION ALL SELECT jsonb_build_object('code', 'LINES_NOT_BOOKED', 'account_id', k.x -> 'account_id', 'name', k.x -> 'name', 'count', k.x -> 'confirmed_count', 'from', k.x -> 'waits_from', 'to', k.x -> 'waits_to') FROM k WHERE (k.x ->> 'confirmed_count')::int > 0
  UNION ALL SELECT jsonb_build_object('code', 'LINES_CLARIFY', 'count', count(*), 'from', min(e.entry_date), 'to', max(e.entry_date)) FROM public.tfai_entry e WHERE e.company_id = p_company AND e.period_id = per.id AND e.kind = 'CLARIFY' AND e.state = 'POSTED'
     AND NOT EXISTS (SELECT 1 FROM public.tfai_entry n WHERE n.company_id = p_company AND n.entry_no = e.entry_no AND n.version_no > e.version_no) HAVING count(*) > 0
  UNION ALL SELECT jsonb_build_object('code', 'BILLS_WAIT', 'count', count(*)) FROM public.tfai_bill_waiting(p_company, NULL) b WHERE public.tfai_iso_date(b.doc ->> 'issue') BETWEEN per.start_date AND per.end_date HAVING count(*) > 0
  UNION ALL SELECT jsonb_build_object('code', 'PAY_RUNS_NOT_BOOKED', 'count', count(*), 'from', min(t.pay_date), 'to', max(t.pay_date)) FROM public.tfai_pay_period t WHERE t.company_id = p_company AND t.pay_date BETWEEN per.start_date AND per.end_date
     AND EXISTS (SELECT 1 FROM public.tfai_pay_line l WHERE l.company_id = p_company AND l.period_id = t.id AND l.state = 'FINAL') AND (public.tfai_act_entry(p_company, 'PAYROLL', t.id::text)).state IS DISTINCT FROM 'POSTED' HAVING count(*) > 0
  -- what the earlier books left on "To be clarified" stays a question until an entry here clears it
  UNION ALL SELECT jsonb_build_object('code', 'OPENING_CLARIFY', 'account_id', a.id, 'amount_minor', sum(o.debit - o.credit), 'day', per.start_date) FROM public.tfai_book_own(p_company, per.start_date, per.end_date) o JOIN public.tfai_chart_account a ON a.company_id = p_company AND a.id = o.account_id AND a.special = 'CLARIFY'
     WHERE o.kind <> 'CLARIFY' GROUP BY a.id HAVING bool_or(o.kind = 'OPENING') AND sum(o.debit - o.credit) <> 0
$fn$;

CREATE FUNCTION public.tfai_book_check_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE per public.tfai_fiscal_period; v_account uuid := public.tfai_uuid(p ->> 'account_id'); v_rows jsonb; v_own boolean;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  per := public.tfai_output_period(p_company, p);
  IF p ? 'account_id' AND NOT EXISTS (SELECT 1 FROM public.tfai_account a WHERE a.company_id = p_company AND a.id = v_account) THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "account_id"}'); END IF;
  v_own := EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE y.period_id = per.id);
  SELECT coalesce(jsonb_agg(x), '[]'::jsonb) INTO v_rows FROM public.tfai_book_check_rows(p_company, per, v_account) x;
  RETURN jsonb_build_object('today', public.tfai_today(), 'may', public.tfai_line_confirm_right(p_company, p_user), 'own_books', public.tfai_sale_own_books(p_company),
    'year', jsonb_build_object('fiscal_year', public.tfai_fiscal_year_no(per), 'from', per.start_date, 'to', per.end_date, 'own', v_own, 'stage', public.tfai_year_stage(p_company, per)), 'accounts', v_rows,
    'clarify', (SELECT count(*) FROM public.tfai_entry e WHERE e.company_id = p_company AND e.period_id = per.id AND e.kind = 'CLARIFY' AND e.state = 'POSTED' AND NOT EXISTS (SELECT 1 FROM public.tfai_entry n WHERE n.company_id = p_company AND n.entry_no = e.entry_no AND n.version_no > e.version_no)),
    'securities', public.tfai_invest_shown(p_company, per))
    || CASE WHEN v_own AND v_account IS NULL THEN jsonb_build_object('year_end', public.tfai_year_end_shown(p_company, per),
         'rest', jsonb_build_object('lines', (SELECT coalesce(sum((x.value ->> 'confirmed_count')::int), 0) FROM jsonb_array_elements(v_rows) x),
           'pay_runs', (SELECT coalesce(sum((x ->> 'count')::int), 0) FROM public.tfai_book_check_points(p_company, per) x WHERE x ->> 'code' = 'PAY_RUNS_NOT_BOOKED'))) ELSE '{}'::jsonb END;
END $fn$;

CREATE FUNCTION public.tfai_tool_book_account_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_acct_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_book_account_do(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_acct_act_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_book_check(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_book_check_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

-- the two functions that open an account of the company run with the rights of the caller, and the caller sees no ledger
CREATE FUNCTION public.tfai_acct_open_do(p_company uuid, p_user bigint) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF public.tfai_sale_own_books(p_company) THEN PERFORM public.tfai_chart_open(p_company, p_user); END IF;
END $fn$;

DO $do$ DECLARE x text[]; f text; d text; pairs text[] := ARRAY[
  -- an account below another one may have a code of its own; the web app names the id of a new account; an account with a balance, with accounts below it or with an open bank account behind it stays
  ['public.tfai_chart_account_set_do(uuid,bigint,jsonb)', $a$      a.grp := u.grp; a.gifi_code := u.gifi_code;
$a$, $a$      a.grp := u.grp;
      IF v_new OR a.parent_id IS DISTINCT FROM o.parent_id THEN a.gifi_code := u.gifi_code; END IF;
      IF p ? 'gifi_code' THEN
        a.gifi_code := nullif(btrim(p ->> 'gifi_code'), '');
        IF a.gifi_code IS NOT NULL AND (a.gifi_code !~ '^[0-9]{4}$' OR public.tfai_chart_group(a.gifi_code, NULL) IS DISTINCT FROM a.grp) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "gifi_code", "rule": "GROUP"}'); END IF;
      END IF;
$a$],
  ['public.tfai_chart_account_set_do(uuid,bigint,jsonb)', $a$    IF o.special IN ('CLARIFY', 'RETAINED') THEN PERFORM public.tfai_refuse('E-ACCOUNT-USED', '{"reason": "NEEDED"}'); END IF;
$a$, $a$    IF public.tfai_acct_kept(p_company, o) IS NOT NULL THEN PERFORM public.tfai_refuse('E-ACCOUNT-USED', public.tfai_acct_kept(p_company, o)); END IF;
$a$],
  ['public.tfai_chart_account_set_do(uuid,bigint,jsonb)', $a$    INSERT INTO public.tfai_chart_account (company_id, name, names, grp,$a$, $a$    INSERT INTO public.tfai_chart_account (id, company_id, name, names, grp,$a$],
  ['public.tfai_chart_account_set_do(uuid,bigint,jsonb)', $a$    VALUES (p_company, a.name, coalesce(a.names, '{}'),$a$, $a$    VALUES (coalesce(public.tfai_uuid(p ->> 'new_id'), gen_random_uuid()), p_company, a.name, coalesce(a.names, '{}'),$a$],
  -- investment accounts, lines of credit and loans have an account in the books too
  ['public.tfai_chart_open(uuid,bigint)', $a$q.currency, q.kind, q.id, 'STANDARD'$a$, $a$q.currency, CASE q.kind WHEN 'OTHER_ASSET' THEN 'BANK' WHEN 'OTHER_LIABILITY' THEN 'CARD' ELSE q.kind END, q.id, 'STANDARD'$a$],
  ['public.tfai_chart_open(uuid,bigint)', $a$CASE b.kind WHEN 'BANK' THEN 'ASSET' ELSE 'LIABILITY' END AS grp, CASE WHEN b.currency = 'CAD' THEN CASE b.kind WHEN 'BANK' THEN '1002' ELSE '2707' END END AS code,$a$,
    $a$CASE WHEN b.kind IN ('BANK', 'OTHER_ASSET') THEN 'ASSET' ELSE 'LIABILITY' END AS grp,
                 CASE WHEN b.kind = 'OTHER_LIABILITY' THEN CASE WHEN EXISTS (SELECT 1 FROM jsonb_array_elements(CASE WHEN jsonb_typeof((public.tfai_settings_accepted(p_company)).content -> 'accounts') = 'array' THEN (public.tfai_settings_accepted(p_company)).content -> 'accounts' ELSE '[]'::jsonb END) z WHERE public.tfai_uuid(z ->> 'account_id') = b.id AND z ->> 'F-061' = 'LOAN') THEN '3140' ELSE '2700' END
                      WHEN b.currency = 'CAD' THEN CASE WHEN b.kind IN ('BANK', 'OTHER_ASSET') THEN '1002' ELSE '2707' END END AS code,$a$],
  ['public.tfai_chart_open(uuid,bigint)', $a$FROM public.tfai_account b WHERE b.company_id = p_company AND b.kind IN ('BANK', 'CARD')$a$, $a$FROM public.tfai_account b WHERE b.company_id = p_company$a$],
  -- a new bank, card or investment account stands in the own books at once, not only with its first confirmed line
  ['public.tfai_r0_account_register(jsonb)', $a$  RETURN jsonb_build_object('account_id', v_id,$a$, $a$  PERFORM public.tfai_acct_open_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id());
  RETURN jsonb_build_object('account_id', v_id,$a$],
  ['public.tfai_settings_accept(integer,text,text[])', $a$  RETURN jsonb_build_object('version_no', v.version_no, 'state', 'ACCEPTED',$a$, $a$  IF v_applied ? 'accounts' THEN PERFORM public.tfai_acct_open_do(v_cid, public.tfai_ctx_user_id()); END IF;
  RETURN jsonb_build_object('version_no', v.version_no, 'state', 'ACCEPTED',$a$],
  ['public.tfai_rec_link(uuid)', $a$a AS (SELECT a.id, a.display_name, a.kind, a.currency,$a$, $a$a AS (SELECT a.id, a.display_name, CASE a.kind WHEN 'OTHER_ASSET' THEN 'BANK' WHEN 'OTHER_LIABILITY' THEN 'CARD' ELSE a.kind END AS kind, a.currency,$a$],
  ['public.tfai_rec_link(uuid)', $a$WHERE a.company_id = p_company AND a.kind IN ('BANK', 'CARD'))$a$, $a$WHERE a.company_id = p_company AND (a.kind IN ('BANK', 'CARD') OR c.id IS NOT NULL AND EXISTS (SELECT 1 FROM public.tfai_book_years(p_company))))$a$],
  ['public.tfai_rec_rows(uuid,date,date)', $a$FROM l WHERE (l.chart_id IS NOT NULL AND l.chart_id = n.account_id) OR l.ledger_key = a.key ORDER BY$a$,
    $a$FROM l WHERE ((l.chart_id IS NOT NULL AND l.chart_id = n.account_id) OR l.ledger_key = a.key) AND (n.origin = 'OWN' OR EXISTS (SELECT 1 FROM public.tfai_account z WHERE z.company_id = p_company AND z.id = l.account_id AND z.kind IN ('BANK', 'CARD'))) ORDER BY$a$],
  -- the value of a foreign bank account at the year-end changes in Canadian dollars only: no money moved, so no statement line can prove it
  ['public.tfai_rec_rows(uuid,date,date)', $a$IS DISTINCT FROM 'OPENING' AND b.debit <> b.credit)$a$,
    $a$IS DISTINCT FROM 'OPENING' AND b.debit <> b.credit AND NOT EXISTS (SELECT 1 FROM public.tfai_book_act t WHERE t.company_id = p_company AND t.entry_no = b.entry_no AND t.act = 'YEAR_END' AND t.key LIKE '%|BANK|%'))$a$],
  ['public.tfai_rec_compute(uuid,public.tfai_fiscal_period,boolean,jsonb,jsonb)', $a$JOIN public.tfai_account a ON a.company_id = p_company AND a.id = x.account_id ORDER BY x.kind, x.name, x.account_id LOOP$a$, $a$JOIN public.tfai_account a ON a.company_id = p_company AND a.id = x.account_id AND (v_own OR a.kind IN ('BANK', 'CARD')) ORDER BY x.kind, x.name, x.account_id LOOP$a$],
  -- in own books the entry of a pay run is known as such: its costs count, whatever the accounts are called (the employer's share stands under the benefits)
  ['public.tfai_rec_compute(uuid,public.tfai_fiscal_period,boolean,jsonb,jsonb)', $a$'type', r.type, 'role', r.role,$a$, $a$'type', r.type, 'role', r.role, 'pay', EXISTS (SELECT 1 FROM public.tfai_entry e JOIN public.tfai_chart_account c ON c.company_id = e.company_id AND c.name = r.account AND c.grp = 'EXPENSE' WHERE e.company_id = p_company AND e.entry_no = r.entry_no AND e.kind = 'PAYROLL'),$a$],
  ['public.tfai_rec_compute(uuid,public.tfai_fiscal_period,boolean,jsonb,jsonb)', $a$x ->> 'bank' IS NULL AND x ->> 'about' ~ '(payroll|$a$, $a$x ->> 'bank' IS NULL AND ((x ->> 'pay')::boolean OR x ->> 'about' ~ '(payroll|$a$],
  ['public.tfai_rec_compute(uuid,public.tfai_fiscal_period,boolean,jsonb,jsonb)', $a$x ->> 'type' !~* '(liabilit|payable|asset|equity|bank|cash|credit card)';$a$, $a$x ->> 'type' !~* '(liabilit|payable|asset|equity|bank|cash|credit card)');$a$],
  -- the standard chart keeps the payroll deductions under the CRA code of taxes: they still ask for the payroll paper, not for the return
  ['public.tfai_paper_cover(text,text,text,text,text,boolean)', $a$WHEN p_letter IN ('L', 'M', 'P') AND p_words ~ '\m(payroll$a$, $a$WHEN p_letter IN ('L', 'M', 'N', 'P') AND p_words ~ '\m(payroll$a$],
  -- a year whose books are kept here is not reviewed while an account differs from its statement
  ['public.tfai_year_open(uuid,public.tfai_fiscal_period)', $a$UNION ALL SELECT 12, x FROM public.tfai_paper_points(p_company, per) x)$a$, $a$UNION ALL SELECT 12, x FROM public.tfai_paper_points(p_company, per) x
    UNION ALL SELECT 13, z.x FROM own CROSS JOIN LATERAL (SELECT y.x FROM public.tfai_book_check_points(p_company, per) y (x) WHERE own.yes) z)$a$],
  ['public.tfai_call_entry_app(jsonb,text,text)', $a$'bill_do', 'entry_list', 'entry_do'$a$, $a$'bill_do', 'entry_list', 'entry_do', 'book_account_list', 'book_account_do', 'book_check'$a$]
]; BEGIN FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP IF x[1] IS DISTINCT FROM f THEN IF f IS NOT NULL THEN EXECUTE d; END IF; f := x[1]; EXIT WHEN f = ''; d := pg_get_functiondef(f::regprocedure); END IF; IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2]; END IF; d := replace(d, x[2], x[3]); END LOOP; END
$do$;

DO $own$ DECLARE f regprocedure; BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ '^tfai_(acct_|book_money$|book_base$|book_check_|tool_book_(account_(list|do)|check)$)' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    IF f::text ~ '^(public\.)?tfai_(tool_book_|acct_(list|act|open)_do\(|book_check_do\()' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f); END IF;
  END LOOP;
END $own$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, allowed_to, description) VALUES
  ('book_account_list', 'tfai_tool_book_account_list', true, 'DENY_BOOK_ACCOUNT_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{view,id,parent,state,group,q,fiscal_year,period_end,values,reason}', '{"fiscal_year": {"type": "integer"}, "values": {"type": "object"}}', 'READ', 'ANY',
   'The accounts of the ledger with their balance in one fiscal year, their CRA code and the number of entries. view LIST (state ACTIVE, ARCHIVED or ALL; group ASSET, LIABILITY, EQUITY, INCOME or EXPENSE; q for words or a code), RECORD with id for one account and its versions, FORM to check what a person would store about an account; it stores nothing.'),
  ('book_account_do', 'tfai_tool_book_account_do', true, 'DENY_BOOK_ACCOUNT_DO', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{action,id,version_no,new_id,values,reason}', '{"version_no": {"type": "integer"}, "values": {"type": "object"}}', 'NO', 'ANY',
   'Only for a person in the web app: add an account to the ledger, alone or below another one (ADD), change its name, place or CRA code (CHANGE), archive one whose balance is 0.00 (ARCHIVE) or use it again (RESTORE).'),
  ('book_check', 'tfai_tool_book_check', true, 'DENY_BOOK_CHECK', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{account_id,fiscal_year,period_end}', '{"fiscal_year": {"type": "integer"}}', 'READ', 'ANY',
   'Compare every bank, card, investment and loan account with its last statement of a fiscal year whose ledger is kept here: the balance of the statement, the balance of the ledger on that day, the entries that no statement shows yet (one older than 60 days is marked), the statement lines that are not in the ledger yet, and the difference that is left. It changes nothing.');
