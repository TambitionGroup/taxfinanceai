-- Step 7 of the next version (TFAI-DEC-NEXT-007), match invoices: every invoice that nobody decided on yet, beside its payment on the statements, in one list that a person confirms once.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---- what the matching needs to know besides
-- a line of a statement for which nobody writes an invoice: charges of the bank, interest, wages, the tax offices
CREATE FUNCTION public.tfai_line_no_paper(p_descr text) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT p_descr ~* '(\m(bank|account|service|monthly|plan|overdraft|transaction|transfer|wire|nsf|annual|card)\M.{0,20}\m(charges?|fees?)\M|\minterest\M|payroll|\mwages?\M|salar|\mcpp\M|\mei\M|\mwsib\M|receiver general|\mcra\M|\mgst\M|\mhst\M|income tax|penalt)'
$fn$;

-- The purchases for which a person said that there is no invoice. The mark of a line that a person booked stands on that entry (version 0 here: it has no row of its own); what the line said before rests as long as the entry holds it.
CREATE FUNCTION public.tfai_lines_no_invoice(p_company uuid) RETURNS SETOF public.tfai_line_no_invoice LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH b AS MATERIALIZED (SELECT q.*, public.tfai_uuid(l.value ->> 'line') AS line_id FROM (SELECT DISTINCT ON (x.id) x.* FROM public.tfai_booking x WHERE x.company_id = p_company ORDER BY x.id, x.version_no DESC) q CROSS JOIN LATERAL jsonb_array_elements(coalesce(q.figures -> 'proofs', '[]'::jsonb)) l WHERE q.state = 'POSTED')
  SELECT z.* FROM (SELECT DISTINCT ON (x.line_id) x.* FROM public.tfai_line_no_invoice x WHERE x.company_id = p_company ORDER BY x.line_id, x.version_no DESC) z WHERE z.state = 'MARKED' AND NOT EXISTS (SELECT 1 FROM b WHERE b.line_id = z.line_id)
  UNION ALL
  SELECT p_company, b.line_id, 0, 'MARKED', (SELECT left(string_agg(DISTINCT a.name, ', '), 200) FROM jsonb_array_elements(b.figures -> 'lines') f JOIN public.tfai_chart_account a ON a.company_id = p_company AND a.id::text = f.value ->> 'account'), left(coalesce(b.content ->> 'note', b.content ->> 'what'), 400), NULL::uuid, b.set_by_id::bigint, b.set_at
    FROM b WHERE b.kind = 'OUT' AND b.figures ->> 'paper' = 'NONE'
$fn$;

-- the lines of tfai_invoice_lines and, besides, those of a statement in order that nobody confirmed yet (ok false): the press confirms them together with their invoice
CREATE FUNCTION public.tfai_press_lines(p_company uuid, p_side text, p_from date, p_to date) RETURNS SETOF jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH func AS (SELECT coalesce((public.tfai_profile_current(p_company)).fields ->> 'functional_currency', 'CAD') AS cur, (public.tfai_recon_rules_current(p_company)).fx_rates AS rates),
  st AS MATERIALIZED (SELECT z.id, a.id AS account_id, a.kind, a.display_name, public.tfai_statement_wait(p_company, z.id) IS NULL AS fine
                        FROM public.tfai_account a CROSS JOIN LATERAL public.tfai_recon_statements(p_company, a.id) z WHERE a.company_id = p_company AND a.kind IN ('BANK', 'CARD')),
  no AS MATERIALIZED (SELECT z.line_id FROM public.tfai_lines_no_invoice(p_company) z),
  l AS MATERIALIZED (SELECT t.*, st.kind, st.display_name, st.fine, public.tfai_line_counts(p_company, t.id) AS ok
                       FROM st JOIN public.tfai_txn_line t ON t.company_id = p_company AND t.statement_id = st.id
                      WHERE t.posted_on BETWEEN p_from AND p_to AND t.duplicate_of_id IS NULL AND t.amount_minor > 0 AND public.tfai_line_out(st.kind, t.effect) = (p_side = 'EXPENSE'))
  SELECT jsonb_build_object('id', l.id, 'date', l.posted_on, 'descr', concat_ws(' ', l.description, nullif(l.external_ref, '')), 'text', l.description, 'cur', l.currency, 'amt', l.amount_minor, 'account', l.display_name, 'account_id', l.account_id,
           'fcur', x.v ->> 'txn_currency', 'famt', (x.v ->> 'txn_minor')::bigint, 'val', CASE WHEN l.currency = f.cur THEN l.amount_minor ELSE (x.v ->> 'value_minor')::bigint END,
           'ok', l.ok, 'token', concat_ws('.', l.id, l.version_no, coalesce(c.version_no, 0)), 'class', coalesce(c.class, 'UNRESOLVED'), 'class_basis', coalesce(c.basis, 'NONE'), 'marked', l.id IN (SELECT no.line_id FROM no))
    FROM func f CROSS JOIN l CROSS JOIN LATERAL (SELECT public.tfai_recon_fx(p_company, l.id, f.cur, f.rates) AS v) x
    LEFT JOIN LATERAL (SELECT y.class, y.basis, y.version_no FROM public.tfai_line_class y WHERE y.company_id = p_company AND y.line_id = l.id ORDER BY y.version_no DESC LIMIT 1) c ON true
   WHERE (l.ok OR l.fine)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_event_member m JOIN public.tfai_economic_event e ON e.company_id = m.company_id AND e.id = m.event_id
                      WHERE m.company_id = p_company AND m.member_type = 'TXN_LINE' AND m.member_id = l.id AND e.kind IN ('TRANSFER', 'CARD_SETTLEMENT'))
   ORDER BY l.posted_on, l.line_no, l.id
$fn$;

-- the matching with the statements, and beside it what a person said was paid in cash: that one asks for no line
CREATE FUNCTION public.tfai_invoice_match_all(p_side text, p_docs jsonb, p_lines jsonb, p_ans jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT public.tfai_invoice_match_bank(p_side, coalesce(jsonb_agg(q.x ORDER BY q.n) FILTER (WHERE NOT q.cash), '[]'::jsonb), p_lines, p_ans)
      || coalesce(jsonb_object_agg(q.x ->> 'id', jsonb_build_object('how', 'CASH', 'sure', true, 'lines', '[]'::jsonb, 'settled', q.x -> 'total', 'value', round((q.x ->> 'total')::numeric * (q.x ->> 'fx')::numeric), 'last', q.x -> 'issue',
           'rows', jsonb_build_array(jsonb_build_object('id', NULL, 'date', q.x -> 'issue', 'descr', 'Paid in cash', 'cur', q.x -> 'cur', 'amt', q.x -> 'total', 'account', NULL, 'account_id', NULL)))) FILTER (WHERE q.cash), '{}'::jsonb)
    FROM (SELECT d.x, d.n, coalesce((d.x ->> 'cash')::boolean, false) AND NOT coalesce((d.x ->> 'owner_paid')::boolean, false) AS cash FROM jsonb_array_elements(p_docs) WITH ORDINALITY d (x, n)) q
$fn$;

-- The postings that ask for no invoice. In the own books: what was entered by hand with the mark "no paper" or with its paper attached. In an outside ledger: the same amount as a marked purchase within a week, without a tax. Each is used once.
CREATE FUNCTION public.tfai_invoice_said(p_company uuid, p_side text, p_units jsonb, p_match jsonb, p_lines jsonb) RETURNS text[] LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  r record;
  v_keys text[] := '{}';
  v_used uuid[] := '{}';
  v_booked text[] := '{}';
BEGIN
  FOR r IN
    WITH q AS MATERIALIZED (SELECT x.u ->> 'key' AS key, (x.u ->> 'date')::date AS day, x.u ->> 'descr' AS descr, abs((x.u ->> 'net')::numeric) AS net FROM jsonb_array_elements(p_units) x (u)
                             WHERE NOT EXISTS (SELECT 1 FROM jsonb_each(p_match) m WHERE m.value ->> 'key' = x.u ->> 'key')),
    k AS MATERIALIZED (SELECT b.entry_no, b.no, (SELECT sum((f.value ->> 'cad')::numeric) FROM jsonb_array_elements(coalesce(b.figures -> 'lines', '[]'::jsonb)) f) AS cad FROM public.tfai_booking_now(p_company) b
                        WHERE b.state = 'POSTED' AND b.figures ->> 'paper' IN ('NONE', 'ADDED') AND b.kind = ANY (CASE p_side WHEN 'EXPENSE' THEN '{OUT,PRIVATE,JOURNAL}' ELSE '{IN,JOURNAL}' END::text[])),
    -- the words as the check shows them: the note of the line or the words of the entry, with the name of the other party before them (tfai_invoice_gl)
    g AS MATERIALIZED (SELECT DISTINCT o.entry_no, o.entry_date AS day, CASE WHEN o.party IS NULL OR position(lower(o.party) IN lower(o.description)) > 0 THEN o.description ELSE o.party || ' - ' || o.description END AS descr
                         FROM public.tfai_book_own(p_company, (SELECT min(q.day) FROM q), (SELECT max(q.day) FROM q)) o),
    c AS (SELECT g.day, g.descr, bool_and(k.entry_no IS NOT NULL) AS whole FROM g LEFT JOIN k ON k.entry_no = g.entry_no GROUP BY 1, 2)
    SELECT q.key, q.descr || '|' || k.entry_no AS booked, c.whole FROM q JOIN c ON c.day = q.day AND c.descr = q.descr JOIN g ON g.day = q.day AND g.descr = q.descr JOIN k ON k.entry_no = g.entry_no
     WHERE c.whole OR q.net = k.cad  -- every entry with this day and these words is marked, or the amount tells which one it is
     ORDER BY q.net IS DISTINCT FROM k.cad, k.no, q.key LOOP
    CONTINUE WHEN r.key = ANY (v_keys) OR (NOT r.whole AND r.booked = ANY (v_booked));
    v_keys := v_keys || r.key;
    v_booked := v_booked || r.booked;
  END LOOP;
  IF p_side <> 'EXPENSE' THEN RETURN v_keys; END IF;
  FOR r IN SELECT q.u ->> 'key' AS key, l.id FROM public.tfai_lines_no_invoice(p_company) z JOIN jsonb_to_recordset(p_lines) l (id uuid, date date, val numeric) ON l.id = z.line_id AND z.version_no > 0
             JOIN jsonb_array_elements(p_units) q (u) ON coalesce((q.u ->> 'tax')::numeric, 0) = 0 AND l.val IN ((q.u ->> 'gross')::numeric, (q.u ->> 'net')::numeric) AND abs((q.u ->> 'date')::date - l.date) <= 7
            WHERE NOT EXISTS (SELECT 1 FROM jsonb_each(p_match) m WHERE m.value ->> 'key' = q.u ->> 'key') ORDER BY abs((q.u ->> 'date')::date - l.date), l.date, l.id, q.u ->> 'key' LOOP
    CONTINUE WHEN r.key = ANY (v_keys) OR r.id = ANY (v_used);
    v_keys := v_keys || r.key;
    v_used := v_used || r.id;
  END LOOP;
  RETURN v_keys;
END $fn$;

-- the people who can have paid something for the company: the shareholders, then the employees
CREATE FUNCTION public.tfai_press_persons(p_company uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH s AS (SELECT 1 AS o, 'SHAREHOLDER:' || e.item_id AS key, btrim(e.content ->> 'name') AS name FROM public.tfai_register_now(p_company, 'SHAREHOLDER') e WHERE btrim(coalesce(e.content ->> 'name', '')) <> ''),
  w AS (SELECT 2 AS o, 'EMPLOYEE:' || e.id AS key, btrim(v.data ->> 'name') AS name FROM public.tfai_employee e
          JOIN LATERAL (SELECT y.data FROM public.tfai_employee_version y WHERE y.company_id = p_company AND y.employee_id = e.id ORDER BY y.version_no DESC LIMIT 1) v ON true
         WHERE e.company_id = p_company AND btrim(coalesce(v.data ->> 'name', '')) <> '' AND lower(btrim(v.data ->> 'name')) NOT IN (SELECT lower(s.name) FROM s))
  SELECT coalesce(jsonb_agg(jsonb_build_object('key', q.key, 'name', q.name) ORDER BY q.o, q.name, q.key), '[{"key": "OWNER", "name": "The owner"}]'::jsonb) FROM (SELECT * FROM s UNION ALL SELECT * FROM w) q
$fn$;

-- a line as the list shows it
CREATE FUNCTION public.tfai_press_line(l jsonb) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('id', l -> 'id', 'token', l -> 'token', 'date', l -> 'date', 'text', l -> 'text', 'amount', public.tfai_minor_decimal((l ->> 'amt')::bigint, l ->> 'cur'), 'currency', l -> 'cur', 'account', l -> 'account',
    'confirmed', l -> 'ok', 'class', l -> 'class', 'marked', CASE WHEN (l ->> 'marked')::boolean THEN true END))
$fn$;

-- an accepted document as a row of the list
CREATE FUNCTION public.tfai_press_doc(d jsonb, p_side text) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object('key', 'DOC:' || (d ->> 'id'), 'side', p_side, 'booked', true, 'source_id', d -> 'source_id', 'record_id', d -> 'record_id', 'doc_id', d -> 'id', 'party', d -> 'party', 'number', d -> 'number', 'issue', d -> 'issue', 'due', d -> 'due', 'currency', d -> 'cur',
    'total', public.tfai_minor_decimal((d ->> 'total')::bigint, d ->> 'cur'), 'tax', public.tfai_minor_decimal((d ->> 'tax')::bigint, d ->> 'cur'), 'asks', '[]'::jsonb))
