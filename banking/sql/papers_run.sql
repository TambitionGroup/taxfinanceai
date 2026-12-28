-- TFAI-DEC-NEXT-003, step 4: the functions on papers_base.sql.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the numbers of an account with their first and last day; the first has no first day, the present one no last day
CREATE FUNCTION public.tfai_account_numbers(p_company uuid, p_account uuid) RETURNS TABLE (last4 text, from_day date, to_day date)
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $function$
  SELECT q.l4, q.day, lead(q.day) OVER (ORDER BY q.day NULLS FIRST) - 1
    FROM (SELECT right(a.masked_identifier, 4) AS l4, NULL::date AS day FROM public.tfai_account a WHERE a.company_id = p_company AND a.id = p_account
          UNION ALL SELECT n.last4, n.first_day FROM public.tfai_account_number n WHERE n.company_id = p_company AND n.account_id = p_account AND n.gone_at IS NULL) q
$function$;

-- did the account carry this number on a day of the period? Without a period: at any time
CREATE FUNCTION public.tfai_account_carries(p_company uuid, p_account uuid, p_last4 text, p_from date, p_to date) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $function$
  SELECT EXISTS (SELECT 1 FROM public.tfai_account_numbers(p_company, p_account) n
                  WHERE n.last4 = p_last4 AND (n.from_day IS NULL OR p_to IS NULL OR n.from_day <= p_to) AND (n.to_day IS NULL OR p_from IS NULL OR n.to_day >= p_from))
$function$;

CREATE FUNCTION public.tfai_account_numbers_json(p_company uuid, p_account uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $function$
  SELECT coalesce(jsonb_agg(jsonb_build_object('last4', n.last4, 'from', n.from_day, 'to', n.to_day,
           'number_id', (SELECT x.id FROM public.tfai_account_number x WHERE x.company_id = p_company AND x.account_id = p_account AND x.gone_at IS NULL AND x.first_day = n.from_day)) ORDER BY n.from_day NULLS FIRST), '[]'::jsonb)
    FROM public.tfai_account_numbers(p_company, p_account) n
$function$;

CREATE FUNCTION public.tfai_account_number_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $function$
DECLARE
  v_act text := coalesce(p ->> 'action', 'ADD');
  a public.tfai_account;
  n public.tfai_account_number;
  v_day date;
  v_last date;
  v_first date;
  v_note text;
  v_id uuid;
  v_again int := 0;
  r record;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  IF v_act NOT IN ('ADD', 'TAKE_BACK') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "action", "allowed": ["ADD", "TAKE_BACK"]}'); END IF;
  PERFORM pg_advisory_xact_lock(public.tfai_validity_lock_key(p_company));
  SELECT * INTO a FROM public.tfai_account x WHERE x.company_id = p_company AND x.id = public.tfai_uuid(p ->> 'account_id');
  IF a.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "account_id"}'); END IF;
  SELECT max(x.first_day) INTO v_last FROM public.tfai_account_number x WHERE x.company_id = p_company AND x.account_id = a.id AND x.gone_at IS NULL;
  IF v_act = 'TAKE_BACK' THEN  -- only the latest one, and not once a statement was entered with it
    SELECT * INTO n FROM public.tfai_account_number x WHERE x.company_id = p_company AND x.account_id = a.id AND x.id = public.tfai_uuid(p ->> 'number_id') AND x.gone_at IS NULL;
    IF n.id IS NULL OR n.first_day <> v_last THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "number_id"}'); END IF;
    IF EXISTS (SELECT 1 FROM public.tfai_statement s JOIN public.tfai_extraction_record e ON e.company_id = s.company_id AND e.id = s.record_id
                WHERE s.company_id = p_company AND s.account_id = a.id AND e.account_last4 = n.last4 AND s.period_end >= n.first_day) THEN
      PERFORM public.tfai_refuse('E-ACCOUNT-NUMBER-USED', jsonb_build_object('field', 'number_id', 'number', n.last4));
    END IF;
    UPDATE public.tfai_account_number SET gone_by_id = p_user, gone_at = public.tfai_clock(), gone_reason = public.tfai_note_text(p, 'reason', 400) WHERE company_id = p_company AND id = n.id;
  ELSE
    IF NOT public.tfai_field_valid('F-064', p -> 'last4') THEN PERFORM public.tfai_refuse('E-FIELD-RULE', '{"rule": "F-064", "field": "last4"}'); END IF;
    v_day := public.tfai_pay_date(p, 'first_day');
    v_first := coalesce(v_last + 1, '2000-01-01'::date);
    IF v_day < v_first OR v_day > public.tfai_today() THEN PERFORM public.tfai_refuse('E-INPUT-DATE', jsonb_build_object('field', 'first_day', 'min', v_first, 'max', public.tfai_today())); END IF;
    v_note := public.tfai_note_text(p, 'note', 400, true);
    IF a.status <> 'ACTIVE' THEN PERFORM public.tfai_refuse('E-STATE-TRANSITION', '{"field": "account_id"}'); END IF;
    -- a statement names its account by these four digits: the number must lead to one account only
    IF public.tfai_account_carries(p_company, a.id, p ->> 'last4', v_day, NULL)
       OR EXISTS (SELECT 1 FROM public.tfai_account x WHERE x.company_id = p_company AND x.id <> a.id AND x.status = 'ACTIVE' AND lower(x.institution) = lower(a.institution) AND public.tfai_account_carries(p_company, x.id, p ->> 'last4', v_day, NULL)) THEN
      PERFORM public.tfai_refuse('E-ACCOUNT-NUMBER-USED', jsonb_build_object('field', 'last4', 'number', p ->> 'last4'));
    END IF;
    INSERT INTO public.tfai_account_number (company_id, account_id, last4, first_day, note, set_by_id, set_at) VALUES (p_company, a.id, p ->> 'last4', v_day, v_note, p_user, public.tfai_clock()) RETURNING id INTO v_id;
  END IF;
  PERFORM public.tfai_audit(p_company, p_user, 'ACCOUNT_NUMBER', 'account:' || a.id, jsonb_build_object('action', v_act, 'name', a.display_name, 'number', coalesce(n.last4, p ->> 'last4'), 'day', coalesce(n.first_day, v_day)));
  -- the readings that waited for their account are checked again
  FOR r IN SELECT q.record_id FROM public.tfai_second_reading q JOIN public.tfai_extraction_record e ON e.company_id = q.company_id AND e.id = q.record_id AND e.state = 'ACTIVE'
            WHERE q.company_id = p_company AND q.accepted_at IS NULL AND e.account_last4 = coalesce(n.last4, p ->> 'last4') ORDER BY e.seq LOOP
    IF public.tfai_second_reading_accept(p_company, p_user, r.record_id) = '[]'::jsonb THEN v_again := v_again + 1; END IF;
  END LOOP;
  RETURN jsonb_build_object('account_id', a.id, 'name', a.display_name, 'number_id', v_id, 'numbers', public.tfai_account_numbers_json(p_company, a.id), 'accepted', v_again);
