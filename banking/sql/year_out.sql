-- The name and the identity of a fiscal year in the functions that were there before, then the tools and the schema head.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
-- Each piece replaces one place of the function as it is at schema head 63; a place that is not there exactly once stops the migration.
DO $do$
DECLARE
  x text[];
  f text;
  d text;
  pairs text[] := ARRAY[
    ['public.tfai_agent_desk_ack(uuid, jsonb)',
$a$ v_now
     $a$,
$a$ v_now, moved = false
     $a$],
    ['public.tfai_agent_desk_ack(uuid, jsonb)',
$a$INSERT INTO public.tfai_drive_folder$a$,
$a$-- the folder got another name here while the agent was on its way: its row under the new path stays, and the agent gets the new name next
    CONTINUE WHEN x ->> 'folder_id' IS NOT NULL AND EXISTS (SELECT 1 FROM public.tfai_drive_folder q WHERE q.company_id IS NOT DISTINCT FROM v_cid AND q.folder_id = x ->> 'folder_id' AND q.path <> x ->> 'path');
    INSERT INTO public.tfai_drive_folder AS t$a$],
    ['public.tfai_agent_desk_ack(uuid, jsonb)',
$a$excluded.parent_id, folder_id = excluded.folder_id, code = excluded.code, tried_at = excluded.tried_at$a$,
$a$CASE WHEN t.moved AND excluded.code <> 'E-DESK-GONE' THEN t.parent_id ELSE excluded.parent_id END,
      folder_id = CASE WHEN t.moved AND excluded.code <> 'E-DESK-GONE' THEN t.folder_id ELSE excluded.folder_id END,  -- a rename that failed is tried again; the folder is still there
      code = CASE WHEN t.moved AND excluded.code <> 'E-DESK-GONE' THEN NULL ELSE excluded.code END, tried_at = excluded.tried_at, moved = t.moved AND coalesce(excluded.code <> 'E-DESK-GONE', false)$a$],
    ['public.tfai_agent_desk_ack(uuid, jsonb)',
$a$ v_now WHERE$a$,
$a$ v_now, moved = false WHERE$a$],
    ['public.tfai_agent_desk_ack(uuid, jsonb)',
$a$ q.fiscal_year = o.fiscal_year
$a$,
$a$ public.tfai_output_line(q) = public.tfai_output_line(o)
$a$],
    ['public.tfai_agent_desk_ack(uuid, jsonb)',
$a$fiscal_year = 0$a$,
$a$year_name = ''$a$],
    ['public.tfai_agent_desk_ack(uuid, jsonb)',
$a$ q.fiscal_year = o.fiscal_year $a$,
$a$ public.tfai_output_line(q) = public.tfai_output_line(o) $a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$v_folders jsonb$a$,
$a$v_folders jsonb;
  v_moves jsonb$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$IF;
  FOR n $a$,
$a$IF;
  -- a folder that gets another name goes in a list of its own: a version of the agent that does not know the list leaves the folder as it is, and the reports still go into it
  SELECT coalesce(jsonb_agg(x) FILTER (WHERE x ? 'folder_id'), '[]'::jsonb), coalesce(jsonb_agg(x) FILTER (WHERE NOT x ? 'folder_id'), '[]'::jsonb) INTO v_moves, v_folders FROM jsonb_array_elements(v_folders) x;
  FOR n $a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$e.fiscal_year = x.fiscal_year$a$,
$a$public.tfai_output_line(e) = public.tfai_output_line(x)$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$fiscal_year = 0$a$,
$a$year_name = ''$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$x.fiscal_year AND$a$,
$a$x.year_name AND$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$x.fiscal_year = o.fiscal_year$a$,
$a$public.tfai_output_line(x) = public.tfai_output_line(o)$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$fiscal_year > 0$a$,
$a$year_name <> ''$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$o.fiscal_year,
$a$,
$a$o.year_name,
$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$o.fiscal_year),$a$,
$a$o.year_name),$a$],
    ['public.tfai_agent_desk_next(uuid)',
$a$
  RETURN jsonb_build_object('folders', v_folders, 'notes', $a$,
$a$
  RETURN jsonb_build_object('moves', v_moves, 'folders', v_folders, 'notes', $a$],
    ['public.tfai_agent_setup(uuid, jsonb)',
$a$extract(year FROM f.end_date)::int$a$,
$a$public.tfai_fiscal_year_no(f)$a$],
    ['public.tfai_cca(uuid, tfai_fiscal_period)',
$a$FROM public.tfai_register_now(p_company, 'ASSET') e WHERE ($a$,
$a$FROM public.tfai_register_at(p_company, 'ASSET', per.end_date) e WHERE ($a$],
    ['public.tfai_cca(uuid, tfai_fiscal_period)',
$a$  FROM public.tfai_register_now(p_company, 'ASSET') e WHERE e.content$a$,
$a$  FROM public.tfai_register_at(p_company, 'ASSET', per.end_date) e WHERE e.content$a$],
    ['public.tfai_cca(uuid, tfai_fiscal_period)',
$a$public.tfai_register_now(p_company, 'ASSET') e
$a$,
$a$public.tfai_register_at(p_company, 'ASSET', per.end_date) e
$a$],
    ['public.tfai_cca(uuid, tfai_fiscal_period)',
$a$) FROM public.tfai_register_now(p_company, 'ASSET') e WHERE e.content$a$,
$a$) FROM public.tfai_register_at(p_company, 'ASSET', per.end_date) e WHERE e.content$a$],
    ['public.tfai_check_cra(uuid, bigint, tfai_fiscal_period)',
$a$', 'year', extract(year FROM per.end_date)::int, 'form', q$a$,
$a$', 'year', public.tfai_fiscal_year_no(per), 'form', q$a$],
    ['public.tfai_check_cra(uuid, bigint, tfai_fiscal_period)',
$a$NO_FILED_RETURN', 'year', extract(year FROM per.end_date)::int);
  END IF;$a$,
$a$NO_FILED_RETURN', 'year', public.tfai_fiscal_year_no(per));
  END IF;$a$],
    ['public.tfai_check_cra(uuid, bigint, tfai_fiscal_period)',
$a$NO_ASSESSMENT', 'year', extract(year FROM per.end_date)::int);
  END IF;$a$,
$a$NO_ASSESSMENT', 'year', public.tfai_fiscal_year_no(per));
  END IF;$a$],
    ['public.tfai_check_cra(uuid, bigint, tfai_fiscal_period)',
$a$', 'year', extract(year FROM per.end_date)::int, 'form', '$a$,
$a$', 'year', public.tfai_fiscal_year_no(per), 'form', '$a$],
    ['public.tfai_check_list_do(uuid, bigint, jsonb)',
$a$v_year int;
  c $a$,
$a$v_year int;
  v_end date;
  c $a$],
    ['public.tfai_check_list_do(uuid, bigint, jsonb)',
$a$IF;
  SELECT$a$,
$a$IF;
  IF p ? 'period_end' THEN SELECT f.end_date, public.tfai_fiscal_year_no(f) INTO v_end, v_year FROM public.tfai_output_period(p_company, p - 'what' - 'check_id') f; END IF;
  SELECT$a$],
    ['public.tfai_check_list_do(uuid, bigint, jsonb)',
$a$v_year)
    $a$,
$a$v_year) AND (v_end IS NULL OR x.period_end = v_end)
    $a$],
    ['public.tfai_check_list_do(uuid, bigint, jsonb)',
$a$v_year) ORDER $a$,
$a$v_year) AND (v_end IS NULL OR x.period_end = v_end) ORDER $a$],
    ['public.tfai_check_list_do(uuid, bigint, jsonb)',
$a$ extract(year FROM f.end_date)::int)$a$,
$a$ public.tfai_fiscal_year_no(f))$a$],
    ['public.tfai_checklist_basis(uuid, integer)',
$a$extract(year FROM f.end_date)::int$a$,
$a$public.tfai_fiscal_year_no(f)$a$],
    ['public.tfai_checklist_basis(uuid, integer)',
$a$AND extract(year FROM f.end_date) $a$,
$a$AND public.tfai_fiscal_year_no(f) $a$],
    ['public.tfai_client_copies(uuid)',
$a$fiscal_year = d.fiscal_year$a$,
$a$period_id = d.period_id$a$],
    ['public.tfai_client_job_next(uuid[])',
$a$q.fiscal_year::text$a$,
$a$(SELECT o.year_name FROM public.tfai_output o WHERE o.company_id = q.cid AND o.id = q.output_id)$a$],
    ['public.tfai_cost_list_do(uuid, bigint, jsonb)',
$a$ extract(year FROM f.end_date)::int,$a$,
$a$ public.tfai_fiscal_year_no(f),$a$],
    ['public.tfai_cost_list_do(uuid, bigint, jsonb)',
$a$ extract(year FROM per.end_date)::int,$a$,
$a$ public.tfai_fiscal_year_no(per),$a$],
    ['public.tfai_cost_list_do(uuid, bigint, jsonb)',
$a$ extract(year FROM f.end_date)::int)$a$,
$a$ public.tfai_fiscal_year_no(f))$a$],
    ['public.tfai_cpa_adjustment_record_do(uuid, bigint, jsonb)',
$a$IF per.status = 'FINALIZED' OR public.tfai_year_state(p_company, per) = 'FINALIZED' THEN
    RAISE EXCEPTION 'E-PERIOD-FINALIZED' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('period', per.label)::text;
  END IF;$a$,
$a$PERFORM public.tfai_year_closed(p_company, per);  -- R-073: a filed year still takes entries of the CPA, a closed one does not$a$],
    ['public.tfai_cpa_adjustment_withdraw_do(uuid, bigint, jsonb)',
$a$IF per.status = 'FINALIZED' OR public.tfai_year_state(p_company, per) = 'FINALIZED' THEN
    RAISE EXCEPTION 'E-PERIOD-FINALIZED' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('period', per.label)::text;
  END IF;$a$,
$a$PERFORM public.tfai_year_closed(p_company, per);  -- R-073: a filed year still takes entries of the CPA, a closed one does not$a$],
    ['public.tfai_cpa_collect(uuid, bigint, tfai_fiscal_period)',
$a$extract(year FROM per.end_date)::int;
  v_several boolean := (SELECT count(*) > 1 FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND extract(year FROM f.end_date) = extract(year FROM per.end_date)$a$,
$a$public.tfai_fiscal_year_no(per$a$],
    ['public.tfai_cpa_collect(uuid, bigint, tfai_fiscal_period)',
$a$ p_company AND x.report = k.report AND x.fiscal_year = v_year AND x.state IN ('REQUESTED', 'WRITTEN') $a$,
$a$ p_company AND x.report = k.report AND x.period_id = per.id AND x.state IN ('REQUESTED', 'WRITTEN') $a$],
    ['public.tfai_cpa_collect(uuid, bigint, tfai_fiscal_period)',
$a$ p_company AND x.report = k.report AND x.fiscal_year = v_year AND x.state IN ('REQUESTED', 'WRITTEN'))$a$,
$a$ p_company AND x.report = k.report AND x.period_id = per.id AND x.state IN ('REQUESTED', 'WRITTEN'))$a$],
    ['public.tfai_cpa_collect(uuid, bigint, tfai_fiscal_period)',
$a$ WHEN v_several AND k.basis$a$,
$a$ WHEN k.basis$a$],
    ['public.tfai_cpa_collect(uuid, bigint, tfai_fiscal_period)',
$a$ ' || y)) || $a$,
$a$ ' || CASE WHEN k.basis = 'CALENDAR' THEN y::text ELSE per.year_name END)) || $a$],
    ['public.tfai_cpa_none_declare_do(uuid, bigint, jsonb)',
$a$IF per.status = 'FINALIZED' OR public.tfai_year_state(p_company, per) = 'FINALIZED' THEN
    RAISE EXCEPTION 'E-PERIOD-FINALIZED' USING ERRCODE = 'TFA01', DETAIL = jsonb_build_object('period', per.label)::text;
  END IF;$a$,
$a$PERFORM public.tfai_year_closed(p_company, per);  -- R-073: a filed year still takes entries of the CPA, a closed one does not$a$],
    ['public.tfai_cpa_package_do(uuid, bigint, jsonb)',
$a$extract(year FROM per.end_date)::int$a$,
$a$public.tfai_fiscal_year_no(per)$a$],
    ['public.tfai_cpa_package_do(uuid, bigint, jsonb)',
$a$FINALIZED' THEN PERFORM$a$,
$a$FINALIZED' AND public.tfai_year_stage(p_company, per) <> 'CLOSED' THEN PERFORM$a$],
    ['public.tfai_cpa_package_do(uuid, bigint, jsonb)',
$a$, public.tfai_year_state(p_company$a$,
$a$, public.tfai_year_stage(p_company$a$],
    ['public.tfai_cpa_package_do(uuid, bigint, jsonb)',
$a$o.fiscal_year = v_year$a$,
$a$(o.period_id = per.id OR (o.period_id IS NULL AND o.fiscal_year IN (SELECT y FROM public.tfai_tax_calendar_years(per) y)))$a$],
    ['public.tfai_cpa_step(uuid[])',
$a$extract(year FROM per.end_date)::int$a$,
$a$public.tfai_fiscal_year_no(per)$a$],
    ['public.tfai_cpa_step(uuid[])',
$a$, per));
   $a$,
$a$, per), per.id);
   $a$],
    ['public.tfai_cpa_step(uuid[])',
$a$END, z.members));
          $a$,