$fn$;

-- one side of the list as it stands now. A match of an accepted invoice with a confirmed line never moves: it is found first and held while the rest is matched.
CREATE FUNCTION public.tfai_press_side(p_company uuid, p_side text, per public.tfai_fiscal_period) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_since date := per.start_date - 180;
  v_until date := per.end_date + 90;
  v_ans jsonb;
  v_docs jsonb;
  v_taken jsonb;
  v_lines jsonb;
  v_by jsonb;
  v_of jsonb;
  v_held jsonb;   -- what is settled: accepted invoices with confirmed lines
  pm jsonb;
  v_roles jsonb;
  v_accounts jsonb;
  v_only text;
  v_persons jsonb := public.tfai_press_persons(p_company);
  v_used text[];
  v_named text[] := '{}';
  v_rows jsonb := '[]'::jsonb;
  k record;
  d jsonb;
  m jsonb;
  c jsonb;
  v_chk jsonb;
  v_asks text[];
  v_needs text[];
  v_pay text;
  v_owner boolean;
  v_shown jsonb;
  v_account text;
  v_by_whom text;
BEGIN
  SELECT coalesce(jsonb_agg(to_jsonb(a) ORDER BY a.subject, a.question, a.target), '[]'::jsonb) INTO v_ans FROM public.tfai_invoice_answers(p_company, p_side) a;
  SELECT coalesce(jsonb_agg(x), '[]'::jsonb), coalesce(jsonb_agg(x) FILTER (WHERE x ->> 'review' = 'ACCEPTED'), '[]'::jsonb) INTO v_docs, v_taken FROM public.tfai_invoice_documents(p_company, p_side, v_since, v_until) x;
  IF p_side = 'EXPENSE' THEN  -- rent and entered costs take their payment as well, unless the paper for them is here
    v_taken := v_taken || (SELECT coalesce(jsonb_agg(x || '{"review": "ACCEPTED"}'), '[]'::jsonb) FROM public.tfai_cost_documents(p_company, v_taken, v_since, v_until) x);
    v_docs := v_docs || (SELECT coalesce(jsonb_agg(x || '{"review": "ACCEPTED"}'), '[]'::jsonb) FROM public.tfai_cost_documents(p_company, v_docs, v_since, v_until) x);
  END IF;
  SELECT coalesce(jsonb_agg(x), '[]'::jsonb) INTO v_lines FROM public.tfai_press_lines(p_company, p_side, v_since - 5, per.end_date + 270) x;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(v_docs) x WHERE (x ->> 'total')::bigint < 0) THEN
    v_lines := v_lines || (SELECT coalesce(jsonb_agg(x || jsonb_build_object('amt', -(x ->> 'amt')::bigint, 'famt', -(x ->> 'famt')::bigint, 'val', -(x ->> 'val')::bigint)), '[]'::jsonb)
      FROM public.tfai_press_lines(p_company, CASE p_side WHEN 'EXPENSE' THEN 'INCOME' ELSE 'EXPENSE' END, v_since - 5, per.end_date + 270) x);
  END IF;
  v_held := public.tfai_invoice_match_all(p_side, v_taken, (SELECT coalesce(jsonb_agg(x ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(v_lines) WITH ORDINALITY q (x, n) WHERE (x ->> 'ok')::boolean), v_ans);
  SELECT coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb) INTO v_held FROM jsonb_each(v_held) e WHERE (e.value ->> 'sure')::boolean;
  pm := public.tfai_invoice_match_all(p_side, v_docs, v_lines, v_ans || (SELECT coalesce(jsonb_agg(jsonb_build_object('subject', 'DOC:' || e.key, 'question', 'BANK_LINE', 'target', z.id, 'answer', 'ACCEPT')), '[]'::jsonb)
    FROM jsonb_each(v_held) e CROSS JOIN LATERAL jsonb_array_elements_text(e.value -> 'lines') z (id)
   WHERE NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_ans) a WHERE a ->> 'subject' = 'DOC:' || e.key AND a ->> 'question' = 'BANK_LINE' AND a ->> 'target' = z.id)));
  -- bills that the owner pays by the kind of their use, and no line of the company settled them
  SELECT coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb) INTO pm FROM jsonb_each(pm) e
   WHERE (e.value ->> 'sure')::boolean OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_docs) x WHERE x ->> 'id' = e.key AND (x ->> 'owner_pays')::boolean);
  SELECT coalesce(jsonb_object_agg(x ->> 'id', x), '{}'::jsonb) INTO v_by FROM jsonb_array_elements(v_lines) x;
  SELECT coalesce(jsonb_object_agg(x ->> 'record_id', x), '{}'::jsonb) INTO v_of FROM jsonb_array_elements(v_docs) x WHERE x ->> 'record_id' IS NOT NULL;
  v_used := ARRAY(SELECT DISTINCT z.id FROM jsonb_each(pm) e CROSS JOIN LATERAL jsonb_array_elements_text(e.value -> 'lines') z (id));
  SELECT coalesce(jsonb_object_agg(r.account, r.role), '{}'::jsonb), coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('account', r.account, 'name', nullif(nullif(r.name, r.account), ''), 'role', r.role)) ORDER BY r.account), '[]'::jsonb), CASE WHEN p_side = 'INCOME' AND count(*) = 1 THEN min(r.account) END
    INTO v_roles, v_accounts, v_only
    FROM public.tfai_invoice_roles(p_company) r WHERE CASE p_side WHEN 'INCOME' THEN r.role = 'INCOME' ELSE r.role IN ('COST', 'ASSET', 'NO_INVOICE') END;

  -- 1. every invoice that nobody decided on
  FOR k IN SELECT q.*, s.original_filename AS name, r.copy_file_id FROM public.tfai_invoice_review_rows(p_company, p_side, per) q JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = q.source_id
             JOIN public.tfai_extraction_record r ON r.company_id = p_company AND r.id = q.record_id WHERE q.state = 'WAITING' ORDER BY q.issue NULLS FIRST, q.seq LOOP
    IF k.ai IS NULL THEN
      v_rows := v_rows || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('key', 'SRC:' || k.source_id, 'group', 'READ', 'side', p_side, 'state', 'REVIEW', 'source_id', k.source_id, 'name', k.name, 'copy_file_id', k.copy_file_id)));
      CONTINUE;
    END IF;
    d := v_of -> k.record_id::text;
    m := pm -> (d ->> 'id');
    v_chk := public.tfai_invoice_list_check(p_company, k.source_id, k.record_id, 'ACCEPTED', NULL);
    v_asks := CASE WHEN v_chk IS NULL THEN '{}'::text[] WHEN v_chk ->> 'code' = 'E-YEAR-LOCKED' THEN ARRAY['YEAR_LOCKED'] WHEN jsonb_array_length(coalesce(v_chk -> 'findings', '[]')) = 0 THEN ARRAY['AI_QUESTION']
                   ELSE ARRAY(SELECT jsonb_array_elements_text(v_chk -> 'findings')) END;
    v_owner := coalesce((d ->> 'owner_paid')::boolean OR ((d ->> 'owner_pays')::boolean AND m IS NULL), false);
    c := '[]'::jsonb;
    v_shown := (SELECT coalesce(jsonb_agg(public.tfai_press_line(v_by -> z.id) ORDER BY z.n), '[]'::jsonb) FROM jsonb_array_elements_text(m -> 'lines') WITH ORDINALITY z (id, n));
    v_pay := CASE WHEN m IS NOT NULL THEN 'BANK' WHEN v_owner THEN 'PERSON' ELSE 'OPEN' END;
    IF m IS NOT NULL THEN
      IF NOT (m ->> 'sure')::boolean THEN v_asks := v_asks || 'AMOUNT_ONLY'::text; END IF;
    ELSIF d IS NOT NULL AND NOT v_owner THEN  -- lines of the same amount that something else fits as well: the person says which
      SELECT coalesce(jsonb_agg(public.tfai_press_line(x) ORDER BY abs((x ->> 'date')::date - (d ->> 'issue')::date), x ->> 'date', x ->> 'id'), '[]'::jsonb) INTO c FROM jsonb_array_elements(v_lines) x
       WHERE ((x ->> 'cur' = d ->> 'cur' AND x -> 'amt' = d -> 'total') OR (x ->> 'fcur' = d ->> 'cur' AND x -> 'famt' = d -> 'total')) AND NOT x ->> 'id' = ANY (v_used)
         AND (x ->> 'date')::date BETWEEN (d ->> 'issue')::date - 5 AND coalesce(d ->> 'due', d ->> 'issue')::date + 60
         AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_ans) a WHERE a ->> 'subject' = 'DOC:' || (d ->> 'id') AND a ->> 'question' = 'BANK_LINE' AND a ->> 'target' = x ->> 'id' AND a ->> 'answer' = 'REJECT');
      IF jsonb_array_length(c) = 1 THEN v_asks := v_asks || 'AMOUNT_ONLY'::text; v_pay := 'BANK'; v_shown := c;
      ELSIF jsonb_array_length(c) > 1 THEN v_asks := v_asks || 'SEVERAL_LINES'::text; v_pay := NULL;
      ELSIF (d ->> 'paid_mark')::boolean AND public.tfai_invoice_bank_covers(p_company, (d ->> 'issue')::date, (d ->> 'issue')::date + 10) THEN v_asks := v_asks || 'PAID_NO_LINE'::text; v_pay := NULL; END IF;
      v_named := v_named || ARRAY(SELECT x ->> 'id' FROM jsonb_array_elements(c) x);
    END IF;
    -- the account: what the AI proposed, else the one a person took last for this party, else the only one there is
    SELECT q.account, q.b INTO v_account, v_by_whom FROM (
      SELECT * FROM (SELECT w.account, 'AI' AS b, 1 AS o FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.source_id = k.source_id AND w.actor = 'AI' ORDER BY w.seq DESC LIMIT 1) a
      UNION ALL SELECT * FROM (SELECT w.account, 'PARTY', 2 FROM public.tfai_invoice_review w JOIN (SELECT z.record_id, z.supplier_key AS pkey FROM public.tfai_supplier_document z WHERE p_side = 'EXPENSE' AND z.company_id = p_company
                                 UNION ALL SELECT z.record_id, z.customer_key FROM public.tfai_customer_invoice z WHERE p_side = 'INCOME' AND z.company_id = p_company) t ON t.record_id = w.record_id
                                 WHERE w.company_id = p_company AND w.actor = 'PERSON' AND w.result = 'ACCEPTED' AND w.account IS NOT NULL AND t.pkey = d ->> 'pkey' ORDER BY w.seq DESC LIMIT 1) b
      UNION ALL SELECT v_only, 'ONLY', 3) q WHERE q.account IS NOT NULL AND (v_roles = '{}' OR v_roles ? q.account) ORDER BY q.o LIMIT 1;
    v_needs := CASE WHEN v_account IS NULL AND v_roles <> '{}' THEN ARRAY['account'] ELSE '{}'::text[] END || CASE WHEN v_pay IS NULL THEN ARRAY['payment'] ELSE '{}'::text[] END
      || CASE WHEN v_pay = 'PERSON' AND jsonb_array_length(v_persons) > 1 THEN ARRAY['person'] ELSE '{}'::text[] END;
    v_rows := v_rows || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('key', 'SRC:' || k.source_id, 'group', CASE WHEN cardinality(v_asks) > 0 THEN 'QUESTION' WHEN m IS NOT NULL THEN 'MATCHED' ELSE 'OPEN' END, 'side', p_side,
      'source_id', k.source_id, 'record_id', k.record_id, 'doc_id', d -> 'id', 'name', k.name, 'copy_file_id', k.copy_file_id, 'party', coalesce(d ->> 'party', k.party), 'number', coalesce(d ->> 'number', k.number), 'issue', coalesce(d ->> 'issue', k.issue::text), 'due', d -> 'due',
      'currency', coalesce(d ->> 'cur', k.currency), 'total', coalesce(public.tfai_minor_decimal((d ->> 'total')::bigint, d ->> 'cur'), k.total), 'tax', public.tfai_minor_decimal((d ->> 'tax')::bigint, d ->> 'cur'),
      'paid', CASE WHEN (m ->> 'settled')::numeric < (d ->> 'total')::numeric THEN public.tfai_minor_decimal((m ->> 'settled')::bigint, d ->> 'cur') END, 'account', v_account, 'account_by', CASE WHEN v_account IS NOT NULL THEN v_by_whom END,
      'payment', v_pay, 'person', CASE WHEN v_pay = 'PERSON' AND jsonb_array_length(v_persons) = 1 THEN v_persons #> '{0,key}' END, 'how', m -> 'how', 'lines', v_shown, 'candidates', CASE WHEN jsonb_array_length(c) > 1 THEN c END, 'asks', to_jsonb(v_asks), 'needs', to_jsonb(v_needs))));
  END LOOP;

  -- 2. bills and invoices that are accepted already, and a line that nobody confirmed yet brings their payment
  FOR d IN SELECT x FROM jsonb_array_elements(v_docs) WITH ORDINALITY q (x, n) WHERE x ->> 'review' = 'ACCEPTED' AND x ->> 'record_id' IS NOT NULL AND NOT (x ->> 'dup')::boolean AND NOT (x ->> 'owner_paid')::boolean AND NOT coalesce((x ->> 'cash')::boolean, false) ORDER BY x ->> 'issue', n LOOP
    m := pm -> (d ->> 'id');
    CONTINUE WHEN m IS NULL;
    v_shown := (SELECT coalesce(jsonb_agg(public.tfai_press_line(v_by -> z.id) ORDER BY z.n), '[]'::jsonb) FROM jsonb_array_elements_text(m -> 'lines') WITH ORDINALITY z (id, n) WHERE NOT coalesce(v_held #> ARRAY[d ->> 'id', 'lines'], '[]'::jsonb) ? z.id);
    CONTINUE WHEN v_shown = '[]' OR NOT ((d ->> 'issue')::date BETWEEN per.start_date AND per.end_date OR EXISTS (SELECT 1 FROM jsonb_array_elements(v_shown) z WHERE (z ->> 'date')::date BETWEEN per.start_date AND per.end_date));
    v_asks := CASE WHEN (m ->> 'sure')::boolean THEN '{}'::text[] WHEN public.tfai_year_locked(p_company, (d ->> 'issue')::date) IS NOT NULL THEN ARRAY['YEAR_LOCKED', 'AMOUNT_ONLY'] ELSE ARRAY['AMOUNT_ONLY'] END;
    v_rows := v_rows || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('key', 'DOC:' || (d ->> 'id'), 'group', CASE WHEN cardinality(v_asks) > 0 THEN 'QUESTION' ELSE 'MATCHED' END, 'side', p_side, 'booked', true, 'source_id', d -> 'source_id', 'record_id', d -> 'record_id', 'doc_id', d -> 'id',
      'name', (SELECT s.original_filename FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id::text = d ->> 'source_id'), 'copy_file_id', (SELECT s.copy_file_id FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id::text = d ->> 'source_id'),
      'given', (SELECT z.number FROM public.tfai_invoice_number z WHERE z.company_id = p_company AND z.source_id::text = d ->> 'source_id' AND z.state = 'GIVEN'), 'party', d -> 'party', 'number', d -> 'number', 'issue', d -> 'issue', 'due', d -> 'due', 'currency', d -> 'cur',
      'total', public.tfai_minor_decimal((d ->> 'total')::bigint, d ->> 'cur'), 'tax', public.tfai_minor_decimal((d ->> 'tax')::bigint, d ->> 'cur'), 'paid', CASE WHEN (m ->> 'settled')::numeric < (d ->> 'total')::numeric THEN public.tfai_minor_decimal((m ->> 'settled')::bigint, d ->> 'cur') END,
      'account', (SELECT w.account FROM public.tfai_invoice_review w WHERE w.company_id = p_company AND w.source_id::text = d ->> 'source_id' AND w.actor = 'PERSON' ORDER BY w.seq DESC LIMIT 1),
      'payment', 'BANK', 'how', m -> 'how', 'lines', v_shown, 'asks', to_jsonb(v_asks), 'needs', '[]'::jsonb)));
  END LOOP;

  -- 3. purchases on the statements that no invoice stands for
  IF p_side = 'EXPENSE' THEN
    v_rows := v_rows || (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('key', 'LINE:' || (q.x ->> 'id'), 'group', 'LINE', 'side', p_side, 'party', q.x -> 'text', 'issue', q.x -> 'date', 'currency', q.x -> 'cur', 'total', public.tfai_minor_decimal((q.x ->> 'amt')::bigint, q.x ->> 'cur'),
        'account', q.account, 'account_by', CASE WHEN q.account IS NOT NULL THEN 'PARTY' END, 'lines', jsonb_build_array(public.tfai_press_line(q.x)), 'asks', '[]'::jsonb, 'needs', CASE WHEN q.account IS NULL AND v_roles <> '{}' THEN '["account"]'::jsonb ELSE '[]' END)) ORDER BY q.x ->> 'date', q.n), '[]'::jsonb)
      FROM (SELECT z.x, z.n, (SELECT y.account FROM public.tfai_line_no_invoice y JOIN public.tfai_txn_line t ON t.company_id = p_company AND t.id = y.line_id WHERE y.company_id = p_company AND y.state = 'MARKED' AND y.account IS NOT NULL
                                 AND (v_roles = '{}' OR v_roles ? y.account) AND t.description = z.x ->> 'text' ORDER BY y.set_at DESC, y.line_id LIMIT 1) AS account
              FROM jsonb_array_elements(v_lines) WITH ORDINALITY z (x, n)
             WHERE (z.x ->> 'amt')::bigint > 0 AND (z.x ->> 'date')::date BETWEEN per.start_date AND per.end_date AND NOT (z.x ->> 'marked')::boolean AND NOT z.x ->> 'id' = ANY (v_used || v_named)
               AND z.x ->> 'class' IN ('OPERATING_EXPENSE', 'CAPITAL_EXPENDITURE', 'UNRESOLVED') AND NOT public.tfai_line_no_paper(z.x ->> 'text') AND public.tfai_line_used(p_company, (z.x ->> 'id')::uuid) IS NULL
               -- the same amount came in on another account of the company within five days: money that only moved
               AND NOT EXISTS (SELECT 1 FROM public.tfai_txn_line o JOIN public.tfai_account b ON b.company_id = o.company_id AND b.id = o.account_id AND b.kind IN ('BANK', 'CARD') WHERE o.company_id = p_company AND o.account_id::text <> z.x ->> 'account_id'
                                  AND NOT public.tfai_line_out(b.kind, o.effect) AND o.currency = z.x ->> 'cur' AND o.amount_minor = (z.x ->> 'amt')::bigint AND abs(o.posted_on - (z.x ->> 'date')::date) <= 5 AND o.duplicate_of_id IS NULL)) q);
  END IF;

  -- 4. files of the year that are not copied or not read yet
  v_rows := v_rows || (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('key', q.key, 'group', 'READ', 'side', p_side, 'state', q.state, 'name', q.name, 'copy_file_id', q.copy_file_id)) ORDER BY q.name, q.key), '[]'::jsonb) FROM (
      SELECT 'FILE:' || f.file_id AS key, 'COPY' AS state, f.name, NULL AS copy_file_id FROM public.tfai_inbox_file f WHERE f.company_id = p_company AND f.gone_at IS NULL AND f.state IN ('WAITING', 'ACCEPTED')
         AND public.tfai_folder_hint(f.folder) @> jsonb_build_object('kind', 'INVOICE_' || p_side, 'year', public.tfai_fiscal_year_no(per)) AND NOT public.tfai_inbox_receipt(p_company, f.file_id, f.revision)
      UNION ALL SELECT 'PAPER:' || y.id, 'READ', y.name, y.copy_file_id FROM public.tfai_papers(p_company) y WHERE y.kind = 'INVOICE_' || p_side AND y.year = public.tfai_fiscal_year_no(per)
         AND NOT EXISTS (SELECT 1 FROM public.tfai_extraction_record r WHERE r.company_id = p_company AND r.source_id = y.id AND r.state = 'ACTIVE')) q);

  -- one line for several invoices: they are confirmed together or not at all
  SELECT coalesce(jsonb_agg(r.x || CASE WHEN w.keys IS NOT NULL THEN jsonb_build_object('with', w.keys) ELSE '{}'::jsonb END ORDER BY r.n), '[]'::jsonb) INTO v_rows FROM jsonb_array_elements(v_rows) WITH ORDINALITY r (x, n)
    LEFT JOIN LATERAL (SELECT jsonb_agg(o.x -> 'key' ORDER BY o.n) AS keys FROM jsonb_array_elements(v_rows) WITH ORDINALITY o (x, n) WHERE r.x ->> 'how' = 'TOGETHER' AND o.x ->> 'how' = 'TOGETHER' AND o.n <> r.n AND o.x #> '{lines,0,id}' = r.x #> '{lines,0,id}') w ON true;
  SELECT coalesce(jsonb_agg(CASE WHEN r.x ->> 'group' = 'READ' THEN r.x ELSE r.x || jsonb_build_object('tick', NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_rows) o (x) WHERE (o.x ->> 'key' = r.x ->> 'key' OR coalesce(r.x -> 'with', '[]') ? (o.x ->> 'key'))
           AND (o.x ->> 'group' NOT IN ('MATCHED', 'OPEN') OR o.x -> 'needs' <> '[]'))) END ORDER BY r.n), '[]'::jsonb) INTO v_rows FROM jsonb_array_elements(v_rows) WITH ORDINALITY r (x, n);
  RETURN jsonb_build_object('side', p_side, 'rows', v_rows, 'docs', v_docs, 'lines', v_lines, 'match', pm, 'held', v_held, 'answers', v_ans, 'roles', v_roles, 'accounts', v_accounts, 'persons', v_persons, 'used', to_jsonb(v_used || v_named));
