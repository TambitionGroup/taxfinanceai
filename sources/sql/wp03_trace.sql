-- WP-03 increment D2, K3 side: the figure trace store (FSD 1.0 Part B FU-32 items 1, 3, 4 and 5; NFR-021, DOC-005;
-- AT-074 R1a milestone; decision TFAI-DEC-R1A-002; build note D-24 to D-27).
--
--   public.tfai_figure_trace       one row per figure of an output: the output (in R1a the DRAFT workpaper export,
--                                  whose figures are its current lines' amounts), the figure and its value, and the
--                                  computation: COPY@1 (the figure is the amount of the one record it cites, so it is
--                                  recomputed from the trace alone) or ENTERED@1 (the user entered it, citing the
--                                  record as evidence, or as a marked assumption); the rule or rate used (rule_ref,
--                                  none in R1a: no rule pack exists before R2)
--   public.tfai_figure_trace_link  the records a figure cites: a source, a statement line, a manual record, a proposal,
--                                  an extracted value, or ASSUMPTION for a marked assumption
--   written by a trigger on every workpaper line insert, whatever writes the line; existing lines are backfilled.
--   The DRAFT workpaper export refuses with E-TRACE-MISSING (detail row = the line number) when a current line has no
--   trace, a trace without a link, a trace whose value or currency differs from the line, or a link to a record that
--   does not exist in the company; it prints a Trace section and returns the traces.
--   public.tfai_trace_chain        one query from a figure to each cited record, the extraction record and extracted
--                                  value, the statement line, the source with its SHA-256 and its custody copy (Drive
--                                  file, head revision and copy SHA-256): DOC-005 "extends to figure level"
--   figure_trace (READ)            that chain for one workpaper line of the selected company
-- The trace rows are derived from the lines and the records they cite; they are append-only and the Owner's reset
-- clears them with the company. Tables owned by tfai_migrator; functions owned by tfai_svc. Nothing here deletes a row.

-- ---------------------------------------------------------------------------- 1. tables
CREATE TABLE public.tfai_figure_trace (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL,
  output_kind text NOT NULL CHECK (output_kind IN ('WORKPAPER_LINE')),
  output_id uuid NOT NULL,
  figure text NOT NULL CHECK (figure IN ('amount_minor')),
  value_minor bigint NOT NULL,
  currency text NOT NULL REFERENCES public.tfai_currency (code),
  formula text NOT NULL CHECK (formula IN ('COPY@1', 'ENTERED@1')),
  rule_ref jsonb CHECK (rule_ref IS NULL OR jsonb_typeof(rule_ref) = 'object'),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, id),
  UNIQUE (company_id, output_kind, output_id, figure)
);

CREATE TABLE public.tfai_figure_trace_link (
  company_id uuid NOT NULL,
  trace_id uuid NOT NULL,
  link_no integer NOT NULL CHECK (link_no >= 1),
  link_kind text NOT NULL CHECK (link_kind IN ('SOURCE', 'TXN_LINE', 'MANUAL_RECORD', 'PROPOSAL', 'EXTRACTED_VALUE',
                                               'ASSUMPTION')),
  link_id uuid,
  PRIMARY KEY (company_id, trace_id, link_no),
  FOREIGN KEY (company_id, trace_id) REFERENCES public.tfai_figure_trace (company_id, id),
  CHECK ((link_kind = 'ASSUMPTION') = (link_id IS NULL))
);

INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES
  ('tfai_figure_trace', 'BUSINESS_HISTORY', NULL),
  ('tfai_figure_trace_link', 'BUSINESS_HISTORY', NULL);

-- forced RLS: tenant tables read and written only by the K3 definer functions; the runtime has no grant
DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_figure_trace', 'tfai_figure_trace_link'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO tfai_svc USING (true) WITH CHECK (true)', t || '_svc_all', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
  END LOOP;
