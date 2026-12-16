-- WP-09a increment C, K3 side: the signed agent channel of the backup (FSD 1.0 FU-1 "Canonical signed bytes" and
-- "Check order"; FU-7; TFAI-BDR-S3-001 §§2 and 4; plan WP-09a §4 reading 1: only what the backup needs).
--
--   public.tfai_agent_secret   the agent's HMAC key, CREDENTIAL class: never exported, empty after a restore (BDR §9)
--   public.tfai_agent_nonce    used request nonces per agent, EPHEMERAL_NONCE: kept ten minutes
--   public.tfai_agent_check    owner tfai_svc: the FU-1 check of one signed request, in the FU-1 order; every refusal is
--                              an audit event (SYSTEM, AGENT_REFUSED). EXECUTE: tfai_bk_owner only
--   tfai_bk.agent_backup_*     the five backup tools (begin, part, manifest, complete, release) as signed entry points,
--                              owner tfai_bk_owner. They replace the tfai_backup login's EXECUTE on the five internal
--                              functions of increment A: the login now reaches these five and nothing else
--   tfai_bk.agent_register     Operator (tfai_migrator): a new agent and its key; the one-time registration code
--                              TFAI-AGENT-1.<agent id>.<key, base64url> is returned once and stored nowhere else
--
-- The K2 backup module passes the request body to K3 as text, unparsed; K3 computes the digest over that text before
-- parsing it (FU-1). Refusals return {ok:false, code} and commit their audit row; the internal E-BK-* refusals of the
-- five tools run in a subtransaction, are rolled back alone and recorded as backup_run REFUSED. Schema head 8: a Worker
-- built for head 8 has the backup module. Executed by tfai_migrator. Nothing here deletes a business row: the only
-- DELETE is the ten-minute prune of tfai_agent_nonce (NFR-013 allow-list, tests/test_wp01_no_self_delete.py).

-- ---------------------------------------------------------------------------- tables
CREATE TABLE public.tfai_agent_secret (
  agent_id uuid PRIMARY KEY REFERENCES public.tfai_agent (id),
  hmac_key bytea NOT NULL CHECK (octet_length(hmac_key) = 32),
  created_at timestamptz NOT NULL DEFAULT now()
);
REVOKE ALL ON public.tfai_agent_secret FROM PUBLIC;

CREATE TABLE public.tfai_agent_nonce (
  agent_id uuid NOT NULL,
  nonce text NOT NULL CHECK (nonce ~ '^[0-9a-f]{32}$'),
  seen_at timestamptz NOT NULL,
  PRIMARY KEY (agent_id, nonce)
);
CREATE INDEX tfai_agent_nonce_seen ON public.tfai_agent_nonce (seen_at);
REVOKE ALL ON public.tfai_agent_nonce FROM PUBLIC;

INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES
  ('tfai_agent_secret', 'CREDENTIAL', 'agent HMAC keys (FU-1, BDR §9); never exported; the operator registers a new agent after restore'),
  ('tfai_agent_nonce', 'EPHEMERAL_NONCE', 'agent request replay window, kept ten minutes (FU-1)');

-- a refused tool call of the agent is recorded in the backup history (status view)
ALTER TABLE tfai_bk.backup_run DROP CONSTRAINT backup_run_outcome_check;
ALTER TABLE tfai_bk.backup_run ADD CONSTRAINT backup_run_outcome_check CHECK (outcome IN (
  'MATERIALIZED', 'SKIPPED_UNCHANGED', 'UPLOADING', 'COMPLETE', 'RELEASED', 'ABANDONED', 'STAGING_CLEARED', 'REFUSED'));

GRANT SELECT ON public.tfai_agent, public.tfai_agent_secret TO tfai_svc;
GRANT SELECT, INSERT, DELETE ON public.tfai_agent_nonce TO tfai_svc;