$a$END, z.members), per.id);
          $a$],
    ['public.tfai_cpa_step(uuid[])',
$a$zip, z.members));
          $a$,
$a$zip, z.members), per.id);
          $a$],
    ['public.tfai_decision_subject_year_files(uuid, jsonb)',
$a$ SELECT jsonb_build_object($a$,
$a$
  SELECT jsonb_build_object('year', (SELECT jsonb_build_object('from', f.start_date, 'to', f.end_date, $a$],
    ['public.tfai_decision_subject_year_files(uuid, jsonb)',
$a$fiscal_year::text = p ->> 'fiscal_year')) $a$,
$a$period_id = f.id))
    FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND (p ->> 'fiscal_year' IS NULL OR public.tfai_fiscal_year_no(f)::text = p ->> 'fiscal_year')
     AND (p ->> 'period_end' IS NULL OR f.end_date::text = p ->> 'period_end') ORDER BY f.end_date DESC LIMIT 1))
$a$],
    ['public.tfai_decision_subject_year_lock(uuid, jsonb)',
$a$extract(year FROM f.end_date)::text = p ->> 'fiscal_year'$a$,
$a$(p ->> 'fiscal_year' IS NULL OR public.tfai_fiscal_year_no(f)::text = p ->> 'fiscal_year')$a$],
    ['public.tfai_desk_folders(uuid[], text)',
$a$ DISTINCT extract(year FROM p.end_date)::int $a$,
$a$ p.year_name $a$],
    ['public.tfai_desk_folders(uuid[], text)',
$a$1 DESC LIMIT 3) y$a$,
$a$p.start_date DESC LIMIT 3) y
                              UNION ALL SELECT g.path FROM public.tfai_drive_folder g WHERE g.company_id = c.cid AND g.moved$a$],
    ['public.tfai_desk_folders(uuid[], text)',
$a$fiscal_year, 0$a$,
$a$year_name, ''$a$],
    ['public.tfai_desk_folders(uuid[], text)',
$a$WHEN f.id IS $a$,
$a$WHEN f.moved AND f.tried_at > public.tfai_clock() - interval '10 minutes';
    CONTINUE WHEN f.id IS $a$],
    ['public.tfai_desk_folders(uuid[], text)',
$a$v_parent
     $a$,
$a$v_parent AND NOT f.moved
     $a$],
    ['public.tfai_desk_folders(uuid[], text)',
$a$p_main END));
  $a$,
