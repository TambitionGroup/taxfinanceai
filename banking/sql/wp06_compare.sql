-- WP-06 increment C, K3: comparison of two journal exports of the designated ledger (FSD 1.0 Part B FU-18 §21;
-- LED-005; decision TFAI-DEC-R1B-001).
--
--   entries                  a JOURNAL_LINES snapshot (R0 snapshot_import) is read as entries by the ledger's entry
--                            identity (R0 entry_identity): 'G:<group>' (GROUP_COLUMN) or 'K:<external key>'
--                            (EXTERNAL_KEY). An entry is its rows: date, account, debit, credit, currency and memo; the
--                            account code is compared by the snapshot's account rule (EXACT or CASEFOLD)
--   ledger_compare           the older and the newer snapshot of one ledger (the older defaults to the snapshot imported
--                            just before the newer one): ADDED, REMOVED and CHANGED entries; a change names its fields
--                            (lines, entry_date, account_code, amount, currency, memo) and the accounts whose net amount
--                            moved, with the amount. One comparison per pair: asking again returns it (UNCHANGED)
--   coverage                 R1B-REV-007: two exports are compared on their common coverage, the overlap of their
--                            periods (none: refused, NO_COMMON_COVERAGE). An entry in both is compared wherever it is
--                            dated. An entry in one export only is ADDED or REMOVED only when all its dates lie in the
--                            common coverage; otherwise it was not observed by the other export and is EXCLUDED: no
--                            difference, no exception, no correction evidence. The comparison keeps the common
--                            coverage, both exports' periods, the ranges only one export covers and the excluded
--                            entries, as evidence of what was not compared
--   explanation              an added entry that carries a posting attestation of TaxFinanceAI (its reference token in
--                            the memo, or its external key) is ATTESTATION. Anything else is UNEXPECTED: an exception
--                            UNEXPECTED_LEDGER_CHANGE (MEDIUM) on the difference, naming the accounts, the amount and
--                            both snapshots. The user accepts it with exception_resolve and a reason (WP-06 plan point
--                            3): the difference is then ACCEPTED, a fact of the newer export. The same change seen again
--                            (the same entry before and after, in a later comparison) keeps its exception: no second
--                            exception and no duplicate fact. Increment D adds the correction requests
--   nothing is overwritten   the comparison reads both snapshots and writes only its own rows and exceptions; no
--                            snapshot, proposal, attestation or readback changes
--
-- Executed by tfai_migrator; functions owned by tfai_svc. Nothing here deletes a row. Schema head 30.
-- ---------------------------------------------------------------------------- 1. tables
CREATE TABLE public.tfai_ledger_compare (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  ledger_identity text NOT NULL,
  old_snapshot_id uuid NOT NULL,
  new_snapshot_id uuid NOT NULL,
  added_count integer NOT NULL CHECK (added_count >= 0),
  removed_count integer NOT NULL CHECK (removed_count >= 0),
  changed_count integer NOT NULL CHECK (changed_count >= 0),
  unchanged_count integer NOT NULL CHECK (unchanged_count >= 0),
  excluded_count integer NOT NULL DEFAULT 0 CHECK (excluded_count >= 0),  -- R1B-REV-007
  coverage jsonb NOT NULL CHECK (jsonb_typeof(coverage) = 'object'),     -- R1B-REV-007
  compared_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  compared_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, id), UNIQUE (id), UNIQUE (company_id, old_snapshot_id, new_snapshot_id),
  FOREIGN KEY (company_id, old_snapshot_id) REFERENCES public.tfai_ledger_snapshot (company_id, id),
  FOREIGN KEY (company_id, new_snapshot_id) REFERENCES public.tfai_ledger_snapshot (company_id, id),
  CHECK (old_snapshot_id <> new_snapshot_id)
);
CREATE TABLE public.tfai_ledger_difference (
  company_id uuid NOT NULL,
  id uuid NOT NULL,
  compare_id uuid NOT NULL,
  seq integer NOT NULL CHECK (seq > 0),
  entry_key text NOT NULL CHECK (length(entry_key) BETWEEN 3 AND 122),
  change text NOT NULL CHECK (change IN ('ADDED', 'REMOVED', 'CHANGED')),
  fields jsonb NOT NULL DEFAULT '[]' CHECK (jsonb_typeof(fields) = 'array'),
  old_sha256 text CHECK (old_sha256 ~ '^[0-9a-f]{64}$'),
  new_sha256 text CHECK (new_sha256 ~ '^[0-9a-f]{64}$'),
  old_rows integer[] NOT NULL DEFAULT '{}',
  new_rows integer[] NOT NULL DEFAULT '{}',
  accounts jsonb NOT NULL CHECK (jsonb_typeof(accounts) = 'array'),
  amount_minor bigint NOT NULL CHECK (amount_minor >= 0),
  currency text NOT NULL REFERENCES public.tfai_currency (code),
  basis text NOT NULL CHECK (basis IN ('ATTESTATION', 'UNEXPECTED')),
  attestation_id uuid,
  exception_id uuid,  -- no foreign key, as tfai_exception_disposition (the exception register is R0's)
  PRIMARY KEY (company_id, id), UNIQUE (id), UNIQUE (company_id, compare_id, seq),
  FOREIGN KEY (company_id, compare_id) REFERENCES public.tfai_ledger_compare (company_id, id),
  FOREIGN KEY (company_id, attestation_id) REFERENCES public.tfai_posting_attestation (company_id, id),
  CHECK ((change = 'ADDED') = (old_sha256 IS NULL) AND (change = 'REMOVED') = (new_sha256 IS NULL)),
  CHECK (change <> 'CHANGED' OR old_sha256 <> new_sha256),
  CHECK ((basis = 'ATTESTATION') = (attestation_id IS NOT NULL)),
  CHECK ((basis = 'UNEXPECTED') = (exception_id IS NOT NULL))
);
CREATE INDEX tfai_ledger_difference_entry ON public.tfai_ledger_difference (company_id, entry_key, change);

INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES ('tfai_ledger_compare', 'BUSINESS_HISTORY', NULL),
  ('tfai_ledger_difference', 'BUSINESS_HISTORY', NULL);
INSERT INTO public.tfai_evidence_ref_key (key) VALUES ('ledger_compare_id'), ('old_snapshot_id'), ('entry_key'),
  ('change'), ('accounts'), ('amount_minor');
INSERT INTO public.tfai_exception_subject VALUES ('LEDGER_DIFFERENCE');

DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_ledger_compare', 'tfai_ledger_difference'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO tfai_svc USING (true) WITH CHECK (true)', t || '_svc_all', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
    EXECUTE format('GRANT SELECT, INSERT ON public.%I TO tfai_svc', t);
    EXECUTE format('GRANT DELETE ON public.%I TO tfai_bk_owner', t);  -- FU-33 (b) step 6: the Owner's reset only
  END LOOP;
END
$do$;

-- ---------------------------------------------------------------------------- 2. functions
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the entries of a JOURNAL_LINES snapshot by entry identity; NULL key: a row whose identity is not knowable
CREATE FUNCTION public.tfai_ledger_entries(p_snapshot uuid)
  RETURNS TABLE (entry_key text, sha256 text, row_nos integer[], currency text, debit_minor bigint, nets jsonb,
                 dates jsonb, accounts jsonb, amounts jsonb, currencies jsonb, memos jsonb, line_count integer,
                 tokens text[], external_keys text[])
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH s AS (SELECT * FROM public.tfai_ledger_snapshot WHERE id = p_snapshot),
  r AS (
    SELECT CASE s.entry_identity WHEN 'GROUP_COLUMN' THEN 'G:' || x.entry_group_key
                                 ELSE 'K:' || x.external_key END AS k,
           x.row_no, x.entry_date, public.tfai_account_canon(x.account_code, s.account_code_rule) AS acct,
           btrim(coalesce(x.account_code, '')) AS acct_shown,
           coalesce(x.debit_minor, 0) AS dr, coalesce(x.credit_minor, 0) AS cr, x.currency, x.memo, x.memo_tokens,
           x.external_key
      FROM public.tfai_ledger_row x JOIN s ON s.company_id = x.company_id AND s.id = x.snapshot_id
  ),
  n AS (  -- the net of each account in each entry
    SELECT k, acct, min(acct_shown) AS shown, sum(dr - cr) AS net FROM r GROUP BY k, acct
  )
  SELECT r.k,
         encode(sha256(convert_to(jsonb_agg(jsonb_build_array(r.entry_date, r.acct, r.dr, r.cr, r.currency, r.memo)
                                            ORDER BY r.acct, r.dr, r.cr, r.currency, r.memo, r.entry_date)::text,
                                  'UTF8')), 'hex'),
         array_agg(r.row_no ORDER BY r.row_no), min(r.currency), sum(r.dr)::bigint,
         (SELECT jsonb_object_agg(n.acct, jsonb_build_object('shown', n.shown, 'net', n.net)) FROM n WHERE n.k = r.k),
         jsonb_agg(r.entry_date ORDER BY r.entry_date), jsonb_agg(r.acct ORDER BY r.acct),
         jsonb_agg(jsonb_build_array(r.dr, r.cr) ORDER BY r.dr, r.cr), jsonb_agg(r.currency ORDER BY r.currency),
         jsonb_agg(r.memo ORDER BY r.memo), count(*)::integer,
         array(SELECT DISTINCT t FROM r r2, unnest(r2.memo_tokens) t WHERE r2.k = r.k ORDER BY t),
         array(SELECT DISTINCT r2.external_key FROM r r2 WHERE r2.k = r.k AND r2.external_key IS NOT NULL
                ORDER BY r2.external_key)
    FROM r GROUP BY r.k
$fn$;

-- R1B-REV-007: what one entry is to the comparison. In both exports: UNCHANGED or CHANGED. In one export only: ADDED or
-- REMOVED when all its dates (p_dates, ascending) lie in the common coverage, else EXCLUDED (not observed by the other)
CREATE FUNCTION public.tfai_ledger_entry_change(p_old text, p_new text, p_old_sha text, p_new_sha text, p_dates jsonb,
                                                p_from date, p_to date) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN p_old IS NOT NULL AND p_new IS NOT NULL THEN
                CASE WHEN p_old_sha = p_new_sha THEN 'UNCHANGED' ELSE 'CHANGED' END
              WHEN (p_dates ->> 0)::date >= p_from AND (p_dates ->> -1)::date <= p_to THEN
                CASE WHEN p_old IS NULL THEN 'ADDED' ELSE 'REMOVED' END
              ELSE 'EXCLUDED' END
$fn$;

-- R1B-REV-007: the parts of [p_start, p_end] outside [p_from, p_to] (at most two ranges)
CREATE FUNCTION public.tfai_date_ranges_outside(p_start date, p_end date, p_from date, p_to date) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(r ORDER BY o), '[]'::jsonb) FROM (
    SELECT 1 AS o, jsonb_build_object('from', p_start, 'to', least(p_end, p_from - 1)) AS r WHERE p_start < p_from
    UNION ALL
    SELECT 2, jsonb_build_object('from', greatest(p_start, p_to + 1), 'to', p_end) WHERE p_end > p_to) q
