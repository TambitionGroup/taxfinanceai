-- WP-17 (FU-52): mileage reports. The file of a tracking app (TripLog, or any other CSV with a date and a distance) is read by its
-- column titles; the original distance and unit of each trip are kept beside the kilometres. No AI reads a file, and nothing is guessed:
-- what the file leaves open is one question to the user.

-- ---------------------------------------------------------------------------- 1. reading the file (VEH-002, VEH-003, VEH-004)
CREATE FUNCTION public.tfai_trip_date(p_text text, p_order text) RETURNS date
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  m text[];
  y int;
  o int;
  d int;
BEGIN
  m := regexp_match(p_text, '^\s*([0-9]{4})[-/.]([0-9]{1,2})[-/.]([0-9]{1,2})(?![0-9])');
  IF m IS NOT NULL THEN y := m[1]; o := m[2]; d := m[3]; END IF;
  IF m IS NULL THEN
    m := regexp_match(p_text, '^\s*([0-9]{1,2})[-/.]([0-9]{1,2})[-/.]([0-9]{4}|[0-9]{2})(?![0-9])');
    IF m IS NOT NULL THEN
      IF p_order IS NULL THEN RETURN NULL; END IF;
      y := CASE WHEN length(m[3]) = 2 THEN 2000 + m[3]::int ELSE m[3]::int END;
      o := CASE p_order WHEN 'MDY' THEN m[1] ELSE m[2] END; d := CASE p_order WHEN 'MDY' THEN m[2] ELSE m[1] END;
    END IF;
  END IF;
  IF m IS NULL THEN
    m := regexp_match(p_text, '^\s*(?:[A-Za-z]{3,9},?\s+)?([A-Za-z]{3})[a-z]*\.?\s+([0-9]{1,2})(?:st|nd|rd|th)?,?\s+([0-9]{4})');
    IF m IS NOT NULL THEN o := (strpos('janfebmaraprmayjunjulaugsepoctnovdec', lower(m[1])) + 2) / 3; d := m[2]; y := m[3]; END IF;
  END IF;
  IF m IS NULL THEN
    m := regexp_match(p_text, '^\s*(?:[A-Za-z]{3,9},?\s+)?([0-9]{1,2})[- ]([A-Za-z]{3})[a-z]*\.?,?[- ]([0-9]{4})');
    IF m IS NOT NULL THEN o := (strpos('janfebmaraprmayjunjulaugsepoctnovdec', lower(m[2])) + 2) / 3; d := m[1]; y := m[3]; END IF;
  END IF;
  IF m IS NULL OR o NOT BETWEEN 1 AND 12 OR y NOT BETWEEN 2000 AND 2100 THEN RETURN NULL; END IF;
  IF d NOT BETWEEN 1 AND extract(day FROM make_date(y, o, 1) + interval '1 month' - interval '1 day') THEN RETURN NULL; END IF;
  RETURN make_date(y, o, d);
END
$fn$;

