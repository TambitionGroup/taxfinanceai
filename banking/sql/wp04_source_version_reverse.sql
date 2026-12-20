-- Reverse of wp04_source_version.sql: a correction supersedes only a reading of the same source again; schema head
-- 21. Readings already recorded keep their supersession (the history never changes).
GRANT CREATE ON SCHEMA public TO tfai_svc;  -- CREATE OR REPLACE below needs it
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  patches text[] := ARRAY[
    'public.tfai_extraction_submit_do(uuid,bigint,jsonb)',
    $a$  -- a correction supersedes the ACTIVE record it names: of the source, or of the source version this file replaces
  -- (identity CHANGED, WP-04 G)
  IF p ? 'supersedes_record_id' THEN
    v_old := public.tfai_uuid(p ->> 'supersedes_record_id');
    SELECT * INTO old FROM public.tfai_extraction_record
     WHERE company_id = p_company AND id = v_old
       AND (source_id = src.id OR (src.identity_state = 'CHANGED' AND source_id = src.related_source_id)) FOR UPDATE;$a$,
    $a$  -- a correction supersedes the source's ACTIVE record it names
  IF p ? 'supersedes_record_id' THEN
    v_old := public.tfai_uuid(p ->> 'supersedes_record_id');
    SELECT * INTO old FROM public.tfai_extraction_record
     WHERE company_id = p_company AND id = v_old AND source_id = src.id FOR UPDATE;$a$,
    'public.tfai_extraction_statement_check()',
    $a$              WHERE x.company_id = NEW.company_id AND x.subject_type = 'SOURCE'
                AND (x.subject_id = NEW.source_id OR x.subject_id IN (  -- WP-04 G: the replaced source version
                       SELECT r.source_id FROM public.tfai_extraction_record r
                        WHERE r.company_id = NEW.company_id AND r.id = ANY (v_chain)))$a$,
    $a$              WHERE x.company_id = NEW.company_id AND x.subject_type = 'SOURCE' AND x.subject_id = NEW.source_id$a$];
  d text;
  i int;
BEGIN
  FOR i IN 1 .. cardinality(patches) / 3 LOOP
    d := pg_get_functiondef(patches[3 * i - 2]::regprocedure);
    IF (length(d) - length(replace(d, patches[3 * i - 1], ''))) / length(patches[3 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-04 G reverse patch of %: anchor is not found exactly once', patches[3 * i - 2];
    END IF;
    EXECUTE replace(d, patches[3 * i - 1], patches[3 * i]);
  END LOOP;
END
$do$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 21;
UPDATE public.tfai_instance SET schema_head = 21;