END
$function$;

-- a paper that counts: checked, not replaced by a newer version, no part or copy made from another one
CREATE FUNCTION public.tfai_papers(p_company uuid) RETURNS TABLE (id uuid, name text, copy_file_id text, kind text, year int, got timestamptz)
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $function$
  SELECT s.id, s.original_filename, s.copy_file_id, w.f ->> 'kind', (w.f ->> 'year')::int, s.uploaded_at
    FROM public.tfai_source_record s CROSS JOIN LATERAL (SELECT public.tfai_source_folder(p_company, s.id) AS f) w
   WHERE s.company_id = p_company AND s.integrity_state = 'VERIFIED'
     AND NOT EXISTS (SELECT 1 FROM public.tfai_source_record n WHERE n.company_id = p_company AND n.related_source_id = s.id AND n.identity_state = 'CHANGED' AND n.integrity_state = 'VERIFIED')
     AND NOT EXISTS (SELECT 1 FROM public.tfai_derivation d WHERE d.company_id = p_company AND d.source_id = s.id)
$function$;

-- what the registration papers and statements say about the fields of the settings. Nothing is stored; a value that a check stopped or that breaks the rule of its field is left out.
CREATE FUNCTION public.tfai_settings_fill_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $function$
DECLARE
  v_groups jsonb;
  v_accounts jsonb;
  v_papers int;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  WITH r AS MATERIALIZED (
    SELECT e.id, e.source_id, e.kind, s.original_filename AS name, s.copy_file_id, public.tfai_iso_date(public.tfai_source_document_date(p_company, e.source_id) ->> 'date') AS day,
           (SELECT jsonb_object_agg(v.key, btrim(regexp_replace(v.value, '\s+', ' ', 'g'))) FROM public.tfai_extracted_value v
             WHERE v.company_id = p_company AND v.record_id = e.id AND v.present AND v.state <> 'REJECTED' AND btrim(v.value) <> '' AND v.key NOT LIKE '%.%') AS x
      FROM public.tfai_extraction_record e JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = e.source_id AND s.integrity_state = 'VERIFIED'
     WHERE e.company_id = p_company AND e.state = 'ACTIVE' AND e.validation -> 'failed' = '[]'::jsonb
       AND e.kind IN ('COMPANY_PAPER', 'CRA_LETTER', 'ASSESSMENT_NOTICE', 'TAX_RETURN', 'CPA_FINAL_STATEMENTS', 'BANK_STATEMENT', 'CARD_STATEMENT', 'INVESTMENT_STATEMENT')),
  one (n, path, rule, id, value) AS (  -- each field by itself, in the form the settings keep
    SELECT m.n, m.path, split_part(m.path, '/', 2), r.id, m.value FROM r
     CROSS JOIN LATERAL (SELECT coalesce(r.x ->> 'fiscal_year_end', CASE WHEN r.kind IN ('TAX_RETURN', 'CPA_FINAL_STATEMENTS') THEN right(public.tfai_iso_date(r.x ->> 'period_end')::text, 5) END) AS d) y
     CROSS JOIN LATERAL (VALUES
      (1, 'profile/F-010', to_jsonb(r.x ->> 'legal_name')), (2, 'profile/F-011', to_jsonb(r.x ->> 'operating_name')), (3, 'profile/F-013', to_jsonb(r.x ->> 'business_number')),
      (4, 'profile/F-014', to_jsonb(right(upper(replace(r.x ->> 'rc_account', ' ', '')), 6))),
      (5, 'profile/F-015', to_jsonb(CASE WHEN upper(r.x ->> 'jurisdiction') IN ('CANADA', 'CA', 'FEDERAL') THEN 'FEDERAL' ELSE upper(r.x ->> 'jurisdiction') END)),
      (6, 'profile/F-016', to_jsonb(r.x ->> 'incorporation_date')), (7, 'profile/F-017', to_jsonb(r.x ->> 'street')), (8, 'profile/F-018', to_jsonb(r.x ->> 'city')),
      (9, 'profile/F-019', to_jsonb(upper(r.x ->> 'province'))), (10, 'profile/F-020', to_jsonb(regexp_replace(upper(replace(r.x ->> 'postal_code', ' ', '')), '^(...)(...)$', '\1 \2'))),
      (11, 'profile/F-021', to_jsonb(r.x ->> 'email')), (12, 'tax/F-036', CASE WHEN r.x ? 'gst_hst_account' THEN 'true'::jsonb END), (13, 'tax/F-037', to_jsonb(r.x ->> 'gst_hst_account')),
      (14, 'tax/F-038', to_jsonb(r.x ->> 'gst_effective_date')), (15, 'tax/F-039', to_jsonb(upper(r.x ->> 'gst_frequency'))), (16, 'tax/F-041', CASE WHEN r.x ? 'payroll_account' THEN 'true'::jsonb END),
      (17, 'tax/F-042', to_jsonb(r.x ->> 'payroll_account')),
      (18, 'fiscal/F-050', CASE WHEN public.tfai_iso_date('2000-' || y.d) IS NOT NULL THEN to_jsonb(left(y.d, 2)::int) END),
      (19, 'fiscal/F-051', CASE WHEN public.tfai_iso_date('2000-' || y.d) IS NOT NULL THEN to_jsonb(right(y.d, 2)::int) END)) m (n, path, value)
     WHERE m.value IS NOT NULL AND m.value <> 'null'::jsonb),
  ok AS (SELECT one.* FROM one WHERE public.tfai_field_valid(one.rule, one.value)),
  part (g, lead, paths) AS (VALUES  -- fields that belong together are filled together, from one paper
    (7, 'profile/F-017', '{profile/F-017,profile/F-018,profile/F-019,profile/F-020}'::text[]), (12, 'tax/F-037', '{tax/F-036,tax/F-037}'::text[]), (16, 'tax/F-042', '{tax/F-041,tax/F-042}'::text[]), (18, 'fiscal/F-050', '{fiscal/F-050,fiscal/F-051}'::text[])
    UNION ALL SELECT v.n, v.path, ARRAY[v.path] FROM (VALUES (1, 'profile/F-010'), (2, 'profile/F-011'), (3, 'profile/F-013'), (4, 'profile/F-014'), (5, 'profile/F-015'), (6, 'profile/F-016'), (11, 'profile/F-021'), (14, 'tax/F-038'), (15, 'tax/F-039')) v (n, path)),
  cand AS (SELECT part.g, part.paths, ok.id, jsonb_object_agg(ok.path, ok.value) AS vals FROM part JOIN ok ON ok.path = ANY (part.paths) GROUP BY part.g, part.paths, part.lead, ok.id HAVING bool_or(ok.path = part.lead)),
  same AS (SELECT cand.g, cand.paths, cand.vals, max(r.day) AS day, jsonb_agg(jsonb_build_object('source_id', r.source_id, 'name', r.name, 'kind', r.kind, 'date', r.day, 'copy_file_id', r.copy_file_id) ORDER BY r.day DESC NULLS LAST, r.name, r.id) AS papers
             FROM cand JOIN r ON r.id = cand.id GROUP BY cand.g, cand.paths, cand.vals)
  SELECT (SELECT coalesce(jsonb_agg(jsonb_build_object('paths', to_jsonb(z.paths), 'choices', z.choices) ORDER BY z.g), '[]'::jsonb)
            FROM (SELECT same.g, same.paths, jsonb_agg(jsonb_build_object('values', same.vals, 'papers', same.papers) ORDER BY same.day DESC NULLS LAST, same.vals::text) AS choices FROM same GROUP BY same.g, same.paths) z),
         (SELECT count(*) FROM r WHERE r.kind NOT IN ('BANK_STATEMENT', 'CARD_STATEMENT', 'INVESTMENT_STATEMENT')) INTO v_groups, v_papers;
  -- the accounts that statements name and that the company does not have yet
  SELECT coalesce(jsonb_agg(jsonb_build_object('last4', q.l4, 'kind', q.kind, 'currency', q.currency, 'first_day', q.first_day, 'papers', q.papers) ORDER BY q.l4, q.kind), '[]'::jsonb) INTO v_accounts FROM (
    SELECT e.account_last4 AS l4, e.kind, e.currency, min(d.a) AS first_day, jsonb_agg(jsonb_build_object('source_id', s.id, 'name', s.original_filename, 'date', d.b, 'copy_file_id', s.copy_file_id) ORDER BY d.a, s.id) AS papers
      FROM public.tfai_extraction_record e JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = e.source_id AND s.integrity_state = 'VERIFIED'
      CROSS JOIN LATERAL (SELECT max(public.tfai_iso_date(v.value)) FILTER (WHERE v.key = 'period_start') AS a, max(public.tfai_iso_date(v.value)) FILTER (WHERE v.key = 'period_end') AS b
                            FROM public.tfai_extracted_value v WHERE v.company_id = p_company AND v.record_id = e.id AND v.present AND v.key IN ('period_start', 'period_end')) d
     WHERE e.company_id = p_company AND e.state = 'ACTIVE' AND e.kind IN ('BANK_STATEMENT', 'CARD_STATEMENT', 'INVESTMENT_STATEMENT') AND e.account_last4 IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.tfai_account a WHERE a.company_id = p_company AND public.tfai_account_carries(p_company, a.id, e.account_last4, d.a, d.b))
     GROUP BY e.account_last4, e.kind, e.currency) q;
  RETURN jsonb_build_object('groups', v_groups, 'accounts', v_accounts, 'papers', v_papers,
    'unread', (SELECT count(*) FROM public.tfai_papers(p_company) x WHERE x.kind = 'CORPORATION' AND NOT EXISTS (SELECT 1 FROM public.tfai_extraction_record e WHERE e.company_id = p_company AND e.source_id = x.id AND e.state = 'ACTIVE')),
    'numbers', (SELECT coalesce(jsonb_object_agg(a.id, public.tfai_account_numbers_json(p_company, a.id)), '{}'::jsonb) FROM public.tfai_account a WHERE a.company_id = p_company));