END
$do$;
GRANT SELECT, INSERT ON public.tfai_figure_trace, public.tfai_figure_trace_link TO tfai_svc;
-- FU-33 (b) step 6: the reset executor clears every company table
GRANT DELETE ON public.tfai_figure_trace, public.tfai_figure_trace_link TO tfai_bk_owner;

-- the chain reads custody bindings, statement lines, manual records, sources and proposals: K3 reads them since R0

-- ---------------------------------------------------------------------------- 2. functions
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the amount (minor units) a cited record carries in the line's currency, or NULL when it carries none: an extracted
-- amount value, a statement line (signed by its effect), a manual record. A source or a proposal carries no figure.
CREATE FUNCTION public.tfai_trace_amount(p_company uuid, p_kind text, p_id uuid, p_currency text) RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE p_kind
    WHEN 'EXTRACTED_VALUE' THEN (
      SELECT round(v.value::numeric * (10::numeric ^ c.exponent))::bigint
        FROM public.tfai_extracted_value v
        JOIN public.tfai_extraction_record r ON r.company_id = v.company_id AND r.id = v.record_id
        JOIN public.tfai_currency c ON c.code = r.currency
       WHERE v.company_id = p_company AND v.id = p_id AND v.present AND r.currency = p_currency
         AND v.value ~ '^-?[0-9]{1,15}(\.[0-9]{1,4})?$')
    WHEN 'TXN_LINE' THEN (
      SELECT CASE t.effect WHEN 'INCREASE' THEN t.amount_minor ELSE -t.amount_minor END
        FROM public.tfai_txn_line t WHERE t.company_id = p_company AND t.id = p_id AND t.currency = p_currency)
    WHEN 'MANUAL_RECORD' THEN (
      SELECT m.amount_minor FROM public.tfai_manual_record m
       WHERE m.company_id = p_company AND m.id = p_id AND m.currency = p_currency)
    END
$fn$;

