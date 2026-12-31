-- Step 7, block 7.2 (TFAI-DEC-NEXT-007, OD-186 to OD-188): quotes, invoices, recurring invoices and credit notes. This file holds the form: its fields, its check, the one calculation that page, paper
-- and entry share, and the paper. What happens to a paper stands in sale_act.sql.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---- how amounts and days are written on papers and pages
CREATE FUNCTION public.tfai_sale_money(p_minor numeric, p_currency text) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT to_char(p_minor / 10::numeric ^ c.exponent, CASE c.exponent WHEN 0 THEN 'FM999,999,999,999,990' ELSE 'FM999,999,999,999,990.00' END) FROM public.tfai_currency c WHERE c.code = p_currency
$fn$;
CREATE FUNCTION public.tfai_sale_figure(p_number numeric, p_decimals int) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT to_char(trunc(p_number), 'FM999,999,999,990') || CASE WHEN greatest(q.d, p_decimals) > 0 THEN '.' || rpad(split_part(trim_scale(p_number)::text, '.', 2), greatest(q.d, p_decimals), '0') ELSE '' END FROM (SELECT scale(trim_scale(p_number)) AS d) q
$fn$;
CREATE FUNCTION public.tfai_sale_day(p_day date, p_language text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN p_language IN ('ZH', 'ZHT') THEN extract(year FROM p_day) || '年' || extract(month FROM p_day) || '月' || extract(day FROM p_day) || '日' ELSE to_char(p_day, 'FMMonth FMDD, YYYY') END
$fn$;
-- a number as a person types it: "$1,234.50", "10 %"; NULL when it is none or has too many decimals
CREATE FUNCTION public.tfai_sale_number(p_text text, p_decimals int) RETURNS numeric LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN CASE WHEN q.s ~ '^[0-9]{1,3}(,[0-9]{3})+(\.[0-9]*)?$' THEN replace(q.s, ',', '') ELSE q.s END ~ ('^[0-9]{1,9}(\.[0-9]{0,' || p_decimals || '})?$') THEN rtrim(replace(q.s, ',', ''), '.')::numeric END
    FROM (SELECT regexp_replace(regexp_replace(public.tfai_clean_line(p_text), '^(CA|US)?\$ ?', ''), ' ?%$', '') AS s) q
$fn$;

-- ---- the form: one for quotes, invoices and plans. rule is the number in the table of field rules.
CREATE FUNCTION public.tfai_sale_fields() RETURNS TABLE (kinds text[], n int, field text, spec text, rule text) LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  VALUES (ARRAY['QUOTE', 'INVOICE', 'PLAN'], 1, 'customer', 'CUSTOMER', 'F-479'), (ARRAY['QUOTE', 'INVOICE', 'PLAN'], 2, 'title', 'LINE:60', 'F-483'), (ARRAY['QUOTE', 'INVOICE', 'PLAN'], 3, 'subheading', 'LINE:120', 'F-483'),
    (ARRAY['QUOTE', 'INVOICE'], 4, 'date', 'DATE', 'F-480'), (ARRAY['QUOTE'], 5, 'until', 'DATE', 'F-481'), (ARRAY['INVOICE', 'PLAN'], 6, 'terms', 'INT:0:365', 'F-482'), (ARRAY['INVOICE'], 7, 'due', 'DATE', 'F-482'),
    (ARRAY['QUOTE', 'INVOICE', 'PLAN'], 8, 'reference', 'LINE:60', 'F-483'), (ARRAY['QUOTE', 'INVOICE', 'PLAN'], 9, 'currency', 'CUR', 'F-473'), (ARRAY['QUOTE', 'INVOICE', 'PLAN'], 10, 'language', 'CHOICE:EN,ZH,ZHT', 'F-468'),
    (ARRAY['PLAN'], 11, 'every', 'NUMBER', 'F-493'), (ARRAY['PLAN'], 12, 'unit', 'CHOICE:DAY,WEEK,MONTH,YEAR', 'F-493'), (ARRAY['PLAN'], 13, 'first', 'DATE', 'F-493'),
    (ARRAY['PLAN'], 14, 'end_kind', 'CHOICE:NEVER,DAY,COUNT', 'F-493'), (ARRAY['PLAN'], 15, 'end_day', 'DATE', 'F-493'), (ARRAY['PLAN'], 16, 'end_count', 'NUMBER', 'F-493'),
    (ARRAY['QUOTE', 'INVOICE', 'PLAN'], 20, 'lines', 'LINES', 'F-484'), (ARRAY['QUOTE', 'INVOICE', 'PLAN'], 21, 'discount_kind', 'CHOICE:PERCENT,AMOUNT', 'F-489'), (ARRAY['QUOTE', 'INVOICE', 'PLAN'], 22, 'discount', 'AMOUNT', 'F-489'),
    (ARRAY['QUOTE'], 23, 'deposit', 'AMOUNT', 'F-490'), (ARRAY['QUOTE', 'INVOICE', 'PLAN'], 24, 'notes', 'TEXT:2000', 'F-483'), (ARRAY['QUOTE', 'INVOICE', 'PLAN'], 25, 'footer', 'TEXT:500', 'F-483'),
    (ARRAY['QUOTE', 'INVOICE', 'PLAN'], 26, 'files', 'FILES', 'F-518')
$fn$;

-- one value: v is what is kept (NULL: empty), faults what is wrong with it. Never both.
CREATE FUNCTION public.tfai_sale_value(p_company uuid, p_field text, p_spec text, p_rule text, p_value jsonb, OUT v jsonb, OUT faults jsonb) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE t text; d date; q numeric;
BEGIN
  faults := '[]'; v := NULL;
  IF p_value IS NULL OR jsonb_typeof(p_value) = 'null' THEN RETURN; END IF;
  IF p_spec = 'FILES' THEN
    IF jsonb_typeof(p_value) <> 'array' OR jsonb_array_length(p_value) > 50 THEN faults := public.tfai_trade_fault(p_field, p_rule, 'A list is expected.'); RETURN; END IF;
    SELECT jsonb_agg(z.id ORDER BY z.n) INTO v FROM (SELECT lower(x.value) AS id, min(x.n) AS n FROM jsonb_array_elements_text(p_value) WITH ORDINALITY x (value, n) WHERE coalesce(x.value, '') <> '' GROUP BY 1) z;
    IF jsonb_array_length(v) > 10 THEN faults := public.tfai_trade_fault(p_field, p_rule, 'At most 10 files.');
    ELSIF EXISTS (SELECT 1 FROM jsonb_array_elements_text(v) z WHERE NOT EXISTS (SELECT 1 FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = public.tfai_uuid(z.value))) THEN faults := public.tfai_trade_fault(p_field, p_rule, 'Choose a file of the list.'); END IF;
  ELSIF p_spec IN ('CUSTOMER', 'DATE', 'NUMBER', 'AMOUNT') THEN
    IF jsonb_typeof(p_value) NOT IN ('string', 'number') THEN faults := public.tfai_trade_fault(p_field, p_rule, 'A text is expected.'); RETURN; END IF;
    t := public.tfai_clean_line(p_value #>> '{}');
    IF t = '' THEN RETURN; END IF;
    IF p_spec = 'CUSTOMER' THEN
      IF public.tfai_uuid(t) IS NULL THEN faults := public.tfai_trade_fault(p_field, p_rule, 'Choose a customer.'); ELSE v := to_jsonb(lower(t)); END IF;
    ELSIF p_spec = 'DATE' THEN
      d := public.tfai_iso_date(t);
      IF d IS NULL OR d NOT BETWEEN '2000-01-01' AND '2200-12-31' THEN faults := public.tfai_trade_fault(p_field, p_rule, 'Enter a day in the form 2026-07-15.'); ELSE v := to_jsonb(d::text); END IF;
    ELSIF p_spec = 'NUMBER' THEN
      IF t !~ '^[0-9]{1,3}$' OR t ~ '^0+$' THEN faults := public.tfai_trade_fault(p_field, p_rule, 'Enter a number from 1 to 999.'); ELSE v := to_jsonb(t::int); END IF;
    ELSE
      q := public.tfai_sale_number(t, 4);
      IF q IS NULL THEN faults := public.tfai_trade_fault(p_field, p_rule, 'Enter an amount from 0.00 to 999,999,999.99.'); ELSE v := to_jsonb(trim_scale(q)::text); END IF;
    END IF;
  ELSE SELECT x.v, x.faults INTO v, faults FROM public.tfai_trade_value(p_company, p_field, p_spec, p_rule, p_value) x;
  END IF;
  IF faults <> '[]'::jsonb THEN v := NULL; END IF;
END $fn$;

-- The lines. p_fill: a field that a line does not name comes from its product, or from the customer; without it the lines are only looked at again, because the day, the currency or the customer changed.
-- at: the position in the input of each line that is kept, because an empty line of the form is no line. A fault names the field as lines_<position>_<field>.
CREATE FUNCTION public.tfai_sale_lines(p_company uuid, p_lines jsonb, p_old jsonb, p_customer jsonb, p_currency text, p_day date, p_fill boolean, OUT v jsonb, OUT faults jsonb, OUT at jsonb) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_products jsonb; v_taxes jsonb; v_accounts text[]; x jsonb; n int; l jsonb; r jsonb; w jsonb; e jsonb; o jsonb; t text; b text; q numeric; f record;
BEGIN
  v := '[]'; faults := '[]'; at := '[]';
  IF jsonb_typeof(p_lines) IS DISTINCT FROM 'array' OR EXISTS (SELECT 1 FROM jsonb_array_elements(p_lines) z WHERE jsonb_typeof(z.value) <> 'object' OR z.value - ARRAY['product', 'name', 'description', 'quantity', 'unit', 'price', 'taxes', 'account', 'tag'] <> '{}'::jsonb) THEN
    faults := public.tfai_trade_fault('lines', 'F-484', 'A list is expected.'); RETURN;
  END IF;
  IF jsonb_array_length(p_lines) > 400 THEN faults := public.tfai_trade_fault('lines', 'F-484', 'At most 200 lines.'); RETURN; END IF;
  SELECT coalesce(jsonb_object_agg(z.id, jsonb_build_object('name', z.name, 'state', z.state, 'content', z.content)), '{}') INTO v_products FROM public.tfai_trade_now(p_company, 'PRODUCT') z
   WHERE z.id IN (SELECT public.tfai_uuid(k.value ->> 'product') FROM jsonb_array_elements(p_lines) k);
  SELECT coalesce(jsonb_object_agg(z.code, jsonb_build_object('origin', z.origin, 'allowed', z.allowed, 'why', z.why)), '{}') INTO v_taxes FROM public.tfai_sale_taxes(p_company, p_day) z;
  v_accounts := ARRAY(SELECT a.id::text FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.state = 'ACTIVE' AND a.special IS NULL AND a.grp = 'INCOME');
  FOR x, n IN SELECT z.value, z.n FROM jsonb_array_elements(p_lines) WITH ORDINALITY z (value, n) LOOP
    CONTINUE WHEN NOT EXISTS (SELECT 1 FROM jsonb_each_text(x) z WHERE z.key IN ('product', 'name', 'description', 'price', 'tag') AND btrim(coalesce(z.value, '')) <> '');
    b := 'lines_' || n || '_'; l := '{}'; r := NULL;
    -- the product; its name stays as it was when the line was written
    t := lower(btrim(coalesce(x ->> 'product', '')));
    IF t <> '' THEN
      r := v_products -> t;
      SELECT z.value INTO o FROM jsonb_array_elements(coalesce(p_old, '[]'::jsonb)) z WHERE z.value ->> 'product' = t LIMIT 1;
      IF r IS NULL THEN faults := faults || public.tfai_trade_fault(b || 'product', 'F-484', 'Choose a product of the list.');
      ELSE
        IF r ->> 'state' = 'ARCHIVED' AND o IS NULL THEN faults := faults || public.tfai_trade_fault(b || 'product', 'F-484', 'This product is archived. Take it back into use first.'); END IF;
        l := l || jsonb_build_object('product', t, 'name', coalesce(o ->> 'name', r ->> 'name'));
      END IF;
    END IF;
    FOR f IN SELECT * FROM (VALUES ('description', 'TEXT:500', 'F-484'), ('unit', 'LINE:20', 'F-484'), ('tag', 'LINE:60', 'F-506')) z (field, spec, rule) LOOP
      SELECT z.v, z.faults INTO w, e FROM public.tfai_trade_value(p_company, b || f.field, f.spec, f.rule, CASE WHEN p_fill AND NOT x ? f.field AND r IS NOT NULL AND f.field <> 'tag' THEN r #> ARRAY['content', f.field] ELSE x -> f.field END) z;
      faults := faults || e;
      IF w IS NOT NULL THEN l := l || jsonb_build_object(f.field, w); END IF;
      IF f.field = 'description' AND w IS NULL AND e = '[]'::jsonb AND NOT l ? 'product' THEN faults := faults || public.tfai_trade_fault(b || 'description', 'F-484', 'Describe what is sold. The CRA asks for it from $500 on.'); END IF;
    END LOOP;
    t := public.tfai_clean_line(coalesce(x ->> 'quantity', '')); q := NULL;
    IF t = '' THEN q := 1; ELSE q := public.tfai_sale_number(t, 4); END IF;
    IF q > 0 THEN l := l || jsonb_build_object('quantity', trim_scale(q)::text);
    ELSE faults := faults || public.tfai_trade_fault(b || 'quantity', 'F-485', CASE WHEN t ~ '^[0-9,]+\.[0-9]{5,}$' THEN 'The quantity has at most 4 decimals.' WHEN q = 0 OR t ~ '^-' THEN 'The quantity is above 0. For money back use a credit note.' ELSE 'Enter a quantity, for example 1.5.' END); END IF;
    t := public.tfai_clean_line(coalesce(x ->> 'price', '')); w := NULL;
    IF t ~ '^-' THEN faults := faults || public.tfai_trade_fault(b || 'price', 'F-486', 'The price is not below 0. Use the discount.');
    ELSIF t = '' AND p_fill AND r IS NOT NULL AND NOT x ? 'price' AND r #>> '{content,currency}' = p_currency THEN w := r #> '{content,price}';
    ELSIF t = '' THEN faults := faults || public.tfai_trade_fault(b || 'price', 'F-486', CASE WHEN r IS NOT NULL AND r #>> '{content,currency}' <> p_currency THEN 'The price of this product is in ' || (r #>> '{content,currency}') || '. Enter the price in ' || p_currency || '.' ELSE 'Enter a price. 0.00 is possible.' END);
    ELSE
      SELECT z.v, z.faults INTO w, e FROM public.tfai_trade_value(p_company, b || 'price', 'PRICE', 'F-486', to_jsonb(t)) z;
      faults := faults || e;
    END IF;
    IF w IS NOT NULL THEN l := l || jsonb_build_object('price', w); END IF;
    IF l ? 'price' AND l ? 'quantity' AND (l ->> 'price')::numeric * (l ->> 'quantity')::numeric >= 1000000000 THEN faults := faults || public.tfai_trade_fault(b || 'price', 'F-486', 'The amount of a line is at most 999,999,999.99.'); l := l - 'price'; END IF;
    -- the taxes: those of the product, else those of the customer, as far as they count on this day; what a person chose is never changed in silence
    IF p_fill AND NOT x ? 'taxes' THEN
      SELECT jsonb_agg(z.value ORDER BY z.n) INTO w FROM jsonb_array_elements_text(coalesce(r #> '{content,taxes}', p_customer -> 'taxes', '[]'::jsonb)) WITH ORDINALITY z (value, n) WHERE v_taxes #> ARRAY[z.value, 'allowed'] = 'true'::jsonb;
    ELSIF jsonb_typeof(coalesce(x -> 'taxes', '[]'::jsonb)) NOT IN ('array', 'null') THEN w := NULL; faults := faults || public.tfai_trade_fault(b || 'taxes', 'F-487', 'A list is expected.');
    ELSE SELECT jsonb_agg(z.value ORDER BY z.n) INTO w FROM (SELECT k.value, min(k.n) AS n FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(x -> 'taxes') = 'array' THEN x -> 'taxes' ELSE '[]' END) WITH ORDINALITY k (value, n) WHERE coalesce(k.value, '') <> '' GROUP BY 1) z;
    END IF;
    IF w IS NOT NULL THEN
      SELECT z.value AS code, v_taxes #>> ARRAY[z.value, 'why'] AS why, v_taxes ? z.value AS known INTO f FROM jsonb_array_elements_text(w) z WHERE NOT v_taxes ? z.value OR v_taxes #> ARRAY[z.value, 'allowed'] <> 'true'::jsonb LIMIT 1;
      IF FOUND THEN faults := faults || public.tfai_trade_fault(b || 'taxes', 'F-487', CASE WHEN NOT f.known THEN 'There is no such tax: ' || left(f.code, 40) WHEN f.why ~ '^[0-9]' THEN 'The company is registered for GST/HST from ' || f.why || '.'
          WHEN f.why = 'NOT_REGISTERED' THEN 'The company is not registered for GST/HST. It cannot charge this tax.' WHEN f.why = 'UNKNOWN' THEN 'Say in the company settings first whether the company is registered for GST/HST.'
          WHEN f.why = 'NO_RATE' THEN 'This tax has no rate on ' || p_day || '.' ELSE 'This tax is archived.' END);
      ELSIF (SELECT count(*) FROM jsonb_array_elements_text(w) z WHERE v_taxes #>> ARRAY[z.value, 'origin'] = 'CRA') > 1 THEN faults := faults || public.tfai_trade_fault(b || 'taxes', 'F-487', 'Choose only one rate of the GST/HST.');
      ELSIF jsonb_array_length(w) > 3 THEN faults := faults || public.tfai_trade_fault(b || 'taxes', 'F-487', 'Choose at most three taxes.');
      ELSE l := l || jsonb_build_object('taxes', w); END IF;
    END IF;
    -- the income account; without one the line counts under sales and services
    IF p_fill AND NOT x ? 'account' THEN t := CASE WHEN r #>> '{content,income_account}' = ANY (v_accounts) THEN r #>> '{content,income_account}' WHEN p_customer ->> 'account' = ANY (v_accounts) THEN p_customer ->> 'account' END;
    ELSE t := lower(nullif(btrim(coalesce(x ->> 'account', '')), ''));
      IF t IS NOT NULL AND t <> ALL (v_accounts) THEN faults := faults || public.tfai_trade_fault(b || 'account', 'F-488', 'Choose an income account.'); t := NULL; END IF;
    END IF;
    IF t IS NOT NULL THEN l := l || jsonb_build_object('account', t); END IF;
    v := v || jsonb_build_array(l); at := at || to_jsonb(n);
  END LOOP;
  IF jsonb_array_length(v) > 200 THEN faults := faults || public.tfai_trade_fault('lines', 'F-484', 'At most 200 lines.'); END IF;
END $fn$;

-- The one calculation (OD-187). Each line is quantity times price, rounded to the cent. The discount is spread over the lines in proportion, so that the parts always add up to it. For each tax the
-- taxable amounts of its lines are added, and the tax is rounded once; a tax that counts on top uses the sum with the other taxes of the same lines. In another currency the value in Canadian
-- dollars stands beside it, with the rate of the day. parts: what goes to each income account and tag. All amounts are whole cents of the currency.
CREATE FUNCTION public.tfai_sale_figures(p_company uuid, p_content jsonb, p_day date) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_cur text := coalesce(p_content ->> 'currency', 'CAD'); v_unit numeric; v_out jsonb; v_rate jsonb; v_r numeric; v_cad jsonb;
BEGIN
  SELECT 10::numeric ^ c.exponent INTO v_unit FROM public.tfai_currency c WHERE c.code = v_cur;
  WITH l AS (SELECT z.n, z.value AS x, round(coalesce((z.value ->> 'quantity')::numeric, 0) * coalesce((z.value ->> 'price')::numeric, 0) * v_unit) AS amount FROM jsonb_array_elements(coalesce(p_content -> 'lines', '[]'::jsonb)) WITH ORDINALITY z (value, n)),
  s AS (SELECT coalesce(sum(l.amount), 0) AS sub FROM l),
  d AS (SELECT s.sub, least(s.sub, coalesce(CASE WHEN p_content ->> 'discount_kind' = 'AMOUNT' THEN round((p_content ->> 'discount')::numeric * v_unit) ELSE round(s.sub * (p_content ->> 'discount')::numeric / 100) END, 0)) AS disc FROM s),
  r AS (SELECT l.*, sum(l.amount) OVER (ORDER BY l.n) AS run FROM l),
  a AS MATERIALIZED (SELECT r.n, r.x, r.amount, CASE WHEN d.sub > 0 THEN round(d.disc * r.run / d.sub) - round(d.disc * (r.run - r.amount) / d.sub) ELSE 0 END AS disc FROM r CROSS JOIN d),
  q AS MATERIALIZED (SELECT t.*, CASE WHEN t.origin = 'CRA' THEN (SELECT g.number FROM public.tfai_gst_registration(p_company) g) ELSE (SELECT z.content ->> 'number' FROM public.tfai_trade_now(p_company, 'TAX') z WHERE z.id = t.record_id) END AS number FROM public.tfai_sale_taxes(p_company, p_day) t),
  t AS MATERIALIZED (SELECT a.n, a.amount - a.disc AS net, q.code, coalesce(q.rate, 0) AS rate, q.on_top FROM a CROSS JOIN LATERAL jsonb_array_elements_text(coalesce(a.x -> 'taxes', '[]'::jsonb)) k JOIN q ON q.code = k.value),
  one AS (SELECT t.code, sum(t.net) AS base FROM t WHERE NOT t.on_top GROUP BY t.code),
  top AS (SELECT u.code, u.base + coalesce(sum(round(u.under)), 0) AS base FROM (
            SELECT y.code, y.base, w.code AS below, sum(w.net * w.rate / 100) AS under FROM (SELECT t.code, sum(t.net) AS base, array_agg(t.n) AS lines FROM t WHERE t.on_top GROUP BY t.code) y LEFT JOIN t w ON NOT w.on_top AND w.n = ANY (y.lines) GROUP BY y.code, y.base, w.code) u GROUP BY u.code, u.base),
  tax AS (SELECT q.code, q.origin, q.name, q.short, q.rate, q.number, q.on_top, b.base, round(b.base * q.rate / 100) AS tax FROM (SELECT * FROM one UNION ALL SELECT * FROM top) b JOIN q ON q.code = b.code),
  p AS (SELECT a.x ->> 'account' AS account, a.x ->> 'tag' AS tag, sum(a.amount) AS gross, sum(a.disc) AS disc FROM a GROUP BY 1, 2),
  many AS (SELECT count(*) > 90 AS too FROM p),
  g AS (SELECT p.account, CASE WHEN NOT many.too THEN p.tag END AS tag, sum(p.gross) AS gross, sum(p.disc) AS disc FROM p CROSS JOIN many GROUP BY 1, 2),
  z AS (SELECT coalesce(sum(tax.tax), 0) AS tax, coalesce(sum(tax.tax) FILTER (WHERE tax.origin = 'CRA'), 0) AS gst FROM tax)
  SELECT jsonb_build_object('currency', v_cur, 'day', p_day, 'lines', coalesce((SELECT jsonb_agg(jsonb_build_object('amount', a.amount, 'discount', a.disc) ORDER BY a.n) FROM a), '[]'::jsonb), 'subtotal', d.sub, 'discount', d.disc,
      'taxes', coalesce((SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('code', tax.code, 'name', tax.name, 'short', tax.short, 'rate', trim_scale(tax.rate)::text, 'number', tax.number, 'on_top', nullif(tax.on_top, false), 'base', tax.base, 'tax', tax.tax)) ORDER BY tax.on_top, tax.origin, tax.code) FROM tax), '[]'::jsonb),
      'tax', z.tax, 'gst', z.gst, 'total', d.sub - d.disc + z.tax,
      'parts', coalesce((SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('account', g.account, 'tag', g.tag, 'gross', g.gross, 'discount', g.disc)) ORDER BY g.account NULLS FIRST, g.tag NULLS FIRST) FROM g), '[]'::jsonb))
    INTO v_out FROM d CROSS JOIN z;
  IF p_content ? 'deposit' THEN v_out := v_out || jsonb_build_object('deposit', round((p_content ->> 'deposit')::numeric * v_unit)); END IF;
  IF v_cur <> 'CAD' THEN
    v_rate := public.tfai_invoice_rate(p_company, v_cur, p_day);
    v_cad := jsonb_strip_nulls(jsonb_build_object('state', v_rate ->> 'state', 'rate', v_rate ->> 'rate', 'rate_date', v_rate ->> 'rate_date', 'from', v_rate ->> 'from', 'source', v_rate ->> 'source'));
    IF v_rate ->> 'state' = 'OK' THEN
      v_r := (v_rate ->> 'rate')::numeric * 100 / v_unit;
      v_cad := v_cad || public.tfai_sale_cad(v_out, v_r);
    END IF;
    v_out := v_out || jsonb_build_object('cad', v_cad);
  END IF;
  RETURN v_out;
END $fn$;
-- The same figures in Canadian cents. The tax and the total are what the rate gives; the cent that is over goes to the largest part.
CREATE FUNCTION public.tfai_sale_cad(p_figures jsonb, p_rate numeric) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH t AS (SELECT z.n, z.value ->> 'code' AS code, round((z.value ->> 'tax')::numeric * p_rate) AS tax FROM jsonb_array_elements(p_figures -> 'taxes') WITH ORDINALITY z (value, n)),
  p AS (SELECT z.n, z.value AS x, round((z.value ->> 'gross')::numeric * p_rate) AS gross, round((z.value ->> 'discount')::numeric * p_rate) AS disc FROM jsonb_array_elements(p_figures -> 'parts') WITH ORDINALITY z (value, n)),
  s AS (SELECT round((p_figures ->> 'total')::numeric * p_rate) AS total),
  o AS (SELECT s.total - coalesce((SELECT sum(t.tax) FROM t), 0) - coalesce((SELECT sum(p.gross - p.disc) FROM p), 0) AS over, (SELECT p.n FROM p ORDER BY p.gross DESC, p.n LIMIT 1) AS n FROM s)
  SELECT jsonb_build_object('total', s.total, 'tax', coalesce((SELECT sum(t.tax) FROM t), 0), 'taxes', coalesce((SELECT jsonb_agg(jsonb_build_object('code', t.code, 'tax', t.tax) ORDER BY t.n) FROM t), '[]'::jsonb),
    'parts', coalesce((SELECT jsonb_agg(p.x || jsonb_build_object('gross', p.gross + CASE WHEN p.n = o.n THEN o.over ELSE 0 END, 'discount', p.disc) ORDER BY p.n) FROM p), '[]'::jsonb)) FROM s CROSS JOIN o
$fn$;

-- ---- on which days an invoice can stand: in a year whose books are kept here and are open, and not more than a month ahead. The answer says what is wrong and which day is possible next.
CREATE FUNCTION public.tfai_sale_day_fault(p_company uuid, p_day date, p_last date) RETURNS text LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE per public.tfai_fiscal_period; v_says text; v_next date;
BEGIN
  IF p_day > p_last THEN RETURN 'This day is too far ahead. Choose a day up to ' || p_last || '.'; END IF;
  per := public.tfai_fiscal_period_at(p_company, p_day);
  v_says := CASE WHEN per.id IS NULL THEN 'There is no fiscal year for this day.' WHEN public.tfai_year_locked(p_company, p_day) IS NOT NULL THEN 'The year ' || public.tfai_fiscal_year_no(per) || ' is closed.'
    WHEN NOT EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE y.period_id = per.id) THEN 'The books of ' || public.tfai_fiscal_year_no(per) || ' are not kept here.' END;
  IF v_says IS NULL THEN RETURN NULL; END IF;
  SELECT min(y.start_date) INTO v_next FROM public.tfai_book_years(p_company) y WHERE y.start_date <= p_last AND public.tfai_year_locked(p_company, y.start_date) IS NULL;
  RETURN v_says || CASE WHEN v_next IS NOT NULL THEN ' Choose a day from ' || v_next || '.' ELSE '' END;
END $fn$;
CREATE FUNCTION public.tfai_sale_own_books(p_company uuid) RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$ SELECT EXISTS (SELECT 1 FROM public.tfai_book_years(p_company)) $fn$;

-- A paper as a whole: the given values over those of the version before, each with its check, then the rules between them. p_all: look at everything again, as before it gets its number.
-- content holds only what is right, so that the page can show the paper while a field still has a fault.
CREATE FUNCTION public.tfai_sale_check(p_company uuid, p_kind text, p_old jsonb, p_new jsonb, p_all boolean, OUT content jsonb, OUT faults jsonb, OUT figures jsonb, OUT at jsonb) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  f record; c record; w jsonb; e jsonb; v_bad text[]; v_today date := public.tfai_today(); v_day date; v_new boolean := p_old IS NULL; v_look jsonb; v_unit numeric; v_dec int; s text; v_date date; v_due date; v_customer uuid;
BEGIN
  content := coalesce(p_old, '{}'::jsonb); faults := '[]'; at := '[]';
  FOR f IN SELECT * FROM public.tfai_sale_fields() x WHERE p_kind = ANY (x.kinds) AND x.spec <> 'LINES' AND p_new ? x.field ORDER BY x.n LOOP
    SELECT q.v, q.faults INTO w, e FROM public.tfai_sale_value(p_company, f.field, f.spec, f.rule, p_new -> f.field) q;
    faults := faults || e;
    content := CASE WHEN w IS NULL THEN content - f.field ELSE content || jsonb_build_object(f.field, w) END;
  END LOOP;
  SELECT coalesce(array_agg(z.value ->> 'field'), '{}') INTO v_bad FROM jsonb_array_elements(faults) z;
  -- the customer, and what a new paper takes from it
  v_customer := public.tfai_uuid(content ->> 'customer');
  SELECT x.* INTO c FROM public.tfai_trade_now(p_company, 'CUSTOMER') x WHERE x.id = v_customer;
  IF c.id IS NULL THEN
    IF NOT 'customer' = ANY (v_bad) THEN faults := faults || public.tfai_trade_fault('customer', 'F-479', 'Choose a customer.'); END IF;
    content := content - 'customer';
  ELSIF c.state = 'ARCHIVED' THEN faults := faults || public.tfai_trade_fault('customer', 'F-479', 'This customer is archived. Take it back into use first.'); END IF;
  IF NOT content ? 'currency' THEN content := content || jsonb_build_object('currency', coalesce(c.content ->> 'currency', 'CAD')); END IF;
  IF NOT content ? 'language' THEN content := content || jsonb_build_object('language', coalesce(c.content ->> 'language', 'EN')); END IF;
  IF v_new THEN
    SELECT x.content INTO v_look FROM public.tfai_trade_now(p_company, 'LOOK') x;
    FOREACH s IN ARRAY ARRAY['notes', 'footer'] LOOP
      IF NOT p_new ? s AND v_look ? s THEN content := content || jsonb_build_object(s, v_look -> s); END IF;
    END LOOP;
  END IF;
  -- the days
  IF p_kind = 'PLAN' THEN
    IF NOT content ? 'every' AND NOT 'every' = ANY (v_bad) THEN content := content || '{"every": 1}'; END IF;
    IF NOT content ? 'unit' THEN content := content || '{"unit": "MONTH"}'; END IF;
    IF NOT content ? 'end_kind' THEN content := content || '{"end_kind": "NEVER"}'; END IF;
    IF NOT content ? 'first' AND NOT 'first' = ANY (v_bad) THEN content := content || jsonb_build_object('first', v_today); END IF;
    IF (content ->> 'first')::date < v_today AND (p_all OR content -> 'first' IS DISTINCT FROM p_old -> 'first') THEN faults := faults || public.tfai_trade_fault('first', 'F-493', 'The first day is today or later.'); END IF;
    IF content ->> 'end_kind' <> 'DAY' THEN content := content - 'end_day'; ELSIF NOT content ? 'end_day' THEN
      IF NOT 'end_day' = ANY (v_bad) THEN faults := faults || public.tfai_trade_fault('end_day', 'F-493', 'Enter the last day.'); END IF;
    ELSIF (content ->> 'end_day')::date < (content ->> 'first')::date THEN faults := faults || public.tfai_trade_fault('end_day', 'F-493', 'The plan would end before its first invoice.'); END IF;
    IF content ->> 'end_kind' <> 'COUNT' THEN content := content - 'end_count'; ELSIF NOT content ? 'end_count' AND NOT 'end_count' = ANY (v_bad) THEN faults := faults || public.tfai_trade_fault('end_count', 'F-493', 'Enter a number from 1 to 999.'); END IF;
    IF NOT content ? 'terms' AND NOT 'terms' = ANY (v_bad) THEN content := content || jsonb_build_object('terms', coalesce((c.content ->> 'terms')::int, 30)); END IF;
    v_day := greatest(coalesce((content ->> 'first')::date, v_today), v_today);
  ELSE
    IF NOT content ? 'date' AND NOT 'date' = ANY (v_bad) THEN content := content || jsonb_build_object('date', v_today); END IF;
    v_date := (content ->> 'date')::date;
    v_day := coalesce(v_date, v_today);
    IF p_kind = 'QUOTE' THEN
      IF NOT content ? 'until' AND NOT 'until' = ANY (v_bad) THEN content := content || jsonb_build_object('until', v_day + 30); END IF;
      IF (content ->> 'until')::date < v_date THEN faults := faults || public.tfai_trade_fault('until', 'F-481', 'The quote would end before it begins.'); END IF;
    ELSE
      IF v_date IS NOT NULL THEN
        s := public.tfai_sale_day_fault(p_company, v_date, v_today + 31);
        IF s IS NOT NULL THEN faults := faults || public.tfai_trade_fault('date', 'F-480', s); END IF;
      END IF;
      -- the due date follows the terms; a due date that a person chose wins over them
      IF NOT 'due' = ANY (v_bad) AND NOT 'terms' = ANY (v_bad) THEN
        v_due := (content ->> 'due')::date;
        IF v_due IS NOT NULL AND content -> 'due' IS DISTINCT FROM p_old -> 'due' THEN
          IF v_due - v_day <> (content ->> 'terms')::int THEN content := content - 'terms'; END IF;
        ELSE
          IF NOT content ? 'terms' AND v_due IS NULL THEN content := content || jsonb_build_object('terms', coalesce((c.content ->> 'terms')::int, 30)); END IF;
          IF content ? 'terms' THEN v_due := v_day + (content ->> 'terms')::int; content := content || jsonb_build_object('due', v_due); END IF;
        END IF;
        IF v_due < v_day THEN faults := faults || public.tfai_trade_fault('due', 'F-482', 'The due date is before the invoice date.');
        ELSIF v_due > v_day + 365 THEN faults := faults || public.tfai_trade_fault('due', 'F-482', 'The due date is at most 365 days after the invoice date.'); END IF;
      END IF;
    END IF;
  END IF;
  -- the lines
  IF p_new ? 'lines' THEN
    SELECT q.v, q.faults, q.at INTO w, e, at FROM public.tfai_sale_lines(p_company, p_new -> 'lines', p_old -> 'lines', c.content, content ->> 'currency', v_day, true) q;
    faults := faults || e; content := content || jsonb_build_object('lines', w);
  ELSIF content ? 'lines' AND (p_all OR content -> 'date' IS DISTINCT FROM p_old -> 'date' OR content -> 'first' IS DISTINCT FROM p_old -> 'first' OR content -> 'customer' IS DISTINCT FROM p_old -> 'customer') THEN
    SELECT q.faults, q.at INTO e, at FROM public.tfai_sale_lines(p_company, content -> 'lines', content -> 'lines', c.content, content ->> 'currency', v_day, false) q;
    faults := faults || e;
  END IF;
  -- discount and deposit against the sums
  SELECT 10::numeric ^ x.exponent, x.exponent INTO v_unit, v_dec FROM public.tfai_currency x WHERE x.code = content ->> 'currency';
  IF NOT content ? 'discount' OR (content ->> 'discount')::numeric = 0 THEN content := content - ARRAY['discount', 'discount_kind'];
  ELSE
    IF NOT content ? 'discount_kind' THEN content := content || '{"discount_kind": "PERCENT"}'; END IF;
    IF content ->> 'discount_kind' = 'PERCENT' AND (content ->> 'discount')::numeric > 100 THEN faults := faults || public.tfai_trade_fault('discount', 'F-489', 'Enter a percentage from 0 to 100.'); content := content - ARRAY['discount', 'discount_kind'];
    ELSIF content ->> 'discount_kind' = 'AMOUNT' AND scale(trim_scale((content ->> 'discount')::numeric)) > v_dec THEN faults := faults || public.tfai_trade_fault('discount', 'F-489', 'An amount in ' || (content ->> 'currency') || ' has at most ' || v_dec || ' decimals.'); content := content - ARRAY['discount', 'discount_kind']; END IF;
  END IF;
  IF content ? 'deposit' AND (content ->> 'deposit')::numeric = 0 THEN content := content - 'deposit';
  ELSIF content ? 'deposit' AND scale(trim_scale((content ->> 'deposit')::numeric)) > v_dec THEN faults := faults || public.tfai_trade_fault('deposit', 'F-490', 'An amount in ' || (content ->> 'currency') || ' has at most ' || v_dec || ' decimals.'); content := content - 'deposit'; END IF;
  figures := public.tfai_sale_figures(p_company, content, v_day);
  IF content ->> 'discount_kind' = 'AMOUNT' AND (content ->> 'discount')::numeric * v_unit > (figures ->> 'subtotal')::numeric THEN faults := faults || public.tfai_trade_fault('discount', 'F-489', 'The discount is higher than the subtotal.'); END IF;
  IF (figures ->> 'deposit')::numeric > (figures ->> 'total')::numeric THEN faults := faults || public.tfai_trade_fault('deposit', 'F-490', 'The deposit is higher than the total.'); END IF;
  IF (figures ->> 'total')::numeric / v_unit >= 1000000000 THEN faults := faults || public.tfai_trade_fault('lines', 'F-484', 'The total is at most 999,999,999.99.'); END IF;
END $fn$;

-- What a paper still needs before it can leave the draft: the items that the CRA asks for on an invoice, and what the entry needs. No number is used before all of it is there.
CREATE FUNCTION public.tfai_sale_ready(p_company uuid, p_kind text, p_content jsonb, p_figures jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v jsonb := '[]'; c jsonb; k jsonb := public.tfai_sale_company(p_company); t record;
BEGIN
  IF jsonb_array_length(coalesce(p_content -> 'lines', '[]'::jsonb)) = 0 THEN v := v || public.tfai_trade_fault('lines', 'F-484', 'Add at least one line.');
  ELSIF p_kind = 'INVOICE' AND (p_figures ->> 'total')::numeric = 0 THEN v := v || public.tfai_trade_fault('lines', 'F-484', 'The total is 0.00. An invoice has a total above 0.'); END IF;
  -- a registered company says for every line how the GST/HST counts, so that a tax is never left out by mistake
  IF p_kind IN ('INVOICE', 'PLAN') THEN
    SELECT x.registered AND coalesce(x.since <= coalesce((p_content ->> 'date')::date, (p_content ->> 'first')::date), true) AS yes INTO t FROM public.tfai_gst_registration(p_company) x;
    IF t.yes AND EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(p_content -> 'lines', '[]'::jsonb)) l WHERE NOT EXISTS (SELECT 1 FROM jsonb_array_elements_text(coalesce(l.value -> 'taxes', '[]'::jsonb)) x WHERE x.value ~ '^(HST|GST)')) THEN
      v := v || public.tfai_trade_fault('taxes', 'F-487', 'Choose the GST/HST of every line. 0 % and exempt are a choice too.');
    END IF;
  END IF;
  IF p_kind = 'PLAN' THEN RETURN v; END IF;
  SELECT x.content INTO c FROM public.tfai_trade_now(p_company, 'CUSTOMER') x WHERE x.id = public.tfai_uuid(p_content ->> 'customer');
  IF p_kind = 'INVOICE' THEN
    IF c IS NOT NULL AND NOT (c ? 'bill_line1' AND c ? 'bill_city') THEN v := v || public.tfai_trade_fault('customer', 'F-479', 'The customer has no address. Add street and city to the customer.'); END IF;
    IF jsonb_array_length(k -> 'lines') < 2 THEN v := v || public.tfai_trade_fault('company', 'F-017', 'The company has no address. Add it to the company settings.'); END IF;
    IF p_figures ? 'cad' THEN
      IF (p_content ->> 'date')::date > public.tfai_today() THEN v := v || public.tfai_trade_fault('date', 'F-491', 'An invoice in ' || (p_content ->> 'currency') || ' cannot be dated after today, because its rate is not known yet.');
      ELSIF p_figures #>> '{cad,state}' IS DISTINCT FROM 'OK' THEN v := v || public.tfai_trade_fault('rate', 'F-491', 'There is no rate for this day. Enter one with its source.'); END IF;
    END IF;
  END IF;
  SELECT z.value ->> 'short' AS short INTO t FROM jsonb_array_elements(p_figures -> 'taxes') z WHERE z.value ->> 'code' ~ '^(HST|GST)' AND (z.value ->> 'rate')::numeric > 0 LIMIT 1;
  IF FOUND AND NOT k ? 'gst' THEN v := v || public.tfai_trade_fault('company', 'F-037', 'The invoice charges GST/HST, but the company settings hold no GST/HST number.'); END IF;
  RETURN v;
