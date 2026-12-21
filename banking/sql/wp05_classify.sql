-- WP-05 increment B, K3: classification of statement lines (FSD 1.0 Part B FU-17, Annex B §20; BNK-005, BNK-011;
-- decision TFAI-DEC-R1B-001).
--
--   classes                  OPERATING_EXPENSE, REVENUE_RECEIPT, CARD_SETTLEMENT, TRANSFER, LOAN_PRINCIPAL,
--                            CAPITAL_EXPENDITURE, INVESTMENT_PURCHASE, TAX_INSTALMENT, and UNRESOLVED for a line that
--                            no rule, pairing or confirmation classes
--   classification rules     tfai_class_rules: the company's versioned description rules, set by the user with a
--                            reason, never changed: text the description contains, direction (IN, OUT, ANY), account
--                            kind (BANK, CARD, ANY) and class. A rule is named by its version and position (v2 R3)
--   line classes             tfai_line_class: append-only versions per statement line with class, basis (RULE,
--                            PAIRING, CONFIRMATION, NONE), the rule or the transfer pairing that set it, reason, user
--                            and time. Basis order: a confirmation by the user wins; then a transfer or card settlement
--                            pairing (R0 transfer_pair); then exactly one matching class among the rules; otherwise
--                            UNRESOLVED (no match, or rules that disagree). A new version is written only when the
--                            result changes, so applying the rules again is idempotent; a reclassification by the user
--                            needs a reason (BNK-011). Reconciliations that read a line's class become STALE through
--                            their input hash (increment C)
--   R0 economic events       the R0 event kinds (EXPENSE, REVENUE, ASSET, TRANSFER, CARD_SETTLEMENT, UNRESOLVED) cannot
--                            hold the nine classes; the line class is the classification record and keeps the R0
--                            transfer or card settlement event it was paired by (builder choice, build note §1B)
--   worklist                 the worklist gains 'classification': unclassified and UNRESOLVED lines (BNK-005)
--   tools                    classification_rule_set, classification_rules_get, line_classify, line_class_history
--
-- Executed by tfai_migrator; functions owned by tfai_svc. Nothing here deletes a row. Schema head 24.

-- ---------------------------------------------------------------------------- 1. tables
CREATE TABLE public.tfai_class_rules (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  version_no integer NOT NULL CHECK (version_no >= 1),
  rules jsonb NOT NULL CHECK (jsonb_typeof(rules) = 'array'),
  rules_sha256 text NOT NULL CHECK (rules_sha256 ~ '^[0-9a-f]{64}$'),
  reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 3 AND 400),
  set_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  set_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, version_no)
);

CREATE TABLE public.tfai_line_class (
  company_id uuid NOT NULL,
  line_id uuid NOT NULL,
  version_no integer NOT NULL CHECK (version_no >= 1),
  class text NOT NULL CHECK (class IN ('OPERATING_EXPENSE', 'REVENUE_RECEIPT', 'CARD_SETTLEMENT', 'TRANSFER',
                                       'LOAN_PRINCIPAL', 'CAPITAL_EXPENDITURE', 'INVESTMENT_PURCHASE',
                                       'TAX_INSTALMENT', 'UNRESOLVED')),
  basis text NOT NULL CHECK (basis IN ('RULE', 'PAIRING', 'CONFIRMATION', 'NONE')),
  rules_version integer,
  rule_id text CHECK (rule_id ~ '^R[0-9]{1,3}$'),
  event_id uuid,
  reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 3 AND 400),
  set_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  set_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, line_id, version_no),
  FOREIGN KEY (company_id, line_id) REFERENCES public.tfai_txn_line (company_id, id),
  FOREIGN KEY (company_id, event_id) REFERENCES public.tfai_economic_event (company_id, id),
  CHECK ((basis = 'RULE') = (rule_id IS NOT NULL AND rules_version IS NOT NULL)),
  CHECK ((basis = 'PAIRING') = (event_id IS NOT NULL)),
  CHECK (basis <> 'PAIRING' OR class IN ('TRANSFER', 'CARD_SETTLEMENT')),
  CHECK ((basis = 'NONE') = (class = 'UNRESOLVED'))
);

INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES ('tfai_class_rules', 'BUSINESS_HISTORY', NULL),
                                                         ('tfai_line_class', 'BUSINESS_HISTORY', NULL);

ALTER TABLE public.tfai_class_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_class_rules FORCE ROW LEVEL SECURITY;
CREATE POLICY tfai_class_rules_svc_all ON public.tfai_class_rules FOR ALL TO tfai_svc USING (true) WITH CHECK (true);
ALTER TABLE public.tfai_line_class ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tfai_line_class FORCE ROW LEVEL SECURITY;
CREATE POLICY tfai_line_class_svc_all ON public.tfai_line_class FOR ALL TO tfai_svc USING (true) WITH CHECK (true);
REVOKE ALL ON public.tfai_class_rules, public.tfai_line_class FROM PUBLIC;
GRANT SELECT, INSERT ON public.tfai_class_rules, public.tfai_line_class TO tfai_svc;
GRANT DELETE ON public.tfai_class_rules, public.tfai_line_class TO tfai_bk_owner;  -- FU-33 (b) step 6: the Owner's reset

-- ---------------------------------------------------------------------------- 2. functions
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- money leaves the company: a decrease of a bank or asset account, an increase of a card or liability (R0 transfer_pair)
CREATE FUNCTION public.tfai_line_out(p_account_kind text, p_effect text) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT (p_account_kind IN ('BANK', 'OTHER_ASSET')) = (p_effect = 'DECREASE')
$fn$;

CREATE FUNCTION public.tfai_class_rules_current(p_company uuid) RETURNS public.tfai_class_rules
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(
    (SELECT r FROM public.tfai_class_rules r WHERE r.company_id = p_company ORDER BY r.version_no DESC LIMIT 1),
    ROW(p_company, 0, '[]'::jsonb, repeat('0', 64), 'default', 0, 'epoch'::timestamptz)::public.tfai_class_rules)
$fn$;

CREATE FUNCTION public.tfai_class_rules_get_do(p_company uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE r public.tfai_class_rules;
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);  -- R1A2-REV-001
  r := public.tfai_class_rules_current(p_company);
  RETURN jsonb_build_object('version_no', r.version_no, 'rules', r.rules, 'rules_sha256', r.rules_sha256,
                            'reason', CASE WHEN r.version_no > 0 THEN r.reason END,
                            'set_at', CASE WHEN r.version_no > 0 THEN r.set_at END);
END
$fn$;

