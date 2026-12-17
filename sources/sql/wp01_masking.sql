-- WP-01 account numbers and tax identifiers (FSD 1.0 FU-3 item 5, RB-REV-001; NFR-020; OD-054).
--
-- Masking v2, replacing the R0 step (T03-12, length-preserving, plain runs only). Every text that an extraction,
-- import or exception function writes passes it: a run of 8 or more digits, spaces or dashes allowed between the
-- digits, becomes "****" followed by its last four digits. Kept as written: a 9-digit run immediately followed by RT
-- and 4 digits (a BN15; a bank or card number never has that form), and, as tokens that are not account numbers, an
-- ISO calendar date (YYYY-MM-DD), a UUID (record ids in exception and audit text) and a hex digest. A run is whole
-- (it is never shortened to escape a rule) and is masked wherever it stands, also next to a full stop or a comma
-- ("No.12345678", "acct,12345678"). The one run kept is the integer part of a decimal amount (as in R0, tightened in
-- review WP01-REV-002): 8 to 12 digits, plain or grouped by thousands with single spaces, followed by a decimal
-- separator and one or two decimals that end the number ("12345678.90", "12 345 678,90"); a longer run or a run
-- grouped otherwise ("4111111111111111.00", "1234 5678 9012.50") is masked. Text written before WP-01 keeps its R0
-- masking.
--
-- Statement import by the account's last four digits (FU-3 item 5, Annex B §4 "Account numbers"): when the caller
-- names the account by its last four digits (and optionally its institution) instead of its id, the one ACTIVE
-- account of the company that matches is used; two or more matches hold the statement (E-ACCOUNT-AMBIGUOUS: nothing
-- is imported and the source stays EXTRACTED until the user names the account).
--
-- Exception text: the R0 exception tools and the match resolution stored the note, reason and evidence as typed. The
-- masking step now runs in triggers on the tables that hold that text (tfai_exception, tfai_manual_match), so it
-- applies to every writer, whatever the call path (review WP01-REV-003); the R0 exception tools are unchanged. Settings
-- free text is masked by the settings functions of the proposals app (F-029, F-154); an alias (F-060) or reference
-- (F-150) holding such a run is refused there.
-- Executed by tfai_migrator; functions owned by tfai_svc.

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- The tokens kept as written: a UUID, an ISO calendar date, a BN15, and a hex digest (40 or 64 lower-case hex
-- characters, SHA-1 or SHA-256) that a function writes next to a record (no account number is that long)
CREATE FUNCTION public.tfai_mask_kept() RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT '(?<![0-9A-Za-z-])[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}(?![0-9A-Za-z-])'
      || '|(?<![0-9-])[0-9]{4}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12][0-9]|3[01])(?![0-9]|-[0-9])'
      || '|(?<![0-9])[0-9]{9}RT[0-9]{4}(?![0-9])'
      || '|(?<![0-9A-Za-z])(?:[0-9a-f]{64}|[0-9a-f]{40})(?![0-9A-Za-z])'
$fn$;

-- The integer part of a decimal amount, not an account number (WP01-REV-002): the whole run is 8 to 12 digits, plain
-- or grouped by thousands with single spaces, and the text after it starts with a decimal separator and one or two
-- decimals that end the number
CREATE FUNCTION public.tfai_mask_amount(p_run text, p_after text) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT (p_run ~ '^[0-9]{8,12}$' OR p_run ~ '^[0-9]{1,3}( [0-9]{3}){2,3}$')
         AND coalesce(p_after, '') ~ '^[.,][0-9]{1,2}(?![0-9]|[.,][0-9])'
$fn$;

-- One piece of text without protected tokens: every whole run of 8 or more digits (a single space or dash allowed
-- between two digits) becomes **** and its last four digits, unless it is the integer part of a decimal amount
CREATE FUNCTION public.tfai_mask_runs(p text) RETURNS text
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  m text[];
  v_out text := '';
  v_rest text := coalesce(p, '');
  v_after text;
  v_pos int;