END $fn$;

-- ---- the list
CREATE FUNCTION public.tfai_invoice_press_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  v_side text;
  v_view text := coalesce(nullif(p ->> 'view', ''), 'LIST');
  v_key text := coalesce(p ->> 'key', '');
  v_group text := nullif(p ->> 'group', '');
  v_from int := 0;
  s jsonb;
  v_rows jsonb := '[]'::jsonb;
  v_roles jsonb := '{}'::jsonb;
  v_none jsonb;
  d jsonb;
  l jsonb;
  v_one jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  per := public.tfai_output_period(p_company, p);
  v_side := public.tfai_invoice_side(p, true);
  IF v_view NOT IN ('LIST', 'NO_INVOICE', 'CHOOSE') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "view", "allowed": ["LIST", "NO_INVOICE", "CHOOSE"]}'); END IF;
  IF v_group <> ALL ('{MATCHED,OPEN,QUESTION,READ,LINE}'::text[]) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "group", "allowed": ["MATCHED", "OPEN", "QUESTION", "READ", "LINE"]}'); END IF;
  IF p ? 'offset' THEN
    IF NOT public.tfai_intake_int(p -> 'offset', 0, 100000) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "offset", "min": 0, "max": 100000}'); END IF;
    v_from := (p ->> 'offset')::int;
  END IF;
  IF v_view <> 'LIST' AND public.tfai_held(p_company, p_user) THEN RETURN jsonb_build_object('view', v_view, 'fiscal_year', public.tfai_fiscal_year_no(per), 'period_end', per.end_date, 'held', true, 'rows', '[]'::jsonb); END IF;
  SELECT jsonb_build_object('count', count(*), 'sums', coalesce((SELECT jsonb_agg(jsonb_build_object('currency', y.currency, 'total', public.tfai_minor_decimal(y.m, y.currency)) ORDER BY y.currency) FROM (
           SELECT t.currency, sum(t.amount_minor)::bigint AS m FROM public.tfai_lines_no_invoice(p_company) z JOIN public.tfai_txn_line t ON t.company_id = p_company AND t.id = z.line_id WHERE t.posted_on BETWEEN per.start_date AND per.end_date GROUP BY t.currency) y), '[]'::jsonb))
    INTO v_none FROM public.tfai_lines_no_invoice(p_company) z JOIN public.tfai_txn_line t ON t.company_id = p_company AND t.id = z.line_id WHERE t.posted_on BETWEEN per.start_date AND per.end_date;
  IF v_view = 'NO_INVOICE' THEN  -- the purchases without an invoice, for the CPA
    RETURN jsonb_build_object('view', v_view, 'fiscal_year', public.tfai_fiscal_year_no(per), 'year_name', per.label, 'period_end', per.end_date, 'locked', public.tfai_year_locked(p_company, per.end_date) IS NOT NULL, 'can_confirm', public.tfai_line_confirm_right(p_company, p_user), 'no_invoice', v_none,
      'rows', (SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('key', 'LINE:' || t.id, 'date', t.posted_on, 'text', t.description, 'amount', public.tfai_minor_decimal(t.amount_minor, t.currency), 'currency', t.currency, 'bank_account', a.display_name, 'account', z.account, 'note', z.note,
                 'marked_by', public.tfai_person_name(z.set_by_id), 'marked_at', z.set_at)) ORDER BY t.posted_on, t.line_no, t.id), '[]'::jsonb)
                 FROM public.tfai_lines_no_invoice(p_company) z JOIN public.tfai_txn_line t ON t.company_id = p_company AND t.id = z.line_id JOIN public.tfai_account a ON a.company_id = p_company AND a.id = t.account_id WHERE t.posted_on BETWEEN per.start_date AND per.end_date));
  END IF;
  IF v_view = 'CHOOSE' THEN
    IF v_key !~ '^(SRC|DOC|LINE):[0-9a-f-]{36}$' OR public.tfai_uuid(split_part(v_key, ':', 2)) IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "key"}'); END IF;
    IF v_key LIKE 'LINE:%' THEN v_side := 'EXPENSE'; ELSIF v_side IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "side", "allowed": ["EXPENSE", "INCOME"]}'); END IF;
    s := public.tfai_press_side(p_company, v_side, per);
    IF v_key LIKE 'LINE:%' THEN  -- the papers that can belong to this line, the nearest amount first
      SELECT x INTO l FROM jsonb_array_elements(s -> 'lines') x WHERE x ->> 'id' = split_part(v_key, ':', 2);
      IF l IS NULL THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "key"}'; END IF;
      v_one := jsonb_build_object('line', public.tfai_press_line(l));
      SELECT coalesce(jsonb_agg(q.x ORDER BY q.off, q.x ->> 'issue', q.x ->> 'key'), '[]'::jsonb) INTO v_rows FROM (
        SELECT c.x, abs((c.d ->> 'total')::numeric - CASE WHEN l ->> 'fcur' = c.d ->> 'cur' THEN (l ->> 'famt')::numeric ELSE (l ->> 'amt')::numeric END) AS off FROM (
          SELECT x, (SELECT y FROM jsonb_array_elements(s -> 'docs') y WHERE y -> 'id' = x -> 'doc_id') AS d FROM jsonb_array_elements(s -> 'rows') x WHERE x ->> 'key' LIKE 'SRC:%' AND x ? 'doc_id'
          UNION ALL SELECT public.tfai_press_doc(y, v_side), y
            FROM jsonb_array_elements(s -> 'docs') y WHERE y ->> 'review' = 'ACCEPTED' AND y ->> 'record_id' IS NOT NULL AND NOT (y ->> 'dup')::boolean AND NOT (y ->> 'owner_paid')::boolean AND NOT coalesce((y ->> 'cash')::boolean, false) AND NOT s -> 'held' ? (y ->> 'id')) c
         WHERE c.d IS NOT NULL AND (c.d ->> 'cur' = l ->> 'cur' OR c.d ->> 'cur' = l ->> 'fcur' OR l ->> 'fcur' IS NULL) AND (c.d ->> 'total')::bigint > 0 AND (c.d ->> 'issue')::date BETWEEN (l ->> 'date')::date - 180 AND (l ->> 'date')::date + 60 ORDER BY 2, x ->> 'issue', x ->> 'key' LIMIT 50) q;
    ELSE  -- the lines that nothing else uses, the nearest amount first
      SELECT x INTO d FROM jsonb_array_elements(s -> 'docs') x WHERE x ->> 'id' = CASE WHEN v_key LIKE 'DOC:%' THEN split_part(v_key, ':', 2) ELSE (SELECT y ->> 'doc_id' FROM jsonb_array_elements(s -> 'rows') y WHERE y ->> 'key' = v_key) END;
      IF d IS NULL THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "key"}'; END IF;
      v_one := jsonb_build_object('row', coalesce((SELECT y FROM jsonb_array_elements(s -> 'rows') y WHERE y ->> 'key' = v_key), public.tfai_press_doc(d, v_side)));
      SELECT coalesce(jsonb_agg(public.tfai_press_line(q.x) ORDER BY q.off, q.far, q.x ->> 'id'), '[]'::jsonb) INTO v_rows FROM (
        SELECT x, abs((d ->> 'total')::numeric - CASE WHEN x ->> 'fcur' = d ->> 'cur' THEN (x ->> 'famt')::numeric ELSE (x ->> 'amt')::numeric END) AS off, abs((x ->> 'date')::date - (d ->> 'issue')::date) AS far FROM jsonb_array_elements(s -> 'lines') x
         WHERE (x ->> 'cur' = d ->> 'cur' OR x ->> 'fcur' = d ->> 'cur' OR x ->> 'fcur' IS NULL) AND sign((x ->> 'amt')::numeric) = sign((d ->> 'total')::numeric) AND (x ->> 'date')::date BETWEEN (d ->> 'issue')::date - 60 AND coalesce(d ->> 'due', d ->> 'issue')::date + 270
           AND NOT EXISTS (SELECT 1 FROM jsonb_each(s -> 'held') h WHERE h.value -> 'lines' ? (x ->> 'id')) ORDER BY 2, 3, x ->> 'id' LIMIT 50) q;
    END IF;
    RETURN jsonb_build_object('view', v_view, 'fiscal_year', public.tfai_fiscal_year_no(per), 'period_end', per.end_date, 'locked', public.tfai_year_locked(p_company, per.end_date) IS NOT NULL, 'can_confirm', public.tfai_line_confirm_right(p_company, p_user), 'key', v_key, 'side', v_side, 'accounts', s -> 'accounts', 'rows', v_rows) || v_one;
  END IF;
  FOREACH v_group IN ARRAY CASE WHEN v_side IS NULL THEN '{EXPENSE,INCOME}'::text[] ELSE ARRAY[v_side] END LOOP
    s := public.tfai_press_side(p_company, v_group, per);
    v_rows := v_rows || (s -> 'rows');
    v_roles := v_roles || jsonb_build_object(v_group, s -> 'accounts');
  END LOOP;
  v_group := nullif(p ->> 'group', '');
  RETURN jsonb_build_object('view', v_view, 'fiscal_year', public.tfai_fiscal_year_no(per), 'year_name', per.label, 'period_end', per.end_date, 'books', CASE WHEN EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) y WHERE y.period_id = per.id) THEN 'OWN' ELSE 'WAVE' END,
    'locked', public.tfai_year_locked(p_company, per.end_date) IS NOT NULL, 'can_confirm', public.tfai_line_confirm_right(p_company, p_user),
    'counts', (SELECT jsonb_build_object('files', count(*) FILTER (WHERE g <> 'LINE' AND NOT b), 'payment', count(*) FILTER (WHERE g = 'MATCHED' AND NOT b), 'open', count(*) FILTER (WHERE g = 'OPEN'), 'question', count(*) FILTER (WHERE g = 'QUESTION' AND NOT b),
                                         'read', count(*) FILTER (WHERE g = 'READ'), 'booked', count(*) FILTER (WHERE b), 'lines', count(*) FILTER (WHERE g = 'LINE')) FROM (SELECT x ->> 'group' AS g, coalesce((x ->> 'booked')::boolean, false) AS b FROM jsonb_array_elements(v_rows) x) q),
    'no_invoice', v_none)
    || CASE WHEN public.tfai_held(p_company, p_user) THEN '{"held": true, "groups": []}'::jsonb ELSE jsonb_build_object('accounts', v_roles, 'persons', public.tfai_press_persons(p_company),
      'groups', (SELECT jsonb_agg(jsonb_build_object('code', g.c, 'count', g.k, 'rows', g.r, 'more', g.k > CASE WHEN v_group IS NULL THEN 0 ELSE v_from END + 50) ORDER BY g.n) FROM (
         SELECT c.c, c.n, (SELECT count(*) FROM jsonb_array_elements(v_rows) x WHERE x ->> 'group' = c.c) AS k,
                (SELECT coalesce(jsonb_agg(y.x ORDER BY y.n), '[]'::jsonb) FROM (SELECT x, n FROM jsonb_array_elements(v_rows) WITH ORDINALITY z (x, n) WHERE x ->> 'group' = c.c ORDER BY n LIMIT 50 OFFSET CASE WHEN v_group IS NULL THEN 0 ELSE v_from END) y) AS r
           FROM unnest('{MATCHED,OPEN,QUESTION,READ,LINE}'::text[]) WITH ORDINALITY c (c, n) WHERE v_group IS NULL OR c.c = v_group) g)) END;