-- classification_rule_set: the complete rule list, validated, as a new version with the user's reason
CREATE FUNCTION public.tfai_class_rules_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_reason text := btrim(coalesce(p ->> 'reason', ''));
  x jsonb;
  k text;
  i integer := 0;
  v_rules jsonb := '[]'::jsonb;
  v_text text;
  v_dir text;
  v_kind text;
  v_class text;
  cur public.tfai_class_rules;
  v_sha text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF jsonb_typeof(p -> 'rules') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'rules') > 200 THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'rules'));
  END IF;
  IF length(v_reason) NOT BETWEEN 3 AND 400 THEN RAISE EXCEPTION 'E-INPUT-REASON' USING ERRCODE = 'TFA01'; END IF;
  FOR x IN SELECT e FROM jsonb_array_elements(p -> 'rules') e LOOP
    i := i + 1;
    IF jsonb_typeof(x) IS DISTINCT FROM 'object' THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'rules', 'row', i));
    END IF;
    FOR k IN SELECT jsonb_object_keys(x) LOOP
      IF k NOT IN ('contains', 'direction', 'account_kind', 'class') THEN
        PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'rules', 'row', i, 'param', k));
      END IF;
    END LOOP;
    v_text := btrim(coalesce(x ->> 'contains', ''));
    v_dir := coalesce(x ->> 'direction', 'ANY');
    v_kind := coalesce(x ->> 'account_kind', 'ANY');
    v_class := coalesce(x ->> 'class', '');
    IF jsonb_typeof(x -> 'contains') IS DISTINCT FROM 'string' OR length(v_text) NOT BETWEEN 2 AND 60 THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'contains', 'row', i));
    END IF;
    IF v_dir NOT IN ('IN', 'OUT', 'ANY') THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'direction', 'row', i));
    END IF;
    IF v_kind NOT IN ('BANK', 'CARD', 'ANY') THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'account_kind', 'row', i));
    END IF;
    IF v_class NOT IN ('OPERATING_EXPENSE', 'REVENUE_RECEIPT', 'CARD_SETTLEMENT', 'TRANSFER', 'LOAN_PRINCIPAL',
                       'CAPITAL_EXPENDITURE', 'INVESTMENT_PURCHASE', 'TAX_INSTALMENT') THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'class', 'row', i));
    END IF;
    v_rules := v_rules || jsonb_build_array(jsonb_build_object('rule_id', 'R' || i, 'contains', v_text,
                                                               'direction', v_dir, 'account_kind', v_kind,
                                                               'class', v_class));
  END LOOP;
  PERFORM 1 FROM public.tfai_company WHERE id = p_company FOR UPDATE;  -- one version at a time
  cur := public.tfai_class_rules_current(p_company);
  v_sha := encode(sha256(convert_to(v_rules::text, 'UTF8')), 'hex');
  IF v_sha = cur.rules_sha256 THEN
    RETURN jsonb_build_object('version_no', cur.version_no, 'rules_sha256', v_sha, 'unchanged', true);
  END IF;
  INSERT INTO public.tfai_class_rules (company_id, version_no, rules, rules_sha256, reason, set_by_id, set_at)
  VALUES (p_company, cur.version_no + 1, v_rules, v_sha, v_reason, p_user, now());
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, p_user, 'USER', 'CLASSIFICATION_RULES_SET', 'company:' || p_company,
          jsonb_build_object('version_no', cur.version_no + 1, 'rules', jsonb_array_length(v_rules),
                             'rules_sha256', v_sha));
  RETURN jsonb_build_object('version_no', cur.version_no + 1, 'rules_sha256', v_sha, 'unchanged', false);
END
$fn$;

CREATE FUNCTION public.tfai_line_class_json(c public.tfai_line_class) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('version_no', c.version_no, 'class', c.class, 'basis', c.basis,
                            'rules_version', c.rules_version, 'rule_id', c.rule_id, 'event_id', c.event_id,
                            'reason', c.reason, 'set_by_id', c.set_by_id, 'set_at', c.set_at)
$fn$;

-- the class the line would have now (without writing it): confirmation, pairing, one rule class, or UNRESOLVED
CREATE FUNCTION public.tfai_line_class_target(p_company uuid, p_line uuid, p_rules public.tfai_class_rules)
RETURNS public.tfai_line_class
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  l record;
  cur public.tfai_line_class;
  t public.tfai_line_class;
  v_out boolean;
  v_hits jsonb;