BEGIN
  LOOP
    m := regexp_match(v_rest, '(^|[^0-9])([0-9](?:[ -]?[0-9]){7,})');  -- greedy, nothing after it: the whole run
    EXIT WHEN m IS NULL;
    v_pos := strpos(v_rest, m[1] || m[2]);
    v_after := substr(v_rest, v_pos + length(m[1]) + length(m[2]));
    v_out := v_out || substr(v_rest, 1, v_pos - 1) || m[1]
             || CASE WHEN public.tfai_mask_amount(m[2], v_after) THEN m[2]
                     ELSE '****' || right(regexp_replace(m[2], '[^0-9]', '', 'g'), 4) END;
    v_rest := v_after;
  END LOOP;
  RETURN v_out || v_rest;
END
$fn$;

-- FU-3 item 5 masking step (same name and signature as R0, so every R0 writer uses it)
CREATE OR REPLACE FUNCTION public.tfai_mask_digits(p text) RETURNS text
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k constant text := public.tfai_mask_kept();
  pieces text[];
  kept text[];
  v_out text;
  i int;
BEGIN
  IF p IS NULL THEN RETURN ''; END IF;  -- as R0 (coalesce)
  pieces := regexp_split_to_array(p, k);
  SELECT coalesce(array_agg(x[1] ORDER BY n), '{}') INTO kept FROM regexp_matches(p, '(' || k || ')', 'g')
    WITH ORDINALITY t(x, n);
  v_out := public.tfai_mask_runs(pieces[1]);
  FOR i IN 1 .. cardinality(kept) LOOP
    v_out := v_out || kept[i] || public.tfai_mask_runs(pieces[i + 1]);
  END LOOP;
  RETURN v_out;
END
$fn$;

-- NFR-020 (b): the runs of 8 or more digits (separators allowed) left in a text, outside the kept tokens: exactly the
-- runs the masking step would mask
CREATE FUNCTION public.tfai_digit_runs(p text) RETURNS text[]
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  m text[];
  v_runs text[] := '{}';
  v_rest text := regexp_replace(coalesce(p, ''), public.tfai_mask_kept(), ' ', 'g');
BEGIN
  LOOP
    m := regexp_match(v_rest, '(^|[^0-9])([0-9](?:[ -]?[0-9]){7,})');
    EXIT WHEN m IS NULL;
    v_rest := substr(v_rest, strpos(v_rest, m[1] || m[2]) + length(m[1]) + length(m[2]));
    IF NOT public.tfai_mask_amount(m[2], v_rest) THEN
      v_runs := v_runs || m[2];
    END IF;
  END LOOP;
  RETURN v_runs;
END
$fn$;

-- The string values of the named keys of a tool input, masked (other keys and non-string values unchanged)
CREATE FUNCTION public.tfai_mask_keys(p jsonb, p_keys text[]) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN jsonb_typeof(p) <> 'object' THEN p
              ELSE p || coalesce((SELECT jsonb_object_agg(k, public.tfai_mask_digits(p->>k)) FROM unnest(p_keys) k
                                   WHERE jsonb_typeof(p->k) = 'string'), '{}') END
$fn$;

