-- Reverse of wp06_change.sql: no ledger correction requests; schema head 30. Refused once a request exists (product
-- rule 5: the schema never drops business history; only the Owner's reset clears a company).
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;  -- forced RLS: the tables are visible to the K3 role
DO $chk$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_ledger_change_request) THEN
    RAISE EXCEPTION 'E-LEDGER-HISTORY: ledger correction requests exist; the WP-06 increment D migration is not reversed';
  END IF;
END
$chk$;
-- R1B-REV-013: the correction-draft trigger; refused while a DEPENDENCY draft exists
DO $chk$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_proposal WHERE origin = 'DEPENDENCY') THEN
    RAISE EXCEPTION 'E-LEDGER-HISTORY: dependency correction drafts exist; the WP-06 increment D migration is not reversed';
  END IF;
END
$chk$;
DO $do$
DECLARE
  d text := pg_get_functiondef('public.tfai_recon_report_of(uuid, uuid, boolean)'::regprocedure);
  pairs text[] := ARRAY[
    $a$  IF v_unexpl IS NOT NULL AND v_unexpl <> 0 THEN v_reasons := v_reasons || 'UNEXPLAINED_DIFFERENCE'::text; END IF;
  IF public.tfai_ledger_change_open(p_company, r.account_id, r.month) THEN  -- WP-06 D (LED-008)
    v_reasons := v_reasons || 'CORRECTION_REQUEST_OPEN'::text;
  END IF;
$a$,
    $a$  IF v_unexpl IS NOT NULL AND v_unexpl <> 0 THEN v_reasons := v_reasons || 'UNEXPLAINED_DIFFERENCE'::text; END IF;
$a$,
    $a$'correction_requests', public.tfai_ledger_change_of_month(p_company, r.account_id, r.month));$a$,
    $a$'correction_requests', '[]'::jsonb, 'correction_requests_delivered_by', 'WP-06');$a$];
  i int;
BEGIN
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'E-PATCH-ANCHOR: tfai_recon_report_of anchor %', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;
DO $do$
DECLARE
  d text := pg_get_functiondef('public.tfai_ledger_compare_json(public.tfai_ledger_compare, text)'::regprocedure);
  v_new text := $a$'accepted', count(*) FILTER (WHERE d.j ->> 'explanation' = 'ACCEPTED'))$a$;
  v_old text := $a$'accepted', count(*) FILTER (WHERE d.j ->> 'explanation' = 'ACCEPTED'),
                 'corrected', count(*) FILTER (WHERE d.j ->> 'explanation' = 'CORRECTION_REQUEST'))$a$;
BEGIN
  IF (length(d) - length(replace(d, v_old, ''))) / length(v_old) <> 1 THEN
    RAISE EXCEPTION 'E-PATCH-ANCHOR: tfai_ledger_compare_json';
  END IF;
  EXECUTE replace(d, v_old, v_new);
END
$do$;
DO $do$
DECLARE
  d text := pg_get_functiondef('public.tfai_ledger_difference_json(public.tfai_ledger_difference)'::regprocedure);
  v_new text := $a$    'explanation', CASE WHEN d.basis = 'ATTESTATION' THEN 'ATTESTATION'$a$;
  v_old text := $a$    'correction', (SELECT jsonb_build_object('request_id', c.id, 'token', c.token,  -- WP-06 D
                                     'state', public.tfai_ledger_change_state_of(c.company_id, c.id),
                                     -- R1B-REV-006: this entry is the requested one, or only carries its token
                                     'entry', CASE WHEN d.basis = 'CORRECTION_REQUEST' THEN 'EXACT' ELSE 'MISMATCH' END)
                     FROM public.tfai_ledger_change_request c
                    WHERE c.company_id = d.company_id AND c.id = d.change_request_id),
    'explanation', CASE WHEN d.basis = 'ATTESTATION' THEN 'ATTESTATION'
                        WHEN d.basis = 'CORRECTION_REQUEST' THEN 'CORRECTION_REQUEST'$a$;
BEGIN
  IF (length(d) - length(replace(d, v_old, ''))) / length(v_old) <> 1 THEN
    RAISE EXCEPTION 'E-PATCH-ANCHOR: tfai_ledger_difference_json';
  END IF;
  EXECUTE replace(d, v_old, v_new);
