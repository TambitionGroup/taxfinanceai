-- WP-05 increment C, K3: the reconciliation run (FSD 1.0 Part B FU-17, Annex B §20; BNK-006, BNK-008, BNK-009;
-- decision TFAI-DEC-R1B-001).
--
--   inputs                   one bank or card account and one month: the account's statement lines posted in the
--                            month (not marked duplicate; of two statements with the same period only the one imported
--                            last, the other being STATEMENT_CHANGED), and the rows of the account's ledger account
--                            code (reconciliation rules) in the newest JOURNAL_LINES snapshot of the current ledger
--                            designation that covers the month (WP-05 plan point 2). Signed amounts: a statement line
--                            is + when it increases the account; a ledger row is debit − credit for a bank account and
--                            credit − debit for a card. A ledger row is known across snapshots by its fingerprint
--                            (date, account code, amounts, currency, memo, keys, invoice number, occurrence)
--   passes                   1 Exact: same amount, dates within 3 days, one to one. 2 Reference: same amount and a
--                            reference (invoice, cheque, TFAI token) in both. 3 One-to-many: one line and several rows
--                            (or the reverse) that share a reference or one ledger entry, dates within 3 days, sums
--                            equal. 4 Transfers and card settlements: a line paired or classed as a transfer or card
--                            settlement, or with an opposite line of the same amount in another account of the company
--                            within 5 days, against a row of the same amount within 5 days (such lines skip passes 1
--                            and 2). 5 Tolerance: a difference not above the currency's tolerance (default 0) nor the
--                            materiality threshold, dates within 3 days; the difference is stored with a proposed
--                            reason class (BANK_FEE in the functional currency, FX_ROUNDING otherwise). Then
--                            MATCH_DIFFERENCE: a line and a row that share a reference with a larger difference
--                            (plan point 3: the difference stays unexplained); TIMING_DIFFERENCE: a row of the month
--                            whose line is in the next 45 days, or a line whose row is dated in the next 45 days;
--                            BANK_ONLY and LEDGER_ONLY for the rest (rows dated in the month only)
--   one match per row        a row or line is in one item of a run (unique member index), and a row confirmed in the
--                            current run of another account or month is not offered again (BNK-008)
--   decisions                append-only (tfai_recon_decision), through match_resolve: CONFIRM a proposed match (passes
--                            1, 2 and 4 also in a batch; 3, 5 and manual items one by one), REJECT a match with a
--                            reason (the pair is never proposed again), DISPOSITION an open unmatched item with a
--                            reason (BNK-009: an item leaves the list only by a match or a recorded disposition)
--   reruns                   same inputs: the current run is returned unchanged; changed inputs (statement, class,
--                            snapshot, rules, a rejection): a new run that keeps the confirmed and dispositioned items
--                            whose members are unchanged (BNK-009)
--   tools                    reconciliation_run; match_resolve extended (item_id or items)
--
-- Executed by tfai_migrator; functions owned by tfai_svc. Nothing here deletes a row. Schema head 25.

-- ---------------------------------------------------------------------------- 1. tables
CREATE TABLE public.tfai_recon_run (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL UNIQUE,
  account_id uuid NOT NULL,
  month date NOT NULL CHECK (extract(day FROM month) = 1),
  run_no integer NOT NULL CHECK (run_no >= 1),
  snapshot_id uuid NOT NULL,
  ledger_account_code text NOT NULL CHECK (length(ledger_account_code) BETWEEN 1 AND 120),
  rules_version integer NOT NULL CHECK (rules_version >= 0),
  class_rules_version integer NOT NULL CHECK (class_rules_version >= 0),
  statement_ids uuid[] NOT NULL,
  statement_closing_minor bigint,
  ledger_balance_minor bigint,
  ledger_balance_state text NOT NULL CHECK (ledger_balance_state IN ('AVAILABLE', 'UNAVAILABLE')),
  rejected_pairs text[] NOT NULL,
  input jsonb NOT NULL,
  input_sha256 text NOT NULL CHECK (input_sha256 ~ '^[0-9a-f]{64}$'),
  created_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  created_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, id),
  UNIQUE (company_id, account_id, month, run_no),
  FOREIGN KEY (company_id, account_id) REFERENCES public.tfai_account (company_id, id),
  FOREIGN KEY (company_id, snapshot_id) REFERENCES public.tfai_ledger_snapshot (company_id, id)
);

CREATE TABLE public.tfai_recon_item (
  company_id uuid NOT NULL,
  id uuid NOT NULL UNIQUE,
  run_id uuid NOT NULL,
  item_no integer NOT NULL CHECK (item_no >= 1),
  class text NOT NULL CHECK (class IN ('MATCHED_EXACT', 'MATCHED_REFERENCE', 'MATCHED_SPLIT', 'MATCHED_TRANSFER',
                                       'MATCHED_TOLERANCE', 'MATCH_DIFFERENCE', 'TIMING_DIFFERENCE', 'BANK_ONLY',
                                       'LEDGER_ONLY')),
  pass integer CHECK (pass BETWEEN 1 AND 5),
  currency text NOT NULL REFERENCES public.tfai_currency (code),
  bank_minor bigint NOT NULL,
  ledger_minor bigint NOT NULL,
  ledger_in_minor bigint NOT NULL,      -- the ledger rows dated on or before the month end (in the ledger balance)
  difference_minor bigint NOT NULL,     -- bank − ledger
  reason_class text CHECK (reason_class IN ('BANK_FEE', 'FX_ROUNDING')),
  evidence jsonb NOT NULL CHECK (jsonb_typeof(evidence) = 'object'),
  carried_from uuid,
  material_sha256 text NOT NULL CHECK (material_sha256 ~ '^[0-9a-f]{64}$'),  -- R1B-REV-003: what a decision is bound to
  PRIMARY KEY (company_id, id),
  UNIQUE (company_id, run_id, item_no),
  FOREIGN KEY (company_id, run_id) REFERENCES public.tfai_recon_run (company_id, id),
  FOREIGN KEY (company_id, carried_from) REFERENCES public.tfai_recon_item (company_id, id),
  CHECK ((pass IS NOT NULL) = (class LIKE 'MATCHED\_%')),
  CHECK (difference_minor = bank_minor - ledger_minor),
  CHECK (class <> 'MATCHED_TOLERANCE' OR (difference_minor <> 0 AND reason_class IS NOT NULL)),
  CHECK (class NOT IN ('MATCHED_EXACT', 'MATCHED_REFERENCE', 'MATCHED_SPLIT', 'MATCHED_TRANSFER') OR difference_minor = 0)
);

CREATE TABLE public.tfai_recon_member (
  company_id uuid NOT NULL,
  run_id uuid NOT NULL,
  item_id uuid NOT NULL,
  side text NOT NULL CHECK (side IN ('BANK', 'LEDGER')),
  member_id uuid NOT NULL,              -- the statement line, or the ledger row of the run's snapshot
  fingerprint text,                     -- ledger rows: the fingerprint that carries the row across snapshots
  signed_minor bigint NOT NULL,
  on_date date NOT NULL,
  PRIMARY KEY (company_id, run_id, side, member_id),  -- BNK-008: one item per line and per row in a run
  FOREIGN KEY (company_id, item_id) REFERENCES public.tfai_recon_item (company_id, id),
  CHECK ((side = 'LEDGER') = (fingerprint IS NOT NULL))
);

CREATE TABLE public.tfai_recon_decision (
  company_id uuid NOT NULL,
  item_id uuid NOT NULL,
  decision_no integer NOT NULL CHECK (decision_no >= 1),
  decision text NOT NULL CHECK (decision IN ('CONFIRM', 'REJECT', 'DISPOSITION', 'PAIR')),
  reason text CHECK (length(btrim(reason)) BETWEEN 3 AND 400),
  reason_class text CHECK (reason_class IN ('BANK_FEE', 'FX_ROUNDING')),
  evidence text CHECK (length(btrim(evidence)) BETWEEN 1 AND 400),
  carried_from uuid,
  pair_group uuid,                      -- R1B-REV-004: the bank-only and ledger-only items the user paired together
  decided_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  decided_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, item_id, decision_no),
  FOREIGN KEY (company_id, item_id) REFERENCES public.tfai_recon_item (company_id, id),
  CHECK (decision = 'CONFIRM' OR reason IS NOT NULL),
  CHECK ((decision = 'PAIR') = (pair_group IS NOT NULL))
);

-- BNK-013: the user's record of a line's foreign-currency evidence, as new versions: the transaction currency and amount
-- of a functional-currency line (a card purchase in USD settled in CAD), or the functional-currency settlement of a
-- foreign-currency line (the bank's CAD line), each with a reason and the evidence it was read from
CREATE TABLE public.tfai_line_fx (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  line_id uuid NOT NULL,
  version_no integer NOT NULL CHECK (version_no >= 1),
  txn_currency text REFERENCES public.tfai_currency (code),
  txn_minor bigint CHECK (txn_minor > 0),
  functional_minor bigint CHECK (functional_minor > 0),
  reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 3 AND 400),
  evidence text NOT NULL CHECK (length(btrim(evidence)) BETWEEN 1 AND 400),
  set_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  set_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, line_id, version_no),
  FOREIGN KEY (company_id, line_id) REFERENCES public.tfai_txn_line (company_id, id),
  CHECK ((txn_currency IS NULL) = (txn_minor IS NULL)),
  CHECK ((txn_currency IS NULL) <> (functional_minor IS NULL))
);

INSERT INTO public.tfai_evidence_ref_key (key) VALUES ('rate'), ('rate_date'), ('rate_source');  -- FX_RATE_APPLIED

INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES ('tfai_line_fx', 'BUSINESS_HISTORY', NULL),
  ('tfai_recon_run', 'BUSINESS_HISTORY', NULL),
  ('tfai_recon_item', 'BUSINESS_HISTORY', NULL), ('tfai_recon_member', 'BUSINESS_HISTORY', NULL),
  ('tfai_recon_decision', 'BUSINESS_HISTORY', NULL);

DO $rls$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_line_fx', 'tfai_recon_run', 'tfai_recon_item', 'tfai_recon_member',
                           'tfai_recon_decision'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO tfai_svc USING (true) WITH CHECK (true)', t || '_svc_all', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
    EXECUTE format('GRANT SELECT, INSERT ON public.%I TO tfai_svc', t);
    EXECUTE format('GRANT DELETE ON public.%I TO tfai_bk_owner', t);  -- FU-33 (b) step 6: the Owner's reset only
  END LOOP;
END
$rls$;

-- ---------------------------------------------------------------------------- 2. functions
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- references in a description or memo: invoice-like numbers (INV-2001), cheque numbers (CHQ, CHEQUE, CHECK, CHK) and
-- TFAI tokens, upper case, one spelling per reference
CREATE FUNCTION public.tfai_recon_refs(p_text text) RETURNS text[]
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(array_agg(DISTINCT r ORDER BY r), '{}') FROM (
    SELECT CASE WHEN m[1] IN ('CHQ', 'CHEQUE', 'CHECK', 'CHK') THEN 'CHQ' ELSE m[1] END || '-' || m[2] AS r
      FROM regexp_matches(upper(coalesce(p_text, '')), '(?:^|[^A-Z0-9])([A-Z]{2,6})[ #-]{0,2}([0-9]{3,10})(?![0-9])', 'g') m
     WHERE m[1] NOT IN ('TFAI')
    UNION ALL
    SELECT upper(t) FROM unnest(public.tfai_memo_tokens(p_text)) t) q
$fn$;

-- the signed amount of a ledger row for an account kind (asset: debit − credit; liability: credit − debit)
CREATE FUNCTION public.tfai_recon_ledger_signed(p_kind text, p_debit bigint, p_credit bigint) RETURNS bigint
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN p_kind IN ('BANK', 'OTHER_ASSET') THEN coalesce(p_debit, 0) - coalesce(p_credit, 0)
              ELSE coalesce(p_credit, 0) - coalesce(p_debit, 0) END
$fn$;