-- ---------------------------------------------------------------------------- the FU-1 check (owner tfai_svc)
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- p_scope INSTALLATION: the envelope company is '-' and the body names no company (the backup tools); COMPANY: the
-- envelope company is a company id equal to the body's company_id (WP-02 tools). p_args_ok: the caller's check of the
-- tool's argument shapes, part of E-AGENT-MALFORMED. Every condition is fail-closed: a NULL counts as a failure.
CREATE FUNCTION public.tfai_agent_check(p_binding jsonb, p_method text, p_scope text, p_env jsonb, p_body text,
                                        p_args_ok boolean) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  c_uuid constant text := '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
  v_env jsonb := CASE WHEN jsonb_typeof(p_env) = 'object' THEN p_env ELSE '{}'::jsonb END;
  v_agent_txt text := v_env ->> 'agent_id';
  v_company text := v_env ->> 'company';
  v_ts text := v_env ->> 'ts';
  v_nonce text := v_env ->> 'nonce';
  v_sig text := v_env ->> 'sig';
  v_body jsonb;
  v_agent uuid;
  v_key bytea;
  v_status text;
  v_code text;
BEGIN
  -- the write fence first (shared; the first lock of every runtime writer), then the build binding (H-01)
  PERFORM pg_advisory_xact_lock_shared(public.tfai_backup_lock_key());
  IF NOT coalesce(public.tfai_binding_ok(p_binding), false) THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-BINDING-MISMATCH');
  END IF;
  -- 1. E-AGENT-MALFORMED: any field NULL, empty or of the wrong format, a body that is not a JSON object, a method or
  -- company that differs from the call, arguments of the wrong shape
  IF p_body IS NOT NULL THEN
    BEGIN
      v_body := p_body::jsonb;
    EXCEPTION WHEN invalid_text_representation OR untranslatable_character OR character_not_in_repertoire THEN
      v_body := NULL;
    END;
  END IF;
  IF coalesce(jsonb_typeof(p_env) IS DISTINCT FROM 'object' OR jsonb_typeof(v_body) IS DISTINCT FROM 'object'
              OR p_method IS NULL OR (v_env ->> 'method') IS DISTINCT FROM p_method
              OR v_agent_txt IS NULL OR v_agent_txt !~ c_uuid
              OR v_ts IS NULL OR v_ts !~ '^[0-9]{1,12}$'
              OR v_nonce IS NULL OR v_nonce !~ '^[0-9a-f]{32}$'
              OR v_sig IS NULL OR v_sig !~ '^[0-9a-f]{64}$'
              OR v_company IS NULL OR p_scope IS NULL OR p_scope NOT IN ('INSTALLATION', 'COMPANY')
              OR (p_scope = 'INSTALLATION' AND (v_company <> '-'
                                                OR coalesce(jsonb_typeof(v_body -> 'company_id'), 'null') <> 'null'))
              OR (p_scope = 'COMPANY' AND (v_company !~ c_uuid OR (v_body ->> 'company_id') IS DISTINCT FROM v_company))
              OR p_args_ok IS NOT TRUE, true) THEN
    v_code := 'E-AGENT-MALFORMED';
  END IF;
  -- 2. E-AGENT-UNKNOWN: no such agent, or no key (an agent restored from a set has none)
  IF v_code IS NULL THEN
    v_agent := v_agent_txt::uuid;
    SELECT a.status, s.hmac_key INTO v_status, v_key
      FROM public.tfai_agent a LEFT JOIN public.tfai_agent_secret s ON s.agent_id = a.id
     WHERE a.id = v_agent;
    IF v_key IS NULL THEN v_code := 'E-AGENT-UNKNOWN'; END IF;
  END IF;
  -- 3. E-AGENT-SIGNATURE over the canonical string (FU-1): the digest is over the body text exactly as received
  IF v_code IS NULL AND encode(public.tfai_hmac_sha256(v_key, convert_to(
        'TFAI-AGENT-1' || E'\n' || p_method || E'\n' || v_agent_txt || E'\n' || v_company || E'\n' || v_ts || E'\n'
        || v_nonce || E'\n' || encode(sha256(convert_to(p_body, 'UTF8')), 'hex'), 'UTF8')), 'hex') IS DISTINCT FROM v_sig THEN
    v_code := 'E-AGENT-SIGNATURE';
  END IF;
  -- 4. E-AGENT-STALE-REQUEST: more than five minutes from the database clock
  IF v_code IS NULL AND abs(extract(epoch FROM public.tfai_clock()) - v_ts::bigint) > 300 THEN
    v_code := 'E-AGENT-STALE-REQUEST';
  END IF;
  -- 5. E-AGENT-REPLAY: a nonce is single-use per agent. It is kept ten minutes: a request that is still fresh is at
  -- most five minutes from its timestamp, and the timestamp was within five minutes of the first use, so a pruned
  -- nonce can no longer pass step 4
  IF v_code IS NULL THEN
    DELETE FROM public.tfai_agent_nonce WHERE seen_at < public.tfai_clock() - interval '10 minutes';
    INSERT INTO public.tfai_agent_nonce (agent_id, nonce, seen_at) VALUES (v_agent, v_nonce, public.tfai_clock())
    ON CONFLICT (agent_id, nonce) DO NOTHING;
    IF NOT FOUND THEN
      v_code := 'E-AGENT-REPLAY';
    ELSIF abs(extract(epoch FROM public.tfai_clock()) - v_ts::bigint) > 300 THEN
      v_code := 'E-AGENT-STALE-REQUEST';  -- the insert may have waited for a concurrent request with the same nonce
    END IF;
  END IF;
  -- 6. E-AGENT-REVOKED (the backup tools then check the authority under the agent lock: tfai_bk.agent_ok)
  IF v_code IS NULL AND v_status IS DISTINCT FROM 'ACTIVE' THEN
    v_code := 'E-AGENT-REVOKED';
  END IF;
  IF v_code IS NOT NULL THEN
    -- every refusal is audited (FU-1); the signature and the body are not recorded
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
    VALUES (NULL, NULL, 'SYSTEM', 'AGENT_REFUSED',
            'agent:' || CASE WHEN v_agent_txt ~ c_uuid THEN v_agent_txt ELSE '-' END,
            jsonb_build_object('code', v_code, 'method', left(p_method, 64),
                               'ts', CASE WHEN v_ts ~ '^[0-9]{1,12}$' THEN v_ts END));
    RETURN jsonb_build_object('ok', false, 'code', v_code);
  END IF;
  RETURN jsonb_build_object('ok', true, 'agent_id', v_agent, 'body', v_body);