$a$p_main WHEN f.moved THEN f.folder_id END));  -- with a folder_id the agent gives this folder the name and the place
  $a$],
    ['public.tfai_fiscal_period_guard()',
$a$start_date, NEW.created_at)
        $a$,
$a$created_at) $a$],
    ['public.tfai_fiscal_period_guard()',
$a$start_date, OLD.created_at)
     OR OLD.status IN ('FINALIZED', 'WITHDRAWN$a$,
$a$created_at)
     OR (NEW.start_date <> OLD.start_date AND OLD.status <> 'OPEN')  -- the first day of an open year can be corrected; the year stays the same one (R-181)
     OR (OLD.status IN ('FINALIZED', 'WITHDRAWN') AND to_jsonb(NEW) - 'year_name' IS DISTINCT FROM to_jsonb(OLD) - 'year_name$a$],
    ['public.tfai_fiscal_period_json(tfai_fiscal_period)',
$a$.label, 'start$a$,
$a$.label, 'year', public.tfai_fiscal_year_no(r), 'name', r.year_name, 'start$a$],
    ['public.tfai_fiscal_period_sync(uuid, jsonb, integer)',
$a$= '{}';
  v_out$a$,
$a$= '{}';
  v_moves jsonb := '{}';  -- the corrected first day -> the year it belongs to
  v_was date;
  v_out$a$],
    ['public.tfai_fiscal_period_sync(uuid, jsonb, integer)',
$a$start_date LOOP
    UPDATE$a$,
$a$start_date LOOP
    -- R-181: a listed year with the same last day is this year with a corrected first day; everything recorded for it stays with it
    SELECT min((x->>'F-052')::date) INTO v_start FROM jsonb_array_elements(p_content->'fiscal'->'periods') x WHERE x->>'F-053' = r.end_date::text AND x->>'F-052' IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.tfai_fiscal_period q WHERE q.company_id = p_company AND q.status <> 'WITHDRAWN' AND q.start_date = (x->>'F-052')::date);
    IF v_start IS NOT NULL THEN
      v_moves := v_moves || jsonb_build_object(v_start::text, r.id);
      IF v_start > r.start_date THEN  -- it gives its days free first, so that no two years overlap for a moment
        UPDATE public.tfai_fiscal_period SET start_date = v_start, updated_at = now() WHERE company_id = p_company AND id = r.id;
        PERFORM public.tfai_fiscal_period_moved(p_company, r.id, r.start_date, v_start);
      END IF;
      CONTINUE;
    END IF;
    UPDATE$a$],
    ['public.tfai_fiscal_period_sync(uuid, jsonb, integer)',
$a$start_date = v_start AND status <> 'WITHDRAWN'$a$,
$a$status <> 'WITHDRAWN' AND CASE WHEN v_moves ? v_start::text THEN id::text = v_moves->>v_start::text ELSE start_date = v_start END$a$],
    ['public.tfai_fiscal_period_sync(uuid, jsonb, integer)',
$a$FINALIZED' THEN
      UPDATE$a$,
$a$FINALIZED' OR v_moves ? v_start::text THEN
      v_was := r.start_date;
      UPDATE$a$],
    ['public.tfai_fiscal_period_sync(uuid, jsonb, integer)',
$a$   SET end_date$a$,
$a$   SET start_date = v_start, end_date$a$],
    ['public.tfai_fiscal_period_sync(uuid, jsonb, integer)',
$a$id = r.id;
      IF$a$,
$a$id = r.id;
      IF v_was <> v_start THEN PERFORM public.tfai_fiscal_period_moved(p_company, r.id, v_was, v_start); END IF;
      IF$a$],
    ['public.tfai_fiscal_period_sync(uuid, jsonb, integer)',
$a$THEN
    IF public$a$,
$a$THEN
    PERFORM public.tfai_year_relabel(p_company);  -- names, labels and folders follow the days
    IF public$a$],
    ['public.tfai_gst_list_do(uuid, bigint, jsonb)',
$a$ extract(year FROM f.end_date)::int,$a$,
$a$ public.tfai_fiscal_year_no(f),$a$],
    ['public.tfai_gst_list_do(uuid, bigint, jsonb)',
$a$extract(year FROM per.end_date)::int$a$,
$a$public.tfai_fiscal_year_no(per)$a$],
    ['public.tfai_gst_list_do(uuid, bigint, jsonb)',
$a$ extract(year FROM f.end_date)::int)$a$,
$a$ public.tfai_fiscal_year_no(f))$a$],
    ['public.tfai_gst_periods(uuid)',
$a$extract(year FROM p.end_date)::int$a$,
$a$public.tfai_fiscal_year_no(p)$a$],
    ['public.tfai_gst_prepare_do(uuid, bigint, jsonb)',
$a$q.due));
  v_spec$a$,
