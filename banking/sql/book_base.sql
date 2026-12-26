-- Step 3 of the next version (TFAI-DEC-NEXT-002; TFAI-NVR-002 OD-161; requirements R-073, R-074, R-098 to R-104, R-107, R-178, R-180, R-196, R-197): the data structure of
-- the ledger. The books of one fiscal year come from one source, the outside ledger (WAVE) or entries kept here (OWN). Schema head 63.
--
--   tfai_book                    one row per fiscal year: where its books come from
--   tfai_chart_account(_version) the accounts, one of five groups each, with the CRA code; every state it had is kept
--   tfai_account_match           which account a name of the outside ledger belongs to
--   tfai_entry, _line, _source   an own entry, version by version; its lines; the evidence it was made from
--   tfai_payment_link            which part of a payment, credit note, refund or write-off belongs to which entry
--   tfai_txn_line_version        what a statement line said before it was corrected
--   tfai_line_confirmation       a person confirmed lines of statements; a line counts from then on
--   tfai_adjustment_place        a person decided whether a report of the ledger contains an entry of the CPA
--
-- Nothing here writes to an outside ledger, and nothing is changed in place: an entry, a match and a confirmation get a new version.
-- Executed by tfai_migrator; functions owned by tfai_svc.

-- ---------------------------------------------------------------------------- 1. tables
CREATE TABLE public.tfai_book (
  company_id uuid NOT NULL,
  period_id uuid NOT NULL,
  source text NOT NULL DEFAULT 'WAVE' CHECK (source IN ('WAVE', 'OWN')),
  reason text CHECK (length(reason) BETWEEN 3 AND 400),
  set_by_id bigint REFERENCES public.auth_user (id),
  set_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, period_id),
  FOREIGN KEY (company_id, period_id) REFERENCES public.tfai_fiscal_period (company_id, id),
  CHECK (source = 'WAVE' OR (set_by_id IS NOT NULL AND reason IS NOT NULL))
);
CREATE TABLE public.tfai_chart_account (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  name text NOT NULL CHECK (name = btrim(name) AND length(name) BETWEEN 1 AND 120),
  names jsonb NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(names) = 'object' AND names - ARRAY['zh-Hans', 'zh-Hant'] = '{}'::jsonb),
  grp text NOT NULL CHECK (grp IN ('ASSET', 'LIABILITY', 'EQUITY', 'INCOME', 'EXPENSE')),
  gifi_code text CHECK (gifi_code ~ '^[0-9]{4}$'),
  gifi_version text CHECK (gifi_version ~ '^[A-Za-z0-9][A-Za-z0-9 ._:-]{0,39}$'),
  parent_id uuid,
  currency text NOT NULL REFERENCES public.tfai_currency (code),
  special text CHECK (special IN ('BANK', 'CARD', 'CASH', 'PERSON', 'RECEIVABLE', 'PAYABLE', 'TAX', 'CLARIFY', 'RETAINED')),
  bank_account_id uuid,
  state text NOT NULL DEFAULT 'ACTIVE' CHECK (state IN ('ACTIVE', 'ARCHIVED')),
  origin text NOT NULL CHECK (origin IN ('STANDARD', 'LEDGER', 'PERSON')),
  version_no integer NOT NULL DEFAULT 1 CHECK (version_no > 0),
  reason text CHECK (length(reason) BETWEEN 3 AND 400),
  changed_by_id bigint REFERENCES public.auth_user (id),
  changed_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, id), UNIQUE (id),
  FOREIGN KEY (company_id, parent_id) REFERENCES public.tfai_chart_account (company_id, id),
  FOREIGN KEY (company_id, bank_account_id) REFERENCES public.tfai_account (company_id, id),
  CHECK (parent_id IS DISTINCT FROM id),
  CHECK ((gifi_code IS NULL) = (gifi_version IS NULL)),
  CHECK (bank_account_id IS NULL OR special IN ('BANK', 'CARD')),
  CHECK (origin <> 'PERSON' OR changed_by_id IS NOT NULL),
  CHECK (version_no = 1 OR reason IS NOT NULL)
);
CREATE UNIQUE INDEX tfai_chart_account_name ON public.tfai_chart_account (company_id, lower(name)) WHERE state = 'ACTIVE';
CREATE UNIQUE INDEX tfai_chart_account_bank ON public.tfai_chart_account (company_id, bank_account_id) WHERE state = 'ACTIVE';
CREATE UNIQUE INDEX tfai_chart_account_one ON public.tfai_chart_account (company_id, special) WHERE state = 'ACTIVE' AND special IN ('CLARIFY', 'RETAINED');
CREATE TABLE public.tfai_chart_account_version (
  company_id uuid NOT NULL,
  account_id uuid NOT NULL,
  version_no integer NOT NULL,
  content jsonb NOT NULL CHECK (jsonb_typeof(content) = 'object'),
  reason text,
  changed_by_id bigint,
  changed_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, account_id, version_no),
  FOREIGN KEY (company_id, account_id) REFERENCES public.tfai_chart_account (company_id, id)
);
CREATE TABLE public.tfai_account_match (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  source_key text NOT NULL CHECK (source_key = lower(btrim(source_key)) AND length(source_key) BETWEEN 1 AND 120),
  version_no integer NOT NULL CHECK (version_no > 0),
  source_name text NOT NULL CHECK (length(source_name) BETWEEN 1 AND 120),
  account_id uuid NOT NULL,
  basis text NOT NULL CHECK (basis IN ('LEDGER', 'PERSON')),
  reason text CHECK (length(reason) BETWEEN 3 AND 400),
  set_by_id bigint REFERENCES public.auth_user (id),
  set_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, source_key, version_no),
  FOREIGN KEY (company_id, account_id) REFERENCES public.tfai_chart_account (company_id, id),
  CHECK (basis = 'LEDGER' OR (set_by_id IS NOT NULL AND reason IS NOT NULL))
);
CREATE TABLE public.tfai_entry (
  company_id uuid NOT NULL,
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  entry_no bigint NOT NULL CHECK (entry_no > 0),
  version_no integer NOT NULL CHECK (version_no > 0),
  period_id uuid NOT NULL,
  entry_date date NOT NULL,
  kind text NOT NULL CHECK (kind IN ('INVOICE', 'BILL', 'PAYMENT', 'CREDIT_NOTE', 'REFUND', 'WRITE_OFF', 'EXCHANGE', 'CLARIFY', 'PAYROLL', 'COST', 'TRANSFER', 'OPENING', 'JOURNAL')),
  state text NOT NULL CHECK (state IN ('POSTED', 'VOID')),
  origin text NOT NULL CHECK (origin IN ('PERSON', 'PROGRAM')),
  description text NOT NULL CHECK (length(description) <= 400),
  reason text CHECK (length(reason) BETWEEN 3 AND 400),
  line_count integer NOT NULL CHECK (line_count BETWEEN 2 AND 200),
  total_minor bigint NOT NULL CHECK (total_minor BETWEEN 1 AND 1000000000000000),
  recorded_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  recorded_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, id), UNIQUE (id), UNIQUE (company_id, entry_no, version_no),
  FOREIGN KEY (company_id, period_id) REFERENCES public.tfai_book (company_id, period_id),
  CHECK (version_no = 1 OR reason IS NOT NULL),
  CHECK (version_no > 1 OR state = 'POSTED')
);
CREATE INDEX tfai_entry_period ON public.tfai_entry (company_id, period_id);
CREATE TABLE public.tfai_entry_line (
  company_id uuid NOT NULL,
  entry_id uuid NOT NULL,
  line_no integer NOT NULL CHECK (line_no BETWEEN 1 AND 200),
  account_id uuid NOT NULL,
  debit_minor bigint NOT NULL DEFAULT 0 CHECK (debit_minor BETWEEN 0 AND 1000000000000000),
  credit_minor bigint NOT NULL DEFAULT 0 CHECK (credit_minor BETWEEN 0 AND 1000000000000000),
  foreign_minor bigint CHECK (foreign_minor > 0),
  currency text REFERENCES public.tfai_currency (code),
  rate numeric(18, 8) CHECK (rate > 0),
  rate_source text CHECK (rate_source IN ('OWN', 'STATEMENT', 'BANK_OF_CANADA')),
  tax_code text CHECK (tax_code ~ '^[A-Z][A-Z0-9_]{0,19}$'),
  party text CHECK (length(party) BETWEEN 1 AND 200),
  note text CHECK (length(note) BETWEEN 1 AND 400),
  tag text CHECK (length(tag) BETWEEN 1 AND 60),
  PRIMARY KEY (company_id, entry_id, line_no),
  FOREIGN KEY (company_id, entry_id) REFERENCES public.tfai_entry (company_id, id),
  FOREIGN KEY (company_id, account_id) REFERENCES public.tfai_chart_account (company_id, id),
  CHECK ((debit_minor > 0) <> (credit_minor > 0)),
  CHECK (num_nulls(foreign_minor, currency, rate, rate_source) IN (0, 4)),
  CHECK (currency IS DISTINCT FROM 'CAD')
);
CREATE INDEX tfai_entry_line_account ON public.tfai_entry_line (company_id, account_id);
CREATE TABLE public.tfai_entry_source (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  event text NOT NULL CHECK (event IN ('BANK', 'INVOICE', 'BILL', 'PAYMENT', 'CREDIT_NOTE', 'REFUND', 'WRITE_OFF', 'EXCHANGE', 'PAYROLL', 'COST', 'TRANSFER')),
  source_kind text NOT NULL CHECK (source_kind IN ('STATEMENT_LINE', 'SUPPLIER_DOCUMENT', 'CUSTOMER_INVOICE', 'PAY_PERIOD', 'TIMESHEET', 'SOURCE_FILE', 'ENTRY')),
  source_id text NOT NULL CHECK (length(source_id) BETWEEN 1 AND 60),
  entry_no bigint NOT NULL,
  first_entry_id uuid NOT NULL,
  line_no integer,
  linked_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, event, source_kind, source_id),  -- one paper gives one entry for one event
  CHECK ((source_kind = 'STATEMENT_LINE') = (event = 'BANK')),  -- a statement line moves the bank once, whatever it turns out to be for
  FOREIGN KEY (company_id, first_entry_id) REFERENCES public.tfai_entry (company_id, id)
);
CREATE INDEX tfai_entry_source_entry ON public.tfai_entry_source (company_id, entry_no);
CREATE INDEX tfai_entry_source_paper ON public.tfai_entry_source (company_id, source_kind, source_id);
CREATE TABLE public.tfai_payment_link (
  company_id uuid NOT NULL,
  entry_id uuid NOT NULL,
  link_no integer NOT NULL CHECK (link_no BETWEEN 1 AND 200),
  target_no bigint NOT NULL,
  amount_minor bigint NOT NULL CHECK (amount_minor BETWEEN 1 AND 1000000000000000),
  link_date date NOT NULL,
  PRIMARY KEY (company_id, entry_id, link_no), UNIQUE (company_id, entry_id, target_no),
  FOREIGN KEY (company_id, entry_id) REFERENCES public.tfai_entry (company_id, id)
);
CREATE INDEX tfai_payment_link_target ON public.tfai_payment_link (company_id, target_no);