-- the column a title stands for
CREATE FUNCTION public.tfai_trip_column(p_title text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE
    WHEN t ~ '^(trip |start |begin )?date( ?/? ?time)?$' OR t IN ('day', 'started', 'start time') THEN 'date'
    WHEN t ~ 'odometer' THEN CASE WHEN t ~ '\m(end|stop|finish|final|closing)' THEN 'odo_end' WHEN t ~ '\m(start|begin|opening|initial)' THEN 'odo_start' END
    WHEN t ~ '^(trip |total |driven )?(distance|mileage|miles|mi|kms?|kilomet(er|re)s?)( driven)?( \(?(mi|miles|kms?|kilomet(er|re)s?)\)?)?$' THEN 'distance'
    WHEN t IN ('unit', 'units', 'distance unit') THEN 'unit'
    WHEN t ~ '^(from|start|origin|departure|start(ing)? (location|address|point|place)|from (location|address|place)|origin (address|location))$' THEN 'from'
    WHEN t ~ '^(to|end|stop|destination|arrival|end(ing)? (location|address|point|place)|to (location|address|place)|stop (location|address)|destination (address|location))$' THEN 'to'
    WHEN t ~ '^(activity|activities|category|type|classification|trip type|activity type|class)$' THEN 'act'
    WHEN t ~ '^((business )?purpose|trip purpose|reason)$' THEN 'purpose'
    WHEN t ~ '^(notes?|description|comments?|memo|tags?|client|customer|project)$' THEN 'note'
    WHEN t ~ '^(vehicle|car|vehicle name|vehicles)$' THEN 'veh' END
    FROM (SELECT btrim(regexp_replace(lower(p_title), '[\s_"\uFEFF]+', ' ', 'g')) AS t) q
$fn$;

-- p_hint: {unit KM|MI, date_format MDY|DMY, from_date, to_date, columns {date: title, ...}}. NULL: the text is not a list of trips.
CREATE FUNCTION public.tfai_mileage_parse(p_text text, p_hint jsonb, p_received date) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_raw text[] := regexp_split_to_array(regexp_replace(p_text, E'\r\n?', E'\n', 'g'), E'\n');
  v_lines text[] := '{}';
  l text := '';
  s text;
  v_long boolean := false;
  i int;
  v_head int;
  v_delim text;
  c text[];
  col jsonb;
  k text;
  v_order text := p_hint ->> 'date_format';
  v_unit text := p_hint ->> 'unit';
  v_first boolean := false;
  v_second boolean := false;
  v_num boolean := false;
  m text[];
  d date;
  v_from date := public.tfai_iso_date(p_hint ->> 'from_date');
  v_to date := public.tfai_iso_date(p_hint ->> 'to_date');
  a date;
  b date;
  v_min date;
  v_max date;
  v_dist text;
  v_u text;
  km numeric;
  v_sum numeric := 0;
  v_total numeric;
  v_miss int := 0;
  v_dup int := 0;
  v_odd int := 0;
  o1 numeric;
  o2 numeric;
  v_keys text[] := '{}';
  v_key text;
  t jsonb[] := '{}';
  f jsonb := '[]'::jsonb;
  v_state text := 'READY';
  v_note text;
BEGIN
  FOREACH s IN ARRAY v_raw LOOP  -- a quoted cell may hold a line break
    l := CASE WHEN l = '' THEN s ELSE l || ' ' || s END;
    CONTINUE WHEN (length(l) - length(replace(l, '"', ''))) % 2 = 1 AND length(l) < 5000;
    IF btrim(l, E' ,;\t"') <> '' THEN v_lines := v_lines || l; END IF;
    l := '';
    IF cardinality(v_lines) > 6000 THEN v_long := true; EXIT; END IF;
  END LOOP;
  -- the row of the titles: a date and a distance, and something that says it is about trips
  FOR i IN 1 .. least(40, cardinality(v_lines)) LOOP
    FOREACH v_delim IN ARRAY ARRAY[',', ';', E'\t'] LOOP
      CONTINUE WHEN strpos(v_lines[i], v_delim) = 0 OR (length(v_lines[i]) - length(replace(v_lines[i], '"', ''))) % 2 = 1;
      c := public.tfai_csv_fields(v_lines[i], v_delim);
      SELECT coalesce(jsonb_object_agg(q.k, q.n), '{}'::jsonb) INTO col FROM (
        SELECT coalesce((SELECT h.key FROM jsonb_each_text(coalesce(p_hint -> 'columns', '{}'::jsonb)) h WHERE lower(btrim(h.value)) = lower(btrim(x)) LIMIT 1), public.tfai_trip_column(x)) AS k, min(n) AS n
          FROM unnest(c) WITH ORDINALITY u (x, n) GROUP BY 1) q WHERE q.k IS NOT NULL;
      IF col ?& ARRAY['date', 'distance'] AND (col ?| ARRAY['from', 'to', 'act', 'purpose', 'odo_start', 'odo_end']) THEN v_head := i; EXIT; END IF;
    END LOOP;
    EXIT WHEN v_head IS NOT NULL;
  END LOOP;
  IF v_head IS NULL THEN RETURN NULL; END IF;
  -- the unit: said by the user, by the title, by its own column or cell, else by the lines above the table
  s := lower(c[(col ->> 'distance')::int]);
  v_unit := coalesce(v_unit, CASE WHEN s ~ '(\mmi\M|miles)' THEN 'MI' WHEN s ~ '(\mkms?\M|kilomet)' THEN 'KM' END);
  s := lower(array_to_string(v_lines[1:v_head - 1], ' '));
  IF v_unit IS NULL AND (s ~ '(\mmi\M|\mmiles\M)') <> (s ~ '(\mkms?\M|kilomet)') THEN v_unit := CASE WHEN s ~ '(\mkms?\M|kilomet)' THEN 'KM' ELSE 'MI' END; END IF;
  -- day or month first: decided by the whole column
  FOR i IN v_head + 1 .. cardinality(v_lines) LOOP
    c := public.tfai_csv_fields(v_lines[i], v_delim);
    m := regexp_match(c[(col ->> 'date')::int], '^\s*([0-9]{1,2})[-/.]([0-9]{1,2})[-/.]([0-9]{4}|[0-9]{2})(?![0-9])');
    IF m IS NOT NULL THEN v_num := true; v_first := v_first OR m[1]::int > 12; v_second := v_second OR m[2]::int > 12; END IF;
  END LOOP;
  IF v_order IS NULL AND v_num AND NOT v_first AND NOT v_second THEN  -- no trip after the twelfth day: the period above the table may tell
    FOR m IN SELECT g FROM regexp_matches(array_to_string(v_lines[1:v_head - 1], ' '), '(?<![0-9/.-])([0-9]{1,2})[-/.]([0-9]{1,2})[-/.](?:[0-9]{4}|[0-9]{2})(?![0-9])', 'g') g LOOP
      v_first := v_first OR m[1]::int > 12; v_second := v_second OR m[2]::int > 12;
    END LOOP;
  END IF;
  IF v_order IS NULL AND v_num THEN
    v_order := CASE WHEN v_first AND NOT v_second THEN 'DMY' WHEN v_second AND NOT v_first THEN 'MDY' END;
    IF v_order IS NULL THEN f := f || '{"code": "DATE_AMBIGUOUS"}'; v_state := 'OPEN'; END IF;
  END IF;
  FOR i IN v_head + 1 .. cardinality(v_lines) LOOP
    c := public.tfai_csv_fields(v_lines[i], v_delim);
    v_dist := btrim(coalesce(c[(col ->> 'distance')::int], ''));
    m := regexp_match(lower(v_dist), '^([0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]+)?|[0-9]*\.?[0-9]+)\s*(km|kms|mi|miles)?$');
    IF btrim(coalesce(c[(col ->> 'date')::int], '')) = '' OR lower(array_to_string(c, ' ')) ~ '^\W*(grand |sub)?total' THEN
      IF m IS NOT NULL THEN  -- a line of totals: the largest one is the control of the whole list
        IF lower(array_to_string(c, ' ')) ~ '\mtotals?\M' THEN v_total := greatest(coalesce(v_total, 0), replace(m[1], ',', '')::numeric); ELSE v_miss := v_miss + 1; END IF;
      END IF;
      CONTINUE;
    END IF;
    d := public.tfai_trip_date(c[(col ->> 'date')::int], v_order);
    s := lower(coalesce(m[2], c[(col ->> 'unit')::int], ''));
    v_u := CASE WHEN s ~ '^(mi|miles?)$' THEN 'MI' WHEN s ~ '^(kms?|kilomet\w+)$' THEN 'KM' ELSE v_unit END;
    IF m IS NOT NULL AND v_u IS NULL AND NOT f @> '[{"code": "UNIT_UNKNOWN"}]' THEN f := f || '{"code": "UNIT_UNKNOWN"}'; v_state := 'OPEN'; END IF;
    IF m IS NULL OR d IS NULL THEN
      IF m IS NULL OR NOT f @> '[{"code": "DATE_AMBIGUOUS"}]' THEN v_miss := v_miss + 1; END IF;
      CONTINUE;
    END IF;
    v_key := encode(sha256(convert_to(array_to_string(c, '|'), 'UTF8')), 'hex');
    IF v_key = ANY (v_keys) THEN v_dup := v_dup + 1; CONTINUE; END IF;
    v_keys := v_keys || v_key;
    v_sum := v_sum + replace(m[1], ',', '')::numeric;
    km := CASE v_u WHEN 'KM' THEN round(replace(m[1], ',', '')::numeric, 3) WHEN 'MI' THEN round(replace(m[1], ',', '')::numeric * 1.609344, 3) END;
    o1 := substring(replace(coalesce(c[(col ->> 'odo_start')::int], ''), ',', '') FROM '^\s*([0-9]+(?:\.[0-9]+)?)\s*$')::numeric;
    o2 := substring(replace(coalesce(c[(col ->> 'odo_end')::int], ''), ',', '') FROM '^\s*([0-9]+(?:\.[0-9]+)?)\s*$')::numeric;
    IF (o1 > 0 AND o2 > 0 AND abs(o2 - o1 - replace(m[1], ',', '')::numeric) > greatest(2, replace(m[1], ',', '')::numeric * 0.1)) OR km > 1500 THEN v_odd := v_odd + 1; END IF;
    v_note := btrim(concat_ws(' ', nullif(btrim(coalesce(c[(col ->> 'purpose')::int], '')), ''), nullif(btrim(coalesce(c[(col ->> 'note')::int], '')), '')));
    t := t || jsonb_strip_nulls(jsonb_build_object('key', left(v_key, 16), 'd', d, 'when', left(btrim(c[(col ->> 'date')::int]), 40), 'from', nullif(left(btrim(coalesce(c[(col ->> 'from')::int], '')), 160), ''),
      'to', nullif(left(btrim(coalesce(c[(col ->> 'to')::int], '')), 160), ''), 'act', nullif(left(btrim(coalesce(c[(col ->> 'act')::int], '')), 80), ''), 'purpose', nullif(left(v_note, 200), ''),
      'veh', nullif(left(btrim(coalesce(c[(col ->> 'veh')::int], '')), 60), ''), 'dist', m[1], 'unit', v_u, 'km', trim_scale(km)::text));
    v_min := least(v_min, d);
    v_max := greatest(v_max, d);
  END LOOP;
  IF v_long OR l <> '' THEN f := f || '{"code": "NOT_WHOLE"}'; v_state := 'OPEN'; END IF;  -- too long, or a quoted cell that never ends
  IF v_miss > 0 THEN f := f || jsonb_build_object('code', 'ROWS_UNREAD', 'count', v_miss); v_state := 'OPEN'; END IF;
  IF v_dup > 0 THEN f := f || jsonb_build_object('code', 'TRIPS_TWICE', 'count', v_dup); END IF;
  IF v_odd > 0 THEN f := f || jsonb_build_object('code', 'DISTANCE_ODD', 'count', v_odd); END IF;
  IF v_miss = 0 AND NOT f @> '[{"code": "DATE_AMBIGUOUS"}]' AND v_total > 0 AND abs(v_total - v_sum) > greatest(1, v_sum * 0.005) THEN f := f || jsonb_build_object('code', 'TOTAL_DIFFERS', 'total', trim_scale(v_total)::text, 'sum', trim_scale(v_sum)::text); END IF;
  -- the days it covers: said by the user, else the two dates above the table, else the whole months of its first and last trip
  IF v_from IS NULL OR v_to IS NULL THEN
    FOR i IN 1 .. v_head - 1 LOOP
      SELECT min(z.x) FILTER (WHERE z.n = 1), min(z.x) FILTER (WHERE z.n = 2) INTO a, b FROM (
        SELECT public.tfai_trip_date(q.g[1], coalesce(v_order, 'MDY')) AS x, q.n FROM regexp_matches(v_lines[i], '([0-9]{4}[-/.][0-9]{1,2}[-/.][0-9]{1,2}|[0-9]{1,2}[-/.][0-9]{1,2}[-/.][0-9]{2,4}|[A-Za-z]{3,9}\.? [0-9]{1,2},? [0-9]{4})', 'g') WITH ORDINALITY q (g, n)) z;
      EXIT WHEN a IS NOT NULL AND b IS NOT NULL;
    END LOOP;
    IF a <= coalesce(v_min, a) AND b >= coalesce(v_max, a) AND b - a < 800 THEN
      v_from := a; v_to := least(b, p_received);
    ELSIF v_min IS NOT NULL THEN
      v_from := date_trunc('month', v_min); v_to := greatest(v_max, least((date_trunc('month', v_max) + interval '1 month' - interval '1 day')::date, p_received));
      f := f || '{"code": "DAYS_FROM_TRIPS"}';
    END IF;
  END IF;
  IF v_from IS NULL OR v_to IS NULL OR v_to < v_from THEN
    v_from := NULL; v_to := NULL; v_state := 'OPEN';
    IF NOT f @> '[{"code": "DATE_AMBIGUOUS"}]' THEN f := f || '{"code": "DAYS_UNKNOWN"}'; END IF;
  END IF;
  RETURN jsonb_build_object('state', v_state, 'from', v_from, 'to', v_to, 'trips', to_jsonb(t), 'findings', f);
END
$fn$;

CREATE FUNCTION public.tfai_mileage_store(p_company uuid, p_source uuid, p_read jsonb, p_user bigint, p_reason text) RETURNS public.tfai_mileage_report
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE r public.tfai_mileage_report;
BEGIN
  INSERT INTO public.tfai_mileage_report (company_id, source_id, basis, state, from_date, to_date, trips, findings, reason, recorded_by_id, recorded_at)
  VALUES (p_company, p_source, CASE WHEN p_user IS NULL THEN 'FILE' ELSE 'USER' END, p_read ->> 'state', (p_read ->> 'from')::date, (p_read ->> 'to')::date, p_read -> 'trips', p_read -> 'findings', p_reason, p_user, public.tfai_clock())
  RETURNING * INTO r;
  PERFORM public.tfai_audit(p_company, p_user, 'MILEAGE_READ', 'mileage_report:' || r.id, jsonb_build_object('state', r.state, 'from', r.from_date, 'to', r.to_date, 'trips', jsonb_array_length(r.trips)));
  RETURN r;
END
$fn$;

-- the text of a CSV from the folder of the expense invoices was stored: a list of trips is read at once
CREATE FUNCTION public.tfai_mileage_read(p_company uuid, p_source uuid, p_text text) RETURNS void
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE v jsonb;
BEGIN
  IF public.tfai_source_folder_kind(p_company, p_source) IS DISTINCT FROM 'INVOICE_EXPENSE' OR NOT EXISTS (
       SELECT 1 FROM public.tfai_source_record s WHERE s.company_id = p_company AND s.id = p_source AND s.media_type IN ('text/csv', 'text/plain')) THEN RETURN; END IF;
  BEGIN
    v := public.tfai_mileage_parse(p_text, '{}'::jsonb, public.tfai_today());
  EXCEPTION WHEN SQLSTATE 'TFA01' THEN RETURN;  -- not a table that can be read; the source stays as it is
  END;
  IF v IS NOT NULL THEN PERFORM public.tfai_mileage_store(p_company, p_source, v, NULL, ''); END IF;
END
$fn$;

-- what the user says about a report: its unit, the order of the date, its days, its columns, or the trips of a report on paper (VEH-002)
CREATE FUNCTION public.tfai_mileage_record_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s public.tfai_source_record;
  v_reason text;
  v jsonb;
  x jsonb;
  n int := 0;
  d date;
  v_from date;
  v_to date;
  t jsonb[] := '{}';
  r public.tfai_mileage_report;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-invoice-check:' || p_company, 0));
  SELECT * INTO s FROM public.tfai_source_record q WHERE q.company_id = p_company AND q.id = public.tfai_uuid(p ->> 'source_id') AND q.integrity_state = 'VERIFIED';
  IF s.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "source_id"}'); END IF;
  v_reason := public.tfai_note_text(p, 'reason', 400);
  IF length(v_reason) < 3 THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', '{"field": "reason"}'); END IF;
  IF p ? 'unit' AND coalesce(p ->> 'unit', '') NOT IN ('KM', 'MI') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "unit", "allowed": ["KM", "MI"]}'); END IF;
  IF p ? 'date_format' AND coalesce(p ->> 'date_format', '') NOT IN ('MDY', 'DMY') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "date_format", "allowed": ["MDY", "DMY"]}'); END IF;
  IF p ? 'from_date' <> p ? 'to_date' THEN PERFORM public.tfai_refuse('E-INPUT-MISSING', '{"field": "to_date"}'); END IF;
  IF p ? 'from_date' THEN
    v_from := public.tfai_iso_date(p ->> 'from_date');
    v_to := public.tfai_iso_date(p ->> 'to_date');
    IF v_from IS NULL OR v_from < date '2000-01-01' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "from_date"}'); END IF;
    IF v_to IS NULL OR v_to < v_from OR v_to > public.tfai_today() OR v_to - v_from > 800 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "to_date"}'); END IF;
  END IF;
  IF p ? 'columns' AND (jsonb_typeof(p -> 'columns') <> 'object' OR EXISTS (SELECT 1 FROM jsonb_object_keys(p -> 'columns') k WHERE k NOT IN ('date', 'distance', 'unit', 'from', 'to', 'act', 'purpose', 'note', 'veh', 'odo_start', 'odo_end'))) THEN
    PERFORM public.tfai_refuse('E-INPUT', '{"field": "columns"}');
  END IF;
  IF p ? 'rows' THEN  -- a report as PDF or on paper: read by an AI host, confirmed by the user; no row: no trip in these days
    IF v_from IS NULL THEN PERFORM public.tfai_refuse('E-INPUT-MISSING', '{"field": "from_date"}'); END IF;
    IF coalesce(p ->> 'unit', '') = '' THEN PERFORM public.tfai_refuse('E-INPUT-MISSING', '{"field": "unit"}'); END IF;
    IF jsonb_typeof(p -> 'rows') <> 'array' OR jsonb_array_length(p -> 'rows') > 2000 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "rows"}'); END IF;
    FOR x IN SELECT q FROM jsonb_array_elements(p -> 'rows') q LOOP
      n := n + 1;
      d := CASE WHEN jsonb_typeof(x) = 'object' THEN public.tfai_iso_date(x ->> 'date') END;
      IF d IS NULL OR d NOT BETWEEN v_from AND v_to THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'rows', 'row', n)); END IF;
      IF coalesce(x ->> 'distance', '') !~ '^[0-9]{1,5}(\.[0-9]{1,3})?$' THEN PERFORM public.tfai_refuse('E-INPUT-NUMBER', jsonb_build_object('field', 'rows', 'row', n)); END IF;
      t := t || jsonb_strip_nulls(jsonb_build_object('key', left(encode(sha256(convert_to(n || x::text, 'UTF8')), 'hex'), 16), 'd', d, 'when', x ->> 'date', 'from', nullif(left(btrim(x ->> 'from'), 160), ''), 'to', nullif(left(btrim(x ->> 'to'), 160), ''),
        'act', nullif(left(btrim(x ->> 'activity'), 80), ''), 'purpose', nullif(left(btrim(x ->> 'purpose'), 200), ''), 'veh', nullif(left(btrim(x ->> 'vehicle'), 60), ''), 'dist', x ->> 'distance', 'unit', p ->> 'unit',
        'km', trim_scale(round((x ->> 'distance')::numeric * CASE p ->> 'unit' WHEN 'MI' THEN 1.609344 ELSE 1 END, 3))::text));
    END LOOP;
    v := jsonb_build_object('state', 'READY', 'from', v_from, 'to', v_to, 'trips', to_jsonb(t), 'findings', '[]'::jsonb);
  ELSE
    SELECT public.tfai_mileage_parse(b.body, p, public.tfai_today()) INTO v FROM public.tfai_source_text b WHERE b.company_id = p_company AND b.sha256 = s.extracted_text_sha256;
    IF v IS NULL THEN PERFORM public.tfai_refuse('E-MILEAGE', '{"field": "source_id", "rule": "NO_TRIPS"}'); END IF;
    IF v ->> 'state' <> 'READY' THEN PERFORM public.tfai_refuse('E-MILEAGE', jsonb_build_object('field', 'source_id', 'findings', v -> 'findings')); END IF;
  END IF;
  r := public.tfai_mileage_store(p_company, s.id, v, p_user, v_reason);
  RETURN jsonb_build_object('report_id', r.id, 'source_id', r.source_id, 'state', r.state, 'from_date', r.from_date, 'to_date', r.to_date, 'trips', jsonb_array_length(r.trips), 'findings', r.findings);
