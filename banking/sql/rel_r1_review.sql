-- Corrections of the release check TFAI-RR-REL-R1-001 (PR #65) to WP-05 and WP-06 (FSD 1.0 Part B FU-17, FU-18;
-- BNK-002, BNK-008, BNK-009, BNK-010, BNK-014, LED-002, LED-005, LED-006; decision TFAI-DEC-REL-R1-001).
--
--   REL-R1-REV-001   a held import (INCOMPLETE_STATEMENT, BNK-002) blocks the reconciliation of the account and month it
--                    may belong to. Each open hold is attributed when the report is made, from what the hold and the
--                    reading of its source show, never invented:
--                      OTHER_ACCOUNT   proven to belong to another account: the hold names another account, or the
--                                      reading's last four digits, currency or kind (bank or card) differ from this
--                                      account's (the same rules statement_import applies to place a statement)
--                      OTHER_PERIOD    the reading's period, from usable (confirmed or validated) values only, does not
--                                      meet the month
--                      IMPORTED        the source has its statement now (read again with a closing balance); that
--                                      statement's own checks apply
--                      THIS_ACCOUNT    the account evidence matches this account (and the period meets the month or is
--                                      not known): reason HELD_IMPORT
--                      UNATTRIBUTED    nothing shows which account it is: reason HELD_IMPORT_UNATTRIBUTED (fail closed,
--                                      shown as such until the user resolves the hold with exception_resolve)
--                    A run with HELD_IMPORT or HELD_IMPORT_UNATTRIBUTED is INCOMPLETE (or STALE) and not exportable as
--                    final. gates.held_imports lists every open hold with its attribution and whether it blocks.
--   REL-R1-REV-002   an outstanding ledger row of an earlier month (open LEDGER_ONLY, TIMING_DIFFERENCE or
--                    MATCH_DIFFERENCE member of the latest earlier run) that the month's ledger export no longer has is
--                    kept: it is an input row with not_observed (the snapshot it was last seen in and the export that
--                    omits it) and its origin month, becomes an open LEDGER_ONLY item that is never matched or paired,
--                    blocks the month (OPEN_ITEMS), is not part of the month-end ledger balance (the export no
--                    longer has it: its ledger_in amount is 0, so a disposition explains nothing) and carries
--                    forward until the user dispositions it with a reason, or a later month's run confirms its row.
--   REL-R1-REV-003   the ledger compare: an entry in both exports whose content differs is CHANGED only when every row
--                    date of it, in both exports, lies in the common coverage; an entry seen only in part by one export
--                    is EXCLUDED (not observed whole), never CHANGED and never a correction verification.
--
-- The functions keep their names and signatures: report_of and inputs are wrapped (the WP-05/WP-06 versions are kept
-- under the names tfai_recon_report_of_wp06f and tfai_recon_inputs_wp05), the run, resolve and compare functions are
-- patched at exact anchors, the entry-change helper is replaced. Schema head 34. Reversible; no table changes.

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------------------- 1. REL-R1-REV-001 held imports
-- the attribution of one open INCOMPLETE_STATEMENT hold to an account and month
CREATE FUNCTION public.tfai_recon_hold_attribution(p_company uuid, p_exception uuid, p_account uuid, p_month date)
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

-- the reconciliation report (WP-05, WP-06 F): the held imports gate COMPLETE
ALTER FUNCTION public.tfai_recon_report_of(uuid, uuid, boolean) RENAME TO tfai_recon_report_of_wp06f;
CREATE FUNCTION public.tfai_recon_report_of(p_company uuid, p_run uuid, p_stale boolean) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v jsonb := public.tfai_recon_report_of_wp06f(p_company, p_run, p_stale);
  r public.tfai_recon_run;
  h jsonb;
  v_add text[] := '{}';
BEGIN
  IF v IS NULL THEN RETURN v; END IF;
  SELECT * INTO r FROM public.tfai_recon_run WHERE company_id = p_company AND id = p_run;
  SELECT coalesce(jsonb_agg(public.tfai_recon_hold_attribution(p_company, e.id, r.account_id, r.month)
                            ORDER BY e.raised_at, e.id), '[]'::jsonb)
    INTO h FROM public.tfai_exception e
   WHERE e.company_id = p_company AND e.code = 'INCOMPLETE_STATEMENT' AND e.status = 'OPEN'
     AND e.subject_type = 'SOURCE';
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(h) x WHERE x ->> 'attribution' = 'THIS_ACCOUNT') THEN
    v_add := v_add || 'HELD_IMPORT'::text;
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(h) x WHERE x ->> 'attribution' = 'UNATTRIBUTED') THEN
    v_add := v_add || 'HELD_IMPORT_UNATTRIBUTED'::text;
  END IF;
  v := jsonb_set(v, '{gates,held_imports}', h);
  IF cardinality(v_add) = 0 THEN RETURN v; END IF;
  RETURN v || jsonb_build_object('reasons', (v -> 'reasons') || to_jsonb(v_add),
                                 'state', CASE WHEN v ->> 'state' = 'STALE' THEN 'STALE' ELSE 'INCOMPLETE' END,
                                 'exportable_as_final', false);
