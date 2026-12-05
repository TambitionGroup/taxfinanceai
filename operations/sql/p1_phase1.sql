-- TFAI-DEC-MVP-DEV-06H (phase 1), package P1.
-- H-02 platform neutrality: the compliance path of the assistant's Drive connector is AI_DRIVE_CONNECTOR (Claude or
-- ChatGPT, whichever the Owner uses); a new path OPERATOR_COPY covers the Operator command that copies an INBOX file
-- into a writer-created PROCESSED root (tfai_drive_copy) for an assistant that cannot copy Drive files. A new piece of
-- evidence in a REAL instance needs one of the two PERMITTED.
-- H-03 phase-1 admission: the Owner records one phase-1 waiver (typed phrase, decision TFAI-DEC-MVP-DEV-06H) while
-- the instance is SYNTHETIC; tfai_op_admit then admits without the drill receipt and its backup attestation. Every
-- other admission check is unchanged.
-- Executed by tfai_migrator; new objects owned by tfai_svc like the H-2 objects. No compliance decision exists on any
-- deployed instance (phase 1), so the path renaming needs no data migration; an earlier decision naming the old path
-- simply no longer covers AI_DRIVE_CONNECTOR (the Owner decides again).

-- tables: created by tfai_migrator like the other §11 tables, tfai_svc may read and insert
CREATE TABLE public.tfai_phase1_waiver (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  instance_uid uuid NOT NULL,
  decision_ref text NOT NULL CHECK (decision_ref = 'TFAI-DEC-MVP-DEV-06H'),
  reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 1 AND 2000),
  recorded_by_id integer NOT NULL REFERENCES public.auth_user (id)
);
CREATE UNIQUE INDEX tfai_phase1_waiver_one ON public.tfai_phase1_waiver ((true));
REVOKE ALL ON public.tfai_phase1_waiver FROM PUBLIC;
GRANT SELECT, INSERT ON public.tfai_phase1_waiver TO tfai_svc;
CREATE TRIGGER tfai_phase1_waiver_immutable BEFORE UPDATE OR DELETE ON public.tfai_phase1_waiver
  FOR EACH ROW EXECUTE FUNCTION public.tfai_export_immutable();

ALTER TABLE public.tfai_admission ALTER COLUMN backup_attestation_id DROP NOT NULL,
  ALTER COLUMN drill_receipt_id DROP NOT NULL,
  ADD COLUMN phase1_waiver_id uuid REFERENCES public.tfai_phase1_waiver (id),
  ADD CONSTRAINT tfai_admission_drill_or_waiver
    CHECK ((drill_receipt_id IS NOT NULL AND backup_attestation_id IS NOT NULL) OR phase1_waiver_id IS NOT NULL);

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------- H-02: compliance paths
CREATE OR REPLACE FUNCTION public.tfai_compliance_paths() RETURNS text[]
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT ARRAY['AI_DRIVE_CONNECTOR', 'OPERATOR_COPY', 'VERIFIER', 'EXPORT_WRITER', 'DATABASE_RETENTION',
               'INDEPENDENT_BACKUP', 'DISCONNECTION_HANDLING']
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_op_compliance_reopen(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_uid integer := public.tfai_instance_owner(p->>'owner_email');
  v_paths jsonb := '{}'::jsonb;
  k text;
  v_id bigint;
  v_reason text := left(btrim(coalesce(p->>'reason', '')), 2000);
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-compliance', 0));  -- REV-022 H2I-B03: waits for checked commits
  IF v_uid IS NULL THEN RAISE EXCEPTION 'E-AUTH-OWNER' USING ERRCODE = 'TFA01'; END IF;
  IF jsonb_typeof(p->'paths') <> 'array' OR jsonb_array_length(p->'paths') = 0 OR v_reason = '' THEN
    RAISE EXCEPTION 'E-COMPLIANCE-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  FOR k IN SELECT jsonb_array_elements_text(p->'paths') LOOP
    IF NOT k = ANY (public.tfai_compliance_paths()) THEN RAISE EXCEPTION 'E-COMPLIANCE-INPUT' USING ERRCODE = 'TFA01'; END IF;
    v_paths := v_paths || jsonb_build_object(k, 'REOPENED');
  END LOOP;
  -- the assistant's Drive connector cannot be switched off here: the Owner confirms having disconnected it in the
  -- assistant (Claude or ChatGPT)
  IF v_paths ? 'AI_DRIVE_CONNECTOR' AND coalesce(p->>'connector_disconnected', '') <> 'true' THEN
    RAISE EXCEPTION 'E-COMPLIANCE-CONNECTOR' USING ERRCODE = 'TFA01';
  END IF;
  INSERT INTO public.tfai_compliance_event (kind, decided_by_id, paths, reason, connector_disconnected_confirmed)
  VALUES ('REOPEN', v_uid, v_paths, v_reason, coalesce(p->>'connector_disconnected', '') = 'true')
  RETURNING id INTO v_id;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, v_uid, 'OPERATOR', 'COMPLIANCE_REOPENED', 'compliance:' || v_id, jsonb_build_object('paths', v_paths));
  RETURN jsonb_build_object('compliance_event_id', v_id, 'paths', v_paths);