-- the ledger rows of an account code in a snapshot, with signed amount, references and fingerprint
CREATE FUNCTION public.tfai_recon_rows(p_company uuid, p_snapshot uuid, p_code text, p_kind text)
RETURNS TABLE (id uuid, row_no integer, entry_date date, signed bigint, currency text, refs text[], grp text,
               fingerprint text, memo text)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT q.id, q.row_no, q.entry_date, q.signed, q.currency, q.refs, q.grp,
         q.base || ':' || row_number() OVER (PARTITION BY q.base ORDER BY q.row_no), q.memo
    FROM (SELECT r.id, r.row_no, r.entry_date, public.tfai_recon_ledger_signed(p_kind, r.debit_minor, r.credit_minor) signed,
                 r.currency, public.tfai_recon_refs(concat_ws(' ', r.memo, r.invoice_number, r.external_key)) refs,
                 r.entry_group_key grp, r.memo,
                 encode(sha256(convert_to(concat_ws('|', 'tfai-ledger-row-v1', r.entry_date, r.account_code,
                                                    r.debit_minor, r.credit_minor, r.currency, r.memo,
                                                    r.external_key, r.entry_group_key, r.invoice_number), 'UTF8')),
                        'hex') base
            FROM public.tfai_ledger_row r
           WHERE r.company_id = p_company AND r.snapshot_id = p_snapshot AND r.account_code = p_code) q
   WHERE q.signed <> 0
$fn$;

-- the statements of an account that a reconciliation reads: of two with the same period, the one imported last
CREATE FUNCTION public.tfai_recon_statements(p_company uuid, p_account uuid) RETURNS SETOF public.tfai_statement
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT s.* FROM public.tfai_statement s
   WHERE s.company_id = p_company AND s.account_id = p_account
     AND NOT EXISTS (SELECT 1 FROM public.tfai_statement n
                      WHERE n.company_id = s.company_id AND n.account_id = s.account_id
                        AND n.period_start = s.period_start AND n.period_end = s.period_end
                        AND (n.imported_at, n.id) > (s.imported_at, s.id))
$fn$;

-- the latest run of an account and month
CREATE FUNCTION public.tfai_recon_latest(p_company uuid, p_account uuid, p_month date) RETURNS public.tfai_recon_run
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT r FROM public.tfai_recon_run r WHERE r.company_id = p_company AND r.account_id = p_account AND r.month = p_month
   ORDER BY r.run_no DESC LIMIT 1
$fn$;

-- an item's state: matched items PROPOSED, CONFIRMED or REJECTED; the others OPEN, DISPOSITIONED or PAIRED (R1B-REV-004:
-- paired by the user with items of the other side)
CREATE FUNCTION public.tfai_recon_item_state(p_company uuid, p_item uuid, p_class text) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce((SELECT CASE d.decision WHEN 'CONFIRM' THEN 'CONFIRMED' WHEN 'REJECT' THEN 'REJECTED'
                                          WHEN 'PAIR' THEN 'PAIRED' ELSE 'DISPOSITIONED' END
                     FROM public.tfai_recon_decision d WHERE d.company_id = p_company AND d.item_id = p_item
                    ORDER BY d.decision_no DESC LIMIT 1),
                  CASE WHEN p_class LIKE 'MATCHED\_%' THEN 'PROPOSED' ELSE 'OPEN' END)
$fn$;

-- the ledger row fingerprints confirmed or paired in the latest run of every other account and month of the company
CREATE FUNCTION public.tfai_recon_taken(p_company uuid, p_account uuid, p_month date) RETURNS text[]
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(array_agg(DISTINCT m.fingerprint), '{}')
    FROM public.tfai_recon_run r
    JOIN public.tfai_recon_item i ON i.company_id = r.company_id AND i.run_id = r.id
    JOIN public.tfai_recon_member m ON m.company_id = i.company_id AND m.item_id = i.id AND m.side = 'LEDGER'
   WHERE r.company_id = p_company AND (r.account_id, r.month) <> (p_account, p_month)
     AND r.run_no = (SELECT max(x.run_no) FROM public.tfai_recon_run x
                      WHERE x.company_id = r.company_id AND x.account_id = r.account_id AND x.month = r.month)
     AND public.tfai_recon_item_state(i.company_id, i.id, i.class) IN ('CONFIRMED', 'PAIRED')
$fn$;