BEGIN
  SELECT x.*, a.kind AS account_kind, e.kind AS event_kind INTO l
    FROM public.tfai_txn_line x JOIN public.tfai_account a ON a.company_id = x.company_id AND a.id = x.account_id
    LEFT JOIN public.tfai_economic_event e ON e.company_id = x.company_id AND e.id = x.economic_event_id
   WHERE x.company_id = p_company AND x.id = p_line;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO cur FROM public.tfai_line_class c WHERE c.company_id = p_company AND c.line_id = p_line
   ORDER BY c.version_no DESC LIMIT 1;
  IF cur.basis = 'CONFIRMATION' THEN RETURN cur; END IF;
  t.company_id := p_company;
  t.line_id := p_line;
  IF l.event_kind IN ('TRANSFER', 'CARD_SETTLEMENT') THEN
    t.class := l.event_kind; t.basis := 'PAIRING'; t.event_id := l.economic_event_id;
    t.reason := 'paired as ' || lower(replace(l.event_kind, '_', ' '));
    RETURN t;
  END IF;
  v_out := public.tfai_line_out(l.account_kind, l.effect);
  SELECT coalesce(jsonb_agg(r ORDER BY o), '[]') INTO v_hits
    FROM jsonb_array_elements(p_rules.rules) WITH ORDINALITY q(r, o)
   WHERE strpos(lower(l.description), lower(r ->> 'contains')) > 0
     AND (r ->> 'direction' = 'ANY' OR (r ->> 'direction' = 'OUT') = v_out)
     AND (r ->> 'account_kind' = 'ANY' OR r ->> 'account_kind' = l.account_kind);
  IF (SELECT count(DISTINCT h ->> 'class') FROM jsonb_array_elements(v_hits) h) = 1 THEN
    t.class := v_hits -> 0 ->> 'class'; t.basis := 'RULE'; t.rules_version := p_rules.version_no;
    t.rule_id := v_hits -> 0 ->> 'rule_id';
    t.reason := 'classification rules version ' || p_rules.version_no || ', rule ' || t.rule_id;
  ELSE
    t.class := 'UNRESOLVED'; t.basis := 'NONE';
    t.reason := CASE WHEN jsonb_array_length(v_hits) = 0 THEN 'no classification rule matches'
                     ELSE 'classification rules version ' || p_rules.version_no || ' disagree: '
                          || (SELECT string_agg(h ->> 'rule_id', ', ') FROM jsonb_array_elements(v_hits) h) END;
  END IF;
  RETURN t;
END
$fn$;

-- write the target class as a new version when it differs from the current one; returns the current version
CREATE FUNCTION public.tfai_line_class_apply(p_company uuid, p_user bigint, p_line uuid) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  cur public.tfai_line_class;
  t public.tfai_line_class;
BEGIN
  SELECT * INTO cur FROM public.tfai_line_class c WHERE c.company_id = p_company AND c.line_id = p_line
   ORDER BY c.version_no DESC LIMIT 1;
  t := public.tfai_line_class_target(p_company, p_line, public.tfai_class_rules_current(p_company));
  IF cur.version_no IS NOT NULL AND (cur.class, cur.basis, cur.rules_version, cur.rule_id, cur.event_id)
     IS NOT DISTINCT FROM (t.class, t.basis, t.rules_version, t.rule_id, t.event_id) THEN
    RETURN jsonb_build_object('line_id', p_line, 'changed', false) || public.tfai_line_class_json(cur);
  END IF;
  t.version_no := coalesce(cur.version_no, 0) + 1;
  t.set_by_id := p_user;
  t.set_at := now();
  INSERT INTO public.tfai_line_class SELECT t.*;
  RETURN jsonb_build_object('line_id', p_line, 'changed', true) || public.tfai_line_class_json(t);
END
$fn$;