-- the version of a statement line: 1 is what was read; a correction by a person makes the next one and keeps the one before
ALTER TABLE public.tfai_txn_line ADD COLUMN version_no integer NOT NULL DEFAULT 1 CHECK (version_no > 0);
-- a ledger report over closed and open years is taken for its open days; what was not taken, and the days the file itself covers, stand here (R-074)
ALTER TABLE public.tfai_ledger_report ADD COLUMN left_out jsonb CHECK (left_out IS NULL OR jsonb_typeof(left_out) = 'object');
CREATE TABLE public.tfai_txn_line_version (
  company_id uuid NOT NULL,
  line_id uuid NOT NULL,
  version_no integer NOT NULL CHECK (version_no > 0),
  content jsonb NOT NULL CHECK (jsonb_typeof(content) = 'object'),
  replaced_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  replaced_at timestamptz NOT NULL,
  reason text NOT NULL CHECK (length(reason) BETWEEN 3 AND 400),
  PRIMARY KEY (company_id, line_id, version_no),
  FOREIGN KEY (company_id, line_id) REFERENCES public.tfai_txn_line (company_id, id)
);
CREATE TABLE public.tfai_line_confirmation (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  basis text NOT NULL CHECK (basis IN ('PERSON', 'CLASS', 'BEFORE')),  -- PERSON: the press for the lines shown; CLASS: a person said what the line is for; BEFORE: accepted before the confirmation was introduced
  statements integer NOT NULL CHECK (statements >= 1),
  lines integer NOT NULL CHECK (lines >= 1),
  shown jsonb NOT NULL CHECK (jsonb_typeof(shown) = 'array'),  -- per account: lines, sum in, sum out, as they were shown
  confirmed_by_id bigint REFERENCES public.auth_user (id),
  confirmed_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, id), UNIQUE (id),
  CHECK ((basis = 'BEFORE') = (confirmed_by_id IS NULL))
);
CREATE TABLE public.tfai_line_confirmation_item (
  company_id uuid NOT NULL,
  line_id uuid NOT NULL,
  line_version integer NOT NULL,
  confirmation_id uuid NOT NULL,
  class text NOT NULL,  -- what the line was for when it was confirmed; UNRESOLVED stays "To be clarified"
  class_version integer NOT NULL,
  PRIMARY KEY (company_id, line_id, line_version),  -- a version of a line is confirmed once, however often the button is pressed
  FOREIGN KEY (company_id, line_id) REFERENCES public.tfai_txn_line (company_id, id),
  FOREIGN KEY (company_id, confirmation_id) REFERENCES public.tfai_line_confirmation (company_id, id)
);
CREATE INDEX tfai_line_confirmation_item_head ON public.tfai_line_confirmation_item (company_id, confirmation_id);
CREATE TABLE public.tfai_adjustment_place (
  company_id uuid NOT NULL,
  adjustment_id uuid NOT NULL,
  version_no integer NOT NULL CHECK (version_no > 0),  -- the newest answer about a kind of report counts
  report_id uuid NOT NULL,
  last_report_id uuid NOT NULL,  -- the newest report on file when the person answered: the answer covers everything up to it
  place text NOT NULL CHECK (place IN ('IN_LEDGER', 'NOT_IN_LEDGER')),
  reason text NOT NULL CHECK (length(reason) BETWEEN 3 AND 400),
  set_by_id bigint NOT NULL REFERENCES public.auth_user (id),
  set_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, adjustment_id, version_no),
  FOREIGN KEY (company_id, adjustment_id) REFERENCES public.tfai_cpa_adjustment (company_id, id),
  FOREIGN KEY (company_id, report_id) REFERENCES public.tfai_ledger_report (company_id, id),
  FOREIGN KEY (company_id, last_report_id) REFERENCES public.tfai_ledger_report (company_id, id)
);