CREATE FUNCTION public.tfai_recon_item_json(p_company uuid, p_item uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object(
    'item_id', i.id, 'item_no', i.item_no, 'class', i.class, 'pass', i.pass,
    'state', public.tfai_recon_item_state(i.company_id, i.id, i.class), 'currency', i.currency,
    'bank', public.tfai_minor_decimal(i.bank_minor, i.currency),
    'ledger', public.tfai_minor_decimal(i.ledger_minor, i.currency),
    'difference', public.tfai_minor_decimal(i.difference_minor, i.currency), 'difference_minor', i.difference_minor,
    'reason_class', coalesce((SELECT d.reason_class FROM public.tfai_recon_decision d
                               WHERE d.company_id = i.company_id AND d.item_id = i.id AND d.reason_class IS NOT NULL
                               ORDER BY d.decision_no DESC LIMIT 1), i.reason_class),
    'lines', (SELECT coalesce(jsonb_agg(jsonb_build_object('line_id', m.member_id, 'posted_on', m.on_date,
                                                           'amount', public.tfai_minor_decimal(m.signed_minor, i.currency))
                                        ORDER BY m.on_date, m.member_id), '[]')
                FROM public.tfai_recon_member m WHERE m.company_id = i.company_id AND m.item_id = i.id AND m.side = 'BANK'),
    'ledger_rows', (SELECT coalesce(jsonb_agg(jsonb_build_object('row_id', m.member_id, 'entry_date', m.on_date,
                                                                 'amount', public.tfai_minor_decimal(m.signed_minor, i.currency))
                                              ORDER BY m.on_date, m.member_id), '[]')
                      FROM public.tfai_recon_member m WHERE m.company_id = i.company_id AND m.item_id = i.id
                       AND m.side = 'LEDGER'),
    'evidence', i.evidence, 'carried_from', i.carried_from, 'material_sha256', i.material_sha256,
    'decisions', (SELECT coalesce(jsonb_agg(jsonb_build_object('decision', d.decision, 'reason', d.reason,
                                                               'reason_class', d.reason_class, 'evidence', d.evidence,
                                                               'carried', d.carried_from IS NOT NULL,
                                                               'pair_group', d.pair_group,
                                                               'decided_by_id', d.decided_by_id, 'decided_at', d.decided_at)
                                            ORDER BY d.decision_no), '[]')
                    FROM public.tfai_recon_decision d WHERE d.company_id = i.company_id AND d.item_id = i.id))
    FROM public.tfai_recon_item i WHERE i.company_id = p_company AND i.id = p_item
$fn$;

CREATE FUNCTION public.tfai_recon_run_json(p_company uuid, p_run uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object(
    'run_id', r.id, 'account_id', r.account_id, 'month', to_char(r.month, 'YYYY-MM'), 'run_no', r.run_no,
    'snapshot_id', r.snapshot_id,
    'snapshot_as_of', (SELECT s.as_of FROM public.tfai_ledger_snapshot s WHERE s.company_id = r.company_id
                        AND s.id = r.snapshot_id),
    'ledger_account_code', r.ledger_account_code, 'rules_version', r.rules_version,
    'class_rules_version', r.class_rules_version, 'statement_ids', to_jsonb(r.statement_ids),
    'input_sha256', r.input_sha256, 'created_at', r.created_at,
    'classes', (SELECT coalesce(jsonb_object_agg(c, n), '{}') FROM (
                  SELECT i.class c, count(*) n FROM public.tfai_recon_item i
                   WHERE i.company_id = r.company_id AND i.run_id = r.id GROUP BY 1) q),
    'items', (SELECT coalesce(jsonb_agg(public.tfai_recon_item_json(i.company_id, i.id) ORDER BY i.item_no), '[]')
                FROM public.tfai_recon_item i WHERE i.company_id = r.company_id AND i.run_id = r.id))
    FROM public.tfai_recon_run r WHERE r.company_id = p_company AND r.id = p_run
$fn$;

-- BNK-013: a line's value in the functional currency and its foreign-currency evidence, or NULL for a
-- functional-currency line with no foreign amount. A functional-currency line keeps its amount; its transaction
-- currency and amount come from the user's record, else from the statement text ("USD 100.00": a currency code of the
-- catalogue, other than the line's, and an amount with that currency's decimals) - basis STATEMENT_SETTLEMENT. A
-- foreign-currency line is valued from settlement evidence (the user's record, else the functional-currency line of
-- the same R0 transfer event) - basis SETTLEMENT_EVIDENCE; else by the confirmed rate rule of its currency with the
-- latest rate date on or before the line's date - basis RATE_RULE (FX_RATE_APPLIED); else it has no value - basis NONE
-- (FX_UNSUPPORTED, the reconciliation is never complete).
CREATE FUNCTION public.tfai_recon_fx(p_company uuid, p_line uuid, p_func text, p_rates jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  l public.tfai_txn_line;
  x public.tfai_line_fx;
  m text[];
  v_exp int;
  v_fexp int;
  v_rule jsonb;
  v_other bigint;
BEGIN
  SELECT * INTO l FROM public.tfai_txn_line WHERE company_id = p_company AND id = p_line;
  SELECT * INTO x FROM public.tfai_line_fx WHERE company_id = p_company AND line_id = p_line
   ORDER BY version_no DESC LIMIT 1;
  IF l.currency = p_func THEN
    IF x.txn_currency IS NOT NULL THEN
      RETURN jsonb_build_object('basis', 'STATEMENT_SETTLEMENT', 'value_minor', l.amount_minor, 'txn_currency',
                                x.txn_currency, 'txn_minor', x.txn_minor, 'source', 'RECORDED', 'version_no', x.version_no);
    END IF;
    m := regexp_match(l.description, '(?:^|[^A-Z])([A-Z]{3}) ?([0-9]{1,9})(?:\.([0-9]{1,4}))?(?![0-9.])');
    IF m IS NOT NULL AND m[1] <> l.currency THEN
      SELECT exponent INTO v_exp FROM public.tfai_currency WHERE code = m[1];
      IF v_exp IS NOT NULL AND coalesce(length(m[3]), 0) = v_exp AND (m[2] || coalesce(m[3], ''))::bigint > 0 THEN
        RETURN jsonb_build_object('basis', 'STATEMENT_SETTLEMENT', 'value_minor', l.amount_minor, 'txn_currency', m[1],
                                  'txn_minor', (m[2] || coalesce(m[3], ''))::bigint, 'source', 'STATEMENT_TEXT');
      END IF;
    END IF;
    RETURN NULL;
  END IF;
  IF x.functional_minor IS NOT NULL THEN
    RETURN jsonb_build_object('basis', 'SETTLEMENT_EVIDENCE', 'value_minor', x.functional_minor, 'txn_currency', l.currency,
                              'txn_minor', l.amount_minor, 'source', 'RECORDED', 'version_no', x.version_no);
  END IF;
  SELECT o.amount_minor INTO v_other
    FROM public.tfai_event_member a
    JOIN public.tfai_economic_event ev ON ev.company_id = a.company_id AND ev.id = a.event_id
    JOIN public.tfai_event_member b ON b.company_id = a.company_id AND b.event_id = a.event_id
                                   AND b.member_type = 'TXN_LINE' AND b.member_id <> a.member_id
    JOIN public.tfai_txn_line o ON o.company_id = b.company_id AND o.id = b.member_id
   WHERE a.company_id = p_company AND a.member_type = 'TXN_LINE' AND a.member_id = p_line
     AND ev.kind IN ('TRANSFER', 'CARD_SETTLEMENT') AND o.currency = p_func
   ORDER BY o.posted_on, o.id LIMIT 1;
  IF v_other IS NOT NULL THEN
    RETURN jsonb_build_object('basis', 'SETTLEMENT_EVIDENCE', 'value_minor', v_other, 'txn_currency', l.currency,
                              'txn_minor', l.amount_minor, 'source', 'TRANSFER_LINE');
  END IF;
  SELECT r INTO v_rule FROM jsonb_array_elements(coalesce(p_rates, '[]')) r
   WHERE r ->> 'currency' = l.currency AND (r ->> 'rate_date')::date <= l.posted_on
   ORDER BY (r ->> 'rate_date')::date DESC LIMIT 1;
  IF v_rule IS NOT NULL THEN
    SELECT exponent INTO v_exp FROM public.tfai_currency WHERE code = l.currency;
    SELECT exponent INTO v_fexp FROM public.tfai_currency WHERE code = p_func;
    RETURN jsonb_build_object('basis', 'RATE_RULE',
      'value_minor', round(l.amount_minor * (v_rule ->> 'rate')::numeric * power(10::numeric, v_fexp - v_exp))::bigint,
      'txn_currency', l.currency, 'txn_minor', l.amount_minor, 'rate', v_rule ->> 'rate',
      'rate_date', v_rule ->> 'rate_date', 'source', v_rule ->> 'source');
  END IF;
  RETURN jsonb_build_object('basis', 'NONE', 'value_minor', NULL, 'txn_currency', l.currency, 'txn_minor', l.amount_minor);
END
$fn$;

-- the inputs of a reconciliation as they are now (also used by the report to tell STALE)
--   comparison currency   (R1B-REV-002) the currency of the account's ledger rows: the functional currency when rows
--                         are in it, else the account's own currency when rows are in that; amounts are compared only
--                         in it. A line in it keeps its amount; a line in another currency is compared at its
--                         functional-currency value (settlement evidence or a confirmed rate rule, BNK-013) only when
--                         the comparison currency is the functional currency; otherwise it has no comparable value.
--                         Rows in another currency are never matched (LEDGER_CURRENCY_MIXED, or LEDGER_CURRENCY_
--                         UNSUPPORTED when no row is in a usable currency); tolerance in the comparison currency;
--                         materiality (functional currency) only when that is the comparison currency
--   outstanding items     (R1B-REV-004) the open bank-only, timing and match-difference lines and the open ledger-only,
--                         timing and match-difference rows of the latest run of the latest earlier month are carried
--                         with their origin month until matched, paired or dispositioned
--   resolved later        (R1B-REV-004) a line or row of this month that a later month's current run confirmed or
--                         paired is shown as resolved later, with that month, and is never matched again here
--   The inputs name lines, rows and months, never run or item ids, so running another month again does not make this
--   month's run stale unless what it reads changed.
CREATE FUNCTION public.tfai_recon_inputs(p_company uuid, p_account uuid, p_month date) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  acct public.tfai_account;
  ru public.tfai_recon_rules;
  v_code text;
  v_me date := (p_month + interval '1 month')::date - 1;
  snap public.tfai_ledger_snapshot;
  prev public.tfai_recon_run;
  earlier public.tfai_recon_run;
  v_stids uuid[];
  st public.tfai_statement;
  v_s bigint;
  v_l bigint;
  v_first date;
  v_rej text[] := '{}';
  v_lines jsonb;
  v_rows jsonb;
  v_carry_rows jsonb := '[]'::jsonb;
  v_carry_lines jsonb := '[]'::jsonb;
  v_crow text[] := '{}';
  v_cline uuid[] := '{}';
  v_taken text[];
  v_later_rows jsonb;
  v_later_lines jsonb;
  v_rcur text[];
  v_cmp text;
  v_cstate text;
  v_func text := coalesce((public.tfai_profile_current(p_company)).fields ->> 'functional_currency', 'CAD');
BEGIN
  SELECT * INTO acct FROM public.tfai_account WHERE company_id = p_company AND id = p_account;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF acct.kind NOT IN ('BANK', 'CARD') THEN
    PERFORM public.tfai_refuse('E-INPUT-KIND', jsonb_build_object('field', 'account_id'));
  END IF;
  ru := public.tfai_recon_rules_current(p_company);
  v_code := ru.ledger_accounts ->> p_account::text;
  IF v_code IS NULL THEN  -- the account has no ledger account code in the reconciliation rules
    PERFORM public.tfai_refuse('E-ACCOUNT-UNMAPPED', jsonb_build_object('field', 'ledger_accounts'));
  END IF;
  SELECT s.* INTO snap FROM public.tfai_ledger_snapshot s JOIN public.tfai_ledger_designation d
      ON d.company_id = s.company_id AND d.id = s.designation_id AND d.superseded_at IS NULL
   WHERE s.company_id = p_company AND s.form = 'JOURNAL_LINES' AND s.period_start <= p_month AND s.period_end >= v_me
   ORDER BY s.as_of DESC, s.imported_at DESC, s.id DESC LIMIT 1;
  IF NOT FOUND THEN
    PERFORM public.tfai_refuse('E-SNAPSHOT-NONE', jsonb_build_object('field', 'month', 'reason', 'NO_COVERING_SNAPSHOT'));
  END IF;
  -- R1B-REV-002: the comparison currency
  SELECT coalesce(array_agg(DISTINCT r.currency ORDER BY r.currency), '{}') INTO v_rcur
    FROM public.tfai_recon_rows(p_company, snap.id, v_code, acct.kind) r;
  v_cmp := CASE WHEN cardinality(v_rcur) = 0 OR v_func = ANY (v_rcur) THEN v_func
                WHEN acct.currency = ANY (v_rcur) THEN acct.currency END;
  v_cstate := CASE WHEN v_cmp IS NULL THEN 'UNSUPPORTED' WHEN cardinality(v_rcur) > 1 THEN 'MIXED' ELSE 'SINGLE' END;
  v_cmp := coalesce(v_cmp, v_func);
  prev := public.tfai_recon_latest(p_company, p_account, p_month);
  IF prev.id IS NOT NULL THEN  -- rejected pairs are never proposed again
    v_rej := prev.rejected_pairs || coalesce((
      SELECT array_agg(DISTINCT b.member_id::text || '|' || l.fingerprint)
        FROM public.tfai_recon_item i
        JOIN public.tfai_recon_member b ON b.company_id = i.company_id AND b.item_id = i.id AND b.side = 'BANK'
        JOIN public.tfai_recon_member l ON l.company_id = i.company_id AND l.item_id = i.id AND l.side = 'LEDGER'
       WHERE i.company_id = p_company AND i.run_id = prev.id
         AND public.tfai_recon_item_state(i.company_id, i.id, i.class) = 'REJECTED'), '{}');
    SELECT coalesce(array_agg(DISTINCT x ORDER BY x), '{}') INTO v_rej FROM unnest(v_rej) x;
  END IF;
  SELECT coalesce(array_agg(s.id ORDER BY s.period_start, s.imported_at, s.id), '{}'), min(s.period_start)
    INTO v_stids, v_first FROM public.tfai_recon_statements(p_company, p_account) s;
  -- the statement balance at the month end: the statement that covers it, its opening and its lines up to that day
  SELECT s.* INTO st FROM public.tfai_recon_statements(p_company, p_account) s
   WHERE s.period_start <= v_me AND s.period_end >= v_me ORDER BY s.imported_at DESC, s.id DESC LIMIT 1;
  IF FOUND THEN
    v_s := st.opening_minor + coalesce((SELECT sum(CASE l.effect WHEN 'INCREASE' THEN l.amount_minor ELSE -l.amount_minor END)
                                          FROM public.tfai_txn_line l WHERE l.company_id = p_company
                                           AND l.statement_id = st.id AND l.posted_on <= v_me), 0);
  END IF;
  -- the ledger balance at the month end, in the comparison currency: available only when the snapshot starts by the
  -- account's first statement
  IF v_first IS NOT NULL AND snap.period_start <= v_first THEN
    v_l := coalesce((SELECT sum(r.signed) FROM public.tfai_recon_rows(p_company, snap.id, v_code, acct.kind) r
                      WHERE r.entry_date <= v_me AND r.currency = v_cmp), 0);
  END IF;
  -- R1B-REV-004: the outstanding items of the latest run of the latest earlier month
  SELECT r.* INTO earlier FROM public.tfai_recon_run r
   WHERE r.company_id = p_company AND r.account_id = p_account AND r.month < p_month
   ORDER BY r.month DESC, r.run_no DESC LIMIT 1;
  IF earlier.id IS NOT NULL THEN
    SELECT coalesce(jsonb_agg(jsonb_build_object('id', m.member_id,
                                                 'origin_month', coalesce(i.evidence #>> '{outstanding,origin_month}',
                                                                          to_char(earlier.month, 'YYYY-MM')))
                              ORDER BY m.on_date, m.member_id), '[]'::jsonb)
      INTO v_carry_lines
      FROM public.tfai_recon_item i JOIN public.tfai_recon_member m
        ON m.company_id = i.company_id AND m.item_id = i.id AND m.side = 'BANK'
     WHERE i.company_id = p_company AND i.run_id = earlier.id
       AND i.class IN ('BANK_ONLY', 'TIMING_DIFFERENCE', 'MATCH_DIFFERENCE')
       AND public.tfai_recon_item_state(i.company_id, i.id, i.class) = 'OPEN';
    SELECT coalesce(jsonb_agg(jsonb_build_object('fp', m.fingerprint,
                                                 'origin_month', coalesce(i.evidence #>> '{outstanding,origin_month}',
                                                                          to_char(earlier.month, 'YYYY-MM')))
                              ORDER BY m.on_date, m.fingerprint), '[]'::jsonb)
      INTO v_carry_rows
      FROM public.tfai_recon_item i JOIN public.tfai_recon_member m
        ON m.company_id = i.company_id AND m.item_id = i.id AND m.side = 'LEDGER'
     WHERE i.company_id = p_company AND i.run_id = earlier.id
       AND i.class IN ('LEDGER_ONLY', 'TIMING_DIFFERENCE', 'MATCH_DIFFERENCE')
       AND public.tfai_recon_item_state(i.company_id, i.id, i.class) = 'OPEN';
    v_cline := ARRAY(SELECT (x ->> 'id')::uuid FROM jsonb_array_elements(v_carry_lines) x);
    v_crow := ARRAY(SELECT x ->> 'fp' FROM jsonb_array_elements(v_carry_rows) x);
  END IF;
  -- R1B-REV-004: lines and rows a later month's current run of the account confirmed or paired
  SELECT coalesce(jsonb_object_agg(m.member_id::text, jsonb_build_object('month', to_char(r.month, 'YYYY-MM'))), '{}')
    INTO v_later_lines
    FROM public.tfai_recon_run r
    JOIN public.tfai_recon_item i ON i.company_id = r.company_id AND i.run_id = r.id
    JOIN public.tfai_recon_member m ON m.company_id = i.company_id AND m.item_id = i.id AND m.side = 'BANK'
   WHERE r.company_id = p_company AND r.account_id = p_account AND r.month > p_month
     AND r.run_no = (SELECT max(x.run_no) FROM public.tfai_recon_run x
                      WHERE x.company_id = r.company_id AND x.account_id = r.account_id AND x.month = r.month)
     AND public.tfai_recon_item_state(i.company_id, i.id, i.class) IN ('CONFIRMED', 'PAIRED');
  SELECT coalesce(jsonb_object_agg(m.fingerprint, jsonb_build_object('month', to_char(r.month, 'YYYY-MM'))), '{}')
    INTO v_later_rows
    FROM public.tfai_recon_run r
    JOIN public.tfai_recon_item i ON i.company_id = r.company_id AND i.run_id = r.id
    JOIN public.tfai_recon_member m ON m.company_id = i.company_id AND m.item_id = i.id AND m.side = 'LEDGER'
   WHERE r.company_id = p_company AND r.account_id = p_account AND r.month > p_month
     AND r.run_no = (SELECT max(x.run_no) FROM public.tfai_recon_run x
                      WHERE x.company_id = r.company_id AND x.account_id = r.account_id AND x.month = r.month)
     AND public.tfai_recon_item_state(i.company_id, i.id, i.class) IN ('CONFIRMED', 'PAIRED');
  SELECT coalesce(jsonb_agg(jsonb_build_object(
           'id', l.id, 'date', l.posted_on,
           'signed', CASE l.effect WHEN 'INCREASE' THEN 1 ELSE -1 END
                     * CASE WHEN l.currency = v_cmp THEN l.amount_minor
                            WHEN v_cmp = v_func THEN (f.fx ->> 'value_minor')::bigint END,
           'own', CASE l.effect WHEN 'INCREASE' THEN l.amount_minor ELSE -l.amount_minor END,
           'fx', CASE WHEN l.currency = v_cmp AND v_cmp <> v_func THEN NULL ELSE f.fx END,  -- keep a settlement trace
           'currency', l.currency, 'refs', to_jsonb(public.tfai_recon_refs(concat_ws(' ', l.description, l.external_ref))),
           'class', (SELECT c.class FROM public.tfai_line_class c WHERE c.company_id = l.company_id AND c.line_id = l.id
                      ORDER BY c.version_no DESC LIMIT 1),
           'event_id', l.economic_event_id,
           'outstanding', (SELECT x FROM jsonb_array_elements(v_carry_lines) x WHERE (x ->> 'id')::uuid = l.id LIMIT 1),
           'resolved_later', v_later_lines -> l.id::text,
           'counterpart', (SELECT o.id FROM public.tfai_txn_line o JOIN public.tfai_account oa
                               ON oa.company_id = o.company_id AND oa.id = o.account_id
                            WHERE o.company_id = l.company_id AND o.account_id <> l.account_id
                              AND o.duplicate_of_id IS NULL AND o.amount_minor = l.amount_minor
                              AND o.currency = l.currency AND abs(o.posted_on - l.posted_on) <= 5
                              AND public.tfai_line_out(oa.kind, o.effect) <> public.tfai_line_out(acct.kind, l.effect)
                            ORDER BY abs(o.posted_on - l.posted_on), o.posted_on, o.id LIMIT 1))
         ORDER BY l.posted_on, l.id), '[]')
    INTO v_lines
    FROM public.tfai_txn_line l
    CROSS JOIN LATERAL (SELECT public.tfai_recon_fx(p_company, l.id, v_func, ru.fx_rates) AS fx) f
   WHERE l.company_id = p_company AND l.account_id = p_account AND l.duplicate_of_id IS NULL
     AND l.statement_id = ANY (v_stids)
     AND ((l.posted_on >= p_month AND l.posted_on <= v_me) OR l.id = ANY (v_cline));
  -- candidate rows: dated from 5 days before the month to 5 days after it, or outstanding from an earlier month; never
  -- a row confirmed in another account's or month's current run unless that is a later month of this account (resolved
  -- later); rows in another currency than the comparison currency are listed but never matched
  v_taken := public.tfai_recon_taken(p_company, p_account, p_month);
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'date', r.entry_date, 'signed', r.signed,
                                               'currency', r.currency, 'refs', to_jsonb(r.refs), 'grp', r.grp,
                                               'fp', r.fingerprint,
                                               'outstanding', (SELECT x FROM jsonb_array_elements(v_carry_rows) x
                                                                WHERE x ->> 'fp' = r.fingerprint LIMIT 1),
                                               'resolved_later', v_later_rows -> r.fingerprint)
                            ORDER BY r.entry_date, r.row_no), '[]')
    INTO v_rows
    FROM public.tfai_recon_rows(p_company, snap.id, v_code, acct.kind) r
   WHERE ((r.entry_date >= p_month - 5 AND r.entry_date <= v_me + 5) OR r.fingerprint = ANY (v_crow))
     AND (NOT r.fingerprint = ANY (v_taken) OR v_later_rows ? r.fingerprint);
  RETURN jsonb_build_object(
    'account_id', p_account, 'account_kind', acct.kind, 'currency', acct.currency, 'month', p_month,
    'month_end', v_me, 'ledger_account_code', v_code, 'rules_version', ru.version_no, 'rules_sha256', ru.rules_sha256,
    'comparison_currency', v_cmp, 'ledger_currencies', to_jsonb(v_rcur), 'ledger_currency_state', v_cstate,
    'tolerance_minor', coalesce((ru.tolerances ->> v_cmp)::bigint, 0),
    'materiality_minor', CASE WHEN v_cmp = v_func THEN ru.materiality_minor END,
    'functional_currency', v_func,
    'class_rules_version', (public.tfai_class_rules_current(p_company)).version_no,
    'snapshot_id', snap.id, 'statement_ids', to_jsonb(v_stids), 'statement_closing_minor', v_s,
    'ledger_balance_minor', v_l, 'rejected_pairs', to_jsonb(v_rej), 'lines', v_lines, 'rows', v_rows,
    'outstanding_from_month', to_char(earlier.month, 'YYYY-MM'),
    'next_lines', (SELECT coalesce(jsonb_agg(jsonb_build_object(
                     'id', l.id, 'date', l.posted_on,
                     'signed', CASE l.effect WHEN 'INCREASE' THEN 1 ELSE -1 END
                               * CASE WHEN l.currency = v_cmp THEN l.amount_minor
                                      WHEN v_cmp = v_func THEN (public.tfai_recon_fx(p_company, l.id, v_func,
                                                                  ru.fx_rates) ->> 'value_minor')::bigint END)
                     ORDER BY l.posted_on, l.id), '[]')
                     FROM public.tfai_txn_line l WHERE l.company_id = p_company AND l.account_id = p_account
                      AND l.duplicate_of_id IS NULL AND l.statement_id = ANY (v_stids)
                      AND l.posted_on > v_me AND l.posted_on <= v_me + 45),
    'next_rows', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'date', r.entry_date, 'signed', r.signed,
                                                               'fp', r.fingerprint) ORDER BY r.entry_date, r.row_no), '[]')
                    FROM public.tfai_recon_rows(p_company, snap.id, v_code, acct.kind) r
                   WHERE r.entry_date > v_me + 5 AND r.entry_date <= v_me + 45 AND r.currency = v_cmp));