END
$fn$;

-- ---------------------------------------------------------------------------- 2. the trips (VEH-005, VEH-006)
-- the last reading of each report; a later report wins the days it covers
CREATE FUNCTION public.tfai_mileage_reports(p_company uuid) RETURNS SETOF public.tfai_mileage_report
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT DISTINCT ON (r.source_id) r.* FROM public.tfai_mileage_report r WHERE r.company_id = p_company ORDER BY r.source_id, r.id DESC $fn$;

-- the trips of whole months with their class. A place alone never makes a trip business: without an activity or a purpose that says it,
-- it stays open, grouped by the words of the file, else by the month
CREATE FUNCTION public.tfai_mileage_trips(p_company uuid, p_from date, p_to date)
  RETURNS TABLE (report_id bigint, source_id uuid, key text, day date, km numeric, class text, subject text, words text, purpose text, place_from text, place_to text, dist text, unit text, vehicle text, activity text)
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH r AS MATERIALIZED (SELECT * FROM public.tfai_mileage_reports(p_company) q WHERE q.state = 'READY'),
  t AS MATERIALIZED (
    SELECT r.id, r.source_id, x.*, lower(regexp_replace(coalesce(x.act, ''), '^(undefined|unclassified|unknown|none|n/?a|-+|other)$', '', 'i')) AS a, coalesce(x.purpose, '') AS p
      FROM r CROSS JOIN LATERAL jsonb_to_recordset(r.trips) x (key text, d date, "from" text, "to" text, act text, purpose text, veh text, dist text, unit text, km numeric)
     WHERE x.d BETWEEN r.from_date AND r.to_date AND x.d BETWEEN date_trunc('month', p_from)::date AND (date_trunc('month', p_to) + interval '1 month' - interval '1 day')::date
       AND NOT EXISTS (SELECT 1 FROM r n WHERE n.id > r.id AND x.d BETWEEN n.from_date AND n.to_date)),
  c AS (SELECT t.*, CASE WHEN a ~ '\m(personal|private|commut\w*)\M' THEN 'PERSONAL' WHEN a ~ '\m(business|work|client|customer|delivery|meeting|site visit)\M' AND (p <> '' OR t."to" IS NOT NULL) THEN 'BUSINESS' ELSE 'UNRESOLVED' END AS said FROM t),
  g AS (SELECT c.*, 'TRIPS:' || left(encode(sha256(convert_to(CASE WHEN a <> '' OR p <> '' THEN a || '|' || lower(p)
                 ELSE date_trunc('month', d)::date || '|' || string_agg(key, ',') OVER (PARTITION BY date_trunc('month', d), a = '' AND p = '' ORDER BY key, id ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING) END, 'UTF8')), 'hex'), 24) AS sub FROM c)
  SELECT g.id, g.source_id, g.key, g.d, g.km, coalesce(w.answer, g.said), g.sub, concat_ws(': ', nullif(g.act, ''), nullif(g.p, '')), CASE WHEN g.p <> '' THEN g.p WHEN w.answer = 'BUSINESS' THEN w.reason ELSE '' END, g."from", g."to", g.dist, g.unit, g.veh, coalesce(g.act, '')
    FROM g LEFT JOIN public.tfai_invoice_answers(p_company, 'EXPENSE') w ON w.subject = g.sub AND w.question = 'TRIP'
   ORDER BY g.d, g.id, g.key