END
$fn$;

-- a new piece of evidence in a REAL instance: the file reached 30-Processed through the assistant's Drive connector
-- or through tfai_drive_copy, so one of the two paths must be PERMITTED (the error of the assistant path otherwise)
CREATE OR REPLACE FUNCTION public.tfai_gate_data_class() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_class text := (SELECT data_class FROM public.tfai_instance WHERE id = 1);
BEGIN
  IF TG_OP = 'UPDATE' AND NOT (NEW.integrity_state = 'VERIFIED' AND OLD.integrity_state IS DISTINCT FROM 'VERIFIED') THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'INSERT' AND (NEW.integrity_state IS DISTINCT FROM 'PENDING' OR session_user <> 'tfai_app') THEN
    RETURN NEW;  -- restores, legacy rows and the Operator's drill candidate: no new evidence from the runtime
  END IF;
  IF v_class <> 'REAL' AND NOT public.tfai_company_is_drill(NEW.company_id) THEN
    RAISE EXCEPTION 'E-DATA-CLASS' USING ERRCODE = 'TFA01';  -- no real evidence before admission (§11)
  END IF;
  IF v_class = 'REAL' AND TG_OP = 'INSERT' THEN
    PERFORM pg_advisory_xact_lock_shared(hashtextextended('tfai-compliance', 0));
    IF public.tfai_compliance_status('OPERATOR_COPY') IS DISTINCT FROM 'PERMITTED' THEN
      PERFORM public.tfai_compliance_require('AI_DRIVE_CONNECTOR', NEW.company_id);
    END IF;
  END IF;
  RETURN NEW;
END
$fn$;

-- ---------------------------------------------------------------- H-02: writer-created PROCESSED root
-- before tfai_processed_root_init creates the folder: the registry lock (exclusive) and no current PROCESSED root
CREATE FUNCTION public.tfai_op_processed_root_prepare(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_uuid(p->>'company_id');
BEGIN
  IF v_cid IS NULL OR NOT EXISTS (SELECT 1 FROM public.tfai_company WHERE id = v_cid) THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM pg_advisory_xact_lock(public.tfai_root_lock_key());
  IF EXISTS (SELECT 1 FROM public.tfai_drive_root WHERE company_id = v_cid AND role = 'PROCESSED' AND valid_to IS NULL) THEN
    RAISE EXCEPTION 'E-PROCESSED-ROOT-EXISTS' USING ERRCODE = 'TFA01';
  END IF;
  PERFORM public.tfai_op_operation_require('OPERATOR_COPY', v_cid);
  RETURN jsonb_build_object('company_id', v_cid);
END
$fn$;

-- ---------------------------------------------------------------- H-03: phase-1 waiver
-- the Owner's typed waiver; only while SYNTHETIC, once per instance
CREATE FUNCTION public.tfai_op_phase1_waive(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  i public.tfai_instance;
  v_uid integer := public.tfai_instance_owner(p->>'owner_email');
  v_reason text := btrim(coalesce(p->>'reason', ''));
  v_id uuid;
BEGIN
  PERFORM pg_advisory_xact_lock(public.tfai_backup_lock_key());
  SELECT * INTO i FROM public.tfai_instance WHERE id = 1 FOR UPDATE;
  IF v_uid IS NULL THEN RAISE EXCEPTION 'E-AUTH-OWNER' USING ERRCODE = 'TFA01'; END IF;
  IF i.data_class <> 'SYNTHETIC' THEN RAISE EXCEPTION 'E-WAIVER-STATE: already admitted' USING ERRCODE = 'TFA01'; END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_phase1_waiver) THEN
    RAISE EXCEPTION 'E-WAIVER-STATE: already recorded' USING ERRCODE = 'TFA01';
  END IF;
  IF coalesce(p->>'decision_ref', '') <> 'TFAI-DEC-MVP-DEV-06H' OR v_reason = '' OR length(v_reason) > 2000 THEN
    RAISE EXCEPTION 'E-WAIVER-INPUT' USING ERRCODE = 'TFA01';
  END IF;
  IF coalesce(p->>'authorization', '') <> 'WAIVE RECOVERY DRILL ' || i.instance_uid THEN
    RAISE EXCEPTION 'E-WAIVER-AUTHORIZATION' USING ERRCODE = 'TFA01';
  END IF;
  INSERT INTO public.tfai_phase1_waiver (instance_uid, decision_ref, reason, recorded_by_id)
  VALUES (i.instance_uid, 'TFAI-DEC-MVP-DEV-06H', v_reason, v_uid)
  RETURNING id INTO v_id;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, v_uid, 'OPERATOR', 'PHASE1_WAIVER_RECORDED', 'phase1_waiver:' || v_id,
          jsonb_build_object('decision_ref', 'TFAI-DEC-MVP-DEV-06H'));
  RETURN jsonb_build_object('phase1_waiver_id', v_id);