END
$fn$;

CREATE FUNCTION public.tfai_recon_input_sha(p_in jsonb) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT encode(sha256(convert_to(p_in::text, 'UTF8')), 'hex')
$fn$;

-- R1B-REV-003: what an item's decision is bound to: class, pass, comparison currency, every bank line (amount compared,
-- own amount and currency, foreign-currency evidence) and every ledger row (fingerprint, amount, currency), and for a
-- tolerance match the tolerance and materiality applied. A decision is carried to a later run only when this is equal.
CREATE FUNCTION public.tfai_recon_material_sha(p_class text, p_pass integer, p_currency text, p_bank jsonb,
                                               p_ledger jsonb, p_tolerance jsonb) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT encode(sha256(convert_to(jsonb_build_object('v', 'tfai-recon-material-v1', 'class', p_class, 'pass', p_pass,
                                                     'currency', p_currency, 'bank', p_bank, 'ledger', p_ledger,
                                                     'tolerance', CASE WHEN p_class = 'MATCHED_TOLERANCE'
                                                                       THEN p_tolerance END)::text, 'UTF8')), 'hex')
$fn$;

-- reconciliation_run: the passes over the inputs; a new run only when the inputs changed
--   R1B-REV-002 amounts are compared only in the comparison currency: a line without a value in it and a ledger row in
--               another currency are never matched (their items keep their own currency)
--   R1B-REV-003 a confirmed, dispositioned or paired item carries only when its material content is unchanged
--   R1B-REV-004 outstanding lines and rows from an earlier month take part with their origin month (no date window
--               towards the later side); a line or row resolved in a later month is never matched here again
CREATE FUNCTION public.tfai_recon_run_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_month date;
  v_acct uuid := public.tfai_uuid(p ->> 'account_id');
  inp jsonb;
  v_sha text;
  prev public.tfai_recon_run;
  v_run uuid := gen_random_uuid();
  v_me date;
  v_cur text;
  v_tol bigint;
  v_mat bigint;
  v_tolj jsonb;
  rej text[];
  -- bank lines (amount in the comparison currency, or NULL when it has no value in it)
  b_id uuid[]; b_amt bigint[]; b_date date[]; b_refs jsonb[]; b_xfer boolean[]; b_cp uuid[]; b_ev uuid[];
  b_used boolean[]; b_fx jsonb[]; b_own bigint[]; b_cur text[]; b_out jsonb[]; b_later jsonb[];
  v_fxe jsonb;
  -- ledger rows
  l_id uuid[]; l_amt bigint[]; l_date date[]; l_refs jsonb[]; l_grp text[]; l_fp text[]; l_used boolean[]; l_cur text[];
  l_out jsonb[]; l_later jsonb[];
  x jsonb;
  items jsonb := '[]'::jsonb;
  i integer;
  j integer;
  k integer;
  best integer;
  v_set integer[];
  v_bset integer[];
  v_lset integer[];
  v_sum bigint;
  v_grp text;
  nb integer;
  nl integer;
  it jsonb;
  v_item uuid;
  v_no integer := 0;
  v_l bigint;
  v_lin bigint;
  v_b bigint;
  v_icur text;
  v_ev jsonb;
  v_outs jsonb;
  old record;
  grp record;
  v_ok boolean;
  v_nused uuid[] := '{}';
  v_pairs jsonb := '{}'::jsonb;  -- pair group -> true when every item of the group carries
  v_msha text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF coalesce(p ->> 'month', '') !~ '^[0-9]{4}-(0[1-9]|1[0-2])$' THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'month'));
  END IF;
  v_month := (p ->> 'month' || '-01')::date;
  PERFORM pg_advisory_xact_lock(hashtext('tfai_recon:' || p_company));  -- one reconciliation at a time per company
  inp := public.tfai_recon_inputs(p_company, v_acct, v_month);
  v_sha := public.tfai_recon_input_sha(inp);
  prev := public.tfai_recon_latest(p_company, v_acct, v_month);
  IF prev.id IS NOT NULL AND prev.input_sha256 = v_sha THEN  -- BNK-009: same inputs, same run
    RETURN public.tfai_recon_run_json(p_company, prev.id) || jsonb_build_object('unchanged', true);
  END IF;
  v_me := (inp ->> 'month_end')::date;
  v_cur := inp ->> 'comparison_currency';
  v_tol := (inp ->> 'tolerance_minor')::bigint;
  v_mat := (inp ->> 'materiality_minor')::bigint;
  v_tolj := jsonb_build_object('tolerance_minor', v_tol, 'materiality_minor', v_mat);
  SELECT coalesce(array_agg(e), '{}') INTO rej FROM jsonb_array_elements_text(inp -> 'rejected_pairs') e;
  FOR x IN SELECT e FROM jsonb_array_elements(inp -> 'lines') e LOOP
    b_id := b_id || (x ->> 'id')::uuid; b_amt := b_amt || (x ->> 'signed')::bigint; b_date := b_date || (x ->> 'date')::date;
    b_refs := b_refs || (x -> 'refs'); b_used := b_used || false; b_cp := b_cp || (x ->> 'counterpart')::uuid;
    b_ev := b_ev || (x ->> 'event_id')::uuid; b_fx := b_fx || (x -> 'fx'); b_own := b_own || (x ->> 'own')::bigint;
    b_cur := b_cur || (x ->> 'currency'); b_out := b_out || nullif(x -> 'outstanding', 'null'); b_later := b_later || nullif(x -> 'resolved_later', 'null');
    b_xfer := b_xfer || (coalesce(x ->> 'class', '') IN ('TRANSFER', 'CARD_SETTLEMENT') OR x ->> 'counterpart' IS NOT NULL);
  END LOOP;
  FOR x IN SELECT e FROM jsonb_array_elements(inp -> 'rows') e LOOP
    l_id := l_id || (x ->> 'id')::uuid; l_amt := l_amt || (x ->> 'signed')::bigint; l_date := l_date || (x ->> 'date')::date;
    l_refs := l_refs || (x -> 'refs'); l_grp := l_grp || (x ->> 'grp'); l_fp := l_fp || (x ->> 'fp'); l_used := l_used || false;
    l_cur := l_cur || (x ->> 'currency'); l_out := l_out || nullif(x -> 'outstanding', 'null'); l_later := l_later || nullif(x -> 'resolved_later', 'null');
  END LOOP;
  nb := coalesce(cardinality(b_id), 0);
  nl := coalesce(cardinality(l_id), 0);
  -- R1B-REV-004: lines and rows a later month resolved are shown as resolved later and never matched here
  FOR i IN 1 .. nb LOOP
    CONTINUE WHEN b_later[i] IS NULL OR jsonb_typeof(b_later[i]) <> 'object';
    b_used[i] := true;
    items := items || jsonb_build_array(jsonb_build_object('class', 'BANK_ONLY', 'b', jsonb_build_array(i), 'l', '[]'::jsonb,
                                                           'evidence', jsonb_build_object('resolved_later', b_later[i])));
  END LOOP;
  FOR j IN 1 .. nl LOOP
    CONTINUE WHEN l_later[j] IS NULL OR jsonb_typeof(l_later[j]) <> 'object';
    l_used[j] := true;
    CONTINUE WHEN (l_date[j] < v_month OR l_date[j] > v_me) AND l_out[j] IS NULL;  -- not a row of this month
    items := items || jsonb_build_array(jsonb_build_object('class', 'LEDGER_ONLY', 'b', '[]'::jsonb, 'l', jsonb_build_array(j),
                                                           'currency', l_cur[j],
                                                           'evidence', jsonb_build_object('resolved_later', l_later[j])));
  END LOOP;
  FOR i IN 1 .. nb LOOP  -- BNK-013, R1B-REV-002: a line without a value in the comparison currency is never matched
    CONTINUE WHEN b_used[i] OR b_amt[i] IS NOT NULL;
    b_used[i] := true;
    items := items || jsonb_build_array(jsonb_build_object('class', 'BANK_ONLY', 'b', jsonb_build_array(i), 'l', '[]'::jsonb,
                                                           'currency', b_cur[i],
                                                           'evidence', jsonb_build_object('not_comparable', true)));
  END LOOP;
  FOR j IN 1 .. nl LOOP  -- R1B-REV-002: a ledger row in another currency than the comparison currency is never matched
    CONTINUE WHEN l_used[j] OR l_cur[j] = v_cur;
    l_used[j] := true;
    CONTINUE WHEN (l_date[j] < v_month OR l_date[j] > v_me) AND l_out[j] IS NULL;
    items := items || jsonb_build_array(jsonb_build_object('class', 'LEDGER_ONLY', 'b', '[]'::jsonb, 'l', jsonb_build_array(j),
                                                           'currency', l_cur[j],
                                                           'evidence', jsonb_build_object('not_comparable', true)));
  END LOOP;

  -- carried items: the confirmed, dispositioned and paired items of the previous run whose members are all still inputs
  -- and whose material content is unchanged (R1B-REV-003); a paired group carries only as a whole
  IF prev.id IS NOT NULL THEN
    FOR grp IN SELECT DISTINCT d.pair_group g FROM public.tfai_recon_item i0
                 JOIN public.tfai_recon_decision d ON d.company_id = i0.company_id AND d.item_id = i0.id
                WHERE i0.company_id = p_company AND i0.run_id = prev.id AND d.pair_group IS NOT NULL
                  AND public.tfai_recon_item_state(i0.company_id, i0.id, i0.class) = 'PAIRED' LOOP
      v_ok := true;
      FOR old IN SELECT i0.* FROM public.tfai_recon_item i0 WHERE i0.company_id = p_company AND i0.run_id = prev.id
                    AND public.tfai_recon_item_state(i0.company_id, i0.id, i0.class) = 'PAIRED'
                    AND (SELECT d.pair_group FROM public.tfai_recon_decision d WHERE d.company_id = i0.company_id
                          AND d.item_id = i0.id ORDER BY d.decision_no DESC LIMIT 1) = grp.g LOOP
        v_bset := ARRAY(SELECT array_position(b_id, m.member_id) FROM public.tfai_recon_member m
                         WHERE m.company_id = p_company AND m.item_id = old.id AND m.side = 'BANK');
        v_lset := ARRAY(SELECT array_position(l_fp, m.fingerprint) FROM public.tfai_recon_member m
                         WHERE m.company_id = p_company AND m.item_id = old.id AND m.side = 'LEDGER');
        IF array_position(v_bset, NULL) IS NOT NULL OR array_position(v_lset, NULL) IS NOT NULL
           OR EXISTS (SELECT 1 FROM unnest(v_bset) s WHERE b_used[s]) OR EXISTS (SELECT 1 FROM unnest(v_lset) s WHERE l_used[s])
           OR public.tfai_recon_material_sha(old.class, old.pass, old.currency,
                (SELECT coalesce(jsonb_agg(jsonb_build_object('id', b_id[s], 'amount', b_amt[s], 'own', b_own[s],
                                                              'currency', b_cur[s], 'fx', b_fx[s]) ORDER BY b_id[s]), '[]')
                   FROM unnest(v_bset) s),
                (SELECT coalesce(jsonb_agg(jsonb_build_object('fp', l_fp[s], 'amount', l_amt[s], 'currency', l_cur[s])
                                           ORDER BY l_fp[s]), '[]') FROM unnest(v_lset) s),
                v_tolj) <> old.material_sha256 THEN
          v_ok := false;
        END IF;
      END LOOP;
      v_pairs := v_pairs || jsonb_build_object(grp.g::text, v_ok);
    END LOOP;
    FOR old IN SELECT it0.*, public.tfai_recon_item_state(it0.company_id, it0.id, it0.class) st,
                      (SELECT d.pair_group FROM public.tfai_recon_decision d WHERE d.company_id = it0.company_id
                        AND d.item_id = it0.id ORDER BY d.decision_no DESC LIMIT 1) pg
                 FROM public.tfai_recon_item it0 WHERE it0.company_id = p_company AND it0.run_id = prev.id
                ORDER BY it0.item_no LOOP
      CONTINUE WHEN old.st NOT IN ('CONFIRMED', 'DISPOSITIONED', 'PAIRED');
      CONTINUE WHEN old.st = 'PAIRED' AND NOT coalesce((v_pairs ->> old.pg::text)::boolean, false);
      v_bset := ARRAY(SELECT array_position(b_id, m.member_id) FROM public.tfai_recon_member m
                       WHERE m.company_id = p_company AND m.item_id = old.id AND m.side = 'BANK');
      v_lset := ARRAY(SELECT array_position(l_fp, m.fingerprint) FROM public.tfai_recon_member m
                       WHERE m.company_id = p_company AND m.item_id = old.id AND m.side = 'LEDGER');
      CONTINUE WHEN cardinality(v_bset) + cardinality(v_lset) = 0
                 OR array_position(v_bset, NULL) IS NOT NULL OR array_position(v_lset, NULL) IS NOT NULL
                 OR EXISTS (SELECT 1 FROM unnest(v_bset) s WHERE b_used[s])
                 OR EXISTS (SELECT 1 FROM unnest(v_lset) s WHERE l_used[s]);
      v_msha := public.tfai_recon_material_sha(old.class, old.pass, old.currency,
                  (SELECT coalesce(jsonb_agg(jsonb_build_object('id', b_id[s], 'amount', b_amt[s], 'own', b_own[s],
                                                                'currency', b_cur[s], 'fx', b_fx[s]) ORDER BY b_id[s]), '[]')
                     FROM unnest(v_bset) s),
                  (SELECT coalesce(jsonb_agg(jsonb_build_object('fp', l_fp[s], 'amount', l_amt[s], 'currency', l_cur[s])
                                             ORDER BY l_fp[s]), '[]') FROM unnest(v_lset) s),
                  v_tolj);
      CONTINUE WHEN v_msha <> old.material_sha256;  -- R1B-REV-003: changed content is proposed and decided again
      FOREACH k IN ARRAY v_bset LOOP b_used[k] := true; END LOOP;
      FOREACH k IN ARRAY v_lset LOOP l_used[k] := true; END LOOP;
      items := items || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
        'class', old.class, 'pass', old.pass, 'b', to_jsonb(v_bset), 'l', to_jsonb(v_lset), 'reason_class', old.reason_class,
        'currency', CASE WHEN old.currency <> v_cur THEN old.currency END,
        'evidence', old.evidence - 'outstanding', 'carried_from', old.id)));
    END LOOP;
  END IF;

  -- pass 1 Exact (lines that are not transfers): same amount, dates within 3 days, or an outstanding line or row and a
  -- later one of this month (R1B-REV-004)
  FOR i IN 1 .. nb LOOP
    CONTINUE WHEN b_used[i] OR b_xfer[i];
    best := NULL;
    FOR j IN 1 .. nl LOOP
      CONTINUE WHEN l_used[j] OR l_amt[j] <> b_amt[i] OR (b_id[i]::text || '|' || l_fp[j]) = ANY (rej)
                    OR (abs(l_date[j] - b_date[i]) > 3
                        AND NOT ((l_out[j] IS NOT NULL AND b_date[i] >= l_date[j] AND b_date[i] <= v_me)
                                 OR (b_out[i] IS NOT NULL AND l_date[j] >= b_date[i] AND l_date[j] <= v_me)));
      IF best IS NULL OR abs(l_date[j] - b_date[i]) < abs(l_date[best] - b_date[i]) THEN best := j; END IF;
    END LOOP;
    IF best IS NOT NULL THEN
      b_used[i] := true; l_used[best] := true;
      items := items || jsonb_build_array(jsonb_build_object('class', 'MATCHED_EXACT', 'pass', 1, 'b', jsonb_build_array(i),
                                                             'l', jsonb_build_array(best), 'evidence',
                                                             jsonb_build_object('days', l_date[best] - b_date[i])));
    END IF;
  END LOOP;
  -- pass 2 Reference: same amount and a shared reference
  FOR i IN 1 .. nb LOOP
    CONTINUE WHEN b_used[i] OR b_xfer[i] OR jsonb_array_length(b_refs[i]) = 0;
    best := NULL;
    FOR j IN 1 .. nl LOOP
      CONTINUE WHEN l_used[j] OR l_amt[j] <> b_amt[i] OR NOT (l_refs[j] ?| ARRAY(SELECT jsonb_array_elements_text(b_refs[i])))
                    OR (b_id[i]::text || '|' || l_fp[j]) = ANY (rej);
      best := j; EXIT;
    END LOOP;
    IF best IS NOT NULL THEN
      b_used[i] := true; l_used[best] := true;
      items := items || jsonb_build_array(jsonb_build_object('class', 'MATCHED_REFERENCE', 'pass', 2,
        'b', jsonb_build_array(i), 'l', jsonb_build_array(best), 'evidence', jsonb_build_object('references',
        (SELECT jsonb_agg(r ORDER BY r) FROM jsonb_array_elements_text(b_refs[i]) r WHERE l_refs[best] ? r))));
    END IF;
  END LOOP;
  -- pass 3 One-to-many: one line and several rows sharing a reference with it, or one ledger entry; then the reverse
  FOR i IN 1 .. nb LOOP
    CONTINUE WHEN b_used[i];
    v_set := '{}'; v_sum := 0;
    IF jsonb_array_length(b_refs[i]) > 0 THEN
      FOR j IN 1 .. nl LOOP
        CONTINUE WHEN l_used[j] OR sign(l_amt[j]) <> sign(b_amt[i]) OR abs(l_date[j] - b_date[i]) > 3
                      OR NOT (l_refs[j] ?| ARRAY(SELECT jsonb_array_elements_text(b_refs[i])))
                      OR (b_id[i]::text || '|' || l_fp[j]) = ANY (rej);
        v_set := v_set || j; v_sum := v_sum + l_amt[j];
      END LOOP;
    END IF;
    IF cardinality(v_set) < 2 OR v_sum <> b_amt[i] THEN  -- one ledger entry whose rows on this account sum to the line
      v_set := '{}';
      FOR v_grp IN SELECT DISTINCT g FROM unnest(l_grp) g WHERE g IS NOT NULL ORDER BY g LOOP
        v_set := '{}'; v_sum := 0;
        FOR j IN 1 .. nl LOOP
          CONTINUE WHEN l_used[j] OR l_grp[j] IS DISTINCT FROM v_grp OR abs(l_date[j] - b_date[i]) > 3
                        OR (b_id[i]::text || '|' || l_fp[j]) = ANY (rej);
          v_set := v_set || j; v_sum := v_sum + l_amt[j];
        END LOOP;
        EXIT WHEN cardinality(v_set) >= 2 AND v_sum = b_amt[i];
        v_set := '{}';
      END LOOP;
    END IF;
    IF cardinality(v_set) >= 2 AND v_sum = b_amt[i] THEN
      b_used[i] := true;
      FOREACH j IN ARRAY v_set LOOP l_used[j] := true; END LOOP;
      items := items || jsonb_build_array(jsonb_build_object('class', 'MATCHED_SPLIT', 'pass', 3, 'b', jsonb_build_array(i),
        'l', to_jsonb(v_set), 'evidence', jsonb_build_object('references', b_refs[i])));
    END IF;
  END LOOP;
  FOR j IN 1 .. nl LOOP
    CONTINUE WHEN l_used[j] OR jsonb_array_length(l_refs[j]) = 0;
    v_set := '{}'; v_sum := 0;
    FOR i IN 1 .. nb LOOP
      CONTINUE WHEN b_used[i] OR sign(l_amt[j]) <> sign(b_amt[i]) OR abs(l_date[j] - b_date[i]) > 3
                    OR NOT (b_refs[i] ?| ARRAY(SELECT jsonb_array_elements_text(l_refs[j])))
                    OR (b_id[i]::text || '|' || l_fp[j]) = ANY (rej);
      v_set := v_set || i; v_sum := v_sum + b_amt[i];
    END LOOP;
    IF cardinality(v_set) >= 2 AND v_sum = l_amt[j] THEN
      l_used[j] := true;
      FOREACH i IN ARRAY v_set LOOP b_used[i] := true; END LOOP;
      items := items || jsonb_build_array(jsonb_build_object('class', 'MATCHED_SPLIT', 'pass', 3, 'b', to_jsonb(v_set),
        'l', jsonb_build_array(j), 'evidence', jsonb_build_object('references', l_refs[j])));
    END IF;
  END LOOP;
  -- pass 4 Transfers and card settlements: same amount, dates within 5 days
  FOR i IN 1 .. nb LOOP
    CONTINUE WHEN b_used[i] OR NOT b_xfer[i];
    best := NULL;
    FOR j IN 1 .. nl LOOP
      CONTINUE WHEN l_used[j] OR l_amt[j] <> b_amt[i] OR (b_id[i]::text || '|' || l_fp[j]) = ANY (rej)
                    OR (abs(l_date[j] - b_date[i]) > 5
                        AND NOT ((l_out[j] IS NOT NULL AND b_date[i] >= l_date[j] AND b_date[i] <= v_me)
                                 OR (b_out[i] IS NOT NULL AND l_date[j] >= b_date[i] AND l_date[j] <= v_me)));
      IF best IS NULL OR abs(l_date[j] - b_date[i]) < abs(l_date[best] - b_date[i]) THEN best := j; END IF;
    END LOOP;
    IF best IS NOT NULL THEN
      b_used[i] := true; l_used[best] := true;
      items := items || jsonb_build_array(jsonb_build_object('class', 'MATCHED_TRANSFER', 'pass', 4,
        'b', jsonb_build_array(i), 'l', jsonb_build_array(best),
        'evidence', jsonb_strip_nulls(jsonb_build_object('counterpart_line_id', b_cp[i], 'event_id', b_ev[i],
                                                         'days', l_date[best] - b_date[i]))));
    END IF;
  END LOOP;
  -- pass 5 Tolerance: a difference within the tolerance of the comparison currency and, when that is the functional
  -- currency, never above the materiality threshold (R1B-REV-002)
  IF v_tol > 0 THEN
    FOR i IN 1 .. nb LOOP
      CONTINUE WHEN b_used[i];
      best := NULL;
      FOR j IN 1 .. nl LOOP
        CONTINUE WHEN l_used[j] OR sign(l_amt[j]) <> sign(b_amt[i]) OR l_amt[j] = b_amt[i]
                      OR abs(l_amt[j] - b_amt[i]) > v_tol OR abs(l_amt[j] - b_amt[i]) > coalesce(v_mat, v_tol)
                      OR abs(l_date[j] - b_date[i]) > 3 OR (b_id[i]::text || '|' || l_fp[j]) = ANY (rej);
        IF best IS NULL OR abs(l_amt[j] - b_amt[i]) < abs(l_amt[best] - b_amt[i]) THEN best := j; END IF;
      END LOOP;
      IF best IS NOT NULL THEN
        b_used[i] := true; l_used[best] := true;
        items := items || jsonb_build_array(jsonb_build_object('class', 'MATCHED_TOLERANCE', 'pass', 5,
          'b', jsonb_build_array(i), 'l', jsonb_build_array(best),
          'reason_class', CASE WHEN b_fx[i] IS NULL OR jsonb_typeof(b_fx[i]) <> 'object' THEN 'BANK_FEE'
                               ELSE 'FX_ROUNDING' END,
          'evidence', jsonb_strip_nulls(v_tolj)));
      END IF;
    END LOOP;
  END IF;
  -- a line and a row with a shared reference and a larger difference: one MATCH_DIFFERENCE item (plan point 3)
  FOR i IN 1 .. nb LOOP
    CONTINUE WHEN b_used[i] OR jsonb_array_length(b_refs[i]) = 0;
    best := NULL;
    FOR j IN 1 .. nl LOOP
      CONTINUE WHEN l_used[j] OR sign(l_amt[j]) <> sign(b_amt[i]) OR abs(l_date[j] - b_date[i]) > 3
                    OR NOT (l_refs[j] ?| ARRAY(SELECT jsonb_array_elements_text(b_refs[i])))
                    OR (b_id[i]::text || '|' || l_fp[j]) = ANY (rej);
      best := j; EXIT;
    END LOOP;
    IF best IS NOT NULL THEN
      b_used[i] := true; l_used[best] := true;
      items := items || jsonb_build_array(jsonb_build_object('class', 'MATCH_DIFFERENCE', 'b', jsonb_build_array(i),
        'l', jsonb_build_array(best), 'evidence', jsonb_build_object('references',
        (SELECT jsonb_agg(r ORDER BY r) FROM jsonb_array_elements_text(b_refs[i]) r WHERE l_refs[best] ? r))));
    END IF;
  END LOOP;
  -- timing: a row of the month whose line is in the next 45 days; a line of the month whose row is dated after it
  FOR j IN 1 .. nl LOOP
    CONTINUE WHEN l_used[j] OR l_date[j] < v_month OR l_date[j] > v_me;
    SELECT (n ->> 'id')::uuid INTO v_item FROM jsonb_array_elements(inp -> 'next_lines') n
     WHERE (n ->> 'signed')::bigint = l_amt[j] AND NOT (n ->> 'id')::uuid = ANY (v_nused)
     ORDER BY (n ->> 'date')::date, n ->> 'id' LIMIT 1;
    IF v_item IS NOT NULL THEN
      v_nused := v_nused || v_item; l_used[j] := true;
      items := items || jsonb_build_array(jsonb_build_object('class', 'TIMING_DIFFERENCE', 'b', '[]'::jsonb,
        'l', jsonb_build_array(j), 'evidence', jsonb_build_object('next_line_id', v_item)));
      v_item := NULL;
    END IF;
  END LOOP;
  FOR i IN 1 .. nb LOOP
    CONTINUE WHEN b_used[i];
    best := NULL;
    FOR j IN 1 .. nl LOOP  -- a candidate row dated after the month end
      CONTINUE WHEN l_used[j] OR l_date[j] <= v_me OR l_amt[j] <> b_amt[i];
      best := j; EXIT;
    END LOOP;
    IF best IS NOT NULL THEN
      b_used[i] := true; l_used[best] := true;
      items := items || jsonb_build_array(jsonb_build_object('class', 'TIMING_DIFFERENCE', 'b', jsonb_build_array(i),
        'l', jsonb_build_array(best), 'evidence', jsonb_build_object('ledger_after_month_end', true)));
      CONTINUE;
    END IF;
    SELECT (n ->> 'id')::uuid INTO v_item FROM jsonb_array_elements(inp -> 'next_rows') n
     WHERE (n ->> 'signed')::bigint = b_amt[i] AND NOT (n ->> 'id')::uuid = ANY (v_nused)
     ORDER BY (n ->> 'date')::date, n ->> 'id' LIMIT 1;
    IF v_item IS NOT NULL THEN
      v_nused := v_nused || v_item; b_used[i] := true;
      items := items || jsonb_build_array(jsonb_build_object('class', 'TIMING_DIFFERENCE', 'b', jsonb_build_array(i),
        'l', '[]'::jsonb, 'evidence', jsonb_build_object('next_ledger_row_id', v_item)));
      v_item := NULL;
    END IF;
  END LOOP;
  -- the rest
  FOR i IN 1 .. nb LOOP
    CONTINUE WHEN b_used[i];
    items := items || jsonb_build_array(jsonb_build_object('class', 'BANK_ONLY', 'b', jsonb_build_array(i), 'l', '[]'::jsonb,
                                                           'evidence', '{}'::jsonb));
  END LOOP;
  FOR j IN 1 .. nl LOOP  -- rows of the month, and outstanding rows of earlier months (R1B-REV-004)
    CONTINUE WHEN l_used[j] OR ((l_date[j] < v_month OR l_date[j] > v_me) AND l_out[j] IS NULL);
    items := items || jsonb_build_array(jsonb_build_object('class', 'LEDGER_ONLY', 'b', '[]'::jsonb, 'l', jsonb_build_array(j),
                                                           'evidence', '{}'::jsonb));
  END LOOP;

  INSERT INTO public.tfai_recon_run (company_id, id, account_id, month, run_no, snapshot_id, ledger_account_code,
                                     rules_version, class_rules_version, statement_ids, statement_closing_minor,
                                     ledger_balance_minor, ledger_balance_state, rejected_pairs, input, input_sha256,
                                     created_by_id, created_at)
  VALUES (p_company, v_run, v_acct, v_month, coalesce(prev.run_no, 0) + 1, (inp ->> 'snapshot_id')::uuid,
          inp ->> 'ledger_account_code', (inp ->> 'rules_version')::int, (inp ->> 'class_rules_version')::int,
          ARRAY(SELECT jsonb_array_elements_text(inp -> 'statement_ids'))::uuid[],
          (inp ->> 'statement_closing_minor')::bigint, (inp ->> 'ledger_balance_minor')::bigint,
          CASE WHEN inp ->> 'ledger_balance_minor' IS NULL THEN 'UNAVAILABLE' ELSE 'AVAILABLE' END, rej, inp, v_sha,
          p_user, now());
  FOR it IN SELECT e FROM jsonb_array_elements(items) e LOOP
    v_no := v_no + 1;
    v_item := gen_random_uuid();
    v_icur := coalesce(it ->> 'currency', v_cur);  -- R1B-REV-002: the comparison currency, or the member's own
    v_bset := ARRAY(SELECT s::int FROM jsonb_array_elements_text(it -> 'b') s);
    v_lset := ARRAY(SELECT s::int FROM jsonb_array_elements_text(it -> 'l') s);
    v_b := CASE WHEN it ? 'currency'  -- a line without a comparable value: in its own currency
                THEN coalesce((SELECT sum(b_own[s]) FROM unnest(v_bset) s), 0)
                ELSE coalesce((SELECT sum(b_amt[s]) FROM unnest(v_bset) s), 0) END;
    v_fxe := (SELECT jsonb_agg(b_fx[s] || jsonb_build_object('line_id', b_id[s]))
                FROM unnest(v_bset) s WHERE b_fx[s] IS NOT NULL AND jsonb_typeof(b_fx[s]) = 'object');
    v_l := coalesce((SELECT sum(l_amt[s]) FROM unnest(v_lset) s), 0);
    v_lin := coalesce((SELECT sum(l_amt[s]) FROM unnest(v_lset) s WHERE l_date[s] <= v_me), 0);
    -- R1B-REV-004: the outstanding members and the month they come from
    v_outs := (SELECT jsonb_build_object('origin_month', min(o ->> 'origin_month'), 'lines', count(*) FILTER (WHERE t = 'B'),
                                         'rows', count(*) FILTER (WHERE t = 'L'))
                 FROM (SELECT 'B' t, b_out[s] o FROM unnest(v_bset) s WHERE b_out[s] IS NOT NULL
                       UNION ALL SELECT 'L', l_out[s] FROM unnest(v_lset) s WHERE l_out[s] IS NOT NULL) q HAVING count(*) > 0);
    v_ev := it -> 'evidence';
    IF v_fxe IS NOT NULL THEN v_ev := v_ev || jsonb_build_object('fx', v_fxe); END IF;
    IF v_outs IS NOT NULL THEN v_ev := v_ev || jsonb_build_object('outstanding', v_outs); END IF;
    v_msha := public.tfai_recon_material_sha(it ->> 'class', (it ->> 'pass')::int, v_icur,
                (SELECT coalesce(jsonb_agg(jsonb_build_object('id', b_id[s], 'amount', b_amt[s], 'own', b_own[s],
                                                              'currency', b_cur[s], 'fx', b_fx[s]) ORDER BY b_id[s]), '[]')
                   FROM unnest(v_bset) s),
                (SELECT coalesce(jsonb_agg(jsonb_build_object('fp', l_fp[s], 'amount', l_amt[s], 'currency', l_cur[s])
                                           ORDER BY l_fp[s]), '[]') FROM unnest(v_lset) s),
                v_tolj);
    INSERT INTO public.tfai_recon_item (company_id, id, run_id, item_no, class, pass, currency, bank_minor, ledger_minor,
                                        ledger_in_minor, difference_minor, reason_class, evidence, carried_from,
                                        material_sha256)
    VALUES (p_company, v_item, v_run, v_no, it ->> 'class', (it ->> 'pass')::int, v_icur, v_b, v_l, v_lin, v_b - v_l,
            it ->> 'reason_class', v_ev, (it ->> 'carried_from')::uuid, v_msha);
    INSERT INTO public.tfai_recon_member (company_id, run_id, item_id, side, member_id, fingerprint, signed_minor, on_date)
    SELECT p_company, v_run, v_item, 'BANK', b_id[s::int], NULL,
           CASE WHEN it ? 'currency' THEN b_own[s::int] ELSE b_amt[s::int] END, b_date[s::int]
      FROM jsonb_array_elements_text(it -> 'b') s
    UNION ALL
    SELECT p_company, v_run, v_item, 'LEDGER', l_id[s::int], l_fp[s::int], l_amt[s::int], l_date[s::int]
      FROM jsonb_array_elements_text(it -> 'l') s;
    IF it ? 'carried_from' THEN  -- the decision that made the item confirmed or dispositioned, carried with its reason
      INSERT INTO public.tfai_recon_decision (company_id, item_id, decision_no, decision, reason, reason_class, evidence,
                                              carried_from, pair_group, decided_by_id, decided_at)
      SELECT p_company, v_item, 1, d.decision, d.reason, d.reason_class, d.evidence, d.item_id, d.pair_group, p_user, now()
        FROM public.tfai_recon_decision d WHERE d.company_id = p_company AND d.item_id = (it ->> 'carried_from')::uuid
       ORDER BY d.decision_no DESC LIMIT 1;
    END IF;
  END LOOP;
  FOR i IN 1 .. nb LOOP
    CONTINUE WHEN b_fx[i] IS NULL OR jsonb_typeof(b_fx[i]) <> 'object' OR b_fx[i] ->> 'basis' NOT IN ('RATE_RULE', 'NONE');
    IF b_fx[i] ->> 'basis' = 'RATE_RULE' THEN
      PERFORM public.tfai_recon_raise(p_company, 'FX_RATE_APPLIED', 'INFO', 'TXN_LINE', b_id[i],
        jsonb_build_object('currency', b_fx[i] ->> 'txn_currency', 'rate', b_fx[i] ->> 'rate',
                           'rate_date', b_fx[i] ->> 'rate_date', 'rate_source', b_fx[i] ->> 'source'));
    ELSE
      PERFORM public.tfai_recon_raise(p_company, 'FX_UNSUPPORTED', 'MEDIUM', 'TXN_LINE', b_id[i],
                                      jsonb_build_object('currency', b_fx[i] ->> 'txn_currency'));
    END IF;
  END LOOP;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, p_user, 'USER', 'RECONCILIATION_RUN', 'recon_run:' || v_run,
          jsonb_build_object('account_id', v_acct, 'month', p ->> 'month', 'run_no', coalesce(prev.run_no, 0) + 1,
                             'items', v_no, 'input_sha256', v_sha));
  RETURN public.tfai_recon_run_json(p_company, v_run) || jsonb_build_object('unchanged', false);