-- Statement import: the account named by id, or by its last four digits and optionally its institution. The R0 import
-- stays as tfai_r0_statement_import and this wrapper runs it as the caller, so the application role keeps EXECUTE on
-- it. Calling it directly bypasses nothing (WP01-REV-003): it makes the same permission check and masks the lines
-- itself; only the last-four lookup is the wrapper's. No tool of the catalogue (tfai_tool.fn) names a tfai_r0_
-- function; the test suite checks it.
ALTER FUNCTION public.tfai_tool_statement_import(jsonb) RENAME TO tfai_r0_statement_import;
CREATE FUNCTION public.tfai_tool_statement_import(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_ids uuid[];
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  IF NOT p ? 'account_id' AND p ? 'account_last4' THEN
    IF NOT public.tfai_field_valid('F-064', p->'account_last4') THEN
      PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-064', 'field', 'account_last4'));
    END IF;
    IF p ? 'institution' AND NOT public.tfai_field_valid('F-062', p->'institution') THEN
      PERFORM public.tfai_refuse('E-FIELD-RULE', jsonb_build_object('rule', 'F-062', 'field', 'institution'));
    END IF;
    SELECT coalesce(array_agg(a.id ORDER BY a.created_at), '{}') INTO v_ids FROM public.tfai_account a
     WHERE a.company_id = public.tfai_ctx_company_id() AND a.status = 'ACTIVE'
       AND right(a.masked_identifier, 4) = p->>'account_last4'  -- R0 rows keep a star per hidden character
       AND (NOT p ? 'institution' OR lower(a.institution) = lower(p->>'institution'));
    IF cardinality(v_ids) = 0 THEN
      RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
    END IF;
    IF cardinality(v_ids) > 1 THEN  -- held: nothing imported; the user names the account (by id or institution)
      PERFORM public.tfai_refuse('E-ACCOUNT-AMBIGUOUS', jsonb_build_object('field', 'account_last4'));
    END IF;
    RETURN public.tfai_r0_statement_import((p - 'account_last4' - 'institution')
                                           || jsonb_build_object('account_id', v_ids[1]));
  END IF;
  RETURN public.tfai_r0_statement_import(p);
END
$fn$;

-- Exception text (FU-3 item 5; WP01-REV-003): the note and reason in an exception's evidence, the reason and evidence
-- of its resolution, and the reason and evidence of a manual match resolution pass the masking step in the table's
-- own trigger, whatever function or statement writes them. A row written before WP-01 keeps its text: an update masks
-- only a value it changes (Annex B §4: existing rows are inventoried, never cleaned automatically). A restore loads
-- rows as stored (user triggers disabled).
CREATE FUNCTION public.tfai_exception_mask() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF TG_OP = 'INSERT' OR NEW.evidence_refs IS DISTINCT FROM OLD.evidence_refs THEN
    NEW.evidence_refs := public.tfai_mask_keys(NEW.evidence_refs, ARRAY['note', 'reason']);
  END IF;
  IF NEW.resolution_reason IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.resolution_reason IS DISTINCT FROM OLD.resolution_reason) THEN
    NEW.resolution_reason := public.tfai_mask_digits(NEW.resolution_reason);
  END IF;
  IF NEW.resolution_evidence IS NOT NULL
     AND (TG_OP = 'INSERT' OR NEW.resolution_evidence IS DISTINCT FROM OLD.resolution_evidence) THEN
    NEW.resolution_evidence := public.tfai_mask_digits(NEW.resolution_evidence);
  END IF;
  RETURN NEW;
END
$fn$;

CREATE FUNCTION public.tfai_manual_match_mask() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NEW.resolution_reason IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.resolution_reason IS DISTINCT FROM OLD.resolution_reason) THEN
    NEW.resolution_reason := public.tfai_mask_digits(NEW.resolution_reason);
  END IF;
  IF NEW.resolution_evidence IS NOT NULL
     AND (TG_OP = 'INSERT' OR NEW.resolution_evidence IS DISTINCT FROM OLD.resolution_evidence) THEN
    NEW.resolution_evidence := public.tfai_mask_digits(NEW.resolution_evidence);
  END IF;
  RETURN NEW;
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_mask_kept(), public.tfai_mask_amount(text, text), public.tfai_mask_runs(text),
  public.tfai_digit_runs(text), public.tfai_mask_keys(jsonb, text[]), public.tfai_tool_statement_import(jsonb),
  public.tfai_r0_statement_import(jsonb), public.tfai_exception_mask(), public.tfai_manual_match_mask() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_mask_kept(), public.tfai_mask_amount(text, text), public.tfai_mask_runs(text),
  public.tfai_digit_runs(text), public.tfai_mask_keys(jsonb, text[]), public.tfai_tool_statement_import(jsonb),
  public.tfai_r0_statement_import(jsonb), public.tfai_exception_mask(), public.tfai_manual_match_mask() TO tfai_app;
-- the masking step is a pure function: any role that writes exception text runs it through the triggers
GRANT EXECUTE ON FUNCTION public.tfai_mask_kept(), public.tfai_mask_amount(text, text), public.tfai_mask_runs(text),
  public.tfai_digit_runs(text), public.tfai_mask_keys(jsonb, text[]), public.tfai_mask_digits(text) TO tfai_migrator;
GRANT EXECUTE ON FUNCTION public.tfai_exception_mask(), public.tfai_manual_match_mask() TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- The masking triggers, created by the tables' owner
CREATE TRIGGER tfai_exception_mask BEFORE INSERT OR UPDATE ON public.tfai_exception
  FOR EACH ROW EXECUTE FUNCTION public.tfai_exception_mask();
CREATE TRIGGER tfai_manual_match_mask BEFORE INSERT OR UPDATE ON public.tfai_manual_match
  FOR EACH ROW EXECUTE FUNCTION public.tfai_manual_match_mask();
