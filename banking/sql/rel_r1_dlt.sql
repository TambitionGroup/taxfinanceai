-- Correction of the release delta re-check TFAI-RR-REL-R1-003 (PR #65) and of the known issue REL-R1-KI-001 (FSD 1.0
-- Part B FU-16, FU-17, FU-18 section 21; BNK-002, BNK-010, YIN-001, LED-006; decision TFAI-DEC-REL-R1-001).
--
--   REL-R1-DLT-001   an identifier sets a hold aside only when it is valid (tfai_recon_hold_attribution):
--                      - the reading's currency value counts only when it is a code of tfai_currency; another text
--                        ('CDN', a misread code), confirmed or not, names no currency and proves nothing;
--                      - a usable period that ends before it starts is no period and proves nothing;
--                      - account digits the reading shows count as a claim even when the user has not confirmed them,
--                        or they are printed masked, and the host left its record-level claim out: digits that point
--                        to this account keep the hold blocking against any other evidence of another account.
--                        Rejected digits do not count.
--                    Separate valid evidence of another account still sets the hold aside.
--   REL-R1-KI-001    "today" is the Ontario calendar day (tfai_today), not the UTC day, in ledger_snapshot_status
--                    (today, ages, SNAPSHOT_OLD, YEAR_END_SNAPSHOT_MISSING; a journal export's as-of day too, as in its ledger
--                    basis) and in intake_run_start (HISTORICAL_FILED only once the fiscal year has ended).
--
-- Every function keeps its name and signature. Schema head 36. Reversible; no table changes.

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
  v_l4_read text;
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
           -- REL-R1-DLT-001: a currency of the catalogue only; any other text names no currency and proves nothing
           (SELECT c.code FROM public.tfai_currency c
             WHERE c.code = upper(max(btrim(v.value)) FILTER (WHERE v.key = 'currency'))),
           max(btrim(v.value)) FILTER (WHERE v.key = 'account_last4' AND btrim(v.value) ~ '^[0-9]{4}$')
      INTO v_start, v_end, v_cur, v_l4
      FROM public.tfai_extracted_value v
     WHERE v.company_id = p_company AND v.record_id = rec.id
       AND v.key IN ('period_start', 'period_end', 'currency', 'account_last4') AND v.present
       AND public.tfai_value_usable_in(p_company, v.id);
    IF v_start > v_end THEN  -- REL-R1-DLT-001: a period that ends before it starts is no period
      v_start := NULL;
      v_end := NULL;
    END IF;
    -- REL-R1-DLT-001: the digits the reading shows, usable or not (the user has not rejected them): a claim
    SELECT right(regexp_replace(max(v.value), '[^0-9]', '', 'g'), 4) INTO v_l4_read
      FROM public.tfai_extracted_value v
     WHERE v.company_id = p_company AND v.record_id = rec.id AND v.key = 'account_last4' AND v.present
       AND v.state <> 'REJECTED';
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
  v_claim_here := coalesce(rec.account_last4 = v_acct_l4, false) OR coalesce(v_l4_read = v_acct_l4, false);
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
                                              WHEN rec.account_last4 IS NOT NULL OR v_l4_read <> '' THEN 'CLAIMED'
                                              ELSE 'NONE' END,
                              'period', CASE WHEN v_start IS NOT NULL AND v_end IS NOT NULL THEN 'ESTABLISHED'
                                             ELSE 'NONE' END),
                            'blocks', v_attr IN ('THIS_ACCOUNT', 'UNATTRIBUTED'));
END
$fn$;

-- REL-R1-KI-001
DO $do$
DECLARE
  patches text[] := ARRAY[
    'public.tfai_ledger_snapshot_status_do(uuid, jsonb)',
    $a$v_today date := public.tfai_clock()::date;$a$,
    $a$v_today date := public.tfai_today();$a$,
    'public.tfai_ledger_snapshot_status_do(uuid, jsonb)',
    $a$SELECT s.id, s.as_of::date AS as_of,$a$,
    $a$SELECT s.id, (s.as_of AT TIME ZONE 'America/Toronto')::date AS as_of,$a$,
    'public.tfai_intake_run_start_do(uuid, bigint, jsonb)',
    $a$v_today date := public.tfai_clock()::date;$a$,
    $a$v_today date := public.tfai_today();$a$];
  d text;
  i int;
BEGIN
  FOR i IN 1 .. cardinality(patches) / 3 LOOP
    d := pg_get_functiondef(patches[3 * i - 2]::regprocedure);
    IF (length(d) - length(replace(d, patches[3 * i - 1], ''))) / length(patches[3 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'REL-R1 delta patch of %: anchor is not found exactly once', patches[3 * i - 2];
    END IF;
    EXECUTE replace(d, patches[3 * i - 1], patches[3 * i]);
  END LOOP;
END
$do$;

REVOKE ALL ON FUNCTION public.tfai_recon_hold_attribution(uuid, uuid, uuid, date) FROM PUBLIC;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 36;
UPDATE public.tfai_instance SET schema_head = 36;