END
$fn$;

-- R1B-REV-003: a run still reads what it read when it was made (the rejected pairs aside, which its own decisions add);
-- a decision on a run whose inputs changed is refused until the account and month are run again
CREATE FUNCTION public.tfai_recon_run_current(p_company uuid, p_run uuid) RETURNS boolean
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_recon_run;
BEGIN
  SELECT * INTO r FROM public.tfai_recon_run WHERE company_id = p_company AND id = p_run;
  BEGIN
    RETURN public.tfai_recon_input_sha(public.tfai_recon_inputs(p_company, r.account_id, r.month) - 'rejected_pairs')
           = public.tfai_recon_input_sha(r.input - 'rejected_pairs');
  EXCEPTION WHEN OTHERS THEN
    RETURN false;  -- the account is no longer mapped, or no snapshot covers the month
  END;
END
$fn$;

-- match_resolve for reconciliation items: CONFIRM, REJECT or DISPOSITION, one item or a batch of proposed matches; PAIR
-- (R1B-REV-004): open bank-only and ledger-only items of one current run that the passes did not match, at least one of
-- each side, the same currency and equal totals, paired by the user with a reason
CREATE FUNCTION public.tfai_recon_resolve_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_dec text := coalesce(p ->> 'decision', '');
  v_reason text := nullif(btrim(coalesce(p ->> 'reason', '')), '');
  v_evid text := nullif(btrim(coalesce(p ->> 'evidence', '')), '');
  v_rc text := p ->> 'reason_class';
  v_ids uuid[];
  v_batch boolean := p ? 'items';
  it record;
  v_state text;
  out jsonb := '[]'::jsonb;
  v_group uuid;
  v_runs uuid[] := '{}';
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  IF v_batch = (p ? 'item_id') THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'item_id')); END IF;
  IF v_dec NOT IN ('CONFIRM', 'REJECT', 'DISPOSITION', 'PAIR') THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'decision'));
  END IF;
  IF v_batch THEN
    IF jsonb_typeof(p -> 'items') IS DISTINCT FROM 'array' OR jsonb_array_length(p -> 'items') NOT BETWEEN 1 AND 200 THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'items'));
    END IF;
    IF v_dec NOT IN ('CONFIRM', 'PAIR') THEN  -- a batch confirms proposed matches of passes 1, 2 and 4, or pairs items
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'decision'));
    END IF;
    v_ids := ARRAY(SELECT DISTINCT public.tfai_uuid(e) FROM jsonb_array_elements_text(p -> 'items') e);
    IF v_dec = 'PAIR' AND cardinality(v_ids) < 2 THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'items'));
    END IF;
  ELSE
    IF v_dec = 'PAIR' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'items')); END IF;
    v_ids := ARRAY[public.tfai_uuid(p ->> 'item_id')];
  END IF;
  IF v_dec IN ('REJECT', 'DISPOSITION', 'PAIR') AND (v_reason IS NULL OR length(v_reason) NOT BETWEEN 3 AND 400) THEN
    RAISE EXCEPTION 'E-INPUT-REASON' USING ERRCODE = 'TFA01';
  END IF;
  IF v_evid IS NOT NULL AND length(v_evid) > 400 THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'evidence'));
  END IF;
  IF v_rc IS NOT NULL AND v_rc NOT IN ('BANK_FEE', 'FX_ROUNDING') THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'reason_class'));
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('tfai_recon:' || p_company));
  IF v_dec = 'PAIR' THEN
    IF v_rc IS NOT NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'reason_class')); END IF;
    IF EXISTS (SELECT 1 FROM unnest(v_ids) u(id) WHERE NOT EXISTS (
                 SELECT 1 FROM public.tfai_recon_item i WHERE i.company_id = p_company AND i.id = u.id)) THEN
      RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01';
    END IF;
    IF (SELECT count(DISTINCT i.run_id) FROM public.tfai_recon_item i WHERE i.company_id = p_company AND i.id = ANY (v_ids)) <> 1 THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'items', 'reason', 'ONE_RUN'));
    END IF;
    FOR it IN SELECT i.*, r.account_id, r.month, r.run_no FROM public.tfai_recon_item i
                JOIN public.tfai_recon_run r ON r.company_id = i.company_id AND r.id = i.run_id
               WHERE i.company_id = p_company AND i.id = ANY (v_ids) ORDER BY i.item_no LOOP
      IF it.run_no <> (public.tfai_recon_latest(p_company, it.account_id, it.month)).run_no
         OR NOT public.tfai_recon_run_current(p_company, it.run_id) THEN
        PERFORM public.tfai_refuse('E-RECON-STALE', jsonb_build_object('field', 'items'));
      END IF;
      IF it.class NOT IN ('BANK_ONLY', 'LEDGER_ONLY') OR it.evidence ? 'resolved_later' OR it.evidence ? 'not_comparable'
         OR public.tfai_recon_item_state(p_company, it.id, it.class) <> 'OPEN' THEN
        RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
      END IF;
      IF EXISTS (SELECT 1 FROM public.tfai_recon_member m WHERE m.company_id = p_company AND m.item_id = it.id
                    AND m.side = 'LEDGER' AND m.fingerprint = ANY (public.tfai_recon_taken(p_company, it.account_id, it.month))) THEN
        RAISE EXCEPTION 'E-CONFLICT' USING ERRCODE = 'TFA01';  -- BNK-008: a row confirmed elsewhere is not paired again
      END IF;
    END LOOP;
    IF NOT EXISTS (SELECT 1 FROM public.tfai_recon_item i WHERE i.company_id = p_company AND i.id = ANY (v_ids)
                      AND i.class = 'BANK_ONLY')
       OR NOT EXISTS (SELECT 1 FROM public.tfai_recon_item i WHERE i.company_id = p_company AND i.id = ANY (v_ids)
                         AND i.class = 'LEDGER_ONLY')
       OR (SELECT count(DISTINCT i.currency) FROM public.tfai_recon_item i WHERE i.company_id = p_company
              AND i.id = ANY (v_ids)) <> 1
       OR (SELECT sum(i.bank_minor) - sum(i.ledger_minor) FROM public.tfai_recon_item i WHERE i.company_id = p_company
              AND i.id = ANY (v_ids)) <> 0 THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'items', 'reason', 'PAIR_NOT_BALANCED'));
    END IF;
    v_group := gen_random_uuid();
    FOR it IN SELECT i.* FROM public.tfai_recon_item i WHERE i.company_id = p_company AND i.id = ANY (v_ids)
               ORDER BY i.item_no LOOP
      INSERT INTO public.tfai_recon_decision (company_id, item_id, decision_no, decision, reason, evidence, pair_group,
                                              decided_by_id, decided_at)
      VALUES (p_company, it.id, coalesce((SELECT max(d.decision_no) FROM public.tfai_recon_decision d
                                           WHERE d.company_id = p_company AND d.item_id = it.id), 0) + 1,
              'PAIR', v_reason, v_evid, v_group, p_user, now());
      INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
      VALUES (p_company, p_user, 'USER', 'RECONCILIATION_ITEM_PAIR', 'recon_item:' || it.id,
              jsonb_build_object('class', it.class, 'pair_group', v_group, 'items', cardinality(v_ids)));
      out := out || jsonb_build_array(public.tfai_recon_item_json(p_company, it.id));
    END LOOP;
    RETURN jsonb_build_object('items', out, 'pair_group', v_group);
  END IF;
  FOR it IN SELECT i.*, r.account_id, r.month, r.run_no FROM unnest(v_ids) WITH ORDINALITY u(id, o)
              LEFT JOIN public.tfai_recon_item i ON i.company_id = p_company AND i.id = u.id
              LEFT JOIN public.tfai_recon_run r ON r.company_id = i.company_id AND r.id = i.run_id
             ORDER BY u.o LOOP
    IF it.class IS NULL THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
    IF it.run_no <> (public.tfai_recon_latest(p_company, it.account_id, it.month)).run_no THEN
      PERFORM public.tfai_refuse('E-RECON-STALE', jsonb_build_object('field', 'item_id'));  -- a later run replaced it
    END IF;
    IF NOT it.run_id = ANY (v_runs) THEN  -- R1B-REV-003: what the run read has changed since
      IF NOT public.tfai_recon_run_current(p_company, it.run_id) THEN
        PERFORM public.tfai_refuse('E-RECON-STALE', jsonb_build_object('field', 'item_id', 'reason', 'INPUTS_CHANGED'));
      END IF;
      v_runs := v_runs || it.run_id;
    END IF;
    v_state := public.tfai_recon_item_state(p_company, it.id, it.class);
    IF v_batch AND it.class NOT IN ('MATCHED_EXACT', 'MATCHED_REFERENCE', 'MATCHED_TRANSFER') THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'items', 'reason', 'INDIVIDUAL_CONFIRMATION'));
    END IF;
    IF (v_dec = 'CONFIRM' AND (it.class NOT LIKE 'MATCHED\_%' OR v_state <> 'PROPOSED'))
       OR (v_dec = 'REJECT' AND (it.class NOT LIKE 'MATCHED\_%' OR v_state NOT IN ('PROPOSED', 'CONFIRMED')))
       OR (v_dec = 'DISPOSITION' AND (it.class LIKE 'MATCHED\_%' OR v_state <> 'OPEN' OR it.evidence ? 'resolved_later')) THEN
      RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01';
    END IF;
    IF v_rc IS NOT NULL AND (v_dec <> 'CONFIRM' OR it.class <> 'MATCHED_TOLERANCE') THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'reason_class'));
    END IF;
    IF v_dec = 'CONFIRM' AND EXISTS (  -- BNK-008: a row confirmed elsewhere is not confirmed again
         SELECT 1 FROM public.tfai_recon_member m WHERE m.company_id = p_company AND m.item_id = it.id
            AND m.side = 'LEDGER' AND m.fingerprint = ANY (public.tfai_recon_taken(p_company, it.account_id, it.month))) THEN
      RAISE EXCEPTION 'E-CONFLICT' USING ERRCODE = 'TFA01';
    END IF;
    INSERT INTO public.tfai_recon_decision (company_id, item_id, decision_no, decision, reason, reason_class, evidence,
                                            decided_by_id, decided_at)
    VALUES (p_company, it.id, coalesce((SELECT max(d.decision_no) FROM public.tfai_recon_decision d
                                         WHERE d.company_id = p_company AND d.item_id = it.id), 0) + 1,
            v_dec, v_reason, v_rc, v_evid, p_user, now());
    INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
    VALUES (p_company, p_user, 'USER', 'RECONCILIATION_ITEM_' || v_dec, 'recon_item:' || it.id,
            jsonb_build_object('class', it.class, 'difference_minor', it.difference_minor, 'reason_class', v_rc));
    out := out || jsonb_build_array(public.tfai_recon_item_json(p_company, it.id));
  END LOOP;
  RETURN jsonb_build_object('items', out);
