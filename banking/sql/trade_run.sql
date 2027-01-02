-- Customers, suppliers, products and services, sales taxes, and the look and texts of the papers for customers (step 7, TFAI-DEC-NEXT-007; F-468 to F-478, F-494, F-495, F-513).
-- One record with its versions (trade_base.sql), one table of fields and one check: a form, a CSV file and an AI assistant pass the same rules, and every fault is named beside its field.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the codes of ISO 3166-1 with their names in English; the web app shows them in the language of the user
CREATE FUNCTION public.tfai_countries() RETURNS TABLE (code text, name text) LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT left(x, 2), substr(x, 4) FROM unnest(string_to_array(
    'AD Andorra|AE United Arab Emirates|AF Afghanistan|AG Antigua & Barbuda|AI Anguilla|AL Albania|AM Armenia|AO Angola|AQ Antarctica|AR Argentina|AS American Samoa|AT Austria|AU Australia|AW Aruba|AX Åland Islands|AZ Azerbaijan|'
    || 'BA Bosnia & Herzegovina|BB Barbados|BD Bangladesh|BE Belgium|BF Burkina Faso|BG Bulgaria|BH Bahrain|BI Burundi|BJ Benin|BL St. Barthélemy|BM Bermuda|BN Brunei|BO Bolivia|BQ Caribbean Netherlands|BR Brazil|BS Bahamas|BT Bhutan|'
    || 'BV Bouvet Island|BW Botswana|BY Belarus|BZ Belize|CA Canada|CC Cocos (Keeling) Islands|CD Congo (Kinshasa)|CF Central African Republic|CG Congo (Brazzaville)|CH Switzerland|CI Côte d’Ivoire|CK Cook Islands|CL Chile|CM Cameroon|'
    || 'CN China|CO Colombia|CR Costa Rica|CU Cuba|CV Cape Verde|CW Curaçao|CX Christmas Island|CY Cyprus|CZ Czechia|DE Germany|DJ Djibouti|DK Denmark|DM Dominica|DO Dominican Republic|DZ Algeria|EC Ecuador|EE Estonia|EG Egypt|'
    || 'EH Western Sahara|ER Eritrea|ES Spain|ET Ethiopia|FI Finland|FJ Fiji|FK Falkland Islands|FM Micronesia|FO Faroe Islands|FR France|GA Gabon|GB United Kingdom|GD Grenada|GE Georgia|GF French Guiana|GG Guernsey|GH Ghana|GI Gibraltar|'
    || 'GL Greenland|GM Gambia|GN Guinea|GP Guadeloupe|GQ Equatorial Guinea|GR Greece|GS South Georgia & South Sandwich Islands|GT Guatemala|GU Guam|GW Guinea-Bissau|GY Guyana|HK Hong Kong|HM Heard & McDonald Islands|HN Honduras|'
    || 'HR Croatia|HT Haiti|HU Hungary|ID Indonesia|IE Ireland|IL Israel|IM Isle of Man|IN India|IO British Indian Ocean Territory|IQ Iraq|IR Iran|IS Iceland|IT Italy|JE Jersey|JM Jamaica|JO Jordan|JP Japan|KE Kenya|KG Kyrgyzstan|'
    || 'KH Cambodia|KI Kiribati|KM Comoros|KN St. Kitts & Nevis|KP North Korea|KR South Korea|KW Kuwait|KY Cayman Islands|KZ Kazakhstan|LA Laos|LB Lebanon|LC St. Lucia|LI Liechtenstein|LK Sri Lanka|LR Liberia|LS Lesotho|LT Lithuania|'
    || 'LU Luxembourg|LV Latvia|LY Libya|MA Morocco|MC Monaco|MD Moldova|ME Montenegro|MF St. Martin|MG Madagascar|MH Marshall Islands|MK North Macedonia|ML Mali|MM Myanmar (Burma)|MN Mongolia|MO Macao|MP Northern Mariana Islands|'
    || 'MQ Martinique|MR Mauritania|MS Montserrat|MT Malta|MU Mauritius|MV Maldives|MW Malawi|MX Mexico|MY Malaysia|MZ Mozambique|NA Namibia|NC New Caledonia|NE Niger|NF Norfolk Island|NG Nigeria|NI Nicaragua|NL Netherlands|NO Norway|'
    || 'NP Nepal|NR Nauru|NU Niue|NZ New Zealand|OM Oman|PA Panama|PE Peru|PF French Polynesia|PG Papua New Guinea|PH Philippines|PK Pakistan|PL Poland|PM St. Pierre & Miquelon|PN Pitcairn Islands|PR Puerto Rico|PS Palestinian Territories|'
    || 'PT Portugal|PW Palau|PY Paraguay|QA Qatar|RE Réunion|RO Romania|RS Serbia|RU Russia|RW Rwanda|SA Saudi Arabia|SB Solomon Islands|SC Seychelles|SD Sudan|SE Sweden|SG Singapore|SH St. Helena|SI Slovenia|SJ Svalbard & Jan Mayen|'
    || 'SK Slovakia|SL Sierra Leone|SM San Marino|SN Senegal|SO Somalia|SR Suriname|SS South Sudan|ST São Tomé & Príncipe|SV El Salvador|SX Sint Maarten|SY Syria|SZ Eswatini|TC Turks & Caicos Islands|TD Chad|TF French Southern Territories|'
    || 'TG Togo|TH Thailand|TJ Tajikistan|TK Tokelau|TL Timor-Leste|TM Turkmenistan|TN Tunisia|TO Tonga|TR Türkiye|TT Trinidad & Tobago|TV Tuvalu|TW Taiwan|TZ Tanzania|UA Ukraine|UG Uganda|UM U.S. Outlying Islands|US United States|'
    || 'UY Uruguay|UZ Uzbekistan|VA Vatican City|VC St. Vincent & Grenadines|VE Venezuela|VG British Virgin Islands|VI U.S. Virgin Islands|VN Vietnam|VU Vanuatu|WF Wallis & Futuna|WS Samoa|YE Yemen|YT Mayotte|ZA South Africa|ZM Zambia|'
    || 'ZW Zimbabwe', '|')) x
$fn$;
CREATE FUNCTION public.tfai_provinces() RETURNS TABLE (code text, name text) LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  VALUES ('AB', 'Alberta'), ('BC', 'British Columbia'), ('MB', 'Manitoba'), ('NB', 'New Brunswick'), ('NL', 'Newfoundland and Labrador'), ('NS', 'Nova Scotia'), ('NT', 'Northwest Territories'), ('NU', 'Nunavut'),
         ('ON', 'Ontario'), ('PE', 'Prince Edward Island'), ('QC', 'Quebec'), ('SK', 'Saskatchewan'), ('YT', 'Yukon')
$fn$;

-- The fields of each kind, in the order of the form. spec says what a value may be (tfai_trade_value), rule is its number in the table of field rules,
-- words are the headings that a CSV file may use for it (letters and digits only); NULL: the field does not come from a file.
CREATE FUNCTION public.tfai_trade_fields() RETURNS TABLE (kinds text[], n int, field text, spec text, rule text, words text) LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  VALUES (ARRAY['CUSTOMER', 'SUPPLIER', 'PRODUCT', 'TAX'], 1, 'name', 'LINE:120', 'F-468', 'name|customername|customer|company|companyname|businessname|displayname|vendorname|vendor|suppliername|supplier|productname|product|service|item|itemname|productservice|productorservice'),
    (ARRAY['CUSTOMER', 'SUPPLIER'], 2, 'contact', 'LINE:120', 'F-468', 'contact|contactname|contactperson|primarycontact|firstname|lastname|contactfirstname|contactlastname'),
    (ARRAY['CUSTOMER', 'SUPPLIER'], 3, 'email', 'EMAIL', 'F-469', 'email|emailaddress|mail|primaryemail|contactemail'),
    (ARRAY['CUSTOMER', 'SUPPLIER'], 4, 'phone', 'PHONE', 'F-470', 'phone|phonenumber|telephone|tel|phone1|mainphone|businessphone|contactphone'),
    (ARRAY['CUSTOMER', 'SUPPLIER'], 5, 'phone_2', 'PHONE', 'F-470', 'mobile|mobilephone|cell|cellphone|phone2|otherphone|tollfree'),
    (ARRAY['CUSTOMER', 'SUPPLIER'], 6, 'website', 'URL', 'F-471', 'website|web|url|webaddress'),
    (ARRAY['CUSTOMER', 'SUPPLIER'], 7, 'contacts', 'CONTACTS', 'F-469', NULL),
    (ARRAY['CUSTOMER', 'SUPPLIER'], 10, 'bill_line1', 'LINE:120', 'F-472', 'address|address1|addressline1|street|billingaddress|billingaddress1|billingaddressline1|billingstreet'),
    (ARRAY['CUSTOMER', 'SUPPLIER'], 11, 'bill_line2', 'LINE:120', 'F-472', 'address2|addressline2|billingaddress2|billingaddressline2'),
    (ARRAY['CUSTOMER', 'SUPPLIER'], 12, 'bill_city', 'LINE:80', 'F-472', 'city|town|billingcity'),
    (ARRAY['CUSTOMER', 'SUPPLIER'], 13, 'bill_province', 'LINE:80', 'F-472', 'province|state|provincestate|stateprovince|region|billingprovince|billingstate|billingprovincestate'),
    (ARRAY['CUSTOMER', 'SUPPLIER'], 14, 'bill_postal', 'LINE:20', 'F-472', 'postalcode|postal|zip|zipcode|postalcodezipcode|postalzip|postalzipcode|billingpostalcode|billingzip'),
    (ARRAY['CUSTOMER', 'SUPPLIER'], 15, 'bill_country', 'COUNTRY', 'F-472', 'country|billingcountry'),
    (ARRAY['CUSTOMER'], 20, 'ship_name', 'LINE:120', 'F-468', 'shippingname|shiptoname|shiptocontact|shipname'),
    (ARRAY['CUSTOMER'], 21, 'ship_line1', 'LINE:120', 'F-472', 'shippingaddress|shippingaddress1|shippingaddressline1|shiptoaddress|shiptoaddressline1|shiptoaddress1'),
    (ARRAY['CUSTOMER'], 22, 'ship_line2', 'LINE:120', 'F-472', 'shippingaddress2|shippingaddressline2|shiptoaddressline2|shiptoaddress2'),
    (ARRAY['CUSTOMER'], 23, 'ship_city', 'LINE:80', 'F-472', 'shippingcity|shiptocity'),
    (ARRAY['CUSTOMER'], 24, 'ship_province', 'LINE:80', 'F-472', 'shippingprovince|shippingstate|shippingprovincestate|shiptoprovince|shiptostate|shiptoprovincestate'),
    (ARRAY['CUSTOMER'], 25, 'ship_postal', 'LINE:20', 'F-472', 'shippingpostalcode|shippingzip|shiptopostalcode|shiptozip|shiptopostalcodezipcode'),
    (ARRAY['CUSTOMER'], 26, 'ship_country', 'COUNTRY', 'F-472', 'shippingcountry|shiptocountry'),
    (ARRAY['CUSTOMER'], 27, 'ship_phone', 'PHONE', 'F-470', 'shippingphone|shiptophone'),
    (ARRAY['CUSTOMER'], 28, 'ship_note', 'LINE:200', 'F-472', 'deliveryinstructions|shippinginstructions|shiptodeliveryinstructions'),
    (ARRAY['SUPPLIER'], 30, 'account_number', 'CODE:40', 'F-468', 'accountnumber|accountno|customernumber'),
    (ARRAY['SUPPLIER'], 31, 'gst_number', 'GSTNO', 'F-478', 'gsthstnumber|gstnumber|hstnumber|businessnumber'),
    (ARRAY['PRODUCT'], 32, 'description', 'TEXT:500', 'F-475', 'description|details'),
    (ARRAY['PRODUCT'], 33, 'unit', 'LINE:20', 'F-475', 'unit|unitofmeasure|uom'),
    (ARRAY['PRODUCT'], 34, 'price', 'PRICE', 'F-475', 'price|unitprice|rate|salesprice|amount'),
    (ARRAY['CUSTOMER', 'SUPPLIER', 'PRODUCT'], 40, 'currency', 'CUR', 'F-473', 'currency|customercurrency|currencycode|vendorcurrency'),
    (ARRAY['CUSTOMER', 'SUPPLIER'], 41, 'terms', 'INT:0:365', 'F-474', 'terms|paymentterms|netdays'),
    (ARRAY['CUSTOMER'], 42, 'language', 'CHOICE:EN,ZH,ZHT', 'F-468', 'language'),
    (ARRAY['CUSTOMER'], 43, 'account', 'ACCOUNT:INCOME', 'F-476', 'incomeaccount|usualaccount'),
    (ARRAY['SUPPLIER'], 43, 'account', 'ACCOUNT:EXPENSE,ASSET', 'F-476', 'expenseaccount|usualaccount'),
    (ARRAY['PRODUCT'], 43, 'income_account', 'ACCOUNT:INCOME', 'F-476', 'incomeaccount|account|revenueaccount'),
    (ARRAY['PRODUCT'], 44, 'cost_account', 'ACCOUNT:EXPENSE,ASSET', 'F-476', 'expenseaccount|costaccount'),
    (ARRAY['CUSTOMER', 'SUPPLIER', 'PRODUCT'], 45, 'taxes', 'TAXES', 'F-487', 'tax|taxes|salestax|salestaxes'),
    (ARRAY['CUSTOMER', 'SUPPLIER'], 50, 'note', 'NOTE:1000', 'F-468', 'note|notes|remarks|internalnotes|internalnote'),
    (ARRAY['TAX'], 2, 'short', 'LINE:12', 'F-468', NULL), (ARRAY['TAX'], 3, 'description', 'LINE:200', 'F-468', NULL), (ARRAY['TAX'], 4, 'number', 'CODE:40', 'F-478', NULL),
    (ARRAY['TAX'], 5, 'recoverable', 'YESNO', 'F-477', NULL), (ARRAY['TAX'], 6, 'on_top', 'YESNO', 'F-477', NULL), (ARRAY['TAX'], 7, 'rates', 'RATES', 'F-477', NULL),
    (ARRAY['LOOK'], 1, 'layout', 'CHOICE:CLEAR,FRAMED,TWO_LANGUAGES', 'F-495', NULL), (ARRAY['LOOK'], 2, 'colour', 'COLOUR', 'F-495', NULL),
    (ARRAY['LOOK'], 3, 'title_quote', 'LINE:60', 'F-483', NULL), (ARRAY['LOOK'], 4, 'title_invoice', 'LINE:60', 'F-483', NULL),
    (ARRAY['LOOK'], 5, 'column_item', 'LINE:30', 'F-483', NULL), (ARRAY['LOOK'], 6, 'column_quantity', 'LINE:30', 'F-483', NULL), (ARRAY['LOOK'], 7, 'column_price', 'LINE:30', 'F-483', NULL),
    (ARRAY['LOOK'], 8, 'column_amount', 'LINE:30', 'F-483', NULL), (ARRAY['LOOK'], 9, 'hide', 'SOME:UNIT,QUANTITY,PRICE,TAX', 'F-483', NULL),
    (ARRAY['LOOK'], 10, 'notes', 'TEXT:2000', 'F-483', NULL), (ARRAY['LOOK'], 11, 'footer', 'TEXT:500', 'F-483', NULL), (ARRAY['LOOK'], 12, 'remind', 'DAYS', 'F-474', NULL), (ARRAY['LOOK'], 13, 'mail', 'MAIL', 'F-483', NULL)