END
$function$;

CREATE FUNCTION public.tfai_cra_notice_json(n public.tfai_cra_notice) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $function$
  SELECT jsonb_build_object('notice_id', n.id, 'source_id', n.source_id, 'name', s.original_filename, 'copy_file_id', s.copy_file_id, 'version_no', n.version_no, 'kind', n.kind, 'tax_account', n.tax_account, 'issued_on', n.issued_on,
           'effect', n.effect, 'amount', public.tfai_minor_decimal(n.amount_minor, 'CAD'), 'due_on', n.due_on, 'period_from', n.period_from, 'period_to', n.period_to, 'note', n.note, 'reason', n.reason, 'done_on', n.done_on)
    FROM public.tfai_source_record s WHERE s.company_id = n.company_id AND s.id = n.source_id
$function$;

-- the letters of the CRA that no person confirmed yet, with what the AI read; an amount or a date that a check stopped is named, never shown as read
CREATE FUNCTION public.tfai_cra_letters(p_company uuid) RETURNS TABLE (source_id uuid, name text, copy_file_id text, got timestamptz, record_id uuid, reading jsonb, failed jsonb)
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $function$
  SELECT x.id, x.name, x.copy_file_id, x.got, r.id, CASE WHEN r.id IS NULL THEN NULL ELSE jsonb_strip_nulls(jsonb_build_object(
           'kind', CASE WHEN upper(q.v ->> 'letter_kind') IN ('ASSESSMENT', 'REASSESSMENT', 'STATEMENT_OF_ACCOUNT', 'REQUEST', 'REMINDER', 'COLLECTION', 'INSTALMENT', 'OTHER') THEN upper(q.v ->> 'letter_kind') WHEN r.kind = 'ASSESSMENT_NOTICE' THEN 'ASSESSMENT' END,
           'tax_account', CASE WHEN upper(q.v ->> 'tax_account') IN ('INCOME_TAX', 'GST_HST', 'PAYROLL', 'OTHER') THEN upper(q.v ->> 'tax_account') END,
           'issued_on', public.tfai_iso_date(q.v ->> 'issue_date'), 'effect', CASE WHEN upper(q.v ->> 'effect') IN ('DUE', 'REFUND', 'NONE') THEN upper(q.v ->> 'effect') END,
           'amount', CASE WHEN q.v ->> 'amount' ~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' AND (q.v ->> 'amount')::numeric > 0 THEN trim(to_char((q.v ->> 'amount')::numeric, '999999999990.00')) END,
           'due_on', public.tfai_iso_date(q.v ->> 'due_date'), 'period_from', public.tfai_iso_date(q.v ->> 'period_start'), 'period_to', public.tfai_iso_date(q.v ->> 'period_end'), 'note', left(q.v ->> 'about', 400))) END,
         coalesce(q.bad, '[]'::jsonb)
    FROM public.tfai_papers(p_company) x
    LEFT JOIN LATERAL (SELECT e.id, e.kind, e.validation FROM public.tfai_extraction_record e WHERE e.company_id = p_company AND e.source_id = x.id AND e.state = 'ACTIVE' ORDER BY e.seq DESC LIMIT 1) r ON true
    LEFT JOIN LATERAL (SELECT jsonb_object_agg(v.key, btrim(v.value)) FILTER (WHERE v.present AND v.state <> 'REJECTED' AND v.validation -> 'failed' = '[]'::jsonb) AS v, jsonb_agg(v.key ORDER BY v.key) FILTER (WHERE v.validation -> 'failed' <> '[]'::jsonb) AS bad
                         FROM public.tfai_extracted_value v WHERE v.company_id = p_company AND v.record_id = r.id) q ON true
   WHERE (x.kind = 'CRA_REPORT' OR r.kind IN ('CRA_LETTER', 'ASSESSMENT_NOTICE'))
     AND NOT EXISTS (SELECT 1 FROM public.tfai_cra_notice n WHERE n.company_id = p_company AND n.source_id = x.id AND n.state = 'ACTIVE')
