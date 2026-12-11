-- B-15 invoice delivery evidence (FSD 0.3 FC-06.01–06.05, §4.7, FD03-05) as Architecture H-1
-- tables and tool functions. The product never sends: members prepare a delivery by comparing the
-- artifact with the verified ledger invoice; only the Owner attests what happened outside the
-- product. Delivery state is independent of posting and payment state.
-- Executed by tfai_migrator; functions owned by tfai_svc; triggers created by the table owner.

-- FSD §5 "Prepare invoice delivery (register + compare)": Owner, CPA and User; not in a pending workspace
INSERT INTO public.tfai_authority (action, roles, pending_allowed) VALUES
  ('PREPARE_INVOICE_DELIVERY', '{OWNER,USER,CPA}', false);

CREATE TABLE public.tfai_invoice_of_record (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  ledger_identity text NOT NULL,
  invoice_number_norm text NOT NULL CHECK (invoice_number_norm <> '' AND length(invoice_number_norm) <= 60),
  proposal_id uuid NOT NULL,
  ledger_snapshot_id uuid NOT NULL,
  ledger_row_no integer NOT NULL,
  created_by bigint NOT NULL REFERENCES public.auth_user (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, id), UNIQUE (id),
  UNIQUE (company_id, ledger_identity, invoice_number_norm),   -- stable across re-designation of the ledger
  UNIQUE (company_id, proposal_id),                            -- invoice proposal 1─0..1 invoice of record
  FOREIGN KEY (company_id, proposal_id) REFERENCES public.tfai_proposal (company_id, id),
  FOREIGN KEY (company_id, ledger_snapshot_id, ledger_row_no) REFERENCES public.tfai_ledger_row (company_id, snapshot_id, row_no)
);
CREATE TABLE public.tfai_delivery_comparison (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  invoice_of_record_id uuid NOT NULL,
  artifact_source_id uuid NOT NULL,
  artifact_fields jsonb NOT NULL CHECK (jsonb_typeof(artifact_fields) = 'object'),
  ledger_fields jsonb NOT NULL CHECK (jsonb_typeof(ledger_fields) = 'object'),
  result text NOT NULL CHECK (result IN ('MATCH', 'MISMATCH')),
  mismatch_fields jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(mismatch_fields) = 'array'),
  compared_by bigint NOT NULL REFERENCES public.auth_user (id),
  compared_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, id), UNIQUE (id),
  FOREIGN KEY (company_id, invoice_of_record_id) REFERENCES public.tfai_invoice_of_record (company_id, id),
  FOREIGN KEY (company_id, artifact_source_id) REFERENCES public.tfai_source_record (company_id, id),
  CHECK ((result = 'MISMATCH') = (jsonb_array_length(mismatch_fields) > 0))
);
CREATE TABLE public.tfai_invoice_delivery (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  invoice_of_record_id uuid NOT NULL,
  comparison_id uuid NOT NULL,
  artifact_source_id uuid NOT NULL,
  state text NOT NULL CHECK (state IN ('PREPARED', 'SENT_OWNER_ATTESTED', 'DELIVERY_UNVERIFIED')),
  prepared_by bigint NOT NULL REFERENCES public.auth_user (id),
  prepared_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, id), UNIQUE (id),
  UNIQUE (company_id, invoice_of_record_id),
  UNIQUE (company_id, comparison_id),
  FOREIGN KEY (company_id, invoice_of_record_id) REFERENCES public.tfai_invoice_of_record (company_id, id),
  FOREIGN KEY (company_id, comparison_id) REFERENCES public.tfai_delivery_comparison (company_id, id),
  FOREIGN KEY (company_id, artifact_source_id) REFERENCES public.tfai_source_record (company_id, id)
);
CREATE TABLE public.tfai_delivery_attestation (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  delivery_id uuid NOT NULL,
  kind text NOT NULL CHECK (kind IN ('SENT', 'OUTCOME_UNKNOWN', 'EVIDENCE')),
  sent_at timestamptz,
  recipients_text text NOT NULL DEFAULT '' CHECK (length(recipients_text) <= 500),
  evidence_source_id uuid,
  actor_id bigint NOT NULL REFERENCES public.auth_user (id),
  at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, id), UNIQUE (id),
  FOREIGN KEY (company_id, delivery_id) REFERENCES public.tfai_invoice_delivery (company_id, id),
  FOREIGN KEY (company_id, evidence_source_id) REFERENCES public.tfai_source_record (company_id, id),
  CHECK ((kind = 'SENT') = (sent_at IS NOT NULL)),
  CHECK (kind <> 'SENT' OR recipients_text <> ''),
  CHECK ((kind = 'EVIDENCE') = (evidence_source_id IS NOT NULL))
);

