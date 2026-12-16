-- WP-00 scope guard, database part (FSD 1.0 FU-24 item 3; CORE-016; scenario AT-065).
--
-- Every T2-related output carries the canonical marker DRAFT - prepared for CPA review - not filed in its content
-- and at the start of its file name: ASCII hyphen-minus (U+002D), single spaces, compared byte-exact with no
-- normalization (RB-REV-012). The registry of T2-related output kinds is empty until R4 adds the T2 outputs; every
-- export function of such a kind calls tfai_draft_marker_check before it returns or writes the output.

CREATE TABLE public.tfai_t2_output_kind (
  kind text PRIMARY KEY CHECK (kind ~ '^[A-Z][A-Z0-9_]{2,62}$'),
  description text NOT NULL CHECK (length(btrim(description)) > 0),
  basis text NOT NULL CHECK (length(btrim(basis)) > 0),   -- requirement and FSD unit that added the kind
  created_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON public.tfai_t2_output_kind FROM PUBLIC;
GRANT SELECT ON public.tfai_t2_output_kind TO tfai_svc;  -- rows are added by migrations only

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

CREATE FUNCTION public.tfai_draft_marker() RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT 'DRAFT - prepared for CPA review - not filed'::text $fn$;

-- Refuses (E-DRAFT-MARKER) an output of a registered T2-related kind unless the exact marker bytes start the file
-- name and occur in the content. Outputs of other kinds pass unchanged. Comparison is on UTF-8 bytes: an en or em
-- dash, a doubled space, a non-breaking space or another letter case is not the marker.
CREATE FUNCTION public.tfai_draft_marker_check(p_kind text, p_file_name text, p_content bytea) RETURNS void
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_marker bytea := convert_to(public.tfai_draft_marker(), 'UTF8');
BEGIN
  IF p_kind IS NULL OR p_file_name IS NULL OR p_content IS NULL THEN
    RAISE EXCEPTION 'E-INPUT-OUTPUT' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM 1 FROM public.tfai_t2_output_kind WHERE kind = p_kind;
  IF NOT FOUND THEN
    RETURN;
  END IF;
  IF substring(convert_to(p_file_name, 'UTF8') FROM 1 FOR length(v_marker)) IS DISTINCT FROM v_marker
     OR position(v_marker IN p_content) = 0 THEN
    RAISE EXCEPTION 'E-DRAFT-MARKER' USING ERRCODE = 'TFA01',
      DETAIL = format('Output kind %s must carry the marker "%s" at the start of its file name and in its content.',
                      p_kind, public.tfai_draft_marker());
  END IF;
END
$fn$;

-- only the export functions (owned by tfai_svc) call these; the runtime role has no direct use for them
REVOKE ALL ON FUNCTION public.tfai_draft_marker(), public.tfai_draft_marker_check(text, text, bytea) FROM PUBLIC;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
