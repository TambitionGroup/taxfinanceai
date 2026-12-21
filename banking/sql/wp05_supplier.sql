-- WP-05 increment F, K3: supplier documents (FSD 1.0 Part B §22 FU-19, CX-12; AP-001, AP-002, AP-003, AP-006, PAY-010;
-- decision TFAI-DEC-R1B-001).
--
--   supplier documents       tfai_supplier_document: one per ACTIVE extraction record of kind BILL or RECEIPT (WP-03),
--                            registered by the user once every present value of the record is usable (confirmed by the
--                            user, or validated by a bound parser): supplier, document_number, issue_date, due_date,
--                            subtotal, tax_amount, tax_code, total, line.<n>.description, line.<n>.amount,
--                            line.<n>.tax_code, payment_status (PAID, UNPAID, UNKNOWN as read) and paid_by (the payer
--                            marking: COMPANY or OWNER), the record's currency and the card digits the receipt shows
--                            (account_last4); each with its value id and locator (AP-001). Immutable: registering the
--                            same record again changes nothing
--   totals                   subtotal + tax = total, and the lines = subtotal (or total − tax): otherwise the document is
--                            MISMATCH, DOCUMENT_TOTAL_MISMATCH (HIGH) is open on its source and no proposal is made
--   duplicates (AP-002)      against documents registered earlier (same supplier and number; same supplier, currency
--                            and total with issue dates within 3 days; same file SHA-256), against open proposals that
--                            cite a source with the same SHA-256, and against an open proposal of the document's own
--                            payment line (a bill already proposed from its card line): SUSPECTED_DUPLICATE (HIGH) on the
--                            document's source, one per finding, never raised again once the user resolved it (with a
--                            reason, exception_resolve). A different supplier with the same amount and date is not one
--   classes (AP-003)         tfai_supplier_doc_class, append-only versions. Automatic: UNRESOLVED when the document reads
--                            as remuneration (PAY-010); PAID_CORPORATE_EXPENSE when a statement line of a company bank or
--                            card account pays it (same currency and amount, the supplier's name in the description,
--                            dated from 3 days before the issue date to 5 days after it, for a bill 30 days after its
--                            due date); OWNER_PAID_REIMBURSEMENT when no company line pays it and the receipt is marked
--                            paid by the owner or shows card digits of no company account; UNPAID_SUPPLIER_BILL for a
--                            bill read as unpaid; otherwise UNRESOLVED. The user sets any of the nine classes with a
--                            reason (SHAREHOLDER_PAYABLE, ASSET_ACQUISITION, PREPAYMENT, ADJUSTMENT, NO_POSTING_REQUIRED
--                            are the user's only); the user's class is kept until the user changes it
--   proposal (AP-006)        supplier_document_propose: an R0 proposal through proposal_create (never posted): the
--                            expense, asset or prepaid account (debit_account) for the amount before tax, the tax
--                            account with the document's tax code for the tax, and the credit account (the paying
--                            account's ledger account from the reconciliation rules, accounts payable or the
--                            shareholder's account) for the total; each line cites its value; the source is linked. Each
--                            account must be in the newest trial balance (WP-05 plan point 6; WP-06 moves the check to
--                            the chart of accounts): otherwise E-ACCOUNT-UNMAPPED. Refused while the document is
--                            MISMATCH, UNRESOLVED, or has an open HIGH exception on its source (E-EXC-OPEN); the answer
--                            lists the document's open exceptions
--   remuneration (PAY-010)   payroll, salary, wage, contractor, remuneration, bonus, honorarium or stipend in a
--                            document, or in an outgoing statement line given a class by a rule or by default: one
--                            UNRESOLVED_REMUNERATION (HIGH) on the source or the line. R1 has no payroll register, so
--                            each one blocks its dependants until the user classes it with a reason and resolves it
--   tools                    supplier_document_register, supplier_document_classify, supplier_document_propose,
--                            supplier_document_get
--
-- Executed by tfai_migrator; functions owned by tfai_svc. Nothing here deletes a row. Schema head 27.

-- ---------------------------------------------------------------------------- 1. tables
CREATE TABLE public.tfai_supplier_document (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL,
  seq bigint GENERATED BY DEFAULT AS IDENTITY UNIQUE,
  record_id uuid NOT NULL,
  source_id uuid NOT NULL,
  kind text NOT NULL CHECK (kind IN ('BILL', 'RECEIPT')),
  supplier text NOT NULL CHECK (length(btrim(supplier)) BETWEEN 1 AND 200),
  supplier_key text NOT NULL CHECK (supplier_key ~ '^[A-Z0-9]{1,200}$'),
  document_number text CHECK (length(document_number) BETWEEN 1 AND 40),
  number_key text CHECK (number_key ~ '^[A-Z0-9]{1,40}$'),
  issue_date date NOT NULL,
  due_date date,
  currency text NOT NULL REFERENCES public.tfai_currency (code),
  subtotal_minor bigint CHECK (subtotal_minor BETWEEN 0 AND 1000000000000000),
  tax_minor bigint CHECK (tax_minor BETWEEN 0 AND 1000000000000000),
  total_minor bigint NOT NULL CHECK (total_minor BETWEEN 1 AND 1000000000000000),
  tax_code text CHECK (length(tax_code) BETWEEN 1 AND 30),
  lines jsonb NOT NULL CHECK (jsonb_typeof(lines) = 'array'),
  payer_marking text NOT NULL CHECK (payer_marking IN ('COMPANY', 'OWNER', 'NONE')),
  payment_status text NOT NULL CHECK (payment_status IN ('PAID', 'UNPAID', 'UNKNOWN')),
  card_last4 text CHECK (card_last4 ~ '^[0-9]{4}$'),
  remuneration text[] NOT NULL DEFAULT '{}',
  totals_state text NOT NULL CHECK (totals_state IN ('AGREE', 'MISMATCH')),
  source_sha256 text NOT NULL CHECK (source_sha256 ~ '^[0-9a-f]{64}$'),
  values_sha256 text NOT NULL CHECK (values_sha256 ~ '^[0-9a-f]{64}$'),
  value_refs jsonb NOT NULL CHECK (jsonb_typeof(value_refs) = 'object'),  -- key -> {value_id, locator}
  registered_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  registered_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, id), UNIQUE (id), UNIQUE (company_id, record_id),
  FOREIGN KEY (company_id, record_id) REFERENCES public.tfai_extraction_record (company_id, id),
  FOREIGN KEY (company_id, source_id) REFERENCES public.tfai_source_record (company_id, id),
  CHECK ((document_number IS NULL) = (number_key IS NULL)),
  CHECK (due_date IS NULL OR due_date >= issue_date)
);
CREATE INDEX tfai_supplier_document_supplier ON public.tfai_supplier_document (company_id, supplier_key, issue_date);