$fn$;

-- the posting attestation an added entry carries (its reference token, or its external key on a LEDGER_ENTRY_ID ledger)
CREATE FUNCTION public.tfai_ledger_entry_attestation(p_company uuid, p_snapshot uuid, p_tokens text[], p_keys text[])
  RETURNS uuid
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT a.id FROM public.tfai_posting_attestation a
    JOIN public.tfai_ledger_snapshot s ON s.company_id = a.company_id AND s.id = p_snapshot
   WHERE a.company_id = p_company AND a.ledger_identity = s.ledger_identity
     AND CASE WHEN s.readback_key = 'LEDGER_ENTRY_ID' THEN a.external_key = ANY (p_keys)
              ELSE ('TFAI-' || a.proposal_id || '-v' || a.version_no) = ANY (p_tokens) END
   ORDER BY a.attested_at, a.id LIMIT 1
$fn$;

-- one difference as the caller sees it (explanation: ATTESTATION, UNEXPECTED, or ACCEPTED once its exception is resolved)
CREATE FUNCTION public.tfai_ledger_difference_json(d public.tfai_ledger_difference) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_strip_nulls(jsonb_build_object(
    'difference_id', d.id, 'entry_key', d.entry_key, 'change', d.change, 'fields', d.fields,
    'accounts', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                   'account_code', a ->> 'account_code',
                   'old_net', public.tfai_minor_decimal((a ->> 'old_net_minor')::bigint, d.currency),
                   'new_net', public.tfai_minor_decimal((a ->> 'new_net_minor')::bigint, d.currency),
                   'change', public.tfai_minor_decimal((a ->> 'delta_minor')::bigint, d.currency)) ORDER BY ord), '[]')
                   FROM jsonb_array_elements(d.accounts) WITH ORDINALITY AS x(a, ord)),
    'amount', public.tfai_minor_decimal(d.amount_minor, d.currency), 'currency', d.currency,
    'old_rows', to_jsonb(d.old_rows), 'new_rows', to_jsonb(d.new_rows),
    'explanation', CASE WHEN d.basis = 'ATTESTATION' THEN 'ATTESTATION'
                        WHEN e.status = 'RESOLVED' THEN 'ACCEPTED' ELSE 'UNEXPECTED' END,
    'attestation_id', d.attestation_id, 'exception_id', d.exception_id,
    'accepted_reason', CASE WHEN e.status = 'RESOLVED' THEN e.resolution_reason END))
    FROM (SELECT 1) one LEFT JOIN public.tfai_exception e ON e.id = d.exception_id
