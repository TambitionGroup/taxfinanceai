-- SPDX-FileCopyrightText: 2026 TambitionGroup
-- SPDX-License-Identifier: Apache-2.0
-- The full pass over the whole version (TFAI-DEC-NEXT-008): what the review of each block found in functions of the database. Every change is one exact text in place of another; pass_reverse.sql takes each of them back.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DO $do$ DECLARE x text[]; f text; d text; pairs text[] := ARRAY[
    -- a statement that stopped is corrected beside its own balances too
    ['public.tfai_line_confirm_list_do(uuid,bigint,jsonb)', $a$'reason', s.wait, 'currency', s.currency, 'difference_minor'$a$,
      $a$'reason', s.wait, 'currency', s.currency, 'opening_minor', s.opening_minor, 'closing_minor', s.closing_minor, 'difference_minor'$a$],
    -- the sums of a statement are those of the whole statement, so that they fit its balances; lines outside the days shown are named
    ['public.tfai_line_confirm_list_do(uuid,bigint,jsonb)', $a$  g AS MATERIALIZED (  -- the lines shown,$a$,
      $a$  o AS MATERIALIZED (  -- the other lines of a statement that begins before the days shown, or ends after them
    SELECT q.* FROM s CROSS JOIN LATERAL public.tfai_line_confirm_rows(p_company, NULL, NULL, s.account_id, s.id) q WHERE s.wait IS NULL AND (s.period_start < v_from OR s.period_end > v_to) AND (q.posted_on < v_from OR q.posted_on > v_to)),
  g AS MATERIALIZED (  -- the lines shown,$a$],
    ['public.tfai_line_confirm_list_do(uuid,bigint,jsonb)', $a$'lines', z.lines, 'waiting', z.waiting) ORDER BY$a$,
      $a$'lines', z.lines, 'waiting', z.waiting)
                       || CASE WHEN z.others > 0 THEN jsonb_build_object('others', z.others, 'others_waiting', z.others_waiting) ELSE '{}'::jsonb END ORDER BY$a$],
    ['public.tfai_line_confirm_list_do(uuid,bigint,jsonb)', $a$count(*) AS lines, count(*) FILTER (WHERE r.confirmation_id IS NULL) AS waiting
                                                  FROM r WHERE r.statement_id = s.id) z$a$,
      $a$count(*) FILTER (WHERE r.shown) AS lines, count(*) FILTER (WHERE r.shown AND r.confirmation_id IS NULL) AS waiting,
                                                       count(*) FILTER (WHERE NOT r.shown) AS others, count(*) FILTER (WHERE NOT r.shown AND r.confirmation_id IS NULL) AS others_waiting
                                                  FROM (SELECT r.statement_id, r.in_minor, r.out_minor, r.confirmation_id, true AS shown FROM r UNION ALL SELECT o.statement_id, o.in_minor, o.out_minor, o.confirmation_id, false FROM o) r WHERE r.statement_id = s.id) z$a$],
    -- the area Banking names the lines of a statement that wait in another year
    ['public.tfai_area_banking_do(uuid,bigint,jsonb)', $a$count(*) AS lines, count(*) FILTER (WHERE t.confirmation_id IS NULL) AS waiting FROM public.tfai_line_confirm_rows(p_company, v_from, v_to, NULL, NULL) t GROUP BY 1)$a$,
      $a$count(*) FILTER (WHERE t.inside) AS lines, count(*) FILTER (WHERE t.inside AND t.confirmation_id IS NULL) AS waiting, count(*) FILTER (WHERE NOT t.inside AND t.confirmation_id IS NULL) AS others_waiting
            FROM (SELECT q.statement_id, q.confirmation_id, q.posted_on BETWEEN coalesce(v_from, '-infinity') AND coalesce(v_to, 'infinity') AS inside
                    FROM public.tfai_line_confirm_rows(p_company, (SELECT min(y.period_start) FROM y), (SELECT max(y.period_end) FROM y), NULL, NULL) q) t GROUP BY 1)$a$],
    ['public.tfai_area_banking_do(uuid,bigint,jsonb)', $a$'waiting', nullif(l.waiting, 0), 'problem'$a$,
      $a$'waiting', nullif(l.waiting, 0), 'others_waiting', nullif(l.others_waiting, 0), 'problem'$a$],
    -- an amount or a text that cannot be read is refused with its line, so that the page marks the field
    ['public.tfai_line_correct_do(uuid,bigint,jsonb)', $a$IF q ? 'amount' THEN n.amount_minor := public.tfai_parse_minor(q ->> 'amount', st.currency); END IF;$a$,
      $a$IF q ? 'amount' THEN
      BEGIN n.amount_minor := public.tfai_parse_minor(q ->> 'amount', st.currency);
      EXCEPTION WHEN SQLSTATE 'TFA01' THEN PERFORM public.tfai_refuse(SQLERRM, jsonb_build_object('row', o.line_no, 'field', 'amount')); END;
    END IF;$a$],
    ['public.tfai_line_correct_do(uuid,bigint,jsonb)', $a$IF q ? 'description' THEN n.description := left(public.tfai_mask_digits(public.tfai_note_text(q, 'description', 500)), 500); END IF;$a$,
      $a$IF q ? 'description' THEN
      BEGIN n.description := left(public.tfai_mask_digits(public.tfai_note_text(q, 'description', 500)), 500);
      EXCEPTION WHEN SQLSTATE 'TFA01' THEN PERFORM public.tfai_refuse(SQLERRM, jsonb_build_object('row', o.line_no, 'field', 'description')); END;
    END IF;$a$],
    -- the rows before the first year that have no answer stand first, so that the limit of the list hides none of them
    ['public.tfai_year_import_list_do(uuid,bigint,jsonb)', $a$(SELECT * FROM public.tfai_early_rows(p_company) q ORDER BY q.ord LIMIT 1000) e$a$,
      $a$(SELECT * FROM public.tfai_early_rows(p_company) q ORDER BY (q.answer IS NOT NULL), q.ord LIMIT 1000) e$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1]; EXIT WHEN f = ''; d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2]; END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END $do$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
-- the import of a year accepts what waits in the Inbox, and a ledger report that an AI read counts from its confirmation on: both are for the CPA first, as the Inbox and every other value of an AI are
UPDATE public.tfai_tool SET allowed_to = 'CPA_FIRST' WHERE name = ANY ('{year_import,ledger_reading_confirm}');