-- line_classify: apply the rules to a statement's lines, or to an account's lines of a month; or confirm one line's
-- class with a reason (BNK-011: a reclassification without a reason is refused)
CREATE FUNCTION public.tfai_line_classify_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_reason text := btrim(coalesce(p ->> 'reason', ''));
  v_line uuid;
  v_class text := p ->> 'class';
  cur public.tfai_line_class;
  t public.tfai_line_class;
  v_from date;
  v_out jsonb := '[]'::jsonb;
  v_ids uuid[];
  v_n integer := 0;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF p ? 'line_id' THEN
    IF p ? 'statement_id' OR p ? 'account_id' OR p ? 'month' THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'line_id'));
    END IF;
    v_line := public.tfai_uuid(p ->> 'line_id');
    PERFORM pg_advisory_xact_lock(hashtext('tfai_line_class:' || p_company));  -- one classification at a time
    PERFORM 1 FROM public.tfai_txn_line WHERE company_id = p_company AND id = v_line;
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
    IF NOT p ? 'class' THEN  -- apply the rules to this line only
      RETURN jsonb_build_object('lines', jsonb_build_array(public.tfai_line_class_apply(p_company, p_user, v_line)));
    END IF;
    IF v_class IS NULL OR v_class NOT IN ('OPERATING_EXPENSE', 'REVENUE_RECEIPT', 'CARD_SETTLEMENT', 'TRANSFER',
                                          'LOAN_PRINCIPAL', 'CAPITAL_EXPENDITURE', 'INVESTMENT_PURCHASE',
                                          'TAX_INSTALMENT') THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'class'));
    END IF;
    IF length(v_reason) NOT BETWEEN 3 AND 400 THEN RAISE EXCEPTION 'E-INPUT-REASON' USING ERRCODE = 'TFA01'; END IF;
    SELECT * INTO cur FROM public.tfai_line_class c WHERE c.company_id = p_company AND c.line_id = v_line
     ORDER BY c.version_no DESC LIMIT 1;
    IF cur.basis = 'CONFIRMATION' AND cur.class = v_class THEN
      RETURN jsonb_build_object('lines', jsonb_build_array(
        jsonb_build_object('line_id', v_line, 'changed', false) || public.tfai_line_class_json(cur)));
    END IF;
    t.company_id := p_company; t.line_id := v_line; t.version_no := coalesce(cur.version_no, 0) + 1;
    t.class := v_class; t.basis := 'CONFIRMATION'; t.reason := v_reason; t.set_by_id := p_user; t.set_at := now();
    INSERT INTO public.tfai_line_class SELECT t.*;
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
    VALUES (p_company, p_user, 'USER', 'LINE_CLASS_CONFIRMED', 'txn_line:' || v_line,
            jsonb_build_object('version_no', t.version_no, 'class', v_class, 'previous_class', cur.class));
    RETURN jsonb_build_object('lines', jsonb_build_array(
      jsonb_build_object('line_id', v_line, 'changed', true) || public.tfai_line_class_json(t)));
  END IF;
  IF p ? 'statement_id' THEN
    IF p ? 'account_id' OR p ? 'month' THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'statement_id'));
    END IF;
    PERFORM 1 FROM public.tfai_statement WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'statement_id');
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
    SELECT coalesce(array_agg(id ORDER BY line_no), '{}') INTO v_ids FROM public.tfai_txn_line
     WHERE company_id = p_company AND statement_id = public.tfai_uuid(p ->> 'statement_id');
  ELSIF p ? 'account_id' THEN
    IF coalesce(p ->> 'month', '') !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'month'));
    END IF;
    PERFORM 1 FROM public.tfai_account WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'account_id');
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
    v_from := (p ->> 'month' || '-01')::date;
    SELECT coalesce(array_agg(id ORDER BY posted_on, statement_id, line_no), '{}') INTO v_ids FROM public.tfai_txn_line
     WHERE company_id = p_company AND account_id = public.tfai_uuid(p ->> 'account_id') AND duplicate_of_id IS NULL
       AND posted_on >= v_from AND posted_on < (v_from + interval '1 month')::date;
  ELSE
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'statement_id'));
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('tfai_line_class:' || p_company));  -- one classification at a time
  FOR v_line IN SELECT unnest(v_ids) LOOP
    v_out := v_out || jsonb_build_array(public.tfai_line_class_apply(p_company, p_user, v_line));
  END LOOP;
  v_n := (SELECT count(*) FROM jsonb_array_elements(v_out) o WHERE (o ->> 'changed')::boolean);
  IF v_n > 0 THEN
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
    VALUES (p_company, p_user, 'USER', 'LINES_CLASSIFIED', 'company:' || p_company,
            jsonb_build_object('rules_version', (public.tfai_class_rules_current(p_company)).version_no,
                               'lines', cardinality(v_ids), 'changed', v_n));
  END IF;
  RETURN jsonb_build_object('rules_version', (public.tfai_class_rules_current(p_company)).version_no, 'lines', v_out,
                            'classes', (SELECT coalesce(jsonb_object_agg(c, n), '{}') FROM (
                                          SELECT o ->> 'class' c, count(*) n FROM jsonb_array_elements(v_out) o
                                           GROUP BY 1) s));
END
$fn$;