$fn$;

-- a comparison as the caller sees it, with both snapshots' as-of and age
CREATE FUNCTION public.tfai_ledger_compare_json(c public.tfai_ledger_compare, p_outcome text) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH d AS (SELECT public.tfai_ledger_difference_json(x) AS j, x.seq FROM public.tfai_ledger_difference x
              WHERE x.company_id = c.company_id AND x.compare_id = c.id)
  SELECT jsonb_build_object(
    'compare_id', c.id, 'outcome', p_outcome, 'ledger_identity', c.ledger_identity,
    'old_snapshot', (SELECT jsonb_build_object('snapshot_id', s.id, 'as_of', s.as_of,
                                               'age_days', (public.tfai_today() - (s.as_of AT TIME ZONE 'UTC')::date))
                       FROM public.tfai_ledger_snapshot s WHERE s.company_id = c.company_id AND s.id = c.old_snapshot_id),
    'new_snapshot', (SELECT jsonb_build_object('snapshot_id', s.id, 'as_of', s.as_of,
                                               'age_days', (public.tfai_today() - (s.as_of AT TIME ZONE 'UTC')::date))
                       FROM public.tfai_ledger_snapshot s WHERE s.company_id = c.company_id AND s.id = c.new_snapshot_id),
    'coverage', c.coverage,  -- R1B-REV-007
    'counts', (SELECT jsonb_build_object(
                 'excluded', c.excluded_count, 'added', c.added_count, 'removed', c.removed_count, 'changed', c.changed_count,
                 'unchanged', c.unchanged_count,
                 'attested', count(*) FILTER (WHERE d.j ->> 'explanation' = 'ATTESTATION'),
                 'unexpected', count(*) FILTER (WHERE d.j ->> 'explanation' = 'UNEXPECTED'),
                 'accepted', count(*) FILTER (WHERE d.j ->> 'explanation' = 'ACCEPTED')) FROM d),
    'differences', (SELECT coalesce(jsonb_agg(d.j ORDER BY d.seq), '[]') FROM d),
    'compared_at', c.compared_at)