DO $rls$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_book', 'tfai_chart_account', 'tfai_chart_account_version', 'tfai_account_match', 'tfai_entry', 'tfai_entry_line', 'tfai_entry_source', 'tfai_payment_link',
                           'tfai_txn_line_version', 'tfai_line_confirmation', 'tfai_line_confirmation_item', 'tfai_adjustment_place'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO tfai_svc USING (true) WITH CHECK (true)', t || '_svc_all', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
    EXECUTE format('GRANT SELECT, INSERT ON public.%I TO tfai_svc', t);
    EXECUTE format('GRANT DELETE ON public.%I TO tfai_bk_owner', t);  -- FU-33 (b) step 6: the reset only
    INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES (t, 'BUSINESS_HISTORY', NULL);
  END LOOP;
END
$rls$;
GRANT UPDATE (source, reason, set_by_id, set_at) ON public.tfai_book TO tfai_svc;
GRANT UPDATE (name, names, grp, gifi_code, gifi_version, parent_id, special, bank_account_id, state, version_no, reason, changed_by_id, changed_at) ON public.tfai_chart_account TO tfai_svc;
-- a correction of a line that was read wrongly, with the balance of its statement worked out again
CREATE POLICY tfai_txn_line_svc_update ON public.tfai_txn_line FOR UPDATE TO tfai_svc USING (true) WITH CHECK (true);
GRANT UPDATE (posted_on, effect, amount_minor, description, external_ref, version_no) ON public.tfai_txn_line TO tfai_svc;
CREATE POLICY tfai_statement_svc_update ON public.tfai_statement FOR UPDATE TO tfai_svc USING (true) WITH CHECK (true);
GRANT UPDATE (computed_closing_minor, balance_state) ON public.tfai_statement TO tfai_svc;

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------------------- 2. what the tables refuse, whoever writes
CREATE FUNCTION public.tfai_book_no_change() RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
END
$fn$;

