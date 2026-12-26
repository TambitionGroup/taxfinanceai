-- Last part of the migration: the present records take the name and the identity of their fiscal year. Until now a year was named by the year in which it ends; for a year of the calendar both names are the same.
-- Nothing is deleted and no figure changes. Every step runs as tfai_svc, who sees the rows of all companies (forced RLS).
GRANT UPDATE (content) ON public.tfai_register_entry TO tfai_svc;  -- for the last day of the recorded returns; taken back below
SET LOCAL ROLE tfai_svc;

-- 1. the names as they were
UPDATE public.tfai_fiscal_period SET year_name = extract(year FROM end_date)::int::text;

-- 2. a report belongs to the year that ended in its number. Two years that end in one calendar year are told apart by the day in the name of the report; where that does not help, the report keeps its number alone
UPDATE public.tfai_output o SET year_name = CASE WHEN o.fiscal_year > 0 THEN o.fiscal_year::text ELSE '' END;
UPDATE public.tfai_output o SET period_id = (
    SELECT f.id FROM public.tfai_fiscal_period f WHERE f.company_id = o.company_id AND extract(year FROM f.end_date)::int = o.fiscal_year AND (q.live + q.gone = 1 OR (q.live = 1 AND f.status <> 'WITHDRAWN') OR q.day BETWEEN f.start_date AND f.end_date)
     ORDER BY f.status = 'WITHDRAWN', f.created_at DESC LIMIT 1)
  FROM (SELECT x.id, x.company_id, (regexp_match(x.variant, '([0-9]{4}-[0-9]{2}-[0-9]{2})[^0-9]*$'))[1]::date AS day,
               (SELECT count(*) FROM public.tfai_fiscal_period f WHERE f.company_id = x.company_id AND f.status <> 'WITHDRAWN' AND extract(year FROM f.end_date)::int = x.fiscal_year) AS live,
               (SELECT count(*) FROM public.tfai_fiscal_period f WHERE f.company_id = x.company_id AND f.status = 'WITHDRAWN' AND extract(year FROM f.end_date)::int = x.fiscal_year) AS gone
          FROM public.tfai_output x JOIN public.tfai_output_kinds() k ON k.report = x.report AND k.basis IN ('FISCAL', 'EVENT') WHERE x.fiscal_year > 0) q
 WHERE o.company_id = q.company_id AND o.id = q.id;
-- the last day in the name of a yearly report only told two years apart; its identity does that now
UPDATE public.tfai_output o SET variant = '' FROM public.tfai_output_kinds() k
 WHERE k.report = o.report AND k.basis = 'FISCAL' AND o.period_id IS NOT NULL AND o.variant ~ '^to [0-9]{4}-[0-9]{2}-[0-9]{2}$'
   AND NOT EXISTS (SELECT 1 FROM public.tfai_output x WHERE x.company_id = o.company_id AND x.report = o.report AND x.period_id = o.period_id AND x.variant = '');
UPDATE public.tfai_client_delivery d SET period_id = (
  SELECT f.id FROM public.tfai_fiscal_period f WHERE f.company_id = d.company_id ORDER BY extract(year FROM f.end_date)::int <> d.fiscal_year, f.status = 'WITHDRAWN', abs(extract(year FROM f.end_date)::int - d.fiscal_year), f.end_date DESC LIMIT 1);

-- 3. a recorded T2 or GST/HST return names its year by the last day
UPDATE public.tfai_register_entry e SET content = e.content || jsonb_build_object('year', public.tfai_fiscal_year_no(f), 'year_end', f.end_date)
  FROM public.tfai_fiscal_period f
 WHERE e.kind = 'RETURN' AND e.content ->> 'type' IN ('T2', 'GST_HST') AND f.company_id = e.company_id AND f.status <> 'WITHDRAWN' AND extract(year FROM f.end_date)::int::text = e.content ->> 'year'
   AND NOT EXISTS (SELECT 1 FROM public.tfai_fiscal_period z WHERE z.company_id = f.company_id AND z.id <> f.id AND z.status <> 'WITHDRAWN' AND extract(year FROM z.end_date) = extract(year FROM f.end_date));

