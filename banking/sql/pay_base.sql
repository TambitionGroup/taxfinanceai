-- TFAI-DEC-NEXT-003, step 4: timesheets, pay slips and payment notice (R-082, R-083, R-131, R-134, R-173, R-174), office and vehicles (R-084, R-085).
-- Section 1: tables. A file the system wrote into the Inbox itself is known by its Drive ID; it is no paper of the company and is never read.
CREATE TABLE public.tfai_system_file (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  file_id text NOT NULL CHECK (file_id ~ '^[A-Za-z0-9_-]{1,200}$'),
  output_id uuid NOT NULL,
  name text NOT NULL,
  folder text NOT NULL,
  again boolean NOT NULL,                                        -- a second copy that a person put there
  first_seen timestamptz NOT NULL,
  last_seen timestamptz NOT NULL,
  PRIMARY KEY (company_id, file_id),
  FOREIGN KEY (company_id, output_id) REFERENCES public.tfai_output (company_id, id)
);

-- A timesheet that is not the form of this system: the weekly list, the own weekly form, a scan. The AI or a person writes down what stands on it; it counts when a person confirmed it.
CREATE TABLE public.tfai_timesheet_paper (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  employee_id uuid NOT NULL,
  source_id uuid,
  origin text NOT NULL CHECK (origin IN ('AI', 'USER')),
  medium text CHECK (length(medium) BETWEEN 1 AND 60),
  from_date date NOT NULL,
  to_date date NOT NULL,
  days jsonb NOT NULL CHECK (jsonb_typeof(days) = 'array' AND jsonb_array_length(days) BETWEEN 1 AND 400),
  days_total numeric NOT NULL,
  printed_total numeric,
  approval text NOT NULL CHECK (approval IN ('APPROVED', 'NOT_APPROVED', 'NOT_STATED')),
  approved_by text CHECK (length(approved_by) BETWEEN 1 AND 120),
  note text CHECK (length(note) BETWEEN 1 AND 400),
  state text NOT NULL CHECK (state IN ('WAITING', 'CONFIRMED', 'REFUSED', 'REPLACED', 'DUPLICATE')),
  same_as_id uuid,
  content_sha256 text NOT NULL CHECK (content_sha256 ~ '^[0-9a-f]{64}$'),
  created_by_id bigint NOT NULL,
  created_at timestamptz NOT NULL,
  decided_by_id bigint,
  decided_at timestamptz,
  reason text CHECK (length(reason) BETWEEN 1 AND 400),
  PRIMARY KEY (company_id, id),
  UNIQUE (id),
  FOREIGN KEY (company_id, employee_id) REFERENCES public.tfai_employee (company_id, id),
  FOREIGN KEY (company_id, source_id) REFERENCES public.tfai_source_record (company_id, id),
  FOREIGN KEY (company_id, same_as_id) REFERENCES public.tfai_timesheet_paper (company_id, id),
  CHECK (from_date <= to_date AND to_date - from_date <= 400),
  CHECK ((state = 'DUPLICATE') = (same_as_id IS NOT NULL)),
  CHECK ((state IN ('CONFIRMED', 'REFUSED')) <= (decided_by_id IS NOT NULL AND decided_at IS NOT NULL)),
  CHECK (state <> 'REFUSED' OR reason IS NOT NULL)
);
CREATE INDEX tfai_timesheet_paper_of ON public.tfai_timesheet_paper (company_id, employee_id, from_date);
CREATE INDEX tfai_timesheet_paper_source ON public.tfai_timesheet_paper (company_id, source_id) WHERE source_id IS NOT NULL;

-- The answer on wages of a calendar year that were paid outside this system. Each answer is a new version.
CREATE TABLE public.tfai_wage_outside (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  year integer NOT NULL CHECK (year BETWEEN 2000 AND 2200),
  version_no integer NOT NULL CHECK (version_no >= 1),
  answer text NOT NULL CHECK (answer IN ('NONE', 'SOME')),
  note text CHECK (length(note) BETWEEN 1 AND 400),
  set_by_id bigint NOT NULL,
  set_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, year, version_no)
);

-- An office or vehicle cost that a person or the AI entered by itself, and the review of it. The newest version of an item counts, and only when it is accepted.
CREATE TABLE public.tfai_cost_item (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  item_id uuid NOT NULL,
  version_no integer NOT NULL CHECK (version_no >= 1),
  state text NOT NULL CHECK (state IN ('ENTERED', 'ACCEPTED', 'REJECTED')),
  use text NOT NULL CHECK (use IN ('ELECTRICITY', 'GAS', 'WATER', 'INTERNET', 'HOME_INSURANCE', 'OTHER_UTILITY', 'TOLL', 'PARKING', 'VEHICLE_COST')),
  from_date date NOT NULL,
  to_date date NOT NULL,
  issued_on date NOT NULL,
  total_minor bigint NOT NULL CHECK (total_minor BETWEEN 1 AND 100000000000),
  tax_minor bigint NOT NULL CHECK (tax_minor >= 0),
  payer text NOT NULL CHECK (payer IN ('COMPANY', 'OWNER')),
  paid_by text CHECK (length(paid_by) BETWEEN 1 AND 120),
  party text NOT NULL CHECK (length(party) BETWEEN 1 AND 160),
  source_id uuid,
  note text CHECK (length(note) BETWEEN 1 AND 400),
  origin text NOT NULL CHECK (origin IN ('AI', 'USER')),
  reason text CHECK (length(reason) BETWEEN 1 AND 400),
  set_by_id bigint NOT NULL,
  set_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, item_id, version_no),
  FOREIGN KEY (company_id, source_id) REFERENCES public.tfai_source_record (company_id, id),
  CHECK (from_date <= to_date AND to_date - from_date <= 800),
  CHECK (tax_minor < total_minor),
  CHECK ((payer = 'OWNER') = (paid_by IS NOT NULL))
);
DO $rls$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_system_file', 'tfai_timesheet_paper', 'tfai_wage_outside', 'tfai_cost_item'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE public.%I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO tfai_svc USING (true) WITH CHECK (true)', t || '_svc_all', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC', t);
    EXECUTE format('GRANT SELECT, INSERT ON public.%I TO tfai_svc', t);
    EXECUTE format('GRANT DELETE ON public.%I TO tfai_bk_owner', t);  -- the Owner's reset only
    INSERT INTO tfai_bk.table_class (tbl, class, reason) VALUES (t, 'BUSINESS_HISTORY', NULL);
  END LOOP;
END
$rls$;
GRANT UPDATE (name, folder, output_id, again, last_seen) ON public.tfai_system_file TO tfai_svc;
GRANT UPDATE (state, same_as_id, decided_by_id, decided_at, reason) ON public.tfai_timesheet_paper TO tfai_svc;
-- the checks of a proposal run with the rights of the call: they see which proposals of its company are made of a pay run
GRANT SELECT (company_id, proposal_id) ON public.tfai_payroll_proposal TO tfai_app;
CREATE POLICY tfai_payroll_proposal_app_select ON public.tfai_payroll_proposal FOR SELECT TO tfai_app USING (company_id = (SELECT public.tfai_ctx_company_id()));
