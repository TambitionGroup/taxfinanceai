-- B-14 Ontario CCPC/HST evidence checklist (FSD 0.3 FC-07.06; BRS M-07). Shipped items (R-GLOBAL) with the
-- official URL each was checked against and its retrieval date; computed on request by a read-only tool.
-- Never a tax-due amount, ITC eligibility or deadline: facts, flags and invoice arithmetic only.
-- Executed by tfai_migrator; functions owned by tfai_svc.

CREATE TABLE public.tfai_checklist_item (
  id text PRIMARY KEY CHECK (id ~ '^CK-[0-9]{2}$'),
  topic text NOT NULL,
  jurisdiction text NOT NULL CHECK (jurisdiction IN ('CA', 'ON')),
  official_url text NOT NULL CHECK (official_url ~ '^https://www\.(canada|ontario)\.ca/'),
  retrieval_date date NOT NULL,
  applicable_years integer[] NOT NULL,
  rule jsonb NOT NULL CHECK (rule ? 'kind')
);
REVOKE ALL ON public.tfai_checklist_item FROM PUBLIC;
GRANT SELECT ON public.tfai_checklist_item TO tfai_app, tfai_svc;
-- Retrieved and reviewed 2026-11-26 as applicable to tax year 2026. A different year in the supported
-- range is shown UNVERIFIED_FOR_YEAR; years outside it are BLOCKED (UNSUPPORTED_YEAR).
INSERT INTO public.tfai_checklist_item (id, topic, jurisdiction, official_url, retrieval_date, applicable_years, rule) VALUES
  ('CK-01', 'T2 return: the corporation''s tax year and filing obligation', 'CA',
   'https://www.canada.ca/en/revenue-agency/services/forms-publications/publications/t4012/t2-corporation-income-tax-guide.html',
   '2026-11-26', '{2026}', '{"kind": "FACTS", "facts": ["tax_year"]}'),
  ('CK-02', 'CCPC status (needed before any small business deduction review)', 'CA',
   'https://www.canada.ca/en/revenue-agency/services/forms-publications/publications/t4012/t2-corporation-income-tax-guide-chapter-3-page-3-t2-return.html',
   '2026-11-26', '{2026}', '{"kind": "FACTS", "facts": ["ccpc_status"]}'),
  ('CK-03', 'Ontario corporate income tax and Ontario small business deduction: evidence for the CPA', 'ON',
   'https://www.ontario.ca/document/corporations-tax/corporate-income-tax',
   '2026-11-26', '{2026}', '{"kind": "FACTS", "facts": ["ccpc_status"]}'),
  ('CK-04', 'Fiscal period length (short taxation year review)', 'CA',
   'https://www.canada.ca/en/revenue-agency/services/forms-publications/publications/t4012/t2-corporation-income-tax-guide-before-you-start.html',
   '2026-11-26', '{2026}', '{"kind": "PERIOD"}'),
  ('CK-05', 'GST/HST registration status (small supplier threshold)', 'CA',
   'https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/gst-hst-businesses/when-register-charge',
   '2026-11-26', '{2026}', '{"kind": "FACTS", "facts": ["hst_registered"]}'),
  ('CK-06', 'HST place of supply and rate for Ontario supplies: evidence for the CPA', 'CA',
   'https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/gst-hst-businesses/charge-gst/charge-gst-hst.html',
   '2026-11-26', '{2026}', '{"kind": "FACTS", "facts": ["hst_registered"]}'),
  ('CK-07', 'Input tax credit documentation retained (records only; no eligibility determination)', 'CA',
   'https://www.canada.ca/en/revenue-agency/services/forms-publications/publications/8-4/documentary-requirements-claiming-input-tax-credits.html',
   '2026-11-26', '{2026}', '{"kind": "FACTS", "facts": ["itc_records"]}'),
  ('CK-08', 'Imported services or intangible property from a non-resident (self-assessment review)', 'CA',
   'https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/gst-hst-businesses/charge-collect-imports-exports.html',
   '2026-11-26', '{2026}', '{"kind": "PER_INVOICE", "flag": "imported_service"}'),
  ('CK-09', 'Payments to non-residents for services in Canada (Regulation 105 withholding review)', 'CA',
   'https://www.canada.ca/en/revenue-agency/services/forms-publications/publications/ic75-6/required-withholding-amounts-paid-non-residents-providing-services-canada.html',
   '2026-11-26', '{2026}', '{"kind": "PER_PAYEE", "flag": "non_resident"}'),
  ('CK-10', 'Invoice arithmetic: subtotal + tax = total (arithmetic only)', 'CA',
   'https://www.canada.ca/en/revenue-agency/services/forms-publications/publications/8-4/documentary-requirements-claiming-input-tax-credits.html',
   '2026-11-26', '{2026}', '{"kind": "INVOICE_ARITHMETIC"}');

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE FUNCTION public.tfai_tool_checklist_ontario(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  c record;
  prof public.tfai_profile_version := public.tfai_profile_current(public.tfai_ctx_company_id());
  v_year int;
  v_facts jsonb := coalesce(p->'facts', '{}'::jsonb);
  v_end date;
  v_start date;
  v_months int;
  v_short boolean;
  items jsonb := '[]'::jsonb;
  base jsonb;
  v_status text;
  miss text[];
  x jsonb;
  v_sub bigint;
  v_tax bigint;
  v_tot bigint;
  v_all_missing text[] := '{}';
BEGIN
  IF coalesce(p->>'tax_year', '') !~ '^[0-9]{4}$' THEN
    RETURN jsonb_build_object('label', 'DRAFT', 'status', 'BLOCKED', 'reason', 'MISSING_FACTS',
                              'missing_facts', jsonb_build_array('tax_year'), 'items', '[]'::jsonb);
  END IF;
  v_year := (p->>'tax_year')::int;
  IF v_year NOT BETWEEN 2025 AND 2026 THEN
    RETURN jsonb_build_object('label', 'DRAFT', 'status', 'BLOCKED', 'reason', 'UNSUPPORTED_YEAR', 'tax_year', v_year,
                              'missing_facts', '[]'::jsonb, 'items', '[]'::jsonb);
  END IF;
  IF jsonb_typeof(v_facts) <> 'object' OR jsonb_typeof(coalesce(p->'invoices', '[]')) <> 'array'
     OR jsonb_typeof(coalesce(p->'payees', '[]')) <> 'array' THEN
    RAISE EXCEPTION 'E-INPUT-CHECKLIST' USING ERRCODE = 'TFA01';
  END IF;
  IF prof.version_no IS NOT NULL THEN  -- fiscal period of the tax year from the company profile
    v_end := make_date(v_year, split_part(prof.fields->>'fiscal_year_end', '-', 1)::int,
                       split_part(prof.fields->>'fiscal_year_end', '-', 2)::int);
    v_start := greatest((prof.fields->>'fiscal_period_start')::date, (v_end - interval '1 year')::date + 1);
    v_months := (extract(year FROM age(v_end + 1, v_start)) * 12 + extract(month FROM age(v_end + 1, v_start)))::int;
    v_short := v_start > (v_end - interval '1 year')::date + 1;
  END IF;
  FOR c IN SELECT * FROM public.tfai_checklist_item ORDER BY id LOOP
    base := jsonb_build_object('item_id', c.id, 'topic', c.topic, 'jurisdiction', c.jurisdiction,
                               'official_url', c.official_url, 'retrieval_date', c.retrieval_date, 'flags', '[]'::jsonb,
                               'missing_facts', '[]'::jsonb);
    v_status := CASE WHEN v_year = ANY (c.applicable_years) THEN 'OK' ELSE 'UNVERIFIED_FOR_YEAR' END;
    CASE c.rule->>'kind'
      WHEN 'FACTS' THEN
        SELECT coalesce(array_agg(f), '{}') INTO miss FROM jsonb_array_elements_text(c.rule->'facts') f
         WHERE f <> 'tax_year' AND (NOT v_facts ? f OR v_facts->f = 'null'::jsonb OR v_facts->>f = '');
        IF cardinality(miss) > 0 THEN
          v_status := 'BLOCKED';
          v_all_missing := v_all_missing || miss;
        END IF;
        items := items || (base || jsonb_build_object('status', v_status, 'missing_facts', to_jsonb(miss)));
      WHEN 'PERIOD' THEN
        IF v_start IS NULL THEN
          items := items || (base || jsonb_build_object('status', 'BLOCKED', 'missing_facts', '["fiscal_period"]'::jsonb));
          v_all_missing := v_all_missing || 'fiscal_period'::text;
        ELSE
          items := items || (base || jsonb_build_object('status', CASE WHEN v_short AND v_status = 'OK' THEN 'REVIEW' ELSE v_status END,
                    'flags', CASE WHEN v_short THEN '["SHORT_PERIOD"]'::jsonb ELSE '[]'::jsonb END));
        END IF;
      WHEN 'PER_INVOICE' THEN
        FOR x IN SELECT * FROM jsonb_array_elements(coalesce(p->'invoices', '[]')) LOOP
          IF (x->>(c.rule->>'flag'))::boolean IS TRUE THEN
            items := items || (base || jsonb_build_object('status', 'CPA_CONFIRMATION_REQUIRED', 'subject_ref', left(x->>'ref', 60)));
          END IF;
        END LOOP;
      WHEN 'PER_PAYEE' THEN
        FOR x IN SELECT * FROM jsonb_array_elements(coalesce(p->'payees', '[]')) LOOP
          IF (x->>(c.rule->>'flag'))::boolean IS TRUE THEN
            items := items || (base || jsonb_build_object('status', 'CPA_CONFIRMATION_REQUIRED', 'subject_ref', left(x->>'ref', 60)));
          END IF;
        END LOOP;
      WHEN 'INVOICE_ARITHMETIC' THEN
        FOR x IN SELECT * FROM jsonb_array_elements(coalesce(p->'invoices', '[]')) LOOP
          v_sub := public.tfai_parse_minor(x->>'subtotal', upper(coalesce(x->>'currency', '')));
          v_tax := public.tfai_parse_minor(x->>'tax', upper(coalesce(x->>'currency', '')));
          v_tot := public.tfai_parse_minor(x->>'total', upper(coalesce(x->>'currency', '')));
          items := items || (base || jsonb_build_object('subject_ref', left(x->>'ref', 60),
            'status', CASE WHEN v_sub + v_tax = v_tot THEN 'OK' ELSE 'ARITHMETIC_MISMATCH' END,
            'flags', CASE WHEN v_sub + v_tax = v_tot THEN '[]'::jsonb ELSE '["ARITHMETIC_MISMATCH"]'::jsonb END));
        END LOOP;
      ELSE
        RAISE EXCEPTION 'unknown checklist rule %', c.rule->>'kind';
    END CASE;
  END LOOP;
  -- an item not verified for this tax year says so; what it found is kept as a flag, never as a status
  SELECT coalesce(jsonb_agg(CASE WHEN v_year = ANY (ci.applicable_years) THEN i
           ELSE i || jsonb_build_object('status', 'UNVERIFIED_FOR_YEAR',
                  'flags', (i->'flags') || CASE WHEN i->>'status' IN ('OK', 'REVIEW', 'UNVERIFIED_FOR_YEAR') THEN '[]'::jsonb
                                                ELSE jsonb_build_array(i->>'status') END) END ORDER BY n), '[]')
    INTO items
    FROM jsonb_array_elements(items) WITH ORDINALITY e(i, n)
    JOIN public.tfai_checklist_item ci ON ci.id = i->>'item_id';
  RETURN jsonb_build_object('label', 'DRAFT', 'tax_year', v_year,
    'status', CASE WHEN cardinality(v_all_missing) > 0 THEN 'BLOCKED' ELSE 'REVIEW_REQUIRED' END,
    'missing_facts', (SELECT coalesce(jsonb_agg(DISTINCT m), '[]') FROM unnest(v_all_missing) m),
    'fiscal_period', CASE WHEN v_start IS NOT NULL THEN jsonb_build_object('start', v_start, 'end', v_end, 'months', v_months) END,
    'notice', 'Evidence checklist for a CPA. Not a return, not a tax computation, not advice.',
    'items', items);
END
$fn$;
REVOKE ALL ON FUNCTION public.tfai_tool_checklist_ontario(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_tool_checklist_ontario(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, description) VALUES
  ('checklist_ontario', 'tfai_tool_checklist_ontario', 'DENY_CHECKLIST_READ', NULL, NULL, true, NULL,
   'Ontario CCPC/HST evidence checklist for a tax year: official sources, missing facts, short period, CPA review flags and invoice arithmetic; never a tax figure.');