END $fn$;

-- ---- the press: the new invoices of the Inbox are taken in
-- a file that the agent finds while the request of the press is open: the same rule as "accept all" on the page Inbox, nothing speaks against it. The answer is its name, or nothing.
CREATE FUNCTION public.tfai_inbox_take(r public.tfai_intake_request, p_file text) RETURNS text LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  f public.tfai_inbox_file;
  per public.tfai_fiscal_period;
BEGIN
  SELECT * INTO f FROM public.tfai_inbox_file x WHERE x.company_id = r.company_id AND x.file_id = p_file AND x.state = 'WAITING' AND x.gone_at IS NULL FOR UPDATE;
  IF f.file_id IS NULL OR NOT coalesce(public.tfai_folder_hint(f.folder) ->> 'kind' IN ('INVOICE_EXPENSE', 'INVOICE_INCOME') AND (public.tfai_folder_hint(f.folder) ->> 'year')::int = ANY (r.take_years), false) THEN RETURN NULL; END IF;
  per := public.tfai_folder_period(r.company_id, f.folder);
  IF per.id IS NULL OR public.tfai_year_locked(r.company_id, per.end_date) IS NOT NULL OR (r.take_reason IS NULL AND public.tfai_year_filed(r.company_id, per)) OR NOT public.tfai_line_confirm_right(r.company_id, r.take_by_id)
     OR public.tfai_inbox_receipt(r.company_id, f.file_id, NULL) OR public.tfai_inbox_findings(f) <> '[]'::jsonb THEN RETURN NULL; END IF;
  UPDATE public.tfai_inbox_file SET state = 'ACCEPTED', reason = NULL, changed = false, recheck_at = NULL, recheck_note = NULL, decided_at = public.tfai_clock(), decided_by_id = r.take_by_id WHERE company_id = r.company_id AND file_id = f.file_id;
  PERFORM public.tfai_client_todo_settle(r.company_id, r.take_by_id, 'INBOX', f.file_id);
  RETURN f.name;
END $fn$;

CREATE FUNCTION public.tfai_invoice_collect_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  per public.tfai_fiscal_period;
  v_reason text;
  a jsonb := '{}'::jsonb;
  r jsonb := '{}'::jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  per := public.tfai_output_period(p_company, p);
  IF public.tfai_year_locked(p_company, per.end_date) IS NOT NULL THEN PERFORM public.tfai_refuse('E-YEAR-LOCKED', jsonb_build_object('year', public.tfai_fiscal_year_no(per), 'period_end', per.end_date)); END IF;
  v_reason := public.tfai_change_reason(p, true);
  IF EXISTS (SELECT 1 FROM public.tfai_inbox_pick(p_company, jsonb_build_object('kind', 'INVOICE', 'year', public.tfai_fiscal_year_no(per))) f WHERE f.state = 'WAITING' AND f.gone_at IS NULL) THEN
    BEGIN
      a := public.tfai_inbox_decide_do(p_company, p_user, jsonb_strip_nulls(jsonb_build_object('decision', 'ACCEPT', 'all', true, 'kind', 'INVOICE', 'year', public.tfai_fiscal_year_no(per), 'reason', p -> 'reason', 'reason_code', p -> 'reason_code')));
    EXCEPTION WHEN SQLSTATE 'TFA01' THEN
      IF SQLERRM <> 'E-NOT-FOUND' THEN RAISE; END IF;  -- only files with an older state in Processed: they stay for a person
    END;
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_agent_binding b WHERE b.company_id = p_company AND b.status = 'ACTIVE') THEN
    r := public.tfai_intake_request_do(p_company, p_user, '{"scope": "INBOX"}');
    UPDATE public.tfai_intake_request q SET take_years = (SELECT array_agg(DISTINCT y ORDER BY y) FROM unnest(coalesce(q.take_years, '{}') || public.tfai_fiscal_year_no(per)) y), take_by_id = p_user, take_reason = coalesce(v_reason, q.take_reason)
     WHERE q.company_id = p_company AND q.id = (r ->> 'request_id')::uuid;
  END IF;
  RETURN jsonb_strip_nulls(jsonb_build_object('fiscal_year', public.tfai_fiscal_year_no(per), 'accepted', coalesce((a ->> 'files')::int, 0), 'waiting', a -> 'waiting', 'filed', a -> 'filed', 'requested', r <> '{}'::jsonb, 'request_id', r -> 'request_id', 'state', r -> 'state', 'coalesced', r -> 'coalesced'));