-- every fiscal year has its book; the books of a year that exists come from the outside ledger until a person says otherwise
CREATE FUNCTION public.tfai_book_open() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  INSERT INTO public.tfai_book (company_id, period_id, source, set_at) VALUES (NEW.company_id, NEW.id, 'WAVE', public.tfai_clock()) ON CONFLICT DO NOTHING;
  RETURN NULL;
END
$fn$;

-- one source per year: it changes only while the year holds nothing of the source it leaves
CREATE FUNCTION public.tfai_book_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  per public.tfai_fiscal_period;
BEGIN
  IF NEW.source = OLD.source THEN RETURN NEW; END IF;
  SELECT * INTO per FROM public.tfai_fiscal_period f WHERE f.company_id = NEW.company_id AND f.id = NEW.period_id;
  IF public.tfai_year_locked(NEW.company_id, per.end_date) IS NOT NULL THEN
    RAISE EXCEPTION 'E-YEAR-LOCKED' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('period_end', per.end_date)::text;
  END IF;
  IF OLD.source = 'OWN' AND EXISTS (SELECT 1 FROM public.tfai_entry e WHERE e.company_id = NEW.company_id AND e.period_id = NEW.period_id)
     OR OLD.source = 'WAVE' AND EXISTS (SELECT 1 FROM public.tfai_ledger_report r WHERE r.company_id = NEW.company_id AND r.kind IN ('TRIAL_BALANCE', 'GL_DETAIL')
                                           AND daterange(coalesce(r.coverage_from, r.as_of), coalesce(r.coverage_to, r.as_of), '[]') && daterange(per.start_date, per.end_date, '[]')) THEN
    RAISE EXCEPTION 'E-BOOK-SOURCE' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('reason', 'YEAR_HAS_ROWS')::text;
  END IF;
  RETURN NEW;
END
$fn$;

-- a report of the outside ledger never enters a year whose books are kept here
CREATE FUNCTION public.tfai_book_report_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_source text;
BEGIN
  IF NEW.kind NOT IN ('TRIAL_BALANCE', 'GL_DETAIL') THEN RETURN NEW; END IF;
  FOR v_source IN SELECT b.source FROM public.tfai_book b JOIN public.tfai_fiscal_period f ON f.company_id = b.company_id AND f.id = b.period_id AND f.status <> 'WITHDRAWN'
        WHERE b.company_id = NEW.company_id AND daterange(coalesce(NEW.coverage_from, NEW.as_of), coalesce(NEW.coverage_to, NEW.as_of), '[]') && daterange(f.start_date, f.end_date, '[]')
        ORDER BY b.period_id FOR SHARE OF b LOOP
    IF v_source = 'OWN' THEN RAISE EXCEPTION 'E-BOOK-SOURCE' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('reason', 'OWN_BOOKS')::text; END IF;
  END LOOP;
  RETURN NEW;
END
$fn$;

-- an account changes only as a new version, with person and reason; what belongs to a used account stays what it was
CREATE FUNCTION public.tfai_chart_account_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_up uuid := NEW.parent_id;
  n int := 0;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF NEW.version_no <> OLD.version_no + 1 OR NEW.reason IS NULL OR (NEW.id, NEW.company_id, NEW.currency, NEW.origin) IS DISTINCT FROM (OLD.id, OLD.company_id, OLD.currency, OLD.origin) THEN
      RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
    END IF;
    IF NEW.grp <> OLD.grp AND EXISTS (SELECT 1 FROM public.tfai_entry_line l WHERE l.company_id = NEW.company_id AND l.account_id = NEW.id) THEN
      RAISE EXCEPTION 'E-ACCOUNT-USED' USING ERRCODE = 'TFA01', DETAIL = '{"field": "group"}';
    END IF;
  END IF;
  WHILE v_up IS NOT NULL LOOP  -- the account above is of the same group and never the account itself
    n := n + 1;
    IF v_up = NEW.id OR n > 5 OR NOT EXISTS (SELECT 1 FROM public.tfai_chart_account a WHERE a.company_id = NEW.company_id AND a.id = v_up AND a.grp = NEW.grp) THEN
      RAISE EXCEPTION 'E-INPUT' USING ERRCODE = 'TFA01', DETAIL = '{"field": "parent_id"}';
    END IF;
    SELECT a.parent_id INTO v_up FROM public.tfai_chart_account a WHERE a.company_id = NEW.company_id AND a.id = v_up;
  END LOOP;
  RETURN NEW;
