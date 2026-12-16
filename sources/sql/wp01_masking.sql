-- WP-01 account numbers and tax identifiers (FSD 1.0 FU-3 item 5, RB-REV-001; NFR-020; OD-054).
--
-- Masking v2, replacing the R0 step (T03-12, length-preserving, plain runs only). Every text that an extraction,
-- import or exception function writes passes it: a run of 8 or more digits, spaces or dashes allowed between the
-- digits, becomes "****" followed by its last four digits. Kept as written: a 9-digit run immediately followed by RT
-- and 4 digits (a BN15; a bank or card number never has that form), and, as tokens that are not account numbers, an
-- ISO calendar date (YYYY-MM-DD), a UUID (record ids in exception and audit text) and a hex digest. A run that is the
-- integer part of a decimal amount is not a number to mask (as in R0). Text written before WP-01 keeps its R0 masking.
--
-- Statement import by the account's last four digits (FU-3 item 5, Annex B §4 "Account numbers"): when the caller
-- names the account by its last four digits (and optionally its institution) instead of its id, the one ACTIVE
-- account of the company that matches is used; two or more matches hold the statement (E-ACCOUNT-AMBIGUOUS: nothing
-- is imported and the source stays EXTRACTED until the user names the account).
--
-- Exception text: the R0 exception tools stored the note, reason and evidence as typed; they now pass the masking step
-- (wrappers keep the R0 functions as tfai_r0_*). Settings free text is masked by the settings functions of the
-- proposals app (F-029, F-154); an alias (F-060) or reference (F-150) holding such a run is refused there.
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

-- One piece of text without protected tokens: every run of 8 or more digits becomes **** and its last four digits
CREATE FUNCTION public.tfai_mask_runs(p text) RETURNS text
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  m text[];
  v_out text := '';
  v_rest text := coalesce(p, '');
  v_pos int;
  v_digits text;
BEGIN
  LOOP
    m := regexp_match(v_rest, '(^|[^0-9.,])([0-9](?:[ -]?[0-9]){7,})(?![0-9]|[.,][0-9])');
    EXIT WHEN m IS NULL;
    v_pos := strpos(v_rest, m[1] || m[2]);
    v_digits := regexp_replace(m[2], '[^0-9]', '', 'g');
    v_out := v_out || substr(v_rest, 1, v_pos - 1) || m[1] || '****' || right(v_digits, 4);
    v_rest := substr(v_rest, v_pos + length(m[1]) + length(m[2]));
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

-- NFR-020 (b): the runs of 8 or more digits (separators allowed) left in a text, outside the kept tokens
CREATE FUNCTION public.tfai_digit_runs(p text) RETURNS text[]
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(array_agg(m[1]), '{}')
    FROM regexp_matches(
           regexp_replace(coalesce(p, ''), public.tfai_mask_kept(), ' ', 'g'),
           '(?<![0-9.,])([0-9](?:[ -]?[0-9]){7,})(?![0-9]|[.,][0-9])', 'g') m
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

-- Statement import: the account named by id, or by its last four digits and optionally its institution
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

-- Exception text (FU-3 item 5): the note of a raised exception and the reason and evidence of a resolution pass the
-- masking step before the R0 function writes them (R0 stored them as typed)
ALTER FUNCTION public.tfai_tool_exception_raise(jsonb) RENAME TO tfai_r0_exception_raise;
CREATE FUNCTION public.tfai_tool_exception_raise(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('RAISE_EXCEPTION');
  RETURN public.tfai_r0_exception_raise(public.tfai_mask_keys(p, ARRAY['note']));
END
$fn$;

ALTER FUNCTION public.tfai_tool_exception_resolve(jsonb) RENAME TO tfai_r0_exception_resolve;
CREATE FUNCTION public.tfai_tool_exception_resolve(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('RESOLVE_EXCEPTION');
  RETURN public.tfai_r0_exception_resolve(public.tfai_mask_keys(p, ARRAY['reason', 'evidence']));
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_mask_kept(), public.tfai_mask_runs(text), public.tfai_digit_runs(text),
  public.tfai_mask_keys(jsonb, text[]), public.tfai_tool_statement_import(jsonb), public.tfai_r0_statement_import(jsonb),
  public.tfai_tool_exception_raise(jsonb), public.tfai_r0_exception_raise(jsonb),
  public.tfai_tool_exception_resolve(jsonb), public.tfai_r0_exception_resolve(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_mask_kept(), public.tfai_mask_runs(text), public.tfai_digit_runs(text),
  public.tfai_mask_keys(jsonb, text[]), public.tfai_tool_statement_import(jsonb), public.tfai_r0_statement_import(jsonb),
  public.tfai_tool_exception_raise(jsonb), public.tfai_r0_exception_raise(jsonb),
  public.tfai_tool_exception_resolve(jsonb), public.tfai_r0_exception_resolve(jsonb) TO tfai_app;
GRANT EXECUTE ON FUNCTION public.tfai_mask_kept(), public.tfai_mask_runs(text), public.tfai_digit_runs(text)
  TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