END $fn$;
CREATE FUNCTION public.tfai_tool_invoice_collect(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$ BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_invoice_collect_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

-- ---- the confirmation
-- what a person said about an invoice, written once: the same answer again changes nothing
CREATE FUNCTION public.tfai_press_answer(p_company uuid, p_user bigint, p_side text, p_doc uuid, p_question text, p_target text, p_answer text, p_value jsonb, p_reason text) RETURNS void LANGUAGE sql SET search_path = pg_catalog, pg_temp AS $fn$
  INSERT INTO public.tfai_invoice_answer (company_id, side, subject, question, target, answer, value, reason, answered_by_id, answered_at)
  SELECT p_company, p_side, 'DOC:' || p_doc, p_question, p_target, p_answer, p_value, p_reason, p_user, public.tfai_clock()
   WHERE NOT EXISTS (SELECT 1 FROM public.tfai_invoice_answers(p_company, p_side) a WHERE a.subject = 'DOC:' || p_doc AND a.question = p_question AND a.target = p_target AND a.answer = p_answer AND a.value = p_value)
$fn$;

CREATE FUNCTION public.tfai_invoice_press_confirm_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  c_said constant text := 'Confirmed in Match invoices';
  per public.tfai_fiscal_period;
  st jsonb := '{}'::jsonb;   -- the list of each side as it stands now
  s jsonb;
  w jsonb := '[]'::jsonb;    -- the rows of the call with what was found out about them
  z record;
  k record;
  x record;
  r jsonb;
  q jsonb;
  d jsonb;
  o jsonb;
  l jsonb;
  v_kind text;
  v_id uuid;
  v_side text;
  v_code text;
  v_info jsonb;
  v_lines uuid[];
  v_bad boolean;
  v_pay text;
  v_person jsonb;
  v_account text;
  v_total bigint;
  v_rest bigint;
  v_paid numeric;
  v_doc uuid;
  v_at text;
  v_new uuid[];
  v_class text;
  v_detail text;
  t_numbers jsonb;
  t_docs jsonb;
  t_lines uuid[];
  v_numbers jsonb := '[]'::jsonb;
  v_docs jsonb := '[]'::jsonb;
  v_did uuid[] := '{}';
  v_left jsonb := '[]'::jsonb;
  v_kept jsonb := '[]'::jsonb;
  v_entries int := 0;
  v_entries_left jsonb := '[]'::jsonb;
  v_years uuid[] := '{}';
  v_counts jsonb;
  v_press uuid;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  -- an AI not even as a proposal: the press is the look of a person at every row
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  IF jsonb_typeof(p -> 'rows') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'rows') NOT BETWEEN 1 AND 50 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "rows", "min": 1, "max": 50}'); END IF;
  FOR z IN SELECT y.v, y.n FROM jsonb_array_elements(p -> 'rows') WITH ORDINALITY y (v, n) ORDER BY y.n LOOP
    IF jsonb_typeof(z.v) <> 'object' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'rows', 'row', z.n)); END IF;
    IF NOT (SELECT array_agg(j) FROM jsonb_object_keys(z.v) j) <@ '{key,record_id,account,payment,lines,person,reason,note,seen,undo}'::text[] OR coalesce(z.v ->> 'key', '') !~ '^(SRC|DOC|LINE):[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
       OR coalesce(jsonb_typeof(z.v -> 'lines'), 'array') <> 'array' OR coalesce(jsonb_typeof(z.v -> 'seen'), 'array') <> 'array' OR coalesce(jsonb_typeof(z.v -> 'undo'), 'boolean') <> 'boolean' THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'rows', 'row', z.n));
    END IF;
    IF jsonb_array_length(coalesce(z.v -> 'lines', '[]')) > 25 OR EXISTS (SELECT 1 FROM jsonb_array_elements(coalesce(z.v -> 'lines', '[]')) t WHERE coalesce(t #>> '{}', '') !~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}\.[0-9]{1,9}\.[0-9]{1,9}$')
       OR (SELECT count(DISTINCT split_part(t, '.', 1)) FROM jsonb_array_elements_text(coalesce(z.v -> 'lines', '[]')) t) <> jsonb_array_length(coalesce(z.v -> 'lines', '[]')) THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'lines', 'row', z.n));
    END IF;
    IF z.v ->> 'key' NOT LIKE 'LINE:%' AND coalesce(z.v ->> 'payment', '') NOT IN ('BANK', 'OPEN', 'CASH', 'PERSON') THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'payment', 'row', z.n, 'allowed', '["BANK", "OPEN", "CASH", "PERSON"]'::jsonb)); END IF;
    PERFORM public.tfai_note_text(z.v, 'reason', 400, true), public.tfai_note_text(z.v, 'note', 400, true), public.tfai_note_text(z.v, 'account', 200, true), public.tfai_note_text(z.v, 'person', 80, true);
  END LOOP;
  IF (SELECT count(DISTINCT y ->> 'key') FROM jsonb_array_elements(p -> 'rows') y) <> jsonb_array_length(p -> 'rows') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "rows", "rule": "TWICE"}'); END IF;
  per := public.tfai_output_period(p_company, p);
  PERFORM pg_advisory_xact_lock(hashtext('tfai_line_class:' || p_company));  -- nobody classifies, corrects or confirms a line of the company meanwhile, and nobody decides on an invoice
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));

  -- 1. each row against the list as it stands now
  FOR z IN SELECT y.v, y.n::int AS n FROM jsonb_array_elements(p -> 'rows') WITH ORDINALITY y (v, n) ORDER BY y.n LOOP
    r := z.v;
    v_kind := split_part(r ->> 'key', ':', 1);
    v_id := split_part(r ->> 'key', ':', 2)::uuid;
    v_code := NULL; v_info := '{}'; q := NULL; d := NULL; v_lines := '{}'; v_person := NULL; v_total := NULL; v_rest := NULL; v_paid := NULL;
    v_pay := CASE WHEN v_kind <> 'LINE' THEN r ->> 'payment' END;
    v_account := public.tfai_note_text(r, 'account', 200, true);
    v_side := CASE v_kind WHEN 'LINE' THEN 'EXPENSE'
      WHEN 'SRC' THEN (SELECT CASE e.kind WHEN 'INVOICE' THEN 'INCOME' ELSE 'EXPENSE' END FROM public.tfai_invoice_reading(p_company, v_id) e WHERE e.id IS NOT NULL)
      ELSE (SELECT 'EXPENSE' FROM public.tfai_supplier_document e WHERE e.company_id = p_company AND e.id = v_id UNION ALL SELECT 'INCOME' FROM public.tfai_customer_invoice e WHERE e.company_id = p_company AND e.id = v_id) END;
    IF v_side IS NULL THEN
      v_code := 'E-NOT-FOUND';
    ELSE
      IF NOT st ? v_side THEN st := st || jsonb_build_object(v_side, public.tfai_press_side(p_company, v_side, per)); END IF;
      s := st -> v_side;
      SELECT y INTO q FROM jsonb_array_elements(s -> 'rows') y WHERE y ->> 'key' = r ->> 'key';
      IF v_pay = 'BANK' OR v_kind = 'LINE' THEN
        SELECT coalesce(array_agg(split_part(t.v, '.', 1)::uuid ORDER BY t.n), '{}'), coalesce(bool_or(e.y IS NULL OR e.y ->> 'token' <> t.v), false) INTO v_lines, v_bad
          FROM jsonb_array_elements_text(coalesce(r -> 'lines', '[]')) WITH ORDINALITY t (v, n) LEFT JOIN jsonb_array_elements(s -> 'lines') e (y) ON e.y ->> 'id' = split_part(t.v, '.', 1);
        IF v_bad THEN v_code := 'E-LINE-CHANGED'; END IF;
      END IF;
      IF v_kind = 'LINE' THEN
        v_lines := ARRAY[v_id];
        v_bad := EXISTS (SELECT 1 FROM public.tfai_lines_no_invoice(p_company) y WHERE y.line_id = v_id);
        IF (r -> 'undo') = 'true'::jsonb THEN
          IF NOT v_bad THEN v_code := 'E-STATE-TRANSITION'; ELSIF public.tfai_note_text(r, 'reason', 400, true) IS NULL OR length(public.tfai_note_text(r, 'reason', 400, true)) < 3 THEN v_code := 'E-INPUT-REASON'; v_info := '{"field": "reason"}'; ELSE v_code := NULL; END IF;
        ELSIF v_bad THEN v_code := 'E-STATE-TRANSITION';
        ELSIF q IS NULL OR jsonb_array_length(coalesce(r -> 'lines', '[]')) <> 1 OR split_part(r #>> '{lines,0}', '.', 1) <> v_id::text THEN v_code := 'E-PRESS-CHANGED';
        ELSIF v_code IS NULL AND v_account IS NULL AND s -> 'roles' <> '{}' THEN v_code := 'E-PRESS-ACCOUNT'; v_info := '{"field": "account"}';
        ELSIF v_code IS NULL AND s -> 'roles' <> '{}' AND NOT s -> 'roles' ? v_account THEN v_code := 'E-ACCOUNT-UNMAPPED'; v_info := '{"field": "account"}'; END IF;
      ELSE
        SELECT y INTO d FROM jsonb_array_elements(s -> 'docs') y WHERE y ->> 'id' = CASE v_kind WHEN 'DOC' THEN v_id::text ELSE q ->> 'doc_id' END;
        IF v_kind = 'SRC' AND public.tfai_invoice_state(p_company, v_id) <> 'WAITING' THEN  -- somebody was quicker: no second number, no second entry
          v_code := 'E-STATE-TRANSITION';
          v_info := jsonb_strip_nulls(jsonb_build_object('number', (SELECT y.number FROM public.tfai_invoice_number y WHERE y.company_id = p_company AND y.source_id = v_id AND y.state = 'GIVEN')));
        ELSIF v_kind = 'SRC' AND (q IS NULL OR q ->> 'group' = 'READ' OR q ->> 'record_id' IS DISTINCT FROM r ->> 'record_id') THEN v_code := 'E-PRESS-CHANGED';
        ELSIF v_kind = 'DOC' AND (d IS NULL OR d ->> 'review' <> 'ACCEPTED' OR d ->> 'record_id' IS NULL OR (d ->> 'dup')::boolean) THEN v_code := 'E-PRESS-CHANGED';
        ELSIF NOT coalesce(r -> 'seen', '[]') @> coalesce(q -> 'asks', '[]') THEN v_code := 'E-PRESS-CHANGED';  -- a question that the page did not show yet
        ELSIF v_kind = 'SRC' AND v_account IS NULL AND s -> 'roles' <> '{}' THEN v_code := 'E-PRESS-ACCOUNT'; v_info := '{"field": "account"}';
        ELSIF v_code IS NULL AND d IS NOT NULL THEN
          v_total := (d ->> 'total')::bigint;
          v_rest := v_total - CASE WHEN v_kind = 'DOC' THEN coalesce((s #>> ARRAY['held', d ->> 'id', 'settled'])::numeric::bigint, 0) ELSE 0 END;
          IF v_pay = 'BANK' THEN
            v_paid := (SELECT sum(CASE WHEN y ->> 'cur' = d ->> 'cur' THEN (y ->> 'amt')::numeric WHEN y ->> 'fcur' = d ->> 'cur' THEN (y ->> 'famt')::numeric WHEN y ->> 'fcur' IS NULL THEN v_rest END) FROM jsonb_array_elements(s -> 'lines') y WHERE (y ->> 'id')::uuid = ANY (v_lines));
            IF v_lines = '{}' THEN v_code := 'E-PRESS-LINE'; v_info := '{"field": "payment"}';
            ELSIF EXISTS (SELECT 1 FROM jsonb_each(s -> 'held') h WHERE h.value -> 'lines' ?| v_lines::text[] AND NOT (h.key = d ->> 'id' AND v_kind = 'SRC')) THEN v_code := 'E-PRESS-LINE-USED'; END IF;
          ELSIF v_pay = 'PERSON' THEN
            IF v_side <> 'EXPENSE' OR v_total <= 0 THEN v_code := 'E-INPUT'; v_info := '{"field": "payment", "allowed": ["BANK", "OPEN", "CASH"]}';
            ELSE
              SELECT y INTO v_person FROM jsonb_array_elements(s -> 'persons') y WHERE y ->> 'key' = coalesce(r ->> 'person', CASE WHEN jsonb_array_length(s -> 'persons') = 1 THEN s #>> '{persons,0,key}' END);
              IF v_person IS NULL THEN v_code := 'E-PRESS-PERSON'; v_info := '{"field": "person"}'; END IF;
            END IF;
          END IF;
        END IF;
      END IF;
    END IF;
    w := w || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('n', z.n, 'unit', z.n, 'key', r -> 'key', 'kind', v_kind, 'id', v_id, 'side', v_side, 'payment', v_pay, 'account', v_account, 'person', v_person, 'reason', public.tfai_note_text(r, 'reason', 400, true), 'note', public.tfai_note_text(r, 'note', 400, true),
      'undo', CASE WHEN (r -> 'undo') = 'true'::jsonb THEN true END, 'lines', to_jsonb(v_lines), 'doc', d, 'total', v_total, 'rest', v_rest, 'paid', v_paid, 'code', v_code, 'info', v_info, 'how', q -> 'how', 'sure', q #>> ARRAY['asks', '0'] IS NULL,
      'name', coalesce(q -> 'name', d -> 'party', q -> 'party', (SELECT to_jsonb(y.original_filename) FROM public.tfai_source_record y WHERE y.company_id = p_company AND y.id = v_id)),
      'offered', (SELECT coalesce(jsonb_agg(DISTINCT y -> 'id'), '[]'::jsonb) FROM jsonb_array_elements(coalesce(q -> 'lines', '[]') || coalesce(q -> 'candidates', '[]')) y))));
  END LOOP;

  -- 2. the amounts: one line for several invoices is confirmed with all of them, any other difference needs a reason
  FOR z IN SELECT y.v, y.n::int AS n FROM jsonb_array_elements(w) WITH ORDINALITY y (v, n) WHERE NOT y.v ? 'code' AND NOT y.v ? 'undo' AND (y.v ->> 'payment' = 'BANK' OR y.v ->> 'kind' = 'LINE') ORDER BY y.n LOOP
    r := z.v;
    SELECT count(*) AS n, min((y ->> 'n')::int) AS first, bool_and(y -> 'lines' = r -> 'lines' AND jsonb_array_length(y -> 'lines') = 1 AND NOT y ? 'code' AND y ->> 'kind' <> 'LINE' AND y ->> 'side' = r ->> 'side' AND y #> '{doc,cur}' = r #> '{doc,cur}') AS fits, sum((y ->> 'total')::numeric) AS total
      INTO k FROM jsonb_array_elements(w) y WHERE NOT y ? 'undo' AND y -> 'lines' ?| ARRAY(SELECT jsonb_array_elements_text(r -> 'lines'));
    v_code := NULL;
    v_info := '{}';
    IF k.n > 1 THEN
      IF NOT coalesce(k.fits, false) OR k.total IS DISTINCT FROM (r ->> 'paid')::numeric THEN v_code := 'E-PRESS-TOGETHER'; END IF;
    ELSIF r ->> 'kind' <> 'LINE' AND (r ->> 'paid')::numeric IS DISTINCT FROM (r ->> 'rest')::numeric THEN
      IF r ->> 'how' = 'TOGETHER' AND r -> 'lines' = r -> 'offered' THEN v_code := 'E-PRESS-TOGETHER';
      ELSIF r ->> 'how' IN ('PART', 'ACCEPTED') AND r -> 'lines' <@ (r -> 'offered') AND r -> 'offered' <@ (r -> 'lines') THEN v_code := NULL;  -- a part that the program found itself
      ELSIF (r ->> 'paid')::numeric IS NULL OR sign((r ->> 'paid')::numeric) <> sign((r ->> 'total')::numeric) THEN v_code := 'E-PRESS-LINE'; v_info := '{"field": "payment"}';
      ELSIF length(coalesce(r ->> 'reason', '')) < 3 THEN
        v_code := 'E-PRESS-AMOUNT';
        v_info := jsonb_build_object('field', 'reason', 'paid', public.tfai_minor_decimal((r ->> 'paid')::numeric::bigint, r #>> '{doc,cur}'), 'open', public.tfai_minor_decimal((r ->> 'rest')::bigint, r #>> '{doc,cur}'), 'currency', r #> '{doc,cur}');
      END IF;
    END IF;
    w := jsonb_set(w, ARRAY[(z.n - 1)::text], r || jsonb_build_object('unit', k.first) || CASE WHEN v_code IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('code', v_code, 'info', v_info) END);
  END LOOP;

  -- 3. what belongs together is written together or not at all
  FOR k IN SELECT (y ->> 'unit')::int AS unit, jsonb_agg(y ORDER BY (y ->> 'n')::int) AS rows, bool_or(y ? 'code') AS bad FROM jsonb_array_elements(w) y GROUP BY 1 ORDER BY 1 LOOP
    IF k.bad THEN
      v_left := v_left || (SELECT jsonb_agg((y -> 'info') || jsonb_strip_nulls(jsonb_build_object('key', y -> 'key', 'name', y -> 'name', 'code', coalesce(y ->> 'code', 'E-PRESS-TOGETHER')))) FROM jsonb_array_elements(k.rows) y);
      CONTINUE;
    END IF;
    BEGIN
      t_numbers := '[]'; t_docs := '[]'; t_lines := '{}'; v_class := NULL;
      FOR z IN SELECT y.v FROM jsonb_array_elements(k.rows) WITH ORDINALITY y (v, n) ORDER BY y.n LOOP
        r := z.v;
        v_at := r ->> 'key';
        v_side := r ->> 'side';
        v_id := (r ->> 'id')::uuid;
        s := st -> v_side;
        d := r -> 'doc';
        v_lines := ARRAY(SELECT jsonb_array_elements_text(r -> 'lines')::uuid);
        IF r ->> 'kind' = 'LINE' THEN
          IF NOT public.tfai_booking_mark(p_company, p_user, v_id, NOT r ? 'undo', r ->> 'account', CASE WHEN r ? 'undo' THEN r ->> 'reason' END) THEN  -- an entry that holds the line carries the mark itself
            INSERT INTO public.tfai_line_no_invoice (company_id, line_id, version_no, state, account, note, set_by_id, set_at)
            SELECT p_company, v_id, coalesce(max(y.version_no), 0) + 1, CASE WHEN r ? 'undo' THEN 'ENDED' ELSE 'MARKED' END, r ->> 'account', CASE WHEN r ? 'undo' THEN r ->> 'reason' ELSE r ->> 'note' END, p_user, public.tfai_clock()
              FROM public.tfai_line_no_invoice y WHERE y.company_id = p_company AND y.line_id = v_id;
          END IF;
          t_lines := t_lines || v_id;
          v_class := CASE WHEN r ? 'undo' THEN NULL WHEN s #>> ARRAY['roles', r ->> 'account'] = 'ASSET' THEN 'CAPITAL_EXPENDITURE' WHEN s #>> ARRAY['roles', r ->> 'account'] IS NULL THEN 'KEEP' ELSE 'OPERATING_EXPENSE' END;
          CONTINUE;
        END IF;
        v_doc := (d ->> 'id')::uuid;
        IF r ->> 'kind' = 'SRC' THEN
          o := public.tfai_invoice_decide_do(p_company, p_user, jsonb_strip_nulls(jsonb_build_object('mark', 'ACCEPTED', 'source_id', v_id, 'in_list', true, 'account', r -> 'account', 'reason', r -> 'reason')));
          SELECT y.id INTO v_doc FROM public.tfai_invoice_reading(p_company, v_id) e CROSS JOIN LATERAL public.tfai_invoice_taken(p_company, e.id) y;
          t_numbers := t_numbers || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('key', r -> 'key', 'number', o -> 'number', 'name', (SELECT y.name FROM public.tfai_copy_name y WHERE y.company_id = p_company AND y.source_id = v_id))));
        END IF;
        -- the payment. A bill of a closed year keeps what was said about it; a line that belongs to it without a doubt is found by itself
        IF NOT (r ->> 'kind' = 'DOC' AND r ->> 'payment' = 'BANK' AND (r ->> 'sure')::boolean AND r -> 'lines' <@ (r -> 'offered') AND public.tfai_year_locked(p_company, (d ->> 'issue')::date) IS NOT NULL) THEN
          PERFORM public.tfai_press_answer(p_company, p_user, v_side, v_doc, 'BANK_LINE', y::text, 'ACCEPT', '{}', coalesce(r ->> 'reason', c_said)) FROM unnest(v_lines) y;
          PERFORM public.tfai_press_answer(p_company, p_user, v_side, v_doc, 'BANK_LINE', y, 'REJECT', '{}', coalesce(CASE WHEN length(r ->> 'reason') >= 3 THEN r ->> 'reason' END, c_said)) FROM jsonb_array_elements_text(r -> 'offered') y WHERE NOT y::uuid = ANY (v_lines);
          IF r ->> 'payment' IN ('CASH', 'PERSON') THEN
            PERFORM public.tfai_press_answer(p_company, p_user, v_side, v_doc, 'PAYMENT', '', r ->> 'payment', CASE WHEN r ->> 'payment' = 'PERSON' THEN jsonb_build_object('person', r #> '{person,key}', 'name', r #> '{person,name}') ELSE '{}'::jsonb END, c_said);
          ELSIF EXISTS (SELECT 1 FROM public.tfai_invoice_answers(p_company, v_side) y WHERE y.subject = 'DOC:' || v_doc AND y.question = 'PAYMENT' AND y.answer <> 'OPEN') THEN
            PERFORM public.tfai_press_answer(p_company, p_user, v_side, v_doc, 'PAYMENT', '', 'OPEN', '{}', c_said);
          END IF;
          IF v_side = 'EXPENSE' AND r ->> 'payment' = 'PERSON' THEN
            PERFORM public.tfai_supdoc_class_write(p_company, v_doc, jsonb_build_object('class', 'OWNER_PAID_REIMBURSEMENT', 'payer', 'OWNER', 'basis', 'CONFIRMATION', 'reason', left('Paid by ' || (r #>> '{person,name}'), 400)), p_user);
          ELSIF v_side = 'EXPENSE' AND ((d ->> 'owner_paid')::boolean OR (d ->> 'owner_pays')::boolean) THEN
            PERFORM public.tfai_supdoc_class_write(p_company, v_doc, jsonb_build_object('class', CASE r ->> 'payment' WHEN 'OPEN' THEN 'UNPAID_SUPPLIER_BILL' ELSE 'PAID_CORPORATE_EXPENSE' END, 'payer', 'COMPANY', 'basis', 'CONFIRMATION', 'reason', c_said), p_user);
          END IF;
        END IF;
        t_docs := t_docs || jsonb_build_array(jsonb_build_object('key', r -> 'key', 'name', r -> 'name', 'kind', r -> 'kind', 'side', v_side, 'id', v_doc, 'issue', d -> 'issue'));
        t_lines := t_lines || v_lines;
        v_class := CASE WHEN (r ->> 'total')::bigint < 0 THEN v_class WHEN v_side = 'INCOME' THEN 'REVENUE_RECEIPT' WHEN s #>> ARRAY['roles', r ->> 'account'] = 'ASSET' THEN coalesce(v_class, 'CAPITAL_EXPENDITURE')
                        WHEN s #>> ARRAY['roles', r ->> 'account'] IS NULL THEN coalesce(v_class, 'KEEP') ELSE 'OPERATING_EXPENSE' END;
        -- the paper of a purchase that was recorded without an invoice came after all
        INSERT INTO public.tfai_line_no_invoice (company_id, line_id, version_no, state, account, source_id, set_by_id, set_at)
        SELECT p_company, y.line_id, y.version_no + 1, 'ENDED', y.account, (d ->> 'source_id')::uuid, p_user, public.tfai_clock() FROM public.tfai_lines_no_invoice(p_company) y WHERE y.line_id = ANY (v_lines) AND y.version_no > 0;
      END LOOP;
      -- the lines: their kind where nobody gave it yet, then the confirmation
      FOR x IN SELECT DISTINCT ON (y.id) y.id, y.l FROM (SELECT t.id, e.l FROM unnest(t_lines) t (id) JOIN jsonb_array_elements(s -> 'lines') e (l) ON e.l ->> 'id' = t.id::text) y ORDER BY y.id LOOP
        l := x.l;
        IF v_class IS NOT NULL AND (l ->> 'amt')::bigint > 0 AND l ->> 'class_basis' <> 'CONFIRMATION' AND NOT ((l ->> 'ok')::boolean AND public.tfai_year_locked(p_company, (l ->> 'date')::date) IS NOT NULL)
           AND l ->> 'class' <> v_class AND NOT (v_class = 'KEEP' AND l ->> 'class' IN ('OPERATING_EXPENSE', 'CAPITAL_EXPENDITURE')) THEN
          PERFORM public.tfai_line_classify_do(p_company, p_user, jsonb_build_object('line_id', x.id, 'class', CASE v_class WHEN 'KEEP' THEN 'OPERATING_EXPENSE' ELSE v_class END, 'reason', c_said));
        END IF;
      END LOOP;
      v_new := ARRAY(SELECT DISTINCT y FROM unnest(t_lines) y WHERE NOT public.tfai_line_counts(p_company, y));
      IF v_new <> '{}' THEN PERFORM public.tfai_line_confirm_write(p_company, p_user, 'PERSON', v_new); END IF;
      -- the savepoint holds: only now it counts as done
      v_numbers := v_numbers || t_numbers;
      v_docs := v_docs || t_docs;
      v_did := v_did || t_lines;
      v_kept := v_kept || (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('key', y -> 'key', 'record_id', y #> '{doc,record_id}', 'party', y #> '{doc,party}', 'total', y -> 'total', 'currency', y #> '{doc,cur}', 'account', y -> 'account', 'payment', y -> 'payment', 'person', y #> '{person,key}', 'lines', y -> 'lines', 'undo', y -> 'undo', 'reason', y -> 'reason')) ORDER BY y ->> 'n') FROM jsonb_array_elements(k.rows) y);
    EXCEPTION WHEN SQLSTATE 'TFA01' THEN
      GET STACKED DIAGNOSTICS v_detail = PG_EXCEPTION_DETAIL;
      v_left := v_left || (SELECT jsonb_agg(CASE WHEN y ->> 'key' = v_at THEN CASE WHEN v_detail LIKE '{%' THEN v_detail::jsonb ELSE '{}'::jsonb END || jsonb_strip_nulls(jsonb_build_object('key', y -> 'key', 'name', y -> 'name', 'code', SQLERRM))
                                                 ELSE jsonb_strip_nulls(jsonb_build_object('key', y -> 'key', 'name', y -> 'name', 'code', 'E-PRESS-TOGETHER')) END) FROM jsonb_array_elements(k.rows) y);
    END;
  END LOOP;
  IF v_kept = '[]' THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'confirmed', 0, 'numbers', '[]'::jsonb, 'lines', 0, 'left', v_left); END IF;

  -- 4. the checks of the years that hold one of these invoices or lines, each once
  FOR k IN SELECT q0.side, f.id FROM public.tfai_fiscal_period f CROSS JOIN unnest('{EXPENSE,INCOME}'::text[]) q0 (side) WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND (public.tfai_invoice_latest(p_company, q0.side, f.id)).id IS NOT NULL
      AND (EXISTS (SELECT 1 FROM jsonb_array_elements(v_docs) y WHERE y ->> 'side' = q0.side AND (y ->> 'issue')::date BETWEEN f.start_date - 180 AND f.end_date + 90)
        OR EXISTS (SELECT 1 FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.id = ANY (v_did) AND t.posted_on BETWEEN f.start_date - 185 AND f.end_date + 270)) ORDER BY f.start_date, q0.side LOOP
    PERFORM public.tfai_invoice_store(p_company, p_user, k.side, f) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.id = k.id;
  END LOOP;

  -- 5. books in another program: what its report should hold already and does not goes to the entries to make there
  FOR k IN SELECT y ->> 'key' AS key, y -> 'name' AS name, y ->> 'side' AS side, y ->> 'id' AS id, f.id AS period_id, f.end_date FROM jsonb_array_elements(v_docs) WITH ORDINALITY e (y, n) JOIN public.tfai_fiscal_period f ON f.company_id = p_company AND f.status <> 'WITHDRAWN' AND (y ->> 'issue')::date BETWEEN f.start_date AND f.end_date
            WHERE y ->> 'kind' = 'SRC' AND NOT EXISTS (SELECT 1 FROM public.tfai_book_years(p_company) b WHERE b.period_id = f.id) AND EXISTS (SELECT 1 FROM jsonb_array_elements((public.tfai_invoice_latest(p_company, y ->> 'side', f.id)).result -> 'documents') g WHERE g ->> 'id' = y ->> 'id' AND g ->> 'ledger' = 'MISSING') ORDER BY e.n LOOP
    BEGIN
      PERFORM public.tfai_invoice_correct_do(p_company, p_user, jsonb_build_object('side', k.side, 'period_end', k.end_date, 'document_id', k.id, 'in_list', true));
      v_entries := v_entries + 1;
      v_years := v_years || k.period_id;
    EXCEPTION WHEN SQLSTATE 'TFA01' THEN  -- the invoice stays confirmed; the entry is made from its row in the list of the invoices
      GET STACKED DIAGNOSTICS v_detail = PG_EXCEPTION_DETAIL;
      v_entries_left := v_entries_left || jsonb_build_array(CASE WHEN v_detail LIKE '{%' THEN v_detail::jsonb ELSE '{}'::jsonb END || jsonb_strip_nulls(jsonb_build_object('key', k.key, 'name', k.name, 'code', SQLERRM)));
    END;
  END LOOP;
  IF v_years <> '{}' THEN
    PERFORM public.tfai_invoice_store(p_company, p_user, y.side, f) FROM public.tfai_fiscal_period f CROSS JOIN (SELECT DISTINCT e ->> 'side' AS side FROM jsonb_array_elements(v_docs) e) y WHERE f.company_id = p_company AND f.id = ANY (v_years);
  END IF;

  SELECT jsonb_build_object('invoices', count(*) FILTER (WHERE y ->> 'key' LIKE 'SRC:%'), 'payments', count(*) FILTER (WHERE y ->> 'key' LIKE 'DOC:%'), 'no_invoice', count(*) FILTER (WHERE y ->> 'key' LIKE 'LINE:%' AND NOT y ? 'undo'), 'undone', count(*) FILTER (WHERE y ? 'undo'),
                            'lines', (SELECT count(DISTINCT e) FROM unnest(v_did) e)) INTO v_counts FROM jsonb_array_elements(v_kept) y;
  INSERT INTO public.tfai_invoice_press (company_id, period_id, fiscal_year, rows, counts, confirmed_by_id, confirmed_at) VALUES (p_company, per.id, public.tfai_fiscal_year_no(per), v_kept, v_counts, p_user, public.tfai_clock()) RETURNING id INTO v_press;
  PERFORM public.tfai_audit(p_company, p_user, 'PRESS_CONFIRMED', 'invoice_press:' || v_press, v_counts || jsonb_build_object('rows', jsonb_array_length(v_kept)));
  RETURN jsonb_build_object('outcome', 'RECORDED', 'press_id', v_press, 'confirmed', jsonb_array_length(v_kept), 'counts', v_counts, 'numbers', v_numbers, 'lines', v_counts -> 'lines', 'left', v_left, 'entries', v_entries, 'entries_left', v_entries_left)
    || public.tfai_filed_of(p_company, ARRAY(SELECT (y ->> 'issue')::date FROM jsonb_array_elements(v_docs) y UNION SELECT t.posted_on FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.id = ANY (v_did)));
END $fn$;

-- ---- the name of the copy: number, sign of the currency, amount (TFAI-DEC-NEXT-007)
CREATE FUNCTION public.tfai_copy_amount(p_company uuid, p_source uuid) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT '_' || CASE t.currency WHEN 'CAD' THEN '$' WHEN 'CNY' THEN 'Y' WHEN 'USD' THEN 'U' ELSE t.currency END || public.tfai_minor_decimal(t.total, t.currency)
    FROM public.tfai_invoice_reading(p_company, p_source) r CROSS JOIN LATERAL public.tfai_invoice_taken(p_company, r.id) t LIMIT 1
$fn$;

-- the copies that still have a name of an earlier version. A copy that a rejected file names as well is never renamed (tfai_copy_name_ask) and does not stand here.
CREATE FUNCTION public.tfai_copy_rename_rows(p_company uuid) RETURNS TABLE (source_id uuid, copy_file_id text, number text, name text, new_name text) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT q.id, q.copy_file_id, q.number, q.name, q.new_name FROM (
    SELECT s.id, s.copy_file_id, n.number, coalesce(c.name, public.tfai_inbox_copy_name(p_company, s.original_filename, coalesce(public.tfai_source_folder(p_company, s.id) ->> 'path', '')), s.original_filename) AS name,
           n.number || coalesce(public.tfai_copy_amount(p_company, s.id), '') || coalesce(substring(s.original_filename FROM '\.[A-Za-z0-9]{1,8}$'), '') AS new_name
      FROM public.tfai_invoice_number n JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = n.source_id LEFT JOIN public.tfai_copy_name c ON c.company_id = p_company AND c.source_id = s.id
     WHERE n.company_id = p_company AND n.state = 'GIVEN' AND s.copy_file_id IS NOT NULL AND public.tfai_invoice_state(p_company, s.id) = 'ACCEPTED'
       AND NOT EXISTS (SELECT 1 FROM public.tfai_source_record x WHERE x.company_id = p_company AND x.copy_file_id = s.copy_file_id AND x.id <> s.id)) q
   WHERE q.name <> q.new_name
$fn$;

-- a file with several invoices (an archive, a message): each invoice taken out of it has a copy and a name of its own; the file itself keeps its name, and its numbers stand beside it
CREATE FUNCTION public.tfai_copy_kept(p_company uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT coalesce(jsonb_agg(z.v ORDER BY z.v ->> 'name', z.v ->> 'copy_file_id'), '[]'::jsonb) FROM (
    SELECT jsonb_build_object('copy_file_id', s.copy_file_id, 'name', coalesce(public.tfai_inbox_copy_name(p_company, s.original_filename, coalesce(public.tfai_source_folder(p_company, s.id) ->> 'path', '')), s.original_filename),
                              'numbers', jsonb_agg(n.number ORDER BY n.number)) AS v
      FROM public.tfai_derivation g JOIN public.tfai_invoice_number n ON n.company_id = p_company AND n.source_id = g.source_id AND n.state = 'GIVEN'
      JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = g.container_source_id AND s.copy_file_id IS NOT NULL
     WHERE g.company_id = p_company AND g.outcome = 'REGISTERED' GROUP BY s.id, s.copy_file_id, s.original_filename HAVING count(*) > 1) z
$fn$;

CREATE FUNCTION public.tfai_copy_rename_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_ids uuid[];
  r record;
  n int := 0;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  IF jsonb_typeof(p -> 'source_ids') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'source_ids') NOT BETWEEN 1 AND 200 OR EXISTS (SELECT 1 FROM jsonb_array_elements(p -> 'source_ids') x WHERE public.tfai_uuid(x #>> '{}') IS NULL) THEN
    PERFORM public.tfai_refuse('E-INPUT', '{"field": "source_ids", "min": 1, "max": 200}');
  END IF;
  v_ids := ARRAY(SELECT DISTINCT x::uuid FROM jsonb_array_elements_text(p -> 'source_ids') x);
  FOR r IN SELECT q.source_id, q.number FROM public.tfai_copy_rename_rows(p_company) q WHERE q.source_id = ANY (v_ids) ORDER BY q.number LOOP
    PERFORM public.tfai_copy_name_ask(p_company, r.source_id, r.number);
    n := n + 1;
  END LOOP;
  IF n > 0 THEN PERFORM public.tfai_audit(p_company, p_user, 'COPIES_RENAMED', 'company:' || p_company, jsonb_build_object('files', n)); END IF;
  RETURN jsonb_build_object('outcome', CASE WHEN n > 0 THEN 'RECORDED' ELSE 'UNCHANGED' END, 'files', n, 'left', (SELECT count(*) FROM public.tfai_copy_rename_rows(p_company) q));
END $fn$;

-- the sheet of the report on missing documents: what a person recorded without an invoice
CREATE FUNCTION public.tfai_report_no_invoice(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN count(*) = 0 THEN '{"sheets": [], "trace": []}'::jsonb ELSE jsonb_build_object(
    'sheets', jsonb_build_array(public.tfai_cost_sheet('Purchases without an invoice', 'Date:DATE|Text on the statement:TEXT|Bank account or card:TEXT|Currency:TEXT|Amount:MONEY|Account:TEXT|Note:TEXT',
      jsonb_agg(jsonb_build_array(t.posted_on, t.description, a.display_name, t.currency, t.amount_minor, coalesce(z.account, ''), coalesce(z.note, '')) ORDER BY t.currency, t.posted_on, t.line_no, t.id))),
    'trace', jsonb_build_array(jsonb_build_object('figure', 'Purchases without an invoice', 'sources', count(*) || ' confirmed lines of the bank and card statements', 'rule', 'A person recorded that there is no invoice; no GST/HST is claimed for them'))) END
    FROM public.tfai_lines_no_invoice(p_company) z JOIN public.tfai_txn_line t ON t.company_id = p_company AND t.id = z.line_id JOIN public.tfai_account a ON a.company_id = p_company AND a.id = t.account_id WHERE t.posted_on BETWEEN per.start_date AND per.end_date
$fn$;

CREATE FUNCTION public.tfai_tool_invoice_press(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_invoice_press_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;
CREATE FUNCTION public.tfai_tool_invoice_press_confirm(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_invoice_press_confirm_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;
CREATE FUNCTION public.tfai_tool_copy_rename(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_copy_rename_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END $fn$;

-- ---- what changes in the functions that are there: the text before, the text after
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_agent_intake_progress(uuid, jsonb)', $a$  v_final text;
$a$, $a$  v_final text;
  v_took text;
  v_taken text[] := '{}';
$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)', $a$v_folder);  -- the place a person corrected
    END IF;
$a$, $a$v_folder);  -- the place a person corrected
    END IF;
    IF v_held AND r.take_years IS NOT NULL THEN  -- a person pressed "Match invoices": a new invoice is taken in with the same look
      v_took := public.tfai_inbox_take(r, v_file);
      v_held := v_took IS NULL;
      IF v_took IS NOT NULL THEN v_taken := v_taken || left(v_took, 80); END IF;
    END IF;
$a$],
    ['public.tfai_agent_intake_progress(uuid, jsonb)', $a$  PERFORM public.tfai_intake_count(r.id);
$a$, $a$  IF cardinality(v_taken) > 0 THEN
    PERFORM public.tfai_audit(v_cid, r.take_by_id, 'INBOX_ACCEPTED', 'inbox:' || cardinality(v_taken), jsonb_strip_nulls(jsonb_build_object('files', cardinality(v_taken), 'names', array_to_string(v_taken[1:5], ', ') || CASE WHEN cardinality(v_taken) > 5 THEN ' ...' ELSE '' END, 'reason', r.take_reason)));
  END IF;
  PERFORM public.tfai_intake_count(r.id);
$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)', $a$'work_overview', 'letter_list', 'reading_choose')$a$, $a$'work_overview', 'letter_list', 'reading_choose', 'invoice_press', 'invoice_collect', 'invoice_press_confirm', 'copy_rename')$a$],
    ['public.tfai_copy_name_ask(uuid, uuid, text)', $a$THEN p_number || coalesce(substring($a$, $a$THEN p_number || coalesce(public.tfai_copy_amount(p_company, s.id), '') || coalesce(substring($a$],
    ['public.tfai_invoice_answer_do(uuid, bigint, jsonb)', $a$WHEN 'FINDING' THEN v_ans IN ('ACCEPT', 'REOPEN') ELSE false END;$a$, $a$WHEN 'FINDING' THEN v_ans IN ('ACCEPT', 'REOPEN') WHEN 'PAYMENT' THEN v_ans IN ('CASH', 'OPEN') ELSE false END;$a$],
    ['public.tfai_invoice_answer_do(uuid, bigint, jsonb)', $a$WHEN q IN ('LEDGER', 'BANK_LINE', 'COST', 'KIND', 'STATUS', 'USE') THEN$a$, $a$WHEN q IN ('LEDGER', 'BANK_LINE', 'COST', 'KIND', 'STATUS', 'USE', 'PAYMENT') THEN$a$],
    ['public.tfai_invoice_compute(uuid, text, tfai_fiscal_period, jsonb)', $a$  v_codes jsonb;
$a$, $a$  v_codes jsonb;
  v_said text[];
$a$],
    ['public.tfai_invoice_compute(uuid, text, tfai_fiscal_period, jsonb)', $a$  pm := public.tfai_invoice_match_bank($a$, $a$  pm := public.tfai_invoice_match_all($a$],
    ['public.tfai_invoice_compute(uuid, text, tfai_fiscal_period, jsonb)', $a$  lm := j -> 'match';
$a$, $a$  lm := j -> 'match';
  v_said := public.tfai_invoice_said(p_company, p_side, v_units, lm, v_lines);  -- purchases that a person recorded without an invoice
$a$],
    ['public.tfai_invoice_compute(uuid, text, tfai_fiscal_period, jsonb)', $a$AND q ->> 'question' = 'NO_INVOICE' AND q ->> 'answer' = 'YES') AS said$a$, $a$AND q ->> 'question' = 'NO_INVOICE' AND q ->> 'answer' = 'YES') OR y.x ->> 'key' = ANY (v_said) AS said$a$],
    ['public.tfai_invoice_compute(uuid, text, tfai_fiscal_period, jsonb)', $a$'members', 'entry', 'owner_pays']$a$, $a$'members', 'entry', 'owner_pays', 'cash']$a$],
    -- the numbers made here end with the currency when it is not the Canadian dollar: they stand in the same series
    ['public.tfai_invoice_compute(uuid, text, tfai_fiscal_period, jsonb)', $a$FROM jsonb_array_elements(docs) x, regexp_match(x ->> 'number', '^(.*?)([0-9]{1,9})$') m),$a$, $a$FROM jsonb_array_elements(docs) x, regexp_match(regexp_replace(x ->> 'number', '-' || (x ->> 'cur') || '$', ''), '^(.*?)([0-9]{1,9})$') m),$a$],
    ['public.tfai_invoice_compute(uuid, text, tfai_fiscal_period, jsonb)', $a$FROM jsonb_array_elements(v_out) x, regexp_match(x ->> 'number', '^(.*?)([0-9]{1,9})$') m GROUP BY 1),$a$, $a$FROM jsonb_array_elements(v_out) x, regexp_match(regexp_replace(x ->> 'number', '-' || (x ->> 'cur') || '$', ''), '^(.*?)([0-9]{1,9})$') m GROUP BY 1),$a$],
    ['public.tfai_invoice_correct_do(uuid, bigint, jsonb)', $a$  r := public.tfai_invoice_store(p_company, p_user, v_side, per);  -- the figures of now, not those of an older run$a$, $a$  r := CASE WHEN p ? 'in_list' THEN public.tfai_invoice_latest(p_company, v_side, per.id) ELSE public.tfai_invoice_store(p_company, p_user, v_side, per) END;  -- the figures of now, not those of an older run; a list makes them once$a$],
    ['public.tfai_invoice_correct_do(uuid, bigint, jsonb)', $a$  PERFORM public.tfai_invoice_store(p_company, p_user, v_side, per);
$a$, $a$  IF NOT p ? 'in_list' THEN PERFORM public.tfai_invoice_store(p_company, p_user, v_side, per); END IF;
$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)', $a$s.source_sha256, c.class, c.payer
$a$, $a$s.source_sha256, c.class, c.payer, c.basis AS class_basis
$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)', $a$i.source_sha256, '', ''
$a$, $a$i.source_sha256, '', '', ''
$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)', $a$OR coalesce(d.payer_marking = 'OWNER', false), 'paid_mark'$a$, $a$OR (coalesce(d.payer_marking = 'OWNER', false) AND NOT coalesce(d.class_basis = 'CONFIRMATION' AND d.payer = 'COMPANY', false)), 'paid_mark'$a$],
    ['public.tfai_invoice_documents(uuid, text, date, date)', $a$AND coalesce(d.payer_marking, '') <> 'COMPANY');$a$, $a$AND coalesce(d.payer_marking, '') <> 'COMPANY')
      || CASE v_ans #>> '{PAYMENT:,answer}' WHEN 'CASH' THEN '{"cash": true}'::jsonb WHEN 'PERSON' THEN jsonb_build_object('person', v_ans #> '{PAYMENT:,value}') ELSE '{}'::jsonb END;$a$],
    ['public.tfai_invoice_match_bank(text, jsonb, jsonb, jsonb)', $a$  v_sum numeric;
$a$, $a$  v_sum numeric;
  v_rest jsonb;
$a$],
    ['public.tfai_invoice_match_bank(text, jsonb, jsonb, jsonb)', $a$  -- 2. and 3. one line of the same amount$a$, $a$  -- one accepted line for several invoices whose totals make it up; a sum that does not fit stays with each of them as it was accepted
  FOR r IN SELECT l.id, array_agg(d.id ORDER BY d.id) AS docs FROM jsonb_to_recordset(p_lines) l (id uuid, cur text, amt bigint) JOIN jsonb_to_recordset(p_docs) d (id uuid, cur text, total bigint) ON m #> ARRAY[d.id::text, 'lines'] = jsonb_build_array(l.id)
            GROUP BY l.id, l.amt, l.cur HAVING count(*) > 1 AND bool_and(d.cur = l.cur) AND sum(d.total) = l.amt LOOP
    SELECT m || jsonb_object_agg(k, jsonb_build_object('how', 'TOGETHER', 'sure', true, 'lines', jsonb_build_array(r.id), 'part', true)) INTO m FROM unnest(r.docs) k;
  END LOOP;
  -- what is still open of an invoice that was paid in part: a later line can bring it
  SELECT coalesce(jsonb_object_agg(q.id, q.total - q.paid), '{}'::jsonb) INTO v_rest FROM (
    SELECT d.id, d.total, sum(l.amt) AS paid, bool_and(l.cur = d.cur) AS same FROM jsonb_to_recordset(p_docs) d (id uuid, cur text, total bigint, dup boolean, owner_paid boolean) JOIN jsonb_to_recordset(p_lines) l (id uuid, cur text, amt bigint) ON m #> ARRAY[d.id::text, 'lines'] ? l.id::text
     WHERE m #> ARRAY[d.id::text, 'part'] IS NULL AND d.total > 0 AND NOT d.dup AND NOT d.owner_paid GROUP BY d.id, d.total) q WHERE q.same AND q.paid < q.total;
  -- 2. and 3. one line of the same amount$a$],
    ['public.tfai_invoice_match_bank(text, jsonb, jsonb, jsonb)', $a$AND public.tfai_party_in(d.party, r.descr, true))  -- a credit note$a$, $a$AND public.tfai_party_in(d.party, r.descr, true)
                    AND NOT EXISTS (SELECT 1 FROM jsonb_to_recordset(p_ans) a (subject text, question text, target text, answer text) WHERE a.subject = 'DOC:' || d.id AND a.question = 'BANK_LINE' AND a.target = r.id::text AND a.answer = 'REJECT'))  -- a credit note$a$],
    ['public.tfai_invoice_match_bank(text, jsonb, jsonb, jsonb)', $a$                  WHERE NOT l.id = ANY (used) AND l.cur = r.cur AND l.amt > 0 AND l.amt < r.total$a$, $a$                  WHERE NOT l.id = ANY (used) AND NOT EXISTS (SELECT 1 FROM jsonb_to_recordset(p_ans) a (subject text, question text, target text, answer text) WHERE a.subject = 'DOC:' || r.id AND a.question = 'BANK_LINE' AND a.target = l.id::text AND a.answer = 'REJECT')
                    AND l.cur = r.cur AND l.amt > 0 AND l.amt < r.total$a$],
    ['public.tfai_invoice_match_bank(text, jsonb, jsonb, jsonb)', $a$WHERE NOT dup AND NOT owner_paid AND total > 0 AND NOT m ? id::text)$a$, $a$WHERE NOT dup AND NOT owner_paid AND total > 0 AND (NOT m ? id::text OR v_rest ? id::text))$a$],
    ['public.tfai_invoice_match_bank(text, jsonb, jsonb, jsonb)', $a$(p_side = 'INCOME' AND d.open = 1 AND public.tfai_party_in(d.party, l.descr, true)))$a$, $a$(p_side = 'INCOME' AND d.open = 1 AND public.tfai_party_in(d.party, l.descr, true)) OR (l.amt = (v_rest ->> d.id::text)::bigint AND public.tfai_party_in(d.party, l.descr)))$a$],
    ['public.tfai_log_rule(text, jsonb)', $a$      ('READING_CHOSEN', 'EVENT', true, 'A person chose between two readings of a document.'),
$a$, $a$      ('READING_CHOSEN', 'EVENT', true, 'A person chose between two readings of a document.'),
      ('PRESS_CONFIRMED', 'EVENT', true, 'Match invoices: ' || coalesce(d ->> 'invoices', '0') || ' invoices, ' || coalesce(d ->> 'payments', '0') || ' payments of earlier bills and ' || coalesce(d ->> 'no_invoice', '0') || ' purchases without an invoice were confirmed.'),
      ('COPIES_RENAMED', 'EVENT', true, 'New names for ' || coalesce(d ->> 'files', '0') || ' files in Processed.'),
$a$],
    ['public.tfai_paper_missing(uuid)', $a$  v_met := public.tfai_invoice_match_bank($a$, $a$  v_met := public.tfai_invoice_match_all($a$],
    ['public.tfai_paper_missing(uuid)', $a$     AND r.description !~* '(\m(bank|account|service|monthly|plan|overdraft|transaction|transfer|wire|nsf|annual|card)\M.{0,20}\m(charges?|fees?)\M|\minterest\M|payroll|\mwages?\M|salar|\mcpp\M|\mei\M|\mwsib\M|receiver general|\mcra\M|\mgst\M|\mhst\M|income tax|penalt)'
$a$, $a$     AND NOT public.tfai_line_no_paper(r.description) AND NOT EXISTS (SELECT 1 FROM public.tfai_lines_no_invoice(p_company) z WHERE z.line_id = r.line_id)
$a$],
    ['public.tfai_processed_list_do(uuid, bigint, jsonb)', $a$BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
$a$, $a$BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF p ->> 'view' = 'RENAME' THEN  -- the old and the new names, before anybody presses
    RETURN (SELECT jsonb_build_object('view', 'RENAME', 'count', count(*), 'can_rename', public.tfai_line_confirm_right(p_company, p_user),
      'files', coalesce(jsonb_agg(jsonb_build_object('source_id', q.source_id, 'copy_file_id', q.copy_file_id, 'number', q.number, 'name', q.name, 'new_name', q.new_name) ORDER BY q.number), '[]'::jsonb),
      'kept', public.tfai_copy_kept(p_company))
      FROM public.tfai_copy_rename_rows(p_company) q);
  END IF;
$a$],
    ['public.tfai_processed_list_do(uuid, bigint, jsonb)', $a$    'folder_id', (SELECT d.folder_id$a$, $a$    'to_rename', (SELECT count(*) FROM public.tfai_copy_rename_rows(p_company) q),
    'folder_id', (SELECT d.folder_id$a$],
    ['public.tfai_report_missing_documents(uuid, integer, tfai_fiscal_period)', $a$  v_sum jsonb;
$a$, $a$  v_sum jsonb;
  v_none jsonb := public.tfai_report_no_invoice(p_company, per);
$a$],
    ['public.tfai_report_missing_documents(uuid, integer, tfai_fiscal_period)', $a$'rows', v_all)),
$a$, $a$'rows', v_all)) || (v_none -> 'sheets'),
$a$],
    ['public.tfai_report_missing_documents(uuid, integer, tfai_fiscal_period)', $a$'rule', 'Open = expected - received - not applicable')));$a$, $a$'rule', 'Open = expected - received - not applicable')) || (v_none -> 'trace'));$a$],
    ['public.tfai_year_lock_row()', $a$WHEN 'tfai_line_class', 'tfai_line_fx' THEN$a$, $a$WHEN 'tfai_line_class', 'tfai_line_fx', 'tfai_line_no_invoice' THEN$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1];
      EXIT WHEN f = '';
      d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2]; END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

