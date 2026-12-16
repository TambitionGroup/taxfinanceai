-- Reverse of wp01_masking.sql: the R0 masking step (T03-12), the R0 statement import and the R0 exception tools.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DROP FUNCTION public.tfai_tool_statement_import(jsonb);
ALTER FUNCTION public.tfai_r0_statement_import(jsonb) RENAME TO tfai_tool_statement_import;
DROP FUNCTION public.tfai_tool_exception_raise(jsonb);
ALTER FUNCTION public.tfai_r0_exception_raise(jsonb) RENAME TO tfai_tool_exception_raise;
DROP FUNCTION public.tfai_tool_exception_resolve(jsonb);
ALTER FUNCTION public.tfai_r0_exception_resolve(jsonb) RENAME TO tfai_tool_exception_resolve;
CREATE OR REPLACE FUNCTION public.tfai_mask_digits(p text) RETURNS text
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  m text[];
  v_out text := '';
  v_rest text := coalesce(p, '');
  v_pos int;
BEGIN
  LOOP
    m := regexp_match(v_rest, '(^|[^0-9.,])([0-9]{8,})(?![0-9]|[.,][0-9])');
    EXIT WHEN m IS NULL;
    v_pos := strpos(v_rest, m[1] || m[2]);
    v_out := v_out || substr(v_rest, 1, v_pos - 1) || m[1] || repeat('*', length(m[2]) - 4) || right(m[2], 4);
    v_rest := substr(v_rest, v_pos + length(m[1]) + length(m[2]));
  END LOOP;
  RETURN v_out || v_rest;
END
$fn$;
DROP FUNCTION public.tfai_mask_keys(jsonb, text[]);
DROP FUNCTION public.tfai_digit_runs(text);
DROP FUNCTION public.tfai_mask_runs(text);
DROP FUNCTION public.tfai_mask_kept();
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
