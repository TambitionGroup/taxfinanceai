-- Reverse of rel_r1_verify.sql: the held-import attribution as it was at schema head 34. No table, nothing to keep.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
CREATE OR REPLACE FUNCTION public.tfai_recon_hold_attribution(p_company uuid, p_exception uuid, p_account uuid, p_month date)
RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  e record;
  acct public.tfai_account;
  rec public.tfai_extraction_record;
  v_me date := (p_month + interval '1 month')::date - 1;
  v_start date;
  v_end date;
  v_named uuid;
  v_attr text;
BEGIN
  SELECT x.id, x.subject_id, x.evidence_refs INTO e FROM public.tfai_exception x
   WHERE x.company_id = p_company AND x.id = p_exception;
  SELECT * INTO acct FROM public.tfai_account a WHERE a.company_id = p_company AND a.id = p_account;
  -- the reading: the source's active statement reading, else the one the hold names, else its latest
  SELECT * INTO rec FROM public.tfai_extraction_record x
   WHERE x.company_id = p_company AND x.source_id = e.subject_id AND x.kind IN ('BANK_STATEMENT', 'CARD_STATEMENT')
   ORDER BY (x.state = 'ACTIVE') DESC, (x.id::text = e.evidence_refs ->> 'record_id') DESC, x.created_at DESC, x.id DESC
   LIMIT 1;
  IF rec.id IS NOT NULL THEN  -- the period, from usable values only
    SELECT public.tfai_iso_date(max(v.value) FILTER (WHERE v.key = 'period_start')),
           public.tfai_iso_date(max(v.value) FILTER (WHERE v.key = 'period_end'))
      INTO v_start, v_end
      FROM public.tfai_extracted_value v
     WHERE v.company_id = p_company AND v.record_id = rec.id AND v.key IN ('period_start', 'period_end') AND v.present
       AND public.tfai_value_usable_in(p_company, v.id);
  END IF;
  IF e.evidence_refs ->> 'account_id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    v_named := (e.evidence_refs ->> 'account_id')::uuid;
  END IF;
  v_attr := CASE
    WHEN EXISTS (SELECT 1 FROM public.tfai_statement s WHERE s.company_id = p_company AND s.source_id = e.subject_id)
      THEN 'IMPORTED'
    WHEN v_named IS NOT NULL AND v_named <> p_account THEN 'OTHER_ACCOUNT'
    WHEN rec.id IS NOT NULL AND (rec.currency <> acct.currency
                                 OR (rec.kind = 'CARD_STATEMENT') <> (acct.kind = 'CARD')
                                 OR (rec.account_last4 IS NOT NULL
                                     AND right(acct.masked_identifier, 4) IS DISTINCT FROM rec.account_last4))
      THEN 'OTHER_ACCOUNT'
    WHEN v_start IS NOT NULL AND v_end IS NOT NULL AND (v_end < p_month OR v_start > v_me) THEN 'OTHER_PERIOD'
    WHEN v_named = p_account OR rec.account_last4 IS NOT NULL THEN 'THIS_ACCOUNT'
    ELSE 'UNATTRIBUTED' END;
  RETURN jsonb_build_object('exception_id', e.id, 'source_id', e.subject_id, 'record_id', rec.id,
                            'account_last4', rec.account_last4, 'currency', rec.currency,
                            'period_start', v_start, 'period_end', v_end, 'attribution', v_attr,
                            'blocks', v_attr IN ('THIS_ACCOUNT', 'UNATTRIBUTED'));
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_recon_hold_attribution(uuid, uuid, uuid, date) FROM PUBLIC;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 34;
UPDATE public.tfai_instance SET schema_head = 34;
