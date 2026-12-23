-- Correction of the release verification TFAI-RR-REL-R1-002 (PR #65) to the held-import attribution of
-- REL-R1-REV-001 (FSD 1.0 Part B FU-17; BNK-002, BNK-010; decision TFAI-DEC-REL-R1-001).
--
--   REL-R1-VER-001   a hold is set aside for this account's month only on established evidence. The reading's
--                    record-level currency (CAD when the host omits it), kind and last four digits are host claims
--                    without provenance: they never prove that a hold belongs elsewhere. Established evidence is:
--                      - a statement imported from the source since (IMPORTED);
--                      - the reading's period_start and period_end, usable values only (confirmed by the user, or
--                        validated by the deterministic parser), not meeting the month (OTHER_PERIOD);
--                      - the reading's currency or account_last4 value, usable values only, that differs from this
--                        account's, or the account a system-raised hold names, when nothing established or claimed
--                        points to this account (OTHER_ACCOUNT).
--                    A contradiction (one piece of evidence points elsewhere, another, even a claim, to this account)
--                    keeps the hold blocking (THIS_ACCOUNT). A hold whose only account evidence is a claim pointing to
--                    this account is THIS_ACCOUNT; one with no account evidence, or with only claims pointing
--                    elsewhere, is UNATTRIBUTED. Both block COMPLETE until the user resolves the hold
--                    (exception_resolve), confirms the reading's values, or imports a complete statement.
--                    The attribution names its basis: basis.account and basis.period are ESTABLISHED, CLAIMED or NONE.
--
-- tfai_recon_hold_attribution keeps its name and signature. Schema head 35. Reversible; no table changes.

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE OR REPLACE FUNCTION public.tfai_recon_hold_attribution(p_company uuid, p_exception uuid, p_account uuid,
                                                              p_month date)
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
  v_cur text;
  v_l4 text;
  v_named uuid;
  v_acct_l4 text;
  v_else boolean;
  v_here boolean;
  v_claim_here boolean;
  v_attr text;
BEGIN
  SELECT x.id, x.subject_id, x.evidence_refs, x.raised_by_kind INTO e FROM public.tfai_exception x
   WHERE x.company_id = p_company AND x.id = p_exception;
  SELECT * INTO acct FROM public.tfai_account a WHERE a.company_id = p_company AND a.id = p_account;
  v_acct_l4 := right(acct.masked_identifier, 4);
  -- the reading: the source's active statement reading, else the one the hold names, else its latest
  SELECT * INTO rec FROM public.tfai_extraction_record x
   WHERE x.company_id = p_company AND x.source_id = e.subject_id AND x.kind IN ('BANK_STATEMENT', 'CARD_STATEMENT')
   ORDER BY (x.state = 'ACTIVE') DESC, (x.id::text = e.evidence_refs ->> 'record_id') DESC, x.created_at DESC, x.id DESC
   LIMIT 1;
  IF rec.id IS NOT NULL THEN  -- the established values: usable (confirmed, or validated by the parser) only
    SELECT public.tfai_iso_date(max(v.value) FILTER (WHERE v.key = 'period_start')),
           public.tfai_iso_date(max(v.value) FILTER (WHERE v.key = 'period_end')),
           upper(max(btrim(v.value)) FILTER (WHERE v.key = 'currency' AND btrim(v.value) ~ '^[A-Za-z]{3}$')),
           max(btrim(v.value)) FILTER (WHERE v.key = 'account_last4' AND btrim(v.value) ~ '^[0-9]{4}$')
      INTO v_start, v_end, v_cur, v_l4
      FROM public.tfai_extracted_value v
     WHERE v.company_id = p_company AND v.record_id = rec.id
       AND v.key IN ('period_start', 'period_end', 'currency', 'account_last4') AND v.present
       AND public.tfai_value_usable_in(p_company, v.id);
  END IF;
  -- an account the hold names counts only when the system raised the hold
  IF e.raised_by_kind = 'SYSTEM'
     AND e.evidence_refs ->> 'account_id' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
    v_named := (e.evidence_refs ->> 'account_id')::uuid;
  END IF;
  v_else := (v_named IS NOT NULL AND v_named <> p_account)
            OR (v_cur IS NOT NULL AND v_cur <> acct.currency)
            OR (v_l4 IS NOT NULL AND v_l4 IS DISTINCT FROM v_acct_l4);
  v_here := v_named = p_account OR v_l4 = v_acct_l4;
  v_claim_here := rec.id IS NOT NULL AND rec.account_last4 IS NOT NULL AND rec.account_last4 = v_acct_l4;
  v_attr := CASE
    WHEN EXISTS (SELECT 1 FROM public.tfai_statement s WHERE s.company_id = p_company AND s.source_id = e.subject_id)
      THEN 'IMPORTED'
    WHEN v_else AND NOT coalesce(v_here, false) AND NOT v_claim_here THEN 'OTHER_ACCOUNT'
    WHEN v_start IS NOT NULL AND v_end IS NOT NULL AND (v_end < p_month OR v_start > v_me) THEN 'OTHER_PERIOD'
    WHEN coalesce(v_here, false) OR v_claim_here THEN 'THIS_ACCOUNT'
    ELSE 'UNATTRIBUTED' END;
  RETURN jsonb_build_object('exception_id', e.id, 'source_id', e.subject_id, 'record_id', rec.id,
                            'account_last4', rec.account_last4, 'currency', rec.currency,
                            'period_start', v_start, 'period_end', v_end, 'attribution', v_attr,
                            'basis', jsonb_build_object(
                              'account', CASE WHEN v_named IS NOT NULL OR v_cur IS NOT NULL OR v_l4 IS NOT NULL
                                              THEN 'ESTABLISHED'
                                              WHEN rec.account_last4 IS NOT NULL THEN 'CLAIMED' ELSE 'NONE' END,
                              'period', CASE WHEN v_start IS NOT NULL AND v_end IS NOT NULL THEN 'ESTABLISHED'
                                             ELSE 'NONE' END),
                            'blocks', v_attr IN ('THIS_ACCOUNT', 'UNATTRIBUTED'));
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_recon_hold_attribution(uuid, uuid, uuid, date) FROM PUBLIC;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 35;
UPDATE public.tfai_instance SET schema_head = 35;