END
$do$;
DO $do$
DECLARE
  d text := pg_get_functiondef('public.tfai_ledger_compare_do(uuid, bigint, jsonb)'::regprocedure);
  pairs text[] := ARRAY[
    $a$  v_exc uuid;
  v_req uuid;  -- WP-06 D
  v_exact boolean;
$a$,
    $a$  v_exc uuid;
$a$,
    $a$    v_req := NULL;
    v_exact := NULL;
    IF v_att IS NULL AND x.change <> 'REMOVED' THEN  -- WP-06 D (LED-008): a correction request's token in the entry
      SELECT m.request_id, m.exact INTO v_req, v_exact FROM public.tfai_ledger_change_match(p_company, sn.id, x.k) m;
    END IF;
    IF v_att IS NULL AND v_exact IS NOT TRUE THEN
$a$,
    $a$    IF v_att IS NULL THEN
$a$,
    $a$CASE WHEN v_req IS NULL THEN 'UNEXPECTED_LEDGER_CHANGE' ELSE 'CORRECTION_MISMATCH' END, 'MEDIUM',$a$,
    $a$'UNEXPECTED_LEDGER_CHANGE', 'MEDIUM',$a$,
    $a$'amount_minor', v_amount, 'currency', x.currency)
                   || CASE WHEN v_req IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('request_id', v_req) END);$a$,
    $a$'amount_minor', v_amount, 'currency', x.currency));$a$,
    $a$attestation_id, exception_id, change_request_id)$a$,
    $a$attestation_id, exception_id)$a$,
    $a$            CASE WHEN v_att IS NOT NULL THEN 'ATTESTATION' WHEN v_exact THEN 'CORRECTION_REQUEST'
                 ELSE 'UNEXPECTED' END, v_att, v_exc, v_req);
    IF v_req IS NOT NULL THEN
      PERFORM public.tfai_ledger_change_observed(p_company, p_user, v_req, v_cid, v_id, v_exact);
    END IF;
$a$,
    $a$            CASE WHEN v_att IS NOT NULL THEN 'ATTESTATION' ELSE 'UNEXPECTED' END, v_att, v_exc);
$a$];
  i int;
BEGIN
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'E-PATCH-ANCHOR: tfai_ledger_compare_do anchor %', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;
DROP FUNCTION public.tfai_tool_ledger_change_list(jsonb), public.tfai_tool_ledger_change_request(jsonb),
  public.tfai_ledger_change_list_do(uuid, jsonb), public.tfai_ledger_change_request_do(uuid, bigint, jsonb),
  public.tfai_ledger_change_create(uuid, bigint, text, uuid, text, date, text, jsonb, text),
  public.tfai_ledger_change_open(uuid, uuid, date), public.tfai_ledger_change_of_month(uuid, uuid, date),
  public.tfai_ledger_change_observed(uuid, bigint, uuid, uuid, uuid, boolean),
  public.tfai_ledger_change_match(uuid, uuid, text), public.tfai_ledger_change_json(public.tfai_ledger_change_request),
  public.tfai_ledger_change_set(uuid, uuid, text, uuid, uuid, text, bigint),
  public.tfai_ledger_change_state_of(uuid, uuid), public.tfai_decision_subject_ledger_change(uuid, jsonb);
RESET ROLE;
DROP TRIGGER tfai_dep_correction_draft ON public.tfai_dep_consumer;  -- R1B-REV-013
SET LOCAL ROLE tfai_svc;
DROP FUNCTION public.tfai_dep_correction_draft();
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
ALTER TABLE public.tfai_proposal DROP CONSTRAINT tfai_proposal_origin_check,
  ADD CONSTRAINT tfai_proposal_origin_check CHECK (origin IN ('MANUAL', 'SKILL'));
REVOKE INSERT ON public.tfai_proposal_version FROM tfai_svc;
DELETE FROM public.tfai_user_decision_tool WHERE tool = 'ledger_change_request';  -- R1B-REV-012
DELETE FROM public.tfai_tool WHERE name IN ('ledger_change_request', 'ledger_change_list');
ALTER TABLE public.tfai_ledger_difference DROP CONSTRAINT tfai_ledger_difference_request_check;
ALTER TABLE public.tfai_ledger_difference DROP CONSTRAINT tfai_ledger_difference_basis_check;
ALTER TABLE public.tfai_ledger_difference ADD CONSTRAINT tfai_ledger_difference_basis_check
  CHECK (basis IN ('ATTESTATION', 'UNEXPECTED'));
ALTER TABLE public.tfai_ledger_difference DROP CONSTRAINT tfai_ledger_difference_request_fk;
ALTER TABLE public.tfai_ledger_difference DROP COLUMN change_request_id;
DROP TABLE public.tfai_ledger_change_state;
DROP TABLE public.tfai_ledger_change_request;
DELETE FROM tfai_bk.table_class WHERE tbl IN ('tfai_ledger_change_request', 'tfai_ledger_change_state');
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 30;
UPDATE public.tfai_instance SET schema_head = 30;