$a$q.due), per.id);
  v_spec$a$],
    ['public.tfai_gst_prepare_do(uuid, bigint, jsonb)',
$a$v_spec); END$a$,
$a$v_spec, per.id); END$a$],
    ['public.tfai_home_waits(uuid)',
$a$x.y, 'problems$a$,
$a$x.y, 'year_name', x.name, 'period_end', x.e, 'problems$a$],
    ['public.tfai_home_waits(uuid)',
$a$extract(year FROM f.end_date)::int AS y$a$,
$a$public.tfai_fiscal_year_no(f) AS y, f.year_name AS name, f.end_date AS e$a$],
    ['public.tfai_intake_run_start_do(uuid, bigint, jsonb)',
$a$to_char(per.end_date, 'YYYY')$a$,
$a$per.year_name$a$],
    ['public.tfai_invoice_answer_do(uuid, bigint, jsonb)',
$a$extract(year FROM per.end_date)::int$a$,
$a$public.tfai_fiscal_year_no(per)$a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)',
$a$? 'fiscal_year' $a$,
$a$?| ARRAY['fiscal_year', 'period_end'] $a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)',
$a$extract(year FROM per.end_date)::int$a$,
$a$public.tfai_fiscal_year_no(per)$a$],
    ['public.tfai_invoice_documents_do(uuid, bigint, jsonb)',
$a$extract(year FROM f.end_date)::int$a$,
$a$public.tfai_fiscal_year_no(f)$a$],
    ['public.tfai_invoice_list_do(uuid, bigint, jsonb)',
$a$ extract(year FROM f.end_date)::int,$a$,
$a$ public.tfai_fiscal_year_no(f),$a$],
    ['public.tfai_invoice_list_do(uuid, bigint, jsonb)',
$a$extract(year FROM per.end_date)::int$a$,
$a$public.tfai_fiscal_year_no(per)$a$],
    ['public.tfai_invoice_list_do(uuid, bigint, jsonb)',
$a$ extract(year FROM f.end_date)::int)$a$,
$a$ public.tfai_fiscal_year_no(f))$a$],
    ['public.tfai_invoice_reconcile_do(uuid, bigint, jsonb)',
$a$fiscal_year, '', v_spec); END IF;
    IF$a$,