$fn$;

CREATE FUNCTION public.tfai_trade_fault(p_field text, p_rule text, p_says text) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT jsonb_build_array(jsonb_build_object('field', p_field, 'rule', p_rule, 'says', p_says))
$fn$;

-- the latest version of every record that was not deleted
CREATE FUNCTION public.tfai_trade_now(p_company uuid, p_kind text) RETURNS TABLE (id uuid, kind text, no int, version_no int, state text, name text, name_key text, content jsonb, origin text, set_by_id bigint, set_at timestamptz)
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT r.id, r.kind, r.no, v.version_no, v.state, v.name, v.name_key, v.content, v.origin, v.set_by_id, v.set_at
    FROM public.tfai_trade_record r CROSS JOIN LATERAL (SELECT x.* FROM public.tfai_trade_version x WHERE x.company_id = r.company_id AND x.record_id = r.id ORDER BY x.version_no DESC LIMIT 1) v
   WHERE r.company_id = p_company AND (p_kind IS NULL OR r.kind = p_kind) AND v.state <> 'DELETED'
$fn$;

-- The taxes that a line can carry on a day: GST and HST from the rates of the CRA (tfai_sales_tax_rates), 0 % for zero-rated and exempt sales, and the own taxes of the company with the rate of
-- that day. allowed: a sale of the company may carry it. GST or HST stands on an invoice only from the day of the registration.
CREATE FUNCTION public.tfai_sale_taxes(p_company uuid, p_day date) RETURNS TABLE (code text, origin text, name text, short text, rate numeric, on_top boolean, recoverable boolean, places text[], allowed boolean, why text, record_id uuid, state text)
LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH g AS (SELECT x.registered IS TRUE AND (x.since IS NULL OR x.since <= p_day) AS may, CASE WHEN x.registered IS NULL THEN 'UNKNOWN' WHEN NOT x.registered THEN 'NOT_REGISTERED' WHEN x.since > p_day THEN x.since::text END AS why FROM public.tfai_gst_registration(p_company) x),
  r AS (SELECT CASE WHEN q.place = ANY ('{ON,NB,NL,NS,PE}') THEN 'HST_' || q.place ELSE 'GST' END AS code, q.rate, array_agg(q.place ORDER BY q.place) AS places FROM public.tfai_sales_tax_rates() q WHERE p_day BETWEEN q.from_date AND q.to_date GROUP BY 1, 2)
  SELECT r.code, 'CRA', CASE WHEN r.code = 'GST' THEN 'GST' ELSE 'HST ' || (SELECT v.name FROM public.tfai_provinces() v WHERE v.code = substr(r.code, 5)) END, left(r.code, 3), r.rate, false, true, r.places, g.may, CASE WHEN NOT g.may THEN g.why END, NULL::uuid, 'ACTIVE' FROM r CROSS JOIN g
  UNION ALL SELECT z.code, 'CRA', z.name, z.short, 0, false, false, '{}', true, NULL, NULL, 'ACTIVE' FROM (VALUES ('GST_ZERO', 'Zero-rated sale', '0 %'), ('GST_EXEMPT', 'Exempt sale', 'Exempt')) z (code, name, short)
  UNION ALL SELECT 'T' || t.no, 'OWN', t.name, t.content ->> 'short', q.rate, coalesce(t.content ->> 'on_top', 'NO') = 'YES', coalesce(t.content ->> 'recoverable', 'NO') = 'YES', '{}', t.state = 'ACTIVE' AND q.rate IS NOT NULL,
         CASE WHEN t.state <> 'ACTIVE' THEN 'ARCHIVED' WHEN q.rate IS NULL THEN 'NO_RATE' END, t.id, t.state
    FROM public.tfai_trade_now(p_company, 'TAX') t LEFT JOIN LATERAL (SELECT (x ->> 'rate')::numeric AS rate FROM jsonb_array_elements(t.content -> 'rates') x WHERE (x ->> 'from')::date <= p_day ORDER BY x ->> 'from' DESC LIMIT 1) q ON true
$fn$;