CREATE TABLE public.tfai_supplier_doc_class (
  company_id uuid NOT NULL,
  document_id uuid NOT NULL,
  version_no integer NOT NULL CHECK (version_no >= 1),
  class text NOT NULL CHECK (class IN ('UNPAID_SUPPLIER_BILL', 'PAID_CORPORATE_EXPENSE', 'OWNER_PAID_REIMBURSEMENT',
                                       'SHAREHOLDER_PAYABLE', 'ASSET_ACQUISITION', 'PREPAYMENT', 'ADJUSTMENT',
                                       'NO_POSTING_REQUIRED', 'UNRESOLVED')),
  payer text NOT NULL CHECK (payer IN ('COMPANY', 'OWNER', 'NONE')),
  basis text NOT NULL CHECK (basis IN ('PAYMENT_LINE', 'OWNER_MARKING', 'UNPAID_BILL', 'REMUNERATION', 'NONE',
                                       'CONFIRMATION')),
  line_id uuid,
  reason text NOT NULL CHECK (length(btrim(reason)) BETWEEN 3 AND 400),
  set_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  set_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, document_id, version_no),
  FOREIGN KEY (company_id, document_id) REFERENCES public.tfai_supplier_document (company_id, id),
  FOREIGN KEY (company_id, line_id) REFERENCES public.tfai_txn_line (company_id, id),
  CHECK ((basis = 'PAYMENT_LINE') = (line_id IS NOT NULL) OR basis = 'CONFIRMATION'),
  CHECK (basis = 'CONFIRMATION' OR class IN ('UNPAID_SUPPLIER_BILL', 'PAID_CORPORATE_EXPENSE',
                                             'OWNER_PAID_REIMBURSEMENT', 'UNRESOLVED'))
);

CREATE TABLE public.tfai_supplier_doc_proposal (
  company_id uuid NOT NULL,
  proposal_id uuid NOT NULL,
  document_id uuid NOT NULL,
  class_version_no integer NOT NULL,
  created_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  created_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, proposal_id),
  FOREIGN KEY (company_id, proposal_id) REFERENCES public.tfai_proposal (company_id, id),
  FOREIGN KEY (company_id, document_id, class_version_no)
    REFERENCES public.tfai_supplier_doc_class (company_id, document_id, version_no)
);
CREATE INDEX tfai_supplier_doc_proposal_document ON public.tfai_supplier_doc_proposal (company_id, document_id);

INSERT INTO public.tfai_evidence_ref_key (key) VALUES ('document_id'), ('basis'), ('other_document_id'), ('line_id'),
  ('matched');

INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES ('tfai_supplier_document', 'BUSINESS_HISTORY', NULL),
  ('tfai_supplier_doc_class', 'BUSINESS_HISTORY', NULL), ('tfai_supplier_doc_proposal', 'BUSINESS_HISTORY', NULL);

DO $rls$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_supplier_document', 'tfai_supplier_doc_class', 'tfai_supplier_doc_proposal'] LOOP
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

-- PAY-010: the remuneration words a text holds (payments to individuals outside a payroll register)
CREATE FUNCTION public.tfai_remuneration_words(p_text text) RETURNS text[]
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(array_agg(DISTINCT m[1] ORDER BY m[1]), '{}')
    FROM regexp_matches(upper(coalesce(p_text, '')),
                        '(?:^|[^A-Z])(PAYROLL|SALARY|SALARIES|WAGES?|CONTRACTOR|REMUNERATION|BONUS|HONORARIUM|STIPEND)'
                        '(?![A-Z])', 'g') m
$fn$;

-- an exception raised once: a finding the user already resolved is not raised again
CREATE FUNCTION public.tfai_raise_once(p_company uuid, p_code text, p_risk text, p_subject_type text, p_subject uuid,
                                       p_refs jsonb) RETURNS uuid
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v_id uuid;
BEGIN
  SELECT e.id INTO v_id FROM public.tfai_exception e
   WHERE e.company_id = p_company AND e.subject_type = p_subject_type AND e.subject_id = p_subject AND e.code = p_code
     AND e.evidence_refs = p_refs
   ORDER BY e.raised_at DESC LIMIT 1;
  IF v_id IS NOT NULL THEN RETURN v_id; END IF;
  RETURN public.tfai_recon_raise(p_company, p_code, p_risk, p_subject_type, p_subject, p_refs);
END
$fn$;

-- PAY-010 for statement lines: an outgoing line given a class by a rule or by default whose description reads as
-- remuneration (a class confirmed by the user raises nothing; the open exception stays until the user resolves it)
CREATE FUNCTION public.tfai_line_class_remuneration() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  l public.tfai_txn_line;
  v_kind text;
  w text[];
BEGIN
  IF NEW.basis = 'CONFIRMATION'
     OR NEW.class IN ('TRANSFER', 'CARD_SETTLEMENT', 'REVENUE_RECEIPT', 'TAX_INSTALMENT', 'LOAN_PRINCIPAL',
                      'INVESTMENT_PURCHASE') THEN
    RETURN NULL;
  END IF;
  SELECT * INTO l FROM public.tfai_txn_line WHERE company_id = NEW.company_id AND id = NEW.line_id;
  SELECT kind INTO v_kind FROM public.tfai_account WHERE company_id = l.company_id AND id = l.account_id;
  IF NOT public.tfai_line_out(v_kind, l.effect) THEN RETURN NULL; END IF;
  w := public.tfai_remuneration_words(l.description);
  IF cardinality(w) > 0 THEN
    PERFORM public.tfai_raise_once(NEW.company_id, 'UNRESOLVED_REMUNERATION', 'HIGH', 'TXN_LINE', l.id,
                                   jsonb_build_object('matched', to_jsonb(w)));
  END IF;
  RETURN NULL;
END
$fn$;