-- the cited record exists in the company
CREATE FUNCTION public.tfai_trace_link_exists(p_company uuid, p_kind text, p_id uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE p_kind
    WHEN 'ASSUMPTION' THEN p_id IS NULL
    WHEN 'SOURCE' THEN EXISTS (SELECT 1 FROM public.tfai_source_record WHERE company_id = p_company AND id = p_id)
    WHEN 'TXN_LINE' THEN EXISTS (SELECT 1 FROM public.tfai_txn_line WHERE company_id = p_company AND id = p_id)
    WHEN 'MANUAL_RECORD' THEN EXISTS (SELECT 1 FROM public.tfai_manual_record WHERE company_id = p_company AND id = p_id)
    WHEN 'PROPOSAL' THEN EXISTS (SELECT 1 FROM public.tfai_proposal WHERE company_id = p_company AND id = p_id)
    WHEN 'EXTRACTED_VALUE' THEN EXISTS (SELECT 1 FROM public.tfai_extracted_value WHERE company_id = p_company
                                                                                    AND id = p_id)
    ELSE false END
$fn$;

-- the trace of one workpaper line, written once (FU-32 item 1)
CREATE FUNCTION public.tfai_trace_record(p_company uuid, p_line uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  l public.tfai_workpaper_line;
  v_id uuid;
  v_amt bigint;
BEGIN
  SELECT * INTO l FROM public.tfai_workpaper_line WHERE company_id = p_company AND id = p_line;
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT t.id INTO v_id FROM public.tfai_figure_trace t
   WHERE t.company_id = p_company AND t.output_kind = 'WORKPAPER_LINE' AND t.output_id = l.id
     AND t.figure = 'amount_minor';
  IF v_id IS NOT NULL THEN RETURN v_id; END IF;
  v_amt := public.tfai_trace_amount(p_company, l.source_type, l.source_id, l.currency);
  INSERT INTO public.tfai_figure_trace (company_id, id, output_kind, output_id, figure, value_minor, currency, formula)
  VALUES (p_company, gen_random_uuid(), 'WORKPAPER_LINE', l.id, 'amount_minor', l.amount_minor, l.currency,
          CASE WHEN l.source_id IS NOT NULL AND v_amt = l.amount_minor THEN 'COPY@1' ELSE 'ENTERED@1' END)
  RETURNING id INTO v_id;
  INSERT INTO public.tfai_figure_trace_link (company_id, trace_id, link_no, link_kind, link_id)
  VALUES (p_company, v_id, 1, coalesce(l.source_type, 'ASSUMPTION'), l.source_id);
  RETURN v_id;
END
$fn$;

CREATE FUNCTION public.tfai_trace_on_line() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_trace_record(NEW.company_id, NEW.id);
  RETURN NEW;
END
$fn$;

-- the first current line of a workpaper whose figure is not traced (FU-32 item 3), or NULL
CREATE FUNCTION public.tfai_trace_missing(p_company uuid, p_workpaper uuid) RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT l.line_no FROM public.tfai_workpaper_line l
    LEFT JOIN public.tfai_figure_trace t ON t.company_id = l.company_id AND t.output_kind = 'WORKPAPER_LINE'
                                         AND t.output_id = l.id AND t.figure = 'amount_minor'
   WHERE l.company_id = p_company AND l.workpaper_id = p_workpaper AND public.tfai_wp_current(l.id)
     AND (t.id IS NULL OR t.value_minor <> l.amount_minor OR t.currency <> l.currency
          OR NOT EXISTS (SELECT 1 FROM public.tfai_figure_trace_link k
                          WHERE k.company_id = t.company_id AND k.trace_id = t.id)
          OR EXISTS (SELECT 1 FROM public.tfai_figure_trace_link k
                      WHERE k.company_id = t.company_id AND k.trace_id = t.id
                        AND NOT public.tfai_trace_link_exists(p_company, k.link_kind, k.link_id)))
   ORDER BY l.line_no LIMIT 1
$fn$;

-- the traces of a workpaper's current lines: [{line_no, line_id, trace_id, figure, value_minor, currency, formula,
-- rule_ref, links[]}]
CREATE FUNCTION public.tfai_trace_json(p_company uuid, p_workpaper uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(jsonb_build_object(
           'line_no', l.line_no, 'line_id', l.id, 'trace_id', t.id, 'figure', t.figure, 'value_minor', t.value_minor,
           'currency', t.currency, 'formula', t.formula, 'rule_ref', t.rule_ref,
           'links', (SELECT coalesce(jsonb_agg(jsonb_build_object('kind', k.link_kind, 'id', k.link_id)
                                               ORDER BY k.link_no), '[]'::jsonb)
                       FROM public.tfai_figure_trace_link k WHERE k.company_id = t.company_id AND k.trace_id = t.id))
           ORDER BY l.line_no), '[]'::jsonb)
    FROM public.tfai_workpaper_line l
    JOIN public.tfai_figure_trace t ON t.company_id = l.company_id AND t.output_kind = 'WORKPAPER_LINE'
                                   AND t.output_id = l.id AND t.figure = 'amount_minor'
   WHERE l.company_id = p_company AND l.workpaper_id = p_workpaper AND public.tfai_wp_current(l.id)
$fn$;

