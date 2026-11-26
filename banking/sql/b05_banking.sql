-- B-05 banking (FSD 0.3 FC-02.04, FC-03.01–03.03, 03.05–03.09; §3.2; §4.5) as Architecture H-1
-- database tables and tool functions. Executed by tfai_migrator; functions owned by tfai_svc.
-- Proportionate controls (TFAI-DEC-MVP-DEV-06C §2): RLS + composite company keys everywhere;
-- column grants and transition triggers only on the financially critical statement, line and
-- match tables. Amounts are integer minor units; CSV quoted fields may not contain newlines.

-- ---------------------------------------------------------------- exception subject registry
CREATE TABLE public.tfai_exception_subject (type text PRIMARY KEY CHECK (type ~ '^[A-Z_]+$'));
INSERT INTO public.tfai_exception_subject VALUES ('SOURCE'), ('STATEMENT'), ('TXN_LINE'), ('MATCH');
REVOKE ALL ON public.tfai_exception_subject FROM PUBLIC;
GRANT SELECT ON public.tfai_exception_subject TO tfai_app, tfai_svc;

-- ---------------------------------------------------------------- tables
CREATE TABLE public.tfai_account (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  kind text NOT NULL CHECK (kind IN ('BANK', 'CARD', 'OTHER_ASSET', 'OTHER_LIABILITY')),
  currency text NOT NULL REFERENCES public.tfai_currency (code),
  institution text NOT NULL CHECK (length(institution) BETWEEN 1 AND 120),
  display_name text NOT NULL CHECK (length(display_name) BETWEEN 1 AND 120),
  masked_identifier text NOT NULL CHECK (masked_identifier ~ '^[*]{0,12}[0-9A-Za-z]{0,4}$'),
  status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'CLOSED')),
  created_by bigint NOT NULL REFERENCES public.auth_user (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, id), UNIQUE (id)
);
CREATE TABLE public.tfai_csv_mapping (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  kind text NOT NULL CHECK (kind IN ('STATEMENT', 'LEDGER_SNAPSHOT')),
  spec jsonb NOT NULL,
  spec_sha256 text NOT NULL CHECK (spec_sha256 ~ '^[0-9a-f]{64}$'),
  created_by bigint NOT NULL REFERENCES public.auth_user (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, id), UNIQUE (id)
);
CREATE TABLE public.tfai_statement (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  account_id uuid NOT NULL,
  source_id uuid NOT NULL,
  mapping_id uuid NOT NULL,
  period_start date NOT NULL,
  period_end date NOT NULL,
  opening_minor bigint NOT NULL CHECK (abs(opening_minor) <= 1000000000000000),
  closing_minor bigint NOT NULL CHECK (abs(closing_minor) <= 1000000000000000),
  computed_closing_minor bigint NOT NULL CHECK (abs(computed_closing_minor) <= 1000000000000000),
  currency text NOT NULL REFERENCES public.tfai_currency (code),
  balance_state text NOT NULL CHECK (balance_state IN ('BALANCED', 'BALANCE_FAILED')),
  imported_by bigint NOT NULL REFERENCES public.auth_user (id),
  imported_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, id), UNIQUE (id), UNIQUE (company_id, source_id),
  CHECK (period_start <= period_end),
  CHECK ((balance_state = 'BALANCED') = (computed_closing_minor = closing_minor)),
  FOREIGN KEY (company_id, account_id) REFERENCES public.tfai_account (company_id, id),
  FOREIGN KEY (company_id, source_id) REFERENCES public.tfai_source_record (company_id, id),
  FOREIGN KEY (company_id, mapping_id) REFERENCES public.tfai_csv_mapping (company_id, id)
);
CREATE TABLE public.tfai_economic_event (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  kind text NOT NULL CHECK (kind IN ('EXPENSE', 'REVENUE', 'TRANSFER', 'CARD_SETTLEMENT', 'ASSET', 'UNRESOLVED')),
  amount_minor bigint NOT NULL CHECK (amount_minor > 0 AND amount_minor <= 1000000000000000),
  currency text NOT NULL REFERENCES public.tfai_currency (code),
  event_date date NOT NULL,
  confirmed_by bigint NOT NULL REFERENCES public.auth_user (id),
  confirmed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, id), UNIQUE (id)
);
CREATE TABLE public.tfai_txn_line (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  statement_id uuid NOT NULL,
  account_id uuid NOT NULL,
  source_id uuid NOT NULL,
  line_no integer NOT NULL CHECK (line_no > 0),
  posted_on date NOT NULL,
  effect text NOT NULL CHECK (effect IN ('INCREASE', 'DECREASE')),
  amount_minor bigint NOT NULL CHECK (amount_minor > 0 AND amount_minor <= 1000000000000000),
  currency text NOT NULL REFERENCES public.tfai_currency (code),
  description text NOT NULL,
  external_ref text NOT NULL DEFAULT '',
  match_state text NOT NULL DEFAULT 'UNMATCHED'
    CHECK (match_state IN ('UNMATCHED', 'MATCHED', 'UNRESOLVED', 'RESOLVED_DIFFERENCE')),
  economic_event_id uuid,
  duplicate_of_id uuid,
  PRIMARY KEY (company_id, id), UNIQUE (id), UNIQUE (company_id, statement_id, line_no),
  FOREIGN KEY (company_id, statement_id) REFERENCES public.tfai_statement (company_id, id),
  FOREIGN KEY (company_id, account_id) REFERENCES public.tfai_account (company_id, id),
  FOREIGN KEY (company_id, economic_event_id) REFERENCES public.tfai_economic_event (company_id, id),
  FOREIGN KEY (company_id, duplicate_of_id) REFERENCES public.tfai_txn_line (company_id, id)
);
CREATE TABLE public.tfai_manual_record (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  source_id uuid NOT NULL,
  record_date date NOT NULL,
  amount_minor bigint NOT NULL CHECK (amount_minor > 0 AND amount_minor <= 1000000000000000),
  currency text NOT NULL REFERENCES public.tfai_currency (code),
  description text NOT NULL CHECK (length(description) BETWEEN 1 AND 500),
  evidence_state text NOT NULL DEFAULT 'UNREVIEWED' CHECK (evidence_state = 'UNREVIEWED'),
  supersedes_id uuid,
  created_by bigint NOT NULL REFERENCES public.auth_user (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, id), UNIQUE (id), UNIQUE (company_id, supersedes_id),
  FOREIGN KEY (company_id, source_id) REFERENCES public.tfai_source_record (company_id, id),
  FOREIGN KEY (company_id, supersedes_id) REFERENCES public.tfai_manual_record (company_id, id)
);
CREATE TABLE public.tfai_event_member (
  company_id uuid NOT NULL,
  event_id uuid NOT NULL,
  member_type text NOT NULL CHECK (member_type IN ('TXN_LINE', 'SOURCE', 'MANUAL_RECORD', 'LEDGER_ROW')),
  member_id uuid NOT NULL,
  added_by bigint NOT NULL REFERENCES public.auth_user (id),
  added_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, member_type, member_id),
  FOREIGN KEY (company_id, event_id) REFERENCES public.tfai_economic_event (company_id, id)
);
CREATE TABLE public.tfai_manual_match (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  left_type text NOT NULL CHECK (left_type IN ('TXN_LINE', 'MANUAL_RECORD', 'LEDGER_ROW')),
  left_id uuid NOT NULL,
  right_type text NOT NULL CHECK (right_type IN ('TXN_LINE', 'MANUAL_RECORD', 'LEDGER_ROW')),
  right_id uuid NOT NULL,
  currency text NOT NULL REFERENCES public.tfai_currency (code),
  difference_minor bigint NOT NULL,
  state text NOT NULL CHECK (state IN ('MATCHED', 'UNRESOLVED', 'RESOLVED_DIFFERENCE')),
  created_by bigint NOT NULL REFERENCES public.auth_user (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  resolution_reason text NOT NULL DEFAULT '',
  resolution_evidence text NOT NULL DEFAULT '',
  resolved_by bigint REFERENCES public.auth_user (id),
  PRIMARY KEY (company_id, id), UNIQUE (id),
  CHECK (difference_minor = 0 OR state <> 'MATCHED'),
  CHECK (state <> 'RESOLVED_DIFFERENCE' OR (resolved_by IS NOT NULL AND resolution_reason <> '' AND resolution_evidence <> '')),
  CHECK ((left_type, left_id) <> (right_type, right_id))
);

-- ---------------------------------------------------------------- RLS (R-T) and grants
DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_account', 'tfai_csv_mapping', 'tfai_statement', 'tfai_economic_event', 'tfai_txn_line',
                           'tfai_manual_record', 'tfai_event_member', 'tfai_manual_match'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO tfai_app USING (company_id = (SELECT public.tfai_ctx_company_id()))',
                   t || '_app_select', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR INSERT TO tfai_app WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()))',
                   t || '_app_insert', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
    EXECUTE format('GRANT SELECT, INSERT ON public.%I TO tfai_app', t);
  END LOOP;
