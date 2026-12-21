-- WP-04 increment G, K3: a corrected file is a new version of its source (FSD 1.0 Part B FU-5, FU-16 §19, FU-21;
-- YIN-001, YIN-003; decision TFAI-DEC-R1B-001).
--
--   source version           a verified upload with the file name of an earlier verified upload of the company and
--                            other bytes is recorded with identity CHANGED and related_source_id naming the earlier
--                            one (R0 H-2 custody, unchanged). Both files are kept; neither is changed
--   correction               the reading of the new version may name the ACTIVE reading of the version it replaces in
--                            supersedes_record_id (WP-03 allowed only a reading of the same source). The replaced
--                            reading and its values become SUPERSEDED and stay readable; every result that rests on
--                            them is flagged STALE by the WP-03 dependency walk (FU-15); an approved result is never
--                            changed: it needs the user's confirmation again (or is flagged APPROVED_STALE once posted)
--   check exceptions         a passing correction resolves the BALANCE_MISMATCH, DOCUMENT_TOTAL_MISMATCH and
--                            CURRENCY_ARITHMETIC exceptions of the readings it supersedes, on whichever version of the
--                            source they were raised (FU-21: "resolved only by a superseding extraction that passes")
--
-- Executed by tfai_migrator; functions owned by tfai_svc. Nothing here deletes a row. Schema head 22.

GRANT CREATE ON SCHEMA public TO tfai_svc;  -- CREATE OR REPLACE of the patched functions needs it
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  patches text[] := ARRAY[
    'public.tfai_extraction_submit_do(uuid,bigint,jsonb)',
    $a$  -- a correction supersedes the source's ACTIVE record it names
  IF p ? 'supersedes_record_id' THEN
    v_old := public.tfai_uuid(p ->> 'supersedes_record_id');
    SELECT * INTO old FROM public.tfai_extraction_record
     WHERE company_id = p_company AND id = v_old AND source_id = src.id FOR UPDATE;$a$,
    $a$  -- a correction supersedes the ACTIVE record it names: of the source, or of the source version this file replaces
  -- (identity CHANGED, WP-04 G)
  IF p ? 'supersedes_record_id' THEN
    v_old := public.tfai_uuid(p ->> 'supersedes_record_id');
    SELECT * INTO old FROM public.tfai_extraction_record
     WHERE company_id = p_company AND id = v_old
       AND (source_id = src.id OR (src.identity_state = 'CHANGED' AND source_id = src.related_source_id)) FOR UPDATE;$a$,
    'public.tfai_extraction_statement_check()',
    $a$              WHERE x.company_id = NEW.company_id AND x.subject_type = 'SOURCE' AND x.subject_id = NEW.source_id$a$,
    $a$              WHERE x.company_id = NEW.company_id AND x.subject_type = 'SOURCE'
                AND (x.subject_id = NEW.source_id OR x.subject_id IN (  -- WP-04 G: the replaced source version
                       SELECT r.source_id FROM public.tfai_extraction_record r
                        WHERE r.company_id = NEW.company_id AND r.id = ANY (v_chain)))$a$];
  d text;
  i int;
BEGIN
  FOR i IN 1 .. cardinality(patches) / 3 LOOP
    d := pg_get_functiondef(patches[3 * i - 2]::regprocedure);
    IF (length(d) - length(replace(d, patches[3 * i - 1], ''))) / length(patches[3 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-04 G patch of %: anchor is not found exactly once', patches[3 * i - 2];
    END IF;
    EXECUTE replace(d, patches[3 * i - 1], patches[3 * i]);
  END LOOP;
END
$do$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 22;
UPDATE public.tfai_instance SET schema_head = 22;
