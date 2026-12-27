-- TFAI-DEC-NEXT-003, step 4: bank and card statements as a batch with one confirmation (R-195 to R-197, R-124; known limit 1 of step 3).
-- Section 1: what a person writes beside a bank line: a note and the paper that belongs to it. Each change is a new version; the line itself stays as read.
CREATE TABLE public.tfai_line_note (
  company_id uuid NOT NULL REFERENCES public.tfai_company (id),
  line_id uuid NOT NULL,
  version_no integer NOT NULL CHECK (version_no >= 1),
  note text CHECK (length(note) BETWEEN 1 AND 400),
  source_id uuid,
  set_by_id bigint NOT NULL,
  set_at timestamptz NOT NULL,
  PRIMARY KEY (company_id, line_id, version_no),
  FOREIGN KEY (company_id, line_id) REFERENCES public.tfai_txn_line (company_id, id),
  FOREIGN KEY (company_id, source_id) REFERENCES public.tfai_source_record (company_id, id)
);
DO $rls$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['tfai_line_note'] LOOP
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