-- a supplier name as a comparison key, and its words that a statement description may carry
CREATE FUNCTION public.tfai_supplier_key(p_text text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT nullif(left(regexp_replace(upper(coalesce(p_text, '')), '[^A-Z0-9]', '', 'g'), 200), '')
$fn$;

CREATE FUNCTION public.tfai_supplier_words(p_text text) RETURNS text[]
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(array_agg(w ORDER BY w), '{}')
    FROM regexp_split_to_table(upper(coalesce(p_text, '')), '[^A-Z0-9]+') w
   WHERE length(w) >= 3 AND w !~ '^[0-9]+$'
     AND w NOT IN ('INC', 'LTD', 'LLC', 'LLP', 'CORP', 'CORPORATION', 'COMPANY', 'THE', 'AND', 'LIMITED', 'LTEE')
$fn$;

-- the statement line of a company bank or card account that pays the document, if any: same currency and amount,
-- money out, a supplier word in the description, dated from 3 days before the issue date to 5 days after it (a bill:
-- 30 days after its due date); the receipt's card digits first, then the nearest date
CREATE FUNCTION public.tfai_supdoc_payment_line(p_company uuid, d public.tfai_supplier_document) RETURNS uuid
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT l.id FROM public.tfai_txn_line l
    JOIN public.tfai_account a ON a.company_id = l.company_id AND a.id = l.account_id
   WHERE l.company_id = p_company AND l.duplicate_of_id IS NULL AND a.kind IN ('BANK', 'CARD')
     AND l.currency = d.currency AND l.amount_minor = d.total_minor AND public.tfai_line_out(a.kind, l.effect)
     AND l.posted_on BETWEEN d.issue_date - 3
                         AND CASE WHEN d.kind = 'BILL' THEN coalesce(d.due_date, d.issue_date) + 30
                                  ELSE d.issue_date + 5 END
     AND EXISTS (SELECT 1 FROM unnest(public.tfai_supplier_words(d.supplier)) w
                  WHERE upper(l.description) ~ ('(^|[^A-Z0-9])' || w || '($|[^A-Z0-9])'))
   ORDER BY coalesce(right(a.masked_identifier, 4) = d.card_last4, false) DESC,
            abs(l.posted_on - d.issue_date), l.posted_on, l.id
   LIMIT 1
$fn$;

-- AP-003: the automatic class of a document
CREATE FUNCTION public.tfai_supdoc_auto(p_company uuid, d public.tfai_supplier_document) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_line uuid;
  v_foreign_card boolean;
BEGIN
  IF cardinality(d.remuneration) > 0 THEN
    RETURN jsonb_build_object('class', 'UNRESOLVED', 'payer', 'NONE', 'basis', 'REMUNERATION', 'line_id', NULL,
                              'reason', 'reads as remuneration: ' || array_to_string(d.remuneration, ', '));
  END IF;
  v_line := public.tfai_supdoc_payment_line(p_company, d);
  IF v_line IS NOT NULL THEN
    RETURN jsonb_build_object('class', 'PAID_CORPORATE_EXPENSE', 'payer', 'COMPANY', 'basis', 'PAYMENT_LINE',
                              'line_id', v_line, 'reason', 'paid by a statement line of a company account');
  END IF;
  v_foreign_card := d.card_last4 IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.tfai_account a WHERE a.company_id = p_company AND a.kind IN ('BANK', 'CARD')
       AND right(a.masked_identifier, 4) = d.card_last4);
  IF d.payer_marking = 'OWNER' OR v_foreign_card THEN
    RETURN jsonb_build_object('class', 'OWNER_PAID_REIMBURSEMENT', 'payer', 'OWNER', 'basis', 'OWNER_MARKING',
                              'line_id', NULL, 'reason', CASE WHEN d.payer_marking = 'OWNER'
                                THEN 'marked paid by the owner; no company line pays it'
                                ELSE 'card of no company account; no company line pays it' END);
  END IF;
  IF d.kind = 'BILL' AND d.payment_status = 'UNPAID' THEN
    RETURN jsonb_build_object('class', 'UNPAID_SUPPLIER_BILL', 'payer', 'NONE', 'basis', 'UNPAID_BILL', 'line_id', NULL,
                              'reason', 'a bill read as unpaid; no company line pays it');
  END IF;
  RETURN jsonb_build_object('class', 'UNRESOLVED', 'payer', 'NONE', 'basis', 'NONE', 'line_id', NULL,
                            'reason', 'no payment evidence and no payer marking');
END
$fn$;

CREATE FUNCTION public.tfai_supdoc_class(p_company uuid, p_doc uuid) RETURNS public.tfai_supplier_doc_class
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT * FROM public.tfai_supplier_doc_class WHERE company_id = p_company AND document_id = p_doc
   ORDER BY version_no DESC LIMIT 1
$fn$;

-- write a class version when the target differs from the current one; returns the current version
CREATE FUNCTION public.tfai_supdoc_class_write(p_company uuid, p_doc uuid, t jsonb, p_user bigint)
  RETURNS public.tfai_supplier_doc_class
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  c public.tfai_supplier_doc_class := public.tfai_supdoc_class(p_company, p_doc);
BEGIN
  IF c.version_no IS NOT NULL AND c.class = t ->> 'class' AND c.payer = t ->> 'payer' AND c.basis = t ->> 'basis'
     AND c.line_id IS NOT DISTINCT FROM public.tfai_uuid(t ->> 'line_id')
     AND (t ->> 'basis' <> 'CONFIRMATION' OR c.reason = t ->> 'reason') THEN
    RETURN c;
  END IF;
  INSERT INTO public.tfai_supplier_doc_class (company_id, document_id, version_no, class, payer, basis, line_id, reason,
                                              set_by_id, set_at)
  VALUES (p_company, p_doc, coalesce(c.version_no, 0) + 1, t ->> 'class', t ->> 'payer', t ->> 'basis',
          public.tfai_uuid(t ->> 'line_id'), t ->> 'reason', p_user, now());
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, p_user, 'USER', 'SUPPLIER_DOCUMENT_CLASSED', 'supplier_document:' || p_doc,
          jsonb_build_object('version_no', coalesce(c.version_no, 0) + 1, 'class', t ->> 'class',
                             'payer', t ->> 'payer', 'basis', t ->> 'basis'));
  RETURN public.tfai_supdoc_class(p_company, p_doc);
END
$fn$;

-- AP-002: the duplicate findings of a document, each raised once as SUSPECTED_DUPLICATE (HIGH) on its source
CREATE FUNCTION public.tfai_supdoc_duplicates(p_company uuid, d public.tfai_supplier_document) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  f jsonb := '[]'::jsonb;
  x jsonb;
  v_line uuid := public.tfai_supdoc_payment_line(p_company, d);