-- 4. an open decision that names a year by its old number would now mean another year: it has to be proposed again
UPDATE public.tfai_user_decision d SET state = 'DECLINED', decided_by_id = d.proposed_by_id, decided_at = now(), reason = 'The fiscal year is now named by the year in which it begins. Please propose this again.'
 WHERE d.state = 'PENDING' AND d.input ? 'fiscal_year' AND EXISTS (SELECT 1 FROM public.tfai_fiscal_period f WHERE f.company_id = d.company_id AND f.status <> 'WITHDRAWN' AND public.tfai_fiscal_year_no(f)::text <> f.year_name);

-- 5. the new names, with the folders and the numbers that go with them; years that are worked out from the settings and not recorded yet carry theirs too
DO $names$
DECLARE c record;
BEGIN
  FOR c IN SELECT x.id FROM public.tfai_company x WHERE EXISTS (SELECT 1 FROM public.tfai_fiscal_period f WHERE f.company_id = x.id) ORDER BY x.id LOOP
    PERFORM public.tfai_year_relabel(c.id, (SELECT coalesce(jsonb_agg(jsonb_build_object('was', extract(year FROM y.b)::int::text, 'now', extract(year FROM y.a)::int::text) ORDER BY y.a), '[]'::jsonb)
      FROM public.tfai_calendar_years(c.id, public.tfai_today() - 400, public.tfai_today() + 1200) y WHERE NOT y.recorded));
  END LOOP;
END
$names$;
RESET ROLE;
REVOKE UPDATE (content) ON public.tfai_register_entry FROM tfai_svc;

ALTER TABLE public.tfai_fiscal_period ALTER COLUMN year_name SET NOT NULL;
ALTER TABLE public.tfai_client_delivery ALTER COLUMN period_id SET NOT NULL;
ALTER TABLE public.tfai_client_delivery DROP CONSTRAINT tfai_client_delivery_pkey, ADD PRIMARY KEY (company_id, period_id);
CREATE UNIQUE INDEX tfai_output_one ON public.tfai_output (company_id, report, (coalesce(period_id::text, fiscal_year::text)), variant, version_no);

-- the first day of a closed year cannot be corrected either
DROP TRIGGER tfai_year_lock ON public.tfai_fiscal_period;
SET LOCAL ROLE tfai_svc;
GRANT EXECUTE ON FUNCTION public.tfai_year_lock_row() TO tfai_migrator;
RESET ROLE;
CREATE TRIGGER tfai_year_lock BEFORE UPDATE ON public.tfai_fiscal_period FOR EACH ROW WHEN (NEW.end_date <> OLD.end_date OR NEW.start_date <> OLD.start_date OR NEW.status = 'WITHDRAWN') EXECUTE FUNCTION public.tfai_year_lock_row('');
SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_year_lock_row() FROM tfai_migrator;
RESET ROLE;

-- a review stays as it was given
SET LOCAL ROLE tfai_svc;
GRANT EXECUTE ON FUNCTION public.tfai_book_no_change() TO tfai_migrator;
RESET ROLE;
CREATE TRIGGER tfai_year_review_keep_row BEFORE UPDATE ON public.tfai_year_review FOR EACH ROW EXECUTE FUNCTION public.tfai_book_no_change();
CREATE TRIGGER tfai_year_review_no_delete BEFORE DELETE ON public.tfai_year_review FOR EACH ROW WHEN (NOT public.tfai_reset_clearing(OLD.company_id)) EXECUTE FUNCTION public.tfai_book_no_change();
SET LOCAL ROLE tfai_svc;
REVOKE EXECUTE ON FUNCTION public.tfai_book_no_change() FROM tfai_migrator;
RESET ROLE;