END
$fn$;
CREATE FUNCTION public.tfai_chart_account_keep() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  INSERT INTO public.tfai_chart_account_version (company_id, account_id, version_no, content, reason, changed_by_id, changed_at)
  VALUES (NEW.company_id, NEW.id, NEW.version_no, jsonb_strip_nulls(to_jsonb(NEW) - ARRAY['company_id', 'id', 'version_no', 'reason', 'changed_by_id', 'changed_at']), NEW.reason, NEW.changed_by_id, NEW.changed_at);
  RETURN NULL;
END
$fn$;

-- an entry lies inside its year, in books that are kept here, and its versions follow one another; a closed year takes none (tfai_year_lock_row)
CREATE FUNCTION public.tfai_entry_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  o public.tfai_entry;
  v_end date;
BEGIN
  PERFORM 1 FROM public.tfai_fiscal_period f WHERE f.company_id = NEW.company_id AND f.id = NEW.period_id AND f.status <> 'WITHDRAWN' AND NEW.entry_date BETWEEN f.start_date AND f.end_date;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-PERIOD-NONE' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('field', 'entry_date')::text; END IF;
  PERFORM 1 FROM public.tfai_book b WHERE b.company_id = NEW.company_id AND b.period_id = NEW.period_id AND b.source = 'OWN' FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-BOOK-SOURCE' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('reason', 'NOT_OWN_BOOKS')::text; END IF;
  SELECT * INTO o FROM public.tfai_entry e WHERE e.company_id = NEW.company_id AND e.entry_no = NEW.entry_no ORDER BY e.version_no DESC LIMIT 1;
  IF NEW.version_no <> coalesce(o.version_no, 0) + 1 OR (o.id IS NOT NULL AND o.kind NOT IN (NEW.kind, 'CLARIFY')) THEN
    RAISE EXCEPTION 'E-STATE-TRANSITION' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('version_no', coalesce(o.version_no, 0))::text;
  END IF;
  -- the year the entry leaves is asked too: moving an entry out of a closed year changes that year
  v_end := public.tfai_year_locked(NEW.company_id, o.entry_date);
  IF v_end IS NOT NULL THEN
    RAISE EXCEPTION 'E-YEAR-LOCKED' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('period_end', v_end)::text;
  END IF;
  RETURN NEW;
END
$fn$;

-- the whole entry, looked at when the transaction ends: as many lines as it says, debits equal credits, the links not above what is there
CREATE FUNCTION public.tfai_entry_whole() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_entry uuid := CASE TG_TABLE_NAME WHEN 'tfai_entry' THEN (to_jsonb(NEW) ->> 'id')::uuid ELSE (to_jsonb(NEW) ->> 'entry_id')::uuid END;
  e public.tfai_entry;
  v_n int;
  v_dr numeric;
  v_cr numeric;
  t record;
BEGIN
  SELECT * INTO e FROM public.tfai_entry x WHERE x.company_id = NEW.company_id AND x.id = v_entry;
  SELECT count(*), coalesce(sum(l.debit_minor), 0), coalesce(sum(l.credit_minor), 0) INTO v_n, v_dr, v_cr FROM public.tfai_entry_line l WHERE l.company_id = e.company_id AND l.entry_id = e.id;
  IF v_n <> e.line_count OR v_dr <> v_cr OR v_dr <> e.total_minor THEN
    RAISE EXCEPTION 'E-ENTRY-UNBALANCED' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('reason', CASE WHEN v_dr <> v_cr THEN 'DEBIT_CREDIT' ELSE 'LINES' END)::text;
  END IF;
  -- this entry as the one that closes something, and as the one that is closed
  FOR t IN SELECT k.target_no FROM public.tfai_payment_link k WHERE k.company_id = e.company_id AND k.entry_id = e.id
           UNION SELECT e.entry_no WHERE EXISTS (SELECT 1 FROM public.tfai_payment_link k WHERE k.company_id = e.company_id AND k.target_no = e.entry_no) LOOP
    IF public.tfai_entry_open(e.company_id, t.target_no, 'infinity') IS NULL OR public.tfai_entry_open(e.company_id, t.target_no, 'infinity') < 0 THEN
      RAISE EXCEPTION 'E-LINK-AMOUNT' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('field', 'links')::text;
    END IF;
  END LOOP;
  SELECT coalesce(sum(k.amount_minor), 0) INTO v_dr FROM public.tfai_payment_link k WHERE k.company_id = e.company_id AND k.entry_id = e.id;
  IF v_dr > e.total_minor THEN RAISE EXCEPTION 'E-LINK-AMOUNT' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('field', 'links')::text; END IF;
  RETURN NULL;
END
$fn$;

-- a line never goes to an archived account, and nothing is added to an entry of an earlier transaction
CREATE FUNCTION public.tfai_entry_line_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM 1 FROM public.tfai_chart_account a WHERE a.company_id = NEW.company_id AND a.id = NEW.account_id AND a.state = 'ACTIVE' FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-ACCOUNT-ARCHIVED' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('row', NEW.line_no)::text; END IF;
  RETURN NEW;
END
$fn$;