-- One value of a form, a file or an AI assistant: v is what is kept (NULL: empty), faults what is wrong with it. Never both.
CREATE FUNCTION public.tfai_trade_value(p_company uuid, p_field text, p_spec text, p_rule text, p_value jsonb, OUT v jsonb, OUT faults jsonb) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE k text := split_part(p_spec, ':', 1); a text := split_part(p_spec, ':', 2); t text; n int := 0; x jsonb; y record; w jsonb; f jsonb; s text; m jsonb;
BEGIN
  faults := '[]'; v := NULL;
  IF p_value IS NULL OR jsonb_typeof(p_value) = 'null' THEN RETURN; END IF;
  IF k IN ('CONTACTS', 'RATES', 'TAXES', 'SOME', 'DAYS') THEN
    IF jsonb_typeof(p_value) <> 'array' OR jsonb_array_length(p_value) > 60 THEN faults := public.tfai_trade_fault(p_field, p_rule, 'A list is expected.'); RETURN; END IF;
  ELSIF k = 'MAIL' THEN
    IF jsonb_typeof(p_value) <> 'object' THEN faults := public.tfai_trade_fault(p_field, p_rule, 'A list is expected.'); RETURN; END IF;
  ELSE
    IF jsonb_typeof(p_value) NOT IN ('string', 'number') THEN faults := public.tfai_trade_fault(p_field, p_rule, 'A text is expected.'); RETURN; END IF;
    t := p_value #>> '{}';
    t := CASE WHEN k IN ('TEXT', 'NOTE') THEN btrim(regexp_replace(replace(replace(t, E'\r\n', E'\n'), E'\r', E'\n'), '[\u0001-\u0009\u000B-\u001F\u007F]', ' ', 'g'), E' \n') ELSE public.tfai_clean_line(t) END;
    IF t = '' THEN RETURN; END IF;
    IF length(t) > (CASE WHEN k IN ('LINE', 'CODE', 'TEXT', 'NOTE') THEN a::int ELSE 254 END) THEN
      faults := public.tfai_trade_fault(p_field, p_rule, 'At most ' || CASE WHEN k IN ('LINE', 'CODE', 'TEXT', 'NOTE') THEN a ELSE '254' END || ' characters; ' || length(t) || ' were typed.'); RETURN;
    END IF;
    IF k IN ('LINE', 'TEXT', 'NOTE', 'URL') AND public.tfai_text_has_sin(t) THEN faults := public.tfai_trade_fault(p_field, p_rule, 'A social insurance number does not belong here.'); RETURN; END IF;
  END IF;
  CASE k
    WHEN 'LINE', 'CODE', 'TEXT' THEN v := to_jsonb(t);
    WHEN 'NOTE' THEN v := to_jsonb(left(public.tfai_note_mask(t), a::int));
    WHEN 'EMAIL' THEN
      IF public.tfai_email_ok(lower(t)) THEN v := to_jsonb(t); ELSE faults := public.tfai_trade_fault(p_field, p_rule, 'This is not an e-mail address. It has the form name@domain.'); END IF;
    WHEN 'PHONE' THEN
      s := (regexp_match(t, '^\+?([0-9 ().\-/]+?)( ?(ext\.?|x|#) ?[0-9]{1,6})?$', 'i'))[1];
      IF s IS NOT NULL AND length(regexp_replace(s, '[^0-9]', '', 'g')) BETWEEN 7 AND 15 THEN v := to_jsonb(t); ELSE faults := public.tfai_trade_fault(p_field, p_rule, 'A phone number has 7 to 15 digits.'); END IF;
    WHEN 'URL' THEN
      IF t ~* '^https?://[a-z0-9]([a-z0-9.-]*[a-z0-9])?\.[a-z]{2,}(:[0-9]{1,5})?([/?#][^[:space:]<>"]*)?$' THEN v := to_jsonb(t);
      ELSE faults := public.tfai_trade_fault(p_field, p_rule, CASE WHEN t ~* '^https?://' THEN 'This is not a web address. Example: www.company.ca, with https:// in front' ELSE 'The address begins with https://' END); END IF;
    WHEN 'CUR' THEN
      IF EXISTS (SELECT 1 FROM public.tfai_currency c WHERE c.code = upper(t)) THEN v := to_jsonb(upper(t)); ELSE faults := public.tfai_trade_fault(p_field, p_rule, 'Choose a currency of the list.'); END IF;
    WHEN 'INT' THEN
      IF t ~ '^[0-9]{1,4}$' AND t::int BETWEEN a::int AND split_part(p_spec, ':', 3)::int THEN v := to_jsonb(t::int); ELSE faults := public.tfai_trade_fault(p_field, p_rule, 'Enter ' || a || ' to ' || split_part(p_spec, ':', 3) || ' days.'); END IF;
    WHEN 'CHOICE' THEN
      IF upper(t) = ANY (string_to_array(a, ',')) THEN v := to_jsonb(upper(t)); ELSE faults := public.tfai_trade_fault(p_field, p_rule, 'Choose an entry of the list.'); END IF;
    WHEN 'YESNO' THEN
      IF upper(t) IN ('YES', 'NO') THEN v := to_jsonb(upper(t)); ELSE faults := public.tfai_trade_fault(p_field, p_rule, 'Choose yes or no.'); END IF;
    WHEN 'COUNTRY' THEN
      SELECT c.code INTO s FROM public.tfai_countries() c WHERE c.code = upper(t) OR lower(c.name) = lower(t) OR (c.code = 'US' AND upper(replace(t, '.', '')) IN ('USA', 'UNITED STATES OF AMERICA')) OR (c.code = 'CA' AND upper(t) = 'CAN')
        OR (c.code = 'GB' AND upper(t) IN ('UK', 'GREAT BRITAIN', 'ENGLAND')) OR (c.code = 'CN' AND lower(t) IN ('p.r. china', 'pr china', 'people''s republic of china')) ORDER BY c.code = upper(t) DESC LIMIT 1;
      IF s IS NOT NULL THEN v := to_jsonb(s); ELSE faults := public.tfai_trade_fault(p_field, p_rule, 'Choose a country of the list.'); END IF;
    WHEN 'PRICE' THEN
      s := regexp_replace(t, '^(CA|US)?\$ ?', '');
      IF s ~ '^[0-9]{1,3}(,[0-9]{3})+(\.[0-9]*)?$' THEN s := replace(s, ',', ''); END IF;
      IF s ~ '^[0-9]+\.[0-9]{5,}$' THEN faults := public.tfai_trade_fault(p_field, p_rule, 'The price has at most 4 decimals.');
      ELSIF s !~ '^[0-9]{1,9}(\.[0-9]{0,4})?$' THEN faults := public.tfai_trade_fault(p_field, p_rule, 'Enter a price from 0.00 to 999,999,999.99.');
      ELSE v := to_jsonb(split_part(s, '.', 1)::bigint::text || '.' || rpad(split_part(s, '.', 2), greatest(2, length(rtrim(split_part(s, '.', 2), '0'))), '0')); END IF;
    WHEN 'ACCOUNT' THEN
      IF NOT EXISTS (SELECT 1 FROM public.tfai_chart_account c WHERE c.company_id = p_company AND c.state = 'ACTIVE') THEN faults := public.tfai_trade_fault(p_field, p_rule, 'Accounts can be chosen when the company keeps its books here.');
      ELSIF EXISTS (SELECT 1 FROM public.tfai_chart_account c WHERE c.company_id = p_company AND c.id = public.tfai_uuid(t) AND c.state = 'ACTIVE' AND c.special IS NULL AND c.grp = ANY (string_to_array(a, ','))) THEN v := to_jsonb(lower(t));
      ELSE faults := public.tfai_trade_fault(p_field, p_rule, CASE a WHEN 'INCOME' THEN 'Choose an income account of the list.' ELSE 'Choose a cost or asset account of the list.' END); END IF;
    WHEN 'GSTNO' THEN
      s := upper(regexp_replace(t, '[ .-]', '', 'g'));
      IF s ~ '^[0-9]{9}RT[0-9]{4}$' THEN v := to_jsonb(s); ELSE faults := public.tfai_trade_fault(p_field, p_rule, 'This is not a GST/HST number. Example: 123456782RT0001'); END IF;
    WHEN 'COLOUR' THEN
      s := upper(ltrim(t, '#'));
      IF s !~ '^[0-9A-F]{6}$' THEN faults := public.tfai_trade_fault(p_field, p_rule, 'A colour has six characters from 0 to 9 and A to F. Example: 1F4E79');
      ELSIF public.tfai_colour_contrast(s) < 4.5 THEN faults := public.tfai_trade_fault(p_field, p_rule, 'This colour is too light to read on white paper.');
      ELSE v := to_jsonb(s); END IF;
    WHEN 'SOME' THEN
      IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_value) z WHERE jsonb_typeof(z.value) <> 'string' OR NOT z.value #>> '{}' = ANY (string_to_array(a, ','))) THEN faults := public.tfai_trade_fault(p_field, p_rule, 'Choose an entry of the list.');
      ELSE SELECT jsonb_agg(z ORDER BY z) INTO v FROM unnest(string_to_array(a, ',')) z WHERE p_value ? z; END IF;
    WHEN 'DAYS' THEN
      IF jsonb_array_length(p_value) > 6 OR EXISTS (SELECT 1 FROM jsonb_array_elements_text(p_value) z WHERE z !~ '^-?[0-9]{1,3}$' OR (z ~ '^-?[0-9]{1,3}$' AND z::int NOT BETWEEN -60 AND 180)) THEN
        faults := public.tfai_trade_fault(p_field, p_rule, 'Enter at most six numbers of days from -60 to 180, with commas between them.');
      ELSE SELECT jsonb_agg(z ORDER BY z) INTO v FROM (SELECT DISTINCT q::int AS z FROM jsonb_array_elements_text(p_value) q) u; END IF;
    WHEN 'TAXES' THEN
      SELECT jsonb_agg(DISTINCT z.value) INTO w FROM jsonb_array_elements(p_value) z WHERE coalesce(z.value #>> '{}', '') <> '';
      IF w IS NULL THEN RETURN; END IF;
      SELECT count(*) FILTER (WHERE q.code IS NULL) AS unknown, count(*) FILTER (WHERE q.origin = 'CRA') AS cra, min(z.value) FILTER (WHERE q.code IS NULL) AS first INTO y
        FROM jsonb_array_elements_text(w) z LEFT JOIN public.tfai_sale_taxes(p_company, public.tfai_today()) q ON q.code = z.value AND q.state = 'ACTIVE';
      IF y.unknown > 0 THEN faults := public.tfai_trade_fault(p_field, p_rule, 'There is no such tax: ' || left(y.first, 40));
      ELSIF y.cra > 1 THEN faults := public.tfai_trade_fault(p_field, p_rule, 'Choose only one rate of the GST/HST.');
      ELSIF jsonb_array_length(w) > 3 THEN faults := public.tfai_trade_fault(p_field, p_rule, 'Choose at most three taxes.');
      ELSE v := w; END IF;
    WHEN 'CONTACTS' THEN
      v := '[]';
      FOR x IN SELECT z.value FROM jsonb_array_elements(p_value) z LOOP
        n := n + 1; m := '{}';
        IF jsonb_typeof(x) <> 'object' OR x - ARRAY['name', 'email', 'phone'] <> '{}'::jsonb THEN faults := faults || public.tfai_trade_fault(p_field, p_rule, 'A list is expected.'); EXIT; END IF;
        FOR y IN SELECT * FROM (VALUES ('name', 'LINE:120', 'F-468'), ('email', 'EMAIL', 'F-469'), ('phone', 'PHONE', 'F-470')) q (field, spec, rule) LOOP
          SELECT q.v, q.faults INTO w, f FROM public.tfai_trade_value(p_company, p_field || '_' || n || '_' || y.field, y.spec, y.rule, x -> y.field) q;
          faults := faults || f;
          IF w IS NOT NULL THEN m := m || jsonb_build_object(y.field, w); END IF;
        END LOOP;
        IF m <> '{}'::jsonb THEN
          IF NOT m ? 'name' THEN faults := faults || public.tfai_trade_fault(p_field || '_' || n || '_name', 'F-468', 'Enter a name.'); END IF;
          v := v || jsonb_build_array(m);
        END IF;
      END LOOP;
      IF jsonb_array_length(v) > 10 THEN faults := faults || public.tfai_trade_fault(p_field, p_rule, 'At most 10 contacts.'); END IF;
      v := nullif(v, '[]'::jsonb);
    WHEN 'RATES' THEN
      v := '[]';
      FOR x IN SELECT z.value FROM jsonb_array_elements(p_value) z LOOP
        n := n + 1;
        IF jsonb_typeof(x) <> 'object' THEN faults := faults || public.tfai_trade_fault(p_field, p_rule, 'A list is expected.'); EXIT; END IF;
        s := btrim(coalesce(x ->> 'from', '')); t := btrim(replace(coalesce(x ->> 'rate', ''), '%', ''));
        CONTINUE WHEN s = '' AND t = '';
        IF public.tfai_iso_date(s) IS NULL OR public.tfai_iso_date(s) NOT BETWEEN '2000-01-01' AND '2200-12-31' THEN faults := faults || public.tfai_trade_fault(p_field || '_' || n || '_from', p_rule, 'Enter the first day of this rate.');
        ELSIF EXISTS (SELECT 1 FROM jsonb_array_elements(v) z WHERE z.value ->> 'from' = s) THEN faults := faults || public.tfai_trade_fault(p_field || '_' || n || '_from', p_rule, 'A rate from this day exists already.'); END IF;
        IF t !~ '^[0-9]{1,3}(\.[0-9]{1,4})?$' OR (t ~ '^[0-9]{1,3}(\.[0-9]{1,4})?$' AND t::numeric > 100) THEN faults := faults || public.tfai_trade_fault(p_field || '_' || n || '_rate', p_rule, 'Enter a rate from 0 to 100 percent with at most 4 decimals.');
        ELSE v := v || jsonb_build_array(jsonb_build_object('from', s, 'rate', trim_scale(t::numeric)::text)); END IF;
      END LOOP;
      IF jsonb_array_length(v) > 40 THEN faults := faults || public.tfai_trade_fault(p_field, p_rule, 'At most 40 rates.'); END IF;
      SELECT jsonb_agg(z.value ORDER BY z.value ->> 'from') INTO v FROM jsonb_array_elements(v) z;
    WHEN 'MAIL' THEN
      v := '{}';
      FOR y IN SELECT z.key, z.value FROM jsonb_each(p_value) z LOOP
        IF y.key !~ '^(QUOTE|INVOICE|REMINDER|RECEIPT|STATEMENT)_(EN|ZH|ZHT)$' OR jsonb_typeof(y.value) NOT IN ('object', 'null') THEN faults := faults || public.tfai_trade_fault(p_field, p_rule, 'A list is expected.'); EXIT; END IF;
        m := '{}';
        FOR s, t IN VALUES ('subject', 'LINE:150'), ('body', 'TEXT:3000') LOOP
          SELECT q.v, q.faults INTO w, f FROM public.tfai_trade_value(p_company, y.key || '_' || s, t, p_rule, y.value -> s) q;
          faults := faults || f;
          IF w IS NOT NULL THEN
            m := m || jsonb_build_object(s, w);
            SELECT z.g[1] INTO t FROM regexp_matches(w #>> '{}', '\{([^{}]*)\}', 'g') z (g) WHERE z.g[1] NOT IN ('customer', 'number', 'total', 'open', 'paid', 'date', 'due', 'company') LIMIT 1;
            IF t IS NOT NULL THEN faults := faults || public.tfai_trade_fault(y.key || '_' || s, p_rule, 'This word is not known: {' || left(t, 40) || '}'); END IF;
          END IF;
        END LOOP;
        v := v || jsonb_build_object(y.key, nullif(m, '{}'::jsonb));  -- an empty text brings the text of the program back
      END LOOP;
  END CASE;
  IF faults <> '[]'::jsonb THEN v := NULL; END IF;
END $fn$;

-- what a person has to read on white paper: the contrast of WCAG 2.1 (relative luminance) of a colour of six hex digits against white
CREATE FUNCTION public.tfai_colour_contrast(p_hex text) RETURNS numeric LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT 1.05 / (sum(CASE WHEN c.v <= 0.04045 THEN c.v / 12.92 ELSE power((c.v + 0.055) / 1.055, 2.4) END * c.w) + 0.05)
    FROM (SELECT get_byte(decode(p_hex, 'hex'), i) / 255.0 AS v, (ARRAY[0.2126, 0.7152, 0.0722])[i + 1] AS w FROM generate_series(0, 2) i) c
$fn$;

-- A record as a whole: the given values over those of the version before (an empty one removes a field), each with its check, then the rules between the fields.
CREATE FUNCTION public.tfai_trade_check(p_company uuid, p_kind text, p_id uuid, p_old jsonb, p_new jsonb, OUT content jsonb, OUT faults jsonb) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE f record; w jsonb; e jsonb; a text; b text; c text; s text; v_keys text[];
BEGIN
  content := coalesce(p_old, '{}'::jsonb); faults := '[]';
  FOR f IN SELECT * FROM public.tfai_trade_fields() x WHERE p_kind = ANY (x.kinds) AND p_new ? x.field ORDER BY x.n LOOP
    SELECT q.v, q.faults INTO w, e FROM public.tfai_trade_value(p_company, f.field, f.spec, f.rule, p_new -> f.field) q;
    faults := faults || e;
    IF e <> '[]'::jsonb THEN CONTINUE; END IF;
    IF f.spec = 'MAIL' THEN w := nullif(jsonb_strip_nulls(coalesce(content -> 'mail', '{}'::jsonb) || coalesce(w, '{}'::jsonb)), '{}'::jsonb); END IF;
    content := CASE WHEN w IS NULL THEN content - f.field ELSE content || jsonb_build_object(f.field, w) END;
  END LOOP;
  SELECT coalesce(array_agg(z.value ->> 'field'), '{}') INTO v_keys FROM jsonb_array_elements(faults) z;
  IF p_kind <> 'LOOK' AND NOT content ? 'name' AND NOT 'name' = ANY (v_keys) THEN faults := faults || public.tfai_trade_fault('name', 'F-468', 'Enter a name.'); END IF;
  IF p_kind IN ('CUSTOMER', 'SUPPLIER', 'PRODUCT') AND NOT content ? 'currency' AND NOT 'currency' = ANY (v_keys) THEN content := content || '{"currency": "CAD"}'; END IF;
  -- an address: with any part of it the country counts; in Canada also the province and the postal code
  FOREACH a IN ARRAY CASE p_kind WHEN 'CUSTOMER' THEN ARRAY['bill', 'ship'] WHEN 'SUPPLIER' THEN ARRAY['bill'] ELSE '{}' END LOOP
    IF NOT content ?| ARRAY[a || '_line1', a || '_line2', a || '_city', a || '_province', a || '_postal'] THEN
      IF NOT v_keys && ARRAY[a || '_line1', a || '_line2', a || '_city', a || '_province', a || '_postal', a || '_country'] THEN content := content - (a || '_country'); END IF;
      CONTINUE;
    END IF;
    CONTINUE WHEN a || '_country' = ANY (v_keys);
    IF NOT content ? (a || '_country') THEN content := content || jsonb_build_object(a || '_country', 'CA'); END IF;
    CONTINUE WHEN content ->> (a || '_country') <> 'CA';
    s := content ->> (a || '_province');
    SELECT p.code INTO b FROM public.tfai_provinces() p WHERE p.code = upper(s) OR lower(p.name) = lower(s) OR (p.code = 'QC' AND lower(s) = 'québec') OR (p.code = 'NL' AND lower(s) = 'newfoundland') OR (p.code = 'YT' AND lower(s) = 'yukon territory');
    IF b IS NULL THEN faults := faults || public.tfai_trade_fault(a || '_province', 'F-472', 'Choose the province or territory.'); ELSE content := content || jsonb_build_object(a || '_province', b); END IF;
    c := upper(regexp_replace(coalesce(content ->> (a || '_postal'), ''), '[ -]', '', 'g'));
    c := left(c, 3) || ' ' || substr(c, 4);
    IF c !~ '^[ABCEGHJKLMNPRSTVXY][0-9][A-Z] [0-9][A-Z][0-9]$' THEN faults := faults || public.tfai_trade_fault(a || '_postal', 'F-472', 'The postal code has the form A1A 1A1.'); ELSE content := content || jsonb_build_object(a || '_postal', c); END IF;
  END LOOP;
  IF p_kind = 'PRODUCT' THEN
    IF NOT content ? 'price' AND NOT 'price' = ANY (v_keys) THEN faults := faults || public.tfai_trade_fault('price', 'F-475', 'Enter a price. 0.00 is possible.'); END IF;
    IF NOT content ?| '{income_account,cost_account}' AND NOT v_keys && '{income_account,cost_account}' AND EXISTS (SELECT 1 FROM public.tfai_chart_account x WHERE x.company_id = p_company AND x.state = 'ACTIVE') THEN
      faults := faults || public.tfai_trade_fault('income_account', 'F-476', 'Choose where a sale of this product counts.');
    END IF;
  ELSIF p_kind = 'TAX' THEN
    IF NOT content ? 'short' AND NOT 'short' = ANY (v_keys) THEN faults := faults || public.tfai_trade_fault('short', 'F-468', 'Enter the short name that stands on the invoice.');
    ELSIF upper(regexp_replace(content ->> 'short', '[^A-Za-z0-9]', '', 'g')) IN ('GST', 'HST', 'GSTHST', 'TPS', 'TVH', 'TPSTVH') THEN faults := faults || public.tfai_trade_fault('short', 'F-468', 'GST and HST are in the list already, with the rates of the CRA.');
    ELSIF EXISTS (SELECT 1 FROM public.tfai_trade_now(p_company, 'TAX') x WHERE x.state = 'ACTIVE' AND x.id IS DISTINCT FROM p_id AND lower(x.content ->> 'short') = lower(tfai_trade_check.content ->> 'short')) THEN
      faults := faults || public.tfai_trade_fault('short', 'F-468', 'There is a tax with this short name already.');
    END IF;
    IF NOT content ? 'rates' AND NOT EXISTS (SELECT 1 FROM unnest(v_keys) z WHERE z LIKE 'rates%') THEN faults := faults || public.tfai_trade_fault('rates_1_rate', 'F-477', 'Enter at least one rate with its first day.'); END IF;
  END IF;
  IF p_id IS NOT NULL AND p_kind IN ('CUSTOMER', 'SUPPLIER') AND p_old ->> 'currency' <> content ->> 'currency' AND (SELECT u.papers FROM public.tfai_trade_use(p_company, p_id) u) > 0 THEN
    faults := faults || public.tfai_trade_fault('currency', 'F-473', 'The currency cannot change, because invoices exist in ' || (p_old ->> 'currency') || '. Add a second record.');
  END IF;
END $fn$;

-- Where a record is used: papers of a customer or supplier are the accepted invoices under one of its names, for a tax the records that name it. A used record can be archived, never deleted.
CREATE FUNCTION public.tfai_trade_use(p_company uuid, p_id uuid) RETURNS TABLE (papers int) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH r AS (SELECT x.kind, x.no FROM public.tfai_trade_record x WHERE x.company_id = p_company AND x.id = p_id),
  k AS (SELECT DISTINCT v.name_key FROM public.tfai_trade_version v WHERE v.company_id = p_company AND v.record_id = p_id)
  SELECT CASE (SELECT r.kind FROM r)
    WHEN 'CUSTOMER' THEN (SELECT count(DISTINCT i.source_id) FROM public.tfai_customer_invoice i WHERE i.company_id = p_company AND i.customer_key IN (SELECT k.name_key FROM k) AND public.tfai_invoice_state(p_company, i.source_id) = 'ACCEPTED')
    WHEN 'SUPPLIER' THEN (SELECT count(DISTINCT i.source_id) FROM public.tfai_supplier_document i WHERE i.company_id = p_company AND i.supplier_key IN (SELECT k.name_key FROM k) AND public.tfai_invoice_state(p_company, i.source_id) = 'ACCEPTED')
    WHEN 'TAX' THEN (SELECT count(*) FROM public.tfai_trade_now(p_company, NULL) x WHERE x.content -> 'taxes' ? ('T' || (SELECT r.no FROM r))) ELSE 0 END::int
$fn$;

-- the answer of a supplier about a T4A slip is kept once, in the register of payees
CREATE FUNCTION public.tfai_trade_t4a(p_company uuid, p_key text) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT e.content ->> 't4a' FROM public.tfai_register_now(p_company, 'PAYEE') e WHERE public.tfai_supplier_key(e.content ->> 'name') = p_key ORDER BY e.id DESC LIMIT 1
$fn$;

CREATE FUNCTION public.tfai_trade_json(p_company uuid, r record) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  RETURN jsonb_strip_nulls(jsonb_build_object('id', r.id, 'no', r.no, 'kind', r.kind, 'version_no', r.version_no, 'state', r.state, 'name', nullif(r.name, 'LOOK'), 'values', r.content, 'code', CASE WHEN r.kind = 'TAX' THEN 'T' || r.no END,
    't4a', CASE WHEN r.kind = 'SUPPLIER' THEN public.tfai_trade_t4a(p_company, r.name_key) END, 'origin', r.origin, 'set_at', r.set_at, 'set_by', public.tfai_person_name(r.set_by_id)));
END $fn$;

-- one version of one record; the caller holds the lock of the company
CREATE FUNCTION public.tfai_trade_write(p_company uuid, p_user bigint, p_kind text, p_id uuid, p_state text, p_content jsonb, p_origin text, p_reason text) RETURNS uuid LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_id uuid := p_id; v_name text := CASE p_kind WHEN 'LOOK' THEN 'LOOK' ELSE p_content ->> 'name' END;
BEGIN
  IF v_id IS NULL THEN
    INSERT INTO public.tfai_trade_record (company_id, kind, no, created_by_id, created_at)
    SELECT p_company, p_kind, coalesce(max(x.no), 0) + 1, p_user, public.tfai_clock() FROM public.tfai_trade_record x WHERE x.company_id = p_company AND x.kind = p_kind RETURNING id INTO v_id;
  END IF;
  INSERT INTO public.tfai_trade_version (company_id, record_id, version_no, state, name, name_key, content, origin, reason, set_by_id, set_at)
  SELECT p_company, v_id, coalesce(max(x.version_no), 0) + 1, p_state, v_name, coalesce(public.tfai_supplier_key(v_name), 'X'), p_content, p_origin, p_reason, p_user, public.tfai_clock()
    FROM public.tfai_trade_version x WHERE x.company_id = p_company AND x.record_id = v_id;
  RETURN v_id;
END $fn$;

-- a user of a CPA keeps customers, products and the look; suppliers and taxes belong to the bookkeeping. Taxes are set by a person in the web app only.
CREATE FUNCTION public.tfai_trade_may(p_company uuid, p_user bigint, p_kind text) RETURNS void LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  IF p_kind IN ('SUPPLIER', 'TAX') AND NOT public.tfai_line_confirm_right(p_company, p_user) THEN RAISE EXCEPTION 'E-AUTH-ROLE' USING ERRCODE = 'TFA01'; END IF;
  IF p_kind IN ('TAX', 'LOOK') THEN PERFORM public.tfai_web_only(); END IF;
END $fn$;
CREATE FUNCTION public.tfai_trade_kind(p jsonb, p_allowed text[]) RETURNS text LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  IF NOT coalesce(p ->> 'kind', '') = ANY (p_allowed) THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', 'kind', 'allowed', p_allowed)); END IF;
  RETURN p ->> 'kind';
END $fn$;

CREATE FUNCTION public.tfai_trade_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_kind text;
  v_action text := coalesce(p ->> 'action', 'SAVE');
  v_origin text := CASE WHEN session_user = 'tfai_app' AND public.tfai_call_kind() IS DISTINCT FROM 'APP' THEN 'AI' ELSE 'PERSON' END;
  v_given jsonb := coalesce(p -> 'values', '{}'::jsonb);
  v_id uuid := public.tfai_uuid(p ->> 'id');
  v_reason text; v_t4a text; v_old text; k text; o record; n record; c record;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_kind := public.tfai_trade_kind(p, '{CUSTOMER,SUPPLIER,PRODUCT,TAX,LOOK}');
  PERFORM public.tfai_trade_may(p_company, p_user, v_kind);
  v_reason := public.tfai_note_text(p, 'reason', 400, true);
  IF length(v_reason) < 3 THEN PERFORM public.tfai_refuse('E-INPUT-TEXT', '{"field": "reason", "min": 3}'); END IF;
  IF v_action NOT IN ('SAVE', 'ARCHIVE', 'RESTORE', 'DELETE') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "action", "allowed": ["SAVE", "ARCHIVE", "RESTORE", "DELETE"]}'); END IF;
  IF jsonb_typeof(v_given) <> 'object' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "values"}'); END IF;
  SELECT z INTO k FROM jsonb_object_keys(v_given) z WHERE NOT (z = 't4a' AND v_kind = 'SUPPLIER') AND NOT EXISTS (SELECT 1 FROM public.tfai_trade_fields() f WHERE v_kind = ANY (f.kinds) AND f.field = z) ORDER BY 1 LIMIT 1;
  IF k IS NOT NULL THEN PERFORM public.tfai_refuse('E-INPUT', jsonb_build_object('field', left(k, 40), 'allowed', (SELECT jsonb_agg(f.field ORDER BY f.n) FROM public.tfai_trade_fields() f WHERE v_kind = ANY (f.kinds)))); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-trade:' || p_company, 0));
  IF v_kind = 'LOOK' THEN SELECT x.id INTO v_id FROM public.tfai_trade_now(p_company, 'LOOK') x; END IF;
  SELECT * INTO o FROM public.tfai_trade_now(p_company, v_kind) x WHERE x.id = v_id;
  IF o.id IS NULL AND (p ? 'id' OR v_action <> 'SAVE') THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
  IF o.id IS NOT NULL AND o.version_no::text IS DISTINCT FROM p ->> 'version_no' THEN PERFORM public.tfai_refuse('E-STATE-TRANSITION', jsonb_build_object('version_no', o.version_no)); END IF;
  IF v_action <> 'SAVE' THEN
    IF v_kind = 'LOOK' THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "action"}'); END IF;
    PERFORM public.tfai_web_only();
    IF v_action = 'DELETE' AND (SELECT u.papers FROM public.tfai_trade_use(p_company, o.id) u) > 0 THEN PERFORM public.tfai_refuse('E-TRADE-USED', jsonb_build_object('name', o.name)); END IF;
    IF v_action = 'RESTORE' AND v_kind = 'TAX' AND EXISTS (SELECT 1 FROM public.tfai_trade_now(p_company, 'TAX') x WHERE x.state = 'ACTIVE' AND x.id <> o.id AND lower(x.content ->> 'short') = lower(o.content ->> 'short')) THEN
      PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', public.tfai_trade_fault('short', 'F-468', 'There is a tax with this short name already.')));
    END IF;
    IF v_action <> 'DELETE' AND o.state = (CASE v_action WHEN 'ARCHIVE' THEN 'ARCHIVED' ELSE 'ACTIVE' END) THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'record', public.tfai_trade_json(p_company, o)); END IF;
    -- the last version of a deleted record holds its name alone; the versions before it stay as its history
    PERFORM public.tfai_trade_write(p_company, p_user, v_kind, o.id, CASE v_action WHEN 'ARCHIVE' THEN 'ARCHIVED' WHEN 'RESTORE' THEN 'ACTIVE' ELSE 'DELETED' END, CASE v_action WHEN 'DELETE' THEN jsonb_build_object('name', o.name) ELSE o.content END, v_origin, v_reason);
  ELSE
    IF o.state = 'ARCHIVED' THEN PERFORM public.tfai_refuse('E-TRADE-ARCHIVED', jsonb_build_object('name', o.name)); END IF;
    SELECT * INTO c FROM public.tfai_trade_check(p_company, v_kind, o.id, o.content, v_given - 't4a');
    IF v_given ? 't4a' THEN
      v_t4a := upper(coalesce(v_given ->> 't4a', ''));
      IF v_t4a NOT IN ('YES', 'NO', '') THEN c.faults := c.faults || public.tfai_trade_fault('t4a', 'F-468', 'Choose yes or no.'); END IF;
    END IF;
    IF c.faults <> '[]'::jsonb THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', c.faults)); END IF;
    -- the same name twice is a question to the person, not a fault
    IF v_kind <> 'LOOK' AND NOT coalesce(p -> 'second' = 'true'::jsonb, false) AND public.tfai_supplier_key(c.content ->> 'name') IS DISTINCT FROM o.name_key THEN
      SELECT x.id, x.name, x.state INTO n FROM public.tfai_trade_now(p_company, v_kind) x WHERE x.name_key = public.tfai_supplier_key(c.content ->> 'name') AND x.id IS DISTINCT FROM o.id ORDER BY x.state = 'ACTIVE' DESC, x.no LIMIT 1;
      IF FOUND THEN PERFORM public.tfai_refuse('E-NAME-EXISTS', jsonb_build_object('field', 'name', 'id', n.id, 'name', n.name, 'state', n.state)); END IF;
    END IF;
    IF v_kind = 'SUPPLIER' THEN v_old := public.tfai_trade_t4a(p_company, public.tfai_supplier_key(c.content ->> 'name'));
      -- the answer about the T4A goes with a new name
      IF v_old IS NULL AND coalesce(v_t4a, '') = '' AND o.id IS NOT NULL THEN v_t4a := public.tfai_trade_t4a(p_company, o.name_key); END IF;
    END IF;
    IF o.id IS NOT NULL AND o.content = c.content AND (coalesce(v_t4a, '') = '' OR v_t4a IS NOT DISTINCT FROM v_old) THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'record', public.tfai_trade_json(p_company, o)); END IF;
    v_id := o.id;
    IF o.id IS NULL OR o.content <> c.content THEN v_id := public.tfai_trade_write(p_company, p_user, v_kind, o.id, 'ACTIVE', c.content, v_origin, v_reason); END IF;
    IF coalesce(v_t4a, '') <> '' AND v_t4a IS DISTINCT FROM v_old THEN
      PERFORM public.tfai_register_set_do(p_company, p_user, jsonb_build_object('entries', jsonb_build_array(jsonb_build_object('kind', 'PAYEE', 'values', jsonb_build_object('name', c.content ->> 'name', 't4a', v_t4a), 'reason', 'Answered with the record of the supplier'))));
    END IF;
  END IF;
  SELECT * INTO n FROM public.tfai_trade_now(p_company, v_kind) x WHERE x.id = coalesce(v_id, o.id);
  PERFORM public.tfai_audit(p_company, p_user, 'TRADE_RECORD_SET', 'trade_record:' || coalesce(v_id, o.id), jsonb_build_object('kind', v_kind, 'no', coalesce(n.no, o.no), 'action', CASE WHEN o.id IS NULL THEN 'ADD' ELSE v_action END, 'origin', v_origin,
    'version_no', coalesce(n.version_no, o.version_no + 1), 'fields', (SELECT jsonb_agg(z ORDER BY z) FROM (SELECT jsonb_object_keys(coalesce(o.content, '{}'::jsonb) || coalesce(n.content, '{}'::jsonb)) AS z) q WHERE o.content -> z IS DISTINCT FROM n.content -> z)));
  RETURN jsonb_build_object('outcome', CASE v_action WHEN 'DELETE' THEN 'DELETED' ELSE 'RECORDED' END, 'record', CASE WHEN v_action <> 'DELETE' THEN public.tfai_trade_json(p_company, n) END);