BEGIN
  -- documents registered earlier, of other sources, whose reading is still the active one
  SELECT f || coalesce(jsonb_agg(jsonb_build_object('basis', b.basis, 'other_document_id', b.id) ORDER BY b.seq, b.basis),
                       '[]') INTO f
    FROM (SELECT o.id, o.seq, v.basis
            FROM public.tfai_supplier_document o
            JOIN public.tfai_extraction_record r ON r.company_id = o.company_id AND r.id = o.record_id AND r.state = 'ACTIVE'
            CROSS JOIN LATERAL (VALUES
              (CASE WHEN o.supplier_key = d.supplier_key AND o.number_key = d.number_key THEN 'SAME_NUMBER' END),
              (CASE WHEN o.supplier_key = d.supplier_key AND o.currency = d.currency AND o.total_minor = d.total_minor
                         AND abs(o.issue_date - d.issue_date) <= 3 THEN 'SAME_AMOUNT_DATE' END),
              (CASE WHEN o.source_sha256 = d.source_sha256 THEN 'SAME_FILE' END)) v (basis)
           WHERE o.company_id = p_company AND o.seq < d.seq AND o.source_id <> d.source_id AND v.basis IS NOT NULL) b;
  -- open proposals (not of this document) that cite a source with the same file
  SELECT f || coalesce(jsonb_agg(DISTINCT jsonb_build_object('basis', 'SAME_FILE_PROPOSED', 'proposal_id', p.id)), '[]')
    INTO f
    FROM public.tfai_proposal p
    JOIN public.tfai_proposal_version v ON v.company_id = p.company_id AND v.proposal_id = p.id
                                       AND v.version_no = p.current_version_no
    JOIN public.tfai_source_record s ON s.company_id = p.company_id
                                    AND s.id::text IN (SELECT jsonb_array_elements_text(v.content -> 'source_ids'))
   WHERE p.company_id = p_company AND p.status NOT IN ('REJECTED', 'WITHDRAWN')
     AND p.kind IN ('EXPENSE', 'BILL', 'ASSET', 'REIMBURSEMENT') AND s.blob_sha256 = d.source_sha256
     AND NOT EXISTS (SELECT 1 FROM public.tfai_supplier_doc_proposal k
                      WHERE k.company_id = p.company_id AND k.proposal_id = p.id AND k.document_id = d.id);
  -- an open proposal of the line that pays the document (a card purchase already proposed, then its bill)
  IF v_line IS NOT NULL THEN
    SELECT f || coalesce(jsonb_agg(DISTINCT jsonb_build_object('basis', 'PAYMENT_LINE_PROPOSED', 'line_id', v_line,
                                                               'proposal_id', p.id)), '[]')
      INTO f
      FROM public.tfai_proposal p
     WHERE p.company_id = p_company AND p.status NOT IN ('REJECTED', 'WITHDRAWN')
       AND p.economic_event_id IN (
             SELECT l.economic_event_id FROM public.tfai_txn_line l
              WHERE l.company_id = p_company AND l.id = v_line AND l.economic_event_id IS NOT NULL
             UNION SELECT m.event_id FROM public.tfai_event_member m
              WHERE m.company_id = p_company AND m.member_type = 'TXN_LINE' AND m.member_id = v_line)
       AND NOT EXISTS (SELECT 1 FROM public.tfai_supplier_doc_proposal k
                        WHERE k.company_id = p.company_id AND k.proposal_id = p.id AND k.document_id = d.id);
  END IF;
  FOR x IN SELECT * FROM jsonb_array_elements(f) LOOP
    PERFORM public.tfai_raise_once(p_company, 'SUSPECTED_DUPLICATE', 'HIGH', 'SOURCE', d.source_id,
                                   jsonb_build_object('document_id', d.id) || x);
  END LOOP;
  RETURN f;
END
$fn$;