-- ---------------------------------------------------------------- RLS and grants
DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_invoice_of_record', 'tfai_delivery_comparison', 'tfai_invoice_delivery',
                           'tfai_delivery_attestation'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO tfai_app USING (company_id = (SELECT public.tfai_ctx_company_id()))',
                   t || '_app_select', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
    EXECUTE format('GRANT SELECT, INSERT ON public.%I TO tfai_app', t);  -- no DELETE; UPDATE only below
  END LOOP;
  FOREACH t IN ARRAY ARRAY['tfai_invoice_of_record', 'tfai_delivery_comparison', 'tfai_invoice_delivery'] LOOP
    EXECUTE format('CREATE POLICY %I ON public.%I FOR INSERT TO tfai_app WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()))',
                   t || '_app_insert', t);
  END LOOP;
END
$do$;
-- R-T-OWNER: only the Owner records attestations and moves the delivery state
CREATE POLICY tfai_delivery_attestation_app_insert ON public.tfai_delivery_attestation FOR INSERT TO tfai_app
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND (SELECT public.tfai_ctx_role()) = 'OWNER'
              AND actor_id = (SELECT public.tfai_ctx_user_id()));
CREATE POLICY tfai_invoice_delivery_app_update ON public.tfai_invoice_delivery FOR UPDATE TO tfai_app
  USING (company_id = (SELECT public.tfai_ctx_company_id()) AND (SELECT public.tfai_ctx_role()) = 'OWNER')
  WITH CHECK (company_id = (SELECT public.tfai_ctx_company_id()) AND (SELECT public.tfai_ctx_role()) = 'OWNER');
GRANT UPDATE (state) ON public.tfai_invoice_delivery TO tfai_app;

INSERT INTO public.tfai_exception_subject VALUES ('INVOICE') ON CONFLICT DO NOTHING;
INSERT INTO public.tfai_evidence_ref_key VALUES ('proposal_id'), ('invoice_of_record_id'), ('delivery_id'),
  ('comparison_id') ON CONFLICT DO NOTHING;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- normalized invoice number: case-folded, all whitespace removed; NULL when empty