END
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_op_admission_state() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH r AS (SELECT * FROM public.tfai_drill_receipt ORDER BY recorded_at DESC, id DESC LIMIT 1)
  SELECT jsonb_build_object(
    'instance', (SELECT jsonb_build_object('instance_uid', i.instance_uid, 'deploy_epoch', i.deploy_epoch,
                                           'data_class', i.data_class, 'contract_digest', public.tfai_contract_digest(),
                                           'schema_head', i.schema_head, 'mode', i.mode)
                   FROM public.tfai_instance i WHERE i.id = 1),
    'deployment', (SELECT to_jsonb(d) FROM public.tfai_deployment d ORDER BY d.id DESC LIMIT 1),
    'backup_attestation', (SELECT jsonb_build_object('id', a.id, 'company_id', a.company_id, 'attested_at', a.attested_at,
                                                     'manifest_sha256', a.manifest_sha256, 'covered', a.covered,
                                                     'latest_of_company', NOT EXISTS (
                                                       SELECT 1 FROM public.tfai_backup_attestation n
                                                        WHERE n.company_id = a.company_id
                                                          AND (n.attested_at, n.id) > (a.attested_at, a.id)))
                             FROM public.tfai_backup_attestation a JOIN r ON a.id = r.backup_attestation_id),
    'drill_receipt', (SELECT to_jsonb(r) FROM r),
    'compliance', (SELECT to_jsonb(e) FROM public.tfai_compliance_event e ORDER BY e.id DESC LIMIT 1),
    'phase1_waiver', (SELECT jsonb_build_object('id', w.id, 'instance_uid', w.instance_uid, 'decision_ref', w.decision_ref,
                                                'recorded_at', w.recorded_at)
                        FROM public.tfai_phase1_waiver w))
$fn$;

