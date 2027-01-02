-- Step 7 of the next version, the last part of the migration: the head of the schema, and no table without its place in the backup.
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 82;
UPDATE public.tfai_instance SET schema_head = 82;
-- Every call of a tool goes through this function. The planner cannot know how many rows a function of the database gives and takes a thousand, so that a page of a few hundred rows looks large enough to it
-- to be compiled first, which takes more time than the page itself (15.35). Inside a call nothing is compiled.
SET LOCAL ROLE tfai_svc;
ALTER FUNCTION public.tfai_api_call(text, jsonb, jsonb) SET jit = off;
RESET ROLE;
DO $cls$ DECLARE v jsonb := tfai_bk.class_check(); BEGIN IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v; END IF; END $cls$;