-- ---- rights and tools
REVOKE ALL ON FUNCTION public.tfai_line_no_paper(text), public.tfai_lines_no_invoice(uuid), public.tfai_press_lines(uuid, text, date, date), public.tfai_invoice_match_all(text, jsonb, jsonb, jsonb), public.tfai_invoice_said(uuid, text, jsonb, jsonb, jsonb), public.tfai_press_persons(uuid), public.tfai_press_doc(jsonb, text), public.tfai_press_line(jsonb),
  public.tfai_press_side(uuid, text, public.tfai_fiscal_period), public.tfai_invoice_press_do(uuid, bigint, jsonb), public.tfai_press_answer(uuid, bigint, text, uuid, text, text, text, jsonb, text), public.tfai_invoice_press_confirm_do(uuid, bigint, jsonb), public.tfai_copy_amount(uuid, uuid), public.tfai_copy_rename_rows(uuid), public.tfai_copy_kept(uuid),
  public.tfai_copy_rename_do(uuid, bigint, jsonb), public.tfai_report_no_invoice(uuid, public.tfai_fiscal_period), public.tfai_inbox_take(public.tfai_intake_request, text), public.tfai_invoice_collect_do(uuid, bigint, jsonb), public.tfai_tool_invoice_collect(jsonb),
  public.tfai_tool_invoice_press(jsonb), public.tfai_tool_invoice_press_confirm(jsonb), public.tfai_tool_copy_rename(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_invoice_press_do(uuid, bigint, jsonb), public.tfai_invoice_press_confirm_do(uuid, bigint, jsonb), public.tfai_copy_rename_do(uuid, bigint, jsonb), public.tfai_tool_invoice_press(jsonb), public.tfai_tool_invoice_press_confirm(jsonb), public.tfai_tool_copy_rename(jsonb), public.tfai_invoice_collect_do(uuid, bigint, jsonb), public.tfai_tool_invoice_collect(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, allowed_to, description)
VALUES ('invoice_press', 'tfai_tool_invoice_press', true, 'DENY_INVOICE_PRESS', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{fiscal_year,period_end,side,group,offset,view,key}', '{"fiscal_year": {"type": "integer"}, "offset": {"type": "integer"}}', 'READ', 'ANY',
        'Match invoices: every invoice of a fiscal year (fiscal_year or period_end) that nobody decided on, beside its line on the bank and card statements, in groups: MATCHED, OPEN (no line found), QUESTION, READ (not read or reviewed yet) and LINE (on a statement, no invoice). side EXPENSE or INCOME, else both; group with offset gives the next 50 rows of one group. view NO_INVOICE lists the purchases recorded without an invoice; view CHOOSE with key gives the lines for an invoice, or the papers for a line. It changes nothing: only a person confirms the list, in the web app.'),
       ('invoice_press_confirm', 'tfai_tool_invoice_press_confirm', true, 'DENY_INVOICE_PRESS_CONFIRM', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{fiscal_year,period_end,rows}', '{"fiscal_year": {"type": "integer"}, "rows": {"type": "array", "items": {"type": "object"}}}', 'NO', 'CPA_FIRST',
        'Confirm rows of Match invoices, by a person in the web app only: rows (1 to 50) of the list with the choices of the person; a LINE row records a purchase without an invoice, with undo true it takes that back with a reason. An invoice gets its number and its copy a name, its bank lines are confirmed; what cannot be confirmed comes back in left with its reason.'),
       ('invoice_collect', 'tfai_tool_invoice_collect', true, 'DENY_INVOICE_COLLECT', NULL, NULL, false, 'IMPORT_SOURCES', false, false, '{fiscal_year,period_end,reason,reason_code}', '{"fiscal_year": {"type": "integer"}}', 'NO', 'CPA_FIRST',
        'The press Match invoices, by a person in the web app only: the new files in the invoice folders of a fiscal year are taken in, except those that something speaks against (waiting), and the Inbox is looked through for new ones. Nothing is booked.'),
       ('copy_rename', 'tfai_tool_copy_rename', true, 'DENY_COPY_RENAME', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{source_ids}', '{"source_ids": {"type": "array", "items": {"type": "string"}}}', 'NO', 'CPA_FIRST',
        'Give the copies of accepted invoices in Processed the name of today (number, sign of the currency, amount), by a person in the web app only: source_ids from processed_list view RENAME, which shows the old and the new names. The originals in the Inbox keep their names.');
UPDATE public.tfai_tool SET params = params || '{view}'::text[] WHERE name = 'processed_list';