$function$;

CREATE FUNCTION public.tfai_cra_notice_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $function$
DECLARE
  v_letters jsonb := '[]'::jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_is_client(p_user) THEN  -- a client sees what the CPA or the owner confirmed
    SELECT coalesce(jsonb_agg(jsonb_build_object('source_id', l.source_id, 'name', l.name, 'copy_file_id', l.copy_file_id, 'received', l.got::date, 'record_id', l.record_id, 'reading', l.reading, 'failed', l.failed) ORDER BY l.got, l.source_id), '[]'::jsonb)
      INTO v_letters FROM public.tfai_cra_letters(p_company) l;
  END IF;
  RETURN jsonb_build_object('today', public.tfai_today(), 'letters', v_letters,
    'years', (SELECT coalesce(jsonb_agg(jsonb_build_object('year', q.y, 'notices', q.l) ORDER BY q.y DESC), '[]'::jsonb) FROM (
        SELECT extract(year FROM n.issued_on)::int AS y, jsonb_agg(public.tfai_cra_notice_json(n) ORDER BY n.issued_on DESC, n.seq DESC) AS l
          FROM public.tfai_cra_notice n WHERE n.company_id = p_company AND n.state = 'ACTIVE' GROUP BY 1) q));
END
$function$;

CREATE FUNCTION public.tfai_cra_notice_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $function$
DECLARE
  v_act text := coalesce(p ->> 'action', 'SET');
  v_src uuid := public.tfai_uuid(p ->> 'source_id');
  old public.tfai_cra_notice;
  n public.tfai_cra_notice;
  s public.tfai_source_record;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT public.tfai_line_confirm_right(p_company, p_user) OR (session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP') THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  IF v_act NOT IN ('SET', 'DONE', 'OPEN') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "action", "allowed": ["SET", "DONE", "OPEN"]}'); END IF;
  SELECT * INTO s FROM public.tfai_source_record x WHERE x.company_id = p_company AND x.id = v_src AND x.integrity_state = 'VERIFIED' FOR UPDATE;  -- one press after the other
  IF s.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "source_id"}'); END IF;
  SELECT * INTO old FROM public.tfai_cra_notice x WHERE x.company_id = p_company AND x.source_id = v_src AND x.state = 'ACTIVE';
  IF v_act <> 'SET' THEN
    IF old.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "source_id"}'); END IF;
    IF v_act = 'DONE' THEN
      n.done_on := coalesce(public.tfai_pay_date(p, 'done_on', true), public.tfai_today());
      IF n.done_on > public.tfai_today() OR n.done_on < old.issued_on THEN PERFORM public.tfai_refuse('E-INPUT-DATE', jsonb_build_object('field', 'done_on', 'min', old.issued_on, 'max', public.tfai_today())); END IF;
    END IF;
    UPDATE public.tfai_cra_notice x SET done_on = n.done_on, done_by_id = CASE WHEN v_act = 'DONE' THEN p_user END, done_at = CASE WHEN v_act = 'DONE' THEN public.tfai_clock() END WHERE x.company_id = p_company AND x.id = old.id RETURNING * INTO n;
    PERFORM public.tfai_audit(p_company, p_user, 'CRA_NOTICE', 'source:' || v_src, jsonb_build_object('action', v_act, 'name', s.original_filename));
    RETURN public.tfai_cra_notice_json(n);
  END IF;
  IF p ? 'version_no' AND (p ->> 'version_no') IS DISTINCT FROM coalesce(old.version_no, 0)::text THEN PERFORM public.tfai_refuse('E-VER-STALE', jsonb_build_object('field', 'version_no', 'version_no', coalesce(old.version_no, 0))); END IF;
  n.kind := public.tfai_pay_choice(p, 'kind', '{ASSESSMENT,REASSESSMENT,STATEMENT_OF_ACCOUNT,REQUEST,REMINDER,COLLECTION,INSTALMENT,OTHER}');
  n.tax_account := public.tfai_pay_choice(p, 'tax_account', '{INCOME_TAX,GST_HST,PAYROLL,OTHER}');
  n.effect := public.tfai_pay_choice(p, 'effect', '{DUE,REFUND,NONE}');
  n.issued_on := public.tfai_pay_date(p, 'issued_on');
  IF n.issued_on > public.tfai_today() THEN PERFORM public.tfai_refuse('E-INPUT-DATE', jsonb_build_object('field', 'issued_on', 'max', public.tfai_today())); END IF;
  IF n.effect <> 'NONE' THEN
    n.amount_minor := public.tfai_pay_money(p, 'amount');
    IF n.amount_minor <= 0 THEN PERFORM public.tfai_refuse('E-INPUT-AMOUNT', '{"field": "amount"}'); END IF;
  ELSIF coalesce(p ->> 'amount', '') <> '' THEN PERFORM public.tfai_refuse('E-INPUT-AMOUNT', '{"field": "amount"}');  -- an amount needs to be one to pay or one to receive
  END IF;
  n.due_on := public.tfai_pay_date(p, 'due_on', true);
  IF n.due_on < n.issued_on THEN PERFORM public.tfai_refuse('E-INPUT-DATE', jsonb_build_object('field', 'due_on', 'min', n.issued_on)); END IF;
  n.period_from := public.tfai_pay_date(p, 'period_from', true);
  n.period_to := public.tfai_pay_date(p, 'period_to', true);
  IF n.period_to < n.period_from THEN PERFORM public.tfai_refuse('E-INPUT-DATE', jsonb_build_object('field', 'period_to', 'min', n.period_from)); END IF;
  n.note := public.tfai_note_text(p, 'note', 400, true);
  n.reason := public.tfai_note_text(p, 'reason', 400, old.id IS NULL);
  UPDATE public.tfai_cra_notice x SET state = 'SUPERSEDED' WHERE x.company_id = p_company AND x.id = old.id;
  INSERT INTO public.tfai_cra_notice (company_id, source_id, version_no, record_id, kind, tax_account, issued_on, effect, amount_minor, due_on, period_from, period_to, note, reason, state, confirmed_by_id, confirmed_at, done_on, done_by_id, done_at)
  VALUES (p_company, v_src, coalesce((SELECT max(x.version_no) FROM public.tfai_cra_notice x WHERE x.company_id = p_company AND x.source_id = v_src), 0) + 1,
          (SELECT e.id FROM public.tfai_extraction_record e WHERE e.company_id = p_company AND e.source_id = v_src AND e.state = 'ACTIVE' ORDER BY e.seq DESC LIMIT 1), n.kind, n.tax_account, n.issued_on, n.effect, n.amount_minor, n.due_on, n.period_from, n.period_to, n.note, n.reason,
          'ACTIVE', p_user, public.tfai_clock(), old.done_on, old.done_by_id, old.done_at) RETURNING * INTO n;
  PERFORM public.tfai_audit(p_company, p_user, 'CRA_NOTICE', 'source:' || v_src, jsonb_build_object('action', CASE WHEN old.id IS NULL THEN 'SET' ELSE 'CORRECT' END, 'name', s.original_filename, 'version_no', n.version_no, 'reason', n.reason));
  RETURN public.tfai_cra_notice_json(n);