$fn$;

-- ledger_compare: the differences between two journal exports of one ledger (LED-005)
CREATE FUNCTION public.tfai_ledger_compare_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  sn public.tfai_ledger_snapshot;
  so public.tfai_ledger_snapshot;
  c public.tfai_ledger_compare;
  x record;
  v_cid uuid := gen_random_uuid();
  v_id uuid;
  v_seq integer := 0;
  v_fields jsonb;
  v_accts jsonb;
  v_amount bigint;
  v_att uuid;
  v_exc uuid;
  v_n jsonb;
  v_from date;  -- R1B-REV-007: the common coverage
  v_to date;
  v_cov jsonb;
  v_excl text[] := '{}';
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF NOT p ? 'new_snapshot_id' THEN
    PERFORM public.tfai_refuse('E-INPUT-MISSING', jsonb_build_object('field', 'new_snapshot_id'));
  END IF;
  SELECT * INTO sn FROM public.tfai_ledger_snapshot
   WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'new_snapshot_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF p ? 'old_snapshot_id' AND p -> 'old_snapshot_id' <> 'null'::jsonb THEN
    SELECT * INTO so FROM public.tfai_ledger_snapshot
     WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'old_snapshot_id');
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  ELSE  -- the snapshot of the same ledger imported just before the newer one
    SELECT * INTO so FROM public.tfai_ledger_snapshot s
     WHERE s.company_id = p_company AND s.ledger_identity = sn.ledger_identity AND s.form = 'JOURNAL_LINES'
       AND s.id <> sn.id AND (s.as_of, s.imported_at) <= (sn.as_of, sn.imported_at)
     ORDER BY s.as_of DESC, s.imported_at DESC, s.id DESC LIMIT 1;
    IF NOT FOUND THEN
      PERFORM public.tfai_refuse('E-INPUT-MISSING', jsonb_build_object('field', 'old_snapshot_id',
                                                                         'rule', 'NO_EARLIER_SNAPSHOT'));
    END IF;
  END IF;
  IF so.id = sn.id THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'old_snapshot_id', 'rule', 'SAME_SNAPSHOT'));
  END IF;
  IF sn.form <> 'JOURNAL_LINES' OR so.form <> 'JOURNAL_LINES' THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object(
      'field', CASE WHEN sn.form <> 'JOURNAL_LINES' THEN 'new_snapshot_id' ELSE 'old_snapshot_id' END,
      'rule', 'JOURNAL_LINES'));
  END IF;
  IF so.ledger_identity <> sn.ledger_identity OR so.entry_identity IS DISTINCT FROM sn.entry_identity THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'old_snapshot_id', 'rule', 'SAME_LEDGER'));
  END IF;
  IF so.as_of > sn.as_of THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'old_snapshot_id', 'rule', 'OLDER_SNAPSHOT'));
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_ledger_row r WHERE r.company_id = p_company AND r.snapshot_id IN (so.id, sn.id)
                AND CASE WHEN sn.entry_identity = 'GROUP_COLUMN' THEN r.entry_group_key IS NULL
                         ELSE r.external_key IS NULL END) THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'new_snapshot_id', 'rule', 'ENTRY_IDENTITY'));
  END IF;
  -- R1B-REV-007: the common coverage of both exports; an entry outside it in one export only is not observed by the other
  v_from := greatest(so.period_start, sn.period_start);
  v_to := least(so.period_end, sn.period_end);
  IF v_from > v_to THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'old_snapshot_id', 'rule', 'NO_COMMON_COVERAGE'));
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai_ledger_compare:' || p_company, 0));
  SELECT * INTO c FROM public.tfai_ledger_compare
   WHERE company_id = p_company AND old_snapshot_id = so.id AND new_snapshot_id = sn.id;
  IF FOUND THEN RETURN public.tfai_ledger_compare_json(c, 'UNCHANGED'); END IF;

  SELECT jsonb_build_object(
           'ADDED', count(*) FILTER (WHERE q.change = 'ADDED'), 'REMOVED', count(*) FILTER (WHERE q.change = 'REMOVED'),
           'CHANGED', count(*) FILTER (WHERE q.change = 'CHANGED'),
           'UNCHANGED', count(*) FILTER (WHERE q.change = 'UNCHANGED'),
           'EXCLUDED', count(*) FILTER (WHERE q.change = 'EXCLUDED')),
         coalesce(array_agg(q.k ORDER BY q.k) FILTER (WHERE q.change = 'EXCLUDED'), '{}')
    INTO v_n, v_excl
    FROM (SELECT coalesce(o.entry_key, n.entry_key) AS k,
                 public.tfai_ledger_entry_change(o.entry_key, n.entry_key, o.sha256, n.sha256,
                                                 coalesce(o.dates, n.dates), v_from, v_to) AS change
            FROM public.tfai_ledger_entries(so.id) o
            FULL JOIN public.tfai_ledger_entries(sn.id) n ON n.entry_key = o.entry_key) q;
  v_cov := jsonb_build_object(
    'from', v_from, 'to', v_to,
    'equal', so.period_start = sn.period_start AND so.period_end = sn.period_end,
    'old', jsonb_build_object('from', so.period_start, 'to', so.period_end, 'basis', so.coverage_basis),
    'new', jsonb_build_object('from', sn.period_start, 'to', sn.period_end, 'basis', sn.coverage_basis),
    'old_only', public.tfai_date_ranges_outside(so.period_start, so.period_end, v_from, v_to),
    'new_only', public.tfai_date_ranges_outside(sn.period_start, sn.period_end, v_from, v_to),
    'excluded_entries', to_jsonb(v_excl[1:200]));
  INSERT INTO public.tfai_ledger_compare (company_id, id, ledger_identity, old_snapshot_id, new_snapshot_id,
                                          added_count, removed_count, changed_count, unchanged_count, excluded_count,
                                          coverage, compared_by_id, compared_at)
  VALUES (p_company, v_cid, sn.ledger_identity, so.id, sn.id, (v_n ->> 'ADDED')::integer, (v_n ->> 'REMOVED')::integer,
          (v_n ->> 'CHANGED')::integer, (v_n ->> 'UNCHANGED')::integer, (v_n ->> 'EXCLUDED')::integer, v_cov, p_user,
          public.tfai_clock())
  RETURNING * INTO c;
  FOR x IN
    SELECT coalesce(o.entry_key, n.entry_key) AS k,
           public.tfai_ledger_entry_change(o.entry_key, n.entry_key, o.sha256, n.sha256, coalesce(o.dates, n.dates),
                                           v_from, v_to) AS change,
           o.sha256 AS o_sha, n.sha256 AS n_sha, o.row_nos AS o_rows, n.row_nos AS n_rows,
           coalesce(n.currency, o.currency) AS currency, coalesce(n.debit_minor, o.debit_minor) AS debit_minor,
           coalesce(o.nets, '{}') AS o_nets, coalesce(n.nets, '{}') AS n_nets,
           o.line_count AS o_lines, n.line_count AS n_lines, o.dates AS o_dates, n.dates AS n_dates,
           o.accounts AS o_accts, n.accounts AS n_accts, o.amounts AS o_amts, n.amounts AS n_amts,
           o.currencies AS o_cur, n.currencies AS n_cur, o.memos AS o_memos, n.memos AS n_memos,
           n.tokens, n.external_keys
      FROM public.tfai_ledger_entries(so.id) o FULL JOIN public.tfai_ledger_entries(sn.id) n ON n.entry_key = o.entry_key
     ORDER BY 1
  LOOP
    CONTINUE WHEN x.change IN ('UNCHANGED', 'EXCLUDED');  -- R1B-REV-007: an excluded entry is not a difference
    v_seq := v_seq + 1;
    v_id := gen_random_uuid();
    v_fields := '[]';
    IF x.change = 'CHANGED' THEN
      SELECT coalesce(jsonb_agg(f ORDER BY o), '[]') INTO v_fields FROM (VALUES
        (1, 'lines', x.o_lines <> x.n_lines),
        (2, 'entry_date', x.o_dates <> x.n_dates), (3, 'account_code', x.o_accts <> x.n_accts),
        (4, 'amount', x.o_amts <> x.n_amts), (5, 'currency', x.o_cur <> x.n_cur),
        (6, 'memo', x.o_memos <> x.n_memos)) AS t(o, f, differs) WHERE differs;
    END IF;
    -- the accounts whose net amount moved (by the account rule), with the amount moved
    SELECT coalesce(jsonb_agg(jsonb_build_object(
             'account_code', coalesce(x.n_nets -> a ->> 'shown', x.o_nets -> a ->> 'shown'),
             'old_net_minor', coalesce((x.o_nets -> a ->> 'net')::bigint, 0),
             'new_net_minor', coalesce((x.n_nets -> a ->> 'net')::bigint, 0),
             'delta_minor', coalesce((x.n_nets -> a ->> 'net')::bigint, 0) - coalesce((x.o_nets -> a ->> 'net')::bigint, 0))
             ORDER BY a), '[]'),
           coalesce(sum(greatest(coalesce((x.n_nets -> a ->> 'net')::bigint, 0)
                                 - coalesce((x.o_nets -> a ->> 'net')::bigint, 0), 0)), 0)
      INTO v_accts, v_amount
      FROM (SELECT jsonb_object_keys(x.o_nets) UNION SELECT jsonb_object_keys(x.n_nets)) AS k(a)
     WHERE coalesce((x.n_nets -> a ->> 'net')::bigint, 0) <> coalesce((x.o_nets -> a ->> 'net')::bigint, 0)
        OR x.change <> 'CHANGED';
    IF v_accts = '[]'::jsonb THEN  -- no net amount moved (a date, memo or line split): the entry's accounts, unchanged
      SELECT coalesce(jsonb_agg(jsonb_build_object('account_code', x.n_nets -> a ->> 'shown',
                                                   'old_net_minor', (x.o_nets -> a ->> 'net')::bigint,
                                                   'new_net_minor', (x.n_nets -> a ->> 'net')::bigint,
                                                   'delta_minor', 0) ORDER BY a), '[]')
        INTO v_accts FROM jsonb_object_keys(x.n_nets) a;
    END IF;
    IF x.change = 'REMOVED' THEN v_amount := x.debit_minor;
    ELSIF v_amount = 0 THEN v_amount := x.debit_minor;  -- a change that moved no net amount: the entry's size
    END IF;
    v_att := NULL;
    v_exc := NULL;
    IF x.change = 'ADDED' THEN
      v_att := public.tfai_ledger_entry_attestation(p_company, sn.id, x.tokens, x.external_keys);
    END IF;
    IF v_att IS NULL THEN
      -- the same change seen in an earlier comparison of this ledger keeps its exception (no duplicate)
      SELECT d.exception_id INTO v_exc FROM public.tfai_ledger_difference d
        JOIN public.tfai_ledger_compare pc ON pc.company_id = d.company_id AND pc.id = d.compare_id
       WHERE d.company_id = p_company AND pc.ledger_identity = sn.ledger_identity AND d.entry_key = x.k
         AND d.change = x.change AND d.basis = 'UNEXPECTED'
         AND d.old_sha256 IS NOT DISTINCT FROM x.o_sha AND d.new_sha256 IS NOT DISTINCT FROM x.n_sha
       ORDER BY pc.compared_at, d.seq LIMIT 1;
      IF v_exc IS NULL THEN
        v_exc := public.tfai_recon_raise(p_company, 'UNEXPECTED_LEDGER_CHANGE', 'MEDIUM', 'LEDGER_DIFFERENCE', v_id,
                   jsonb_build_object('ledger_compare_id', v_cid, 'old_snapshot_id', so.id, 'snapshot_id', sn.id,
                                      'entry_key', x.k, 'change', x.change, 'fields', v_fields,
                                      'accounts', (SELECT coalesce(jsonb_agg(a ->> 'account_code'), '[]')
                                                     FROM jsonb_array_elements(v_accts) a),
                                      'amount_minor', v_amount, 'currency', x.currency));
      END IF;
    END IF;
    INSERT INTO public.tfai_ledger_difference (company_id, id, compare_id, seq, entry_key, change, fields, old_sha256,
                                               new_sha256, old_rows, new_rows, accounts, amount_minor, currency, basis,
                                               attestation_id, exception_id)
    VALUES (p_company, v_id, v_cid, v_seq, x.k, x.change, v_fields, x.o_sha, x.n_sha, coalesce(x.o_rows, '{}'),
            coalesce(x.n_rows, '{}'), v_accts, v_amount, x.currency,
            CASE WHEN v_att IS NOT NULL THEN 'ATTESTATION' ELSE 'UNEXPECTED' END, v_att, v_exc);
  END LOOP;
  PERFORM public.tfai_audit(p_company, p_user, 'LEDGER_COMPARED', 'ledger_compare:' || v_cid,
                            jsonb_build_object('old_snapshot_id', so.id, 'new_snapshot_id', sn.id,
                                               'added', c.added_count, 'removed', c.removed_count,
                                               'changed', c.changed_count, 'excluded', c.excluded_count,
                                               'coverage_from', v_from, 'coverage_to', v_to));
  RETURN public.tfai_ledger_compare_json(c, 'CREATED');
