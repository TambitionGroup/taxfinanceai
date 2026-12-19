-- WP-03 increment C, K3 side: dependency invalidation (FSD 1.0 Part B FU-15; Annex B §18; CORE-006, CORE-007,
-- CORE-009, SKL-009, EXC-008, NFR-007; AT-056 in builder form; decision TFAI-DEC-R1A-002; build note D-11 to D-15).
--
--   public.tfai_dependency    one edge per (consumer, producer): which version and hash of the producer the consumer
--                             was made from. Written only by K3, in the transaction that creates the consumer row,
--                             by a trigger on the consumer table, so no insert path (tool, definer function or direct
--                             insert) can create a consumer without its edges; a producer the row names that does not
--                             exist refuses the insert (E-DEP-EDGE-MISSING). Edges are never changed.
--   public.tfai_dep_consumer  the dependency state of each consumer version: dep_state CURRENT, STALE or BLOCKED, its
--                             reason, APPROVED_STALE and superseded_by. Kept beside the R0 consumer tables, not as new
--                             columns on them, so the R0 immutability guards of proposals and workpapers stay as they
--                             are (build note D-11).
--   consumers in R1a          PROPOSAL (per version), WORKPAPER, WORKPAPER_LINE. Reconciliation results, reports,
--                             coverage reports, opening baselines and ledger comparisons join the graph with the
--                             packets that create them (R1b onward).
--   producers in R1a          SOURCE, EXTRACTED_VALUE, TXN_LINE, MANUAL_RECORD, EVENT, PROPOSAL, SETTINGS (the company
--                             profile, by material hash), SKILL_VERSION (through the task run of a SKILL proposal), and
--                             WORKPAPER_LINE for its workpaper. A proposal and a workpaper line are consumers and
--                             producers: the edges form a graph per company.
--   propagation               a trigger on each producer table walks the graph from the changed producer, level by
--                             level, bounded to the company, in the same transaction: a consumer whose producer has a
--                             newer version becomes STALE, one whose producer is no longer usable becomes BLOCKED; a
--                             consumer that is not CURRENT never becomes CURRENT again (recompute is a new version).
--                             The walk stops at consumers whose state does not change, visits a consumer at most once
--                             per state and fails above 200000 refreshes (E-DEP-WALK-LIMIT), which rolls the producer
--                             change back. Unrelated consumers are not read.
--   approved proposals        APPROVED_PENDING_POSTING: the approval is withdrawn (validity event DEPENDENCY_CHANGED,
--                             reconfirmation required), except for a settings change, which R0 already handles with
--                             PROFILE_CHANGED. POSTED_PENDING_VERIFICATION, VERIFIED_POSTED, RECONCILED: the decision is
--                             kept as made and the version gets APPROVED_STALE (audit APPROVED_STALE); the impact list
--                             names it for a correction (build note D-13).
--   tfai_dep_check            re-reads every producer of a consumer (version, hash, usability, an open HIGH or CRITICAL
--                             exception on it) and refuses with E-DEP-STALE or E-DEP-BLOCKED naming the producer. Used
--                             at proposal approval and posting instructions; the DRAFT workpaper export shows the
--                             state instead of refusing (it is never a final export).
--   dependency_status         new read tool: a consumer with its producers and their live states, or the impact list
--                             of a producer (every consumer reachable from it).
--
-- Existing consumers are given their edges by this migration (backfill, from the producers as they are now). Executed by
-- tfai_migrator; functions owned by tfai_svc. Nothing here deletes a row. Schema head 13.

-- ---------------------------------------------------------------------------- 1. tables
CREATE TABLE public.tfai_dependency (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  consumer_kind text NOT NULL CHECK (consumer_kind IN ('PROPOSAL', 'WORKPAPER', 'WORKPAPER_LINE')),
  consumer_id uuid NOT NULL,
  consumer_version integer NOT NULL CHECK (consumer_version >= 1),
  producer_kind text NOT NULL CHECK (producer_kind IN ('SOURCE', 'EXTRACTED_VALUE', 'TXN_LINE', 'MANUAL_RECORD', 'EVENT',
                                                       'PROPOSAL', 'SETTINGS', 'SKILL_VERSION', 'WORKPAPER_LINE')),
  producer_id uuid NOT NULL,
  producer_version integer NOT NULL CHECK (producer_version >= 1),
  producer_hash text NOT NULL CHECK (length(producer_hash) BETWEEN 1 AND 128),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, consumer_kind, consumer_id, consumer_version, producer_kind, producer_id),
  CHECK (producer_kind <> 'SETTINGS' OR producer_id = company_id)
);
-- the walk reads the consumers of one producer
CREATE INDEX tfai_dependency_producer ON public.tfai_dependency (company_id, producer_kind, producer_id);

CREATE TABLE public.tfai_dep_consumer (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  consumer_kind text NOT NULL CHECK (consumer_kind IN ('PROPOSAL', 'WORKPAPER', 'WORKPAPER_LINE')),
  consumer_id uuid NOT NULL,
  consumer_version integer NOT NULL CHECK (consumer_version >= 1),
  dep_state text NOT NULL CHECK (dep_state IN ('CURRENT', 'STALE', 'BLOCKED')),
  dep_reason jsonb CHECK (dep_reason IS NULL OR jsonb_typeof(dep_reason) = 'object'),
  approved_stale boolean NOT NULL DEFAULT false,
  superseded_by text CHECK (length(superseded_by) BETWEEN 1 AND 64),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (company_id, consumer_kind, consumer_id, consumer_version),
  CHECK (NOT approved_stale OR consumer_kind = 'PROPOSAL')
);

INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES
  ('tfai_dependency', 'BUSINESS_HISTORY', NULL),
  ('tfai_dep_consumer', 'BUSINESS_HISTORY', NULL);

-- forced RLS: tenant tables read and written only by the K3 definer functions; the runtime has no grant
DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_dependency', 'tfai_dep_consumer'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO tfai_svc USING (true) WITH CHECK (true)', t || '_svc_all', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
  END LOOP;
END
$do$;
GRANT SELECT, INSERT ON public.tfai_dependency, public.tfai_dep_consumer TO tfai_svc;
GRANT UPDATE (dep_state, dep_reason, approved_stale, superseded_by, updated_at) ON public.tfai_dep_consumer TO tfai_svc;
-- FU-33 (b) step 6: the reset executor clears every company table
GRANT DELETE ON public.tfai_dependency, public.tfai_dep_consumer TO tfai_bk_owner;

-- the K3 functions read the consumer and producer tables R0 left to the runtime alone
DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_workpaper', 'tfai_workpaper_line', 'tfai_skill_version', 'tfai_task_run'] LOOP
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO tfai_svc USING (true)', t || '_svc_select', t);
    EXECUTE format('GRANT SELECT ON public.%I TO tfai_svc', t);
  END LOOP;
END
$do$;

-- a reconfirmation required because a producer of the approved version changed
ALTER TABLE public.tfai_validity_event DROP CONSTRAINT tfai_validity_event_reason_check;
ALTER TABLE public.tfai_validity_event ADD CONSTRAINT tfai_validity_event_reason_check CHECK (reason IN (
  'VERSION_CHANGED', 'CONFIRMER_REVOKED', 'CONFIRMER_ROLE_CHANGED', 'CONFIRMER_DEACTIVATED', 'PROFILE_CHANGED',
  'EXCEPTION_RAISED', 'RESTORE_RELEASE', 'WITHDRAWN', 'DEPENDENCY_CHANGED'));