CREATE OR REPLACE FUNCTION public.tfai_op_admit(p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  i public.tfai_instance;
  d public.tfai_deployment;
  r public.tfai_drill_receipt;
  c public.tfai_compliance_event;
  w public.tfai_phase1_waiver;
  v_att uuid;
  v_uid integer := public.tfai_instance_owner(p->>'owner_email');
  v_bundle text := coalesce(p->>'bundle_sha256', '');
  v_waived boolean;
  v_id uuid;
BEGIN
  PERFORM pg_advisory_xact_lock(public.tfai_backup_lock_key());
  SELECT * INTO i FROM public.tfai_instance WHERE id = 1 FOR UPDATE;
  IF v_uid IS NULL THEN RAISE EXCEPTION 'E-AUTH-OWNER' USING ERRCODE = 'TFA01'; END IF;
  IF i.data_class <> 'SYNTHETIC' THEN RAISE EXCEPTION 'E-ADMIT-STATE: already admitted' USING ERRCODE = 'TFA01'; END IF;
  IF coalesce(p->>'authorization', '') <> 'ADMIT REAL DATA ' || i.instance_uid || ' ' || v_bundle
     OR v_bundle !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'E-ADMIT-AUTHORIZATION' USING ERRCODE = 'TFA01';
  END IF;
  SELECT * INTO d FROM public.tfai_deployment ORDER BY id DESC LIMIT 1;
  SELECT * INTO c FROM public.tfai_compliance_event ORDER BY id DESC LIMIT 1;
  SELECT * INTO w FROM public.tfai_phase1_waiver;
  -- DEV-06H H-03: with the Owner's phase-1 waiver of this instance, named in the bundle, no drill and no attestation
  -- P1 self-review SR-01: coalesce, so that an absent or malformed id is FALSE, never NULL (NULL skipped both checks)
  v_waived := coalesce(w.id IS NOT NULL AND w.instance_uid = i.instance_uid
                       AND w.id = public.tfai_uuid(p->>'phase1_waiver_id'), false);
  IF w.id IS NOT NULL AND NOT v_waived THEN
    RAISE EXCEPTION 'E-ADMIT-STALE' USING ERRCODE = 'TFA01';
  END IF;
  IF d.id IS DISTINCT FROM (p->>'deployment_id')::bigint OR d.release_id IS DISTINCT FROM p->>'release_id'
     OR d.contract_digest IS DISTINCT FROM public.tfai_contract_digest() OR d.deploy_epoch IS DISTINCT FROM i.deploy_epoch
     OR i.deploy_epoch IS DISTINCT FROM (p->>'deploy_epoch')::int
     OR c.id IS DISTINCT FROM (p->>'compliance_event_id')::bigint OR c.kind IS DISTINCT FROM 'DECIDE' THEN
    RAISE EXCEPTION 'E-ADMIT-STALE' USING ERRCODE = 'TFA01';
  END IF;
  IF NOT v_waived THEN
    SELECT * INTO r FROM public.tfai_drill_receipt ORDER BY recorded_at DESC, id DESC LIMIT 1;
    SELECT a.id INTO v_att FROM public.tfai_backup_attestation a
     WHERE a.id = r.backup_attestation_id AND a.company_id = r.company_id
       AND NOT EXISTS (SELECT 1 FROM public.tfai_backup_attestation n
                        WHERE n.company_id = a.company_id AND (n.attested_at, n.id) > (a.attested_at, a.id));
    IF r.id IS DISTINCT FROM public.tfai_uuid(p->>'drill_receipt_id') OR r.release_id IS DISTINCT FROM d.release_id
       OR r.deploy_epoch IS DISTINCT FROM i.deploy_epoch OR r.contract_digest IS DISTINCT FROM d.contract_digest
       OR r.deployment_id IS DISTINCT FROM d.id OR r.instance_uid IS DISTINCT FROM i.instance_uid
       OR NOT EXISTS (SELECT 1 FROM public.tfai_drill_execution ex WHERE ex.company_id = r.company_id
                                                                     AND ex.deployment_id = d.id)
       OR v_att IS NULL
       OR v_att IS DISTINCT FROM public.tfai_uuid(p->>'backup_attestation_id') THEN
      RAISE EXCEPTION 'E-ADMIT-STALE' USING ERRCODE = 'TFA01';
    END IF;
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_each_text(c.paths) x WHERE x.value NOT IN ('PERMITTED', 'NOT_USED'))
     OR coalesce(c.paths->>'VERIFIER', '') <> 'PERMITTED'
     OR (SELECT array_agg(x ORDER BY x) FROM jsonb_object_keys(c.paths) x)
        IS DISTINCT FROM (SELECT array_agg(x ORDER BY x) FROM unnest(public.tfai_compliance_paths()) x) THEN
    RAISE EXCEPTION 'E-ADMIT-COMPLIANCE' USING ERRCODE = 'TFA01';  -- UNRESOLVED is never PERMITTED
  END IF;
  INSERT INTO public.tfai_admission (instance_uid, bundle_sha256, review_list_sha256, release_id, deployment_id,
                                     backup_attestation_id, drill_receipt_id, phase1_waiver_id, compliance_event_id,
                                     deploy_epoch, contract_digest, admitted_by_id)
  VALUES (i.instance_uid, v_bundle, p->>'review_list_sha256', d.release_id, d.id,
          CASE WHEN v_waived THEN NULL ELSE v_att END, CASE WHEN v_waived THEN NULL ELSE r.id END,
          CASE WHEN v_waived THEN w.id END, c.id, i.deploy_epoch, d.contract_digest, v_uid)
  RETURNING id INTO v_id;
  UPDATE public.tfai_instance SET data_class = 'REAL' WHERE id = 1;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, v_uid, 'OPERATOR', 'REAL_DATA_ADMITTED', 'admission:' || v_id,
          jsonb_build_object('bundle_sha256', v_bundle, 'release_id', d.release_id,
                             'phase1_waiver_id', CASE WHEN v_waived THEN w.id END));
  RETURN jsonb_build_object('admission_id', v_id, 'data_class', 'REAL', 'phase1_waiver', v_waived);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_op_processed_root_prepare(jsonb), public.tfai_op_phase1_waive(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_op_processed_root_prepare(jsonb), public.tfai_op_phase1_waive(jsonb)
  TO tfai_migrator;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