END
$fn$;

CREATE FUNCTION public.tfai_tool_ledger_compare(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_ledger_compare_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_ledger_entries(uuid), public.tfai_ledger_entry_attestation(uuid, uuid, text[], text[]),
  public.tfai_ledger_entry_change(text, text, text, text, jsonb, date, date),
  public.tfai_date_ranges_outside(date, date, date, date),
  public.tfai_ledger_difference_json(public.tfai_ledger_difference),
  public.tfai_ledger_compare_json(public.tfai_ledger_compare, text), public.tfai_ledger_compare_do(uuid, bigint, jsonb),
  public.tfai_tool_ledger_compare(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_ledger_compare_do(uuid, bigint, jsonb), public.tfai_tool_ledger_compare(jsonb)
  TO tfai_app;
GRANT EXECUTE ON FUNCTION public.tfai_reference_guard() TO tfai_migrator;  -- for the CREATE TRIGGER below only
RESET ROLE;

DO $do$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_ledger_compare', 'tfai_ledger_difference'] LOOP
    EXECUTE format('CREATE TRIGGER %I BEFORE UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.tfai_reference_guard()',
                   t || '_guard', t);
    EXECUTE format('CREATE TRIGGER %I BEFORE DELETE ON public.%I FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) '
                   'EXECUTE FUNCTION public.tfai_reference_guard()', t || '_no_delete', t);
  END LOOP;
END
$do$;

SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_reference_guard() FROM tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- ---------------------------------------------------------------------------- 3. tool catalogue
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('ledger_compare', 'tfai_tool_ledger_compare', 'DENY_LEDGER_COMPARE', NULL, NULL, false,
   'IMPORT_SOURCES', false, false, '{old_snapshot_id,new_snapshot_id}',
   'Compare two journal exports of the designated ledger (old_snapshot_id defaults to the snapshot imported just '
   || 'before new_snapshot_id) on their common coverage (the overlap of their periods; entries one export does not '
   || 'cover are EXCLUDED, not removed or added): the entries added, removed and changed by entry identity, with the '
   || 'fields and the '
   || 'accounts and amount each change moved. An added entry carrying a posting attestation is explained; any other '
   || 'difference is UNEXPECTED_LEDGER_CHANGE (exception, MEDIUM), which the user accepts with exception_resolve and '
   || 'a reason. Asking again returns the same comparison; nothing in either snapshot is changed.');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 30;
UPDATE public.tfai_instance SET schema_head = 30;

DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