END $fn$;

-- names on accepted invoices that have no record yet; a person takes the list once
CREATE FUNCTION public.tfai_trade_found(p_company uuid, p_kind text) RETURNS TABLE (key text, name text, papers int, currency text, last_day date) LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH i AS (SELECT x.customer_key AS key, x.customer AS name, x.source_id, x.currency, x.issue_date FROM public.tfai_customer_invoice x WHERE p_kind = 'CUSTOMER' AND x.company_id = p_company AND public.tfai_invoice_state(p_company, x.source_id) = 'ACCEPTED'
             UNION ALL SELECT x.supplier_key, x.supplier, x.source_id, x.currency, x.issue_date FROM public.tfai_supplier_document x WHERE p_kind = 'SUPPLIER' AND x.company_id = p_company AND public.tfai_invoice_state(p_company, x.source_id) = 'ACCEPTED')
  SELECT i.key, (array_agg(public.tfai_clean_line(i.name) ORDER BY i.issue_date DESC NULLS LAST, i.name))[1], count(DISTINCT i.source_id)::int, mode() WITHIN GROUP (ORDER BY i.currency), max(i.issue_date)
    FROM i WHERE i.key <> '' AND length(public.tfai_clean_line(i.name)) BETWEEN 1 AND 120 AND NOT public.tfai_text_has_sin(i.name)
     AND NOT EXISTS (SELECT 1 FROM public.tfai_trade_version v JOIN public.tfai_trade_record r ON r.company_id = v.company_id AND r.id = v.record_id WHERE v.company_id = p_company AND r.kind = p_kind AND v.name_key = i.key)
   GROUP BY i.key