END
$do$;
CREATE POLICY tfai_txn_line_app_update ON public.tfai_txn_line FOR UPDATE TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id())) WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()));
GRANT UPDATE (match_state, economic_event_id) ON public.tfai_txn_line TO tfai_app;
CREATE POLICY tfai_manual_match_app_update ON public.tfai_manual_match FOR UPDATE TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id()))
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND (SELECT public.tfai_ctx_role()) = 'OWNER');
GRANT UPDATE (state, resolution_reason, resolution_evidence, resolved_by) ON public.tfai_manual_match TO tfai_app;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------- triggers (financially critical tables)
CREATE FUNCTION public.tfai_txn_line_transition() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NEW.economic_event_id IS DISTINCT FROM OLD.economic_event_id AND OLD.economic_event_id IS NOT NULL THEN
    RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';  -- event link is set once
  END IF;
  IF NEW.match_state <> OLD.match_state AND (OLD.match_state, NEW.match_state) NOT IN
     (('UNMATCHED', 'MATCHED'), ('UNMATCHED', 'UNRESOLVED'), ('UNRESOLVED', 'RESOLVED_DIFFERENCE')) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

CREATE FUNCTION public.tfai_manual_match_transition() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NOT (OLD.state = 'UNRESOLVED' AND NEW.state = 'RESOLVED_DIFFERENCE') THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';  -- never MATCHED with a difference; final
  END IF;
  RETURN NEW;
END
$fn$;

CREATE FUNCTION public.tfai_exception_banking_subject() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NEW.subject_type = 'STATEMENT' THEN
    PERFORM 1 FROM public.tfai_statement WHERE company_id = NEW.company_id AND id = NEW.subject_id;
  ELSIF NEW.subject_type = 'TXN_LINE' THEN
    PERFORM 1 FROM public.tfai_txn_line WHERE company_id = NEW.company_id AND id = NEW.subject_id;
  ELSIF NEW.subject_type = 'MATCH' THEN
    PERFORM 1 FROM public.tfai_manual_match WHERE company_id = NEW.company_id AND id = NEW.subject_id;
  ELSE
    RETURN NEW;
  END IF;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-INPUT-SUBJECT' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

-- exception subject types now come from the registry (fail closed for unregistered types)
CREATE OR REPLACE FUNCTION public.tfai_exception_validate() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k text;
BEGIN
  IF TG_OP = 'INSERT' THEN
    PERFORM 1 FROM public.tfai_exception_subject WHERE type = NEW.subject_type;
    IF NOT FOUND OR NEW.subject_id IS NULL THEN
      RAISE EXCEPTION 'E-INPUT-SUBJECT' USING ERRCODE = 'TFA01';
    END IF;
    IF jsonb_typeof(NEW.evidence_refs) <> 'object' THEN
      RAISE EXCEPTION 'E-INPUT-EVIDENCE-REFS' USING ERRCODE = 'TFA01';
    END IF;
    FOR k IN SELECT jsonb_object_keys(NEW.evidence_refs) LOOP
      IF k NOT IN ('media_type', 'reason', 'rules', 'text_sha256', 'note', 'computed_closing_minor', 'closing_minor',
                   'currency', 'difference_minor') THEN
        RAISE EXCEPTION 'E-INPUT-EVIDENCE-REFS' USING ERRCODE = 'TFA01';
      END IF;
    END LOOP;
    IF (NEW.evidence_refs ? 'rules' AND jsonb_typeof(NEW.evidence_refs -> 'rules') <> 'array')
       OR (NEW.evidence_refs ? 'text_sha256'
           AND (NEW.evidence_refs ->> 'text_sha256') !~ '^[0-9a-f]{64}$') THEN
      RAISE EXCEPTION 'E-INPUT-EVIDENCE-REFS' USING ERRCODE = 'TFA01';
    END IF;
    IF NEW.resolution_reason <> '' OR NEW.resolution_evidence <> '' THEN
      RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
    END IF;
  END IF;
  IF NEW.assignee_id IS NOT NULL
     AND (TG_OP = 'INSERT' OR NEW.assignee_id IS DISTINCT FROM OLD.assignee_id)
     AND NOT public.tfai_is_active_member(NEW.company_id, NEW.assignee_id) THEN
    RAISE EXCEPTION 'E-INPUT-ASSIGNEE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

