-- Reverse of statement_accept.sql: no reading is used without the user's confirmation, and the functions are as at schema
-- head 48. Statements already imported stay; the values they came from wait for the user's confirmation again. The record
-- of the second readings is dropped with its table.
DELETE FROM public.tfai_tool WHERE name = 'extraction_verify';
UPDATE public.tfai_tool SET description = replace(description,
         ' A bank or card statement needs no confirmation once extraction_verify accepted it.', '')
 WHERE name = 'extraction_submit';

GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;
DO $do$
DECLARE
  d text;
  f text;
  x text[];
  pairs text[] := ARRAY[
    ['public.tfai_value_usable(uuid)',
$a$                                       AND CASE WHEN r.method <> 'PARSER' THEN  -- an accepted reading: OD-109
                                         public.tfai_second_reading_holds(r.company_id, r.id) ELSE
                                       NOT EXISTS ($a$,
$a$                                       AND r.method = 'PARSER'
                                       AND NOT EXISTS ($a$],
    ['public.tfai_value_usable(uuid)',
$a$                                                                         'BALANCE_FAILED')) END
$a$,
$a$                                                                         'BALANCE_FAILED'))
$a$],
    ['public.tfai_extraction_json(uuid)',
$a$'task_id', r.created_by_task, 'created_at', r.created_at,
    'second_reading', public.tfai_second_reading_json(r.company_id, r.id),
$a$,
$a$'task_id', r.created_by_task, 'created_at', r.created_at,
$a$],
    ['public.tfai_extraction_get_do(uuid, jsonb)',
$a$'pending', q.pending,
                                          'second_reading', public.tfai_second_reading_json(p_company, q.id)) ORDER BY q.seq DESC)$a$,