END
$fn$;

-- line_fx_record (BNK-013): the user's record of a line's foreign-currency evidence, a new version with a reason:
-- txn_currency and txn_amount for a functional-currency line, or functional_amount for a foreign-currency line
CREATE FUNCTION public.tfai_line_fx_record_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_line uuid := public.tfai_uuid(p ->> 'line_id');
  l public.tfai_txn_line;
  v_func text;
  v_reason text := btrim(coalesce(p ->> 'reason', ''));
  v_evid text := btrim(coalesce(p ->> 'evidence', ''));
  v_cur text;
  v_txn bigint;
  v_fn bigint;
  v_no integer;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  SELECT * INTO l FROM public.tfai_txn_line WHERE company_id = p_company AND id = v_line;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  v_func := coalesce((public.tfai_profile_current(p_company)).fields ->> 'functional_currency', 'CAD');
  IF l.currency = v_func THEN  -- the transaction currency and amount of a functional-currency line
    IF p ? 'functional_amount' THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'functional_amount'));
    END IF;
    v_cur := p ->> 'txn_currency';
    IF v_cur IS NULL OR v_cur = l.currency OR NOT EXISTS (SELECT 1 FROM public.tfai_currency WHERE code = v_cur) THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'txn_currency'));
    END IF;
    v_txn := public.tfai_reading_minor(p ->> 'txn_amount', v_cur);
    IF v_txn IS NULL OR v_txn <= 0 THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'txn_amount'));
    END IF;
  ELSE  -- the functional-currency settlement of a foreign-currency line
    IF p ? 'txn_currency' OR p ? 'txn_amount' THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', CASE WHEN p ? 'txn_currency'
                                                                         THEN 'txn_currency' ELSE 'txn_amount' END));
    END IF;
    v_fn := public.tfai_reading_minor(p ->> 'functional_amount', v_func);
    IF v_fn IS NULL OR v_fn <= 0 THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'functional_amount'));
    END IF;
  END IF;
  IF length(v_reason) NOT BETWEEN 3 AND 400 THEN RAISE EXCEPTION 'E-INPUT-REASON' USING ERRCODE = 'TFA01'; END IF;
  IF length(v_evid) NOT BETWEEN 1 AND 400 THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'evidence'));
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('tfai_line_fx:' || p_company));
  SELECT coalesce(max(version_no), 0) + 1 INTO v_no FROM public.tfai_line_fx
   WHERE company_id = p_company AND line_id = v_line;
  INSERT INTO public.tfai_line_fx (company_id, line_id, version_no, txn_currency, txn_minor, functional_minor, reason,
                                   evidence, set_by_id, set_at)
  VALUES (p_company, v_line, v_no, v_cur, v_txn, v_fn, v_reason, v_evid, p_user, now());
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, p_user, 'USER', 'LINE_FX_RECORDED', 'txn_line:' || v_line,
          jsonb_build_object('version_no', v_no, 'txn_currency', v_cur, 'txn_minor', v_txn, 'functional_minor', v_fn));
  RETURN jsonb_build_object('line_id', v_line, 'version_no', v_no, 'line_currency', l.currency,
                            'fx', public.tfai_recon_fx(p_company, v_line, v_func,
                                                       (public.tfai_recon_rules_current(p_company)).fx_rates));