-- the accounts of the newest trial balance (WP-05 plan point 6, until WP-06's chart of accounts)
CREATE FUNCTION public.tfai_supdoc_account_known(p_company uuid, p_code text) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce((
    SELECT EXISTS (SELECT 1 FROM public.tfai_ledger_report_line ln
                    WHERE ln.company_id = r.company_id AND ln.report_id = r.id AND btrim(ln.account_code) = p_code)
      FROM public.tfai_ledger_report r WHERE r.company_id = p_company AND r.kind = 'TRIAL_BALANCE'
     ORDER BY r.as_of DESC, r.seq DESC LIMIT 1), false)
$fn$;

CREATE FUNCTION public.tfai_supdoc_json(p_company uuid, p_doc uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  d public.tfai_supplier_document;
  c public.tfai_supplier_doc_class;
BEGIN
  SELECT * INTO d FROM public.tfai_supplier_document WHERE company_id = p_company AND id = p_doc;
  c := public.tfai_supdoc_class(p_company, p_doc);
  RETURN jsonb_build_object(
    'document_id', d.id, 'record_id', d.record_id, 'source_id', d.source_id, 'kind', d.kind, 'supplier', d.supplier,
    'document_number', d.document_number, 'issue_date', d.issue_date, 'due_date', d.due_date, 'currency', d.currency,
    'subtotal', public.tfai_minor_decimal(d.subtotal_minor, d.currency),
    'tax_amount', public.tfai_minor_decimal(d.tax_minor, d.currency), 'tax_code', d.tax_code,
    'total', public.tfai_minor_decimal(d.total_minor, d.currency),
    'lines', (SELECT coalesce(jsonb_agg(jsonb_build_object('line', x ->> 'line', 'description', x ->> 'description',
                                                           'amount', public.tfai_minor_decimal((x ->> 'amount_minor')::bigint,
                                                                                               d.currency),
                                                           'tax_code', x ->> 'tax_code') ORDER BY n), '[]')
                FROM jsonb_array_elements(d.lines) WITH ORDINALITY q (x, n)),
    'payer_marking', d.payer_marking, 'payment_status', d.payment_status, 'card_last4', d.card_last4,
    'remuneration', to_jsonb(d.remuneration), 'totals_state', d.totals_state, 'values', d.value_refs,
    'registered_at', d.registered_at,
    'class', jsonb_build_object('version_no', c.version_no, 'class', c.class, 'payer', c.payer, 'basis', c.basis,
                                'line_id', c.line_id, 'reason', c.reason, 'set_at', c.set_at),
    'exceptions', (SELECT coalesce(jsonb_agg(jsonb_build_object('exception_id', e.id, 'code', e.code, 'risk', e.risk,
                                                                'status', e.status, 'refs', e.evidence_refs)
                                             ORDER BY e.raised_at, e.id), '[]')
                     FROM public.tfai_exception e
                    WHERE e.company_id = p_company AND e.status = 'OPEN' AND e.subject_type = 'SOURCE'
                      AND e.subject_id = d.source_id),
    'proposals', (SELECT coalesce(jsonb_agg(jsonb_build_object('proposal_id', p.id, 'kind', p.kind, 'status', p.status,
                                                               'class_version_no', k.class_version_no)
                                            ORDER BY k.created_at, p.id), '[]')
                    FROM public.tfai_supplier_doc_proposal k
                    JOIN public.tfai_proposal p ON p.company_id = k.company_id AND p.id = k.proposal_id
                   WHERE k.company_id = p_company AND k.document_id = d.id));
END
$fn$;

-- supplier_document_register (AP-001): a supplier document from a usable BILL or RECEIPT reading
CREATE FUNCTION public.tfai_supdoc_register_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  r public.tfai_extraction_record;
  d public.tfai_supplier_document;
  v_vals jsonb;
  v_refs jsonb;
  v_bad text;
  v_cur text;
  v_sub bigint;
  v_tax bigint;
  v_total bigint;
  v_sum bigint := 0;
  v_lines jsonb := '[]'::jsonb;
  v_n text;
  v_amt bigint;
  v_agree boolean := true;
  v_status text;
  v_payer text;
  v_text text;
  v_id uuid := gen_random_uuid();
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  SELECT * INTO r FROM public.tfai_extraction_record WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'record_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  SELECT * INTO d FROM public.tfai_supplier_document WHERE company_id = p_company AND record_id = r.id;
  IF FOUND THEN  -- registered before: unchanged
    RETURN jsonb_build_object('outcome', 'UNCHANGED') || public.tfai_supdoc_json(p_company, d.id);
  END IF;
  IF r.kind NOT IN ('BILL', 'RECEIPT') THEN
    PERFORM public.tfai_refuse('E-INPUT-KIND', jsonb_build_object('field', 'record_id'));
  END IF;
  IF r.state <> 'ACTIVE' THEN RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01'; END IF;
  SELECT coalesce(jsonb_object_agg(v.key, v.value) FILTER (WHERE v.present), '{}'::jsonb),
         coalesce(jsonb_object_agg(v.key, jsonb_build_object('value_id', v.id, 'locator', v.locator))
                    FILTER (WHERE v.present), '{}'::jsonb),
         (array_agg(v.key ORDER BY v.ord) FILTER (WHERE v.present AND NOT public.tfai_value_usable(v.id)))[1]
    INTO v_vals, v_refs, v_bad
    FROM public.tfai_extracted_value v WHERE v.company_id = p_company AND v.record_id = r.id;
  IF v_bad IS NOT NULL THEN  -- every value read must be confirmed (or validated by a bound parser) first
    PERFORM public.tfai_refuse('E-VALUE-UNCONFIRMED', jsonb_build_object('field', v_bad));
  END IF;
  FOREACH v_text IN ARRAY ARRAY['supplier', 'issue_date', 'total'] LOOP
    IF NOT v_vals ? v_text OR btrim(v_vals ->> v_text) = '' THEN
      PERFORM public.tfai_refuse('E-INPUT-MISSING', jsonb_build_object('field', v_text));
    END IF;
  END LOOP;
  IF public.tfai_supplier_key(v_vals ->> 'supplier') IS NULL THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'supplier'));
  END IF;
  v_cur := r.currency;
  v_total := public.tfai_reading_minor(v_vals ->> 'total', v_cur);
  IF v_total <= 0 THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'total')); END IF;
  IF v_vals ? 'subtotal' THEN v_sub := public.tfai_reading_minor(v_vals ->> 'subtotal', v_cur); END IF;
  IF v_vals ? 'tax_amount' THEN v_tax := public.tfai_reading_minor(v_vals ->> 'tax_amount', v_cur); END IF;
  IF v_sub < 0 OR v_tax < 0 THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', CASE WHEN v_sub < 0 THEN 'subtotal' ELSE 'tax_amount' END));
  END IF;
  IF v_vals ? 'due_date' AND (v_vals ->> 'due_date')::date < (v_vals ->> 'issue_date')::date THEN
    PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'due_date'));
  END IF;
  FOR v_n IN SELECT n FROM (SELECT DISTINCT substring(k FROM '^line\.([^.]+)\.amount$') n FROM jsonb_object_keys(v_vals) k
                             WHERE k ~ '^line\.[^.]+\.amount$') q
              ORDER BY CASE WHEN n ~ '^[0-9]{1,9}$' THEN n::int END, n LOOP
    v_amt := public.tfai_reading_minor(v_vals ->> ('line.' || v_n || '.amount'), v_cur);
    v_sum := v_sum + v_amt;
    v_lines := v_lines || jsonb_build_object('line', v_n, 'description', v_vals ->> ('line.' || v_n || '.description'),
                                             'amount_minor', v_amt, 'tax_code', v_vals ->> ('line.' || v_n || '.tax_code'));
  END LOOP;
  -- totals: subtotal + tax = total; the lines = subtotal (or total - tax)
  IF v_sub IS NOT NULL AND v_sub + coalesce(v_tax, 0) <> v_total THEN v_agree := false; END IF;
  IF jsonb_array_length(v_lines) > 0 AND v_sum <> coalesce(v_sub, v_total - coalesce(v_tax, 0)) THEN v_agree := false; END IF;
  IF v_sub IS NULL AND v_tax IS NOT NULL AND v_tax > v_total THEN v_agree := false; END IF;
  v_text := upper(btrim(coalesce(v_vals ->> 'payment_status', '')));
  v_status := CASE WHEN v_text IN ('PAID', 'PAID IN FULL', 'PAYMENT RECEIVED') THEN 'PAID'
                   WHEN v_text IN ('UNPAID', 'DUE', 'BALANCE DUE', 'AMOUNT DUE', 'OPEN', 'OUTSTANDING') THEN 'UNPAID'
                   WHEN v_text = '' AND r.kind = 'RECEIPT' THEN 'PAID'
                   ELSE 'UNKNOWN' END;
  v_text := upper(btrim(coalesce(v_vals ->> 'paid_by', '')));
  v_payer := CASE WHEN v_text IN ('OWNER', 'PERSONAL', 'SHAREHOLDER', 'PAID BY OWNER', 'OWNER PERSONALLY') THEN 'OWNER'
                  WHEN v_text IN ('COMPANY', 'CORPORATE', 'CORPORATION', 'BUSINESS') THEN 'COMPANY'
                  ELSE 'NONE' END;
  INSERT INTO public.tfai_supplier_document (
      company_id, id, record_id, source_id, kind, supplier, supplier_key, document_number, number_key, issue_date,
      due_date, currency, subtotal_minor, tax_minor, total_minor, tax_code, lines, payer_marking, payment_status,
      card_last4, remuneration, totals_state, source_sha256, values_sha256, value_refs, registered_by_id, registered_at)
  SELECT p_company, v_id, r.id, r.source_id, r.kind, btrim(v_vals ->> 'supplier'), public.tfai_supplier_key(v_vals ->> 'supplier'),
         nullif(btrim(v_vals ->> 'document_number'), ''), public.tfai_supplier_key(v_vals ->> 'document_number'),
         (v_vals ->> 'issue_date')::date, (v_vals ->> 'due_date')::date, v_cur, v_sub, v_tax, v_total,
         nullif(left(btrim(v_vals ->> 'tax_code'), 30), ''), v_lines, v_payer, v_status, r.account_last4,
         public.tfai_remuneration_words(concat_ws(' ', v_vals ->> 'supplier',
                                                  (SELECT string_agg(x ->> 'description', ' ') FROM jsonb_array_elements(v_lines) x))),
         CASE WHEN v_agree THEN 'AGREE' ELSE 'MISMATCH' END, s.blob_sha256, r.values_sha256, v_refs, p_user, now()
    FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = r.source_id;
  SELECT * INTO d FROM public.tfai_supplier_document WHERE company_id = p_company AND id = v_id;
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, p_user, 'USER', 'SUPPLIER_DOCUMENT_REGISTERED', 'supplier_document:' || v_id,
          jsonb_build_object('record_id', r.id, 'kind', r.kind, 'totals_state', d.totals_state));
  IF d.totals_state = 'MISMATCH' AND NOT EXISTS (
       SELECT 1 FROM public.tfai_exception e WHERE e.company_id = p_company AND e.status = 'OPEN'
          AND e.code = 'DOCUMENT_TOTAL_MISMATCH' AND e.subject_type = 'SOURCE' AND e.subject_id = d.source_id) THEN
    PERFORM public.tfai_raise_once(p_company, 'DOCUMENT_TOTAL_MISMATCH', 'HIGH', 'SOURCE', d.source_id,
                                   jsonb_build_object('document_id', d.id, 'record_id', r.id));
  END IF;
  IF cardinality(d.remuneration) > 0 THEN
    PERFORM public.tfai_raise_once(p_company, 'UNRESOLVED_REMUNERATION', 'HIGH', 'SOURCE', d.source_id,
                                   jsonb_build_object('document_id', d.id, 'matched', to_jsonb(d.remuneration)));
  END IF;
  PERFORM public.tfai_supdoc_class_write(p_company, d.id, public.tfai_supdoc_auto(p_company, d), p_user);
  RETURN jsonb_build_object('outcome', 'RECORDED', 'duplicates', public.tfai_supdoc_duplicates(p_company, d))
         || public.tfai_supdoc_json(p_company, d.id);