$a$'pending', q.pending) ORDER BY q.seq DESC)$a$],
    ['public.tfai_statement_from_reading(jsonb)',
$a$  v_wait := public.tfai_second_reading_accept(v_cid, public.tfai_ctx_user_id(), public.tfai_uuid(p ->> 'record_id'));  -- OD-109
  rd := public.tfai_statement_reading_do(v_cid, public.tfai_uuid(p ->> 'record_id'));
$a$,
$a$  rd := public.tfai_statement_reading_do(v_cid, public.tfai_uuid(p ->> 'record_id'));
$a$],
    ['public.tfai_statement_from_reading(jsonb)',
$a$  v_func text;
  v_wait jsonb;
BEGIN
$a$,
$a$  v_func text;
BEGIN
$a$],
    ['public.tfai_statement_from_reading(jsonb)',
$a$PERFORM public.tfai_refuse('E-VALUE-UNCONFIRMED', jsonb_build_object('field', 'record_id')
      || CASE WHEN v_wait ->> 0 IS NOT NULL THEN jsonb_build_object('reason', v_wait ->> 0) ELSE '{}'::jsonb END);$a$,
$a$PERFORM public.tfai_refuse('E-VALUE-UNCONFIRMED', jsonb_build_object('field', 'record_id'));$a$],
    ['public.tfai_statement_from_reading(jsonb)',
$a$  IF public.tfai_second_reading_account(v_cid, public.tfai_ctx_user_id(), public.tfai_uuid(p ->> 'record_id')) <> acct.id THEN
    PERFORM public.tfai_refuse('E-VALUE-UNCONFIRMED', '{"field": "account_id", "reason": "ACCEPTED_FOR_ANOTHER_ACCOUNT"}'::jsonb);
  END IF;
  IF (rd ->> 'kind' = 'CARD_STATEMENT') <> (acct.kind = 'CARD') THEN
$a$,
$a$  IF (rd ->> 'kind' = 'CARD_STATEMENT') <> (acct.kind = 'CARD') THEN
$a$],
    ['public.tfai_statement_verify_do(uuid, uuid, boolean)',
$a$AND period_start < st.period_start
     AND period_end <= st.period_start  -- a shared day: UL-068
$a$,
$a$AND period_end < st.period_start
$a$],
    ['public.tfai_statement_verify_do(uuid, uuid, boolean)',
$a$AND period_end > st.period_end
     AND period_start >= st.period_end
$a$,
$a$AND period_start > st.period_end
$a$],
    ['public.tfai_statement_gap_fill()',
$a$AND nx.period_start >= NEW.period_end AND nx.period_end > NEW.period_end
$a$,
$a$AND nx.period_start > NEW.period_end
$a$],
    ['public.tfai_statement_gap_fill()',
$a$AND m.period_end <= nx.period_start AND m.period_start < nx.period_start)$a$,
$a$AND m.period_end < nx.period_start)$a$],
    ['public.tfai_statement_chain(uuid, uuid)',
$a$&& daterange(st.period_start, st.period_end, '[]')
              AND NOT public.tfai_statement_abuts(m, st) AND NOT public.tfai_statement_abuts(st, m)  -- UL-068
$a$,
$a$&& daterange(st.period_start, st.period_end, '[]')
$a$],
    ['public.tfai_statement_coverage_check()',
$a$AND s.period_start <= NEW.period_end AND s.period_end >= NEW.period_start
              AND NOT public.tfai_statement_abuts(s, NEW) AND NOT public.tfai_statement_abuts(NEW, s)  -- UL-068
$a$,
$a$AND s.period_start <= NEW.period_end AND s.period_end >= NEW.period_start
$a$],
    ['public.tfai_expected_slot(uuid, uuid, text, uuid, text, date, date)',
$a$ELSIF v_prev_end IS NOT NULL AND s.period_start <= v_prev_end
            AND NOT EXISTS (SELECT 1 FROM public.tfai_statement a, public.tfai_statement b  -- UL-068
                             WHERE a.company_id = p_company AND a.account_id = p_account AND a.period_end = v_prev_end
                               AND b.company_id = p_company AND b.id = s.id AND public.tfai_statement_abuts(a, b)) THEN$a$,
$a$ELSIF v_prev_end IS NOT NULL AND s.period_start <= v_prev_end THEN$a$],
    ['public.tfai_tool_statement_coverage(jsonb)',
$a$ELSIF v_max IS NOT NULL AND s.period_start <= v_max
          AND NOT (SELECT public.tfai_statement_abuts(a, b) FROM public.tfai_statement a, public.tfai_statement b  -- UL-068
                    WHERE a.id = v_max_id AND b.id = s.id) THEN$a$,
$a$ELSIF v_max IS NOT NULL AND s.period_start <= v_max THEN$a$],
    ['public.tfai_recon_inputs_wp05(uuid, uuid, date)',
$a$WHERE s.period_start <= v_me AND s.period_end >= v_me
     -- the month ends on a day two statements share: the later one has the day's lines (UL-068)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_recon_statements(p_company, p_account) n
                      WHERE n.period_start = v_me AND public.tfai_statement_abuts(s, n))
   ORDER BY$a$,
$a$WHERE s.period_start <= v_me AND s.period_end >= v_me ORDER BY$a$]];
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

DROP FUNCTION public.tfai_tool_extraction_verify(jsonb), public.tfai_extraction_verify_do(uuid, bigint, jsonb),
  public.tfai_second_reading_account(uuid, bigint, uuid),
  public.tfai_second_reading_accept(uuid, bigint, uuid), public.tfai_second_reading_check(uuid, uuid),
  public.tfai_second_reading_json(uuid, uuid), public.tfai_second_reading_holds(uuid, uuid),
  public.tfai_reading_same(text, text, text), public.tfai_statement_abuts(public.tfai_statement, public.tfai_statement);
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
DROP TABLE public.tfai_second_reading;
SET LOCAL ROLE tfai_svc;
DROP FUNCTION public.tfai_second_reading_guard();
RESET ROLE;
DELETE FROM tfai_bk.table_class WHERE tbl = 'tfai_second_reading';

-- CSV@4 is the active parser again; the row of CSV@5 stays, retired, with any PARSER records that name it
UPDATE public.tfai_parser SET status = 'RETIRED' WHERE id = 'CSV' AND version = 5;
UPDATE public.tfai_parser SET status = 'ACTIVE' WHERE id = 'CSV' AND version = 4;

ALTER TABLE public.tfai_instance ALTER COLUMN schema_head SET DEFAULT 48;
UPDATE public.tfai_instance SET schema_head = 48;
