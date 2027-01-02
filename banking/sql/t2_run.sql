-- SPDX-FileCopyrightText: 2026 TambitionGroup
-- SPDX-License-Identifier: Apache-2.0
-- Step 7 of the next version: the lines of the T2 draft as the forms of the CRA have them (R-249, 12.30). docs/design/TFAI_T2_Line_Table.csv holds every line that the draft prints,
-- with its form, the revision that was read and the name on the form; a test compares them.
-- Schedule 1 has line 104 for tangible and line 106 for intangible assets: two lines instead of one sum, with the same total. Schedule 4 states capital losses in full, with the
-- lines 200 to 280; the register of tax balances keeps one half. Schedule 7 names line 082, Schedule 8 shows column 205, Schedule 141 names the lines of its questions.
-- Page 3 of the return names the lines 313 to 355: a line 312 is not on the form that was read.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

DO $do$ DECLARE x text[]; f text; d text; pairs text[] := ARRAY[
    ['public.tfai_tax_calc(uuid,tfai_fiscal_period)', $a$v_amort := public.tfai_tax_gifi(tb, '{8570,8670}');$a$, $a$v_amort := public.tfai_tax_gifi(tb, '{8670}');$a$],
    ['public.tfai_tax_calc(uuid,tfai_fiscal_period)', $a$(4, '104', 'Amortization of tangible and intangible assets', v_amort, 'GIFI 8570 and 8670, added'),$a$,
      $a$(4, '104', 'Amortization of tangible assets', v_amort, 'GIFI 8670, added'), (4.5, '106', 'Amortization of intangible assets', public.tfai_tax_gifi(tb, '{8570}'), 'GIFI 8570, added'),$a$],
    ['public.tfai_tax_calc(uuid,tfai_fiscal_period)', $a$IN ('A', '101', '102', '104', '111',$a$, $a$IN ('A', '101', '102', '104', '106', '111',$a$],
    ['public.tfai_form_pages(tfai_fiscal_period,jsonb,jsonb)', $a$'312 to 355'$a$, $a$'313 to 355'$a$],
    ['public.tfai_form_schedule_7(jsonb)', $a$public.tfai_form_row('T', '092', 'Aggregate investment income',$a$,
      $a$public.tfai_form_row('', '082', 'Deduct: losses from property', NULL, NULL, 'The records do not separate them. The CPA enters them when they apply'), public.tfai_form_row('T', '092', 'Aggregate investment income',$a$],
    ['public.tfai_form_schedule_8(jsonb)', $a$225 Of them accelerated:MONEY|207 Proceeds:MONEY$a$, $a$225 Of them accelerated:MONEY|205 Adjustments:MONEY|207 Proceeds:MONEY$a$],
    ['public.tfai_form_schedule_8(jsonb)', $a$(l ->> 'aiip')::bigint + (l ->> 'riip')::bigint, l -> 'out'$a$, $a$(l ->> 'aiip')::bigint + (l ->> 'riip')::bigint, NULL, l -> 'out'$a$],
    ['public.tfai_form_schedule_8(jsonb)', $a$sum((l ->> 'aiip')::bigint + (l ->> 'riip')::bigint), sum((l ->> 'out')::bigint)$a$, $a$sum((l ->> 'aiip')::bigint + (l ->> 'riip')::bigint), NULL, sum((l ->> 'out')::bigint)$a$],
    ['public.tfai_form_schedule_8(jsonb)', $a$'Lines 107, 404 and 403 of Schedule 1'$a$, $a$'Lines 107, 404 and 403 of Schedule 1. Column 205 is entered by the CPA when it applies'$a$],
    -- a capital loss in full: the register and line 332 hold one half of it
    ['public.tfai_form_schedule_4(jsonb)', $a$coalesce((w ->> 'caploss_open')::bigint, 0) AS co, round(greatest(-(x ->> 'net_gain')::bigint, 0) * 0.5)::bigint AS cy, (w ->> 'caploss')::bigint AS cu FROM w)$a$,
      $a$2 * coalesce((w ->> 'caploss_open')::bigint, 0) AS co, greatest(-(x ->> 'net_gain')::bigint, 0) AS cy, 2 * (w ->> 'caploss')::bigint AS cu FROM w)$a$],
    ['public.tfai_form_schedule_4(jsonb)', $a$'Net capital losses, one half of the capital loss'$a$, $a$'Capital losses, in full'$a$],
    ['public.tfai_form_schedule_4(jsonb)', $a$public.tfai_form_row('', '', 'Balance at the start of the year', NULL, v.co, 'Register of tax balances, confirmed balances only')$a$,
      $a$public.tfai_form_row('', '200', 'Balance at the start of the year', NULL, v.co, 'Twice the net capital loss in the register of tax balances, confirmed balances only')$a$],
    ['public.tfai_form_schedule_4(jsonb)', $a$public.tfai_form_row('', '', 'Loss of the year', NULL, v.cy, 'One half of the net loss on the disposals of the year')$a$,
      $a$public.tfai_form_row('', '210', 'Loss of the year', NULL, v.cy, 'Net loss on the disposals of the year')$a$],
    ['public.tfai_form_schedule_4(jsonb)', $a$public.tfai_form_row('', '', 'Deduct: used in this year', NULL, CASE WHEN calc THEN v.cu END, 'Line 332')$a$,
      $a$public.tfai_form_row('', '225', 'Deduct: used in this year', NULL, CASE WHEN calc THEN v.cu END, 'Twice line 332 of the return')$a$],
    ['public.tfai_form_schedule_4(jsonb)', $a$public.tfai_form_row('T', '', 'Balance at the end of the year', NULL, CASE WHEN calc THEN v.co + v.cy - v.cu END$a$, $a$public.tfai_form_row('T', '280', 'Balance at the end of the year', NULL, CASE WHEN calc THEN v.co + v.cy - v.cu END$a$],
    ['public.tfai_form_schedule_4(jsonb)', $a$public.tfai_form_row('', '', 'The form states capital losses in full. A capital loss carried back is entered by the CPA.', NULL, NULL, 'The CPA answers')$a$,
      $a$public.tfai_form_row('', '951 to 953', 'Deduct: carried back to one of the three years before', NULL, NULL, 'The CPA enters it when it applies, in full')$a$],
    ['public.tfai_form_schedule_141(jsonb)', $a$'Part 1, the person who prepared or reported on the financial statements'$a$, $a$'Part 1, the person primarily involved with the financial information'$a$],
    ['public.tfai_form_schedule_141(jsonb)', $a$public.tfai_form_row('', '', 'Can the person be identified?'$a$, $a$public.tfai_form_row('', '111', 'Can the person be identified?'$a$],
    ['public.tfai_form_schedule_141(jsonb)', $a$public.tfai_form_row('', '', 'Has the person a professional designation in accounting?'$a$, $a$public.tfai_form_row('', '095', 'Has the person a professional designation in accounting?'$a$],
    ['public.tfai_form_schedule_141(jsonb)', $a$public.tfai_form_row('', '', 'Is the person connected with the corporation?'$a$, $a$public.tfai_form_row('', '097', 'Is the person connected with the corporation?'$a$],
    ['public.tfai_form_schedule_141(jsonb)', $a$public.tfai_form_row('', '', 'Type of involvement', 'Compilation engagement', NULL, 'As in paper P01. The CPA confirms it')$a$,
      $a$public.tfai_form_row('', '302', 'Type of involvement', 'Compilation engagement', NULL, 'As in paper P01. The CPA confirms it; the other types are the lines 300, 301 and 303 to 305')$a$],
    ['public.tfai_form_schedule_141(jsonb)', $a$'Asked only for an audit or a review'$a$, $a$'Asked only for an audit or a review, lines 300 and 301'$a$],
    ['public.tfai_form_schedule_141(jsonb)', $a$public.tfai_form_row('', '', 'How the information was prepared'$a$, $a$public.tfai_form_row('', '310 to 314', 'How the information was prepared'$a$]];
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