$fn$;

-- ---------------------------------------------------------------------------- 3. the allowance of each month (FU-52, VEH-006, VEH-007, VEH-008)
-- The rate and the 5,000 km step follow the calendar year. A month has an amount only when every day of the calendar year up to its end is
-- known (from a report, or from the kilometres the user stated for the days before the first report) and none of its trips is open.
CREATE FUNCTION public.tfai_vehicle_months(p_company uuid, p_from date, p_to date) RETURNS SETOF jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_cover datemultirange;
  y int;
  v_rate jsonb;
  v_start date;   -- the first day of the year on which the user's own vehicle is used
  v_first date;   -- the first day that counts from the reports
  v_open text;
  v_cum numeric;
  v_paid bigint;
  v_now bigint;
  v_chain boolean;
  m date;
  a date;
  b date;
  q jsonb;
  v_state text;
  v_set jsonb;
  v_agg jsonb;
BEGIN
  SELECT range_agg(daterange(r.from_date, r.to_date, '[]')) INTO v_cover FROM public.tfai_mileage_reports(p_company) r WHERE r.state = 'READY';
  FOR y IN extract(year FROM p_from)::int .. extract(year FROM p_to)::int LOOP
    v_start := (SELECT min(greatest(s.effective_from, make_date(y, 1, 1))) FROM public.tfai_cost_setting s WHERE s.company_id = p_company AND s.kind = 'VEHICLE' AND s.effective_from <= make_date(y, 12, 31)
                  AND public.tfai_cost_setting_on(p_company, 'VEHICLE', greatest(s.effective_from, make_date(y, 1, 1))) ->> 'owner' = 'OWNER');
    CONTINUE WHEN v_start IS NULL;
    v_rate := public.tfai_vehicle_rate(p_company, y);
    v_open := (SELECT s.content #>> ARRAY['opening_km', y::text] FROM public.tfai_cost_setting s WHERE s.company_id = p_company AND s.kind = 'VEHICLE' AND s.content -> 'opening_km' ? y::text ORDER BY s.id DESC LIMIT 1);
    v_first := v_start;
    IF v_open IS NOT NULL THEN v_first := coalesce((SELECT min(greatest(lower(u), v_start)) FROM unnest(v_cover) u WHERE upper(u) > v_start AND lower(u) <= make_date(y, 12, 31)), v_start);
    ELSIF v_start = make_date(y, 1, 1) THEN v_open := '0'; END IF;
    v_chain := v_open IS NOT NULL;
    v_cum := coalesce(v_open, '0')::numeric;
    v_paid := CASE WHEN v_rate IS NOT NULL THEN round(least(v_cum, 5000) * (v_rate ->> 'first')::numeric + greatest(v_cum - 5000, 0) * (v_rate ->> 'after')::numeric) END;
    SELECT coalesce(jsonb_object_agg(z.m, to_jsonb(z)), '{}'::jsonb) INTO v_agg FROM (
      SELECT to_char(t.day, 'YYYY-MM') AS m, coalesce(sum(t.km) FILTER (WHERE t.class = 'BUSINESS'), 0) AS own, coalesce(sum(t.km) FILTER (WHERE t.class = 'PERSONAL'), 0) AS priv, coalesce(sum(t.km) FILTER (WHERE t.class = 'UNRESOLVED'), 0) AS open,
             count(*) FILTER (WHERE t.class = 'BUSINESS') AS trips, count(*) FILTER (WHERE t.class = 'UNRESOLVED') AS n, min(t.source_id::text) AS source
        FROM public.tfai_mileage_trips(p_company, v_first, make_date(y, 12, 31)) t WHERE t.day BETWEEN v_first AND make_date(y, 12, 31) GROUP BY 1) z;
    FOR m IN SELECT z::date FROM generate_series(date_trunc('month', v_first), make_date(y, 12, 1)::timestamp, interval '1 month') z LOOP
      a := greatest(m, v_first);
      b := (m + interval '1 month' - interval '1 day')::date;
      EXIT WHEN a > p_to;
      v_set := public.tfai_cost_setting_on(p_company, 'VEHICLE', b);
      q := coalesce(v_agg -> to_char(m, 'YYYY-MM'), '{"own": 0, "priv": 0, "open": 0, "trips": 0, "n": 0}');
      v_state := CASE WHEN v_set ->> 'owner' IS DISTINCT FROM 'OWNER' THEN 'NOT_OWN' WHEN b >= public.tfai_today() THEN 'NOT_ENDED' WHEN v_cover IS NULL OR NOT v_cover @> daterange(a, b, '[]') THEN 'MISSING' WHEN (q ->> 'n')::int > 0 THEN 'OPEN_TRIPS'
                      WHEN NOT v_chain THEN 'HELD' WHEN v_rate IS NULL THEN 'NO_RATE' ELSE 'READY' END;
      IF v_state IN ('MISSING', 'OPEN_TRIPS') THEN v_chain := false; END IF;
      v_cum := v_cum + (q ->> 'own')::numeric;
      v_now := CASE WHEN v_state = 'READY' THEN round(least(v_cum, 5000) * (v_rate ->> 'first')::numeric + greatest(v_cum - 5000, 0) * (v_rate ->> 'after')::numeric) END;
      IF b >= p_from AND v_state <> 'NOT_OWN' THEN
        RETURN NEXT jsonb_strip_nulls(jsonb_build_object('month', to_char(m, 'YYYY-MM'), 'from', a, 'to', b, 'state', v_state, 'km', trim_scale((q ->> 'own')::numeric)::text, 'private_km', trim_scale((q ->> 'priv')::numeric)::text, 'open_km', trim_scale((q ->> 'open')::numeric)::text, 'trips', q -> 'trips', 'open_trips', q -> 'n',
          'before', CASE WHEN v_chain THEN trim_scale(v_cum - (q ->> 'own')::numeric)::text END, 'first', v_rate ->> 'first', 'after', v_rate ->> 'after', 'amount', v_now - v_paid, 'ontario_90', v_set -> 'ontario_90', 'source_id', q -> 'source'));
      END IF;
      IF v_now IS NOT NULL THEN v_paid := v_now; END IF;
    END LOOP;
  END LOOP;
END
$fn$;