END
$fn$;

-- supplier_document_classify (AP-003): without a class, the automatic class again (kept when the user set one); with a
-- class, the user's class with a reason
CREATE FUNCTION public.tfai_supdoc_classify_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  d public.tfai_supplier_document;
  c public.tfai_supplier_doc_class;
  v_class text := p ->> 'class';
  v_payer text := p ->> 'payer';
  v_reason text := btrim(coalesce(p ->> 'reason', ''));
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  SELECT * INTO d FROM public.tfai_supplier_document WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'document_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  PERFORM pg_advisory_xact_lock(hashtext('tfai_supplier_document:' || d.id));
  c := public.tfai_supdoc_class(p_company, d.id);
  IF v_class IS NULL THEN
    IF p ? 'payer' OR p ? 'reason' THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', CASE WHEN p ? 'payer' THEN 'payer' ELSE 'reason' END));
    END IF;
    IF c.basis IS DISTINCT FROM 'CONFIRMATION' THEN
      PERFORM public.tfai_supdoc_class_write(p_company, d.id, public.tfai_supdoc_auto(p_company, d), p_user);
    END IF;
  ELSE
    IF v_class NOT IN ('UNPAID_SUPPLIER_BILL', 'PAID_CORPORATE_EXPENSE', 'OWNER_PAID_REIMBURSEMENT', 'SHAREHOLDER_PAYABLE',
                       'ASSET_ACQUISITION', 'PREPAYMENT', 'ADJUSTMENT', 'NO_POSTING_REQUIRED', 'UNRESOLVED') THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'class'));
    END IF;
    v_payer := coalesce(v_payer, CASE v_class WHEN 'PAID_CORPORATE_EXPENSE' THEN 'COMPANY'
                                              WHEN 'OWNER_PAID_REIMBURSEMENT' THEN 'OWNER'
                                              WHEN 'SHAREHOLDER_PAYABLE' THEN 'OWNER'
                                              ELSE coalesce(c.payer, 'NONE') END);
    IF v_payer NOT IN ('COMPANY', 'OWNER', 'NONE')
       OR (v_class = 'PAID_CORPORATE_EXPENSE' AND v_payer <> 'COMPANY')
       OR (v_class IN ('OWNER_PAID_REIMBURSEMENT', 'SHAREHOLDER_PAYABLE') AND v_payer <> 'OWNER') THEN
      PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'payer'));
    END IF;
    IF length(v_reason) NOT BETWEEN 3 AND 400 THEN RAISE EXCEPTION 'E-INPUT-REASON' USING ERRCODE = 'TFA01'; END IF;
    PERFORM public.tfai_supdoc_class_write(p_company, d.id, jsonb_build_object(
      'class', v_class, 'payer', v_payer, 'basis', 'CONFIRMATION',
      'line_id', CASE WHEN v_class = 'PAID_CORPORATE_EXPENSE' THEN public.tfai_supdoc_payment_line(p_company, d) END,
      'reason', v_reason), p_user);
  END IF;
  RETURN public.tfai_supdoc_json(p_company, d.id);
END
$fn$;