$fn$;
CREATE FUNCTION public.tfai_trade_take_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_kind text; x record; n int := 0;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_kind := public.tfai_trade_kind(p, '{CUSTOMER,SUPPLIER}');
  PERFORM public.tfai_trade_may(p_company, p_user, v_kind);
  PERFORM public.tfai_web_only();
  IF coalesce(jsonb_typeof(p -> 'keys'), '') <> 'array' OR jsonb_array_length(p -> 'keys') NOT BETWEEN 1 AND 200 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "keys"}'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-trade:' || p_company, 0));
  FOR x IN SELECT f.* FROM public.tfai_trade_found(p_company, v_kind) f WHERE p -> 'keys' ? f.key ORDER BY lower(f.name), f.key LOOP
    PERFORM public.tfai_trade_write(p_company, p_user, v_kind, NULL, 'ACTIVE', jsonb_build_object('name', x.name, 'currency', coalesce(x.currency, 'CAD')), 'INVOICES', NULL);
    n := n + 1;
  END LOOP;
  IF n > 0 THEN PERFORM public.tfai_audit(p_company, p_user, 'TRADE_RECORDS_TAKEN', 'company:' || p_company, jsonb_build_object('kind', v_kind, 'taken', n, 'origin', 'INVOICES')); END IF;
  RETURN jsonb_build_object('outcome', CASE WHEN n > 0 THEN 'RECORDED' ELSE 'UNCHANGED' END, 'taken', n);
END $fn$;

-- ---- lists as CSV: read here, line by line, with the same check as the form
-- the lines of a file as cells; line 1 holds the headings. A quoted cell may go over several lines of text, at most 20.
CREATE FUNCTION public.tfai_trade_csv(p_body text) RETURNS TABLE (line int, cells text[]) LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE l text; buf text; k int := 0; v_delim text;
BEGIN
  line := 0;
  FOREACH l IN ARRAY string_to_array(replace(replace(ltrim(p_body, U&'\FEFF'), E'\r\n', E'\n'), E'\r', E'\n'), E'\n') LOOP
    buf := CASE WHEN k = 0 THEN l ELSE buf || E'\n' || l END;
    k := k + 1;
    IF (length(buf) - length(replace(buf, '"', ''))) % 2 = 1 THEN
      IF k >= 20 THEN PERFORM public.tfai_refuse('E-CSV-QUOTE', jsonb_build_object('line', line + 1)); END IF;
      CONTINUE;
    END IF;
    k := 0; line := line + 1;
    IF line = 1 THEN SELECT z.d INTO v_delim FROM (VALUES (',', 1), (';', 2), (E'\t', 3)) z (d, o) ORDER BY length(buf) - length(replace(buf, z.d, '')) DESC, z.o LIMIT 1; END IF;
    CONTINUE WHEN line > 1 AND btrim(buf, E' "\t\n' || v_delim) = '';
    -- the mark that this program puts before a formula in its own files is taken away again
    cells := ARRAY(SELECT btrim(regexp_replace(c.v, '^''(?=[=+@\t-])', ''), E' \t\n') FROM unnest(public.tfai_csv_fields(buf, v_delim)) WITH ORDINALITY c (v, n) ORDER BY c.n);
    RETURN NEXT;
  END LOOP;
  IF k > 0 THEN PERFORM public.tfai_refuse('E-CSV-QUOTE', jsonb_build_object('line', line + 1)); END IF;
END $fn$;

-- which column is which: the headings that people and other programs use. First name and last name, or two parts of a street, come together in one field.
CREATE FUNCTION public.tfai_trade_map(p_kind text, p_head text[]) RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  WITH h AS (SELECT c.n, regexp_replace(lower(c.v), '[^a-z0-9]', '', 'g') AS w FROM unnest(p_head) WITH ORDINALITY c (v, n)),
  m AS (SELECT DISTINCT ON (h.n) h.n, h.w, f.field FROM h JOIN public.tfai_trade_fields() f ON p_kind = ANY (f.kinds) AND h.w = ANY (string_to_array(f.words, '|')) ORDER BY h.n, f.n),
  one AS (SELECT m.*, row_number() OVER (PARTITION BY m.field ORDER BY m.n) AS k, bool_or(m.w LIKE '%firstname') OVER (PARTITION BY m.field) AND bool_or(m.w LIKE '%lastname') OVER (PARTITION BY m.field) AS parts FROM m)
  SELECT coalesce(jsonb_object_agg(q.field, q.cols), '{}'::jsonb) FROM (SELECT one.field, jsonb_agg(one.n ORDER BY one.n) AS cols FROM one WHERE one.k = 1 OR (one.parts AND one.k <= 3) GROUP BY one.field) q
$fn$;

-- a cell in the words of people as the value that a field keeps: "Net 30", "Ontario", "HST ON; PST", the name of an account
CREATE FUNCTION public.tfai_trade_from_text(p_company uuid, p_spec text, p_text text) RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT CASE split_part(p_spec, ':', 1)
    WHEN 'INT' THEN to_jsonb(CASE WHEN p_text ~* '^(due )?(on|upon) receipt$' THEN '0' ELSE coalesce((regexp_match(p_text, '^(?:net )?([0-9]{1,4})(?: days?)?$', 'i'))[1], p_text) END)
    WHEN 'CHOICE' THEN to_jsonb(CASE WHEN p_text ~* '^(en|english)$' THEN 'EN' WHEN p_text ~* '(traditional|繁)' THEN 'ZHT' WHEN p_text ~* '^(zh|chinese|simplified chinese|chinese \(simplified\)|中文|简体中文)$' THEN 'ZH' ELSE p_text END)
    WHEN 'ACCOUNT' THEN to_jsonb(coalesce((SELECT a.id::text FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.state = 'ACTIVE' AND lower(a.name) = lower(p_text) LIMIT 1), p_text))
    WHEN 'TAXES' THEN (SELECT jsonb_agg(coalesce(q.code, btrim(z.t))) FROM regexp_split_to_table(p_text, '[;,/+|]') z (t) LEFT JOIN LATERAL (SELECT x.code FROM public.tfai_sale_taxes(p_company, public.tfai_today()) x
                         WHERE x.state = 'ACTIVE' AND upper(btrim(z.t)) IN (x.code, upper(x.name), upper(x.short), replace(x.code, '_', ' ')) ORDER BY x.code = upper(btrim(z.t)) DESC, x.origin = 'OWN' DESC, x.code LIMIT 1) q ON true WHERE btrim(z.t) <> '')
    ELSE to_jsonb(p_text) END
