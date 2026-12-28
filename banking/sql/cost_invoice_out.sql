-- Limit 39 of step 4 (finding O1 of its review; decision of the Owner of 2026-12-27): a cost of the home or the vehicle that is accepted later as an invoice
-- keeps the part that belongs to the company, its kind and who paid it. What it does not keep needs the reason of the person who accepts the invoice.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- What was entered as a cost of the home or the vehicle with this document: the reviewed ones, or the ones that wait when none is reviewed. share: the
-- part of the company, weighted by the amounts; use: only when all of them are of one kind; payer: MIXED when not one paid all of it.
CREATE FUNCTION public.tfai_cost_of_source(p_company uuid, p_source uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH i AS (
    SELECT x.item_id, x.state, x.use, x.party, x.payer, x.paid_by, x.from_date, x.to_date, x.issued_on, x.total_minor,
           coalesce(CASE a.answer WHEN 'COMPANY' THEN 100 WHEN 'PERSONAL' THEN 0 WHEN 'MIXED' THEN (a.value ->> 'percent')::numeric ELSE c.share END, 100) AS share
      FROM public.tfai_cost_item_now(p_company) x
      CROSS JOIN LATERAL public.tfai_cost_check(p_company, x.party, x.use, NULL, x.issued_on, x.from_date, x.to_date) c
      LEFT JOIN LATERAL (SELECT q.answer, q.value FROM public.tfai_invoice_answers(p_company, 'EXPENSE') q WHERE q.subject = 'DOC:' || x.item_id AND q.question = 'COST') a ON true
     WHERE x.source_id = p_source AND x.state IN ('ENTERED', 'ACCEPTED'))
  SELECT CASE WHEN count(*) > 0 THEN jsonb_strip_nulls(jsonb_build_object('state', min(i.state), 'share', round(sum(i.total_minor * i.share) / sum(i.total_minor), 4), 'total', sum(i.total_minor), 'use', CASE WHEN count(DISTINCT i.use) = 1 THEN min(i.use) END,
           'payer', CASE WHEN count(DISTINCT i.payer) = 1 THEN min(i.payer) ELSE 'MIXED' END,
           'items', jsonb_agg(jsonb_build_object('item_id', i.item_id, 'use', i.use, 'party', i.party, 'payer', i.payer, 'paid_by', i.paid_by, 'from', i.from_date, 'to', i.to_date, 'day', i.issued_on, 'total', i.total_minor, 'share', trim_scale(i.share)) ORDER BY i.issued_on, i.item_id))) END
    FROM i WHERE i.state = (SELECT min(z.state) FROM i z)  -- ACCEPTED comes before ENTERED
$fn$;

-- An invoice takes over what was reviewed when the same document was entered as a cost: its kind, and with it the part of the company; several kinds as one
-- part; who paid; and what was said about its payment and its entry. What a person said about the invoice itself stays.
CREATE FUNCTION public.tfai_invoice_cost_carry(p_company uuid, p_user bigint, p_source uuid, p_doc uuid) RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  c_why constant text := 'Taken over from the cost entered with this document';
  v jsonb := public.tfai_cost_of_source(p_company, p_source);
  v_sub text := 'DOC:' || p_doc;
  v_share numeric := (v ->> 'share')::numeric;
  k public.tfai_supplier_doc_class;
BEGIN
  IF v ->> 'state' IS DISTINCT FROM 'ACCEPTED' THEN RETURN; END IF;
  IF jsonb_array_length(v -> 'items') = 1 THEN
    INSERT INTO public.tfai_invoice_answer (company_id, side, subject, question, target, answer, value, reason, answered_by_id, answered_at)
    SELECT p_company, 'EXPENSE', v_sub, a.question, a.target, a.answer, a.value, a.reason, p_user, public.tfai_clock() FROM public.tfai_invoice_answers(p_company, 'EXPENSE') a
     WHERE a.subject = 'DOC:' || (v #>> '{items,0,item_id}') AND a.question NOT IN ('FINDING', 'USE')
       AND NOT EXISTS (SELECT 1 FROM public.tfai_invoice_answers(p_company, 'EXPENSE') o WHERE o.subject = v_sub AND o.question = a.question AND (o.target = a.target OR a.question NOT IN ('LEDGER', 'BANK_LINE'))) ORDER BY a.question, a.target;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.tfai_invoice_answers(p_company, 'EXPENSE') o WHERE o.subject = v_sub AND o.question = 'USE') THEN
    IF v ? 'use' THEN
      INSERT INTO public.tfai_invoice_answer (company_id, side, subject, question, answer, reason, answered_by_id, answered_at) VALUES (p_company, 'EXPENSE', v_sub, 'USE', v ->> 'use', c_why, p_user, public.tfai_clock());
    ELSIF round(v_share, 2) < 100 AND NOT EXISTS (SELECT 1 FROM public.tfai_invoice_answers(p_company, 'EXPENSE') o WHERE o.subject = v_sub AND o.question = 'COST') THEN
      INSERT INTO public.tfai_invoice_answer (company_id, side, subject, question, answer, value, reason, answered_by_id, answered_at)
      VALUES (p_company, 'EXPENSE', v_sub, 'COST', CASE WHEN round(v_share, 2) = 0 THEN 'PERSONAL' ELSE 'MIXED' END, CASE WHEN round(v_share, 2) = 0 THEN '{}'::jsonb ELSE jsonb_build_object('percent', trim_scale(round(v_share, 2))::text) END, c_why, p_user, public.tfai_clock());
    END IF;
  END IF;
  k := public.tfai_supdoc_class(p_company, p_doc);
  IF k.basis IS DISTINCT FROM 'CONFIRMATION' AND v ->> 'payer' <> 'MIXED' AND k.payer IS DISTINCT FROM v ->> 'payer' THEN
    PERFORM public.tfai_supdoc_class_write(p_company, p_doc, jsonb_build_object('class', CASE v ->> 'payer' WHEN 'OWNER' THEN 'OWNER_PAID_REIMBURSEMENT' ELSE 'PAID_CORPORATE_EXPENSE' END, 'payer', v ->> 'payer', 'basis', 'CONFIRMATION', 'reason', c_why), p_user);
  END IF;
END
$fn$;

-- The part of the company (percent) when a person reviewed the cost and it is more than nothing. Then "a cost of the company" means this part, and the mark "private" of an AI does not take it away
CREATE FUNCTION public.tfai_cost_kept(p_company uuid, p_source uuid) RETURNS numeric LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN q.v ->> 'state' = 'ACCEPTED' THEN nullif(round((q.v ->> 'share')::numeric, 2), 0) END FROM (SELECT public.tfai_cost_of_source(p_company, p_source) AS v) q
$fn$;

-- What the invoice does not take over is never silent, also when a person or an AI calls it private: it needs a reason. p_doc: the invoice as it counts after the press; p_side: EXPENSE or INCOME
CREATE FUNCTION public.tfai_invoice_cost_differs(p_company uuid, p_source uuid, p_doc jsonb, p_side text) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE WHEN q.v IS NULL OR p_doc ->> 'id' IS NULL THEN '[]'::jsonb
      WHEN p_side = 'INCOME' THEN jsonb_build_array(jsonb_build_object('code', 'COST_AS_INCOME', 'detail', q.was))
      WHEN q.v ->> 'state' = 'ENTERED' THEN jsonb_build_array(jsonb_build_object('code', 'COST_ENTERED', 'detail', q.was))
      WHEN q.v ->> 'payer' = 'MIXED' OR (p_doc ->> 'cur' = 'CAD' AND (p_doc ->> 'total')::bigint <> (q.v ->> 'total')::bigint)
        OR abs((p_doc ->> 'share')::numeric - (q.v ->> 'share')::numeric) > 0.01 THEN
        jsonb_build_array(jsonb_build_object('code', 'COST_DIFFERS', 'detail', q.was || ' -> ' || public.tfai_minor_decimal((p_doc ->> 'total')::bigint, p_doc ->> 'cur') || ' ' || (p_doc ->> 'cur') || ', ' || trim_scale((p_doc ->> 'share')::numeric) || ' %'))
      ELSE '[]'::jsonb END
    FROM (SELECT z.v, public.tfai_minor_decimal((z.v ->> 'total')::bigint, 'CAD') || ' CAD, ' || trim_scale((z.v ->> 'share')::numeric) || ' %' AS was FROM (SELECT public.tfai_cost_of_source(p_company, p_source) AS v) z) q
$fn$;

DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_invoice_decide_do(uuid,bigint,jsonb)',
$a$    IF v_gap IS NULL AND v_side = 'EXPENSE' AND v_cost IS DISTINCT FROM v_cost0 AND NOT (v_cost = 'COMPANY' AND v_cost0 IS NULL AND NOT coalesce(ai.private_cost, false)) AND v_cost IS NOT NULL THEN
      INSERT INTO public.tfai_invoice_answer (company_id, side, subject, question, target, answer, reason, answered_by_id, answered_at)
      VALUES (p_company, 'EXPENSE', 'DOC:' || t.id, 'COST', '', v_cost, coalesce($a$,
$a$    IF v_gap IS NULL AND v_side = 'EXPENSE' THEN PERFORM public.tfai_invoice_cost_carry(p_company, p_user, v_source, t.id); END IF;
    IF v_gap IS NULL AND v_side = 'EXPENSE' AND v_cost IS DISTINCT FROM v_cost0 AND NOT (v_cost = 'COMPANY' AND v_cost0 IS NULL AND (NOT coalesce(ai.private_cost, false) OR public.tfai_cost_kept(p_company, v_source) IS NOT NULL)) AND v_cost IS NOT NULL THEN
      INSERT INTO public.tfai_invoice_answer (company_id, side, subject, question, target, answer, value, reason, answered_by_id, answered_at)
      VALUES (p_company, 'EXPENSE', 'DOC:' || t.id, 'COST', '', CASE WHEN v_cost = 'COMPANY' AND public.tfai_cost_kept(p_company, v_source) < 100 THEN 'MIXED' ELSE v_cost END,
              CASE WHEN v_cost = 'COMPANY' AND public.tfai_cost_kept(p_company, v_source) < 100 THEN jsonb_build_object('percent', trim_scale(public.tfai_cost_kept(p_company, v_source))::text) ELSE '{}'::jsonb END, coalesce($a$],
    ['public.tfai_invoice_decide_do(uuid,bigint,jsonb)',
$a$ELSE jsonb_build_array(v_gap) END;
$a$,
$a$ELSE jsonb_build_array(v_gap) END || CASE WHEN v_gap IS NULL THEN public.tfai_invoice_cost_differs(p_company, v_source, c -> 'document', v_side) ELSE '[]'::jsonb END;
$a$],
    ['public.tfai_invoice_decide_do(uuid,bigint,jsonb)',
$a$w.findings @> jsonb_build_array(jsonb_build_object('code', z -> 'code')), false));$a$,
$a$w.findings @> jsonb_build_array(jsonb_build_object('code', z -> 'code')), false))
       AND NOT (z ->> 'code' IN ('COST_ENTERED', 'COST_DIFFERS', 'COST_AS_INCOME') AND coalesce(w.result = 'ACCEPTED' AND w.findings @> jsonb_build_array(z), false));  -- the same difference was accepted before$a$],
    ['public.tfai_invoice_decide_do(uuid,bigint,jsonb)',
$a$FROM jsonb_array_elements(v_ask) z WHERE z ->> 'code' NOT IN ('NO_AI_REVIEW', 'AI_REJECTED', 'WRONG_YEAR');$a$,
$a$FROM jsonb_array_elements(v_ask) z WHERE z ->> 'code' NOT IN ('NO_AI_REVIEW', 'AI_REJECTED', 'WRONG_YEAR', 'COST_ENTERED', 'COST_DIFFERS', 'COST_AS_INCOME');$a$],
    ['public.tfai_invoice_finding_weight(text)',
$a$'NO_AI_REVIEW', 'AI_REJECTED') THEN 'REASON'$a$,
$a$'NO_AI_REVIEW', 'AI_REJECTED', 'COST_ENTERED', 'COST_DIFFERS', 'COST_AS_INCOME') THEN 'REASON'$a$],
    ['public.tfai_invoice_review_json(uuid,uuid)',
$a$'document_id', t.id,$a$,
$a$'document_id', t.id, 'entered_cost', CASE WHEN r.kind <> 'INVOICE' THEN public.tfai_cost_of_source(p_company, p_source) END,$a$]];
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
REVOKE ALL ON FUNCTION public.tfai_cost_of_source(uuid, uuid), public.tfai_invoice_cost_carry(uuid, bigint, uuid, uuid), public.tfai_cost_kept(uuid, uuid), public.tfai_invoice_cost_differs(uuid, uuid, jsonb, text) FROM PUBLIC;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 75;
UPDATE public.tfai_instance SET schema_head = 75;
DO $cls$ DECLARE v jsonb := tfai_bk.class_check(); BEGIN IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v; END IF; END $cls$;
