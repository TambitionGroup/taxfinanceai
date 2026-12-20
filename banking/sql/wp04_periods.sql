-- WP-04 increment A, K3: fiscal periods as data (FSD 1.0 Part B FU-5; Annex B §6 FU-5, §19 FU-16, §23 FU-20; TAX-002,
-- YIN-009; AT-057 in builder form; decision TFAI-DEC-R1B-001; build note D-1 to D-6).
--
--   public.tfai_fiscal_period  one row per fiscal period of a company: start, end, kind REGULAR, SHORT or SPECIAL,
--                              status OPEN, FINALIZED or WITHDRAWN, a reason (FIRST_YEAR, REGULAR, YEAR_END_CHANGE,
--                              SPECIAL), a label (FY<end date>) and the settings version it came from. Periods of a
--                              company never overlap: an exclusion constraint over (company, date range) of the rows that
--                              are not WITHDRAWN (btree_gist, schema tfai_gist). Companies keep independent year ends.
--   source of truth            the company settings (S04, WP-01, F-050 to F-056) stay the only place the user enters
--                              fiscal periods; when a settings version becomes ACCEPTED, a trigger derives the rows in
--                              the same transaction (build note D-1). A period is identified by its start date: a
--                              changed end, kind or status updates the row while it is OPEN; an OPEN period that the
--                              accepted settings no longer list is WITHDRAWN (kept, never deleted, product rule 5); a
--                              FINALIZED row never changes and never reopens (the settings already refuse a change to a
--                              FINALIZED period, E-PERIOD-FINALIZED; a FINALIZED row that the settings show OPEN stays
--                              FINALIZED and the acceptance result says so).
--   attribution                tfai_fiscal_period_at(company, date): the one period that contains the date, by the
--                              date of the fact, never by a folder or file name (TAX-002); none: NULL (the callers of
--                              increment B raise E-PERIOD-NONE as a local exception). tfai_fiscal_period_require gives the
--                              one period of a set of dates (E-PERIOD-NONE, E-CROSS-PERIOD); tfai_fiscal_period_writable
--                              refuses a date in a FINALIZED period (E-PERIOD-FINALIZED).
--   fiscal_period_list         new read tool: the periods of the selected company with their kind, reason, status and
--                              the settings version they came from.
--
-- Existing companies with ACCEPTED settings get their rows by this migration (backfill). Executed by tfai_migrator;
-- functions owned by tfai_svc. Nothing here deletes a row. Schema head 17.

-- ---------------------------------------------------------------------------- 1. btree_gist for the exclusion constraint
-- trusted extension (PostgreSQL 13+, available on Neon); its own schema, no other use
CREATE SCHEMA tfai_gist;
REVOKE ALL ON SCHEMA tfai_gist FROM PUBLIC;
CREATE EXTENSION btree_gist WITH SCHEMA tfai_gist;

