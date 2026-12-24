-- WP-09b reverse: the functions only read; the mark of a drilled set stays. Refused once an identity was bound again after a restore.
DO $guard$
BEGIN
  IF EXISTS (SELECT 1 FROM public.tfai_connection GROUP BY provider, subject_sha256 HAVING count(*) > 1) THEN RAISE EXCEPTION 'E-RECOVERY-HISTORY'; END IF;
END
$guard$;
DROP FUNCTION tfai_bk.drill_record(jsonb);
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DROP FUNCTION public.tfai_op_recovery_config(), public.tfai_op_recovery_references(), public.tfai_op_recovery_compute(uuid), public.tfai_op_recovery_lineage(uuid, integer, uuid[]),
  public.tfai_op_recovery_open(uuid), public.tfai_op_recovery_intake(uuid, jsonb), public.tfai_op_recovery_companies();
DO $do$
DECLARE
  x text[];
  v_def text;
BEGIN
  FOREACH x SLICE 1 IN ARRAY ARRAY[
    ['public.tfai_api_signin(text, text, text)',
$a$WHERE provider = 'GOOGLE' AND subject_sha256 = p_subject_sha256
   ORDER BY revoked_at DESC NULLS FIRST LIMIT 1;  -- WP-09b: bound again after a restore$a$,
$a$WHERE provider = 'GOOGLE' AND subject_sha256 = p_subject_sha256;$a$],
    ['public.tfai_op_identity_bind(jsonb)',
$a$WHERE provider = 'GOOGLE' AND subject_sha256 = v_sub
              AND (revoked_at IS NULL OR user_id <> v_uid)) THEN  -- WP-09b: the same account may be bound again$a$,
$a$WHERE provider = 'GOOGLE' AND subject_sha256 = v_sub) THEN$a$],
    ['public.tfai_op_identity_bind(jsonb)',
$a$WHERE user_id = v_uid AND provider = 'GOOGLE' AND (revoked_at IS NULL OR subject_sha256 <> v_sub)) THEN$a$,
$a$WHERE user_id = v_uid AND provider = 'GOOGLE') THEN$a$]
  ] LOOP
    v_def := pg_get_functiondef(x[1]::regprocedure);
    IF (length(v_def) - length(replace(v_def, x[2], ''))) / length(x[2]) <> 1 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: %', x[1]; END IF;
    EXECUTE replace(v_def, x[2], x[3]);
  END LOOP;
END
$do$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DROP INDEX public.tfai_connection_subject;
ALTER TABLE public.tfai_connection ADD CONSTRAINT tfai_connection_provider_subject_sha256_key UNIQUE (provider, subject_sha256);
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 58;
UPDATE public.tfai_instance SET schema_head = 58;