-- the Trace section of the DRAFT export (the markdown counterpart of the XLSX "Trace" sheet of FU-32 item 2)
CREATE FUNCTION public.tfai_trace_md(p_company uuid, p_workpaper uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT E'\n## Trace\n\n'
         || coalesce(string_agg('- Line ' || (x->>'line_no') || ': ' || (x->>'figure') || ' ' || (x->>'value_minor')
                                || ' ' || (x->>'currency') || ' = ' || (x->>'formula') || ' of '
                                || (SELECT string_agg(CASE WHEN k->>'id' IS NULL THEN k->>'kind'
                                                           ELSE (k->>'kind') || ' ' || (k->>'id') END, ', ' ORDER BY o)
                                      FROM jsonb_array_elements(x->'links') WITH ORDINALITY q(k, o)),
                                E'\n' ORDER BY (x->>'line_no')::int), '- None') || E'\n'
    FROM jsonb_array_elements(public.tfai_trace_json(p_company, p_workpaper)) x
$fn$;

-- FU-32 item 4, DOC-005: one query from a figure to each record it cites and on to the source document: the extracted
-- value and its extraction record (method, copy revision read), the statement line, the source (SHA-256 of its bytes)
-- and its custody copy (Drive file, head revision, copy SHA-256)
CREATE FUNCTION public.tfai_trace_chain(p_company uuid, p_trace uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH t AS (
    SELECT * FROM public.tfai_figure_trace WHERE company_id = p_company AND id = p_trace
  ),
  k AS (
    SELECT k.*,
           -- the statement line a link reaches: itself, or the line a PARSER value was read from
           CASE k.link_kind WHEN 'TXN_LINE' THEN k.link_id
             WHEN 'EXTRACTED_VALUE' THEN (
               SELECT tl.id FROM public.tfai_extracted_value v
                 JOIN public.tfai_extraction_record r ON r.company_id = v.company_id AND r.id = v.record_id
                 JOIN public.tfai_txn_line tl ON tl.company_id = r.company_id AND tl.statement_id = r.statement_id
                                             AND v.key = 'line.' || tl.line_no || '.amount'
                WHERE v.company_id = p_company AND v.id = k.link_id AND r.method = 'PARSER') END AS txn_id
      FROM public.tfai_figure_trace_link k JOIN t ON k.company_id = t.company_id AND k.trace_id = t.id
  ),
  kv AS (
    SELECT k.*,
           -- the extracted value a link reaches: itself, or the PARSER value of its statement line
           CASE k.link_kind WHEN 'EXTRACTED_VALUE' THEN k.link_id
             ELSE (SELECT v.id FROM public.tfai_txn_line tl
                     JOIN public.tfai_extraction_record r ON r.company_id = tl.company_id
                                                         AND r.statement_id = tl.statement_id AND r.method = 'PARSER'
                                                         AND r.state = 'ACTIVE'
                     JOIN public.tfai_extracted_value v ON v.company_id = r.company_id AND v.record_id = r.id
                                                       AND v.key = 'line.' || tl.line_no || '.amount'
                    WHERE tl.company_id = p_company AND tl.id = k.txn_id
                    ORDER BY r.created_at DESC LIMIT 1) END AS value_id
      FROM k
  ),
  ks AS (
    SELECT kv.*, coalesce(
             CASE kv.link_kind WHEN 'SOURCE' THEN kv.link_id
               WHEN 'MANUAL_RECORD' THEN (SELECT m.source_id FROM public.tfai_manual_record m
                                           WHERE m.company_id = p_company AND m.id = kv.link_id) END,
             (SELECT r.source_id FROM public.tfai_extracted_value v
                JOIN public.tfai_extraction_record r ON r.company_id = v.company_id AND r.id = v.record_id
               WHERE v.company_id = p_company AND v.id = kv.value_id),
             (SELECT tl.source_id FROM public.tfai_txn_line tl WHERE tl.company_id = p_company AND tl.id = kv.txn_id))
             AS source_id
      FROM kv
  )
  SELECT jsonb_build_object(
    'trace', (SELECT jsonb_build_object('trace_id', t.id, 'output_kind', t.output_kind, 'output_id', t.output_id,
                                        'figure', t.figure, 'value_minor', t.value_minor, 'currency', t.currency,
                                        'formula', t.formula, 'rule_ref', t.rule_ref) FROM t),
    'output', (SELECT jsonb_build_object('workpaper_id', l.workpaper_id, 'line_no', l.line_no,
                                         'amount_minor', l.amount_minor, 'currency', l.currency,
                                         'current', public.tfai_wp_current(l.id))
                 FROM t JOIN public.tfai_workpaper_line l ON l.company_id = t.company_id AND l.id = t.output_id),
    'links', coalesce((SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
      'kind', ks.link_kind, 'id', ks.link_id,
      'amount_minor', public.tfai_trace_amount(p_company, ks.link_kind, ks.link_id, (SELECT currency FROM t)),
      'value', (SELECT jsonb_build_object('value_id', v.id, 'key', v.key, 'value', v.value, 'state', v.state,
                                          'locator', v.locator, 'record_id', r.id, 'method', r.method,
                                          'kind', r.kind, 'copy_revision', r.copy_revision)
                  FROM public.tfai_extracted_value v
                  JOIN public.tfai_extraction_record r ON r.company_id = v.company_id AND r.id = v.record_id
                 WHERE v.company_id = p_company AND v.id = ks.value_id),
      'statement_line', (SELECT jsonb_build_object('txn_line_id', tl.id, 'statement_id', tl.statement_id,
                                                   'line_no', tl.line_no, 'source_row', tl.source_row,
                                                   'posted_on', tl.posted_on)
                           FROM public.tfai_txn_line tl WHERE tl.company_id = p_company AND tl.id = ks.txn_id),
      'source', (SELECT jsonb_build_object('source_id', s.id, 'sha256', s.blob_sha256, 'media_type', s.media_type,
                                           'copy', (SELECT jsonb_build_object('copy_file_id', b.copy_file_id,
                                                                              'copy_head_revision', b.copy_head_revision,
                                                                              'copy_sha256', b.copy_sha256,
                                                                              'binding_no', b.binding_no)
                                                      FROM public.tfai_custody_binding b
                                                     WHERE b.company_id = s.company_id AND b.source_id = s.id
                                                     ORDER BY b.binding_no DESC LIMIT 1))
                   FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = ks.source_id)))
      ORDER BY ks.link_no) FROM ks), '[]'::jsonb))