$a$fiscal_year, '', v_spec, per.id); END IF;
    IF$a$],
    ['public.tfai_invoice_reconcile_do(uuid, bigint, jsonb)',
$a$fiscal_year, '', v_spec); END IF;
     $a$,
$a$fiscal_year, '', v_spec, per.id); END IF;
     $a$],
    ['public.tfai_invoice_store(uuid, bigint, text, tfai_fiscal_period)',
$a$extract(year FROM per.end_date$a$,
$a$public.tfai_fiscal_year_no(per$a$],
    ['public.tfai_ledger_paper_list_do(uuid, bigint, jsonb)',
$a$v_year int;
  v_at$a$,
$a$v_year int;
  v_per uuid;
  v_at$a$],
    ['public.tfai_ledger_paper_list_do(uuid, bigint, jsonb)',
$a$fiscal_year')::int;
  END $a$,
$a$fiscal_year')::int;
  END IF;
  IF p ? 'period_end' THEN
    SELECT f.id, public.tfai_fiscal_year_no(f) INTO v_per, v_year FROM public.tfai_output_period(p_company, p - 'after_line') f;
  END $a$],
    ['public.tfai_ledger_paper_list_do(uuid, bigint, jsonb)',
$a$SELECT extract(year FROM f.end_date)::int FROM$a$,
$a$SELECT public.tfai_fiscal_year_no(f) FROM$a$],
    ['public.tfai_ledger_paper_list_do(uuid, bigint, jsonb)',
$a$z.fiscal_year = v_year$a$,
$a$(z.fiscal_year = v_year AND (v_per IS NULL OR z.period_id = v_per))$a$],
    ['public.tfai_ledger_paper_list_do(uuid, bigint, jsonb)',
$a$ extract(year FROM f.end_date)::int)$a$,
$a$ public.tfai_fiscal_year_no(f))$a$],
    ['public.tfai_ledger_papers(uuid)',
$a$f.end_date):$a$,
$a$f.start_date):$a$],
    ['public.tfai_ledger_papers(uuid)',
$a$x.end_date FROM$a$,
$a$x.start_date FROM$a$],
    ['public.tfai_line_correct_do(uuid, bigint, jsonb)',
$a$extract(year FROM v_end)::int$a$,
$a$coalesce((SELECT public.tfai_fiscal_year_no(f) FROM public.tfai_fiscal_period f WHERE f.company_id = p_company AND f.status <> 'WITHDRAWN' AND f.end_date = v_end), extract(year FROM v_end)::int)$a$],
    ['public.tfai_mail_folders(uuid)',
$a$      'name'$a$,
$a$      -- the folder of a day is that of its fiscal year; years is for a version of the agent that does not know periods
                            'periods', (SELECT coalesce(jsonb_agg(jsonb_build_object('from', y.a, 'to', y.b, 'path', coalesce((SELECT min(d.path) FROM d WHERE d.year = extract(year FROM y.a)::int::text),
                                          extract(year FROM y.a)::int || '/' || coalesce((SELECT split_part(d.path, '/', 2) FROM d ORDER BY d.year DESC, d.path LIMIT 1), 'invoice-expense'))) ORDER BY y.a), '[]'::jsonb)
                                          FROM public.tfai_calendar_years(p_company, public.tfai_today() - 1200, public.tfai_today() + 400) y),
                            'name'$a$],
    ['public.tfai_office_area_list_do(uuid, bigint, jsonb)',
$a$fiscal_year')));
END$a$,
$a$fiscal_year')
     AND (nullif(p ->> 'period_end', '') IS NULL OR a.valid_to::text = p ->> 'period_end')));
END$a$],
    ['public.tfai_office_area_set_do(uuid, bigint, jsonb)',
$a$ 'fiscal_year'$a$,
$a$| ARRAY['fiscal_year', 'period_end']$a$],
    ['public.tfai_office_area_set_do(uuid, bigint, jsonb)',
$a$a.valid_to):$a$,
$a$a.valid_from):$a$],
    ['public.tfai_office_area_use(tfai_office_area, bigint)',
$a$tfai_office_area_spec(a));
  PERFORM$a$,
$a$tfai_office_area_spec(a),
    (SELECT f.id FROM public.tfai_fiscal_period f WHERE f.company_id = a.company_id AND f.status <> 'WITHDRAWN' AND f.start_date = a.valid_from AND f.end_date = a.valid_to));
  PERFORM$a$],
    ['public.tfai_output_list_do(uuid, bigint, jsonb)',
$a$
BEGIN
  PERFORM$a$,
$a$
DECLARE
  per public.tfai_fiscal_period;
BEGIN
  PERFORM$a$],
    ['public.tfai_output_list_do(uuid, bigint, jsonb)',
$a$}';
  END IF$a$,
$a$}';
  END IF;
  IF p ? 'period_end' THEN per := public.tfai_output_period(p_company, p - 'report'); END IF$a$],
    ['public.tfai_output_list_do(uuid, bigint, jsonb)',
$a$::int) AND ($a$,
$a$::int)
                    AND (per.id IS NULL OR o.period_id = per.id OR (o.period_id IS NULL AND o.fiscal_year = public.tfai_fiscal_year_no(per))) AND ($a$],
    ['public.tfai_output_period(uuid, jsonb)',
$a$;
BEGIN
  IF $a$,
$a$;
  v_year int;
BEGIN
  IF (p ? 'fiscal_year' OR v_end IS NULL) AND $a$],
    ['public.tfai_output_period(uuid, jsonb)',
$a$END IF;
  SELECT jsonb_agg$a$,
$a$END IF;
  v_year := (p ->> 'fiscal_year')::int;  -- the year in which the fiscal year begins (R-162); the last day alone names it too
  SELECT jsonb_agg$a$],
    ['public.tfai_output_period(uuid, jsonb)',
$a$extract(year FROM f.end_date) = (p ->> 'fiscal_year')::int$a$,
$a$(v_year IS NULL OR public.tfai_fiscal_year_no(f) = v_year)$a$],
    ['public.tfai_output_period(uuid, jsonb)',
$a$v_ends IS NULL THEN$a$,
$a$v_ends IS NULL AND v_year IS NOT NULL THEN$a$],
    ['public.tfai_output_request_do(uuid, bigint, jsonb)',
$a$v_sha text;
  v_variant text := '';
  o $a$,
$a$v_sha text;
  o $a$],
    ['public.tfai_output_request_do(uuid, bigint, jsonb)',
$a$p_company, p);
    IF p ? 'period_end' THEN v_variant := 'to ' || (p ->> 'period_end'); END IF;
  ELSIF$a$,