END
$fn$;

-- ---------------------------------------------------------------------------- 2. REL-R1-REV-002 rows not observed
-- the inputs of a run (WP-05): an outstanding row of the latest earlier run that the export no longer has is kept
ALTER FUNCTION public.tfai_recon_inputs(uuid, uuid, date) RENAME TO tfai_recon_inputs_wp05;
CREATE FUNCTION public.tfai_recon_inputs(p_company uuid, p_account uuid, p_month date) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v jsonb := public.tfai_recon_inputs_wp05(p_company, p_account, p_month);
  earlier public.tfai_recon_run;
  v_fps text[];
  v_add jsonb;
BEGIN
  SELECT r.* INTO earlier FROM public.tfai_recon_run r
   WHERE r.company_id = p_company AND r.account_id = p_account AND r.month < p_month
   ORDER BY r.month DESC, r.run_no DESC LIMIT 1;
  IF earlier.id IS NULL THEN RETURN v; END IF;
  v_fps := ARRAY(SELECT r.fingerprint FROM public.tfai_recon_rows(p_company, (v ->> 'snapshot_id')::uuid,
                                                                  v ->> 'ledger_account_code', v ->> 'account_kind') r);
  SELECT jsonb_agg(jsonb_build_object(
           'id', m.member_id, 'date', m.on_date, 'signed', m.signed_minor, 'currency', i.currency,
           'refs', '[]'::jsonb, 'grp', NULL, 'fp', m.fingerprint,
           'outstanding', jsonb_build_object('fp', m.fingerprint,
                                             'origin_month', coalesce(i.evidence #>> '{outstanding,origin_month}',
                                                                      to_char(earlier.month, 'YYYY-MM'))),
           'resolved_later', (SELECT jsonb_build_object('month', to_char(lr.month, 'YYYY-MM'))
                                FROM public.tfai_recon_run lr
                                JOIN public.tfai_recon_item li ON li.company_id = lr.company_id AND li.run_id = lr.id
                                JOIN public.tfai_recon_member lm ON lm.company_id = li.company_id AND lm.item_id = li.id
                                 AND lm.side = 'LEDGER'
                               WHERE lr.company_id = p_company AND lr.account_id = p_account AND lr.month > p_month
                                 AND lr.run_no = (SELECT max(x.run_no) FROM public.tfai_recon_run x
                                                   WHERE x.company_id = lr.company_id AND x.account_id = lr.account_id
                                                     AND x.month = lr.month)
                                 AND lm.fingerprint = m.fingerprint
                                 AND public.tfai_recon_item_state(li.company_id, li.id, li.class) IN ('CONFIRMED', 'PAIRED')
                               ORDER BY lr.month LIMIT 1),
           'not_observed', jsonb_build_object(
             'last_seen_snapshot_id', coalesce(i.evidence #>> '{not_observed,last_seen_snapshot_id}',
                                               earlier.snapshot_id::text),
             'snapshot_id', v ->> 'snapshot_id', 'from_run_id', earlier.id))
         ORDER BY m.on_date, m.fingerprint)
    INTO v_add
    FROM public.tfai_recon_item i JOIN public.tfai_recon_member m
      ON m.company_id = i.company_id AND m.item_id = i.id AND m.side = 'LEDGER'
   WHERE i.company_id = p_company AND i.run_id = earlier.id
     AND i.class IN ('LEDGER_ONLY', 'TIMING_DIFFERENCE', 'MATCH_DIFFERENCE')
     AND public.tfai_recon_item_state(i.company_id, i.id, i.class) = 'OPEN'
     AND NOT m.fingerprint = ANY (v_fps);
  IF v_add IS NULL THEN RETURN v; END IF;
  RETURN jsonb_set(v, '{rows}', (v -> 'rows') || v_add);
END
$fn$;