END
$function$;

-- the notices that ask for something and are not done, for the Home page
CREATE FUNCTION public.tfai_cra_notice_due(p_company uuid) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $function$
  SELECT coalesce(jsonb_agg(public.tfai_cra_notice_json(n) || jsonb_build_object('days', n.due_on - public.tfai_today()) ORDER BY n.due_on NULLS LAST, n.seq), '[]'::jsonb)
    FROM public.tfai_cra_notice n WHERE n.company_id = p_company AND n.state = 'ACTIVE' AND n.done_on IS NULL AND (n.effect = 'DUE' OR n.due_on IS NOT NULL)
$function$;

-- the work of the AI for a fiscal year, in its order: what is open in each step, and which earlier step it has to wait for
CREATE FUNCTION public.tfai_ai_steps_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $function$
DECLARE
  per public.tfai_fiscal_period;
  v_no int;
  v_steps jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  per := public.tfai_output_period(p_company, p);
  v_no := public.tfai_fiscal_year_no(per);
  WITH x AS MATERIALIZED (SELECT q.*, r.id AS record_id, r.kind AS read_kind, r.method FROM public.tfai_papers(p_company) q
      LEFT JOIN LATERAL (SELECT e.id, e.kind, e.method FROM public.tfai_extraction_record e WHERE e.company_id = p_company AND e.source_id = q.id AND e.state = 'ACTIVE' ORDER BY e.seq DESC LIMIT 1) r ON true WHERE q.year = v_no),
  open (step, what, id, name) AS (
    SELECT 1, 'CHECK', f.file_id, f.name FROM public.tfai_inbox_file f WHERE f.company_id = p_company AND f.gone_at IS NULL AND f.state = 'WAITING' AND (public.tfai_folder_hint(f.folder) ->> 'year')::int = v_no
       AND NOT EXISTS (SELECT 1 FROM public.tfai_inbox_check c WHERE c.company_id = p_company AND c.file_id = f.file_id AND c.revision = f.revision)
    UNION ALL SELECT 2, z.what, x.id::text, x.name FROM x CROSS JOIN LATERAL (SELECT CASE WHEN x.record_id IS NULL THEN 'READ' WHEN x.read_kind NOT IN ('BANK_STATEMENT', 'CARD_STATEMENT') OR x.method NOT LIKE 'AI:%' THEN NULL
        WHEN s.id IS NULL THEN 'COMPARE' WHEN s.accepted_at IS NOT NULL THEN 'ENTER' END AS what FROM (SELECT 1) o LEFT JOIN public.tfai_second_reading s ON s.company_id = p_company AND s.record_id = x.record_id) z
     WHERE x.kind IN ('BANKING', 'INVESTMENT') AND z.what IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.tfai_statement t WHERE t.company_id = p_company AND t.source_id = x.id)
    UNION ALL SELECT 3, 'READ', x.id::text, x.name FROM x WHERE x.kind IN ('INVOICE_INCOME', 'INVOICE_EXPENSE') AND x.record_id IS NULL
    UNION ALL SELECT 3, 'REVIEW', q.source_id::text, s.original_filename FROM public.tfai_invoice_review_rows(p_company, NULL, per) q JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = q.source_id WHERE q.ai IS NULL AND q.state = 'WAITING'
    UNION ALL SELECT 4, 'READ', x.id::text, x.name FROM x JOIN public.tfai_source_record s ON s.company_id = p_company AND s.id = x.id
     WHERE x.kind = 'TIMESHEET_PAYROLL' AND NOT EXISTS (SELECT 1 FROM public.tfai_timesheet_reading g WHERE g.company_id = p_company AND g.source_id = x.id) AND NOT EXISTS (SELECT 1 FROM public.tfai_timesheet_paper g WHERE g.company_id = p_company AND g.source_id = x.id)
       AND NOT EXISTS (SELECT 1 FROM public.tfai_pay_line l WHERE l.company_id = p_company AND l.state = 'FINAL' AND l.returned ->> 'source_id' = x.id::text)
       AND NOT EXISTS (SELECT 1 FROM public.tfai_output o WHERE o.company_id = p_company AND o.files @> jsonb_build_array(jsonb_build_object('sha256', s.blob_sha256)))
    UNION ALL SELECT 5, 'READ', l.source_id::text, l.name FROM public.tfai_ledger_files_open(p_company, per.start_date, per.end_date) l WHERE NOT EXISTS (SELECT 1 FROM public.tfai_wave_report w WHERE w.company_id = p_company AND w.source_id = l.source_id)
    UNION ALL SELECT 6, 'READ', x.id::text, x.name FROM x WHERE x.kind IN ('CRA_REPORT', 'CORPORATION', 'CPA_REPORT', 'TAX_SLIP') AND x.record_id IS NULL
       AND NOT EXISTS (SELECT 1 FROM public.tfai_reference_document d WHERE d.company_id = p_company AND d.source_id = x.id) AND NOT EXISTS (SELECT 1 FROM public.tfai_cra_notice n WHERE n.company_id = p_company AND n.source_id = x.id)
    UNION ALL SELECT 7, 'EXPLAIN', e.id::text, e.code FROM public.tfai_exception e CROSS JOIN LATERAL (SELECT public.tfai_exception_span(p_company, e) AS j) z
     WHERE e.company_id = p_company AND e.status = 'OPEN' AND NOT EXISTS (SELECT 1 FROM public.tfai_exception_disposition d WHERE d.company_id = p_company AND d.exception_id = e.id) AND public.tfai_iso_date(z.j ->> 'to') BETWEEN per.start_date AND per.end_date),
  s (n, code, after) AS (VALUES (1, 'INBOX', '{}'::int[]), (2, 'STATEMENTS', '{1}'), (3, 'INVOICES', '{1}'), (4, 'TIMESHEETS', '{1}'), (5, 'LEDGER', '{1}'), (6, 'PAPERS', '{1}'), (7, 'DIFFERENCES', '{2,3,5}')),
  c AS (SELECT s.*, (SELECT count(*) FROM open o WHERE o.step = s.n) AS open FROM s)
  SELECT jsonb_agg(jsonb_build_object('step', c.n, 'code', c.code, 'open', c.open, 'waits_for', w.l, 'state', CASE WHEN w.l <> '[]'::jsonb THEN 'WAITS' WHEN c.open = 0 THEN 'DONE' ELSE 'OPEN' END,
           'work', (SELECT coalesce(jsonb_object_agg(k.what, k.n), '{}'::jsonb) FROM (SELECT o.what, count(*) AS n FROM open o WHERE o.step = c.n GROUP BY o.what) k),
           'items', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'name', k.name, 'what', k.what) ORDER BY k.name, k.id), '[]'::jsonb) FROM (SELECT * FROM open o WHERE o.step = c.n ORDER BY o.name, o.id LIMIT 20) k)) ORDER BY c.n)
    INTO v_steps FROM c CROSS JOIN LATERAL (WITH RECURSIVE b (n) AS (SELECT unnest(c.after) UNION SELECT unnest(y.after) FROM b JOIN c y ON y.n = b.n) SELECT coalesce(jsonb_agg(b.n ORDER BY b.n), '[]'::jsonb) AS l FROM b JOIN c y ON y.n = b.n AND y.open > 0) w;
  RETURN jsonb_build_object('fiscal_year', v_no, 'year_name', per.year_name, 'period_end', per.end_date, 'steps', v_steps);
END
$function$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