-- the evidence is there, belongs to the company, and a statement line counts only when a person confirmed it
CREATE FUNCTION public.tfai_entry_source_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_id uuid := public.tfai_uuid(NEW.source_id);
BEGIN
  CASE NEW.source_kind
    WHEN 'STATEMENT_LINE' THEN
      PERFORM 1 FROM public.tfai_txn_line t WHERE t.company_id = NEW.company_id AND t.id = v_id;
      IF FOUND AND NOT public.tfai_line_counts(NEW.company_id, v_id) THEN
        RAISE EXCEPTION 'E-LINE-UNCONFIRMED' USING ERRCODE = 'TFA01', DETAIL = '{"field": "sources"}';
      END IF;
    WHEN 'SUPPLIER_DOCUMENT' THEN PERFORM 1 FROM public.tfai_supplier_document d WHERE d.company_id = NEW.company_id AND d.id = v_id;
    WHEN 'CUSTOMER_INVOICE' THEN PERFORM 1 FROM public.tfai_customer_invoice i WHERE i.company_id = NEW.company_id AND i.id::text = NEW.source_id;
    WHEN 'PAY_PERIOD' THEN PERFORM 1 FROM public.tfai_pay_period y WHERE y.company_id = NEW.company_id AND y.id::text = NEW.source_id;
    WHEN 'TIMESHEET' THEN PERFORM 1 FROM public.tfai_timesheet h WHERE h.company_id = NEW.company_id AND h.id::text = NEW.source_id;
    WHEN 'SOURCE_FILE' THEN PERFORM 1 FROM public.tfai_source_record s WHERE s.company_id = NEW.company_id AND s.id = v_id;
    ELSE PERFORM 1 FROM public.tfai_entry e WHERE e.company_id = NEW.company_id AND e.entry_no::text = NEW.source_id;
  END CASE;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-NOT-FOUND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "sources"}'; END IF;
  RETURN NEW;
END
$fn$;

-- a link goes from a payment, credit note, refund, write-off or exchange difference to the entry it belongs to
CREATE FUNCTION public.tfai_payment_link_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_from text := (SELECT e.kind FROM public.tfai_entry e WHERE e.company_id = NEW.company_id AND e.id = NEW.entry_id);
  v_to text := (SELECT e.kind FROM public.tfai_entry e WHERE e.company_id = NEW.company_id AND e.entry_no = NEW.target_no ORDER BY e.version_no DESC LIMIT 1);
BEGIN
  IF coalesce(NOT CASE v_from WHEN 'PAYMENT' THEN v_to IN ('INVOICE', 'BILL') WHEN 'CREDIT_NOTE' THEN v_to IN ('INVOICE', 'BILL') WHEN 'WRITE_OFF' THEN v_to IN ('INVOICE', 'BILL')
                             WHEN 'REFUND' THEN v_to IN ('CREDIT_NOTE', 'PAYMENT') WHEN 'EXCHANGE' THEN v_to = 'PAYMENT' ELSE false END, true) THEN
    RAISE EXCEPTION 'E-LINK-KIND' USING ERRCODE = 'TFA01', DETAIL = '{"field": "links"}';
  END IF;
  RETURN NEW;
END
$fn$;

-- a corrected line gets the next version, and what it said before is kept
CREATE FUNCTION public.tfai_txn_line_correct_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NEW.version_no <> OLD.version_no + 1 OR NOT EXISTS (SELECT 1 FROM public.tfai_txn_line_version v WHERE v.company_id = OLD.company_id AND v.line_id = OLD.id AND v.version_no = OLD.version_no) THEN
    RAISE EXCEPTION 'E-IMMUTABLE' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;

-- only a person with the right confirms: the owner or the CPA of the company, at this moment, and never for a version that is not the present one
CREATE FUNCTION public.tfai_line_confirmation_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF NEW.basis = 'BEFORE' OR NOT public.tfai_line_confirm_right(NEW.company_id, NEW.confirmed_by_id) THEN
    RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01';
  END IF;
  RETURN NEW;
END
$fn$;
CREATE FUNCTION public.tfai_line_confirmation_item_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  PERFORM 1 FROM public.tfai_txn_line t WHERE t.company_id = NEW.company_id AND t.id = NEW.line_id AND t.version_no = NEW.line_version AND t.duplicate_of_id IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'E-LINE-CHANGED' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('items', jsonb_build_array(NEW.line_id))::text; END IF;
  PERFORM 1 FROM public.tfai_line_confirmation c WHERE c.company_id = NEW.company_id AND c.id = NEW.confirmation_id AND c.basis <> 'BEFORE';
  IF NOT FOUND THEN RAISE EXCEPTION 'E-CONFIRM-PERSON' USING ERRCODE = 'TFA01'; END IF;
  RETURN NEW;
END
$fn$;
-- a confirmation holds exactly as many lines as were shown: none is added to it later, and none is left out
CREATE FUNCTION public.tfai_line_confirmation_whole() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  IF EXISTS (SELECT 1 FROM (SELECT DISTINCT n.company_id, n.confirmation_id FROM new_items n) q JOIN public.tfai_line_confirmation c ON c.company_id = q.company_id AND c.id = q.confirmation_id
              WHERE c.lines <> (SELECT count(*) FROM public.tfai_line_confirmation_item i WHERE i.company_id = c.company_id AND i.confirmation_id = c.id)) THEN
    RAISE EXCEPTION 'E-LINE-CHANGED' USING ERRCODE = 'TFA01', DETAIL = '{"field": "lines"}';
  END IF;
  RETURN NULL;
END
$fn$;