CREATE FUNCTION public.tfai_line_class_history_do(p_company uuid, p_line uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  PERFORM 1 FROM public.tfai_txn_line WHERE company_id = p_company AND id = p_line;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  RETURN jsonb_build_object('line_id', p_line, 'versions', (
    SELECT coalesce(jsonb_agg(public.tfai_line_class_json(c) ORDER BY c.version_no), '[]')
      FROM public.tfai_line_class c WHERE c.company_id = p_company AND c.line_id = p_line));
END
$fn$;

-- the worklist part: lines without a class and lines whose current class is UNRESOLVED (BNK-005)
CREATE FUNCTION public.tfai_class_worklist(p_company uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  RETURN (
    WITH cur AS (
      SELECT l.id, l.account_id, l.posted_on, l.effect, l.amount_minor, l.currency, l.description,
             (SELECT c.class FROM public.tfai_line_class c WHERE c.company_id = l.company_id AND c.line_id = l.id
               ORDER BY c.version_no DESC LIMIT 1) AS class
        FROM public.tfai_txn_line l WHERE l.company_id = p_company AND l.duplicate_of_id IS NULL)
    SELECT jsonb_build_object('classification', jsonb_build_object(
      'unclassified', count(*) FILTER (WHERE cur.class IS NULL),
      'unresolved', count(*) FILTER (WHERE cur.class = 'UNRESOLVED'),
      'lines', coalesce((SELECT jsonb_agg(jsonb_build_object('line_id', q.id, 'account_id', q.account_id,
                                                             'posted_on', q.posted_on, 'effect', q.effect,
                                                             'amount', public.tfai_minor_decimal(q.amount_minor, q.currency),
                                                             'currency', q.currency, 'description', q.description)
                                          ORDER BY q.posted_on, q.id)
                           FROM (SELECT * FROM cur WHERE cur.class = 'UNRESOLVED' ORDER BY posted_on, id LIMIT 50) q),
                        '[]'::jsonb)))
      FROM cur);
END
$fn$;

-- R1B-REV-012: the classification rules and a line's confirmed class are the user's decisions; applying the
-- confirmed rules to lines is not
CREATE FUNCTION public.tfai_decision_subject_class_rules(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('rules_version', r.version_no, 'rules_sha256', r.rules_sha256)
    FROM (SELECT (public.tfai_class_rules_current(p_company)).*) r
$fn$;

CREATE FUNCTION public.tfai_decision_subject_line_class(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('line_id', p ->> 'line_id',
    'class', (SELECT jsonb_build_object('version_no', c.version_no, 'class', c.class, 'basis', c.basis)
                FROM public.tfai_line_class c WHERE c.company_id = p_company
                 AND c.line_id = public.tfai_uuid(p ->> 'line_id') ORDER BY c.version_no DESC LIMIT 1))
$fn$;

CREATE FUNCTION public.tfai_tool_classification_rule_set(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('classification_rule_set', p);  -- R1B-REV-012: the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_class_rules_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_classification_rules_get(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_class_rules_get_do(public.tfai_ctx_company_id());
END
$fn$;

CREATE FUNCTION public.tfai_tool_line_classify(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  IF p ? 'class' THEN  -- R1B-REV-012: a line's class confirmed by the user, in the web app
    v := public.tfai_user_act('line_classify', p);
    IF v IS NOT NULL THEN RETURN v; END IF;
  END IF;
  RETURN public.tfai_line_classify_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_line_class_history(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_line_class_history_do(public.tfai_ctx_company_id(), public.tfai_uuid(p ->> 'line_id'));
END
$fn$;

-- the worklist: R0, the WP-03 exceptions, the WP-01 settings and (WP-05 B) the classification part
CREATE OR REPLACE FUNCTION public.tfai_tool_worklist(p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_r0_worklist(p) || public.tfai_exc_worklist(public.tfai_ctx_company_id())  -- WP-03 FU-21
    || public.tfai_class_worklist(public.tfai_ctx_company_id())  -- WP-05 B (BNK-005)
    || jsonb_build_object('settings', (
    SELECT jsonb_build_object(
      'accepted_version_no', a.version_no,
      'pending_version_no', (SELECT s.version_no FROM public.tfai_settings_version s
                              WHERE s.company_id = public.tfai_ctx_company_id() AND s.state = 'PENDING_CONFIRMATION'),
      'unresolved', to_jsonb(coalesce(a.unresolved, '{}')),
      'unconfirmed', (SELECT coalesce(jsonb_agg(f.path ORDER BY f.path), '[]') FROM public.tfai_settings_flat(a.content) f
                       WHERE coalesce(a.provenance->f.path->>'state', 'ENTERED') = 'ENTERED'),
      'records_arrangement_required', coalesce(public.tfai_settings_records_arrangement(a.content), false))
      FROM (SELECT (public.tfai_settings_accepted(public.tfai_ctx_company_id())).*) a))
$fn$;

REVOKE ALL ON FUNCTION public.tfai_line_out(text, text), public.tfai_class_rules_current(uuid),
  public.tfai_class_rules_get_do(uuid), public.tfai_class_rules_set_do(uuid, bigint, jsonb),
  public.tfai_line_class_json(public.tfai_line_class),
  public.tfai_line_class_target(uuid, uuid, public.tfai_class_rules), public.tfai_line_class_apply(uuid, bigint, uuid),
  public.tfai_line_classify_do(uuid, bigint, jsonb), public.tfai_line_class_history_do(uuid, uuid),
  public.tfai_class_worklist(uuid), public.tfai_tool_classification_rule_set(jsonb),
  public.tfai_tool_classification_rules_get(jsonb), public.tfai_tool_line_classify(jsonb),
  public.tfai_tool_line_class_history(jsonb), public.tfai_decision_subject_class_rules(uuid, jsonb),
  public.tfai_decision_subject_line_class(uuid, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_class_rules_get_do(uuid), public.tfai_class_rules_set_do(uuid, bigint, jsonb),
  public.tfai_line_classify_do(uuid, bigint, jsonb), public.tfai_line_class_history_do(uuid, uuid),
  public.tfai_class_worklist(uuid), public.tfai_tool_classification_rule_set(jsonb),
  public.tfai_tool_classification_rules_get(jsonb), public.tfai_tool_line_classify(jsonb),
  public.tfai_tool_line_class_history(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- ---------------------------------------------------------------------------- 3. tool catalogue
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('classification_rule_set', 'tfai_tool_classification_rule_set', 'DENY_CLASS_RULES', NULL, NULL, false,
   'EDIT_DRAFT', false, false, '{rules,reason}',
   'Record a new version of the company''s statement line classification rules with a reason: each rule names text '
   || 'the description contains, the direction (IN, OUT, ANY), the account kind (BANK, CARD, ANY) and the class. '
   || 'Earlier versions stay readable.'),
  ('classification_rules_get', 'tfai_tool_classification_rules_get', 'DENY_CLASS_READ', NULL, NULL, true,
   'EDIT_DRAFT', false, true, '{}',
   'The company''s current statement line classification rules with their version and reason.'),
  ('line_classify', 'tfai_tool_line_classify', 'DENY_LINE_CLASSIFY', NULL, NULL, false,
   'EDIT_DRAFT', false, false, '{statement_id,account_id,month,line_id,class,reason}',
   'Classify statement lines: apply the classification rules to a statement (statement_id), to an account''s lines '
   || 'of a month (account_id, month) or to one line (line_id); or confirm one line''s class with a reason '
   || '(line_id, class, reason). Each change is a new version; a line no rule or pairing classes stays UNRESOLVED.'),
  ('line_class_history', 'tfai_tool_line_class_history', 'DENY_LINE_CLASS_READ', NULL, NULL, true,
   'EDIT_DRAFT', false, true, '{line_id}',
   'Every classification version of one statement line with its basis, rule, reason, user and time.');

INSERT INTO public.tfai_user_decision_tool (tool, subject_fn, delivered_by) VALUES  -- R1B-REV-012
  ('classification_rule_set', 'tfai_decision_subject_class_rules', 'WP-05'),
  ('line_classify', 'tfai_decision_subject_line_class', 'WP-05');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 24;
UPDATE public.tfai_instance SET schema_head = 24;

DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