-- ---------------------------------------------------------------------------- 2. guards
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the state row of a consumer: identity fixed; APPROVED_STALE is never cleared; superseded_by is set once
CREATE FUNCTION public.tfai_dep_consumer_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF TG_OP = 'DELETE'
     OR ROW(NEW.company_id, NEW.consumer_kind, NEW.consumer_id, NEW.consumer_version, NEW.created_at)
        IS DISTINCT FROM ROW(OLD.company_id, OLD.consumer_kind, OLD.consumer_id, OLD.consumer_version, OLD.created_at)
     OR (OLD.approved_stale AND NOT NEW.approved_stale)
     OR (OLD.superseded_by IS NOT NULL AND NEW.superseded_by IS DISTINCT FROM OLD.superseded_by) THEN
    RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

-- edges are never changed or removed (only the Owner's reset clears a company: tfai_reset_clearing)
CREATE FUNCTION public.tfai_dependency_guard() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
END
$fn$;

-- ---------------------------------------------------------------------------- 3. producers
CREATE FUNCTION public.tfai_dep_sha(p text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT encode(sha256(convert_to(coalesce(p, ''), 'UTF8')), 'hex')
$fn$;

-- the current version and hash of a producer of the company; both NULL when it does not exist
CREATE FUNCTION public.tfai_dep_now(p_company uuid, p_kind text, p_id uuid, OUT version integer, OUT hash text)
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  CASE p_kind
    WHEN 'SOURCE' THEN
      SELECT 1, s.blob_sha256 INTO version, hash FROM public.tfai_source_record s
       WHERE s.company_id = p_company AND s.id = p_id;
    WHEN 'EXTRACTED_VALUE' THEN
      SELECT 1, v.value_sha256 INTO version, hash FROM public.tfai_extracted_value v
       WHERE v.company_id = p_company AND v.id = p_id;
    WHEN 'TXN_LINE' THEN
      SELECT 1, coalesce(l.identity_sha256, public.tfai_dep_sha(concat_ws('|', 'tfai-dep-txn-v1', l.statement_id,
               l.line_no, l.posted_on, l.effect, l.amount_minor, l.currency, l.description, l.external_ref)))
        INTO version, hash FROM public.tfai_txn_line l WHERE l.company_id = p_company AND l.id = p_id;
    WHEN 'MANUAL_RECORD' THEN
      SELECT 1, public.tfai_dep_sha(concat_ws('|', 'tfai-dep-manual-v1', r.source_id, r.record_date, r.amount_minor,
                                              r.currency, r.description))
        INTO version, hash FROM public.tfai_manual_record r WHERE r.company_id = p_company AND r.id = p_id;
    WHEN 'EVENT' THEN
      SELECT 1, public.tfai_dep_sha(concat_ws('|', 'tfai-dep-event-v1', e.kind, e.amount_minor, e.currency,
                                              e.event_date, e.confirmed_by, e.confirmed_at))
        INTO version, hash FROM public.tfai_economic_event e WHERE e.company_id = p_company AND e.id = p_id;
    WHEN 'PROPOSAL' THEN
      SELECT p.current_version_no, v.content_sha256 INTO version, hash
        FROM public.tfai_proposal p JOIN public.tfai_proposal_version v
          ON v.company_id = p.company_id AND v.proposal_id = p.id AND v.version_no = p.current_version_no
       WHERE p.company_id = p_company AND p.id = p_id;
    WHEN 'SETTINGS' THEN
      SELECT pv.version_no, pv.material_hash INTO version, hash FROM public.tfai_profile_version pv
       WHERE pv.company_id = p_company AND p_id = p_company ORDER BY pv.version_no DESC LIMIT 1;
    WHEN 'SKILL_VERSION' THEN
      SELECT k.version_no, k.spec_sha256 INTO version, hash FROM public.tfai_skill_version k
       WHERE k.company_id = p_company AND k.id = p_id;
    WHEN 'WORKPAPER_LINE' THEN
      SELECT 1, public.tfai_dep_sha(concat_ws('|', 'tfai-dep-wpline-v1', l.workpaper_id, l.line_no, l.category,
                                              l.description, l.amount_minor, l.currency, l.source_type, l.source_id,
                                              l.is_assumption, l.assumption_text))
        INTO version, hash FROM public.tfai_workpaper_line l WHERE l.company_id = p_company AND l.id = p_id;
    ELSE
      version := NULL;
  END CASE;
END
$fn$;

-- the live state of a producer as one consumer edge sees it: {state, reason}. BLOCKED when the producer is gone or no
-- longer usable, STALE when it has a newer version or another hash, else the producer's own dependency state when it is
-- itself a consumer, else CURRENT. Exceptions are not part of it (they are read by tfai_dep_check, build note D-12).
CREATE FUNCTION public.tfai_dep_producer_state(p_company uuid, p_kind text, p_id uuid, p_version integer, p_hash text)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  n record;
  v_state text;
  v_status text;
  v_ev text;
  v_own text;
BEGIN
  n := public.tfai_dep_now(p_company, p_kind, p_id);
  IF n.hash IS NULL THEN
    RETURN jsonb_build_object('state', 'BLOCKED', 'reason', 'MISSING');
  END IF;
  CASE p_kind
    WHEN 'EXTRACTED_VALUE' THEN
      SELECT v.state INTO v_state FROM public.tfai_extracted_value v WHERE v.company_id = p_company AND v.id = p_id;
      IF v_state = 'REJECTED' THEN RETURN jsonb_build_object('state', 'BLOCKED', 'reason', 'REJECTED'); END IF;
      IF v_state = 'SUPERSEDED' THEN RETURN jsonb_build_object('state', 'STALE', 'reason', 'SUPERSEDED'); END IF;
      IF NOT public.tfai_value_usable(p_id) THEN RETURN jsonb_build_object('state', 'BLOCKED', 'reason', 'UNUSABLE'); END IF;
      -- the source the value was read from must itself still be usable
      SELECT s.integrity_state, s.evidence_state INTO v_status, v_ev
        FROM public.tfai_extracted_value v
        JOIN public.tfai_extraction_record r ON r.company_id = v.company_id AND r.id = v.record_id
        JOIN public.tfai_source_record s ON s.company_id = r.company_id AND s.id = r.source_id
       WHERE v.company_id = p_company AND v.id = p_id;
      IF v_status = 'REJECTED' THEN
        RETURN jsonb_build_object('state', 'BLOCKED', 'reason', 'SOURCE_INTEGRITY_REJECTED');
      END IF;
      IF v_ev IN ('UNSUPPORTED', 'CONFLICTING') THEN
        RETURN jsonb_build_object('state', 'BLOCKED', 'reason', 'SOURCE_EVIDENCE_' || v_ev);
      END IF;
    WHEN 'SOURCE' THEN
      SELECT s.integrity_state, s.evidence_state INTO v_status, v_ev FROM public.tfai_source_record s
       WHERE s.company_id = p_company AND s.id = p_id;
      IF v_status = 'REJECTED' THEN RETURN jsonb_build_object('state', 'BLOCKED', 'reason', 'INTEGRITY_REJECTED'); END IF;
      IF v_ev IN ('UNSUPPORTED', 'CONFLICTING') THEN
        RETURN jsonb_build_object('state', 'BLOCKED', 'reason', 'EVIDENCE_' || v_ev);
      END IF;
    WHEN 'MANUAL_RECORD' THEN
      IF EXISTS (SELECT 1 FROM public.tfai_manual_record r WHERE r.company_id = p_company AND r.supersedes_id = p_id) THEN
        RETURN jsonb_build_object('state', 'STALE', 'reason', 'SUPERSEDED');
      END IF;
    WHEN 'PROPOSAL' THEN
      SELECT p.status INTO v_status FROM public.tfai_proposal p WHERE p.company_id = p_company AND p.id = p_id;
      IF v_status IN ('REJECTED', 'WITHDRAWN') THEN
        RETURN jsonb_build_object('state', 'BLOCKED', 'reason', 'PROPOSAL_' || v_status);
      END IF;
    WHEN 'SKILL_VERSION' THEN
      SELECT k.status INTO v_status FROM public.tfai_skill_version k WHERE k.company_id = p_company AND k.id = p_id;
      IF v_status = 'WITHDRAWN' THEN RETURN jsonb_build_object('state', 'BLOCKED', 'reason', 'SKILL_WITHDRAWN'); END IF;
      IF v_status = 'SUPERSEDED' THEN RETURN jsonb_build_object('state', 'STALE', 'reason', 'SKILL_SUPERSEDED'); END IF;
    WHEN 'WORKPAPER_LINE' THEN
      -- a line replaced inside its workpaper no longer feeds it: its successor is an edge of its own
      IF EXISTS (SELECT 1 FROM public.tfai_workpaper_line l WHERE l.company_id = p_company AND l.supersedes_id = p_id) THEN
        RETURN jsonb_build_object('state', 'CURRENT', 'reason', 'REPLACED');
      END IF;
    ELSE
      NULL;
  END CASE;
  IF p_kind = 'SETTINGS' THEN
    IF n.hash <> p_hash THEN RETURN jsonb_build_object('state', 'STALE', 'reason', 'SETTINGS_CHANGED'); END IF;
    RETURN jsonb_build_object('state', 'CURRENT');
  END IF;
  IF n.version <> p_version THEN RETURN jsonb_build_object('state', 'STALE', 'reason', 'NEW_VERSION'); END IF;
  IF n.hash <> p_hash THEN RETURN jsonb_build_object('state', 'STALE', 'reason', 'CHANGED'); END IF;
  IF p_kind IN ('PROPOSAL', 'WORKPAPER_LINE') THEN
    SELECT c.dep_state INTO v_own FROM public.tfai_dep_consumer c
     WHERE c.company_id = p_company AND c.consumer_kind = p_kind AND c.consumer_id = p_id AND c.consumer_version = p_version;
    IF v_own IN ('STALE', 'BLOCKED') THEN RETURN jsonb_build_object('state', v_own, 'reason', 'UPSTREAM'); END IF;
  END IF;
  RETURN jsonb_build_object('state', 'CURRENT');
END
$fn$;

CREATE FUNCTION public.tfai_dep_rank(p_state text) RETURNS integer
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE p_state WHEN 'BLOCKED' THEN 2 WHEN 'STALE' THEN 1 ELSE 0 END
$fn$;

-- the state a consumer version has from its producers as they are now: {state, producers: [the non-current ones]}
CREATE FUNCTION public.tfai_dep_evaluate(p_company uuid, p_kind text, p_id uuid, p_version integer) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH e AS (
    SELECT d.producer_kind, d.producer_id, d.producer_version,
           public.tfai_dep_producer_state(d.company_id, d.producer_kind, d.producer_id, d.producer_version,
                                          d.producer_hash) ps
      FROM public.tfai_dependency d
     WHERE d.company_id = p_company AND d.consumer_kind = p_kind AND d.consumer_id = p_id
       AND d.consumer_version = p_version)
  SELECT jsonb_build_object(
    'state', coalesce((SELECT (ARRAY['CURRENT', 'STALE', 'BLOCKED'])[max(public.tfai_dep_rank(e.ps->>'state')) + 1]
                         FROM e), 'CURRENT'),
    'producers', coalesce((SELECT jsonb_agg(x ORDER BY x->>'state', x->>'producer_kind', x->>'producer_id')
                             FROM (SELECT jsonb_build_object('producer_kind', e.producer_kind, 'producer_id', e.producer_id,
                                                             'producer_version', e.producer_version,
                                                             'state', e.ps->>'state', 'reason', e.ps->>'reason') x
                                     FROM e WHERE e.ps->>'state' <> 'CURRENT'
                                    ORDER BY public.tfai_dep_rank(e.ps->>'state') DESC, e.producer_kind, e.producer_id
                                    LIMIT 20) y), '[]'::jsonb))
$fn$;

-- ---------------------------------------------------------------------------- 4. refresh and the walk
-- Re-evaluates one consumer version and stores its new state. A consumer that is not CURRENT stays not CURRENT
-- (recompute is a new version), except a workpaper, whose state is that of its current lines. Returns true when the
-- state changed. An approved proposal version that leaves CURRENT loses its approval (APPROVED_PENDING_POSTING) or is
-- flagged APPROVED_STALE (posted); its decision is never changed.
CREATE FUNCTION public.tfai_dep_refresh(p_company uuid, p_kind text, p_id uuid, p_version integer, p_cause jsonb)
RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s public.tfai_dep_consumer;
  e jsonb;
  v_new text;
  v_status text;
  v_cur integer;
BEGIN
  SELECT * INTO s FROM public.tfai_dep_consumer
   WHERE company_id = p_company AND consumer_kind = p_kind AND consumer_id = p_id AND consumer_version = p_version
   FOR UPDATE;
  IF NOT FOUND THEN RETURN false; END IF;
  e := public.tfai_dep_evaluate(p_company, p_kind, p_id, p_version);
  v_new := e->>'state';
  IF p_kind <> 'WORKPAPER' AND s.dep_state <> 'CURRENT' AND v_new = 'CURRENT' THEN
    v_new := 'STALE';  -- a producer restored or replaced: the consumer still needs its recompute
  END IF;
  IF v_new = s.dep_state THEN RETURN false; END IF;
  UPDATE public.tfai_dep_consumer
     SET dep_state = v_new, updated_at = now(),
         dep_reason = jsonb_build_object('cause', p_cause, 'producers', e->'producers', 'from', s.dep_state)
   WHERE company_id = p_company AND consumer_kind = p_kind AND consumer_id = p_id AND consumer_version = p_version;
  IF p_kind = 'PROPOSAL' AND v_new <> 'CURRENT' AND s.superseded_by IS NULL THEN
    SELECT p.status, p.current_version_no INTO v_status, v_cur FROM public.tfai_proposal p
     WHERE p.company_id = p_company AND p.id = p_id;
    IF v_cur = p_version AND v_status = 'APPROVED_PENDING_POSTING' AND p_cause->>'producer_kind' <> 'SETTINGS' THEN
      PERFORM public.tfai_validity_invalidate(p_id, 'DEPENDENCY_CHANGED',
                                              left(lower(p_cause->>'producer_kind') || ':' || (p_cause->>'producer_id'), 200),
                                              'SYSTEM', NULL);
    ELSIF v_cur = p_version AND v_status IN ('POSTED_PENDING_VERIFICATION', 'VERIFIED_POSTED', 'RECONCILED')
          AND NOT s.approved_stale THEN
      UPDATE public.tfai_dep_consumer SET approved_stale = true
       WHERE company_id = p_company AND consumer_kind = p_kind AND consumer_id = p_id AND consumer_version = p_version;
      INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
      VALUES (p_company, NULL, 'SYSTEM', 'APPROVED_STALE', 'proposal:' || p_id,
              jsonb_build_object('version_no', p_version, 'dep_state', v_new, 'status', v_status, 'cause', p_cause));
    END IF;
  END IF;
  RETURN true;
END
$fn$;

-- the producer role of a consumer kind (a workpaper feeds nothing in R1a)
CREATE FUNCTION public.tfai_dep_as_producer(p_kind text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE p_kind WHEN 'PROPOSAL' THEN 'PROPOSAL' WHEN 'WORKPAPER_LINE' THEN 'WORKPAPER_LINE' END
$fn$;

-- The walk from one producer (FU-15 "Propagation"): breadth first, one level at a time, over the company's edges only.
-- A consumer whose state changed is the next level's producer; each (consumer, state) is enqueued once, so the walk
-- ends on any graph, cycles included. Returns the number of consumer versions whose state changed.
CREATE FUNCTION public.tfai_dep_propagate(p_company uuid, p_kind text, p_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cause jsonb := jsonb_build_object('producer_kind', p_kind, 'producer_id', p_id);
  v_front text[] := ARRAY[p_kind || '|' || p_id];
  v_seen text[] := '{}';
  v_next text[];
  v_changed integer := 0;
  v_refreshed integer := 0;
  c record;
BEGIN
  WHILE cardinality(v_front) > 0 LOOP
    v_next := '{}';
    FOR c IN SELECT DISTINCT d.consumer_kind, d.consumer_id, d.consumer_version
               FROM unnest(v_front) f(k)
               JOIN public.tfai_dependency d ON d.company_id = p_company AND d.producer_kind = split_part(f.k, '|', 1)
                                            AND d.producer_id = split_part(f.k, '|', 2)::uuid
               JOIN public.tfai_dep_consumer s ON s.company_id = d.company_id AND s.consumer_kind = d.consumer_kind
                                              AND s.consumer_id = d.consumer_id AND s.consumer_version = d.consumer_version
              WHERE s.superseded_by IS NULL
              ORDER BY d.consumer_kind, d.consumer_id, d.consumer_version LOOP
      v_refreshed := v_refreshed + 1;
      IF v_refreshed > 200000 THEN
        RAISE EXCEPTION 'E-DEP-WALK-LIMIT' USING ERRCODE = 'TFA01';
      END IF;
      IF public.tfai_dep_refresh(p_company, c.consumer_kind, c.consumer_id, c.consumer_version, v_cause) THEN
        v_changed := v_changed + 1;
        IF public.tfai_dep_as_producer(c.consumer_kind) IS NOT NULL THEN
          v_next := v_next || (public.tfai_dep_as_producer(c.consumer_kind) || '|' || c.consumer_id || '|' ||
                               (SELECT s.dep_state FROM public.tfai_dep_consumer s
                                 WHERE s.company_id = p_company AND s.consumer_kind = c.consumer_kind
                                   AND s.consumer_id = c.consumer_id AND s.consumer_version = c.consumer_version));
        END IF;
      END IF;
    END LOOP;
    v_next := ARRAY(SELECT DISTINCT x FROM unnest(v_next) x EXCEPT SELECT y FROM unnest(v_seen) y);
    v_seen := v_seen || v_next;
    v_front := ARRAY(SELECT DISTINCT split_part(x, '|', 1) || '|' || split_part(x, '|', 2) FROM unnest(v_next) x);
  END LOOP;
  RETURN v_changed;
END
$fn$;

-- ---------------------------------------------------------------------------- 5. edges
-- One edge; the producer's version and hash are taken now unless given. A producer that does not exist refuses the
-- consumer row (E-DEP-EDGE-MISSING): a consumer never exists with an input that has no edge (SKL-009).
CREATE FUNCTION public.tfai_dep_edge(p_company uuid, p_ckind text, p_cid uuid, p_cver integer, p_pkind text,
                                     p_pid uuid, p_pver integer DEFAULT NULL, p_phash text DEFAULT NULL)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  n record;
BEGIN
  IF p_pid IS NULL THEN
    PERFORM public.tfai_refuse('E-DEP-EDGE-MISSING', jsonb_build_object('producer_kind', p_pkind));
  END IF;
  IF p_pver IS NULL THEN
    n := public.tfai_dep_now(p_company, p_pkind, p_pid);
    IF n.hash IS NULL THEN
      PERFORM public.tfai_refuse('E-DEP-EDGE-MISSING', jsonb_build_object('producer_kind', p_pkind,
                                                                          'producer_id', p_pid::text));
    END IF;
    p_pver := n.version;
    p_phash := n.hash;
  END IF;
  INSERT INTO public.tfai_dependency (company_id, consumer_kind, consumer_id, consumer_version, producer_kind,
                                      producer_id, producer_version, producer_hash)
  VALUES (p_company, p_ckind, p_cid, p_cver, p_pkind, p_pid, p_pver, p_phash)
  ON CONFLICT DO NOTHING;
END
$fn$;

-- The edges and the state row of one consumer version, from the consumer row as written (FU-15 "Data model"). Runs
-- in the transaction that writes the consumer row; also the backfill of consumers that existed before WP-03.
CREATE FUNCTION public.tfai_dep_record(p_company uuid, p_kind text, p_id uuid, p_version integer) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  pr public.tfai_proposal;
  pv public.tfai_proposal_version;
  w public.tfai_workpaper;
  l public.tfai_workpaper_line;
  r record;
  x jsonb;
  v_skill uuid;
  v_hash text;
  e jsonb;
BEGIN
  INSERT INTO public.tfai_dep_consumer (company_id, consumer_kind, consumer_id, consumer_version, dep_state)
  VALUES (p_company, p_kind, p_id, p_version, 'CURRENT');
  IF p_kind = 'PROPOSAL' THEN
    SELECT * INTO pr FROM public.tfai_proposal WHERE company_id = p_company AND id = p_id;
    SELECT * INTO pv FROM public.tfai_proposal_version WHERE company_id = p_company AND proposal_id = p_id
       AND version_no = p_version;
    IF pr.id IS NULL OR pv.proposal_id IS NULL THEN
      PERFORM public.tfai_refuse('E-DEP-EDGE-MISSING', jsonb_build_object('producer_kind', 'PROPOSAL'));
    END IF;
    -- the financial event, its members and the sources behind them
    IF pr.economic_event_id IS NOT NULL THEN
      PERFORM public.tfai_dep_edge(p_company, p_kind, p_id, p_version, 'EVENT', pr.economic_event_id);
      FOR r IN SELECT m.member_type, m.member_id FROM public.tfai_event_member m
                WHERE m.company_id = p_company AND m.event_id = pr.economic_event_id
                  AND m.member_type IN ('TXN_LINE', 'SOURCE', 'MANUAL_RECORD') ORDER BY 1, 2 LOOP
        PERFORM public.tfai_dep_edge(p_company, p_kind, p_id, p_version, r.member_type, r.member_id);
      END LOOP;
      FOR r IN SELECT t.id, t.source_id FROM public.tfai_txn_line t
                WHERE t.company_id = p_company AND t.economic_event_id = pr.economic_event_id ORDER BY t.id LOOP
        PERFORM public.tfai_dep_edge(p_company, p_kind, p_id, p_version, 'TXN_LINE', r.id);
      END LOOP;
      FOR r IN SELECT DISTINCT s FROM (
                 SELECT t.source_id s FROM public.tfai_event_member m JOIN public.tfai_txn_line t
                     ON t.company_id = m.company_id AND t.id = m.member_id
                  WHERE m.company_id = p_company AND m.event_id = pr.economic_event_id AND m.member_type = 'TXN_LINE'
                 UNION ALL SELECT t.source_id FROM public.tfai_txn_line t
                  WHERE t.company_id = p_company AND t.economic_event_id = pr.economic_event_id
                 UNION ALL SELECT mr.source_id FROM public.tfai_event_member m JOIN public.tfai_manual_record mr
                     ON mr.company_id = m.company_id AND mr.id = m.member_id
                  WHERE m.company_id = p_company AND m.event_id = pr.economic_event_id
                    AND m.member_type = 'MANUAL_RECORD') q WHERE s IS NOT NULL ORDER BY 1 LOOP
        PERFORM public.tfai_dep_edge(p_company, p_kind, p_id, p_version, 'SOURCE', r.s);
      END LOOP;
    END IF;
    -- the sources and values the version cites
    IF jsonb_typeof(pv.content->'source_ids') = 'array' THEN
      FOR x IN SELECT * FROM jsonb_array_elements(pv.content->'source_ids') LOOP
        PERFORM public.tfai_dep_edge(p_company, p_kind, p_id, p_version, 'SOURCE', public.tfai_uuid(x #>> '{}'));
      END LOOP;
    END IF;
    IF pv.content ? 'unpaid_evidence_source_id' AND pv.content->>'unpaid_evidence_source_id' IS NOT NULL THEN
      PERFORM public.tfai_dep_edge(p_company, p_kind, p_id, p_version, 'SOURCE',
                                   public.tfai_uuid(pv.content->>'unpaid_evidence_source_id'));
    END IF;
    IF jsonb_typeof(pv.content->'lines') = 'array' THEN
      FOR x IN SELECT * FROM jsonb_array_elements(pv.content->'lines') LOOP
        IF x ? 'value_id' THEN
          PERFORM public.tfai_dep_edge(p_company, p_kind, p_id, p_version, 'EXTRACTED_VALUE',
                                       public.tfai_uuid(x->>'value_id'));
        END IF;
      END LOOP;
    END IF;
    -- the proposal it adjusts, the settings it was made under, the Skill version that drafted it
    IF pr.adjusts_proposal_id IS NOT NULL THEN
      PERFORM public.tfai_dep_edge(p_company, p_kind, p_id, p_version, 'PROPOSAL', pr.adjusts_proposal_id);
    END IF;
    PERFORM public.tfai_dep_edge(p_company, p_kind, p_id, p_version, 'SETTINGS', p_company, pv.profile_version_no,
                                 pv.profile_material_hash);
    IF pr.origin_run_id IS NOT NULL THEN
      SELECT tr.skill_version_id INTO v_skill FROM public.tfai_task_run tr
       WHERE tr.company_id = p_company AND tr.id = pr.origin_run_id;
      IF v_skill IS NOT NULL THEN
        PERFORM public.tfai_dep_edge(p_company, p_kind, p_id, p_version, 'SKILL_VERSION', v_skill);
      END IF;
    END IF;
    -- the earlier versions are superseded by this one (they keep their edges and stay readable)
    UPDATE public.tfai_dep_consumer SET superseded_by = p_version::text, updated_at = now()
     WHERE company_id = p_company AND consumer_kind = 'PROPOSAL' AND consumer_id = p_id
       AND consumer_version < p_version AND superseded_by IS NULL;
  ELSIF p_kind = 'WORKPAPER' THEN
    SELECT * INTO w FROM public.tfai_workpaper WHERE company_id = p_company AND id = p_id;
    SELECT material_hash INTO v_hash FROM public.tfai_profile_version
     WHERE company_id = p_company AND version_no = w.profile_version_no;
    IF w.id IS NULL OR v_hash IS NULL THEN
      PERFORM public.tfai_refuse('E-DEP-EDGE-MISSING', jsonb_build_object('producer_kind', 'SETTINGS'));
    END IF;
    PERFORM public.tfai_dep_edge(p_company, p_kind, p_id, p_version, 'SETTINGS', p_company, w.profile_version_no, v_hash);
  ELSIF p_kind = 'WORKPAPER_LINE' THEN
    SELECT * INTO l FROM public.tfai_workpaper_line WHERE company_id = p_company AND id = p_id;
    IF l.id IS NULL THEN
      PERFORM public.tfai_refuse('E-DEP-EDGE-MISSING', jsonb_build_object('producer_kind', 'WORKPAPER_LINE'));
    END IF;
    IF l.source_id IS NOT NULL THEN
      PERFORM public.tfai_dep_edge(p_company, p_kind, p_id, p_version, l.source_type, l.source_id);
    END IF;
    IF l.supersedes_id IS NOT NULL THEN
      UPDATE public.tfai_dep_consumer SET superseded_by = p_id::text, updated_at = now()
       WHERE company_id = p_company AND consumer_kind = 'WORKPAPER_LINE' AND consumer_id = l.supersedes_id
         AND consumer_version = 1 AND superseded_by IS NULL;
    END IF;
  ELSE
    RAISE EXCEPTION 'E-DEP-KIND' USING ERRCODE = 'TFA01';
  END IF;
  -- a new consumer takes its state from its producers as they are; it is never refused for a STALE producer, but it
  -- is not CURRENT either (FU-15 "States": a STALE or BLOCKED consumer cannot produce a new CURRENT one)
  e := public.tfai_dep_evaluate(p_company, p_kind, p_id, p_version);
  IF e->>'state' <> 'CURRENT' THEN
    UPDATE public.tfai_dep_consumer
       SET dep_state = e->>'state', updated_at = now(),
           dep_reason = jsonb_build_object('cause', jsonb_build_object('created', true), 'producers', e->'producers',
                                           'from', 'CURRENT')
     WHERE company_id = p_company AND consumer_kind = p_kind AND consumer_id = p_id AND consumer_version = p_version;
  END IF;
  -- the workpaper consumes its lines
  IF p_kind = 'WORKPAPER_LINE' THEN
    PERFORM public.tfai_dep_edge(p_company, 'WORKPAPER', l.workpaper_id, 1, 'WORKPAPER_LINE', p_id);
    PERFORM public.tfai_dep_refresh(p_company, 'WORKPAPER', l.workpaper_id, 1,
                                    jsonb_build_object('producer_kind', 'WORKPAPER_LINE', 'producer_id', p_id));
  END IF;
  RETURN e->>'state';
END
$fn$;

-- ---------------------------------------------------------------------------- 6. triggers
CREATE FUNCTION public.tfai_dep_on_consumer() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  CASE TG_TABLE_NAME
    WHEN 'tfai_proposal_version' THEN
      PERFORM public.tfai_dep_record(NEW.company_id, 'PROPOSAL', NEW.proposal_id, NEW.version_no);
    WHEN 'tfai_workpaper' THEN
      PERFORM public.tfai_dep_record(NEW.company_id, 'WORKPAPER', NEW.id, 1);
    WHEN 'tfai_workpaper_line' THEN
      PERFORM public.tfai_dep_record(NEW.company_id, 'WORKPAPER_LINE', NEW.id, 1);
  END CASE;
  RETURN NULL;
END
$fn$;

CREATE FUNCTION public.tfai_dep_on_producer() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v uuid;
BEGIN
  CASE TG_TABLE_NAME
    WHEN 'tfai_extracted_value' THEN PERFORM public.tfai_dep_propagate(NEW.company_id, 'EXTRACTED_VALUE', NEW.id);
    WHEN 'tfai_source_record' THEN
      PERFORM public.tfai_dep_propagate(NEW.company_id, 'SOURCE', NEW.id);
      -- a value read from the source is usable only while its source is: the results resting on those values
      FOR v IN SELECT DISTINCT d.producer_id FROM public.tfai_dependency d
                 JOIN public.tfai_extracted_value ev ON ev.company_id = d.company_id AND ev.id = d.producer_id
                 JOIN public.tfai_extraction_record r ON r.company_id = ev.company_id AND r.id = ev.record_id
                WHERE d.company_id = NEW.company_id AND d.producer_kind = 'EXTRACTED_VALUE' AND r.source_id = NEW.id
                ORDER BY 1 LOOP
        PERFORM public.tfai_dep_propagate(NEW.company_id, 'EXTRACTED_VALUE', v);
      END LOOP;
    WHEN 'tfai_manual_record' THEN PERFORM public.tfai_dep_propagate(NEW.company_id, 'MANUAL_RECORD', NEW.supersedes_id);
    WHEN 'tfai_profile_version' THEN PERFORM public.tfai_dep_propagate(NEW.company_id, 'SETTINGS', NEW.company_id);
    WHEN 'tfai_proposal' THEN PERFORM public.tfai_dep_propagate(NEW.company_id, 'PROPOSAL', NEW.id);
    WHEN 'tfai_skill_version' THEN PERFORM public.tfai_dep_propagate(NEW.company_id, 'SKILL_VERSION', NEW.id);
  END CASE;
  RETURN NULL;
END
$fn$;

-- ---------------------------------------------------------------------------- 7. checks at the use points
-- FU-15 "Revalidation at every use point": the stored state, every producer as it is now, and an open HIGH or
-- CRITICAL exception on a producer (its statement and source for a statement line, its source and statement for an
-- extracted value). {ok, code, producer_kind, producer_id, reason[, exception_id]}; ok true when the consumer may be
-- used.
CREATE FUNCTION public.tfai_dep_verdict(p_company uuid, p_kind text, p_id uuid, p_version integer) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s public.tfai_dep_consumer;
  e jsonb;
  p jsonb;
  x record;
  v_state text;
BEGIN
  SELECT * INTO s FROM public.tfai_dep_consumer
   WHERE company_id = p_company AND consumer_kind = p_kind AND consumer_id = p_id AND consumer_version = p_version;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-DEP-BLOCKED', 'reason', 'NO_DEPENDENCY_RECORD');
  END IF;
  SELECT ex.id exception_id, d.producer_kind, d.producer_id INTO x
    FROM public.tfai_dependency d
    JOIN public.tfai_exception ex ON ex.company_id = d.company_id AND ex.status = 'OPEN'
                                 AND ex.risk IN ('HIGH', 'CRITICAL')
   WHERE d.company_id = p_company AND d.consumer_kind = p_kind AND d.consumer_id = p_id AND d.consumer_version = p_version
     AND (ex.subject_id = d.producer_id
          OR (d.producer_kind = 'TXN_LINE' AND ex.subject_id IN
                (SELECT t.statement_id FROM public.tfai_txn_line t WHERE t.company_id = d.company_id AND t.id = d.producer_id
                 UNION ALL
                 SELECT t.source_id FROM public.tfai_txn_line t WHERE t.company_id = d.company_id AND t.id = d.producer_id))
          OR (d.producer_kind = 'EXTRACTED_VALUE' AND ex.subject_id IN
                (SELECT r.source_id FROM public.tfai_extracted_value v JOIN public.tfai_extraction_record r
                    ON r.company_id = v.company_id AND r.id = v.record_id
                  WHERE v.company_id = d.company_id AND v.id = d.producer_id
                 UNION ALL
                 SELECT r.statement_id FROM public.tfai_extracted_value v JOIN public.tfai_extraction_record r
                    ON r.company_id = v.company_id AND r.id = v.record_id
                  WHERE v.company_id = d.company_id AND v.id = d.producer_id)))
   ORDER BY ex.raised_at, ex.id LIMIT 1;
  IF FOUND THEN
    RETURN jsonb_build_object('ok', false, 'code', 'E-DEP-BLOCKED', 'producer_kind', x.producer_kind,
                              'producer_id', x.producer_id, 'reason', 'EXCEPTION', 'exception_id', x.exception_id);
  END IF;
  e := public.tfai_dep_evaluate(p_company, p_kind, p_id, p_version);
  v_state := (ARRAY['CURRENT', 'STALE', 'BLOCKED'])[greatest(public.tfai_dep_rank(s.dep_state),
                                                             public.tfai_dep_rank(e->>'state')) + 1];
  IF v_state = 'CURRENT' THEN RETURN jsonb_build_object('ok', true, 'state', 'CURRENT'); END IF;
  p := coalesce(e->'producers'->0, s.dep_reason->'producers'->0, '{}'::jsonb);
  RETURN jsonb_build_object('ok', false, 'state', v_state,
                            'code', CASE v_state WHEN 'BLOCKED' THEN 'E-DEP-BLOCKED' ELSE 'E-DEP-STALE' END,
                            'producer_kind', p->>'producer_kind', 'producer_id', p->>'producer_id',
                            'reason', coalesce(p->>'reason', 'RECOMPUTE_REQUIRED'));
END
$fn$;

-- the refusing form, for the runtime's use points; the company must be the caller's
CREATE FUNCTION public.tfai_dep_check(p_company uuid, p_kind text, p_id uuid, p_version integer) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  IF p_company IS DISTINCT FROM public.tfai_ctx_company_id() THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  v := public.tfai_dep_verdict(p_company, p_kind, p_id, p_version);
  IF NOT (v->>'ok')::boolean THEN
    PERFORM public.tfai_refuse(v->>'code', jsonb_strip_nulls(jsonb_build_object(
      'producer_kind', v->>'producer_kind', 'producer_id', v->>'producer_id', 'reason', v->>'reason',
      'exception_id', v->>'exception_id')));
  END IF;
END
$fn$;

-- the dependency state of a workpaper for its DRAFT export: the workpaper and each current line that is not CURRENT
CREATE FUNCTION public.tfai_dep_workpaper(p_company uuid, p_workpaper uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  IF p_company IS DISTINCT FROM public.tfai_ctx_company_id() THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  RETURN jsonb_build_object(
    'state', coalesce((SELECT c.dep_state FROM public.tfai_dep_consumer c WHERE c.company_id = p_company
                         AND c.consumer_kind = 'WORKPAPER' AND c.consumer_id = p_workpaper AND c.consumer_version = 1),
                      'BLOCKED'),
    'lines', coalesce((SELECT jsonb_agg(jsonb_build_object('line_no', l.line_no, 'line_id', l.id, 'state', c.dep_state)
                                        ORDER BY l.line_no)
                         FROM public.tfai_workpaper_line l JOIN public.tfai_dep_consumer c
                           ON c.company_id = l.company_id AND c.consumer_kind = 'WORKPAPER_LINE' AND c.consumer_id = l.id
                          AND c.consumer_version = 1
                        WHERE l.company_id = p_company AND l.workpaper_id = p_workpaper AND c.superseded_by IS NULL
                          AND c.dep_state <> 'CURRENT'), '[]'::jsonb));
END
$fn$;

-- the markdown note of a workpaper export that is not CURRENT; empty when it is
CREATE FUNCTION public.tfai_dep_workpaper_note(p_company uuid, p_workpaper uuid) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN j->>'state' = 'CURRENT' THEN ''
              ELSE 'Dependencies: ' || (j->>'state') || coalesce(' — recompute lines '
                     || (SELECT string_agg(x->>'line_no', ', ' ORDER BY (x->>'line_no')::int)
                           FROM jsonb_array_elements(j->'lines') x), '') || E'\n\n' END
    FROM (SELECT public.tfai_dep_workpaper(p_company, p_workpaper) j) q
$fn$;

-- ---------------------------------------------------------------------------- 8. the dependency_status tool
CREATE FUNCTION public.tfai_dependency_status_do(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_kind text;
  v_id uuid;
  v_ver integer;
  s public.tfai_dep_consumer;
  v_front text[];
  v_level text[];
  v_seen text[] := '{}';
  v_out jsonb := '[]'::jsonb;
  v_depth integer := 0;
  v_count integer := 0;
  c record;
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  IF p ? 'consumer_kind' = p ? 'producer_kind' THEN
    PERFORM public.tfai_refuse('E-INPUT-SUBJECT', jsonb_build_object('param', 'consumer_kind'));
  END IF;
  IF p ? 'consumer_kind' THEN
    v_kind := p->>'consumer_kind';
    v_id := public.tfai_uuid(p->>'consumer_id');
    IF v_kind NOT IN ('PROPOSAL', 'WORKPAPER', 'WORKPAPER_LINE') OR v_id IS NULL THEN
      PERFORM public.tfai_refuse('E-INPUT-SUBJECT', jsonb_build_object('param', 'consumer_kind'));
    END IF;
    IF p ? 'version_no' THEN
      v_ver := CASE WHEN p->>'version_no' ~ '^[1-9][0-9]{0,8}$' THEN (p->>'version_no')::int END;
      IF v_ver IS NULL THEN PERFORM public.tfai_refuse('E-INPUT-SUBJECT', jsonb_build_object('param', 'version_no')); END IF;
    ELSIF v_kind = 'PROPOSAL' THEN
      SELECT current_version_no INTO v_ver FROM public.tfai_proposal WHERE company_id = p_company AND id = v_id;
    ELSE
      v_ver := 1;
    END IF;
    SELECT * INTO s FROM public.tfai_dep_consumer
     WHERE company_id = p_company AND consumer_kind = v_kind AND consumer_id = v_id AND consumer_version = v_ver;
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
    RETURN jsonb_build_object(
      'consumer', jsonb_build_object('kind', s.consumer_kind, 'id', s.consumer_id, 'version_no', s.consumer_version,
                                     'dep_state', s.dep_state, 'dep_reason', s.dep_reason,
                                     'approved_stale', s.approved_stale, 'superseded_by', s.superseded_by),
      'producers', coalesce((SELECT jsonb_agg(jsonb_build_object(
                     'producer_kind', d.producer_kind, 'producer_id', d.producer_id,
                     'producer_version', d.producer_version, 'producer_hash', d.producer_hash,
                     'live', public.tfai_dep_producer_state(d.company_id, d.producer_kind, d.producer_id,
                                                            d.producer_version, d.producer_hash))
                     || CASE WHEN d.producer_kind = 'EXTRACTED_VALUE' THEN
                          (SELECT jsonb_build_object('record_id', r.id, 'source_id', r.source_id, 'method', r.method,
                                                     'statement_id', r.statement_id)
                             FROM public.tfai_extracted_value v JOIN public.tfai_extraction_record r
                               ON r.company_id = v.company_id AND r.id = v.record_id
                            WHERE v.company_id = d.company_id AND v.id = d.producer_id)
                        ELSE '{}'::jsonb END
                     ORDER BY d.producer_kind, d.producer_id)
                     FROM public.tfai_dependency d
                    WHERE d.company_id = p_company AND d.consumer_kind = v_kind AND d.consumer_id = v_id
                      AND d.consumer_version = v_ver), '[]'::jsonb),
      'check', public.tfai_dep_verdict(p_company, v_kind, v_id, v_ver));
  END IF;
  -- the impact list of a producer: every current consumer version reachable from it, with its depth
  v_kind := p->>'producer_kind';
  v_id := public.tfai_uuid(p->>'producer_id');
  IF v_kind NOT IN ('SOURCE', 'EXTRACTED_VALUE', 'TXN_LINE', 'MANUAL_RECORD', 'EVENT', 'PROPOSAL', 'SETTINGS',
                    'SKILL_VERSION', 'WORKPAPER_LINE') OR v_id IS NULL THEN
    PERFORM public.tfai_refuse('E-INPUT-SUBJECT', jsonb_build_object('param', 'producer_kind'));
  END IF;
  IF (public.tfai_dep_now(p_company, v_kind, v_id)).hash IS NULL THEN
    RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
  END IF;
  v_front := ARRAY[v_kind || '|' || v_id];
  WHILE cardinality(v_front) > 0 AND v_count < 500 LOOP
    v_depth := v_depth + 1;
    v_level := '{}';
    FOR c IN SELECT DISTINCT d.consumer_kind, d.consumer_id, d.consumer_version, s2.dep_state, s2.approved_stale
               FROM unnest(v_front) f(k)
               JOIN public.tfai_dependency d ON d.company_id = p_company AND d.producer_kind = split_part(f.k, '|', 1)
                                            AND d.producer_id = split_part(f.k, '|', 2)::uuid
               JOIN public.tfai_dep_consumer s2 ON s2.company_id = d.company_id AND s2.consumer_kind = d.consumer_kind
                                               AND s2.consumer_id = d.consumer_id
                                               AND s2.consumer_version = d.consumer_version
              WHERE s2.superseded_by IS NULL
              ORDER BY d.consumer_kind, d.consumer_id LOOP
      IF NOT (c.consumer_kind || '|' || c.consumer_id) = ANY (v_seen) AND v_count < 500 THEN
        v_seen := v_seen || (c.consumer_kind || '|' || c.consumer_id);
        v_count := v_count + 1;
        v_out := v_out || jsonb_build_array(jsonb_build_object('kind', c.consumer_kind, 'id', c.consumer_id,
                                                               'version_no', c.consumer_version, 'dep_state', c.dep_state,
                                                               'approved_stale', c.approved_stale, 'depth', v_depth));
        IF public.tfai_dep_as_producer(c.consumer_kind) IS NOT NULL THEN
          v_level := v_level || (public.tfai_dep_as_producer(c.consumer_kind) || '|' || c.consumer_id);
        END IF;
      END IF;
    END LOOP;
    v_front := v_level;
  END LOOP;
  RETURN jsonb_build_object('producer', jsonb_build_object('kind', v_kind, 'id', v_id),
                            'impact', v_out, 'truncated', v_count >= 500);
END
$fn$;

CREATE FUNCTION public.tfai_tool_dependency_status(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
BEGIN
  IF v_cid IS NULL THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  RETURN public.tfai_dependency_status_do(v_cid, p);
END
$fn$;

-- ---------------------------------------------------------------------------- 9. use points in R0 functions
-- proposal approval: after the R0 checks (E-EXC-OPEN, E-VALIDATION keep their meaning), the dependency check
DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$  INSERT INTO public.tfai_confirmation (company_id, proposal_id, version_no$a$,
    $a$  IF v_dec = 'APPROVE' THEN
    PERFORM public.tfai_dep_check(pr.company_id, 'PROPOSAL', pr.id, pr.current_version_no);  -- WP-03 FU-15
  END IF;
  INSERT INTO public.tfai_confirmation (company_id, proposal_id, version_no$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_tool_proposal_decide(jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 patch of tfai_tool_proposal_decide: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

-- posting instructions: only for a version whose producers are still current
DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$  RETURN jsonb_build_object('instructions', public.tfai_instructions(v_id, true));$a$,
    $a$  PERFORM public.tfai_dep_check(public.tfai_ctx_company_id(), 'PROPOSAL', v_id,
                                (SELECT current_version_no FROM public.tfai_proposal WHERE id = v_id));  -- WP-03 FU-15
  RETURN jsonb_build_object('instructions', public.tfai_instructions(v_id, true));$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_tool_posting_instructions(jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 patch of tfai_tool_posting_instructions: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

-- the DRAFT workpaper export shows the dependency state (it is never a final export, so it does not refuse)
DO $do$
DECLARE
  d text;
  pairs text[] := ARRAY[
    $a$    || 'Period: ' || w.period_start$a$,
    $a$    || public.tfai_dep_workpaper_note(w.company_id, w.id)  -- WP-03 FU-15
    || 'Period: ' || w.period_start$a$,
    $a$'markdown', v_md, 'csv', v_csv);$a$,
    $a$'markdown', v_md, 'csv', v_csv,
                            'dependency', public.tfai_dep_workpaper(w.company_id, w.id));$a$];
  i int;
BEGIN
  d := pg_get_functiondef('public.tfai_tool_workpaper_export(jsonb)'::regprocedure);
  FOR i IN 1 .. cardinality(pairs) / 2 LOOP
    IF (length(d) - length(replace(d, pairs[2 * i - 1], ''))) / length(pairs[2 * i - 1]) <> 1 THEN
      RAISE EXCEPTION 'WP-03 patch of tfai_tool_workpaper_export: anchor % is not found exactly once', i;
    END IF;
    d := replace(d, pairs[2 * i - 1], pairs[2 * i]);
  END LOOP;
  EXECUTE d;
END
$do$;

-- the refusal detail the dispatcher passes on: the producer a dependency refusal names
CREATE OR REPLACE FUNCTION public.tfai_refusal_detail(p_detail text) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  j jsonb;
BEGIN
  IF p_detail IS NULL OR p_detail !~ '^\{"[a-z_]+": ' THEN RETURN '{}'::jsonb; END IF;
  j := p_detail::jsonb;  -- set only by tfai_field_require and tfai_refuse, always a JSON object
  RETURN coalesce((SELECT jsonb_object_agg(k, CASE WHEN jsonb_typeof(j->k) = 'string' THEN to_jsonb(left(j->>k, 64))
                                                   ELSE j->k END)
                   FROM unnest(ARRAY['rule', 'field', 'param', 'fields', 'version_no', 'reason', 'row', 'column',
                                     'producer_kind', 'producer_id', 'exception_id']) k WHERE j ? k), '{}'::jsonb);
END
$fn$;

-- the trigger functions keep EXECUTE until their triggers exist (the table owner creates them), see section 9
REVOKE ALL ON FUNCTION public.tfai_dep_sha(text),
  public.tfai_dep_now(uuid, text, uuid), public.tfai_dep_producer_state(uuid, text, uuid, integer, text),
  public.tfai_dep_rank(text), public.tfai_dep_evaluate(uuid, text, uuid, integer),
  public.tfai_dep_refresh(uuid, text, uuid, integer, jsonb), public.tfai_dep_as_producer(text),
  public.tfai_dep_propagate(uuid, text, uuid), public.tfai_dep_edge(uuid, text, uuid, integer, text, uuid, integer, text),
  public.tfai_dep_record(uuid, text, uuid, integer),
  public.tfai_dep_verdict(uuid, text, uuid, integer), public.tfai_dep_check(uuid, text, uuid, integer),
  public.tfai_dep_workpaper(uuid, uuid), public.tfai_dep_workpaper_note(uuid, uuid),
  public.tfai_dependency_status_do(uuid, jsonb), public.tfai_tool_dependency_status(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_dep_check(uuid, text, uuid, integer), public.tfai_dep_workpaper(uuid, uuid),
  public.tfai_dep_workpaper_note(uuid, uuid), public.tfai_dependency_status_do(uuid, jsonb),
  public.tfai_tool_dependency_status(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

CREATE TRIGGER tfai_dep_consumer_guard BEFORE UPDATE ON public.tfai_dep_consumer
  FOR EACH ROW EXECUTE FUNCTION public.tfai_dep_consumer_guard();
CREATE TRIGGER tfai_dep_consumer_no_delete BEFORE DELETE ON public.tfai_dep_consumer
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_dep_consumer_guard();
CREATE TRIGGER tfai_dependency_guard BEFORE UPDATE ON public.tfai_dependency
  FOR EACH ROW EXECUTE FUNCTION public.tfai_dependency_guard();
CREATE TRIGGER tfai_dependency_no_delete BEFORE DELETE ON public.tfai_dependency
  FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_dependency_guard();

-- ---------------------------------------------------------------------------- 10. backfill
-- every consumer that exists now gets its edges and state row, from its producers as they are now: workpapers before
-- their lines, proposal versions in order (each supersedes the one before)
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE r record;
BEGIN
  FOR r IN SELECT company_id, id FROM public.tfai_workpaper ORDER BY company_id, created_at, id LOOP
    PERFORM public.tfai_dep_record(r.company_id, 'WORKPAPER', r.id, 1);
  END LOOP;
  FOR r IN SELECT company_id, id FROM public.tfai_workpaper_line ORDER BY company_id, workpaper_id, created_at, id LOOP
    PERFORM public.tfai_dep_record(r.company_id, 'WORKPAPER_LINE', r.id, 1);
  END LOOP;
  FOR r IN SELECT company_id, proposal_id, version_no FROM public.tfai_proposal_version
            ORDER BY company_id, proposal_id, version_no LOOP
    PERFORM public.tfai_dep_record(r.company_id, 'PROPOSAL', r.proposal_id, r.version_no);
  END LOOP;
END
$do$;
RESET ROLE;

-- consumer rows: edges and state in the same transaction, whatever wrote the row
CREATE TRIGGER tfai_dep_proposal_version AFTER INSERT ON public.tfai_proposal_version
  FOR EACH ROW EXECUTE FUNCTION public.tfai_dep_on_consumer();
CREATE TRIGGER tfai_dep_workpaper AFTER INSERT ON public.tfai_workpaper
  FOR EACH ROW EXECUTE FUNCTION public.tfai_dep_on_consumer();
CREATE TRIGGER tfai_dep_workpaper_line AFTER INSERT ON public.tfai_workpaper_line
  FOR EACH ROW EXECUTE FUNCTION public.tfai_dep_on_consumer();
-- producer changes: the walk
CREATE TRIGGER tfai_dep_value AFTER UPDATE OF state ON public.tfai_extracted_value
  FOR EACH ROW WHEN (OLD.state IS DISTINCT FROM NEW.state) EXECUTE FUNCTION public.tfai_dep_on_producer();
CREATE TRIGGER tfai_dep_source AFTER UPDATE OF integrity_state, evidence_state ON public.tfai_source_record
  FOR EACH ROW WHEN (OLD.integrity_state IS DISTINCT FROM NEW.integrity_state
                     OR OLD.evidence_state IS DISTINCT FROM NEW.evidence_state)
  EXECUTE FUNCTION public.tfai_dep_on_producer();
CREATE TRIGGER tfai_dep_manual_record AFTER INSERT ON public.tfai_manual_record
  FOR EACH ROW WHEN (NEW.supersedes_id IS NOT NULL) EXECUTE FUNCTION public.tfai_dep_on_producer();
CREATE TRIGGER tfai_dep_settings AFTER INSERT ON public.tfai_profile_version
  FOR EACH ROW EXECUTE FUNCTION public.tfai_dep_on_producer();
CREATE TRIGGER tfai_dep_proposal AFTER UPDATE OF current_version_no, status ON public.tfai_proposal
  FOR EACH ROW WHEN (OLD.current_version_no IS DISTINCT FROM NEW.current_version_no
                     OR (OLD.status IN ('REJECTED', 'WITHDRAWN')) IS DISTINCT FROM (NEW.status IN ('REJECTED', 'WITHDRAWN')))
  EXECUTE FUNCTION public.tfai_dep_on_producer();
CREATE TRIGGER tfai_dep_skill AFTER UPDATE OF status ON public.tfai_skill_version
  FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status) EXECUTE FUNCTION public.tfai_dep_on_producer();

-- every trigger exists: no role executes the trigger functions directly
SET LOCAL ROLE tfai_svc;
REVOKE ALL ON FUNCTION public.tfai_dep_consumer_guard(), public.tfai_dependency_guard(), public.tfai_dep_on_consumer(),
  public.tfai_dep_on_producer() FROM PUBLIC;
RESET ROLE;

-- ---------------------------------------------------------------------------- 11. tool catalogue
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('dependency_status', 'tfai_tool_dependency_status', 'DENY_DEPENDENCY_READ', NULL, NULL, true, NULL, false, false,
   '{consumer_kind,consumer_id,version_no,producer_kind,producer_id}',
   'Whether a proposal, workpaper or workpaper line of the selected company is still current: each input it was made '
   || 'from with its version and whether that input changed (STALE) or can no longer be used (BLOCKED); or, for one '
   || 'input, every result that depends on it.');

-- Install check (BDR §9): the class list covers exactly the release's public tables.
DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;

-- ---------------------------------------------------------------------------- schema head 13
ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 13;
UPDATE public.tfai_instance SET schema_head = 13;
