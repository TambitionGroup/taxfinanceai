-- WP-14 (FU-43): the pay calculation. The rules are those of CRA publication T4127, Option 1, for Ontario.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- ---------------------------------------------------------------------------- 1. deductions, from figures alone
-- Annual federal (t1) and Ontario (t2) tax on the annual taxable income a. cpp and ei: the year's contributions that give a
-- credit. tcf, tco: claim amounts of the TD1, NULL for the basic amount.
CREATE FUNCTION public.tfai_payroll_annual_tax(d jsonb, a numeric, cpp numeric, ei numeric, tcf numeric, tco numeric,
  OUT t1 numeric, OUT t2 numeric, OUT f jsonb)
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  b jsonb;
  v_low numeric := (d #>> '{federal,0,1}')::numeric;
  v_lowp numeric := (d #>> '{ontario,0,1}')::numeric;
  v_max numeric := (d #>> '{bpaf,max}')::numeric;
  v_min numeric := (d #>> '{bpaf,min}')::numeric;
  v_from numeric := (d #>> '{bpaf,from}')::numeric;
  v_to numeric := (d #>> '{bpaf,to}')::numeric;
  k1 numeric; k2 numeric; k4 numeric; k1p numeric; k2p numeric;
  t3 numeric; t4 numeric; v1 numeric; v2 numeric; s numeric;
  tc numeric := coalesce(tcf, round(CASE WHEN a <= v_from THEN v_max WHEN a >= v_to THEN v_min ELSE v_max - (a - v_from) * (v_max - v_min) / (v_to - v_from) END, 2));
  tp numeric := coalesce(tco, (d ->> 'ontario_basic')::numeric);
BEGIN
  SELECT x INTO b FROM jsonb_array_elements(d -> 'federal') x WHERE a > (x ->> 0)::numeric OR (x ->> 0)::numeric = 0 ORDER BY (x ->> 0)::numeric DESC LIMIT 1;
  k1 := round(v_low * tc, 2);
  k2 := round(v_low * (cpp + ei), 2);
  k4 := round(least(v_low * a, v_low * (d ->> 'cea')::numeric), 2);
  t3 := greatest(round((b ->> 1)::numeric * a, 2) - (b ->> 2)::numeric - k1 - k2 - k4, 0);
  t1 := t3;
  f := jsonb_build_object('A', a, 'R', b -> 1, 'K', b -> 2, 'TC', tc, 'K1', k1, 'K2', k2, 'K4', k4, 'T1', t1);
  SELECT x INTO b FROM jsonb_array_elements(d -> 'ontario') x WHERE a > (x ->> 0)::numeric OR (x ->> 0)::numeric = 0 ORDER BY (x ->> 0)::numeric DESC LIMIT 1;
  k1p := round(v_lowp * tp, 2);
  k2p := round(v_lowp * (cpp + ei), 2);
  t4 := greatest(round((b ->> 1)::numeric * a, 2) - (b ->> 2)::numeric - k1p - k2p, 0);
  v1 := round(0.20 * greatest(t4 - (d #>> '{surtax,0}')::numeric, 0) + 0.36 * greatest(t4 - (d #>> '{surtax,1}')::numeric, 0), 2);
  v2 := round(CASE WHEN a <= 20000 THEN 0 WHEN a <= 36000 THEN least(300, 0.06 * (a - 20000)) WHEN a <= 48000 THEN least(450, 300 + 0.06 * (a - 36000))
                   WHEN a <= 72000 THEN least(600, 450 + 0.25 * (a - 48000)) WHEN a <= 200000 THEN least(750, 600 + 0.25 * (a - 72000))
                   ELSE least(900, 750 + 0.25 * (a - 200000)) END, 2);
  s := greatest(least(t4 + v1, 2 * (d ->> 'reduction')::numeric - (t4 + v1)), 0);
  t2 := greatest(t4 + v1 + v2 - s, 0);
  f := f || jsonb_build_object('V', b -> 1, 'KP', b -> 2, 'TCP', tp, 'K1P', k1p, 'K2P', k2p, 'T4', t4, 'V1', v1, 'V2', v2, 'S', s, 'T2', t2);
END
$fn$;

-- The deductions of one pay. i, dollars: p periods in the year; regular (periodic pay with benefits), bonus (not periodic),
-- benefit (the part of regular that is not cash); cpp, ei (apply or not); pm pensionable months; td1_federal, td1_ontario
-- (absent: basic); extra; ytd {cpp, cpp2, ei, pensionable, bonus, bonus_f5}; last {regular, f5a} for a bonus without regular pay.
CREATE FUNCTION public.tfai_payroll_deductions(d jsonb, i jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  c jsonb := d -> 'cpp';
  e jsonb := d -> 'ei';
  y jsonb := coalesce(i -> 'ytd', '{}');
  p numeric := (i ->> 'p')::numeric;
  reg numeric := (i ->> 'regular')::numeric;
  bon numeric := coalesce((i ->> 'bonus')::numeric, 0);
  ben numeric := coalesce((i ->> 'benefit')::numeric, 0);
  b1 numeric := coalesce((y ->> 'bonus')::numeric, 0);
  pi numeric := reg + bon;
  m numeric := coalesce((i ->> 'pm')::numeric, 12) / 12;
  on_cpp boolean := (i ->> 'cpp')::boolean;
  on_ei boolean := (i ->> 'ei')::boolean;
  rate numeric := (c ->> 'rate')::numeric;
  ratio numeric := (c ->> 'base')::numeric / (c ->> 'rate')::numeric;
  x numeric := trunc((c ->> 'exemption')::numeric / p, 2);
  v_max numeric := round((c ->> 'max')::numeric * m, 2);
  v_cpp numeric := 0; v_cpp2 numeric := 0; v_ei numeric := 0;
  f5 numeric; f5a numeric; f5b numeric;
  lreg numeric; lf5a numeric;           -- the regular pay the year's income is built on
  k_reg numeric; k_bon numeric; k_b1 numeric; e_reg numeric; e_bon numeric; e_b1 numeric;
  t record; s1 record; s2 record;
  v_tax numeric := 0; v_fed numeric := 0; v_bon numeric := 0; v_bonf numeric := 0;
  a numeric;
  v_steps jsonb := '{}'::jsonb;
BEGIN
  IF on_cpp THEN
    v_cpp := greatest(least(v_max - coalesce((y ->> 'cpp')::numeric, 0), round(rate * (pi - CASE WHEN reg > 0 THEN x ELSE 0 END), 2)), 0);
    v_cpp2 := greatest(least(round((c ->> 'max2')::numeric * m, 2) - coalesce((y ->> 'cpp2')::numeric, 0),
      round((c ->> 'rate2')::numeric * (coalesce((y ->> 'pensionable')::numeric, 0) + pi - greatest(coalesce((y ->> 'pensionable')::numeric, 0), (c ->> 'ympe')::numeric * m)), 2)), 0);
  END IF;
  IF on_ei THEN
    v_ei := greatest(least((e ->> 'max')::numeric - coalesce((y ->> 'ei')::numeric, 0), round((e ->> 'rate')::numeric * (pi - ben), 2)), 0);
  END IF;
  f5 := round(v_cpp * (c ->> 'first')::numeric / rate + v_cpp2, 2);
  f5a := CASE WHEN pi > 0 THEN round(f5 * reg / pi, 2) ELSE 0 END;
  f5b := f5 - f5a;
  lreg := CASE WHEN reg > 0 THEN reg ELSE coalesce((i #>> '{last,regular}')::numeric, 0) END;
  lf5a := CASE WHEN reg > 0 THEN f5a ELSE coalesce((i #>> '{last,f5a}')::numeric, 0) END;
  -- contributions that give a credit: a year of this pay; the year's maximum once it is reached
  k_reg := CASE WHEN on_cpp THEN greatest(round(rate * (lreg - x), 2), 0) * p * ratio ELSE 0 END;
  k_bon := CASE WHEN on_cpp THEN round(rate * bon, 2) * ratio ELSE 0 END;
  k_b1 := CASE WHEN on_cpp THEN round(rate * b1, 2) * ratio ELSE 0 END;
  IF on_cpp AND v_max > 0 AND coalesce((y ->> 'cpp')::numeric, 0) + v_cpp >= v_max THEN k_reg := (c ->> 'base_max')::numeric * m; END IF;
  e_reg := CASE WHEN on_ei THEN round((e ->> 'rate')::numeric * greatest(lreg - CASE WHEN reg > 0 THEN ben ELSE 0 END, 0), 2) * p ELSE 0 END;
  e_bon := CASE WHEN on_ei THEN round((e ->> 'rate')::numeric * bon, 2) ELSE 0 END;
  e_b1 := CASE WHEN on_ei THEN round((e ->> 'rate')::numeric * b1, 2) ELSE 0 END;
  IF on_ei AND coalesce((y ->> 'ei')::numeric, 0) + v_ei >= (e ->> 'max')::numeric THEN e_reg := (e ->> 'max')::numeric; END IF;

  IF reg > 0 THEN
    a := greatest(round(p * (reg - f5a), 2), 0);
    SELECT * INTO t FROM public.tfai_payroll_annual_tax(d, a, least(k_reg, (c ->> 'base_max')::numeric * m), least(e_reg, (e ->> 'max')::numeric),
                                                        (i ->> 'td1_federal')::numeric, (i ->> 'td1_ontario')::numeric);
    v_tax := round((t.t1 + t.t2) / p, 2);
    v_fed := round(t.t1 / p, 2);
    v_steps := v_steps || jsonb_build_object('regular', t.f);
  END IF;
  IF bon > 0 THEN
    a := greatest(round(p * (lreg - lf5a), 2), 0) + greatest(b1 - coalesce((y ->> 'bonus_f5')::numeric, 0), 0);
    SELECT * INTO s1 FROM public.tfai_payroll_annual_tax(d, a + greatest(bon - f5b, 0), least(k_reg + k_bon + k_b1, (c ->> 'base_max')::numeric * m),
      least(e_reg + e_bon + e_b1, (e ->> 'max')::numeric), (i ->> 'td1_federal')::numeric, (i ->> 'td1_ontario')::numeric);
    SELECT * INTO s2 FROM public.tfai_payroll_annual_tax(d, a, least(k_reg + k_b1, (c ->> 'base_max')::numeric * m),
      least(e_reg + e_b1, (e ->> 'max')::numeric), (i ->> 'td1_federal')::numeric, (i ->> 'td1_ontario')::numeric);
    IF a + greatest(bon - f5b, 0) <= 5000 THEN
      v_bon := round(0.15 * bon, 2);                       -- T4127: income of the year not above 5,000
      v_bonf := v_bon;
      v_steps := v_steps || '{"bonus_rule": "15 percent"}'::jsonb;
    ELSE
      v_bonf := greatest(round(s1.t1 - s2.t1, 2), 0);
      v_bon := v_bonf + greatest(round(s1.t2 - s2.t2, 2), 0);
      v_steps := v_steps || jsonb_build_object('bonus_step_1', s1.f, 'bonus_step_2', s2.f);
    END IF;
  END IF;
  RETURN jsonb_build_object('cpp', v_cpp, 'cpp2', v_cpp2, 'ei', v_ei,
    'employer_ei', CASE WHEN on_ei THEN round(v_ei * (e ->> 'employer')::numeric, 2) ELSE 0 END,
    'tax_federal', v_fed + v_bonf, 'tax_ontario', (v_tax - v_fed) + (v_bon - v_bonf), 'tax_bonus', v_bon, 'extra_tax', coalesce((i ->> 'extra')::numeric, 0),
    'f5a', f5a, 'f5b', f5b, 'exemption', CASE WHEN on_cpp AND reg > 0 THEN x ELSE 0 END, 'factors', v_steps);
END
$fn$;

-- the pay dates of a calendar year at the rhythm of this one
CREATE FUNCTION public.tfai_pay_periods_in_year(p_frequency text, p_pay date) RETURNS int
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE p_frequency WHEN 'MONTHLY' THEN 12 WHEN 'SEMI_MONTHLY' THEN 24 ELSE
    (p_pay - date_trunc('year', p_pay)::date) / w.n + 1 + (make_date(extract(year FROM p_pay)::int, 12, 31) - p_pay) / w.n END
    FROM (SELECT CASE p_frequency WHEN 'WEEKLY' THEN 7 ELSE 14 END AS n) w
$fn$;

-- ---------------------------------------------------------------------------- 2. what went before in the year
-- Whole cents: the opening figures of the year and every live line paid before.
CREATE FUNCTION public.tfai_payroll_ytd(p_company uuid, p_employee uuid, p_pay date) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH o AS (SELECT x.data FROM public.tfai_pay_opening x WHERE x.company_id = p_company AND x.employee_id = p_employee AND x.year = extract(year FROM p_pay)
              ORDER BY x.version_no DESC LIMIT 1),
  l AS (SELECT l.result FROM public.tfai_pay_line l JOIN public.tfai_pay_period t ON t.company_id = l.company_id AND t.id = l.period_id
         WHERE l.company_id = p_company AND l.employee_id = p_employee AND l.state IN ('DRAFT', 'STALE', 'FINAL')
           AND extract(year FROM t.pay_date) = extract(year FROM p_pay) AND t.pay_date < p_pay)
  SELECT jsonb_object_agg(k, coalesce((SELECT (o.data ->> k)::bigint FROM o), 0) + coalesce((SELECT sum((l.result ->> k)::bigint) FROM l), 0))
    FROM unnest('{gross,benefit,vacation,cpp,cpp2,ei,tax,net,pensionable,insurable,bonus,bonus_f5,employer_cpp,employer_cpp2,employer_ei}'::text[]) k
$fn$;

-- the public holiday pay of one hourly employee and one holiday; NULL when the system does not hold the four work weeks before
CREATE FUNCTION public.tfai_holiday_pay(p_company uuid, p_employee uuid, p_day date) RETURNS numeric
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_to date := p_day - extract(dow FROM p_day)::int - 1;       -- the Saturday before the work week of the holiday
  v_start date := (public.tfai_employee_at(p_company, p_employee, p_day) ->> 'start_date')::date;
  v_sum numeric := 0;
  v_n int := 0;
  r record;
BEGIN
  FOR r IN SELECT h.*, public.tfai_employee_at(p_company, p_employee, h.day) AS rec FROM public.tfai_hours(p_company, p_employee, v_to - 27, v_to) h LOOP
    v_n := v_n + (r.day >= v_start)::int;
    v_sum := v_sum + r.regular * (r.rec ->> 'rate')::numeric
      + CASE r.rec ->> 'vacation_method' WHEN 'ACCRUED' THEN r.vacation * (r.rec ->> 'rate')::numeric
             ELSE r.regular * (r.rec ->> 'rate')::numeric * (r.rec ->> 'vacation_percent')::numeric / 100 END;
  END LOOP;
  IF v_n < v_to - greatest(v_to - 27, v_start) + 1 THEN RETURN NULL; END IF;
  RETURN round(v_sum / 20, 2);
END
$fn$;

-- ---------------------------------------------------------------------------- 3. one pay line
CREATE FUNCTION public.tfai_payroll_line_calc(p_company uuid, t public.tfai_pay_period, p_employee uuid, OUT pack text, OUT inputs jsonb, OUT result jsonb, OUT steps jsonb)
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k record;
  rec jsonb := public.tfai_employee_at(p_company, p_employee, t.end_date);
  h record;
  o jsonb;
  y jsonb := public.tfai_payroll_ytd(p_company, p_employee, t.pay_date);
  l record;
  amt jsonb;
  n int := public.tfai_pay_periods_in_year(t.frequency, t.pay_date);
  v_code text := (SELECT e.code FROM public.tfai_employee e WHERE e.company_id = p_company AND e.id = p_employee);
  rate numeric := (rec ->> 'rate')::numeric;
  hourly numeric; ot_rate numeric; v_days int; v_all int;
  v_reg numeric; v_ot numeric := 0; v_hol numeric := 0; v_prem numeric := 0; v_vac numeric := 0; v_vacb numeric := 0;
  v_bonus numeric; v_payout numeric; v_ben numeric; v_periodic numeric; v_gross numeric; v_bal numeric; v_accrued numeric := 0;
  pct numeric := (rec ->> 'vacation_percent')::numeric / 100;
  day record; d jsonb; v_net numeric; v_tax numeric;
  v_first date;
  c100 CONSTANT numeric := 100;
BEGIN
  IF rec ->> 'ei' = 'OPEN' THEN PERFORM public.tfai_refuse('E-EMPLOYEE-CPA-QUESTION', jsonb_build_object('employee', v_code)); END IF;
  SELECT * INTO k FROM public.tfai_payroll_pack_for(p_company, t.pay_date);
  IF k.pack IS NULL THEN PERFORM public.tfai_refuse('E-PAYROLL-NO-RATES', jsonb_build_object('pay_date', t.pay_date)); END IF;
  IF NOT k.confirmed THEN PERFORM public.tfai_refuse('E-PAYROLL-RATES-UNCONFIRMED', jsonb_build_object('pack', k.pack)); END IF;
  pack := k.pack;
  -- the year before this pay must be known
  SELECT x.data INTO o FROM public.tfai_pay_opening x WHERE x.company_id = p_company AND x.employee_id = p_employee AND x.year = extract(year FROM t.pay_date)
   ORDER BY x.version_no DESC LIMIT 1;
  IF (o ->> 'until')::date >= t.pay_date THEN PERFORM public.tfai_refuse('E-PAYROLL-OPENING', jsonb_build_object('employee', v_code, 'rule', 'UNTIL', 'until', o ->> 'until')); END IF;
  SELECT min(x.pay_date) INTO v_first FROM public.tfai_pay_line q JOIN public.tfai_pay_period x ON x.company_id = q.company_id AND x.id = q.period_id
   WHERE q.company_id = p_company AND q.employee_id = p_employee AND q.state IN ('DRAFT', 'STALE', 'FINAL') AND extract(year FROM x.pay_date) = extract(year FROM t.pay_date) AND x.pay_date < t.pay_date;
  IF o IS NULL AND v_first IS NULL AND (rec ->> 'start_date')::date < t.start_date
     AND extract(year FROM t.pay_date - CASE t.frequency WHEN 'WEEKLY' THEN 7 WHEN 'BIWEEKLY' THEN 14 WHEN 'SEMI_MONTHLY' THEN 14 ELSE 28 END) = extract(year FROM t.pay_date) THEN
    PERFORM public.tfai_refuse('E-PAYROLL-OPENING', jsonb_build_object('employee', v_code, 'rule', 'MISSING', 'year', extract(year FROM t.pay_date)));
  END IF;
  -- the pay before this one: its vacation balance, and its regular pay for a bonus without regular pay
  SELECT q.result, x.pay_date INTO l FROM public.tfai_pay_line q JOIN public.tfai_pay_period x ON x.company_id = q.company_id AND x.id = q.period_id
   WHERE q.company_id = p_company AND q.employee_id = p_employee AND q.state IN ('DRAFT', 'STALE', 'FINAL') AND x.pay_date < t.pay_date ORDER BY x.pay_date DESC LIMIT 1;
  v_bal := CASE WHEN o IS NOT NULL AND v_first IS NULL THEN (o ->> 'vacation_balance')::numeric ELSE coalesce((l.result ->> 'vacation_balance')::numeric, 0) END / c100;

  SELECT coalesce(sum(regular), 0) AS regular, coalesce(sum(overtime), 0) AS overtime, coalesce(sum(holiday), 0) AS holiday, coalesce(sum(vacation), 0) AS vacation,
         coalesce(sum(unpaid), 0) AS unpaid, count(*) AS days INTO h FROM public.tfai_hours(p_company, p_employee, t.start_date, t.end_date);
  SELECT coalesce(jsonb_object_agg(kind, amount_minor / c100) FILTER (WHERE amount_minor IS NOT NULL), '{}') INTO amt FROM (
    SELECT DISTINCT ON (a.kind) a.kind, a.amount_minor FROM public.tfai_pay_amount a WHERE a.company_id = p_company AND a.period_id = t.id AND a.employee_id = p_employee
     ORDER BY a.kind, a.id DESC) a;
  v_bonus := coalesce((amt ->> 'BONUS')::numeric, 0);
  v_payout := coalesce((amt ->> 'VACATION_PAYOUT')::numeric, 0);
  v_ben := coalesce((amt ->> 'TAXABLE_BENEFIT')::numeric, 0);
  steps := '[]'::jsonb;

  IF rec ->> 'pay_basis' = 'HOURLY' THEN
    hourly := rate;
    ot_rate := round(rate * CASE rec ->> 'overtime_rule' WHEN 'YES' THEN 1.5 ELSE 1 END, 4);
    v_reg := round(h.regular * rate, 2);
    steps := steps || jsonb_build_array(jsonb_build_array('Regular pay', trim_scale(h.regular) || ' h x ' || rate, v_reg));
    IF rec ->> 'vacation_method' = 'ACCRUED' THEN v_vac := round(h.vacation * rate, 2); END IF;
    IF rec ->> 'holiday_rule' = 'YES' THEN
      IF amt ? 'HOLIDAY_PAY' THEN
        v_hol := (amt ->> 'HOLIDAY_PAY')::numeric;
        steps := steps || jsonb_build_array(jsonb_build_array('Public holiday pay', 'entered and confirmed', v_hol));
      ELSE
        FOR day IN SELECT x.day, x.name FROM generate_series(extract(year FROM t.start_date)::int, extract(year FROM t.end_date)::int) g, public.tfai_holidays('ONTARIO', g) x
                    WHERE x.day BETWEEN greatest(t.start_date, (rec ->> 'start_date')::date) AND least(t.end_date, coalesce((rec ->> 'end_date')::date, t.end_date)) LOOP
          IF public.tfai_holiday_pay(p_company, p_employee, day.day) IS NULL THEN
            PERFORM public.tfai_refuse('E-PAYROLL-HOLIDAY-BASE', jsonb_build_object('employee', v_code, 'holiday', day.day, 'field', 'HOLIDAY_PAY'));
          END IF;
          v_hol := v_hol + public.tfai_holiday_pay(p_company, p_employee, day.day);
          steps := steps || jsonb_build_array(jsonb_build_array('Public holiday pay, ' || day.name, 'regular wages and vacation pay of the four work weeks before / 20',
                                                                public.tfai_holiday_pay(p_company, p_employee, day.day)));
        END LOOP;
      END IF;
    END IF;
  ELSE
    -- a salary for each pay period; the days before the start or after the end of the employment are taken out by weekdays
    SELECT count(*) FILTER (WHERE g::date >= (rec ->> 'start_date')::date AND g::date <= coalesce((rec ->> 'end_date')::date, t.end_date)), count(*) INTO v_days, v_all
      FROM generate_series(t.start_date, t.end_date, interval '1 day') g WHERE extract(isodow FROM g) < 6;
    hourly := rate * CASE t.frequency WHEN 'WEEKLY' THEN 52 WHEN 'BIWEEKLY' THEN 26 WHEN 'SEMI_MONTHLY' THEN 24 ELSE 12 END / 52 / (rec ->> 'week_hours')::numeric;
    v_reg := greatest(round(rate * v_days / v_all, 2) - round(h.unpaid * hourly, 2), 0);
    v_vac := least(round(h.vacation * hourly, 2), v_reg);         -- vacation days: their pay is vacation pay, not salary
    v_reg := v_reg - v_vac;
    ot_rate := CASE rec ->> 'overtime_rule' WHEN 'YES' THEN round(1.5 * hourly * (rec ->> 'week_hours')::numeric / 44, 4) ELSE 0 END;
    v_hol := coalesce((amt ->> 'HOLIDAY_PAY')::numeric, 0);
    steps := steps || jsonb_build_array(jsonb_build_array('Salary', rate || ' for the period' || CASE WHEN v_days < v_all THEN ' x ' || v_days || '/' || v_all || ' weekdays' ELSE '' END
      || CASE WHEN h.unpaid > 0 THEN ', less ' || trim_scale(h.unpaid) || ' h not paid' ELSE '' END || CASE WHEN v_vac > 0 THEN ', without the part for vacation' ELSE '' END, v_reg));
    IF v_hol > 0 THEN steps := steps || jsonb_build_array(jsonb_build_array('Public holiday pay', 'entered and confirmed', v_hol)); END IF;
  END IF;
  v_ot := round(h.overtime * ot_rate, 2);
  v_prem := round(h.holiday * hourly * CASE rec ->> 'holiday_rule' WHEN 'YES' THEN 1.5 ELSE CASE rec ->> 'pay_basis' WHEN 'HOURLY' THEN 1 ELSE 0 END END, 2);
  IF h.overtime > 0 THEN steps := steps || jsonb_build_array(jsonb_build_array('Overtime', trim_scale(h.overtime) || ' h x ' || trim_scale(ot_rate), v_ot)); END IF;
  IF h.holiday > 0 THEN steps := steps || jsonb_build_array(jsonb_build_array('Work on a public holiday', trim_scale(h.holiday) || ' h x ' || trim_scale(round(hourly, 4))
    || CASE rec ->> 'holiday_rule' WHEN 'YES' THEN ' x 1.5' ELSE '' END, v_prem)); END IF;
  v_periodic := v_reg + v_ot + v_hol + v_prem;
  IF rec ->> 'vacation_method' = 'EACH_PERIOD' THEN
    v_bal := 0;
    IF pct > 0 THEN  -- the percentage of every pay is the vacation pay; the vacation days themselves are then not paid again
      v_vac := round(v_periodic * pct, 2);
      v_vacb := round(v_bonus * pct, 2);
      steps := steps || jsonb_build_array(jsonb_build_array('Vacation pay', (rec ->> 'vacation_percent') || '% of ' || round(v_periodic + v_bonus, 2), v_vac + v_vacb));
    ELSIF v_vac > 0 THEN
      steps := steps || jsonb_build_array(jsonb_build_array('Vacation pay', trim_scale(h.vacation) || ' h x ' || trim_scale(round(hourly, 4)) || ', part of the salary', v_vac));
    END IF;
  ELSE
    v_accrued := round((v_periodic + v_bonus) * pct, 2);
    v_bal := v_bal + v_accrued - v_vac - v_payout;
    IF v_vac > 0 THEN steps := steps || jsonb_build_array(jsonb_build_array('Vacation pay', trim_scale(h.vacation) || ' h x ' || trim_scale(round(hourly, 4)) || ', from the balance', v_vac)); END IF;
  END IF;
  IF v_bonus > 0 THEN steps := steps || jsonb_build_array(jsonb_build_array('Bonus', 'entered and confirmed', v_bonus)); END IF;
  IF v_payout > 0 THEN steps := steps || jsonb_build_array(jsonb_build_array('Vacation pay paid out', 'entered and confirmed', v_payout)); END IF;
  v_gross := v_periodic + v_vac + v_vacb + v_bonus + v_payout;

  inputs := jsonb_build_object('hours', jsonb_build_object('regular', trim_scale(h.regular)::text, 'overtime', trim_scale(h.overtime)::text, 'holiday', trim_scale(h.holiday)::text,
      'vacation', trim_scale(h.vacation)::text, 'unpaid', trim_scale(h.unpaid)::text), 'record', rec - '{address,cpp_reason,ei_reason,dental_code}'::text[], 'amounts', amt, 'before', y,
    'figures', jsonb_strip_nulls(jsonb_build_object('p', n, 'regular', v_periodic + v_vac + v_ben, 'bonus', v_bonus + v_vacb + v_payout, 'benefit', v_ben,
      'cpp', rec ->> 'cpp' = 'NORMAL', 'pm', (rec ->> 'cpp_months')::int, 'ei', rec ->> 'ei' = 'INSURABLE',
      'td1_federal', CASE WHEN rec ->> 'td1_federal' <> 'BASIC' THEN (rec ->> 'td1_federal')::numeric END,
      'td1_ontario', CASE WHEN rec ->> 'td1_ontario' <> 'BASIC' THEN (rec ->> 'td1_ontario')::numeric END, 'extra', (rec ->> 'extra_tax')::numeric,
      'ytd', jsonb_build_object('cpp', (y ->> 'cpp')::numeric / c100, 'cpp2', (y ->> 'cpp2')::numeric / c100, 'ei', (y ->> 'ei')::numeric / c100,
        'pensionable', (y ->> 'pensionable')::numeric / c100, 'bonus', (y ->> 'bonus')::numeric / c100, 'bonus_f5', (y ->> 'bonus_f5')::numeric / c100),
      'last', CASE WHEN l.result IS NOT NULL THEN jsonb_build_object('regular', (l.result ->> 'periodic')::numeric / c100, 'f5a', (l.result ->> 'f5a')::numeric / c100) END)));
  d := public.tfai_payroll_deductions(k.data, inputs -> 'figures');
  v_tax := (d ->> 'tax_federal')::numeric + (d ->> 'tax_ontario')::numeric + CASE WHEN v_gross > 0 THEN (d ->> 'extra_tax')::numeric ELSE 0 END;
  v_net := v_gross - (d ->> 'cpp')::numeric - (d ->> 'cpp2')::numeric - (d ->> 'ei')::numeric - v_tax;
  IF v_net < 0 THEN PERFORM public.tfai_refuse('E-PAYROLL-NET', jsonb_build_object('employee', v_code)); END IF;
  steps := steps || jsonb_build_array(
    jsonb_build_array('CPP', 'rate ' || (k.data #>> '{cpp,rate}') || ' on pensionable pay less ' || (d ->> 'exemption') || ', year maximum ' || (k.data #>> '{cpp,max}'), (d ->> 'cpp')::numeric),
    jsonb_build_array('CPP2', 'rate ' || (k.data #>> '{cpp,rate2}') || ' on pay of the year above ' || (k.data #>> '{cpp,ympe}') || ', year maximum ' || (k.data #>> '{cpp,max2}'), (d ->> 'cpp2')::numeric),
    jsonb_build_array('EI', 'rate ' || (k.data #>> '{ei,rate}') || ' on insurable pay, year maximum ' || (k.data #>> '{ei,max}'), (d ->> 'ei')::numeric),
    jsonb_build_array('Income tax', 'T4127 Option 1, ' || n || ' pay periods, federal ' || (d ->> 'tax_federal') || ', Ontario ' || (d ->> 'tax_ontario')
      || CASE WHEN (d ->> 'tax_bonus')::numeric > 0 THEN ', of it on pay outside the regular pay ' || (d ->> 'tax_bonus') ELSE '' END
      || CASE WHEN (d ->> 'extra_tax')::numeric > 0 THEN ', additional ' || (d ->> 'extra_tax') ELSE '' END, v_tax));
  SELECT jsonb_object_agg(x.key, round(x.value * c100)::bigint) INTO result FROM (VALUES
    ('regular', v_reg), ('overtime', v_ot), ('holiday', v_hol), ('holiday_premium', v_prem), ('vacation', v_vac + v_vacb), ('bonus_paid', v_bonus), ('vacation_payout', v_payout),
    ('benefit', v_ben), ('gross', v_gross), ('periodic', v_periodic + v_vac + v_ben), ('bonus', v_bonus + v_vacb + v_payout), ('f5a', (d ->> 'f5a')::numeric), ('bonus_f5', (d ->> 'f5b')::numeric),
    ('cpp', (d ->> 'cpp')::numeric), ('cpp2', (d ->> 'cpp2')::numeric), ('ei', (d ->> 'ei')::numeric), ('tax', v_tax), ('tax_federal', (d ->> 'tax_federal')::numeric),
    ('tax_ontario', (d ->> 'tax_ontario')::numeric), ('net', v_net), ('employer_cpp', (d ->> 'cpp')::numeric), ('employer_cpp2', (d ->> 'cpp2')::numeric),
    ('employer_ei', (d ->> 'employer_ei')::numeric), ('pensionable', CASE WHEN rec ->> 'cpp' = 'NORMAL' THEN v_gross + v_ben ELSE 0 END),
    ('insurable', CASE WHEN rec ->> 'ei' = 'INSURABLE' THEN v_gross ELSE 0 END), ('vacation_accrued', v_accrued), ('vacation_balance', v_bal)) x (key, value);
  inputs := inputs || jsonb_build_object('factors', d -> 'factors');
END
$fn$;

-- ---------------------------------------------------------------------------- 4. amounts and opening figures the user confirms
CREATE FUNCTION public.tfai_payroll_amount_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  t public.tfai_pay_period;
  e public.tfai_employee;
  v_kind text;
  v_amount bigint;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  t := public.tfai_pay_period_row(p_company, p);
  e := public.tfai_employee_row(p_company, p);
  v_kind := public.tfai_pay_choice(p, 'kind', '{BONUS,VACATION_PAYOUT,HOLIDAY_PAY,TAXABLE_BENEFIT}');
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-payroll:' || p_company, 0));
  IF p ->> 'amount' <> 'NONE' OR p ->> 'amount' IS NULL THEN v_amount := public.tfai_pay_money(p, 'amount'); END IF;
  IF NOT EXISTS (SELECT 1 FROM public.tfai_period_employees(t) x WHERE x.id = e.id) THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "employee_id"}'); END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_pay_line l WHERE l.company_id = p_company AND l.period_id = t.id AND l.employee_id = e.id AND l.state = 'FINAL') THEN
    PERFORM public.tfai_refuse('E-PAYROLL-FINAL', '{"field": "period_id"}');
  END IF;
  INSERT INTO public.tfai_pay_amount (company_id, period_id, employee_id, kind, amount_minor, reason, recorded_by_id, recorded_at)
  VALUES (p_company, t.id, e.id, v_kind, v_amount, public.tfai_note_text(p, 'reason', 500), p_user, public.tfai_clock());
  PERFORM public.tfai_payroll_stale(p_company, e.id, t.pay_date);
  PERFORM public.tfai_audit(p_company, p_user, 'PAYROLL_AMOUNT_SET', 'pay_period:' || t.id, jsonb_build_object('code', e.code, 'kind', v_kind));
  RETURN jsonb_build_object('period_id', t.id, 'employee_code', e.code, 'kind', v_kind, 'amount', CASE WHEN v_amount IS NOT NULL THEN public.tfai_minor_decimal(v_amount, 'CAD') END);
END
$fn$;

CREATE FUNCTION public.tfai_payroll_opening_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  e public.tfai_employee;
  v_until date;
  v_year int;
  d jsonb;
  k text;
  v_no int;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  e := public.tfai_employee_row(p_company, p);
  v_until := public.tfai_pay_date(p, 'until');
  v_year := extract(year FROM v_until);
  d := jsonb_build_object('until', v_until);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-payroll:' || p_company, 0));
  FOREACH k IN ARRAY '{gross,benefit,vacation,cpp,cpp2,ei,tax,net,pensionable,insurable,bonus,bonus_f5,employer_cpp,employer_cpp2,employer_ei,vacation_balance}'::text[] LOOP
    d := d || jsonb_build_object(k, CASE WHEN p ? k THEN public.tfai_pay_money(p, k) WHEN k IN ('gross', 'cpp', 'cpp2', 'ei', 'tax', 'net', 'pensionable', 'insurable')
                                         THEN public.tfai_pay_money(p, k) WHEN k = 'employer_cpp' THEN (d ->> 'cpp')::bigint WHEN k = 'employer_cpp2' THEN (d ->> 'cpp2')::bigint
                                         WHEN k = 'employer_ei' THEN round((d ->> 'ei')::numeric * 1.4)::bigint ELSE 0 END);
  END LOOP;
  IF (d ->> 'net')::bigint <> (d ->> 'gross')::bigint - (d ->> 'cpp')::bigint - (d ->> 'cpp2')::bigint - (d ->> 'ei')::bigint - (d ->> 'tax')::bigint THEN
    PERFORM public.tfai_refuse('E-PAYROLL-OPENING', '{"field": "net", "rule": "gross less CPP, CPP2, EI and tax"}');
  END IF;
  IF EXISTS (SELECT 1 FROM public.tfai_pay_line l JOIN public.tfai_pay_period t ON t.company_id = l.company_id AND t.id = l.period_id
              WHERE l.company_id = p_company AND l.employee_id = e.id AND extract(year FROM t.pay_date) = v_year AND (l.state = 'FINAL' OR (l.state = 'DRAFT' AND t.pay_date <= v_until))) THEN
    PERFORM public.tfai_refuse('E-PAYROLL-FINAL', '{"field": "until"}');
  END IF;
  SELECT coalesce(max(version_no), 0) + 1 INTO v_no FROM public.tfai_pay_opening WHERE company_id = p_company AND employee_id = e.id AND year = v_year;
  INSERT INTO public.tfai_pay_opening (company_id, employee_id, year, version_no, data, recorded_by_id, recorded_at) VALUES (p_company, e.id, v_year, v_no, d, p_user, public.tfai_clock());
  PERFORM public.tfai_payroll_stale(p_company, e.id, make_date(v_year, 1, 1));
  PERFORM public.tfai_audit(p_company, p_user, 'PAYROLL_OPENING_SET', 'employee:' || e.id, jsonb_build_object('code', e.code, 'year', v_year, 'version', v_no));
  RETURN jsonb_build_object('employee_code', e.code, 'year', v_year, 'version', v_no, 'until', v_until);
END
$fn$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