-- the rights and the counting, used by the guards above
CREATE FUNCTION public.tfai_line_confirm_right(p_company uuid, p_user bigint) RETURNS boolean
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_membership m JOIN public.auth_user u ON u.id = m.user_id AND u.is_active
                  WHERE m.company_id = p_company AND m.user_id = p_user AND m.status = 'ACTIVE' AND m.role IN ('OWNER', 'CPA'))
$fn$;
-- a line of a bank or card statement counts when its present version was confirmed, its statement agrees and it is no duplicate
CREATE FUNCTION public.tfai_line_counts(p_company uuid, p_line uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT EXISTS (SELECT 1 FROM public.tfai_txn_line t JOIN public.tfai_statement s ON s.company_id = t.company_id AND s.id = t.statement_id AND s.balance_state = 'BALANCED'
                   JOIN public.tfai_line_confirmation_item i ON i.company_id = t.company_id AND i.line_id = t.id AND i.line_version = t.version_no
                  WHERE t.company_id = p_company AND t.id = p_line AND t.duplicate_of_id IS NULL)
$fn$;
-- what of an entry is still open on a day: the amount on the accounts of customers and suppliers (or of the payment or credit note), less what closed it until then
CREATE FUNCTION public.tfai_entry_open(p_company uuid, p_entry_no bigint, p_day date) RETURNS bigint
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH e AS MATERIALIZED (SELECT x.* FROM public.tfai_entry x WHERE x.company_id = p_company AND x.entry_no = p_entry_no ORDER BY x.version_no DESC LIMIT 1)
  SELECT CASE WHEN e.state = 'VOID' OR e.entry_date > p_day THEN 0 ELSE coalesce(
           (SELECT nullif(abs(sum(l.debit_minor - l.credit_minor)), 0) FROM public.tfai_entry_line l JOIN public.tfai_chart_account a ON a.company_id = l.company_id AND a.id = l.account_id AND a.special IN ('RECEIVABLE', 'PAYABLE')
             WHERE l.company_id = p_company AND l.entry_id = e.id), e.total_minor) END::bigint
         - coalesce((SELECT sum(k.amount_minor) FROM public.tfai_payment_link k JOIN public.tfai_entry p ON p.company_id = k.company_id AND p.id = k.entry_id AND p.state = 'POSTED' AND p.kind <> 'EXCHANGE'
                      WHERE k.company_id = p_company AND k.target_no = p_entry_no AND k.link_date <= p_day
                        AND NOT EXISTS (SELECT 1 FROM public.tfai_entry n WHERE n.company_id = p.company_id AND n.entry_no = p.entry_no AND n.version_no > p.version_no)), 0)::bigint
    FROM e
$fn$;

DO $grant$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['tfai_book_no_change()', 'tfai_book_open()', 'tfai_book_guard()', 'tfai_book_report_guard()', 'tfai_chart_account_guard()', 'tfai_chart_account_keep()', 'tfai_entry_guard()', 'tfai_entry_whole()',
      'tfai_entry_line_guard()', 'tfai_entry_source_guard()', 'tfai_payment_link_guard()', 'tfai_txn_line_correct_guard()', 'tfai_line_confirmation_guard()', 'tfai_line_confirmation_item_guard()', 'tfai_line_confirmation_whole()',
      'tfai_line_confirm_right(uuid, bigint)', 'tfai_line_counts(uuid, uuid)', 'tfai_entry_open(uuid, bigint, date)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC', f);
    IF f LIKE '%()' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO tfai_migrator', f); END IF;  -- CREATE TRIGGER needs it; revoked below
  END LOOP;
  GRANT EXECUTE ON FUNCTION public.tfai_year_lock_row() TO tfai_migrator;
END
$grant$;

-- ---------------------------------------------------------------------------- 3. what is there already
-- the years get their book; the lines of the statements that agree stay accepted, with the mark that no person confirmed them
INSERT INTO public.tfai_book (company_id, period_id, source, set_at) SELECT f.company_id, f.id, 'WAVE', public.tfai_clock() FROM public.tfai_fiscal_period f;
WITH q AS (
  SELECT t.company_id, count(DISTINCT t.statement_id) AS statements, count(*) AS lines FROM public.tfai_txn_line t
    JOIN public.tfai_statement s ON s.company_id = t.company_id AND s.id = t.statement_id AND s.balance_state = 'BALANCED' WHERE t.duplicate_of_id IS NULL GROUP BY 1),
h AS (
  INSERT INTO public.tfai_line_confirmation (company_id, basis, statements, lines, shown, confirmed_at)
  SELECT q.company_id, 'BEFORE', q.statements, q.lines, '[]', public.tfai_clock() FROM q RETURNING company_id, id)
INSERT INTO public.tfai_line_confirmation_item (company_id, line_id, line_version, confirmation_id, class, class_version)
SELECT t.company_id, t.id, t.version_no, h.id, coalesce(c.class, 'UNRESOLVED'), coalesce(c.version_no, 0)
  FROM h JOIN public.tfai_txn_line t ON t.company_id = h.company_id AND t.duplicate_of_id IS NULL
  JOIN public.tfai_statement s ON s.company_id = t.company_id AND s.id = t.statement_id AND s.balance_state = 'BALANCED'
  LEFT JOIN LATERAL (SELECT x.class, x.version_no FROM public.tfai_line_class x WHERE x.company_id = t.company_id AND x.line_id = t.id ORDER BY x.version_no DESC LIMIT 1) c ON true;
RESET ROLE;

-- ---------------------------------------------------------------------------- 4. triggers (after the take-over: from here on nobody writes the basis BEFORE)
CREATE TRIGGER tfai_book_open AFTER INSERT ON public.tfai_fiscal_period FOR EACH ROW EXECUTE FUNCTION public.tfai_book_open();
CREATE TRIGGER tfai_book_guard BEFORE UPDATE ON public.tfai_book FOR EACH ROW EXECUTE FUNCTION public.tfai_book_guard();
CREATE TRIGGER tfai_book_report_guard BEFORE INSERT ON public.tfai_ledger_report FOR EACH ROW EXECUTE FUNCTION public.tfai_book_report_guard();
CREATE TRIGGER tfai_chart_account_guard BEFORE INSERT OR UPDATE ON public.tfai_chart_account FOR EACH ROW EXECUTE FUNCTION public.tfai_chart_account_guard();
CREATE TRIGGER tfai_chart_account_keep AFTER INSERT OR UPDATE ON public.tfai_chart_account FOR EACH ROW EXECUTE FUNCTION public.tfai_chart_account_keep();
CREATE TRIGGER tfai_entry_guard BEFORE INSERT ON public.tfai_entry FOR EACH ROW EXECUTE FUNCTION public.tfai_entry_guard();
CREATE TRIGGER tfai_entry_year_lock BEFORE INSERT ON public.tfai_entry FOR EACH ROW EXECUTE FUNCTION public.tfai_year_lock_row('entry_date');
CREATE TRIGGER tfai_entry_line_guard BEFORE INSERT ON public.tfai_entry_line FOR EACH ROW EXECUTE FUNCTION public.tfai_entry_line_guard();
CREATE TRIGGER tfai_entry_source_guard BEFORE INSERT ON public.tfai_entry_source FOR EACH ROW EXECUTE FUNCTION public.tfai_entry_source_guard();
CREATE TRIGGER tfai_payment_link_guard BEFORE INSERT ON public.tfai_payment_link FOR EACH ROW EXECUTE FUNCTION public.tfai_payment_link_guard();
CREATE TRIGGER tfai_txn_line_correct BEFORE UPDATE OF posted_on, effect, amount_minor, description, external_ref, version_no ON public.tfai_txn_line FOR EACH ROW EXECUTE FUNCTION public.tfai_txn_line_correct_guard();
CREATE TRIGGER tfai_line_confirmation_guard BEFORE INSERT ON public.tfai_line_confirmation FOR EACH ROW EXECUTE FUNCTION public.tfai_line_confirmation_guard();
CREATE TRIGGER tfai_line_confirmation_item_guard BEFORE INSERT ON public.tfai_line_confirmation_item FOR EACH ROW EXECUTE FUNCTION public.tfai_line_confirmation_item_guard();
CREATE TRIGGER tfai_line_confirmation_whole AFTER INSERT ON public.tfai_line_confirmation_item REFERENCING NEW TABLE AS new_items FOR EACH STATEMENT EXECUTE FUNCTION public.tfai_line_confirmation_whole();
CREATE CONSTRAINT TRIGGER tfai_entry_whole AFTER INSERT ON public.tfai_entry DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.tfai_entry_whole();
CREATE CONSTRAINT TRIGGER tfai_entry_line_whole AFTER INSERT ON public.tfai_entry_line DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.tfai_entry_whole();
CREATE CONSTRAINT TRIGGER tfai_payment_link_whole AFTER INSERT ON public.tfai_payment_link DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.tfai_entry_whole();
DO $trg$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_chart_account_version', 'tfai_account_match', 'tfai_entry', 'tfai_entry_line', 'tfai_entry_source', 'tfai_payment_link', 'tfai_txn_line_version', 'tfai_line_confirmation',
                           'tfai_line_confirmation_item', 'tfai_adjustment_place'] LOOP
    EXECUTE format('CREATE TRIGGER %I BEFORE UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.tfai_book_no_change()', t || '_keep_row', t);
  END LOOP;
  FOREACH t IN ARRAY ARRAY['tfai_book', 'tfai_chart_account', 'tfai_chart_account_version', 'tfai_account_match', 'tfai_entry', 'tfai_entry_line', 'tfai_entry_source', 'tfai_payment_link', 'tfai_txn_line_version',
                           'tfai_line_confirmation', 'tfai_line_confirmation_item', 'tfai_adjustment_place'] LOOP
    EXECUTE format('CREATE TRIGGER %I BEFORE DELETE ON public.%I FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_book_no_change()', t || '_no_delete', t);
  END LOOP;
END
$trg$;
SET LOCAL ROLE tfai_svc;
DO $grant$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['tfai_book_no_change()', 'tfai_book_open()', 'tfai_book_guard()', 'tfai_book_report_guard()', 'tfai_chart_account_guard()', 'tfai_chart_account_keep()', 'tfai_entry_guard()', 'tfai_entry_whole()',
      'tfai_entry_line_guard()', 'tfai_entry_source_guard()', 'tfai_payment_link_guard()', 'tfai_txn_line_correct_guard()', 'tfai_line_confirmation_guard()', 'tfai_line_confirmation_item_guard()', 'tfai_line_confirmation_whole()', 'tfai_year_lock_row()'] LOOP
    EXECUTE format('REVOKE EXECUTE ON FUNCTION public.%s FROM tfai_migrator', f);
  END LOOP;
END
$grant$;
RESET ROLE;
