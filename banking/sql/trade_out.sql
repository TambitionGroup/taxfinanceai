-- Step 7 of the next version, the last part of the migration: the head of the schema, and no table without its place in the backup.
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 82;
UPDATE public.tfai_instance SET schema_head = 82;
DO $cls$ DECLARE v jsonb := tfai_bk.class_check(); BEGIN IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v; END IF; END $cls$;