END
$fn$;
REVOKE ALL ON FUNCTION public.tfai_agent_check(jsonb, text, text, jsonb, text, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_agent_check(jsonb, text, text, jsonb, text, boolean) TO tfai_bk_owner;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- ---------------------------------------------------------------------------- the five signed tools (tfai_bk_owner)
GRANT CREATE ON SCHEMA tfai_bk TO tfai_bk_owner;
SET LOCAL ROLE tfai_bk_owner;

CREATE FUNCTION tfai_bk.json_int(p jsonb) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $f$
BEGIN
  IF jsonb_typeof(p) IS DISTINCT FROM 'number' THEN RETURN false; END IF;
  RETURN (p::text)::numeric = trunc((p::text)::numeric) AND (p::text)::numeric BETWEEN 0 AND 2147483647;
END
$f$;

CREATE FUNCTION tfai_bk.json_uuid(p jsonb) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $f$
BEGIN
  IF jsonb_typeof(p) IS DISTINCT FROM 'string' THEN RETURN false; END IF;
  RETURN (p #>> '{}') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$';
END
$f$;

-- The argument shapes of the five tools (strict: no other key). Part of E-AGENT-MALFORMED in tfai_agent_check.
CREATE FUNCTION tfai_bk.agent_args_ok(p_method text, p_body text) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE b jsonb; v_allowed text[];
BEGIN
  IF p_body IS NULL THEN RETURN false; END IF;
  BEGIN
    b := p_body::jsonb;
  EXCEPTION WHEN invalid_text_representation OR untranslatable_character OR character_not_in_repertoire THEN
    RETURN false;
  END;
  IF jsonb_typeof(b) IS DISTINCT FROM 'object' THEN RETURN false; END IF;
  v_allowed := CASE p_method
    WHEN 'agent_backup_begin' THEN ARRAY['company_id', 'batch']
    WHEN 'agent_backup_part' THEN ARRAY['company_id', 'set_id', 'table', 'part_no']
    WHEN 'agent_backup_manifest' THEN ARRAY['company_id', 'set_id']
    WHEN 'agent_backup_complete' THEN ARRAY['company_id', 'set_id', 'report']
    WHEN 'agent_backup_release' THEN ARRAY['company_id', 'set_id', 'drive'] END;
  IF v_allowed IS NULL OR EXISTS (SELECT 1 FROM jsonb_object_keys(b) k WHERE k <> ALL (v_allowed)) THEN
    RETURN false;
  END IF;
  IF p_method = 'agent_backup_begin' THEN
    RETURN tfai_bk.json_int(b -> 'batch');
  ELSIF p_method = 'agent_backup_part' THEN
    RETURN tfai_bk.json_uuid(b -> 'set_id') AND jsonb_typeof(b -> 'table') IS NOT DISTINCT FROM 'string'
           AND coalesce((b ->> 'table') ~ '^[a-z_][a-z0-9_]{0,62}$', false) AND tfai_bk.json_int(b -> 'part_no');
  ELSIF p_method = 'agent_backup_manifest' THEN
    RETURN jsonb_typeof(b -> 'set_id') IS NOT DISTINCT FROM 'null' OR tfai_bk.json_uuid(b -> 'set_id');
  ELSIF p_method = 'agent_backup_complete' THEN
    RETURN tfai_bk.json_uuid(b -> 'set_id') AND jsonb_typeof(b -> 'report') IS NOT DISTINCT FROM 'object';
  ELSE
    RETURN tfai_bk.json_uuid(b -> 'set_id') AND jsonb_typeof(b -> 'drive') IS NOT DISTINCT FROM 'object';
  END IF;
END
$f$;

-- BDR §4 step 1: the staged set, if any (the manifest tool without a set id). "own": begun by the calling agent.
CREATE FUNCTION tfai_bk.staged(p_agent uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE v jsonb;
BEGIN
  PERFORM tfai_bk.agent_ok(p_agent);
  SELECT jsonb_build_object('set_id', set_id, 'state', state, 'own', agent_id = p_agent) INTO v
    FROM tfai_bk.backup_set WHERE state IN ('MATERIALIZED', 'UPLOADING', 'COMPLETE');
  RETURN jsonb_build_object('staged', v);
END
$f$;

-- A begin that started its REPEATABLE READ snapshot before its agent's revocation committed sees the agent ACTIVE and
-- materializes a set that the revocation could not abandon; its parts are refused to the revoked agent. The next begin
-- of an active agent marks such a set ABANDONED (its staging is then cleared as for any abandoned set).
CREATE FUNCTION tfai_bk.abandon_revoked(p_agent uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $f$
BEGIN
  WITH a AS (UPDATE tfai_bk.backup_set s SET state = 'ABANDONED', abandoned_at = now()
              WHERE s.state IN ('MATERIALIZED', 'UPLOADING')
                AND EXISTS (SELECT 1 FROM public.tfai_agent g WHERE g.id = s.agent_id AND g.status = 'REVOKED')
             RETURNING s.set_id, s.agent_id)
  INSERT INTO tfai_bk.backup_run (agent_id, outcome, set_id, detail)
  SELECT p_agent, 'ABANDONED', a.set_id,
         jsonb_build_object('reason', 'its agent was revoked after its begin', 'set_agent_id', a.agent_id) FROM a;
END
$f$;

-- One signed backup tool call: the FU-1 check, then the internal function of increment A in a subtransaction. A
-- refusal of the internal function (RAISE EXCEPTION 'E-...') rolls back that function alone and is recorded as
-- backup_run REFUSED; any other error propagates (K2 answers 503, K4 retries the next night).
CREATE FUNCTION tfai_bk.agent_entry(p_method text, p_binding jsonb, p_env jsonb, p_body text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
SET TimeZone = 'UTC'
AS $f$
DECLARE v_chk jsonb; v_agent uuid; b jsonb; v_res jsonb; v_c bytea; v_msg text; v_code text;
BEGIN
  v_chk := public.tfai_agent_check(p_binding, p_method, 'INSTALLATION', p_env, p_body,
                                   tfai_bk.agent_args_ok(p_method, p_body));
  IF (v_chk ->> 'ok') IS DISTINCT FROM 'true' THEN RETURN v_chk; END IF;
  v_agent := (v_chk ->> 'agent_id')::uuid;
  b := v_chk -> 'body';
  IF p_method = 'agent_backup_begin' THEN PERFORM tfai_bk.abandon_revoked(v_agent); END IF;
  BEGIN
    IF p_method = 'agent_backup_begin' THEN
      v_res := tfai_bk.begin(v_agent, (b ->> 'batch')::integer);
    ELSIF p_method = 'agent_backup_part' THEN
      v_c := tfai_bk.part(v_agent, (b ->> 'set_id')::uuid, b ->> 'table', (b ->> 'part_no')::integer);
      v_res := jsonb_build_object('set_id', b ->> 'set_id', 'table', b ->> 'table', 'part_no', (b ->> 'part_no')::integer,
                                  'cipher_sha256', encode(sha256(v_c), 'hex'),
                                  'cipher_b64', translate(encode(v_c, 'base64'), E'\n', ''));
    ELSIF p_method = 'agent_backup_manifest' THEN
      IF jsonb_typeof(b -> 'set_id') = 'string' THEN
        v_res := jsonb_build_object('set_id', b ->> 'set_id',
                                    'manifest_text', tfai_bk.manifest(v_agent, (b ->> 'set_id')::uuid));
      ELSE
        v_res := tfai_bk.staged(v_agent);
      END IF;
    ELSIF p_method = 'agent_backup_complete' THEN
      v_res := jsonb_build_object('outcome', tfai_bk.complete(v_agent, (b ->> 'set_id')::uuid, b -> 'report'));
    ELSIF p_method = 'agent_backup_release' THEN
      v_res := jsonb_build_object('outcome', tfai_bk.release(v_agent, (b ->> 'set_id')::uuid, b -> 'drive'));
    ELSE
      RAISE EXCEPTION 'E-AGENT-MALFORMED: unknown tool %', p_method;  -- not reachable: agent_args_ok
    END IF;
  EXCEPTION WHEN raise_exception THEN
    GET STACKED DIAGNOSTICS v_msg = MESSAGE_TEXT;
    v_code := btrim(split_part(v_msg, ':', 1));
    INSERT INTO tfai_bk.backup_run (agent_id, outcome, set_id, detail)
    VALUES (v_agent, 'REFUSED', CASE WHEN tfai_bk.json_uuid(b -> 'set_id') THEN (b ->> 'set_id')::uuid END,
            jsonb_build_object('code', v_code, 'method', p_method));
    RETURN jsonb_build_object('ok', false, 'code', v_code,
                              'detail', nullif(btrim(substr(v_msg, length(split_part(v_msg, ':', 1)) + 2)), ''));
  END;
  RETURN jsonb_build_object('ok', true, 'result', v_res);
END
$f$;

CREATE FUNCTION tfai_bk.agent_backup_begin(p_binding jsonb, p_env jsonb, p_body text) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp
AS $f$ SELECT tfai_bk.agent_entry('agent_backup_begin', p_binding, p_env, p_body) $f$;
CREATE FUNCTION tfai_bk.agent_backup_part(p_binding jsonb, p_env jsonb, p_body text) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp
AS $f$ SELECT tfai_bk.agent_entry('agent_backup_part', p_binding, p_env, p_body) $f$;
CREATE FUNCTION tfai_bk.agent_backup_manifest(p_binding jsonb, p_env jsonb, p_body text) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp
AS $f$ SELECT tfai_bk.agent_entry('agent_backup_manifest', p_binding, p_env, p_body) $f$;
CREATE FUNCTION tfai_bk.agent_backup_complete(p_binding jsonb, p_env jsonb, p_body text) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp
AS $f$ SELECT tfai_bk.agent_entry('agent_backup_complete', p_binding, p_env, p_body) $f$;
CREATE FUNCTION tfai_bk.agent_backup_release(p_binding jsonb, p_env jsonb, p_body text) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp
AS $f$ SELECT tfai_bk.agent_entry('agent_backup_release', p_binding, p_env, p_body) $f$;

-- as their owner: no PUBLIC execute; the login loses the five internal functions and gets the five signed tools
REVOKE ALL ON FUNCTION tfai_bk.json_int(jsonb), tfai_bk.json_uuid(jsonb), tfai_bk.agent_args_ok(text, text),
  tfai_bk.staged(uuid), tfai_bk.abandon_revoked(uuid), tfai_bk.agent_entry(text, jsonb, jsonb, text),
  tfai_bk.agent_backup_begin(jsonb, jsonb, text), tfai_bk.agent_backup_part(jsonb, jsonb, text),
  tfai_bk.agent_backup_manifest(jsonb, jsonb, text), tfai_bk.agent_backup_complete(jsonb, jsonb, text),
  tfai_bk.agent_backup_release(jsonb, jsonb, text) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION tfai_bk.begin(uuid, integer), tfai_bk.part(uuid, uuid, text, integer),
  tfai_bk.manifest(uuid, uuid), tfai_bk.complete(uuid, uuid, jsonb), tfai_bk.release(uuid, uuid, jsonb) FROM tfai_backup;
GRANT EXECUTE ON FUNCTION tfai_bk.agent_backup_begin(jsonb, jsonb, text), tfai_bk.agent_backup_part(jsonb, jsonb, text),
  tfai_bk.agent_backup_manifest(jsonb, jsonb, text), tfai_bk.agent_backup_complete(jsonb, jsonb, text),
  tfai_bk.agent_backup_release(jsonb, jsonb, text) TO tfai_backup;
RESET ROLE;
REVOKE CREATE ON SCHEMA tfai_bk FROM tfai_bk_owner;

-- ---------------------------------------------------------------------------- Operator function (tfai_migrator)
-- FU-1 step 1 for the backup agent: the agent row and its key; the registration code is returned once. The key comes
-- from pgcrypto's gen_random_bytes (the server's strong random source). The audit event records no key.
CREATE FUNCTION tfai_bk.agent_register(p_label text, p_backup_authority boolean) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $f$
DECLARE v_id uuid; v_key bytea := tfai_crypto.gen_random_bytes(32); v_auth boolean := coalesce(p_backup_authority, false);
BEGIN
  INSERT INTO public.tfai_agent (label, backup_authority) VALUES (p_label, v_auth) RETURNING id INTO v_id;
  INSERT INTO public.tfai_agent_secret (agent_id, hmac_key) VALUES (v_id, v_key);
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (NULL, NULL, 'OPERATOR', 'AGENT_REGISTERED', 'agent:' || v_id,
          jsonb_build_object('label', p_label, 'backup_authority', v_auth));
  RETURN jsonb_build_object('agent_id', v_id, 'label', p_label, 'backup_authority', v_auth,
                            'registration_code', 'TFAI-AGENT-1.' || v_id || '.'
                              || rtrim(translate(encode(v_key, 'base64'), E'+/\n', '-_'), '='));
END
$f$;
REVOKE ALL ON FUNCTION tfai_bk.agent_register(text, boolean) FROM PUBLIC;

-- Install check (BDR §9): the class list covers exactly the release's public tables.
DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;

-- ---------------------------------------------------------------------------- schema head 8
-- The K2 backup module calls the five signed tools: a Worker build is tested against head 8 (wrangler.toml).
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 8;
UPDATE public.tfai_instance SET schema_head = 8;