END
$fn$;

-- R1B-REV-012: the subjects the user's decisions are bound to: a line's foreign-currency record version; the state and run
-- of each reconciliation item
CREATE FUNCTION public.tfai_decision_subject_line_fx(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('line_id', p ->> 'line_id',
    'fx_version', (SELECT max(f.version_no) FROM public.tfai_line_fx f WHERE f.company_id = p_company
                    AND f.line_id = public.tfai_uuid(p ->> 'line_id')))
$fn$;

CREATE FUNCTION public.tfai_decision_subject_recon_items(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('items', coalesce(jsonb_agg(jsonb_build_object(
           'item_id', u.e, 'material_sha256', i.material_sha256,
           'state', CASE WHEN i.id IS NOT NULL THEN public.tfai_recon_item_state(i.company_id, i.id, i.class) END,
           'run_no', r.run_no, 'latest_run_no', (public.tfai_recon_latest(p_company, r.account_id, r.month)).run_no,
           'run_input_sha256', r.input_sha256) ORDER BY u.o), '[]'))
    FROM jsonb_array_elements_text(CASE WHEN p ? 'items' AND jsonb_typeof(p -> 'items') = 'array' THEN p -> 'items'
                                        ELSE jsonb_build_array(p ->> 'item_id') END) WITH ORDINALITY u(e, o)
    LEFT JOIN public.tfai_recon_item i ON i.company_id = p_company AND i.id = public.tfai_uuid(u.e)
    LEFT JOIN public.tfai_recon_run r ON r.company_id = i.company_id AND r.id = i.run_id
$fn$;

CREATE FUNCTION public.tfai_tool_line_fx_record(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v := public.tfai_user_act('line_fx_record', p);  -- R1B-REV-012: the user's decision, confirmed in the web app
  IF v IS NOT NULL THEN RETURN v; END IF;
  RETURN public.tfai_line_fx_record_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

CREATE FUNCTION public.tfai_tool_reconciliation_run(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_recon_run_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_recon_refs(text), public.tfai_recon_ledger_signed(text, bigint, bigint),
  public.tfai_recon_rows(uuid, uuid, text, text), public.tfai_recon_statements(uuid, uuid),
  public.tfai_recon_latest(uuid, uuid, date), public.tfai_recon_item_state(uuid, uuid, text),
  public.tfai_recon_taken(uuid, uuid, date), public.tfai_recon_item_json(uuid, uuid), public.tfai_recon_run_json(uuid, uuid),
  public.tfai_recon_inputs(uuid, uuid, date), public.tfai_recon_input_sha(jsonb),
  public.tfai_recon_run_do(uuid, bigint, jsonb), public.tfai_recon_resolve_do(uuid, bigint, jsonb),
  public.tfai_tool_reconciliation_run(jsonb), public.tfai_recon_fx(uuid, uuid, text, jsonb),
  public.tfai_line_fx_record_do(uuid, bigint, jsonb), public.tfai_tool_line_fx_record(jsonb),
  public.tfai_recon_material_sha(text, integer, text, jsonb, jsonb, jsonb), public.tfai_recon_run_current(uuid, uuid),
  public.tfai_decision_subject_line_fx(uuid, jsonb), public.tfai_decision_subject_recon_items(uuid, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_recon_run_do(uuid, bigint, jsonb), public.tfai_recon_resolve_do(uuid, bigint, jsonb),
  public.tfai_tool_reconciliation_run(jsonb), public.tfai_line_fx_record_do(uuid, bigint, jsonb),
  public.tfai_tool_line_fx_record(jsonb) TO tfai_app;

-- match_resolve (R0): an R0 manual match by match_id, or (WP-05 C) reconciliation items by item_id or items
CREATE OR REPLACE FUNCTION public.tfai_tool_match_resolve(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v jsonb;
  mm record;
  v_reason text := btrim(coalesce(p->>'reason', ''));
  v_evidence text := btrim(coalesce(p->>'evidence', ''));
BEGIN
  PERFORM public.tfai_require('RESOLVE_MATCH_DIFFERENCE');
  IF p ? 'item_id' OR p ? 'items' THEN  -- WP-05 C
    IF p ? 'match_id' THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'match_id')); END IF;
    v := public.tfai_user_act('match_resolve', p);  -- R1B-REV-012: the user's decision, confirmed in the web app
    IF v IS NOT NULL THEN RETURN v; END IF;
    RETURN public.tfai_recon_resolve_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
  END IF;
  SELECT * INTO mm FROM public.tfai_manual_match WHERE id = public.tfai_uuid(p->>'match_id') FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  IF mm.state <> 'UNRESOLVED' THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  IF v_reason = '' THEN RAISE EXCEPTION 'E-INPUT-REASON' USING ERRCODE = 'TFA01'; END IF;
  IF v_evidence = '' THEN RAISE EXCEPTION 'E-INPUT-EVIDENCE' USING ERRCODE = 'TFA01'; END IF;
  UPDATE public.tfai_manual_match SET state = 'RESOLVED_DIFFERENCE', resolution_reason = left(v_reason, 2000),
         resolution_evidence = left(v_evidence, 2000), resolved_by = public.tfai_ctx_user_id() WHERE id = mm.id;
  UPDATE public.tfai_txn_line SET match_state = 'RESOLVED_DIFFERENCE'
   WHERE id IN (CASE WHEN mm.left_type = 'TXN_LINE' THEN mm.left_id END,
                CASE WHEN mm.right_type = 'TXN_LINE' THEN mm.right_id END);
  UPDATE public.tfai_exception SET status = 'RESOLVED', resolved_by_id = public.tfai_ctx_user_id(),
         resolution_reason = left(v_reason, 2000), resolution_evidence = left(v_evidence, 2000)
   WHERE subject_type = 'MATCH' AND subject_id = mm.id AND status = 'OPEN';
  PERFORM public.tfai_audit('MATCH_DIFFERENCE_RESOLVED', 'match:' || mm.id, jsonb_build_object('difference_minor', mm.difference_minor));
  RETURN jsonb_build_object('match_id', mm.id, 'state', 'RESOLVED_DIFFERENCE');
END
$fn$;
RESET ROLE;

REVOKE CREATE ON SCHEMA public FROM tfai_svc;

-- ---------------------------------------------------------------------------- 3. tool catalogue
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('reconciliation_run', 'tfai_tool_reconciliation_run', 'DENY_RECON_RUN', NULL, NULL, false,
   'EDIT_DRAFT', false, false, '{account_id,month}',
   'Reconcile one bank or card account for one month (YYYY-MM) against the rows of its ledger account in the newest '
   || 'journal export: exact, reference, one-to-many, transfer and tolerance matches, then timing differences, '
   || 'bank-only and ledger-only items, each with its pass, amounts and evidence. Confirmed items carry to later runs; '
   || 'the same inputs give the same run.'),
  ('line_fx_record', 'tfai_tool_line_fx_record', 'DENY_LINE_FX_RECORD', NULL, NULL, false,
   'EDIT_DRAFT', false, false, '{line_id,txn_currency,txn_amount,functional_amount,reason,evidence}',
   'Record the foreign-currency evidence of one statement line, with a reason and where it was read: the '
   || 'transaction currency and amount of a line in the functional currency, or the functional-currency settlement '
   || 'of a line in a foreign currency. Each record is a new version; the next reconciliation run uses it.');
UPDATE public.tfai_tool SET description = description || ' Reconciliation items (item_id, or items for a batch of proposed exact, '
                     || 'reference and transfer matches) are confirmed, rejected with a reason or given a disposition with a reason; '
                     || 'decision PAIR with items and a reason pairs open bank-only and ledger-only items of one run whose totals '
                     || 'agree. Over MCP a reconciliation item decision is proposed and the user confirms it in the web app.'
 WHERE name = 'match_resolve';

INSERT INTO public.tfai_user_decision_tool (tool, subject_fn, delivered_by) VALUES  -- R1B-REV-012
  ('line_fx_record', 'tfai_decision_subject_line_fx', 'WP-05'),
  ('match_resolve', 'tfai_decision_subject_recon_items', 'WP-05');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 25;
UPDATE public.tfai_instance SET schema_head = 25;

DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