-- supplier_document_propose, part 1 (AP-006): the checks and the proposal input; part 2 records the link
CREATE FUNCTION public.tfai_supdoc_propose_plan_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  d public.tfai_supplier_document;
  c public.tfai_supplier_doc_class;
  l public.tfai_txn_line;
  v_kind text;
  v_debit text := btrim(coalesce(p ->> 'debit_account', ''));
  v_taxacct text := btrim(coalesce(p ->> 'tax_account', ''));
  v_credit text := btrim(coalesce(p ->> 'credit_account', ''));
  v_date date;
  v_tax bigint;
  v_event uuid;
  v_ev_kind text;
  v_open text[];
  v_lines jsonb := '[]'::jsonb;
  v_text text;
  v_acct text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  SELECT * INTO d FROM public.tfai_supplier_document WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'document_id');
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  PERFORM pg_advisory_xact_lock(hashtext('tfai_supplier_document:' || d.id));
  IF d.totals_state = 'MISMATCH' THEN  -- AP-001: a document whose total disagrees feeds no proposal
    PERFORM public.tfai_refuse('E-DOCUMENT-TOTALS', jsonb_build_object('field', 'document_id'));
  END IF;
  PERFORM public.tfai_supdoc_duplicates(p_company, d);
  SELECT array_agg(DISTINCT e.code ORDER BY e.code) INTO v_open FROM public.tfai_exception e
   WHERE e.company_id = p_company AND e.status = 'OPEN' AND e.risk IN ('HIGH', 'CRITICAL') AND e.subject_type = 'SOURCE'
     AND e.subject_id = d.source_id;
  IF v_open IS NOT NULL THEN  -- AP-002, PAY-010: no proposal while a duplicate or remuneration finding is open
    PERFORM public.tfai_refuse('E-EXC-OPEN', jsonb_build_object('field', 'document_id', 'fields', to_jsonb(v_open)));
  END IF;
  c := public.tfai_supdoc_class(p_company, d.id);
  IF c.class = 'UNRESOLVED' OR (cardinality(d.remuneration) > 0 AND c.basis <> 'CONFIRMATION') THEN
    PERFORM public.tfai_refuse('E-CLASS-UNRESOLVED', jsonb_build_object('field', 'document_id'));
  END IF;
  IF c.class = 'ADJUSTMENT' THEN  -- an adjustment changes an entry already in the ledger (WP-06 adjusting entries)
    PERFORM public.tfai_refuse('E-KIND-UNSUPPORTED', jsonb_build_object('field', 'document_id'));
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_supplier_doc_proposal k JOIN public.tfai_proposal pr
                 ON pr.company_id = k.company_id AND pr.id = k.proposal_id
              WHERE k.company_id = p_company AND k.document_id = d.id AND pr.status NOT IN ('REJECTED', 'WITHDRAWN')) THEN
    PERFORM public.tfai_refuse('E-CONFLICT', jsonb_build_object('field', 'document_id'));
  END IF;
  v_kind := CASE c.class WHEN 'PAID_CORPORATE_EXPENSE' THEN 'EXPENSE' WHEN 'PREPAYMENT' THEN 'EXPENSE'
                         WHEN 'UNPAID_SUPPLIER_BILL' THEN 'BILL' WHEN 'OWNER_PAID_REIMBURSEMENT' THEN 'REIMBURSEMENT'
                         WHEN 'SHAREHOLDER_PAYABLE' THEN 'REIMBURSEMENT' WHEN 'ASSET_ACQUISITION' THEN 'ASSET'
                         ELSE 'NO_POSTING' END;
  BEGIN
    v_date := coalesce((p ->> 'entry_date')::date, d.issue_date);
  EXCEPTION WHEN OTHERS THEN
    PERFORM public.tfai_refuse('E-INPUT-DATE', jsonb_build_object('field', 'entry_date'));
  END;
  v_tax := coalesce(d.tax_minor, 0);
  IF v_kind <> 'NO_POSTING' THEN
    IF c.line_id IS NOT NULL THEN
      SELECT * INTO l FROM public.tfai_txn_line WHERE company_id = p_company AND id = c.line_id;
    END IF;
    IF v_credit = '' AND l.id IS NOT NULL THEN  -- the paying account's ledger account (reconciliation rules)
      v_credit := coalesce((public.tfai_recon_rules_current(p_company)).ledger_accounts ->> l.account_id::text, '');
    END IF;
    FOREACH v_text IN ARRAY ARRAY['debit_account', 'tax_account', 'credit_account'] LOOP
      CONTINUE WHEN v_text = 'tax_account' AND v_tax = 0;
      v_acct := CASE v_text WHEN 'debit_account' THEN v_debit WHEN 'tax_account' THEN v_taxacct ELSE v_credit END;
      IF v_acct = '' THEN
        PERFORM public.tfai_refuse('E-INPUT-MISSING', jsonb_build_object('field', v_text));
      END IF;
      IF NOT public.tfai_supdoc_account_known(p_company, v_acct) THEN
        PERFORM public.tfai_refuse('E-ACCOUNT-UNMAPPED', jsonb_build_object('field', v_text));
      END IF;
    END LOOP;
    v_lines := jsonb_build_array(jsonb_build_object(
      'account', v_debit, 'side', 'DEBIT', 'amount', public.tfai_minor_decimal(d.total_minor - v_tax, d.currency),
      'currency', d.currency, 'tax_code', '',
      'value_id', coalesce(d.value_refs #>> '{subtotal,value_id}', d.value_refs #>> '{total,value_id}')));
    IF v_tax > 0 THEN
      v_lines := v_lines || jsonb_build_object(
        'account', v_taxacct, 'side', 'DEBIT', 'amount', public.tfai_minor_decimal(v_tax, d.currency),
        'currency', d.currency, 'tax_code', coalesce(d.tax_code, 'GST/HST'),
        'value_id', d.value_refs #>> '{tax_amount,value_id}');
    END IF;
    v_lines := v_lines || jsonb_build_object(
      'account', v_credit, 'side', 'CREDIT', 'amount', public.tfai_minor_decimal(d.total_minor, d.currency),
      'currency', d.currency, 'tax_code', '', 'value_id', d.value_refs #>> '{total,value_id}');
    -- the paying line's own event, when it is one of the proposal's kind
    IF l.id IS NOT NULL AND l.economic_event_id IS NOT NULL THEN
      SELECT kind INTO v_ev_kind FROM public.tfai_economic_event WHERE company_id = p_company AND id = l.economic_event_id;
      IF (v_kind = 'EXPENSE' AND v_ev_kind = 'EXPENSE') OR (v_kind = 'ASSET' AND v_ev_kind = 'ASSET') THEN
        v_event := l.economic_event_id;
      END IF;
    END IF;
  END IF;
  RETURN jsonb_build_object('document_id', d.id, 'class_version_no', c.version_no, 'input', jsonb_build_object(
    'kind', v_kind, 'economic_event_id', v_event, 'content', jsonb_build_object(
      'entry_date', v_date,
      'memo', left(concat_ws(' ', 'Supplier document', d.supplier, d.document_number), 500),
      'lines', v_lines, 'source_ids', jsonb_build_array(d.source_id),
      'unpaid_evidence_source_id', CASE WHEN v_kind = 'BILL' THEN d.source_id END)));
END
$fn$;

CREATE FUNCTION public.tfai_supdoc_propose_link_do(p_company uuid, p_user bigint, p_doc uuid, p_proposal uuid,
                                                   p_class_version integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM 1 FROM public.tfai_proposal WHERE company_id = p_company AND id = p_proposal AND created_by = p_user;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
  INSERT INTO public.tfai_supplier_doc_proposal (company_id, proposal_id, document_id, class_version_no, created_by_id,
                                                 created_at)
  VALUES (p_company, p_proposal, p_doc, p_class_version, p_user, now());
  INSERT INTO public.tfai_audit_event (company_id, actor_user_id, actor_kind, action, subject_ref, detail)
  VALUES (p_company, p_user, 'USER', 'SUPPLIER_DOCUMENT_PROPOSED', 'supplier_document:' || p_doc,
          jsonb_build_object('proposal_id', p_proposal, 'class_version_no', p_class_version));
  RETURN public.tfai_supdoc_json(p_company, p_doc);
END
$fn$;

-- supplier_document_get: one document, or the list of the company's documents
CREATE FUNCTION public.tfai_supdoc_get_do(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_call_guard(p_company, NULL);
  IF p ? 'document_id' THEN
    PERFORM 1 FROM public.tfai_supplier_document WHERE company_id = p_company AND id = public.tfai_uuid(p ->> 'document_id');
    IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01'; END IF;
    RETURN public.tfai_supdoc_json(p_company, public.tfai_uuid(p ->> 'document_id'));
  END IF;
  RETURN jsonb_build_object('documents', (
    SELECT coalesce(jsonb_agg(jsonb_build_object(
             'document_id', d.id, 'kind', d.kind, 'supplier', d.supplier, 'document_number', d.document_number,
             'issue_date', d.issue_date, 'currency', d.currency,
             'total', public.tfai_minor_decimal(d.total_minor, d.currency), 'totals_state', d.totals_state,
             'class', (public.tfai_supdoc_class(p_company, d.id)).class) ORDER BY d.seq DESC), '[]')
      FROM (SELECT * FROM public.tfai_supplier_document WHERE company_id = p_company ORDER BY seq DESC LIMIT 500) d));
END
$fn$;

CREATE FUNCTION public.tfai_tool_supplier_document_register(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  RETURN public.tfai_supdoc_register_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

-- R1B-REV-012: a class and payer set with the user's reason are the user's decision; classing again from the
-- statement lines on record is not
CREATE FUNCTION public.tfai_decision_subject_supdoc_class(p_company uuid, p jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('document_id', p ->> 'document_id',
    'class', (SELECT jsonb_build_object('version_no', c.version_no, 'class', c.class, 'payer', c.payer, 'basis', c.basis)
                FROM public.tfai_supplier_doc_class c WHERE c.company_id = p_company
                 AND c.document_id = public.tfai_uuid(p ->> 'document_id') ORDER BY c.version_no DESC LIMIT 1))
$fn$;

CREATE FUNCTION public.tfai_tool_supplier_document_classify(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  IF p ? 'class' THEN  -- R1B-REV-012
    v := public.tfai_user_act('supplier_document_classify', p);
    IF v IS NOT NULL THEN RETURN v; END IF;
  END IF;
  RETURN public.tfai_supdoc_classify_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p);
END
$fn$;

-- the proposal itself is made by R0 proposal_create, as the caller (its checks, its row security, its audit)
CREATE FUNCTION public.tfai_tool_supplier_document_propose(p jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cid uuid := public.tfai_ctx_company_id();
  v_plan jsonb;
  v_prop jsonb;
BEGIN
  PERFORM public.tfai_require('EDIT_DRAFT');
  v_plan := public.tfai_supdoc_propose_plan_do(v_cid, public.tfai_ctx_user_id(), p);
  v_prop := public.tfai_tool_proposal_create(v_plan -> 'input');
  RETURN jsonb_build_object('proposal', v_prop)
         || public.tfai_supdoc_propose_link_do(v_cid, public.tfai_ctx_user_id(), public.tfai_uuid(v_plan ->> 'document_id'),
                                               public.tfai_uuid(v_prop ->> 'proposal_id'),
                                               (v_plan ->> 'class_version_no')::integer);
END
$fn$;

CREATE FUNCTION public.tfai_tool_supplier_document_get(p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM public.tfai_require('IMPORT_SOURCES');
  RETURN public.tfai_supdoc_get_do(public.tfai_ctx_company_id(), p);
END
$fn$;

REVOKE ALL ON FUNCTION public.tfai_remuneration_words(text),
  public.tfai_raise_once(uuid, text, text, text, uuid, jsonb), public.tfai_line_class_remuneration(),
  public.tfai_supplier_key(text), public.tfai_supplier_words(text),
  public.tfai_supdoc_payment_line(uuid, public.tfai_supplier_document),
  public.tfai_supdoc_auto(uuid, public.tfai_supplier_document), public.tfai_supdoc_class(uuid, uuid),
  public.tfai_supdoc_class_write(uuid, uuid, jsonb, bigint),
  public.tfai_supdoc_duplicates(uuid, public.tfai_supplier_document), public.tfai_supdoc_account_known(uuid, text),
  public.tfai_supdoc_json(uuid, uuid), public.tfai_supdoc_register_do(uuid, bigint, jsonb),
  public.tfai_supdoc_classify_do(uuid, bigint, jsonb), public.tfai_supdoc_propose_plan_do(uuid, bigint, jsonb),
  public.tfai_supdoc_propose_link_do(uuid, bigint, uuid, uuid, integer), public.tfai_supdoc_get_do(uuid, jsonb),
  public.tfai_tool_supplier_document_register(jsonb), public.tfai_tool_supplier_document_classify(jsonb),
  public.tfai_tool_supplier_document_propose(jsonb), public.tfai_tool_supplier_document_get(jsonb),
  public.tfai_decision_subject_supdoc_class(uuid, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.tfai_supdoc_register_do(uuid, bigint, jsonb),
  public.tfai_supdoc_classify_do(uuid, bigint, jsonb), public.tfai_supdoc_propose_plan_do(uuid, bigint, jsonb),
  public.tfai_supdoc_propose_link_do(uuid, bigint, uuid, uuid, integer), public.tfai_supdoc_get_do(uuid, jsonb),
  public.tfai_tool_supplier_document_register(jsonb), public.tfai_tool_supplier_document_classify(jsonb),
  public.tfai_tool_supplier_document_propose(jsonb), public.tfai_tool_supplier_document_get(jsonb) TO tfai_app;
GRANT EXECUTE ON FUNCTION public.tfai_line_class_remuneration() TO tfai_migrator;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

CREATE TRIGGER tfai_line_class_remuneration AFTER INSERT ON public.tfai_line_class
  FOR EACH ROW EXECUTE FUNCTION public.tfai_line_class_remuneration();

-- ---------------------------------------------------------------------------- 3. tool catalogue
INSERT INTO public.tfai_tool (name, fn, deny_action, subject_prefix, subject_key, read_only, action, locks_company,
                              quarantine_allowed, params, description) VALUES
  ('supplier_document_register', 'tfai_tool_supplier_document_register', 'DENY_SUPPLIER_DOC_REGISTER', NULL, NULL,
   false, 'EDIT_DRAFT', false, false, '{record_id}',
   'Register a supplier bill or receipt from its reading, once the user confirmed every value: supplier, number, '
   || 'dates, lines, taxes, total, currency, payer marking and settlement status, each with its locator. The totals '
   || 'are checked, earlier documents and proposals are searched for duplicates and the document is classed.'),
  ('supplier_document_classify', 'tfai_tool_supplier_document_classify', 'DENY_SUPPLIER_DOC_CLASSIFY', NULL, NULL,
   false, 'EDIT_DRAFT', false, false, '{document_id,class,payer,reason}',
   'Class a supplier document again from the statement lines now on record, or set its class (one of the nine '
   || 'classes) and payer with the user''s reason.'),
  ('supplier_document_propose', 'tfai_tool_supplier_document_propose', 'DENY_SUPPLIER_DOC_PROPOSE', NULL, NULL,
   false, 'EDIT_DRAFT', false, false, '{document_id,debit_account,tax_account,credit_account,entry_date}',
   'Draft the proposal of a classed supplier document with accounts of the newest trial balance, the tax code and '
   || 'amounts and the source link; it then goes through validation and the Owner''s approval like every proposal. '
   || 'Nothing is entered in the ledger.'),
  ('supplier_document_get', 'tfai_tool_supplier_document_get', 'DENY_SUPPLIER_DOC_READ', NULL, NULL, true,
   'IMPORT_SOURCES', false, true, '{document_id}',
   'A supplier document with its values, class history head, open exceptions and proposals; without document_id, '
   || 'the list of the company''s supplier documents.');

INSERT INTO public.tfai_user_decision_tool (tool, subject_fn, delivered_by) VALUES  -- R1B-REV-012
  ('supplier_document_classify', 'tfai_decision_subject_supdoc_class', 'WP-05');

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 27;
UPDATE public.tfai_instance SET schema_head = 27;

DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN
    RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v;
  END IF;
END
$cls$;