$fn$;

-- every line of the file with its check. EXISTS: a record of this name is there already; TWICE: the name stands in an earlier line of the file.
CREATE FUNCTION public.tfai_trade_lines(p_company uuid, p_kind text, p_body text, p_map jsonb) RETURNS TABLE (line int, cells text[], content jsonb, faults jsonb) LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_have text[] := ARRAY(SELECT x.name_key FROM public.tfai_trade_now(p_company, p_kind) x);
  v_seen jsonb := '{}'; v_map jsonb; x record; m record; v_new jsonb; t text; v_key text;
BEGIN
  SELECT jsonb_agg(jsonb_build_object('field', f.field, 'spec', f.spec, 'cols', p_map -> f.field) ORDER BY f.n) INTO v_map FROM public.tfai_trade_fields() f WHERE p_kind = ANY (f.kinds) AND p_map ? f.field;
  FOR x IN SELECT c.line, c.cells FROM public.tfai_trade_csv(p_body) c WHERE c.line > 1 ORDER BY c.line LOOP
    v_new := '{}';
    FOR m IN SELECT z.value ->> 'field' AS field, z.value ->> 'spec' AS spec, z.value -> 'cols' AS cols FROM jsonb_array_elements(v_map) z LOOP
      SELECT string_agg(x.cells[c.v::int], ' ' ORDER BY c.n) INTO t FROM jsonb_array_elements_text(m.cols) WITH ORDINALITY c (v, n) WHERE coalesce(x.cells[c.v::int], '') <> '';
      IF t IS NOT NULL THEN v_new := v_new || jsonb_build_object(m.field, public.tfai_trade_from_text(p_company, m.spec, t)); END IF;
    END LOOP;
    line := x.line; cells := x.cells;
    SELECT q.content, q.faults INTO content, faults FROM public.tfai_trade_check(p_company, p_kind, NULL, NULL, v_new) q;
    v_key := public.tfai_supplier_key(content ->> 'name');
    IF v_key = ANY (v_have) THEN faults := faults || public.tfai_trade_fault('name', 'F-513', 'A record with this name exists already.');
    ELSIF v_seen ? v_key THEN faults := faults || public.tfai_trade_fault('name', 'F-513', 'The name stands in line ' || (v_seen ->> v_key) || ' of the file already.'); END IF;
    IF v_key IS NOT NULL AND NOT v_seen ? v_key THEN v_seen := v_seen || jsonb_build_object(v_key, x.line); END IF;
    RETURN NEXT;
  END LOOP;
END $fn$;

CREATE FUNCTION public.tfai_trade_file_map(p_kind text, p_cols int, p_map jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN
  IF jsonb_typeof(p_map) <> 'object' OR EXISTS (SELECT 1 FROM jsonb_each(p_map) z WHERE NOT EXISTS (SELECT 1 FROM public.tfai_trade_fields() f WHERE p_kind = ANY (f.kinds) AND f.field = z.key AND f.words IS NOT NULL)
       OR jsonb_typeof(z.value) <> 'array' OR jsonb_array_length(z.value) NOT BETWEEN 1 AND 5 OR EXISTS (SELECT 1 FROM jsonb_array_elements(z.value) c WHERE NOT public.tfai_intake_int(c.value, 1, p_cols))) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "map"}'); END IF;
  IF NOT p_map ? 'name' THEN PERFORM public.tfai_refuse('E-CSV-NAME', '{"field": "map"}'); END IF;
  RETURN p_map;
END $fn$;