-- ---------------------------------------------------------------------------- 2. table
CREATE TABLE public.tfai_fiscal_period (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  label text NOT NULL CHECK (label ~ '^FY[0-9]{4}-[0-9]{2}-[0-9]{2}$'),
  start_date date NOT NULL,
  end_date date NOT NULL,
  kind text NOT NULL CHECK (kind IN ('REGULAR', 'SHORT', 'SPECIAL')),
  status text NOT NULL CHECK (status IN ('OPEN', 'FINALIZED', 'WITHDRAWN')),
  reason text NOT NULL CHECK (reason IN ('FIRST_YEAR', 'REGULAR', 'YEAR_END_CHANGE', 'SPECIAL')),
  settings_version_no integer NOT NULL CHECK (settings_version_no > 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  finalized_at timestamptz,
  withdrawn_at timestamptz,
  PRIMARY KEY (company_id, id), UNIQUE (id),
  FOREIGN KEY (company_id, settings_version_no) REFERENCES public.tfai_settings_version (company_id, version_no),
  -- CRA: a tax year is at most 53 weeks (F-053); SPECIAL periods follow the same bound
  CHECK (start_date <= end_date AND end_date - start_date + 1 <= 371),
  CHECK (label = 'FY' || to_char(end_date, 'YYYY-MM-DD')),
  CHECK ((status = 'FINALIZED') = (finalized_at IS NOT NULL)),
  CHECK ((status = 'WITHDRAWN') = (withdrawn_at IS NOT NULL)),
  CONSTRAINT tfai_fiscal_period_no_overlap EXCLUDE USING gist
    (company_id WITH =, daterange(start_date, end_date, '[]') WITH &&) WHERE (status <> 'WITHDRAWN')
);
-- one live period per company and start date (the identity of a period across settings versions)
CREATE UNIQUE INDEX tfai_fiscal_period_start ON public.tfai_fiscal_period (company_id, start_date)
  WHERE status <> 'WITHDRAWN';

INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES ('tfai_fiscal_period', 'BUSINESS_HISTORY', NULL);

-- forced RLS: read and written only by the K3 definer functions; the runtime has no grant
ALTER TABLE public.tfai_fiscal_period ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_fiscal_period FORCE ROW LEVEL SECURITY;
CREATE POLICY tfai_fiscal_period_svc_all ON public.tfai_fiscal_period FOR ALL TO tfai_svc USING (true) WITH CHECK (true);
REVOKE ALL ON public.tfai_fiscal_period FROM PUBLIC;
GRANT SELECT, INSERT ON public.tfai_fiscal_period TO tfai_svc;
GRANT UPDATE (end_date, kind, status, reason, label, settings_version_no, updated_at, finalized_at, withdrawn_at)
  ON public.tfai_fiscal_period TO tfai_svc;
-- FU-33 (b) step 6: the reset executor clears every company table
GRANT DELETE ON public.tfai_fiscal_period TO tfai_bk_owner;

-- ---------------------------------------------------------------------------- 3. functions
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- identity fixed; FINALIZED and WITHDRAWN are final; end, kind and reason change only while OPEN; no delete except
-- the Owner's reset (tfai_reset_clearing)
CREATE FUNCTION public.tfai_fiscal_period_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF TG_OP = 'DELETE'
     OR ROW(NEW.company_id, NEW.id, NEW.start_date, NEW.created_at)
        IS DISTINCT FROM ROW(OLD.company_id, OLD.id, OLD.start_date, OLD.created_at)
     OR OLD.status IN ('FINALIZED', 'WITHDRAWN')
     OR (OLD.finalized_at IS NOT NULL AND NEW.finalized_at IS DISTINCT FROM OLD.finalized_at) THEN
    RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

-- the reason a period has the dates it has, from its kind and the period before it (build note D-2)
CREATE FUNCTION public.tfai_fiscal_period_reason(p_kind text, p_start date, p_end date, p_prev_end date)
RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE
    WHEN p_kind = 'SPECIAL' THEN 'SPECIAL'
    WHEN p_prev_end IS NULL AND p_kind = 'SHORT' THEN 'FIRST_YEAR'
    WHEN p_prev_end IS NOT NULL AND (p_kind = 'SHORT' OR to_char(p_end, 'MM-DD') <> to_char(p_prev_end, 'MM-DD'))
      THEN 'YEAR_END_CHANGE'
    ELSE 'REGULAR' END
$fn$;

-- Derives the company's period rows from one ACCEPTED settings content. Returns what it did.
CREATE FUNCTION public.tfai_fiscal_period_sync(p_company uuid, p_content jsonb, p_version integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  o jsonb;
  r public.tfai_fiscal_period;
  v_start date;
  v_end date;
  v_kind text;
  v_status text;
  v_reason text;
  v_prev date := NULL;
  v_starts date[] := '{}';
  v_out jsonb := jsonb_build_object('created', '[]'::jsonb, 'updated', '[]'::jsonb, 'withdrawn', '[]'::jsonb,
                                    'finalized', '[]'::jsonb, 'kept_finalized', '[]'::jsonb);
BEGIN
  FOR o IN SELECT x FROM jsonb_array_elements(coalesce(p_content->'fiscal'->'periods', '[]')) x
            WHERE x->>'F-052' IS NOT NULL AND x->>'F-053' IS NOT NULL LOOP
    v_starts := v_starts || (o->>'F-052')::date;
  END LOOP;
  -- 1. OPEN periods the settings no longer list (their start date) are withdrawn first, so a moved boundary never
  --    overlaps a live row for a moment
  FOR r IN SELECT * FROM public.tfai_fiscal_period
            WHERE company_id = p_company AND status = 'OPEN' AND NOT start_date = ANY (v_starts) ORDER BY start_date LOOP
    UPDATE public.tfai_fiscal_period SET status = 'WITHDRAWN', withdrawn_at = now(), updated_at = now()
     WHERE company_id = p_company AND id = r.id;
    v_out := jsonb_set(v_out, '{withdrawn}', v_out->'withdrawn' || to_jsonb(r.label));
  END LOOP;
  -- 2. the listed periods in date order (the settings keep them sorted and non-overlapping)
  FOR o IN SELECT x FROM jsonb_array_elements(coalesce(p_content->'fiscal'->'periods', '[]')) x
            WHERE x->>'F-052' IS NOT NULL AND x->>'F-053' IS NOT NULL ORDER BY (x->>'F-052')::date LOOP
    v_start := (o->>'F-052')::date;
    v_end := (o->>'F-053')::date;
    v_kind := coalesce(o->>'F-054', 'REGULAR');
    v_status := coalesce(o->>'F-056', 'OPEN');
    v_reason := public.tfai_fiscal_period_reason(v_kind, v_start, v_end, v_prev);
    SELECT * INTO r FROM public.tfai_fiscal_period
     WHERE company_id = p_company AND start_date = v_start AND status <> 'WITHDRAWN';
    IF NOT FOUND THEN
      INSERT INTO public.tfai_fiscal_period (company_id, label, start_date, end_date, kind, status, reason,
                                            settings_version_no, finalized_at)
      VALUES (p_company, 'FY' || to_char(v_end, 'YYYY-MM-DD'), v_start, v_end, v_kind, v_status, v_reason, p_version,
              CASE WHEN v_status = 'FINALIZED' THEN now() END)
      RETURNING * INTO r;
      v_out := jsonb_set(v_out, '{created}', v_out->'created' || to_jsonb(r.label));
    ELSIF r.status = 'FINALIZED' THEN
      IF (r.end_date, r.kind) IS DISTINCT FROM (v_end, v_kind) OR v_status <> 'FINALIZED' THEN
        v_out := jsonb_set(v_out, '{kept_finalized}', v_out->'kept_finalized' || to_jsonb(r.label));
      END IF;
      v_end := r.end_date;  -- the next period's reason follows the end that stands
    ELSIF (r.end_date, r.kind, r.reason) IS DISTINCT FROM (v_end, v_kind, v_reason) OR v_status = 'FINALIZED' THEN
      UPDATE public.tfai_fiscal_period
         SET end_date = v_end, kind = v_kind, reason = v_reason, label = 'FY' || to_char(v_end, 'YYYY-MM-DD'),
             settings_version_no = p_version, updated_at = now(),
             status = v_status, finalized_at = CASE WHEN v_status = 'FINALIZED' THEN now() END
       WHERE company_id = p_company AND id = r.id;
      IF v_status = 'FINALIZED' THEN
        v_out := jsonb_set(v_out, '{finalized}', v_out->'finalized' || to_jsonb('FY' || to_char(v_end, 'YYYY-MM-DD')));
      ELSE
        v_out := jsonb_set(v_out, '{updated}', v_out->'updated' || to_jsonb('FY' || to_char(v_end, 'YYYY-MM-DD')));
      END IF;
    END IF;
    v_prev := v_end;
  END LOOP;
  IF v_out->'created' <> '[]' OR v_out->'updated' <> '[]' OR v_out->'withdrawn' <> '[]' OR v_out->'finalized' <> '[]'
     OR v_out->'kept_finalized' <> '[]' THEN
    IF public.tfai_ctx_user_id() IS NOT NULL THEN  -- the migration backfill has no acting user
      PERFORM public.tfai_audit(p_company, public.tfai_ctx_user_id(), 'FISCAL_PERIODS_DERIVED', 'company:' || p_company,
                                v_out || jsonb_build_object('settings_version_no', p_version));
    END IF;
  END IF;
  RETURN v_out;
END
$fn$;

-- settings acceptance: the rows follow in the same transaction, whatever path accepted the version
CREATE FUNCTION public.tfai_fiscal_period_on_settings() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_fiscal_period_sync(NEW.company_id, NEW.content, NEW.version_no);
  RETURN NULL;
END
$fn$;

-- attribution: the one live period that contains the date (TAX-002: by the fact's own date, never a folder name)
CREATE FUNCTION public.tfai_fiscal_period_at(p_company uuid, p_date date) RETURNS public.tfai_fiscal_period
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT * FROM public.tfai_fiscal_period
   WHERE company_id = p_company AND status <> 'WITHDRAWN' AND p_date BETWEEN start_date AND end_date
$fn$;

-- a new or changed fact dated in a FINALIZED period is refused (FU-5)
CREATE FUNCTION public.tfai_fiscal_period_writable(p_company uuid, p_date date) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE r public.tfai_fiscal_period := public.tfai_fiscal_period_at(p_company, p_date);
BEGIN
  IF r.status = 'FINALIZED' THEN
    RAISE EXCEPTION 'E-PERIOD-FINALIZED' USING ERRCODE = 'TFA01',
      DETAIL = jsonb_build_object('period', r.label, 'date', p_date)::text;
  END IF;
END
$fn$;

-- the one period that all the given dates belong to (a proposal, a statement line set, a working paper): a date
-- outside every period is E-PERIOD-NONE, dates in two periods are E-CROSS-PERIOD (FU-5); the details name the dates
CREATE FUNCTION public.tfai_fiscal_period_require(p_company uuid, p_dates date[]) RETURNS public.tfai_fiscal_period
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  d date;
  r public.tfai_fiscal_period;
  v_first public.tfai_fiscal_period;
BEGIN
  IF p_dates IS NULL OR cardinality(p_dates) = 0 THEN
    RAISE EXCEPTION 'E-INPUT' USING ERRCODE = 'TFA01', DETAIL = '{"field": "dates"}';
  END IF;
  FOREACH d IN ARRAY p_dates LOOP
    r := public.tfai_fiscal_period_at(p_company, d);
    IF d IS NULL OR r.id IS NULL THEN
      RAISE EXCEPTION 'E-PERIOD-NONE' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('date', d)::text;
    END IF;
    IF v_first.id IS NULL THEN
      v_first := r;
    ELSIF r.id <> v_first.id THEN
      RAISE EXCEPTION 'E-CROSS-PERIOD' USING ERRCODE = 'TFA01',
        DETAIL = jsonb_build_object('periods', jsonb_build_array(v_first.label, r.label), 'date', d)::text;
    END IF;
  END LOOP;
  RETURN v_first;
END
$fn$;

CREATE FUNCTION public.tfai_fiscal_period_json(r public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('period_id', r.id, 'label', r.label, 'start', r.start_date, 'end', r.end_date,
                            'kind', r.kind, 'status', r.status, 'reason', r.reason,
                            'days', r.end_date - r.start_date + 1, 'settings_version_no', r.settings_version_no,
                            'finalized_at', r.finalized_at, 'withdrawn_at', r.withdrawn_at)
$fn$;

CREATE FUNCTION public.tfai_fiscal_period_list_do(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_all boolean := coalesce(p->>'include_withdrawn', 'false') = 'true';
  v_date date;
  v_at public.tfai_fiscal_period;
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  IF p ? 'include_withdrawn' AND jsonb_typeof(p->'include_withdrawn') <> 'boolean' THEN
    RAISE EXCEPTION 'E-INPUT' USING ERRCODE = 'TFA01', DETAIL = '{"field": "include_withdrawn"}';
  END IF;
  IF p ? 'date' THEN
    v_date := public.tfai_iso_date(p->>'date');
    IF v_date IS NULL THEN RAISE EXCEPTION 'E-INPUT' USING ERRCODE = 'TFA01', DETAIL = '{"field": "date"}'; END IF;
    v_at := public.tfai_fiscal_period_at(p_company, v_date);
  END IF;
  RETURN jsonb_build_object(
    'periods', coalesce((SELECT jsonb_agg(public.tfai_fiscal_period_json(f) ORDER BY f.start_date, f.created_at)
                           FROM public.tfai_fiscal_period f
                          WHERE f.company_id = p_company AND (v_all OR f.status <> 'WITHDRAWN')), '[]'::jsonb))
    || CASE WHEN p ? 'date' THEN jsonb_build_object('date', v_date, 'period_of_date',
                                   CASE WHEN v_at.id IS NULL THEN NULL ELSE public.tfai_fiscal_period_json(v_at) END)
            ELSE '{}'::jsonb END;
END
$fn$;

CREATE FUNCTION public.tfai_tool_fiscal_period_list(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
BEGIN
  IF v_cid IS NULL THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  RETURN public.tfai_fiscal_period_list_do(v_cid, p);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_fiscal_period_reason(text, date, date, date),
  public.tfai_fiscal_period_sync(uuid, jsonb, integer), public.tfai_fiscal_period_at(uuid, date),
  public.tfai_fiscal_period_writable(uuid, date), public.tfai_fiscal_period_require(uuid, date[]),
  public.tfai_fiscal_period_json(public.tfai_fiscal_period), public.tfai_fiscal_period_list_do(uuid, jsonb),
  public.tfai_tool_fiscal_period_list(jsonb) FROM PUBLIC;
-- the runtime login reaches the periods only through the tool (R1A2-REV-001: the definer helper it may execute
-- checks the verified call); attribution and the FINALIZED check are for the K3 definer functions, which run as tfai_svc
GRANT EXECUTE ON FUNCTION public.tfai_fiscal_period_list_do(uuid, jsonb), public.tfai_tool_fiscal_period_list(jsonb)
  TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

CREATE TRIGGER tfai_fiscal_period_guard BEFORE UPDATE ON public.tfai_fiscal_period
  FOR EACH ROW EXECUTE FUNCTION public.tfai_fiscal_period_guard();
CREATE TRIGGER tfai_fiscal_period_no_delete BEFORE DELETE ON public.tfai_fiscal_period
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_fiscal_period_guard();
CREATE TRIGGER tfai_fiscal_period_on_settings AFTER UPDATE OF state ON public.tfai_settings_version
  FOR EACH ROW WHEN (NEW.state = 'ACCEPTED' AND OLD.state IS DISTINCT FROM 'ACCEPTED')
  EXECUTE FUNCTION public.tfai_fiscal_period_on_settings();
CREATE TRIGGER tfai_fiscal_period_on_settings_insert AFTER INSERT ON public.tfai_settings_version
  FOR EACH ROW WHEN (NEW.state = 'ACCEPTED') EXECUTE FUNCTION public.tfai_fiscal_period_on_settings();

-- every trigger exists: no role executes the trigger functions directly
SET LOCAL ROLE tfai_svc;
REVOKE ALL ON FUNCTION public.tfai_fiscal_period_guard(), public.tfai_fiscal_period_on_settings() FROM PUBLIC;
RESET ROLE;

-- ---------------------------------------------------------------------------- 4. backfill
-- every company's ACCEPTED settings now (the R0 profile became settings version 1 in WP-01)
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE r record;
BEGIN
  FOR r IN SELECT company_id, content, version_no FROM public.tfai_settings_version WHERE state = 'ACCEPTED'
            ORDER BY company_id LOOP
    PERFORM public.tfai_fiscal_period_sync(r.company_id, r.content, r.version_no);
  END LOOP;
END
$do$;
RESET ROLE;

-- ---------------------------------------------------------------------------- 5. tool catalogue
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('fiscal_period_list', 'tfai_tool_fiscal_period_list', 'DENY_FISCAL_PERIOD_READ', NULL, NULL, true, NULL, false, true,
   '{date,include_withdrawn}',
   'The fiscal periods of the selected company (start, end, kind, status and why a period is short or changed), taken '
   || 'from its accepted settings; with a date, the one period that date belongs to.');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 17;
UPDATE public.tfai_instance SET schema_head = 17;

-- Install check (BDR §9): the class list covers exactly the release's public tables.
DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