-- the run (WP-05): a row not observed is an open LEDGER_ONLY item, after the decisions carried from the previous run
-- (so a disposition of it carries while its content is unchanged) and before the matching passes (never matched)
DO $do$
DECLARE
  d text := pg_get_functiondef('public.tfai_recon_run_do(uuid, bigint, jsonb)'::regprocedure);
  a text := $a$  -- pass 1 Exact (lines that are not transfers)$a$;
  b text := $a$  -- REL-R1-REV-002: an outstanding row the export no longer has is kept, open, and never matched
  FOR j IN 1 .. nl LOOP
    CONTINUE WHEN l_used[j] OR NOT (inp -> 'rows' -> (j - 1)) ? 'not_observed';
    l_used[j] := true;
    items := items || jsonb_build_array(jsonb_build_object('class', 'LEDGER_ONLY', 'b', '[]'::jsonb, 'l', jsonb_build_array(j),
                                                           'currency', l_cur[j],
                                                           'evidence', jsonb_build_object('not_observed',
                                                             inp -> 'rows' -> (j - 1) -> 'not_observed')));
  END LOOP;
  -- pass 1 Exact (lines that are not transfers)$a$;
  -- the row is not in the export's balance: its ledger amount is shown, but none of it is in the month-end ledger
  c text := $a$    v_lin := coalesce((SELECT sum(l_amt[s]) FROM unnest(v_lset) s WHERE l_date[s] <= v_me), 0);$a$;
  e text := $a$    v_lin := coalesce((SELECT sum(l_amt[s]) FROM unnest(v_lset) s WHERE l_date[s] <= v_me
                                     AND NOT (inp -> 'rows' -> (s - 1)) ? 'not_observed'), 0);  -- REL-R1-REV-002$a$;
BEGIN
  IF (length(d) - length(replace(d, a, ''))) / length(a) <> 1 OR (length(d) - length(replace(d, c, ''))) / length(c) <> 1 THEN
    RAISE EXCEPTION 'E-PATCH-ANCHOR: tfai_recon_run_do';
  END IF;
  EXECUTE replace(replace(d, a, b), c, e);
END
$do$;

-- match_resolve (WP-05): a row not observed is never paired with a line (it is dispositioned)
DO $do$
DECLARE
  d text := pg_get_functiondef('public.tfai_recon_resolve_do(uuid, bigint, jsonb)'::regprocedure);
  a text := $a$OR it.evidence ? 'resolved_later' OR it.evidence ? 'not_comparable'
         OR public.tfai_recon_item_state(p_company, it.id, it.class) <> 'OPEN' THEN$a$;
  b text := $a$OR it.evidence ? 'resolved_later' OR it.evidence ? 'not_comparable'
         OR it.evidence ? 'not_observed'  -- REL-R1-REV-002
         OR public.tfai_recon_item_state(p_company, it.id, it.class) <> 'OPEN' THEN$a$;
BEGIN
  IF (length(d) - length(replace(d, a, ''))) / length(a) <> 1 THEN
    RAISE EXCEPTION 'E-PATCH-ANCHOR: tfai_recon_resolve_do';
  END IF;
  EXECUTE replace(d, a, b);
END
$do$;

-- ---------------------------------------------------------------------------- 3. REL-R1-REV-003 entries seen in part
-- what one entry is to the comparison; p_dates holds the row dates of the entry in both exports, in any order
CREATE OR REPLACE FUNCTION public.tfai_ledger_entry_change(p_old text, p_new text, p_old_sha text, p_new_sha text,
                                                           p_dates jsonb, p_from date, p_to date) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN p_old IS NOT NULL AND p_new IS NOT NULL AND p_old_sha = p_new_sha THEN 'UNCHANGED'
              WHEN d.lo >= p_from AND d.hi <= p_to THEN
                CASE WHEN p_old IS NOT NULL AND p_new IS NOT NULL THEN 'CHANGED'
                     WHEN p_old IS NULL THEN 'ADDED' ELSE 'REMOVED' END
              ELSE 'EXCLUDED' END
    FROM (SELECT min(x::date) AS lo, max(x::date) AS hi FROM jsonb_array_elements_text(p_dates) x) d
$fn$;

DO $do$
DECLARE
  d text := pg_get_functiondef('public.tfai_ledger_compare_do(uuid, bigint, jsonb)'::regprocedure);
  a text := $a$coalesce(o.dates, n.dates)$a$;
  b text := $a$coalesce(o.dates, '[]'::jsonb) || coalesce(n.dates, '[]'::jsonb)$a$;
BEGIN
  IF (length(d) - length(replace(d, a, ''))) / length(a) <> 2 THEN
    RAISE EXCEPTION 'E-PATCH-ANCHOR: tfai_ledger_compare_do';
  END IF;
  EXECUTE replace(d, a, b);
END
$do$;

REVOKE ALL ON FUNCTION public.tfai_recon_hold_attribution(uuid, uuid, uuid, date),
  public.tfai_recon_report_of(uuid, uuid, boolean), public.tfai_recon_inputs(uuid, uuid, date) FROM PUBLIC;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 34;
UPDATE public.tfai_instance SET schema_head = 34;