CREATE FUNCTION public.tfai_invoice_norm(p text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT nullif(upper(regexp_replace(coalesce(p, ''), '\s+', '', 'g')), '')
$fn$;

-- The invoice as the verified ledger recorded it: the rows of the proposal's MATCH readback (one
-- entry). Number, date, total and tax come from the ledger's invoice columns when present; the
-- date defaults to the entry date and the total to the entry's debits; the tax has no default.
CREATE FUNCTION public.tfai_invoice_ledger(p_proposal uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  b public.tfai_readback;
  v_rows int[];
  v_nums text[];
  v_dates date[];
  v_totals bigint[];
  v_taxes bigint[];
  v_first record;
  v_entry_date date;
  v_debits bigint;
  v_cur text;
BEGIN
  SELECT * INTO b FROM public.tfai_readback WHERE proposal_id = p_proposal AND result = 'MATCH'
   ORDER BY evaluated_at DESC LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  SELECT array_agg((x->>'row_no')::int) INTO v_rows FROM jsonb_array_elements(b.matched_rows) x;
  SELECT array_agg(DISTINCT public.tfai_invoice_norm(invoice_number)) FILTER (WHERE public.tfai_invoice_norm(invoice_number) IS NOT NULL),
         array_agg(DISTINCT invoice_date) FILTER (WHERE invoice_date IS NOT NULL),
         array_agg(DISTINCT invoice_total_minor) FILTER (WHERE invoice_total_minor IS NOT NULL),
         array_agg(DISTINCT invoice_tax_minor) FILTER (WHERE invoice_tax_minor IS NOT NULL),
         min(entry_date), sum(coalesce(debit_minor, 0)), min(currency)
    INTO v_nums, v_dates, v_totals, v_taxes, v_entry_date, v_debits, v_cur
    FROM public.tfai_ledger_row WHERE snapshot_id = b.snapshot_id AND row_no = ANY (v_rows);
  IF coalesce(cardinality(v_nums), 0) = 0 THEN RAISE EXCEPTION 'E-INVOICE-UNNUMBERED' USING ERRCODE = 'TFA01'; END IF;
  IF cardinality(v_nums) > 1 OR coalesce(cardinality(v_dates), 0) > 1 OR coalesce(cardinality(v_totals), 0) > 1
     OR coalesce(cardinality(v_taxes), 0) > 1 THEN
    RAISE EXCEPTION 'E-INVOICE-LEDGER-CONFLICT' USING ERRCODE = 'TFA01';
  END IF;
  IF coalesce(cardinality(v_taxes), 0) = 0 THEN RAISE EXCEPTION 'E-INVOICE-LEDGER-INCOMPLETE' USING ERRCODE = 'TFA01'; END IF;
  SELECT row_no, btrim(invoice_number) num INTO v_first FROM public.tfai_ledger_row
   WHERE snapshot_id = b.snapshot_id AND row_no = ANY (v_rows) AND public.tfai_invoice_norm(invoice_number) IS NOT NULL
   ORDER BY row_no LIMIT 1;
  RETURN jsonb_build_object('invoice_number', v_first.num, 'invoice_date', coalesce(v_dates[1], v_entry_date),
           'total_minor', coalesce(v_totals[1], v_debits), 'tax_minor', v_taxes[1], 'currency', v_cur,
           'invoice_number_norm', v_nums[1], 'ledger_identity', b.ledger_identity, 'snapshot_id', b.snapshot_id,
           'row_no', v_first.row_no);
END
$fn$;

-- the comparison fields of a ledger invoice (what a comparison stores and shows)
CREATE FUNCTION public.tfai_invoice_fields(p jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('invoice_number', p->'invoice_number', 'invoice_date', p->'invoice_date',
                            'total_minor', p->'total_minor', 'tax_minor', p->'tax_minor', 'currency', p->'currency')
$fn$;

-- MATCH: number (normalized), date, total and tax equal; the differing fields otherwise
CREATE FUNCTION public.tfai_invoice_diff(p_artifact jsonb, p_ledger jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(f ORDER BY o), '[]') FROM (VALUES
    (1, 'invoice_number', public.tfai_invoice_norm(p_artifact->>'invoice_number')
                            IS DISTINCT FROM public.tfai_invoice_norm(p_ledger->>'invoice_number')),
    (2, 'invoice_date', (p_artifact->'invoice_date') IS DISTINCT FROM (p_ledger->'invoice_date')),
    (3, 'total', (p_artifact->'total_minor') IS DISTINCT FROM (p_ledger->'total_minor')
                 OR (p_artifact->'currency') IS DISTINCT FROM (p_ledger->'currency')),
    (4, 'tax', (p_artifact->'tax_minor') IS DISTINCT FROM (p_ledger->'tax_minor'))) d(o, f, differs)
   WHERE differs
$fn$;

CREATE FUNCTION public.tfai_delivery_next(p_state text) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  -- the only actions a delivery offers; none sends or resends anything
  SELECT CASE p_state WHEN 'PREPARED' THEN '["delivery_attest:SENT", "delivery_attest:OUTCOME_UNKNOWN"]'::jsonb
                      WHEN 'DELIVERY_UNVERIFIED' THEN '["delivery_attest:EVIDENCE"]'::jsonb
                      ELSE '[]'::jsonb END
$fn$;

CREATE FUNCTION public.tfai_delivery_json(p_ior uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object(
    'invoice_of_record', jsonb_build_object('invoice_of_record_id', i.id, 'ledger_identity', i.ledger_identity,
       'invoice_number_norm', i.invoice_number_norm, 'proposal_id', i.proposal_id,
       'ledger_snapshot_id', i.ledger_snapshot_id, 'ledger_row_no', i.ledger_row_no, 'created_at', i.created_at),
    'delivery', (SELECT jsonb_build_object('delivery_id', d.id, 'state', d.state, 'comparison_id', d.comparison_id,
                   'artifact_source_id', d.artifact_source_id, 'prepared_by', d.prepared_by, 'prepared_at', d.prepared_at,
                   'next_actions', public.tfai_delivery_next(d.state))
                   FROM public.tfai_invoice_delivery d WHERE d.invoice_of_record_id = i.id))
    FROM public.tfai_invoice_of_record i WHERE i.id = p_ior
$fn$;

CREATE FUNCTION public.tfai_exc_once(p_code text, p_subject uuid, p_refs jsonb) RETURNS uuid
LANGUAGE sql
SET search_path = pg_catalog, pg_temp
AS $fn$
  -- one OPEN exception per (code, invoice, refs): a retried refusal does not flood the worklist
  SELECT coalesce(
    (SELECT id FROM public.tfai_exception WHERE subject_type = 'INVOICE' AND subject_id = p_subject AND code = p_code
        AND status = 'OPEN' AND evidence_refs = p_refs LIMIT 1),
    public.tfai_exc_raise_system(p_code, 'HIGH', 'INVOICE', p_subject, p_refs))
$fn$;

-- ---------------------------------------------------------------- tools
-- FC-06.01 register + FC-06.02 compare in one transaction: resolve (or create once) the invoice of
-- record from the verified ledger row, append the comparison, and on MATCH create the delivery
CREATE FUNCTION public.tfai_tool_delivery_prepare(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  pr public.tfai_proposal;
  ior public.tfai_invoice_of_record;
  src public.tfai_source_record;
  lf jsonb;
  af jsonb;
  diff jsonb;
  v_date date;
  v_num text;
  v_cmp uuid;
  v_del uuid;
  v_exc uuid;
  v_refs jsonb;
BEGIN
  PERFORM public.tfai_require('PREPARE_INVOICE_DELIVERY');
  SELECT * INTO pr FROM public.tfai_proposal WHERE id = public.tfai_uuid(p->>'proposal_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF pr.kind <> 'INVOICE' THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;
  IF pr.status NOT IN ('VERIFIED_POSTED', 'RECONCILED') THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  lf := public.tfai_invoice_ledger(pr.id);
  -- one invoice of record per (ledger identity, invoice number): serialize its resolution
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice:' || pr.company_id || ':' || (lf->>'ledger_identity')
                                                 || ':' || (lf->>'invoice_number_norm'), 0));
  SELECT * INTO ior FROM public.tfai_invoice_of_record
   WHERE ledger_identity = lf->>'ledger_identity' AND invoice_number_norm = lf->>'invoice_number_norm';
  IF FOUND AND (ior.proposal_id <> pr.id
                OR EXISTS (SELECT 1 FROM public.tfai_invoice_delivery WHERE invoice_of_record_id = ior.id)) THEN
    -- a different proposal for the same invoice, or any registration after a delivery exists:
    -- refused, and kept as a HIGH exception linked to both (the refusal is the tool result)
    v_refs := jsonb_build_object('proposal_id', pr.id, 'invoice_of_record_id', ior.id);
    v_exc := public.tfai_exc_once('POTENTIAL_REPEAT_DELIVERY', ior.id, v_refs);
    PERFORM public.tfai_audit('DELIVERY_PREPARE_REFUSED', 'proposal:' || pr.id,
                              v_refs || jsonb_build_object('code', 'E-DELIVERY-EXISTS', 'exception_id', v_exc));
    RETURN jsonb_build_object('ok', false, 'code', 'E-DELIVERY-EXISTS', 'invoice_of_record_id', ior.id,
                              'exception_id', v_exc);
  END IF;
  SELECT * INTO src FROM public.tfai_source_record WHERE id = public.tfai_uuid(p->>'artifact_source_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF src.kind <> 'INVOICE_ARTIFACT' THEN RAISE EXCEPTION 'E-INPUT-SOURCE-KIND' USING ERRCODE = 'TFA01'; END IF;
  v_num := left(btrim(coalesce(p->>'invoice_number', '')), 60);
  BEGIN
    v_date := (p->>'invoice_date')::date;
  EXCEPTION WHEN OTHERS THEN RAISE EXCEPTION 'E-INPUT-ARTIFACT' USING ERRCODE = 'TFA01';
  END;
  IF v_num = '' OR v_date IS NULL THEN RAISE EXCEPTION 'E-INPUT-ARTIFACT' USING ERRCODE = 'TFA01'; END IF;
  af := jsonb_build_object('invoice_number', v_num, 'invoice_date', v_date,
                           'total_minor', public.tfai_parse_minor(p->>'total', lf->>'currency'),
                           'tax_minor', public.tfai_parse_minor(p->>'tax', lf->>'currency'), 'currency', lf->>'currency');
  IF ior.id IS NULL THEN
    INSERT INTO public.tfai_invoice_of_record (company_id, ledger_identity, invoice_number_norm, proposal_id,
                                               ledger_snapshot_id, ledger_row_no, created_by)
    VALUES (pr.company_id, lf->>'ledger_identity', lf->>'invoice_number_norm', pr.id, (lf->>'snapshot_id')::uuid,
            (lf->>'row_no')::int, public.tfai_ctx_user_id())
    RETURNING * INTO ior;
    PERFORM public.tfai_audit('INVOICE_OF_RECORD_CREATED', 'proposal:' || pr.id,
                              jsonb_build_object('invoice_of_record_id', ior.id, 'ledger_identity', ior.ledger_identity));
  END IF;
  diff := public.tfai_invoice_diff(af, lf);
  INSERT INTO public.tfai_delivery_comparison (company_id, invoice_of_record_id, artifact_source_id, artifact_fields,
                                               ledger_fields, result, mismatch_fields, compared_by)
  VALUES (pr.company_id, ior.id, src.id, af, public.tfai_invoice_fields(lf),
          CASE WHEN jsonb_array_length(diff) = 0 THEN 'MATCH' ELSE 'MISMATCH' END, diff, public.tfai_ctx_user_id())
  RETURNING id INTO v_cmp;
  IF jsonb_array_length(diff) = 0 THEN
    INSERT INTO public.tfai_invoice_delivery (company_id, invoice_of_record_id, comparison_id, artifact_source_id, state,
                                              prepared_by)
    VALUES (pr.company_id, ior.id, v_cmp, src.id, 'PREPARED', public.tfai_ctx_user_id())
    RETURNING id INTO v_del;
    PERFORM public.tfai_audit('DELIVERY_PREPARED', 'invoice:' || ior.id, jsonb_build_object('delivery_id', v_del,
                              'comparison_id', v_cmp));
  ELSE
    v_exc := public.tfai_exc_raise_system('INVOICE_ARTIFACT_MISMATCH', 'HIGH', 'INVOICE', ior.id,
                                          jsonb_build_object('comparison_id', v_cmp, 'fields', diff));
    PERFORM public.tfai_audit('DELIVERY_COMPARISON_MISMATCH', 'invoice:' || ior.id,
                              jsonb_build_object('comparison_id', v_cmp, 'fields', diff));
  END IF;
  RETURN jsonb_build_object('result', CASE WHEN v_del IS NULL THEN 'MISMATCH' ELSE 'MATCH' END, 'mismatch_fields', diff,
                            'comparison_id', v_cmp, 'exception_id', v_exc) || public.tfai_delivery_json(ior.id);
END
$fn$;

-- FC-06.03 / 06.04 / 06.05 Owner attestation of what happened outside the product
CREATE FUNCTION public.tfai_tool_delivery_attest(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  d public.tfai_invoice_delivery;
  v_kind text := coalesce(p->>'kind', '');
  v_at timestamptz;
  v_rcpt text := left(btrim(coalesce(p->>'recipients', '')), 500);
  v_ev uuid;
  v_att uuid;
  v_dup boolean;
  v_next text;
BEGIN
  PERFORM public.tfai_require('RECORD_INVOICE_SEND');
  SELECT * INTO d FROM public.tfai_invoice_delivery WHERE id = public.tfai_uuid(p->>'delivery_id') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF v_kind NOT IN ('SENT', 'OUTCOME_UNKNOWN', 'EVIDENCE') THEN RAISE EXCEPTION 'E-INPUT-KIND' USING ERRCODE = 'TFA01'; END IF;
  IF v_kind = 'SENT' THEN
    BEGIN
      v_at := (p->>'sent_at')::timestamptz;
    EXCEPTION WHEN OTHERS THEN RAISE EXCEPTION 'E-INPUT-ATTESTATION' USING ERRCODE = 'TFA01';
    END;
    IF v_at IS NULL OR v_at > now() + interval '5 minutes' OR v_rcpt = '' THEN
      RAISE EXCEPTION 'E-INPUT-ATTESTATION' USING ERRCODE = 'TFA01';
    END IF;
  ELSIF v_kind = 'EVIDENCE' THEN
    v_ev := public.tfai_uuid(p->>'evidence_source_id');
    PERFORM 1 FROM public.tfai_source_record WHERE id = v_ev;
    IF v_ev IS NULL OR NOT FOUND THEN RAISE EXCEPTION 'E-INPUT-EVIDENCE' USING ERRCODE = 'TFA01'; END IF;
  END IF;
  -- §4.7: SENT from PREPARED, OUTCOME_UNKNOWN from PREPARED, EVIDENCE from DELIVERY_UNVERIFIED; a SENT or
  -- EVIDENCE attestation on SENT_OWNER_ATTESTED is appended as DUPLICATE_SEND without a state change
  v_dup := d.state = 'SENT_OWNER_ATTESTED' AND v_kind IN ('SENT', 'EVIDENCE');
  v_next := CASE WHEN v_dup THEN d.state
                 WHEN d.state = 'PREPARED' AND v_kind = 'SENT' THEN 'SENT_OWNER_ATTESTED'
                 WHEN d.state = 'PREPARED' AND v_kind = 'OUTCOME_UNKNOWN' THEN 'DELIVERY_UNVERIFIED'
                 WHEN d.state = 'DELIVERY_UNVERIFIED' AND v_kind = 'EVIDENCE' THEN 'SENT_OWNER_ATTESTED' END;
  IF v_next IS NULL THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  INSERT INTO public.tfai_delivery_attestation (company_id, delivery_id, kind, sent_at, recipients_text, evidence_source_id,
                                                actor_id)
  VALUES (d.company_id, d.id, v_kind, v_at, CASE WHEN v_kind = 'SENT' THEN v_rcpt ELSE '' END, v_ev,
          public.tfai_ctx_user_id())
  RETURNING id INTO v_att;
  IF v_dup THEN
    PERFORM public.tfai_exc_raise_system('DUPLICATE_SEND', 'HIGH', 'INVOICE', d.invoice_of_record_id,
                                         jsonb_build_object('delivery_id', d.id, 'attestation_id', v_att));
  ELSE
    UPDATE public.tfai_invoice_delivery SET state = v_next WHERE id = d.id;
  END IF;
  PERFORM public.tfai_audit('DELIVERY_ATTESTED', 'invoice:' || d.invoice_of_record_id,
                            jsonb_build_object('delivery_id', d.id, 'kind', v_kind, 'attestation_id', v_att,
                                               'from', d.state, 'to', v_next, 'duplicate', v_dup));
  RETURN jsonb_build_object('delivery_id', d.id, 'attestation_id', v_att, 'state', v_next, 'duplicate', v_dup,
                            'next_actions', public.tfai_delivery_next(v_next));
END
$fn$;

CREATE FUNCTION public.tfai_tool_delivery_get(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  pr public.tfai_proposal;
  ior public.tfai_invoice_of_record;
  v jsonb;
BEGIN
  IF p ? 'invoice_of_record_id' THEN
    SELECT * INTO ior FROM public.tfai_invoice_of_record WHERE id = public.tfai_uuid(p->>'invoice_of_record_id');
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
    SELECT * INTO pr FROM public.tfai_proposal WHERE id = ior.proposal_id;
  ELSE
    SELECT * INTO pr FROM public.tfai_proposal WHERE id = public.tfai_uuid(p->>'proposal_id');
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
    SELECT * INTO ior FROM public.tfai_invoice_of_record WHERE proposal_id = pr.id;
  END IF;
  v := jsonb_build_object('proposal_id', pr.id, 'proposal_kind', pr.kind, 'proposal_status', pr.status,
                          'invoice_of_record', NULL, 'delivery', NULL, 'ledger_fields', NULL,
                          'comparisons', '[]'::jsonb, 'attestations', '[]'::jsonb, 'next_actions', '[]'::jsonb);
  IF ior.id IS NULL THEN RETURN v; END IF;
  v := v || public.tfai_delivery_json(ior.id)
    || jsonb_build_object('ledger_fields', public.tfai_invoice_fields(public.tfai_invoice_ledger(ior.proposal_id)),
         'next_actions', coalesce(public.tfai_delivery_json(ior.id)->'delivery'->'next_actions', '[]'::jsonb),
         'comparisons', (SELECT coalesce(jsonb_agg(jsonb_build_object('comparison_id', c.id, 'result', c.result,
            'mismatch_fields', c.mismatch_fields, 'artifact_source_id', c.artifact_source_id,
            'artifact_fields', c.artifact_fields, 'ledger_fields', c.ledger_fields, 'compared_by', c.compared_by,
            'compared_at', c.compared_at) ORDER BY c.compared_at, c.id), '[]')
            FROM public.tfai_delivery_comparison c WHERE c.invoice_of_record_id = ior.id),
         'attestations', (SELECT coalesce(jsonb_agg(jsonb_build_object('attestation_id', a.id, 'kind', a.kind,
            'sent_at', a.sent_at, 'recipients', a.recipients_text, 'evidence_source_id', a.evidence_source_id,
            'actor_id', a.actor_id, 'at', a.at) ORDER BY a.at, a.id), '[]')
            FROM public.tfai_delivery_attestation a JOIN public.tfai_invoice_delivery d ON d.id = a.delivery_id
           WHERE d.invoice_of_record_id = ior.id));
  RETURN v;
END
$fn$;

CREATE FUNCTION public.tfai_tool_delivery_list(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('invoices', coalesce(jsonb_agg(jsonb_build_object('invoice_of_record_id', i.id,
           'invoice_number_norm', i.invoice_number_norm, 'ledger_identity', i.ledger_identity, 'proposal_id', i.proposal_id,
           'delivery_id', d.id, 'state', d.state, 'next_actions', CASE WHEN d.id IS NULL THEN '[]'::jsonb
                                                                       ELSE public.tfai_delivery_next(d.state) END)
           ORDER BY i.created_at DESC) FILTER (WHERE p->>'state' IS NULL OR d.state = p->>'state'), '[]'))
    FROM public.tfai_invoice_of_record i LEFT JOIN public.tfai_invoice_delivery d ON d.invoice_of_record_id = i.id
$fn$;

-- ---------------------------------------------------------------- guards (defence in depth)
-- a comparison: no delivery yet, an invoice artifact, the ledger fields recomputed, the result recomputed
CREATE FUNCTION public.tfai_delivery_comparison_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  ior public.tfai_invoice_of_record;
  lf jsonb;
BEGIN
  SELECT * INTO ior FROM public.tfai_invoice_of_record WHERE company_id = NEW.company_id AND id = NEW.invoice_of_record_id;
  IF EXISTS (SELECT 1 FROM public.tfai_invoice_delivery WHERE company_id = NEW.company_id
               AND invoice_of_record_id = NEW.invoice_of_record_id) THEN
    RAISE EXCEPTION 'E-DELIVERY-EXISTS' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM 1 FROM public.tfai_source_record WHERE company_id = NEW.company_id AND id = NEW.artifact_source_id
                                             AND kind = 'INVOICE_ARTIFACT';
  IF NOT FOUND THEN RAISE EXCEPTION 'E-INPUT-SOURCE-KIND' USING ERRCODE = 'TFA01'; END IF;
  lf := public.tfai_invoice_ledger(ior.proposal_id);
  IF NEW.ledger_fields <> public.tfai_invoice_fields(lf)
     OR NEW.mismatch_fields <> public.tfai_invoice_diff(NEW.artifact_fields, NEW.ledger_fields)
     OR NEW.compared_by <> public.tfai_ctx_user_id() OR NEW.compared_at <> now() THEN
    RAISE EXCEPTION 'E-INTEGRITY' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

-- a delivery: created PREPARED in the transaction of its MATCH comparison; state moves only along §4.7
-- with the Owner attestation of that transition recorded in the same transaction
CREATE FUNCTION public.tfai_invoice_delivery_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_kind text;
BEGIN
  IF TG_OP = 'INSERT' THEN
    PERFORM 1 FROM public.tfai_delivery_comparison c
     WHERE c.company_id = NEW.company_id AND c.id = NEW.comparison_id AND c.result = 'MATCH'
       AND c.invoice_of_record_id = NEW.invoice_of_record_id AND c.artifact_source_id = NEW.artifact_source_id
       AND c.compared_at = now();
    IF NOT FOUND OR NEW.state <> 'PREPARED' OR NEW.prepared_by <> public.tfai_ctx_user_id() OR NEW.prepared_at <> now() THEN
      RAISE EXCEPTION 'E-INTEGRITY' USING ERRCODE = 'TFA01';
    END IF;
    RETURN NEW;
  END IF;
  IF NEW.state = OLD.state THEN RETURN NEW; END IF;
  v_kind := CASE WHEN OLD.state = 'PREPARED' AND NEW.state = 'SENT_OWNER_ATTESTED' THEN 'SENT'
                 WHEN OLD.state = 'PREPARED' AND NEW.state = 'DELIVERY_UNVERIFIED' THEN 'OUTCOME_UNKNOWN'
                 WHEN OLD.state = 'DELIVERY_UNVERIFIED' AND NEW.state = 'SENT_OWNER_ATTESTED' THEN 'EVIDENCE' END;
  IF v_kind IS NULL OR NOT EXISTS (SELECT 1 FROM public.tfai_delivery_attestation a
                                    WHERE a.company_id = NEW.company_id AND a.delivery_id = NEW.id AND a.kind = v_kind
                                      AND a.at = now() AND a.actor_id = public.tfai_ctx_user_id()) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

CREATE FUNCTION public.tfai_delivery_attestation_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_state text;
BEGIN
  SELECT state INTO v_state FROM public.tfai_invoice_delivery WHERE company_id = NEW.company_id AND id = NEW.delivery_id;
  IF NOT ((NEW.kind = 'SENT' AND v_state IN ('PREPARED', 'SENT_OWNER_ATTESTED'))
          OR (NEW.kind = 'OUTCOME_UNKNOWN' AND v_state = 'PREPARED')
          OR (NEW.kind = 'EVIDENCE' AND v_state IN ('DELIVERY_UNVERIFIED', 'SENT_OWNER_ATTESTED'))) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
  END IF;
  IF NEW.kind = 'SENT' AND NEW.sent_at > now() + interval '5 minutes' THEN
    RAISE EXCEPTION 'E-INPUT-ATTESTATION' USING ERRCODE = 'TFA01';
  END IF;
  IF NEW.at <> now() THEN RAISE EXCEPTION 'E-INTEGRITY' USING ERRCODE = 'TFA01'; END IF;
  RETURN NEW;
END
$fn$;

CREATE FUNCTION public.tfai_exception_invoice_subject() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NEW.subject_type = 'INVOICE' THEN
    PERFORM 1 FROM public.tfai_invoice_of_record WHERE company_id = NEW.company_id AND id = NEW.subject_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'E-INPUT-SUBJECT' USING ERRCODE = 'TFA01'; END IF;
  END IF;
  RETURN NEW;
END
$fn$;

DO $do$
DECLARE f text;
BEGIN
  FOR f IN SELECT p.oid::regprocedure::text FROM pg_proc p
            WHERE p.pronamespace = 'public'::regnamespace AND p.proowner = 'tfai_svc'::regrole
              AND p.proname IN ('tfai_invoice_norm', 'tfai_invoice_ledger', 'tfai_invoice_fields', 'tfai_invoice_diff',
                'tfai_delivery_next', 'tfai_delivery_json', 'tfai_exc_once', 'tfai_tool_delivery_prepare',
                'tfai_tool_delivery_attest', 'tfai_tool_delivery_get', 'tfai_tool_delivery_list') LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f);
  END LOOP;
END
$do$;
REVOKE ALL ON FUNCTION public.tfai_delivery_comparison_guard(), public.tfai_invoice_delivery_guard(),
  public.tfai_delivery_attestation_guard(), public.tfai_exception_invoice_subject() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_delivery_comparison_guard(), public.tfai_invoice_delivery_guard(),
  public.tfai_delivery_attestation_guard(), public.tfai_exception_invoice_subject() TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

CREATE TRIGGER tfai_delivery_comparison_guard BEFORE INSERT ON public.tfai_delivery_comparison
  FOR EACH ROW EXECUTE FUNCTION public.tfai_delivery_comparison_guard();
CREATE TRIGGER tfai_invoice_delivery_guard BEFORE INSERT OR UPDATE ON public.tfai_invoice_delivery
  FOR EACH ROW EXECUTE FUNCTION public.tfai_invoice_delivery_guard();
CREATE TRIGGER tfai_delivery_attestation_guard BEFORE INSERT ON public.tfai_delivery_attestation
  FOR EACH ROW EXECUTE FUNCTION public.tfai_delivery_attestation_guard();
CREATE TRIGGER tfai_exception_invoice_subject BEFORE INSERT ON public.tfai_exception
  FOR EACH ROW EXECUTE FUNCTION public.tfai_exception_invoice_subject();

SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_delivery_comparison_guard(), public.tfai_invoice_delivery_guard(),
  public.tfai_delivery_attestation_guard(), public.tfai_exception_invoice_subject() FROM tfai_migrator;
RESET ROLE;

INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, description) VALUES
  ('delivery_prepare', 'tfai_tool_delivery_prepare', 'DENY_DELIVERY_PREPARE', 'proposal', 'proposal_id', false,
   'PREPARE_INVOICE_DELIVERY', 'Compare an invoice artifact with the verified ledger invoice (number, date, total, tax); '
   'a match prepares the delivery once per ledger invoice. Nothing leaves the product.'),
  ('delivery_attest', 'tfai_tool_delivery_attest', 'DENY_DELIVERY_ATTEST', 'delivery', 'delivery_id', false,
   'RECORD_INVOICE_SEND', 'Owner: attest how the invoice was delivered outside the product, that the outcome is '
   'unknown, or the evidence that it arrived. A repeat is recorded and flagged; nothing is delivered by the product.'),
  ('delivery_get', 'tfai_tool_delivery_get', 'DENY_DELIVERY_READ', 'proposal', 'proposal_id', true, NULL,
   'The invoice of record of an invoice proposal with its comparisons, delivery state, attestations and next actions.'),
  ('delivery_list', 'tfai_tool_delivery_list', 'DENY_DELIVERY_READ', NULL, NULL, true, NULL,
   'Invoices of record of the company with their delivery state.');