-- a file with its check, before it is taken, or what was left of it after that
CREATE FUNCTION public.tfai_trade_file_json(p_company uuid, f public.tfai_trade_file, p_map jsonb, p_offset int) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_head text[]; v_map jsonb; v_rows jsonb; v_out jsonb;
BEGIN
  v_out := jsonb_strip_nulls(jsonb_build_object('id', f.id, 'kind', f.kind, 'name', f.name, 'added_at', f.added_at, 'taken_at', f.taken_at, 'taken', f.taken));
  IF f.taken_at IS NOT NULL THEN RETURN v_out || jsonb_build_object('left', f."left"); END IF;
  IF f.body IS NULL THEN RETURN v_out || '{"replaced": true}'; END IF;
  SELECT c.cells INTO v_head FROM public.tfai_trade_csv(f.body) c WHERE c.line = 1;
  v_map := coalesce(p_map, public.tfai_trade_map(f.kind, v_head));
  v_out := v_out || jsonb_build_object('map', v_map, 'columns', to_jsonb(v_head), 'fields', (SELECT jsonb_agg(z.field ORDER BY z.n) FROM public.tfai_trade_fields() z WHERE f.kind = ANY (z.kinds) AND z.words IS NOT NULL));
  IF NOT v_map ? 'name' THEN RETURN v_out || '{"nameless": true}'; END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('line', l.line, 'content', l.content, 'faults', l.faults) ORDER BY l.line), '[]'::jsonb) INTO v_rows FROM public.tfai_trade_lines(p_company, f.kind, f.body, v_map) l;
  RETURN v_out || (SELECT jsonb_build_object('lines', count(*), 'good', count(*) FILTER (WHERE z.value -> 'faults' = '[]'::jsonb),
      'doubtful', coalesce((SELECT jsonb_agg(jsonb_build_object('line', q.value -> 'line', 'name', q.value #> '{content,name}', 'faults', q.value -> 'faults') ORDER BY q.o) FROM (SELECT d.value, d.o, row_number() OVER (ORDER BY d.o) AS k FROM jsonb_array_elements(v_rows) WITH ORDINALITY d (value, o) WHERE d.value -> 'faults' <> '[]'::jsonb) q WHERE q.k > p_offset AND q.k <= p_offset + 100), '[]'::jsonb),
      'sample', coalesce((SELECT jsonb_agg(jsonb_build_object('line', q.value -> 'line', 'values', q.value -> 'content') ORDER BY q.o) FROM (SELECT d.value, d.o, row_number() OVER (ORDER BY d.o) AS k FROM jsonb_array_elements(v_rows) WITH ORDINALITY d (value, o) WHERE d.value -> 'faults' = '[]'::jsonb) q WHERE q.k <= 10), '[]'::jsonb))
      FROM jsonb_array_elements(v_rows) z);
END $fn$;

CREATE FUNCTION public.tfai_trade_file_add_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE v_kind text; v_name text; v_text text := p ->> 'text'; f public.tfai_trade_file; v_lines int; v_bad int; v_first int;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_kind := public.tfai_trade_kind(p, '{CUSTOMER,SUPPLIER,PRODUCT}');
  v_name := public.tfai_note_text(p, 'name', 200);
  PERFORM public.tfai_trade_may(p_company, p_user, v_kind);
  PERFORM public.tfai_web_only();
  IF jsonb_typeof(p -> 'text') IS DISTINCT FROM 'string' OR btrim(v_text, E' \r\n\t' || U&'\FEFF') = '' THEN PERFORM public.tfai_refuse('E-CSV-EMPTY', '{"field": "file"}'); END IF;
  IF octet_length(v_text) > 2097152 THEN PERFORM public.tfai_refuse('E-CSV-SIZE', '{"field": "file"}'); END IF;
  SELECT count(*) FILTER (WHERE c.line > 1), min(c.line) FILTER (WHERE public.tfai_text_has_sin(array_to_string(c.cells, ' | '))), min(c.line) FILTER (WHERE c.line > 1) INTO v_lines, v_bad, v_first FROM public.tfai_trade_csv(v_text) c;
  IF v_bad IS NOT NULL THEN PERFORM public.tfai_refuse('E-CSV-PRIVATE', jsonb_build_object('field', 'file', 'line', v_bad)); END IF;
  IF v_first IS NULL THEN PERFORM public.tfai_refuse('E-CSV-EMPTY', '{"field": "file"}'); END IF;
  IF v_lines > 1000 THEN PERFORM public.tfai_refuse('E-CSV-LINES', jsonb_build_object('field', 'file', 'lines', v_lines)); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-trade:' || p_company, 0));
  UPDATE public.tfai_trade_file SET body = NULL WHERE company_id = p_company AND kind = v_kind AND body IS NOT NULL;
  INSERT INTO public.tfai_trade_file (company_id, kind, name, sha256, body, added_by_id, added_at)
  VALUES (p_company, v_kind, v_name, encode(sha256(convert_to(v_text, 'UTF8')), 'hex'), v_text, p_user, public.tfai_clock()) RETURNING * INTO f;
  RETURN jsonb_build_object('outcome', 'RECORDED', 'file', public.tfai_trade_file_json(p_company, f, NULL, 0));
END $fn$;

CREATE FUNCTION public.tfai_trade_file_take_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE f public.tfai_trade_file; v_head text[]; v_map jsonb; x record; n int := 0; v_left jsonb := '[]';
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-trade:' || p_company, 0));
  SELECT * INTO f FROM public.tfai_trade_file z WHERE z.company_id = p_company AND z.id = public.tfai_uuid(p ->> 'file_id') FOR UPDATE;
  IF f.id IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "file_id"}'); END IF;
  PERFORM public.tfai_trade_may(p_company, p_user, f.kind);
  IF f.taken_at IS NOT NULL THEN RETURN jsonb_build_object('outcome', 'UNCHANGED', 'file', public.tfai_trade_file_json(p_company, f, NULL, 0)); END IF;
  IF f.body IS NULL THEN PERFORM public.tfai_refuse('E-CSV-REPLACED', '{"field": "file_id"}'); END IF;
  SELECT c.cells INTO v_head FROM public.tfai_trade_csv(f.body) c WHERE c.line = 1;
  v_map := public.tfai_trade_file_map(f.kind, cardinality(v_head), coalesce(p -> 'map', public.tfai_trade_map(f.kind, v_head)));
  FOR x IN SELECT * FROM public.tfai_trade_lines(p_company, f.kind, f.body, v_map) LOOP
    IF x.faults = '[]'::jsonb THEN PERFORM public.tfai_trade_write(p_company, p_user, f.kind, NULL, 'ACTIVE', x.content, 'FILE', NULL); n := n + 1;
    ELSE v_left := v_left || jsonb_build_array(jsonb_build_object('line', x.line, 'name', x.content ->> 'name', 'cells', to_jsonb(x.cells), 'faults', x.faults)); END IF;
  END LOOP;
  UPDATE public.tfai_trade_file SET body = NULL, map = jsonb_build_object('fields', v_map, 'columns', to_jsonb(v_head)), taken = n, "left" = v_left, taken_by_id = p_user, taken_at = public.tfai_clock() WHERE company_id = p_company AND id = f.id RETURNING * INTO f;
  PERFORM public.tfai_audit(p_company, p_user, 'TRADE_RECORDS_TAKEN', 'trade_file:' || f.id, jsonb_build_object('kind', f.kind, 'taken', n, 'left', jsonb_array_length(v_left), 'origin', 'FILE'));
  RETURN jsonb_build_object('outcome', 'RECORDED', 'file', public.tfai_trade_file_json(p_company, f, NULL, 0));
END $fn$;

-- the lines that were left, as a file: what is wrong, then the line as it came; a cell that begins like a formula is written as text
CREATE FUNCTION public.tfai_trade_file_left(f public.tfai_trade_file) RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT 'Line,Reason,' || (SELECT string_agg(public.tfai_csv_cell(c.v), ',' ORDER BY c.n) FROM jsonb_array_elements_text(f.map -> 'columns') WITH ORDINALITY c (v, n)) || E'\r\n'
    || coalesce((SELECT string_agg((l.value ->> 'line') || ',' || public.tfai_csv_cell((SELECT string_agg((z.value ->> 'field') || ': ' || (z.value ->> 'says'), ' ' ORDER BY z.n) FROM jsonb_array_elements(l.value -> 'faults') WITH ORDINALITY z (value, n)))
         || ',' || (SELECT string_agg(public.tfai_csv_cell(c.v), ',' ORDER BY c.n) FROM jsonb_array_elements_text(l.value -> 'cells') WITH ORDINALITY c (v, n)), E'\r\n' ORDER BY (l.value ->> 'line')::int) FROM jsonb_array_elements(f."left") l), '') || E'\r\n'
$fn$;

-- ---- the logo: PNG or JPG by its bytes, never by its name, with the size that stands in the picture
CREATE FUNCTION public.tfai_picture_size(b bytea, OUT type text, OUT width int, OUT height int) LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE i int := 2; n int := octet_length(b); m int;
BEGIN
  IF n >= 33 AND substring(b FROM 1 FOR 8) = '\x89504e470d0a1a0a'::bytea AND substring(b FROM 13 FOR 4) = 'IHDR'::bytea THEN
    type := 'image/png'; width := ('x' || encode(substring(b FROM 17 FOR 4), 'hex'))::bit(32)::int; height := ('x' || encode(substring(b FROM 21 FOR 4), 'hex'))::bit(32)::int;
  ELSIF n >= 20 AND substring(b FROM 1 FOR 3) = '\xffd8ff'::bytea THEN
    WHILE i + 8 < n LOOP
      IF get_byte(b, i) <> 255 THEN RETURN; END IF;
      m := get_byte(b, i + 1);
      IF m = 255 THEN i := i + 1; CONTINUE; END IF;
      IF m BETWEEN 192 AND 207 AND m NOT IN (196, 200, 204) THEN
        type := 'image/jpeg'; height := get_byte(b, i + 5) * 256 + get_byte(b, i + 6); width := get_byte(b, i + 7) * 256 + get_byte(b, i + 8); RETURN;
      END IF;
      i := i + 2 + CASE WHEN m BETWEEN 208 AND 216 OR m = 1 THEN 0 ELSE get_byte(b, i + 2) * 256 + get_byte(b, i + 3) END;
    END LOOP;
  END IF;
END $fn$;
CREATE FUNCTION public.tfai_trade_logo_now(p_company uuid) RETURNS public.tfai_trade_logo LANGUAGE sql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
  SELECT x.* FROM public.tfai_trade_logo x WHERE x.company_id = p_company ORDER BY x.version_no DESC LIMIT 1
$fn$;
CREATE FUNCTION public.tfai_trade_logo_set_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE o public.tfai_trade_logo; b bytea; s record; v_says text;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  PERFORM public.tfai_web_only();
  PERFORM pg_advisory_xact_lock(hashtextextended('tfai-trade:' || p_company, 0));
  o := public.tfai_trade_logo_now(p_company);
  SELECT * INTO s FROM public.tfai_picture_size(NULL);
  IF p ? 'remove' AND p -> 'remove' <> 'true'::jsonb OR (p ? 'remove') = (p ? 'data') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "data"}'); END IF;
  IF p ? 'data' THEN
    IF coalesce(p ->> 'data', '') !~ '^[A-Za-z0-9+/]+={0,2}$' OR length(p ->> 'data') % 4 <> 0 OR length(p ->> 'data') > 700000 THEN v_says := 'The picture could not be made smaller here. Choose a picture of at most 0.5 MB.';
    ELSE
      b := decode(p ->> 'data', 'base64');
      SELECT * INTO s FROM public.tfai_picture_size(b);
      v_says := CASE WHEN s.type IS NULL THEN 'Choose a picture as PNG or JPG.' WHEN octet_length(b) > 524288 THEN 'The picture could not be made smaller here. Choose a picture of at most 0.5 MB.'
        WHEN s.width NOT BETWEEN 50 AND 4000 OR s.height NOT BETWEEN 50 AND 4000 THEN 'The picture has ' || s.width || ' by ' || s.height || ' pixels. Each side has 50 to 4,000.' END;
    END IF;
    IF v_says IS NOT NULL THEN PERFORM public.tfai_refuse('E-FIELDS', jsonb_build_object('faults', public.tfai_trade_fault('logo', 'F-494', v_says))); END IF;
    IF o.sha256 = encode(sha256(b), 'hex') THEN RETURN '{"outcome": "UNCHANGED"}'; END IF;
  ELSIF o.sha256 IS NULL THEN RETURN '{"outcome": "UNCHANGED"}'; END IF;
  UPDATE public.tfai_trade_logo SET bytes = NULL WHERE company_id = p_company AND bytes IS NOT NULL;
  INSERT INTO public.tfai_trade_logo (company_id, version_no, type, width, height, sha256, bytes, set_by_id, set_at)
  VALUES (p_company, coalesce(o.version_no, 0) + 1, s.type, s.width, s.height, encode(sha256(b), 'hex'), b, p_user, public.tfai_clock());
  PERFORM public.tfai_audit(p_company, p_user, 'TRADE_LOGO_SET', 'company:' || p_company, jsonb_build_object('action', CASE WHEN b IS NULL THEN 'REMOVE' ELSE 'SET' END, 'version_no', coalesce(o.version_no, 0) + 1));
  RETURN jsonb_build_object('outcome', 'RECORDED');
END $fn$;
CREATE FUNCTION public.tfai_trade_logo_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE o public.tfai_trade_logo;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  -- a paper that was issued keeps the logo it had: version_no names it
  IF p ? 'version_no' THEN SELECT x.* INTO o FROM public.tfai_trade_logo x WHERE x.company_id = p_company AND x.version_no = public.tfai_int_field(p, 'version_no', 1, 1000000); ELSE o := public.tfai_trade_logo_now(p_company); END IF;
  IF o.bytes IS NULL THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "logo"}'); END IF;
  RETURN jsonb_build_object('type', o.type, 'width', o.width, 'height', o.height, 'sha256', o.sha256, 'data', translate(encode(o.bytes, 'base64'), E'\n', ''));
END $fn$;

-- ---- the texts of the mails that the pages prepare; the words in braces are filled in for each paper. The company can write its own (Look and texts).
CREATE FUNCTION public.tfai_trade_mail() RETURNS TABLE (paper text, lang text, subject text, body text) LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $fn$
  VALUES ('QUOTE', 'EN', 'Quote {number} from {company}', E'Dear {customer},\n\nPlease find attached our quote {number} of {date} over {total}. It is valid until {due}.\n\nKind regards,\n{company}'),
    ('INVOICE', 'EN', 'Invoice {number} from {company}', E'Dear {customer},\n\nPlease find attached our invoice {number} of {date} over {total}. It is due on {due}.\n\nThank you for your business.\n\nKind regards,\n{company}'),
    ('REMINDER', 'EN', 'Reminder: invoice {number}', E'Dear {customer},\n\nOur invoice {number} of {date} is due on {due}, and {open} is open. If your payment is on its way already, please take no notice of this message.\n\nKind regards,\n{company}'),
    ('RECEIPT', 'EN', 'Receipt for invoice {number}', E'Dear {customer},\n\nThank you. We received {paid} on {date} for our invoice {number}. {open} is still open.\n\nKind regards,\n{company}'),
    ('STATEMENT', 'EN', 'Statement of account from {company}', E'Dear {customer},\n\nPlease find attached your statement of account of {date}. {open} is open.\n\nKind regards,\n{company}'),
    ('QUOTE', 'ZH', '{company} 报价单 {number}', E'{customer}：\n\n您好！附上我们 {date} 的报价单 {number}，总额 {total}，有效期至 {due}。\n\n此致\n{company}'),
    ('INVOICE', 'ZH', '{company} 发票 {number}', E'{customer}：\n\n您好！附上我们 {date} 的发票 {number}，总额 {total}，付款期限为 {due}。\n\n谢谢惠顾。\n\n此致\n{company}'),
    ('REMINDER', 'ZH', '付款提醒：发票 {number}', E'{customer}：\n\n您好！我们 {date} 的发票 {number} 付款期限为 {due}，尚有 {open} 未付。如您已付款，请不必理会本邮件。\n\n此致\n{company}'),
    ('RECEIPT', 'ZH', '发票 {number} 收款收据', E'{customer}：\n\n您好！我们已于 {date} 收到发票 {number} 的付款 {paid}，尚有 {open} 未付。谢谢。\n\n此致\n{company}'),
    ('STATEMENT', 'ZH', '{company} 对账单', E'{customer}：\n\n您好！附上您截至 {date} 的对账单，尚有 {open} 未付。\n\n此致\n{company}'),
    ('QUOTE', 'ZHT', '{company} 報價單 {number}', E'{customer}：\n\n您好！附上我們 {date} 的報價單 {number}，總額 {total}，有效期至 {due}。\n\n此致\n{company}'),
    ('INVOICE', 'ZHT', '{company} 發票 {number}', E'{customer}：\n\n您好！附上我們 {date} 的發票 {number}，總額 {total}，付款期限為 {due}。\n\n謝謝惠顧。\n\n此致\n{company}'),
    ('REMINDER', 'ZHT', '付款提醒：發票 {number}', E'{customer}：\n\n您好！我們 {date} 的發票 {number} 付款期限為 {due}，尚有 {open} 未付。如您已付款，請不必理會本郵件。\n\n此致\n{company}'),
    ('RECEIPT', 'ZHT', '發票 {number} 收款收據', E'{customer}：\n\n您好！我們已於 {date} 收到發票 {number} 的付款 {paid}，尚有 {open} 未付。謝謝。\n\n此致\n{company}'),
    ('STATEMENT', 'ZHT', '{company} 對帳單', E'{customer}：\n\n您好！附上您截至 {date} 的對帳單，尚有 {open} 未付。\n\n此致\n{company}')
$fn$;

-- ---- the pages: a list with search, one record with its versions and papers, the choices of a form, the names found, a file
CREATE FUNCTION public.tfai_trade_list_do(p_company uuid, p_user bigint, p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $fn$
DECLARE
  v_kind text;
  v_view text := coalesce(p ->> 'view', 'LIST'); v_state text := coalesce(p ->> 'state', 'ACTIVE');
  v_day date := public.tfai_today(); v_offset int := 0; v_q text := lower(public.tfai_clean_line(p ->> 'q'));
  v_out jsonb; r record; f public.tfai_trade_file; o public.tfai_trade_logo; v_map jsonb;
BEGIN
  PERFORM public.tfai_call_guard(p_company, p_user);
  v_kind := public.tfai_trade_kind(p, '{CUSTOMER,SUPPLIER,PRODUCT,TAX,LOOK}');
  IF v_view NOT IN ('LIST', 'FORM', 'FOUND', 'FILE', 'LEFT') OR (v_view IN ('FILE', 'LEFT') AND v_kind NOT IN ('CUSTOMER', 'SUPPLIER', 'PRODUCT')) OR (v_view = 'FOUND' AND v_kind NOT IN ('CUSTOMER', 'SUPPLIER')) THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "view"}'); END IF;
  IF v_state NOT IN ('ACTIVE', 'ARCHIVED') THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "state", "allowed": ["ACTIVE", "ARCHIVED"]}'); END IF;
  IF p ? 'offset' THEN v_offset := public.tfai_int_field(p, 'offset', 0, 1000000); END IF;
  IF p ? 'day' THEN v_day := public.tfai_iso_date(p ->> 'day'); IF v_day IS NULL THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "day"}'); END IF; END IF;
  IF length(v_q) > 120 THEN PERFORM public.tfai_refuse('E-INPUT', '{"field": "q", "max": 120}'); END IF;
  v_out := jsonb_build_object('kind', v_kind, 'view', v_view, 'day', v_day, 'may', public.tfai_line_confirm_right(p_company, p_user) OR v_kind NOT IN ('SUPPLIER', 'TAX'),
    'own_books', EXISTS (SELECT 1 FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.state = 'ACTIVE'));
  IF v_view = 'FOUND' THEN
    RETURN v_out || (SELECT jsonb_build_object('found', coalesce(jsonb_agg(jsonb_build_object('key', x.key, 'name', x.name, 'papers', x.papers, 'currency', x.currency, 'last_day', x.last_day) ORDER BY lower(x.name)) FILTER (WHERE x.k <= 200), '[]'::jsonb), 'count', count(*))
                       FROM (SELECT q.*, row_number() OVER (ORDER BY lower(q.name), q.key) AS k FROM public.tfai_trade_found(p_company, v_kind) q) x);
  END IF;
  IF v_view IN ('FILE', 'LEFT') THEN
    PERFORM public.tfai_web_only();
    SELECT * INTO f FROM public.tfai_trade_file z WHERE z.company_id = p_company AND z.kind = v_kind AND z.id = public.tfai_uuid(p ->> 'id');
    IF f.id IS NULL OR (v_view = 'LEFT' AND coalesce(f."left", '[]'::jsonb) = '[]'::jsonb) THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
    IF v_view = 'LEFT' THEN RETURN v_out || jsonb_build_object('name', f.name, 'csv', public.tfai_trade_file_left(f)); END IF;
    IF p ? 'map' AND f.body IS NOT NULL THEN SELECT public.tfai_trade_file_map(v_kind, cardinality(c.cells), p -> 'map') INTO v_map FROM public.tfai_trade_csv(f.body) c WHERE c.line = 1; END IF;
    RETURN v_out || jsonb_build_object('file', public.tfai_trade_file_json(p_company, f, v_map, v_offset));
  END IF;
  IF p ? 'id' OR v_view = 'FORM' OR v_kind = 'LOOK' THEN
    SELECT * INTO r FROM public.tfai_trade_now(p_company, v_kind) x WHERE v_kind = 'LOOK' OR x.id = public.tfai_uuid(p ->> 'id');
    IF r.id IS NULL AND p ? 'id' THEN PERFORM public.tfai_refuse('E-NOT-FOUND', '{"field": "id"}'); END IF;
    IF r.id IS NOT NULL THEN
      v_out := v_out || jsonb_build_object('record', public.tfai_trade_json(p_company, r), 'papers', (SELECT u.papers FROM public.tfai_trade_use(p_company, r.id) u),
        'versions', (SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('version_no', v.version_no, 'state', v.state, 'name', nullif(v.name, 'LOOK'), 'values', v.content, 'origin', v.origin, 'reason', v.reason, 'set_by', public.tfai_person_name(v.set_by_id), 'set_at', v.set_at)) ORDER BY v.version_no DESC)
                       FROM (SELECT z.* FROM public.tfai_trade_version z WHERE z.company_id = p_company AND z.record_id = r.id ORDER BY z.version_no DESC LIMIT 20) v));
    END IF;
    IF v_kind = 'LOOK' THEN
      o := public.tfai_trade_logo_now(p_company);
      v_out := v_out || jsonb_build_object('logo', CASE WHEN o.sha256 IS NOT NULL THEN jsonb_build_object('width', o.width, 'height', o.height, 'version_no', o.version_no) END,
        'mail', (SELECT jsonb_object_agg(m.paper || '_' || m.lang, jsonb_build_object('subject', m.subject, 'body', m.body)) FROM public.tfai_trade_mail() m));
    END IF;
    RETURN v_out || jsonb_build_object('choices', CASE WHEN v_kind NOT IN ('TAX', 'LOOK') THEN jsonb_build_object(
        'currencies', (SELECT jsonb_agg(c.code ORDER BY c.code <> 'CAD', c.code <> 'USD', c.code) FROM public.tfai_currency c),
        'provinces', (SELECT jsonb_agg(jsonb_build_object('code', v.code, 'name', v.name) ORDER BY v.name) FROM public.tfai_provinces() v),
        'countries', (SELECT jsonb_agg(c.code ORDER BY c.code) FROM public.tfai_countries() c),
        'accounts', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name, 'names', a.names, 'grp', a.grp) ORDER BY lower(a.name)), '[]'::jsonb) FROM public.tfai_chart_account a WHERE a.company_id = p_company AND a.state = 'ACTIVE' AND a.special IS NULL AND a.grp IN ('INCOME', 'EXPENSE', 'ASSET')),
        'taxes', (SELECT coalesce(jsonb_agg(to_jsonb(t) - 'record_id' ORDER BY t.origin, t.code <> 'HST_ON', t.code), '[]'::jsonb) FROM public.tfai_sale_taxes(p_company, v_day) t WHERE t.state = 'ACTIVE')) END);
  END IF;
  IF v_kind = 'TAX' THEN
    v_out := v_out || (SELECT jsonb_build_object('registration', jsonb_build_object('registered', g.registered, 'since', g.since, 'number', g.number)) FROM public.tfai_gst_registration(p_company) g)
      || jsonb_build_object('source', jsonb_build_object('url', 'https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/gst-hst-businesses/charge-collect-which-rate/calculator.html', 'read_on', '2026-12-30'),
        'ready', (SELECT jsonb_agg(to_jsonb(t) - 'record_id' ORDER BY t.code) FROM public.tfai_sale_taxes(p_company, v_day) t WHERE t.origin = 'CRA'));
  END IF;
  RETURN v_out || (WITH a AS (SELECT x.* FROM public.tfai_trade_now(p_company, v_kind) x),
      h AS (SELECT a.* FROM a WHERE a.state = v_state AND (v_q = '' OR position(v_q IN lower(a.name || ' ' || (SELECT coalesce(string_agg(z.value, ' '), '') FROM jsonb_each_text(a.content) z WHERE z.key NOT IN ('income_account', 'cost_account', 'account')))) > 0)),
      t AS (SELECT h.*, row_number() OVER (ORDER BY lower(h.name), h.no) AS k FROM h)
    SELECT jsonb_build_object('state', v_state, 'q', nullif(v_q, ''), 'offset', v_offset, 'count', (SELECT count(*) FROM h), 'active', (SELECT count(*) FROM a WHERE a.state = 'ACTIVE'), 'archived', (SELECT count(*) FROM a WHERE a.state = 'ARCHIVED'),
      'rows', coalesce(jsonb_agg(public.tfai_trade_json(p_company, t) ORDER BY t.k), '[]'::jsonb), 'found', CASE WHEN v_kind IN ('CUSTOMER', 'SUPPLIER') THEN (SELECT count(*) FROM public.tfai_trade_found(p_company, v_kind)) END)
      FROM t WHERE t.k > v_offset AND t.k <= v_offset + 50);
