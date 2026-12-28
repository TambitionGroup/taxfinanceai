-- Reverse of cost_invoice_out.sql: the other direction of the same pairs. The answers that were taken over stay: they are answers about the invoice like any other.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_invoice_decide_do(uuid,bigint,jsonb)',
$a$FROM jsonb_array_elements(v_ask) z WHERE z ->> 'code' NOT IN ('NO_AI_REVIEW', 'AI_REJECTED', 'WRONG_YEAR', 'COST_ENTERED', 'COST_DIFFERS', 'COST_AS_INCOME');$a$,
$a$FROM jsonb_array_elements(v_ask) z WHERE z ->> 'code' NOT IN ('NO_AI_REVIEW', 'AI_REJECTED', 'WRONG_YEAR');$a$],
    ['public.tfai_invoice_decide_do(uuid,bigint,jsonb)',
$a$w.findings @> jsonb_build_array(jsonb_build_object('code', z -> 'code')), false))
       AND NOT (z ->> 'code' IN ('COST_ENTERED', 'COST_DIFFERS', 'COST_AS_INCOME') AND coalesce(w.result = 'ACCEPTED' AND w.findings @> jsonb_build_array(z), false));  -- the same difference was accepted before$a$,
$a$w.findings @> jsonb_build_array(jsonb_build_object('code', z -> 'code')), false));$a$],
    ['public.tfai_invoice_decide_do(uuid,bigint,jsonb)',
$a$ELSE jsonb_build_array(v_gap) END || CASE WHEN v_gap IS NULL THEN public.tfai_invoice_cost_differs(p_company, v_source, c -> 'document', v_side) ELSE '[]'::jsonb END;
$a$,
$a$ELSE jsonb_build_array(v_gap) END;
$a$],
    ['public.tfai_invoice_decide_do(uuid,bigint,jsonb)',
$a$    IF v_gap IS NULL AND v_side = 'EXPENSE' THEN PERFORM public.tfai_invoice_cost_carry(p_company, p_user, v_source, t.id); END IF;
    IF v_gap IS NULL AND v_side = 'EXPENSE' AND v_cost IS DISTINCT FROM v_cost0 AND NOT (v_cost = 'COMPANY' AND v_cost0 IS NULL AND (NOT coalesce(ai.private_cost, false) OR public.tfai_cost_kept(p_company, v_source) IS NOT NULL)) AND v_cost IS NOT NULL THEN
      INSERT INTO public.tfai_invoice_answer (company_id, side, subject, question, target, answer, value, reason, answered_by_id, answered_at)
      VALUES (p_company, 'EXPENSE', 'DOC:' || t.id, 'COST', '', CASE WHEN v_cost = 'COMPANY' AND public.tfai_cost_kept(p_company, v_source) < 100 THEN 'MIXED' ELSE v_cost END,
              CASE WHEN v_cost = 'COMPANY' AND public.tfai_cost_kept(p_company, v_source) < 100 THEN jsonb_build_object('percent', trim_scale(public.tfai_cost_kept(p_company, v_source))::text) ELSE '{}'::jsonb END, coalesce($a$,
$a$    IF v_gap IS NULL AND v_side = 'EXPENSE' AND v_cost IS DISTINCT FROM v_cost0 AND NOT (v_cost = 'COMPANY' AND v_cost0 IS NULL AND NOT coalesce(ai.private_cost, false)) AND v_cost IS NOT NULL THEN
      INSERT INTO public.tfai_invoice_answer (company_id, side, subject, question, target, answer, reason, answered_by_id, answered_at)
      VALUES (p_company, 'EXPENSE', 'DOC:' || t.id, 'COST', '', v_cost, coalesce($a$],
    ['public.tfai_invoice_finding_weight(text)',
$a$'NO_AI_REVIEW', 'AI_REJECTED', 'COST_ENTERED', 'COST_DIFFERS', 'COST_AS_INCOME') THEN 'REASON'$a$,
$a$'NO_AI_REVIEW', 'AI_REJECTED') THEN 'REASON'$a$],
    ['public.tfai_invoice_review_json(uuid,uuid)',
$a$'document_id', t.id, 'entered_cost', CASE WHEN r.kind <> 'INVOICE' THEN public.tfai_cost_of_source(p_company, p_source) END,$a$,
$a$'document_id', t.id,$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1];
      EXIT WHEN f = '';
      d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN
      RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;
DROP FUNCTION public.tfai_invoice_cost_differs(uuid, uuid, jsonb, text);
DROP FUNCTION public.tfai_cost_kept(uuid, uuid);
DROP FUNCTION public.tfai_invoice_cost_carry(uuid, bigint, uuid, uuid);
DROP FUNCTION public.tfai_cost_of_source(uuid, uuid);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 74;
UPDATE public.tfai_instance SET schema_head = 74;