END $fn$;

-- ---- the paper
CREATE FUNCTION public.tfai_sale_company(p_company uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH s AS (SELECT coalesce((public.tfai_settings_accepted(p_company)).content -> 'profile', '{}'::jsonb) AS p, c.legal_name FROM public.tfai_company c WHERE c.id = p_company),
  q AS (SELECT s.p, coalesce(nullif(btrim(s.p ->> 'F-010'), ''), s.legal_name) AS legal, nullif(btrim(s.p ->> 'F-011'), '') AS operating, nullif(btrim(s.p ->> 'F-017'), '') AS street,
               nullif(btrim(concat_ws(' ', nullif(btrim(s.p ->> 'F-018'), ''), nullif(btrim(s.p ->> 'F-019'), ''), nullif(btrim(s.p ->> 'F-020'), ''))), '') AS town, regexp_replace(coalesce(s.p ->> 'F-022', ''), '[^0-9]', '', 'g') AS phone FROM s)
  SELECT jsonb_strip_nulls(jsonb_build_object('name', coalesce(q.operating, q.legal), 'legal', CASE WHEN lower(q.operating) <> lower(q.legal) THEN q.legal END, 'lines', to_jsonb(array_remove(ARRAY[q.street, CASE WHEN q.p ? 'F-018' THEN q.town END], NULL)),
    'email', nullif(btrim(q.p ->> 'F-021'), ''), 'phone', CASE WHEN length(q.phone) = 10 THEN substr(q.phone, 1, 3) || '-' || substr(q.phone, 4, 3) || '-' || substr(q.phone, 7) ELSE nullif(q.phone, '') END, 'gst', (SELECT CASE WHEN g.registered THEN g.number END FROM public.tfai_gst_registration(p_company) g))) FROM q
$fn$;
CREATE FUNCTION public.tfai_sale_address(p_content jsonb, p_part text) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT to_jsonb(array_remove(ARRAY[p_content ->> (p_part || '_line1'), p_content ->> (p_part || '_line2'), nullif(concat_ws(' ', p_content ->> (p_part || '_city'), p_content ->> (p_part || '_province'), p_content ->> (p_part || '_postal')), ''),
    CASE WHEN p_content ->> (p_part || '_country') <> 'CA' THEN (SELECT c.name FROM public.tfai_countries() c WHERE c.code = p_content ->> (p_part || '_country')) END], NULL))
$fn$;

-- The paper with every word and figure that stands on it; the writer (dkSale_ in agent/k4/desk.js, the same code in the Worker) only sets it. It is made once, when the paper gets its number, and kept
-- with that act; a later change of the customer, the company or the look changes no paper that left the draft.
CREATE FUNCTION public.tfai_sale_paper(p_company uuid, p_kind text, p_content jsonb, p_figures jsonb, p_number text, p_of jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_cur text := p_figures ->> 'currency'; v_lang text := coalesce(p_content ->> 'language', 'EN'); v_dec int; c jsonb; k jsonb := '{}'; g public.tfai_trade_logo; v_name text; v_lines jsonb; v_rows jsonb; v_sums jsonb; v_word text := CASE p_kind WHEN 'QUOTE' THEN 'Quote' WHEN 'CREDIT_NOTE' THEN 'Credit note' ELSE 'Invoice' END;
BEGIN
  SELECT x.exponent INTO v_dec FROM public.tfai_currency x WHERE x.code = v_cur;
  SELECT x.content INTO c FROM public.tfai_trade_now(p_company, 'CUSTOMER') x WHERE x.id = public.tfai_uuid(p_content ->> 'customer');
  SELECT coalesce((SELECT x.content FROM public.tfai_trade_now(p_company, 'LOOK') x), '{}'::jsonb) INTO k;
  g := public.tfai_trade_logo_now(p_company);
  v_name := CASE p_kind WHEN 'CREDIT_NOTE' THEN NULL ELSE coalesce(p_content ->> 'title', k ->> CASE p_kind WHEN 'QUOTE' THEN 'title_quote' ELSE 'title_invoice' END) END;
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('name', l.value ->> 'name', 'description', l.value ->> 'description', 'quantity', public.tfai_sale_figure((l.value ->> 'quantity')::numeric, 0), 'unit', l.value ->> 'unit',
             'price', public.tfai_sale_figure((l.value ->> 'price')::numeric, v_dec), 'taxes', (SELECT string_agg(t.value ->> 'short', ', ' ORDER BY t.n) FROM jsonb_array_elements(p_figures -> 'taxes') WITH ORDINALITY t (value, n) WHERE l.value -> 'taxes' ? (t.value ->> 'code')),
             'amount', public.tfai_sale_money((p_figures #>> ARRAY['lines', (l.n - 1)::text, 'amount'])::numeric, v_cur))) ORDER BY l.n), '[]'::jsonb),
         coalesce(jsonb_agg(jsonb_build_array(coalesce(l.value ->> 'name', left(l.value ->> 'description', 200), ''), coalesce(l.value ->> 'quantity', '0'), coalesce(l.value ->> 'price', '0'), (p_figures #>> ARRAY['lines', (l.n - 1)::text, 'amount'])::bigint) ORDER BY l.n), '[]'::jsonb)
    INTO v_lines, v_rows FROM jsonb_array_elements(coalesce(p_content -> 'lines', '[]'::jsonb)) WITH ORDINALITY l (value, n);
  v_sums := jsonb_build_array(jsonb_build_object('key', 'SUBTOTAL', 'value', public.tfai_sale_money((p_figures ->> 'subtotal')::numeric, v_cur)));
  IF (p_figures ->> 'discount')::numeric > 0 THEN v_sums := v_sums || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('key', 'DISCOUNT', 'percent', CASE WHEN p_content ->> 'discount_kind' = 'PERCENT' THEN p_content ->> 'discount' END, 'value', public.tfai_sale_money(-(p_figures ->> 'discount')::numeric, v_cur)))); END IF;
  v_sums := v_sums || coalesce((SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('key', 'TAX', 'code', CASE WHEN t.value ->> 'code' IN ('GST_ZERO', 'GST_EXEMPT') THEN t.value ->> 'code' END, 'name', t.value ->> 'short', 'rate', t.value ->> 'rate', 'number', t.value ->> 'number', 'value', public.tfai_sale_money((t.value ->> 'tax')::numeric, v_cur))) ORDER BY t.n)
                                  FROM jsonb_array_elements(p_figures -> 'taxes') WITH ORDINALITY t (value, n)), '[]'::jsonb)
    || jsonb_build_array(jsonb_build_object('key', 'TOTAL', 'value', public.tfai_sale_money((p_figures ->> 'total')::numeric, v_cur)));
  IF p_figures ? 'deposit' THEN v_sums := v_sums || jsonb_build_array(jsonb_build_object('key', 'DEPOSIT', 'value', public.tfai_sale_money((p_figures ->> 'deposit')::numeric, v_cur))); END IF;
  RETURN jsonb_build_object('layout', 'SALE', 'title', concat_ws(' ', v_word, p_number), 'lines', '[]'::jsonb, 'notes', '[]'::jsonb,
    'sheets', jsonb_build_array(jsonb_build_object('name', 'Lines', 'columns', '[{"title": "Item", "type": "TEXT"}, {"title": "Quantity", "type": "DECIMAL"}, {"title": "Price", "type": "DECIMAL"}, {"title": "Amount", "type": "MONEY", "sum": true}]'::jsonb, 'rows', v_rows)),
    'trace', jsonb_build_array(jsonb_build_object('figure', 'Amounts', 'sources', 'The lines of the paper as a person confirmed them', 'rule', 'Quantity times price, rounded for each line; the discount in proportion; each tax once on the sum of its lines')),
    'sale', jsonb_strip_nulls(jsonb_build_object('kind', p_kind, 'number', p_number, 'language', v_lang, 'layout', coalesce(k ->> 'layout', 'CLEAR'), 'colour', coalesce(k ->> 'colour', '1F4E79'), 'currency', v_cur, 'title', v_name, 'subheading', p_content ->> 'subheading',
      'company', public.tfai_sale_company(p_company), 'customer', CASE WHEN c IS NOT NULL THEN jsonb_strip_nulls(jsonb_build_object('name', c ->> 'name', 'contact', c ->> 'contact', 'lines', public.tfai_sale_address(c, 'bill'))) END,
      'ship', CASE WHEN p_kind <> 'CREDIT_NOTE' AND c ?| '{ship_name,ship_line1,ship_city}' THEN jsonb_strip_nulls(jsonb_build_object('name', c ->> 'ship_name', 'lines', public.tfai_sale_address(c, 'ship'), 'phone', c ->> 'ship_phone', 'note', c ->> 'ship_note')) END,
      'date', public.tfai_sale_day((p_content ->> 'date')::date, v_lang), 'until', public.tfai_sale_day((p_content ->> 'until')::date, v_lang), 'due', public.tfai_sale_day((p_content ->> 'due')::date, v_lang), 'terms', p_content -> 'terms',
      'reference', p_content ->> 'reference', 'of', p_of, 'reason', p_content ->> 'reason', 'hide', coalesce(k -> 'hide', '[]'::jsonb),
      'columns', jsonb_strip_nulls(jsonb_build_object('item', k ->> 'column_item', 'quantity', k ->> 'column_quantity', 'price', k ->> 'column_price', 'amount', k ->> 'column_amount')), 'lines', v_lines, 'sums', v_sums,
      'cad', CASE WHEN p_figures #>> '{cad,state}' = 'OK' AND p_kind <> 'QUOTE' THEN jsonb_build_object('total', public.tfai_sale_money((p_figures #>> '{cad,total}')::numeric, 'CAD'), 'tax', public.tfai_sale_money((p_figures #>> '{cad,tax}')::numeric, 'CAD'), 'rate', p_figures #>> '{cad,rate}',
        'day', public.tfai_sale_day((p_figures #>> '{cad,rate_date}')::date, v_lang), 'source', p_figures #>> '{cad,source}') END,
      'notes', p_content ->> 'notes', 'footer', p_content ->> 'footer', 'logo', CASE WHEN g.sha256 IS NOT NULL THEN jsonb_build_object('version_no', g.version_no, 'sha256', g.sha256, 'type', g.type, 'width', g.width, 'height', g.height) END)));
END $fn$;
-- what a person saw before pressing: when content or figures are others at that moment, nothing is issued
CREATE FUNCTION public.tfai_sale_seal(p_content jsonb, p_figures jsonb) RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT left(encode(sha256(convert_to(p_content::text || p_figures::text, 'UTF8')), 'hex'), 24)
$fn$;

DO $own$ DECLARE f regprocedure; BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ '^tfai_sale_' LOOP EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f); END LOOP;
END $own$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