END $fn$;

CREATE FUNCTION public.tfai_tool_catalog_list(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_trade_list_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_catalog_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_trade_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_catalog_take(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_trade_take_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_catalog_csv_add(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_trade_file_add_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_catalog_csv_take(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_trade_file_take_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_catalog_logo_set(p jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('EDIT_DRAFT'); RETURN public.tfai_trade_logo_set_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;
CREATE FUNCTION public.tfai_tool_catalog_logo(p jsonb) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog, pg_temp AS $fn$
BEGIN PERFORM public.tfai_require('IMPORT_SOURCES'); RETURN public.tfai_trade_logo_do(public.tfai_ctx_company_id(), public.tfai_ctx_user_id(), p); END $fn$;

DO $do$
DECLARE x text[]; f text; d text; pairs text[] := ARRAY[
    ['public.tfai_call_entry_app(jsonb, text, text)', $a$'mail_connection_set', 'mail_connection_end')$a$, $a$'mail_connection_set', 'mail_connection_end', 'catalog_list', 'catalog_set', 'catalog_take', 'catalog_csv_add', 'catalog_csv_take', 'catalog_logo_set', 'catalog_logo')$a$],
    ['public.tfai_log_rule(text, jsonb)', $a$      ('PRESS_CONFIRMED', 'EVENT', true,$a$, $a$      ('TRADE_RECORD_SET', 'EVENT', false, CASE d ->> 'kind' WHEN 'CUSTOMER' THEN 'Customer' WHEN 'SUPPLIER' THEN 'Supplier' WHEN 'PRODUCT' THEN 'Product' WHEN 'TAX' THEN 'Sales tax' ELSE 'Look and texts' END || CASE WHEN d ->> 'kind' = 'LOOK' THEN '' ELSE ' ' || coalesce(d ->> 'no', '') END
        || CASE d ->> 'action' WHEN 'ADD' THEN ' added' WHEN 'ARCHIVE' THEN ' archived' WHEN 'RESTORE' THEN ' taken back into use' WHEN 'DELETE' THEN ' deleted' ELSE ' changed' END || CASE WHEN d ->> 'origin' = 'AI' THEN ' by the AI assistant' ELSE '' END || '.'),
      ('TRADE_RECORDS_TAKEN', 'EVENT', false, CASE d ->> 'kind' WHEN 'CUSTOMER' THEN 'Customers' WHEN 'SUPPLIER' THEN 'Suppliers' ELSE 'Products' END || ': ' || coalesce(d ->> 'taken', '0') || ' taken ' || CASE d ->> 'origin' WHEN 'FILE' THEN 'from a CSV file' ELSE 'from invoices' END || CASE WHEN coalesce(d ->> 'left', '0') <> '0' THEN ', ' || (d ->> 'left') || ' left' ELSE '' END || '.'),
      ('TRADE_LOGO_SET', 'EVENT', false, CASE d ->> 'action' WHEN 'REMOVE' THEN 'The logo for invoices was removed.' ELSE 'A logo for invoices was chosen.' END),
      ('PRESS_CONFIRMED', 'EVENT', true,$a$],
    ['public.tfai_refusal_detail(text)', $a$'use', 'difference', 'name']$a$, $a$'use', 'difference', 'name', 'faults', 'id', 'state', 'line', 'lines', 'day', 'left']$a$]];
BEGIN
  FOREACH x SLICE 1 IN ARRAY pairs || ARRAY[['', '', '']] LOOP
    IF x[1] IS DISTINCT FROM f THEN
      IF f IS NOT NULL THEN EXECUTE d; END IF;
      f := x[1];
      EXIT WHEN f = '';
      d := pg_get_functiondef(f::regprocedure);
    END IF;
    IF (length(d) - length(replace(d, x[2], ''))) / length(x[2]) <> 1 THEN RAISE EXCEPTION 'E-PATCH-ANCHOR: % : %', f, x[2]; END IF;
    d := replace(d, x[2], x[3]);
  END LOOP;
END
$do$;

-- ---- rights and tools
DO $own$ DECLARE f regprocedure; BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname ~ '^tfai_(trade_|tool_catalog_|sale_taxes$|countries$|provinces$|colour_contrast$|picture_size$)' LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC', f);
    IF f::text ~ '^(public\.)?tfai_(tool_catalog_|trade_[a-z_]+_do\()' THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO tfai_app', f); END IF;
  END LOOP;
END $own$;
RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;

INSERT INTO public.tfai_tool (name, fn, needs_company, deny_action, subject_prefix, subject_key, read_only, action, locks_company, quarantine_allowed, params, types, client_use, allowed_to, description)
VALUES ('catalog_list', 'tfai_tool_catalog_list', true, 'DENY_CATALOG_LIST', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{kind,id,view,q,state,offset,day,map}', '{"offset": {"type": "integer"}, "map": {"type": "object"}}', 'READ', 'ANY',
        'Customers, suppliers, products, sales taxes and the look of the invoices (kind CUSTOMER, SUPPLIER, PRODUCT, TAX or LOOK): a list of 50 with search (q), state ACTIVE or ARCHIVED and offset; with id one record with its versions and the choices of its form; view FORM the choices for a new record; view FOUND the names on accepted invoices that have no record yet. day: the day whose tax rates are shown.'),
       ('catalog_set', 'tfai_tool_catalog_set', true, 'DENY_CATALOG_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{kind,id,version_no,action,values,second,reason}', '{"version_no": {"type": "integer"}, "values": {"type": "object"}, "second": {"type": "boolean"}}', 'WRITE', 'ANY',
        'Record or change a customer, supplier or product: kind and values {field: value}; to change one also id and version_no; an empty value removes a field. E-FIELDS names every field with a fault. E-NAME-EXISTS: ask the user whether it is the same one; only when they want two, call again with second true. Sales taxes, the look of the invoices, archiving and deleting are for a person in the web app.'),
       ('catalog_take', 'tfai_tool_catalog_take', true, 'DENY_CATALOG_TAKE', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{kind,keys}', '{"keys": {"type": "array", "items": {"type": "string"}}}', 'WRITE', 'ANY', 'Take names that stand on accepted invoices as customers or suppliers. In the web app only.'),
       ('catalog_csv_add', 'tfai_tool_catalog_csv_add', true, 'DENY_CATALOG_CSV_ADD', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{kind,name,text}', '{}', 'WRITE', 'ANY', 'Read a CSV list of customers, suppliers or products (up to 1,000 lines) and check every line; nothing is recorded yet. In the web app only.'),
       ('catalog_csv_take', 'tfai_tool_catalog_csv_take', true, 'DENY_CATALOG_CSV_TAKE', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{file_id,map}', '{"map": {"type": "object"}}', 'WRITE', 'ANY', 'Take the good lines of the CSV list; the doubtful ones are kept with their reasons. In the web app only.'),
       ('catalog_logo_set', 'tfai_tool_catalog_logo_set', true, 'DENY_CATALOG_LOGO_SET', NULL, NULL, false, 'EDIT_DRAFT', false, false, '{data,remove}', '{"remove": {"type": "boolean"}}', 'WRITE', 'ANY', 'Choose the logo, or take it away, that stands on quotes and invoices. In the web app only.'),
       ('catalog_logo', 'tfai_tool_catalog_logo', true, 'DENY_CATALOG_LOGO', NULL, NULL, true, 'IMPORT_SOURCES', false, false, '{version_no}', '{"version_no": {"type": "integer"}}', 'READ', 'ANY', 'The logo that stands on quotes and invoices, as a picture; version_no gives the one of an earlier paper.');