$fn$;

-- figure_trace: the trace and chain of one workpaper line figure of the selected company
CREATE FUNCTION public.tfai_figure_trace_do(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_trace uuid;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.tfai_workpaper_line
                  WHERE company_id = p_company AND id = public.tfai_uuid(p->>'line_id')) THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  SELECT t.id INTO v_trace FROM public.tfai_figure_trace t
   WHERE t.company_id = p_company AND t.output_kind = 'WORKPAPER_LINE' AND t.output_id = public.tfai_uuid(p->>'line_id')
     AND t.figure = 'amount_minor';
  IF v_trace IS NULL THEN
    PERFORM public.tfai_refuse('E-TRACE-MISSING', jsonb_build_object('field', 'line_id'));
  END IF;
  RETURN public.tfai_trace_chain(p_company, v_trace);
END
$fn$;

CREATE FUNCTION public.tfai_tool_figure_trace(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
BEGIN
  IF v_cid IS NULL THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  RETURN public.tfai_figure_trace_do(v_cid, p);
END
$fn$;

-- traces are append-only; the Owner's reset clears them with the company
CREATE FUNCTION public.tfai_trace_immutable() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
END
$fn$;

-- ---------------------------------------------------------------------------- 3. the DRAFT workpaper export
-- refused with E-TRACE-MISSING when a current line is not traced; prints the Trace section; returns the traces
DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$  SELECT * INTO c FROM public.tfai_company WHERE id = w.company_id;$a$,
    $a$  SELECT * INTO c FROM public.tfai_company WHERE id = w.company_id;
  v_line := public.tfai_trace_missing(w.company_id, w.id);  -- WP-03 FU-32 item 3
  IF v_line IS NOT NULL THEN
    PERFORM public.tfai_refuse('E-TRACE-MISSING', jsonb_build_object('row', v_line));
  END IF;$a$,
    $a$  v_csv text;
BEGIN$a$,
    $a$  v_csv text;
  v_line integer;
BEGIN$a$,
    $a$    || public.tfai_dep_completion_md(w.company_id, w.id)  -- WP-03 FU-21$a$,
    $a$    || public.tfai_dep_completion_md(w.company_id, w.id)  -- WP-03 FU-21
    || public.tfai_trace_md(w.company_id, w.id)  -- WP-03 FU-32$a$,
    $a$                            'completion', public.tfai_dep_completion(w.company_id, 'WORKPAPER', w.id, 1));$a$,
    $a$                            'completion', public.tfai_dep_completion(w.company_id, 'WORKPAPER', w.id, 1),
                            'trace', public.tfai_trace_json(w.company_id, w.id));$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_tool_workpaper_export(jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 patch of tfai_tool_workpaper_export: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

REVOKE ALL ON FUNCTION public.tfai_trace_amount(uuid, text, uuid, text), public.tfai_trace_link_exists(uuid, text, uuid),
  public.tfai_trace_record(uuid, uuid), public.tfai_trace_missing(uuid, uuid), public.tfai_trace_json(uuid, uuid),
  public.tfai_trace_md(uuid, uuid), public.tfai_trace_chain(uuid, uuid), public.tfai_figure_trace_do(uuid, jsonb),
  public.tfai_tool_figure_trace(jsonb) FROM PUBLIC;
-- the runtime's entry point and the helpers its invoker functions call
GRANT EXECUTE ON FUNCTION public.tfai_trace_missing(uuid, uuid), public.tfai_trace_json(uuid, uuid),
  public.tfai_trace_md(uuid, uuid), public.tfai_figure_trace_do(uuid, jsonb), public.tfai_tool_figure_trace(jsonb)
  TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- ---------------------------------------------------------------------------- 4. triggers and backfill
CREATE TRIGGER tfai_figure_trace_append_only BEFORE UPDATE ON public.tfai_figure_trace
  FOR EACH ROW EXECUTE FUNCTION public.tfai_trace_immutable();
CREATE TRIGGER tfai_figure_trace_no_delete BEFORE DELETE ON public.tfai_figure_trace
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_trace_immutable();
CREATE TRIGGER tfai_figure_trace_link_append_only BEFORE UPDATE ON public.tfai_figure_trace_link
  FOR EACH ROW EXECUTE FUNCTION public.tfai_trace_immutable();
CREATE TRIGGER tfai_figure_trace_link_no_delete BEFORE DELETE ON public.tfai_figure_trace_link
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_trace_immutable();

-- every line that exists now gets its trace, from the records it cites as they are now
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE r record;
BEGIN
  FOR r IN SELECT company_id, id FROM public.tfai_workpaper_line ORDER BY company_id, workpaper_id, line_no LOOP
    PERFORM public.tfai_trace_record(r.company_id, r.id);
  END LOOP;
END
$do$;
RESET ROLE;

CREATE TRIGGER tfai_trace_workpaper_line AFTER INSERT ON public.tfai_workpaper_line
  FOR EACH ROW EXECUTE FUNCTION public.tfai_trace_on_line();

-- every trigger exists: no role executes the trigger functions directly
SET LOCAL ROLE tfai_svc;
REVOKE ALL ON FUNCTION public.tfai_trace_on_line(), public.tfai_trace_immutable() FROM PUBLIC;
RESET ROLE;

-- ---------------------------------------------------------------------------- 5. tool catalogue
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('figure_trace', 'tfai_tool_figure_trace', 'DENY_FIGURE_TRACE_READ', NULL, NULL, true, NULL, false, false,
   '{line_id}',
   'The trace of one workpaper line figure of the selected company: how the figure was obtained (copied from the record '
   || 'it cites, or entered by the user) and the chain from each cited record to the extracted value, the statement '
   || 'line, the source document with its SHA-256 and its custody copy revision.');

-- Install check (BDR §9): the class list covers exactly the release's public tables.
DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