-- ---------------------------------------------------------------- money, dates, CSV
CREATE FUNCTION public.tfai_parse_minor(p_text text, p_currency text) RETURNS bigint
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_exp int;
  m text[];
  v numeric;
BEGIN
  SELECT exponent INTO v_exp FROM public.tfai_currency WHERE code = p_currency;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-CURRENCY' USING ERRCODE = 'TFA01';
  END IF;
  m := regexp_match(btrim(coalesce(p_text, '')), '^([+-]?)([0-9]{1,16})(?:\.([0-9]+))?$');
  IF m IS NULL THEN
    RAISE EXCEPTION 'E-INPUT-AMOUNT' USING ERRCODE = 'TFA01';
  END IF;
  IF length(coalesce(m[3], '')) > v_exp THEN
    RAISE EXCEPTION 'E-AMT-PRECISION' USING ERRCODE = 'TFA01';
  END IF;
  v := (m[2] || '.' || coalesce(m[3], '0'))::numeric * (10::numeric ^ v_exp);
  IF v > 1000000000000000 THEN
    RAISE EXCEPTION 'E-AMT-RANGE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN CASE WHEN m[1] = '-' THEN -v ELSE v END::bigint;
END
$fn$;

CREATE FUNCTION public.tfai_parse_date(p_text text, p_format text) RETURNS date
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  f text := CASE p_format WHEN '%Y-%m-%d' THEN 'YYYY-MM-DD' WHEN '%Y/%m/%d' THEN 'YYYY/MM/DD'
                          WHEN '%m/%d/%Y' THEN 'MM/DD/YYYY' WHEN '%d/%m/%Y' THEN 'DD/MM/YYYY'
                          WHEN '%d-%m-%Y' THEN 'DD-MM-YYYY' WHEN '%Y%m%d' THEN 'YYYYMMDD' END;
  d date;
BEGIN
  IF f IS NULL THEN
    RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01';
  END IF;
  BEGIN
    d := to_date(btrim(p_text), f);
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION 'E-INPUT-DATE' USING ERRCODE = 'TFA01';
  END;
  IF to_char(d, f) <> btrim(p_text) THEN  -- strict: no lenient roll-over
    RAISE EXCEPTION 'E-INPUT-DATE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN d;
END
$fn$;

CREATE FUNCTION public.tfai_csv_fields(p_line text, p_delim text DEFAULT ',') RETURNS text[]
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  out text[] := '{}';
  cur text := '';
  inq boolean := false;
  i int := 1;
  n int := length(p_line);
  c text;
BEGIN
  WHILE i <= n LOOP
    c := substr(p_line, i, 1);
    IF inq THEN
      IF c = '"' AND substr(p_line, i + 1, 1) = '"' THEN cur := cur || '"'; i := i + 1;
      ELSIF c = '"' THEN inq := false;
      ELSE cur := cur || c; END IF;
    ELSIF c = '"' THEN inq := true;
    ELSIF c = p_delim THEN out := out || cur; cur := '';
    ELSE cur := cur || c; END IF;
    i := i + 1;
  END LOOP;
  IF inq THEN
    RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01';  -- unterminated quote
  END IF;
  RETURN out || cur;
END
$fn$;