$a$p_company, p);
  ELSIF$a$],
    ['public.tfai_output_request_do(uuid, bigint, jsonb)',
$a$WHEN k.basis = 'NONE' THEN 0$a$,
$a$k.basis WHEN 'NONE' THEN 0 WHEN 'FISCAL' THEN public.tfai_fiscal_year_no(per)$a$],
    ['public.tfai_output_request_do(uuid, bigint, jsonb)',
$a$x.fiscal_year = v_year AND x.variant = v_variant$a$,
$a$public.tfai_output_line(x) = coalesce(per.id::text, v_year::text) AND x.variant = ''$a$],
    ['public.tfai_output_request_do(uuid, bigint, jsonb)',
$a$v_variant, v_spec$a$,
$a$'', v_spec, per.id$a$],
    ['public.tfai_payroll_calculate_do(uuid, bigint, jsonb)',
$a$(l, t));
   $a$,
$a$(l, t), (public.tfai_fiscal_period_at(p_company, t.pay_date)).id);
   $a$],
    ['public.tfai_payroll_calculate_do(uuid, bigint, jsonb)',
$a$tfai_period_summary_spec(t));
   $a$,
$a$tfai_period_summary_spec(t), (public.tfai_fiscal_period_at(p_company, t.pay_date)).id);
   $a$],
    ['public.tfai_payroll_fiscal_year(uuid, date)',
$a$FROM y.b)::int$a$,
$a$FROM y.a)::int$a$],
    ['public.tfai_payroll_period_open_do(uuid, bigint, jsonb)',
$a$name'));
   $a$,
$a$name'), (public.tfai_fiscal_period_at(p_company, t.pay_date)).id);
   $a$],
    ['public.tfai_payroll_status_do(uuid, bigint, jsonb)',
$a$v_year int;
  v_day$a$,
$a$v_year int;
  v_last date;
  v_day$a$],
    ['public.tfai_payroll_status_do(uuid, bigint, jsonb)',
$a$ p ? 'period_id$a$,
$a$ p ? 'period_end' THEN
    v_last := (public.tfai_output_period(p_company, jsonb_strip_nulls(jsonb_build_object('fiscal_year', p -> 'year', 'period_end', p -> 'period_end')))).end_date;
  END IF;
  IF p ? 'period_id$a$],
    ['public.tfai_payroll_status_do(uuid, bigint, jsonb)',
$a$v_one), v_today$a$,
$a$v_one), v_last, v_today$a$],
    ['public.tfai_payroll_status_do(uuid, bigint, jsonb)',
$a$FROM y.b)::int$a$,
$a$FROM y.a)::int$a$],
    ['public.tfai_payroll_status_do(uuid, bigint, jsonb)',
$a$.b) = v_year;$a$,
$a$.a) = v_year AND (v_last IS NULL OR y.b = v_last);$a$],
    ['public.tfai_register_account_gaps(uuid, tfai_fiscal_period)',
$a$tfai_register_now(p_company, 'ASSET'$a$,
$a$tfai_register_at(p_company, 'ASSET', per.end_date$a$],
    ['public.tfai_register_check(uuid, uuid, text, jsonb, integer)',
$a$NOT_A_YEAR_END', p_kind$a$,
$a$NOT_A_YEAR_END', (p_kind$a$],
    ['public.tfai_register_check(uuid, uuid, text, jsonb, integer)',
$a$TAX_LINE') AND $a$,
$a$TAX_LINE') OR (p_kind = 'RETURN' AND c ? 'year_end')) AND $a$],
    ['public.tfai_register_fields()',
$a$RETURN', 30, 'note$a$,
$a$RETURN', 6, 'year_end', 'DATE', false), ('RETURN', 30, 'note$a$],
    ['public.tfai_register_key(text, jsonb)',
$a$) || '|' || (c ->> 'year'$a$,
$a$) || '|' || coalesce(c ->> 'year_end', c ->> 'year'$a$],
    ['public.tfai_register_list_do(uuid, bigint, jsonb)',
$a$jsonb_agg(public.tfai_register_json(p_company, e, per) ORDER BY k.n, e.id)$a$,
$a$jsonb_agg(public.tfai_register_json(p_company, e, per) || CASE WHEN EXISTS (SELECT 1 FROM public.tfai_register_entry n WHERE n.company_id = p_company AND n.item_id = e.item_id AND n.version_no > e.version_no) THEN '{"later": true}'::jsonb ELSE '{}'::jsonb END ORDER BY k.n, e.id)$a$],
    ['public.tfai_register_list_do(uuid, bigint, jsonb)',
$a$CROSS JOIN LATERAL public.tfai_register_now(p_company, k.kind) e)$a$,
$a$CROSS JOIN LATERAL public.tfai_register_at(p_company, k.kind, CASE WHEN k.kind NOT IN ('CRA', 'RETURN', 'TAX_LINE') THEN per.end_date END) e)$a$],
    ['public.tfai_register_list_do(uuid, bigint, jsonb)',
$a$ extract(year FROM f.end_date)::int,$a$,
$a$ public.tfai_fiscal_year_no(f),$a$],
    ['public.tfai_register_list_do(uuid, bigint, jsonb)',
$a$extract(year FROM per.end_date)::int$a$,
$a$public.tfai_fiscal_year_no(per)$a$],
    ['public.tfai_register_list_do(uuid, bigint, jsonb)',
$a$ extract(year FROM f.end_date)::int)$a$,
$a$ public.tfai_fiscal_year_no(f))$a$],
    ['public.tfai_register_name(text, jsonb)',
$a$' ' || (c ->> 'year'$a$,
$a$coalesce(' to ' || (c ->> 'year_end'), ' ' || (c ->> 'year')$a$],
    ['public.tfai_register_problems(uuid, tfai_fiscal_period)',
$a$tfai_register_now(p_company, 'ASSET'$a$,
$a$tfai_register_at(p_company, 'ASSET', per.end_date$a$],
    ['public.tfai_register_set_do(uuid, bigint, jsonb)',
$a$      -- one$a$,
$a$      IF v_kind = 'RETURN' THEN c := public.tfai_register_return_year(p_company, c, x -> 'values', n); END IF;
      -- one$a$],
    ['public.tfai_report_assets(uuid, integer, tfai_fiscal_period)',
$a$tfai_register_now(p_company, 'ASSET'$a$,
$a$tfai_register_at(p_company, 'ASSET', per.end_date$a$],
    ['public.tfai_tax_calc(uuid, tfai_fiscal_period)',
$a$tfai_register_now(p_company, 'ASSET'$a$,
$a$tfai_register_at(p_company, 'ASSET', per.end_date$a$],
    ['public.tfai_tax_gains(uuid, tfai_fiscal_period)',
$a$tfai_register_now(p_company, 'ASSET'$a$,
$a$tfai_register_at(p_company, 'ASSET', per.end_date$a$],
    ['public.tfai_tax_returns(uuid, tfai_fiscal_period)',
$a$T2', extract(year FROM per.end_date)::int, per$a$,
$a$T2', public.tfai_fiscal_year_no(per), per$a$],
    ['public.tfai_tax_returns(uuid, tfai_fiscal_period)',
$a$GST_HST', extract(year FROM per.end_date)::int, per$a$,
$a$GST_HST', public.tfai_fiscal_year_no(per), per$a$],
    ['public.tfai_tax_returns(uuid, tfai_fiscal_period)',
$a$(x.content ->> 'year')::int = r.year$a$,
$a$CASE WHEN r.type IN ('T2', 'GST_HST') AND x.content ? 'year_end' THEN x.content ->> 'year_end' = per.end_date::text ELSE (x.content ->> 'year')::int = r.year END$a$],
    ['public.tfai_tax_worksheets_do(uuid, bigint, jsonb)',
$a$? 'fiscal_year' $a$,
$a$?| ARRAY['fiscal_year', 'period_end'] $a$],
    ['public.tfai_tax_worksheets_do(uuid, bigint, jsonb)',
$a$extract(year FROM per.end_date)::int$a$,
$a$public.tfai_fiscal_year_no(per)$a$],
    ['public.tfai_year_check_do(uuid, bigint, jsonb)',
$a$extract(year FROM per.end_date)::int$a$,
$a$public.tfai_fiscal_year_no(per)$a$],
    ['public.tfai_year_files_do(uuid, bigint, jsonb)',
$a$extract(year FROM per.end_date)::int$a$,
$a$public.tfai_fiscal_year_no(per), 'period_end', per.end_date$a$],
    ['public.tfai_year_files_do(uuid, bigint, jsonb)',
$a$, v_ask || CASE WHEN p ? 'period_end' THEN jsonb_build_object('period_end', p -> 'period_end') ELSE '{}'::jsonb END || jsonb_build_object$a$,
$a$, v_ask || jsonb_build_object$a$],
    ['public.tfai_year_files_do(uuid, bigint, jsonb)',
$a$company_id, fiscal_year,$a$,
$a$company_id, period_id, fiscal_year,$a$],
    ['public.tfai_year_files_do(uuid, bigint, jsonb)',
$a$p_company, (v_ask$a$,
$a$p_company, per.id, (v_ask$a$],
    ['public.tfai_year_files_do(uuid, bigint, jsonb)',
$a$, fiscal_year) $a$,
$a$, period_id) $a$],
    ['public.tfai_year_lock_json(uuid, tfai_fiscal_period)',
$a$e.content ->> 'year' = extract(year FROM per.end_date)::text$a$,
$a$CASE WHEN e.content ? 'year_end' THEN e.content ->> 'year_end' = per.end_date::text ELSE e.content ->> 'year' = public.tfai_fiscal_year_no(per)::text END$a$],
    ['public.tfai_year_lock_json(uuid, tfai_fiscal_period)',
$a$extract(year FROM per.end_date)::int$a$,
$a$public.tfai_fiscal_year_no(per), 'year_name', per.year_name$a$],
    ['public.tfai_year_lock_list_do(uuid, bigint, jsonb)',
$a$ 'fiscal_year'$a$,
$a$| ARRAY['fiscal_year', 'period_end']$a$],
    ['public.tfai_year_lock_row()',
$a$extract(year FROM v_end)::int$a$,
$a$coalesce((SELECT public.tfai_fiscal_year_no(f) FROM public.tfai_fiscal_period f WHERE f.company_id = c AND f.status <> 'WITHDRAWN' AND f.end_date = v_end), extract(year FROM v_end)::int)$a$],
    ['public.tfai_output_json(public.tfai_output)',
$a$ IMMUTABLE
$a$,
$a$ STABLE
$a$],
    ['public.tfai_output_json(public.tfai_output)',
$a$'fiscal_year', o.fiscal_year, 'version', o.version_no,$a$,
$a$'fiscal_year', o.fiscal_year, 'year_name', nullif(o.year_name, ''),
    'period_end', (SELECT f.end_date FROM public.tfai_fiscal_period f WHERE f.company_id = o.company_id AND f.id = o.period_id), 'out_of_date', CASE WHEN public.tfai_output_outdated(o) THEN true END, 'version', o.version_no,$a$],
    ['public.tfai_call_entry_app(jsonb, text, text)',
$a$'line_correct', 'adjustment_place_set') THEN$a$,
$a$'line_correct', 'adjustment_place_set', 'year_review', 'year_review_set') THEN$a$],
    ['public.tfai_log_rule(text, jsonb)',
$a$      ('ADJUSTMENT_PLACE_SET', 'EVENT', true,$a$,
$a$      ('YEAR_REVIEWED', 'EVENT', true, 'Fiscal year ' || coalesce(d ->> 'year', '') || ' reviewed.'),
      ('YEAR_REVIEW_WITHDRAWN', 'EVENT', true, 'The review of fiscal year ' || coalesce(d ->> 'year', '') || ' was taken back: ' || coalesce(d ->> 'reason', '') || '.'),
      ('ADJUSTMENT_PLACE_SET', 'EVENT', true,$a$],
    ['public.tfai_refusal_detail(text)',
$a$'until', 'final_until', 'year', 'allowed'$a$,
$a$'until', 'final_until', 'year', 'fiscal_year', 'period_end', 'allowed'$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1];
      EXIT WHEN f = '';
      d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN
      RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2];
    END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;
DROP FUNCTION public.tfai_output_order(uuid, bigint, text, integer, text, jsonb);  -- its callers name the fiscal year now

REVOKE ALL ON FUNCTION
  public.tfai_fiscal_year_no(public.tfai_fiscal_period),
  public.tfai_fiscal_period_name(),
  public.tfai_output_line(public.tfai_output),
  public.tfai_fiscal_period_moved(uuid, uuid, date, date),
  public.tfai_year_relabel(uuid, jsonb),
  public.tfai_output_order(uuid, bigint, text, int, text, jsonb, uuid),
  public.tfai_output_outdated(public.tfai_output),
  public.tfai_register_return_year(uuid, jsonb, jsonb, int),
  public.tfai_year_closed(uuid, public.tfai_fiscal_period),
  public.tfai_year_rates(uuid, public.tfai_fiscal_period),
  public.tfai_year_open(uuid, public.tfai_fiscal_period),
  public.tfai_year_open_counts(jsonb),
  public.tfai_year_old_rates(uuid, public.tfai_fiscal_period),
  public.tfai_year_facts(uuid, public.tfai_fiscal_period),
  public.tfai_year_review_last(uuid, uuid),
  public.tfai_year_stage(uuid, public.tfai_fiscal_period),
  public.tfai_year_review_json(uuid, public.tfai_fiscal_period),
  public.tfai_year_review_do(uuid, bigint, jsonb),
  public.tfai_tool_year_review(jsonb),
  public.tfai_year_review_set_do(uuid, bigint, jsonb),
  public.tfai_decision_subject_year_review(uuid, jsonb),
  public.tfai_tool_year_review_set(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
  public.tfai_year_review_do(uuid, bigint, jsonb),
  public.tfai_tool_year_review(jsonb),
  public.tfai_year_review_set_do(uuid, bigint, jsonb),
  public.tfai_tool_year_review_set(jsonb) TO tfai_app;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, description)
VALUES ('year_review', 'tfai_tool_year_review', true, 'DENY_YEAR_REVIEW', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{fiscal_year,period_end}', '{}', 'NO',
        'The state of the fiscal years: OPEN, REVIEWED, FILED or CLOSED. With fiscal_year or period_end one year: everything that is still open before it can be marked as reviewed, each point with what leads to it, the amounts at an old exchange rate, the last review and whether something changed after it.'),
       ('year_review_set', 'tfai_tool_year_review_set', true, 'DENY_YEAR_REVIEW_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{act,fiscal_year,period_end,note}', '{}', 'NO',
        'Mark a fiscal year as reviewed (act REVIEWED), once a year: refused while a point of year_review is open. The mark is out of date as soon as something of the year changes. act WITHDRAWN takes it back and needs the reason in note.');
INSERT INTO public.tfai_user_decision_tool (tool, subject_fn, delivered_by) VALUES ('year_review_set', 'tfai_decision_subject_year_review', 'NEXT-3-YEAR');
UPDATE public.tfai_tool SET params = params || '{period_end}'::text[] WHERE name = ANY ('{output_list,payroll_status,check_list,ledger_papers}');
UPDATE public.tfai_tool SET description = replace(description, 'fiscal_year is the year in which the fiscal year ends;', 'fiscal_year is the year in which the fiscal year begins;') WHERE name = 'output_request';
UPDATE public.tfai_tool SET description = replace(description, 'only when two fiscal years end in one calendar year.', 'when two fiscal years begin in one calendar year.') WHERE name = 'output_request';
UPDATE public.tfai_tool SET description = replace(description, '(year = the year in which it ends; without it the present one)', '(year = the year in which it begins, period_end when two begin in one calendar year; without both the present one)') WHERE name = 'payroll_status';
UPDATE public.tfai_tool SET description = replace(description, 'The last result of a check (what, fiscal_year)', 'The last result of a check (what, fiscal_year or period_end)') WHERE name = 'check_list';

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 64;
UPDATE public.tfai_instance SET schema_head = 64;
DO $cls$
DECLARE v jsonb := tfai_bk.class_check();
BEGIN
  IF jsonb_array_length(v -> 'missing') > 0 OR jsonb_array_length(v -> 'stale') > 0 THEN RAISE EXCEPTION 'E-BK-CLASS-MISSING: %', v; END IF;
END
$cls$;