CREATE FUNCTION public.tfai_effect_for(p_kind text, p_side text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  -- asset accounts measure money held, liability accounts money owed (FC-03.03)
  SELECT CASE WHEN p_kind IN ('BANK', 'OTHER_ASSET') THEN CASE p_side WHEN 'CREDIT' THEN 'INCREASE' ELSE 'DECREASE' END
              ELSE CASE p_side WHEN 'CREDIT' THEN 'DECREASE' ELSE 'INCREASE' END END
$fn$;

CREATE FUNCTION public.tfai_mapping_valid(p_kind text, p_spec jsonb) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k text;
BEGIN
  IF p_kind <> 'STATEMENT' OR jsonb_typeof(p_spec) <> 'object' THEN
    RETURN false;  -- LEDGER_SNAPSHOT specs are validated by the ledger module (B-07)
  END IF;
  FOR k IN SELECT jsonb_object_keys(p_spec) LOOP
    IF k NOT IN ('date_column', 'date_format', 'description_column', 'amount_column', 'positive_is', 'credit_column',
                 'debit_column', 'external_ref_column', 'currency_column', 'decimal_separator', 'delimiter')
       OR jsonb_typeof(p_spec -> k) <> 'string' THEN
      RETURN false;
    END IF;
  END LOOP;
  IF NOT (p_spec ? 'date_column' AND p_spec ? 'date_format' AND p_spec ? 'description_column') THEN
    RETURN false;
  END IF;
  IF (p_spec ? 'amount_column') = (p_spec ? 'credit_column' OR p_spec ? 'debit_column') THEN
    RETURN false;  -- exactly one amount layout
  END IF;
  IF p_spec ? 'amount_column' AND coalesce(p_spec->>'positive_is', '') NOT IN ('CREDIT', 'DEBIT') THEN
    RETURN false;
  END IF;
  IF NOT p_spec ? 'amount_column' AND NOT (p_spec ? 'credit_column' AND p_spec ? 'debit_column') THEN
    RETURN false;
  END IF;
  IF coalesce(p_spec->>'decimal_separator', '.') NOT IN ('.', ',')
     OR coalesce(p_spec->>'delimiter', ',') NOT IN (',', ';', E'\t', '|') THEN
    RETURN false;
  END IF;
  RETURN true;
END
$fn$;

-- ---------------------------------------------------------------- tools
CREATE FUNCTION public.tfai_tool_account_register(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_ident text := regexp_replace(coalesce(p->>'identifier', ''), '[\s-]', '', 'g');
  v_masked text;
  v_id uuid;
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  PERFORM 1 FROM public.tfai_currency WHERE code = coalesce(p->>'currency', '');
  IF NOT FOUND THEN
    RAISE EXCEPTION 'E-CURRENCY' USING ERRCODE = 'TFA01';
  END IF;
  IF coalesce(p->>'kind', '') NOT IN ('BANK', 'CARD', 'OTHER_ASSET', 'OTHER_LIABILITY') THEN
    RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01';
  END IF;
  IF v_ident !~ '^[0-9A-Za-z]{1,34}$' THEN
    RAISE EXCEPTION 'E-INPUT-IDENTIFIER' USING ERRCODE = 'TFA01';
  END IF;
  v_masked := repeat('*', least(greatest(length(v_ident) - 4, 0), 12)) || right(v_ident, 4);  -- only this is stored
  INSERT INTO public.tfai_account (company_id, kind, currency, institution, display_name, masked_identifier, created_by)
  VALUES (public.tfai_ctx_company_id(), p->>'kind', p->>'currency', left(btrim(coalesce(p->>'institution', '')), 120),
          left(btrim(public.tfai_mask_digits(coalesce(p->>'display_name', ''))), 120), v_masked, public.tfai_ctx_user_id())
  RETURNING id INTO v_id;
  PERFORM public.tfai_audit('ACCOUNT_REGISTERED', 'account:' || v_id, jsonb_build_object('kind', p->>'kind'));
  RETURN jsonb_build_object('account_id', v_id, 'masked_identifier', v_masked);
END
$fn$;

CREATE FUNCTION public.tfai_tool_account_list(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('accounts', coalesce(jsonb_agg(jsonb_build_object('account_id', id, 'kind', kind,
           'currency', currency, 'institution', institution, 'display_name', display_name,
           'masked_identifier', masked_identifier, 'status', status) ORDER BY created_at), '[]'))
    FROM public.tfai_account
$fn$;

CREATE FUNCTION public.tfai_tool_mapping_create(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid;
  v_spec jsonb := p -> 'spec';
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  IF NOT public.tfai_mapping_valid(coalesce(p->>'kind', ''), v_spec) THEN
    RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01';
  END IF;
  INSERT INTO public.tfai_csv_mapping (company_id, kind, spec, spec_sha256, created_by)
  VALUES (public.tfai_ctx_company_id(), p->>'kind', v_spec, encode(sha256(convert_to(v_spec::text, 'UTF8')), 'hex'),
          public.tfai_ctx_user_id())
  RETURNING id INTO v_id;
  RETURN jsonb_build_object('mapping_id', v_id);
END
$fn$;

CREATE FUNCTION public.tfai_tool_statement_import(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  src record;
  acct record;
  map record;
  spec jsonb;
  v_lines text[];
  v_header text[];
  v_f text[];
  col jsonb := '{}'::jsonb;
  v_start date;
  v_end date;
  v_open bigint;
  v_close bigint;
  v_sum numeric := 0;
  v_sid uuid;
  v_delim text;
  v_dec text;
  i int;
  n int := 0;
  v_raw text;
  v_amt bigint;
  v_side text;
  v_cur text;
  v_state text;
  v_functional text := 'CAD';  -- B-06 company profile supplies the functional currency
  d date[] := '{}';
  e text[] := '{}';
  a bigint[] := '{}';
  c text[] := '{}';
  ds text[] := '{}';
  rf text[] := '{}';
  occ jsonb := '{}'::jsonb;
  v_key text;
  v_dup uuid;
  r record;
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  SELECT s.*, t.body INTO src FROM public.tfai_source_record s
    LEFT JOIN public.tfai_source_text t ON t.company_id = s.company_id AND t.sha256 = s.extracted_text_sha256
   WHERE s.id = public.tfai_uuid(p->>'source_id') FOR UPDATE OF s;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO acct FROM public.tfai_account WHERE id = public.tfai_uuid(p->>'account_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO map FROM public.tfai_csv_mapping WHERE id = public.tfai_uuid(p->>'mapping_id') AND kind = 'STATEMENT';
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF src.processing_state <> 'EXTRACTED' OR src.body IS NULL THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';  -- re-import or no text: refused
  END IF;
  BEGIN
    v_start := (p->>'period_start')::date;
    v_end := (p->>'period_end')::date;
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION 'E-INPUT-PERIOD' USING ERRCODE = 'TFA01';
  END;
  IF v_start IS NULL OR v_end IS NULL OR v_start > v_end THEN
    RAISE EXCEPTION 'E-INPUT-PERIOD' USING ERRCODE = 'TFA01';
  END IF;
  v_open := public.tfai_parse_minor(p->>'opening', acct.currency);
  v_close := public.tfai_parse_minor(p->>'closing', acct.currency);
  spec := map.spec;
  v_delim := coalesce(spec->>'delimiter', ',');
  v_dec := coalesce(spec->>'decimal_separator', '.');
  v_lines := regexp_split_to_array(regexp_replace(src.body, E'\r\n?', E'\n', 'g'), E'\n');
  v_header := public.tfai_csv_fields(v_lines[1], v_delim);
  FOR i IN 1 .. cardinality(v_header) LOOP
    col := col || jsonb_build_object(lower(btrim(v_header[i])), i);
  END LOOP;
  FOR r IN SELECT key, value FROM jsonb_each_text(spec) WHERE key LIKE '%\_column' LOOP
    IF NOT col ? lower(btrim(r.value)) THEN
      RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01';
    END IF;
  END LOOP;
  -- pass 1: parse every line and the balance; nothing is stored on any error
  FOR i IN 2 .. cardinality(v_lines) LOOP
    CONTINUE WHEN btrim(v_lines[i]) = '';
    v_f := public.tfai_csv_fields(v_lines[i], v_delim);
    IF cardinality(v_f) < cardinality(v_header) THEN
      RAISE EXCEPTION 'E-MAP-INVALID' USING ERRCODE = 'TFA01';
    END IF;
    v_cur := CASE WHEN spec ? 'currency_column' THEN upper(btrim(v_f[(col->>lower(spec->>'currency_column'))::int]))
                  ELSE acct.currency END;
    IF v_cur <> acct.currency THEN
      PERFORM 1 FROM public.tfai_currency WHERE code = v_cur;
      IF FOUND THEN RAISE EXCEPTION 'E-CURRENCY-MIX' USING ERRCODE = 'TFA01'; END IF;
      RAISE EXCEPTION 'E-CURRENCY' USING ERRCODE = 'TFA01';
    END IF;
    IF spec ? 'amount_column' THEN
      v_raw := replace(btrim(v_f[(col->>lower(spec->>'amount_column'))::int]), v_dec, '.');
      v_amt := public.tfai_parse_minor(v_raw, v_cur);
      v_side := CASE WHEN (v_amt >= 0) = (spec->>'positive_is' = 'CREDIT') THEN 'CREDIT' ELSE 'DEBIT' END;
      v_amt := abs(v_amt);
    ELSE
      v_raw := btrim(v_f[(col->>lower(spec->>'credit_column'))::int]);
      v_side := 'CREDIT';
      IF v_raw = '' THEN
        v_raw := btrim(v_f[(col->>lower(spec->>'debit_column'))::int]);
        v_side := 'DEBIT';
      END IF;
      v_amt := abs(public.tfai_parse_minor(replace(v_raw, v_dec, '.'), v_cur));
    END IF;
    CONTINUE WHEN v_amt = 0;
    d := d || public.tfai_parse_date(v_f[(col->>lower(spec->>'date_column'))::int], spec->>'date_format');
    e := e || public.tfai_effect_for(acct.kind, v_side);
    a := a || v_amt;
    c := c || v_cur;
    ds := ds || left(public.tfai_mask_digits(btrim(v_f[(col->>lower(spec->>'description_column'))::int])), 500);
    rf := rf || CASE WHEN spec ? 'external_ref_column'
                     THEN left(public.tfai_mask_digits(btrim(v_f[(col->>lower(spec->>'external_ref_column'))::int])), 120)
                     ELSE '' END;
    v_sum := v_sum + CASE e[cardinality(e)] WHEN 'INCREASE' THEN v_amt ELSE -v_amt END;
    IF abs(v_sum) > 1000000000000000 OR abs(v_open + v_sum) > 1000000000000000 THEN
      RAISE EXCEPTION 'E-AMT-RANGE' USING ERRCODE = 'TFA01';
    END IF;
  END LOOP;
  v_state := CASE WHEN v_open + v_sum = v_close THEN 'BALANCED' ELSE 'BALANCE_FAILED' END;
  INSERT INTO public.tfai_statement (company_id, account_id, source_id, mapping_id, period_start, period_end,
                                     opening_minor, closing_minor, computed_closing_minor, currency, balance_state,
                                     imported_by)
  VALUES (v_cid, acct.id, src.id, map.id, v_start, v_end, v_open, v_close, (v_open + v_sum)::bigint, acct.currency,
          v_state, public.tfai_ctx_user_id())
  RETURNING id INTO v_sid;
  -- pass 2: lines; an exact duplicate of a line in another statement of this account (same content,
  -- same occurrence) is linked to it and never counted twice by events or proposals (FC-03.05)
  FOR i IN 1 .. cardinality(a) LOOP
    v_key := d[i] || '|' || e[i] || '|' || a[i] || '|' || c[i] || '|' || ds[i] || '|' || rf[i];
    occ := occ || jsonb_build_object(v_key, coalesce((occ->>v_key)::int, 0) + 1);
    SELECT l.id INTO v_dup FROM public.tfai_txn_line l JOIN public.tfai_statement s
        ON s.company_id = l.company_id AND s.id = l.statement_id
     WHERE l.account_id = acct.id AND l.statement_id <> v_sid AND l.duplicate_of_id IS NULL
       AND l.posted_on = d[i] AND l.effect = e[i] AND l.amount_minor = a[i] AND l.currency = c[i]
       AND l.description = ds[i] AND l.external_ref = rf[i]
     ORDER BY s.imported_at, s.id, l.line_no OFFSET (occ->>v_key)::int - 1 LIMIT 1;
    IF NOT FOUND THEN v_dup := NULL; END IF;
    INSERT INTO public.tfai_txn_line (company_id, statement_id, account_id, source_id, line_no, posted_on, effect,
                                      amount_minor, currency, description, external_ref, duplicate_of_id)
    VALUES (v_cid, v_sid, acct.id, src.id, i, d[i], e[i], a[i], c[i], ds[i], rf[i], v_dup);
    n := n + 1;
  END LOOP;
  IF v_state = 'BALANCE_FAILED' THEN
    PERFORM public.tfai_exc_raise_system('BALANCE_FAILED', 'HIGH', 'STATEMENT', v_sid,
      jsonb_build_object('computed_closing_minor', v_open + v_sum, 'closing_minor', v_close));
  END IF;
  IF acct.currency <> v_functional THEN  -- FC-03.08: no functional-currency value without settlement evidence
    FOR r IN SELECT id FROM public.tfai_txn_line WHERE statement_id = v_sid AND duplicate_of_id IS NULL LOOP
      PERFORM public.tfai_exc_raise_system('FX_UNSUPPORTED', 'MEDIUM', 'TXN_LINE', r.id,
                                           jsonb_build_object('currency', acct.currency));
    END LOOP;
  END IF;
  PERFORM public.tfai_source_system_transition(src.id, 'PROCESSED', src.state_version, 'statement imported');
  PERFORM public.tfai_audit('STATEMENT_IMPORTED', 'statement:' || v_sid,
    jsonb_build_object('source_id', src.id, 'account_id', acct.id, 'lines', n, 'balance_state', v_state));
  RETURN jsonb_build_object('statement_id', v_sid, 'balance_state', v_state, 'computed_closing_minor', v_open + v_sum,
                            'lines', n);
END
$fn$;

CREATE FUNCTION public.tfai_line_json(l public.tfai_txn_line) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('line_id', l.id, 'statement_id', l.statement_id, 'account_id', l.account_id,
           'line_no', l.line_no, 'posted_on', l.posted_on, 'effect', l.effect, 'amount_minor', l.amount_minor,
           'currency', l.currency, 'description', l.description, 'external_ref', l.external_ref,
           'match_state', l.match_state, 'economic_event_id', l.economic_event_id, 'duplicate_of_id', l.duplicate_of_id)
$fn$;

CREATE FUNCTION public.tfai_tool_statement_get(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s record;
BEGIN
  SELECT * INTO s FROM public.tfai_statement WHERE id = public.tfai_uuid(p->>'statement_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  RETURN jsonb_build_object('statement_id', s.id, 'account_id', s.account_id, 'source_id', s.source_id,
    'period_start', s.period_start, 'period_end', s.period_end, 'opening_minor', s.opening_minor,
    'closing_minor', s.closing_minor, 'computed_closing_minor', s.computed_closing_minor, 'currency', s.currency,
    'balance_state', s.balance_state,
    'lines', (SELECT coalesce(jsonb_agg(public.tfai_line_json(l) ORDER BY l.line_no), '[]')
                FROM public.tfai_txn_line l WHERE l.statement_id = s.id));
END
$fn$;

CREATE FUNCTION public.tfai_tool_transaction_list(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('lines', coalesce(jsonb_agg(public.tfai_line_json(l) ORDER BY l.posted_on, l.line_no), '[]'))
    FROM (SELECT * FROM public.tfai_txn_line
           WHERE duplicate_of_id IS NULL AND (p->>'state' IS NULL OR match_state = p->>'state')
             AND (p->>'account_id' IS NULL OR account_id = public.tfai_uuid(p->>'account_id'))
           ORDER BY posted_on DESC, line_no LIMIT 1000) l
$fn$;

CREATE FUNCTION public.tfai_tool_manual_record_create(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid;
  v_sup uuid := public.tfai_uuid(p->>'supersedes_id');
  v_date date;
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  PERFORM 1 FROM public.tfai_source_record WHERE id = public.tfai_uuid(p->>'source_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF p->>'supersedes_id' IS NOT NULL THEN
    PERFORM 1 FROM public.tfai_manual_record WHERE id = v_sup;
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
    PERFORM 1 FROM public.tfai_manual_record WHERE supersedes_id = v_sup;
    IF FOUND THEN RAISE EXCEPTION 'E-CONFLICT' USING ERRCODE = 'TFA01'; END IF;  -- superseded at most once
  END IF;
  BEGIN
    v_date := (p->>'date')::date;
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION 'E-INPUT-DATE' USING ERRCODE = 'TFA01';
  END;
  IF btrim(coalesce(p->>'description', '')) = '' THEN RAISE EXCEPTION 'E-INPUT-DESCRIPTION' USING ERRCODE = 'TFA01'; END IF;
  INSERT INTO public.tfai_manual_record (company_id, source_id, record_date, amount_minor, currency, description,
                                         supersedes_id, created_by)
  VALUES (public.tfai_ctx_company_id(), public.tfai_uuid(p->>'source_id'), v_date,
          abs(public.tfai_parse_minor(p->>'amount', coalesce(p->>'currency', ''))), p->>'currency',
          left(public.tfai_mask_digits(btrim(p->>'description')), 500), v_sup, public.tfai_ctx_user_id())
  RETURNING id INTO v_id;
  PERFORM public.tfai_audit('MANUAL_RECORD_CREATED', 'manual_record:' || v_id, jsonb_build_object('supersedes_id', v_sup));
  RETURN jsonb_build_object('manual_record_id', v_id);
END
$fn$;

-- member lookup: (amount, currency, date, ref) of a TXN_LINE or MANUAL_RECORD in this company
CREATE FUNCTION public.tfai_bank_member(p_type text, p_id uuid) RETURNS TABLE (amount bigint, currency text, on_date date,
                                                                            ref text, event_id uuid, duplicate boolean)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT amount_minor, currency, posted_on, external_ref, economic_event_id, duplicate_of_id IS NOT NULL
    FROM public.tfai_txn_line WHERE p_type = 'TXN_LINE' AND id = p_id
  UNION ALL
  SELECT amount_minor, currency, record_date, '', (SELECT event_id FROM public.tfai_event_member em
                                                    WHERE em.member_type = 'MANUAL_RECORD' AND em.member_id = m.id), false
    FROM public.tfai_manual_record m WHERE p_type = 'MANUAL_RECORD' AND id = p_id
$fn$;

CREATE FUNCTION public.tfai_tool_event_candidates(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  m record;
  v_id uuid := public.tfai_uuid(p->>'member_id');
BEGIN
  SELECT * INTO m FROM public.tfai_bank_member(coalesce(p->>'member_type', ''), v_id);
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  -- FC-03.05: same amount and currency, dates within 3 days, references equal when both present; unassigned
  RETURN jsonb_build_object('candidates', (SELECT coalesce(jsonb_agg(jsonb_build_array(x.t, x.id)), '[]') FROM (
    SELECT 'TXN_LINE' t, l.id FROM public.tfai_txn_line l
     WHERE l.id <> v_id AND l.duplicate_of_id IS NULL AND l.economic_event_id IS NULL AND l.amount_minor = m.amount
       AND l.currency = m.currency AND abs(l.posted_on - m.on_date) <= 3
       AND (l.external_ref = '' OR m.ref = '' OR l.external_ref = m.ref)
    UNION ALL
    SELECT 'MANUAL_RECORD', r.id FROM public.tfai_manual_record r
     WHERE r.id <> v_id AND r.amount_minor = m.amount AND r.currency = m.currency AND abs(r.record_date - m.on_date) <= 3
       AND NOT EXISTS (SELECT 1 FROM public.tfai_event_member em WHERE em.member_type = 'MANUAL_RECORD' AND em.member_id = r.id)
       AND NOT EXISTS (SELECT 1 FROM public.tfai_manual_record s WHERE s.supersedes_id = r.id)) x));
END
$fn$;

CREATE FUNCTION public.tfai_event_create(p_kind text, p_members jsonb) RETURNS uuid
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid := gen_random_uuid();
  x jsonb;
  m record;
  v_amount bigint;
  v_cur text;
  v_date date;
BEGIN
  IF jsonb_typeof(p_members) <> 'array' OR jsonb_array_length(p_members) = 0 THEN
    RAISE EXCEPTION 'E-INPUT-MEMBERS' USING ERRCODE = 'TFA01';
  END IF;
  FOR x IN SELECT * FROM jsonb_array_elements(p_members) LOOP
    IF jsonb_typeof(x) <> 'array' OR x->>0 NOT IN ('TXN_LINE', 'MANUAL_RECORD', 'SOURCE') THEN
      RAISE EXCEPTION 'E-INPUT-MEMBERS' USING ERRCODE = 'TFA01';
    END IF;
    IF x->>0 = 'SOURCE' THEN
      PERFORM 1 FROM public.tfai_source_record WHERE id = public.tfai_uuid(x->>1);
      IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
      CONTINUE;
    END IF;
    SELECT * INTO m FROM public.tfai_bank_member(x->>0, public.tfai_uuid(x->>1));
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
    IF m.duplicate OR m.event_id IS NOT NULL THEN RAISE EXCEPTION 'E-CONFLICT' USING ERRCODE = 'TFA01'; END IF;
    IF v_amount IS NULL THEN v_amount := m.amount; v_cur := m.currency; v_date := m.on_date; END IF;
  END LOOP;
  IF v_amount IS NULL THEN RAISE EXCEPTION 'E-INPUT-MEMBERS' USING ERRCODE = 'TFA01'; END IF;
  INSERT INTO public.tfai_economic_event (company_id, id, kind, amount_minor, currency, event_date, confirmed_by)
  VALUES (public.tfai_ctx_company_id(), v_id, p_kind, v_amount, v_cur, v_date, public.tfai_ctx_user_id());
  BEGIN
    FOR x IN SELECT * FROM jsonb_array_elements(p_members) LOOP
      INSERT INTO public.tfai_event_member (company_id, event_id, member_type, member_id, added_by)
      VALUES (public.tfai_ctx_company_id(), v_id, x->>0, (x->>1)::uuid, public.tfai_ctx_user_id());
      IF x->>0 = 'TXN_LINE' THEN
        UPDATE public.tfai_txn_line SET economic_event_id = v_id WHERE id = (x->>1)::uuid;
      END IF;
    END LOOP;
  EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'E-CONFLICT' USING ERRCODE = 'TFA01';  -- a member belongs to one event
  END;
  PERFORM public.tfai_audit('EVENT_CONFIRMED', 'event:' || v_id, jsonb_build_object('kind', p_kind, 'members', p_members));
  RETURN v_id;
END
$fn$;

CREATE FUNCTION public.tfai_tool_event_confirm(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  IF coalesce(p->>'kind', '') NOT IN ('EXPENSE', 'REVENUE', 'ASSET', 'UNRESOLVED') THEN
    RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01';  -- transfers only through transfer_pair
  END IF;
  RETURN jsonb_build_object('event_id', public.tfai_event_create(p->>'kind', p->'members'));
END
$fn$;

CREATE FUNCTION public.tfai_tool_transfer_pair(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  l1 record;
  l2 record;
  k1 text;
  k2 text;
  out1 boolean;
  out2 boolean;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  SELECT l.*, a.kind AS acct_kind INTO l1 FROM public.tfai_txn_line l JOIN public.tfai_account a
      ON a.company_id = l.company_id AND a.id = l.account_id WHERE l.id = public.tfai_uuid(p->>'line_a');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  SELECT l.*, a.kind AS acct_kind INTO l2 FROM public.tfai_txn_line l JOIN public.tfai_account a
      ON a.company_id = l.company_id AND a.id = l.account_id WHERE l.id = public.tfai_uuid(p->>'line_b');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  -- one outflow and one inflow between two own accounts, same amount and currency (FC-03.06)
  out1 := (l1.acct_kind IN ('BANK', 'OTHER_ASSET')) = (l1.effect = 'DECREASE');
  out2 := (l2.acct_kind IN ('BANK', 'OTHER_ASSET')) = (l2.effect = 'DECREASE');
  IF l1.id = l2.id OR l1.account_id = l2.account_id OR l1.amount_minor <> l2.amount_minor
     OR l1.currency <> l2.currency OR out1 = out2 THEN
    RAISE EXCEPTION 'E-INPUT-TRANSFER' USING ERRCODE = 'TFA01';
  END IF;
  RETURN jsonb_build_object('event_id', public.tfai_event_create(
    CASE WHEN 'CARD' IN (l1.acct_kind, l2.acct_kind) THEN 'CARD_SETTLEMENT' ELSE 'TRANSFER' END,
    jsonb_build_array(jsonb_build_array('TXN_LINE', l1.id), jsonb_build_array('TXN_LINE', l2.id))));
END
$fn$;

CREATE FUNCTION public.tfai_tool_match_create(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  lt text := coalesce(p->>'left_type', '');
  rt text := coalesce(p->>'right_type', '');
  lid uuid := public.tfai_uuid(p->>'left_id');
  rid uuid := public.tfai_uuid(p->>'right_id');
  lm record;
  rm record;
  v_diff bigint;
  v_state text;
  v_id uuid;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  IF lt NOT IN ('TXN_LINE', 'MANUAL_RECORD') OR rt NOT IN ('TXN_LINE', 'MANUAL_RECORD') OR (lt, lid) = (rt, rid) THEN
    RAISE EXCEPTION 'E-INPUT-MEMBERS' USING ERRCODE = 'TFA01';
  END IF;
  SELECT * INTO lm FROM public.tfai_bank_member(lt, lid);
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO rm FROM public.tfai_bank_member(rt, rid);
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF lm.currency <> rm.currency THEN RAISE EXCEPTION 'E-CURRENCY-MIX' USING ERRCODE = 'TFA01'; END IF;
  v_diff := lm.amount - rm.amount;
  v_state := CASE WHEN v_diff = 0 THEN 'MATCHED' ELSE 'UNRESOLVED' END;
  INSERT INTO public.tfai_manual_match (company_id, left_type, left_id, right_type, right_id, currency, difference_minor,
                                        state, created_by)
  VALUES (public.tfai_ctx_company_id(), lt, lid, rt, rid, lm.currency, v_diff, v_state, public.tfai_ctx_user_id())
  RETURNING id INTO v_id;
  UPDATE public.tfai_txn_line SET match_state = v_state
   WHERE id IN (CASE WHEN lt = 'TXN_LINE' THEN lid END, CASE WHEN rt = 'TXN_LINE' THEN rid END);
  IF v_diff <> 0 THEN
    PERFORM public.tfai_exc_raise_system('MATCH_DIFFERENCE', 'MEDIUM', 'MATCH', v_id,
                                         jsonb_build_object('difference_minor', v_diff, 'currency', lm.currency));
  END IF;
  PERFORM public.tfai_audit('MATCH_CREATED', 'match:' || v_id, jsonb_build_object('difference_minor', v_diff, 'state', v_state));
  RETURN jsonb_build_object('match_id', v_id, 'difference_minor', v_diff, 'state', v_state);
END
$fn$;

CREATE FUNCTION public.tfai_tool_match_resolve(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  mm record;
  v_reason text := btrim(coalesce(p->>'reason', ''));
  v_evidence text := btrim(coalesce(p->>'evidence', ''));
BEGIN
  PERFORM public.tfai_require('RESOLVE_MATCH_DIFFERENCE');
  SELECT * INTO mm FROM public.tfai_manual_match WHERE id = public.tfai_uuid(p->>'match_id') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF mm.state <> 'UNRESOLVED' THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  IF v_reason = '' THEN RAISE EXCEPTION 'E-INPUT-REASON' USING ERRCODE = 'TFA01'; END IF;
  IF v_evidence = '' THEN RAISE EXCEPTION 'E-INPUT-EVIDENCE' USING ERRCODE = 'TFA01'; END IF;
  UPDATE public.tfai_manual_match SET state = 'RESOLVED_DIFFERENCE', resolution_reason = left(v_reason, 2000),
         resolution_evidence = left(v_evidence, 2000), resolved_by = public.tfai_ctx_user_id() WHERE id = mm.id;
  UPDATE public.tfai_txn_line SET match_state = 'RESOLVED_DIFFERENCE'
   WHERE id IN (CASE WHEN mm.left_type = 'TXN_LINE' THEN mm.left_id END,
                CASE WHEN mm.right_type = 'TXN_LINE' THEN mm.right_id END);
  UPDATE public.tfai_exception SET status = 'RESOLVED', resolved_by_id = public.tfai_ctx_user_id(),
         resolution_reason = left(v_reason, 2000), resolution_evidence = left(v_evidence, 2000)
   WHERE subject_type = 'MATCH' AND subject_id = mm.id AND status = 'OPEN';
  PERFORM public.tfai_audit('MATCH_DIFFERENCE_RESOLVED', 'match:' || mm.id, jsonb_build_object('difference_minor', mm.difference_minor));
  RETURN jsonb_build_object('match_id', mm.id, 'state', 'RESOLVED_DIFFERENCE');
END
$fn$;

DO $do$
DECLARE f text;
BEGIN
  FOR f IN SELECT p.oid::regprocedure::text FROM pg_proc p
            WHERE p.pronamespace = 'public'::regnamespace AND p.proowner = 'tfai_svc'::regrole
              AND p.proname IN ('tfai_parse_minor', 'tfai_parse_date', 'tfai_csv_fields', 'tfai_effect_for',
                                'tfai_mapping_valid', 'tfai_line_json', 'tfai_bank_member', 'tfai_event_create',
                                'tfai_tool_account_register', 'tfai_tool_account_list', 'tfai_tool_mapping_create',
                                'tfai_tool_statement_import', 'tfai_tool_statement_get', 'tfai_tool_transaction_list',
                                'tfai_tool_manual_record_create', 'tfai_tool_event_candidates', 'tfai_tool_event_confirm',
                                'tfai_tool_transfer_pair', 'tfai_tool_match_create', 'tfai_tool_match_resolve') LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f);
  END LOOP;
END
$do$;
REVOKE ALL ON FUNCTION public.tfai_txn_line_transition(), public.tfai_manual_match_transition(),
  public.tfai_exception_banking_subject() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_txn_line_transition(), public.tfai_manual_match_transition(),
  public.tfai_exception_banking_subject() TO tfai_migrator;  -- CREATE TRIGGER needs it; revoked below
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- triggers are created by the table owner (tfai_migrator); their functions belong to tfai_svc
CREATE TRIGGER tfai_txn_line_transition BEFORE UPDATE ON public.tfai_txn_line
  FOR EACH ROW EXECUTE FUNCTION public.tfai_txn_line_transition();
CREATE TRIGGER tfai_manual_match_transition BEFORE UPDATE ON public.tfai_manual_match
  FOR EACH ROW EXECUTE FUNCTION public.tfai_manual_match_transition();
CREATE TRIGGER tfai_exception_banking_subject BEFORE INSERT ON public.tfai_exception
  FOR EACH ROW EXECUTE FUNCTION public.tfai_exception_banking_subject();
SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_txn_line_transition(), public.tfai_manual_match_transition(),
  public.tfai_exception_banking_subject() FROM tfai_migrator;
RESET ROLE;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, description) VALUES
  ('account_register', 'tfai_tool_account_register', 'DENY_ACCOUNT_REGISTER', NULL, NULL, false,
   'Register a bank, card or other account; only a masked identifier (last 4) is stored.'),
  ('account_list', 'tfai_tool_account_list', 'DENY_ACCOUNT_READ', NULL, NULL, true, 'List accounts.'),
  ('mapping_create', 'tfai_tool_mapping_create', 'DENY_MAPPING_CREATE', NULL, NULL, false,
   'Create an immutable CSV column mapping for statements.'),
  ('statement_import', 'tfai_tool_statement_import', 'DENY_STATEMENT_IMPORT', 'source', 'source_id', false,
   'Import a statement CSV source for an account with opening/closing balances; checks the balance.'),
  ('statement_get', 'tfai_tool_statement_get', 'DENY_STATEMENT_READ', 'statement', 'statement_id', true,
   'One statement with its lines.'),
  ('transaction_list', 'tfai_tool_transaction_list', 'DENY_TRANSACTION_READ', NULL, NULL, true,
   'Statement lines (duplicates excluded), optionally by match state or account.'),
  ('manual_record_create', 'tfai_tool_manual_record_create', 'DENY_MANUAL_RECORD', 'source', 'source_id', false,
   'Record a manual amount backed by an attachment source; a correction supersedes once.'),
  ('event_candidates', 'tfai_tool_event_candidates', 'DENY_EVENT_READ', NULL, NULL, true,
   'Suggest other lines/records that may be the same economic event (never merged automatically).'),
  ('event_confirm', 'tfai_tool_event_confirm', 'DENY_EVENT_CONFIRM', NULL, NULL, false,
   'Confirm one economic event from lines, manual records and sources.'),
  ('transfer_pair', 'tfai_tool_transfer_pair', 'DENY_TRANSFER_PAIR', NULL, NULL, false,
   'Pair two own-account lines as a TRANSFER or CARD_SETTLEMENT (never an expense).'),
  ('match_create', 'tfai_tool_match_create', 'DENY_MATCH_CREATE', NULL, NULL, false,
   'Manually match two items; a non-zero difference stays UNRESOLVED with an exception.'),
  ('match_resolve', 'tfai_tool_match_resolve', 'DENY_MATCH_RESOLVE', 'match', 'match_id', false,
   'Owner: resolve a match difference with reason and evidence (never MATCHED).');
