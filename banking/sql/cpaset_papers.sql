-- R-093 to R-097, R-176, R-177, design section 12: which papers a fiscal year gets, what each of them holds, and what still has to be answered before one
-- is made. All papers of a year take their figures from one context (tfai_paper_base), so they cannot differ from each other. No figure comes from an AI:
-- a run of the AI names papers, reasons and sentences, the database works out every amount and every date.
GRANT CREATE ON SCHEMA public TO tfai_svc;
SET LOCAL ROLE tfai_svc;

-- the group of an account on the papers, by its CRA code. Without a code only the kind of the account is known, and the papers wait for the code
CREATE FUNCTION public.tfai_lead_group(p_gifi text, p_type text, OUT letter text, OUT title text, OUT ord int, OUT part text)
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT q.l, q.t, q.o, q.p FROM (
    SELECT r.l, r.t, r.o, CASE WHEN g.c <= 1599 THEN 'CA' WHEN g.c <= 2599 THEN 'FA' WHEN g.c <= 3139 THEN 'CL' WHEN g.c <= 3499 THEN 'LL' WHEN g.c <= 3849 THEN 'EQ' WHEN g.c BETWEEN 7000 AND 8299 THEN 'RV' WHEN g.c <= 8519 THEN 'CS'
                                 WHEN g.c <= 9368 THEN 'EX' WHEN g.c <= 9899 THEN 'FM' ELSE 'TX' END AS p, r.n
      FROM (SELECT CASE WHEN p_gifi ~ '^[0-9]{4}$' THEN p_gifi::int END AS c) g JOIN (VALUES
        (1, 1066, 1066, 'N', 'Taxes', 13), (2, 1483, 1483, 'N', 'Taxes', 13), (3, 2680, 2699, 'N', 'Taxes', 13), (4, 3240, 3240, 'N', 'Taxes', 13),
        (5, 1000, 1059, 'A', 'Cash', 1), (6, 1180, 1239, 'B', 'Short-term investments', 2), (7, 1060, 1119, 'C', 'Accounts receivable', 3), (8, 1120, 1179, 'D', 'Inventories', 4), (9, 1460, 1599, 'E', 'Prepaid and other current assets', 5),
        (10, 1600, 2009, 'F', 'Property and equipment', 6), (11, 2010, 2179, 'G', 'Intangible assets', 7), (12, 1240, 1299, 'H', 'Investments and loans receivable', 8), (13, 2280, 2419, 'H', 'Investments and loans receivable', 8),
        (14, 2420, 2599, 'J', 'Other long-term assets', 9), (15, 1300, 1459, 'K', 'Shareholders and related parties', 10), (16, 2180, 2279, 'K', 'Shareholders and related parties', 10), (17, 2780, 2799, 'K', 'Shareholders and related parties', 10),
        (18, 2840, 2879, 'K', 'Shareholders and related parties', 10), (19, 3260, 3319, 'K', 'Shareholders and related parties', 10), (20, 2600, 2619, 'L', 'Bank overdraft and short-term debt', 11),
        (21, 2700, 2769, 'L', 'Bank overdraft and short-term debt', 11), (22, 2620, 2679, 'M', 'Accounts payable and accrued liabilities', 12), (23, 2920, 2939, 'Q', 'Long-term debt', 15), (24, 3140, 3199, 'Q', 'Long-term debt', 15),
        (25, 3210, 3239, 'Q', 'Long-term debt', 15), (26, 2770, 3139, 'P', 'Deferred income and other current liabilities', 14), (27, 3200, 3209, 'P', 'Deferred income and other current liabilities', 14),
        (28, 3140, 3499, 'R', 'Other long-term liabilities', 16), (29, 3500, 3599, 'S', 'Share capital', 17), (30, 3600, 3849, 'T', 'Retained earnings', 18),
        (31, 7000, 8299, '10', 'Revenue', 21), (32, 8300, 8519, '20', 'Cost of sales', 22), (33, 8520, 9368, '30', 'Expenses', 23), (34, 9370, 9899, '35', 'Farming', 24), (35, 9970, 9999, '40', 'Income taxes', 25)) r (n, a, b, l, t, o)
        ON g.c BETWEEN r.a AND r.b
    UNION ALL
    SELECT 'ZZ', 'Without a CRA code', 99, CASE public.tfai_tax_side(NULL, p_type) WHEN 'ASSET' THEN 'CA' WHEN 'LIABILITY' THEN 'CL' WHEN 'EQUITY' THEN 'EQ' WHEN 'REVENUE' THEN 'RV' WHEN 'EXPENSE' THEN 'EX' ELSE '' END, 100) q
   ORDER BY q.n LIMIT 1
$fn$;

-- the line of the balance sheet for a group: the same group is called differently as an asset and as a liability
CREATE FUNCTION public.tfai_lead_line(p_letter text, p_part text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE p_letter WHEN 'N' THEN CASE WHEN p_part IN ('CA', 'FA') THEN 'Taxes recoverable' ELSE 'Taxes payable' END WHEN 'K' THEN CASE WHEN p_part IN ('CA', 'FA') THEN 'Due from shareholders and related parties' ELSE 'Due to shareholders and related parties' END
                       WHEN 'ZZ' THEN 'Accounts without a CRA code' ELSE (SELECT z.t FROM (VALUES ('A', 'Cash'), ('B', 'Short-term investments'), ('C', 'Accounts receivable'), ('D', 'Inventories'), ('E', 'Prepaid expenses and other current assets'),
                         ('F', 'Property and equipment, net'), ('G', 'Intangible assets, net'), ('H', 'Investments and loans receivable'), ('J', 'Other long-term assets'), ('L', 'Bank overdraft and short-term debt'), ('M', 'Accounts payable and accrued liabilities'),
                         ('P', 'Deferred income and other current liabilities'), ('Q', 'Long-term debt'), ('R', 'Other long-term liabilities'), ('S', 'Share capital'), ('T', 'Retained earnings')) z (l, t) WHERE z.l = p_letter) END
$fn$;

-- the twelve papers of the set and the further papers of the catalogue. basis of all: a fiscal year. sources: the parts of the reconciliation that belong to
-- a further paper; reports: the reports whose sheets it takes over
CREATE FUNCTION public.tfai_paper_catalogue() RETURNS TABLE (n int, code text, number text, title text, kind text, fixed text, sources text[], reports text[])
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT * FROM (VALUES
    (1, 'FINANCIAL_STATEMENTS', 'P01', 'Financial statements', 'PAPER', 'ALWAYS', NULL::text[], NULL::text[]),
    (2, 'ADJUSTED_TRIAL_BALANCE', 'P02', 'Trial balance and adjusting entries', 'PAPER', 'ALWAYS', NULL, NULL),
    (3, 'SHAREHOLDER_ADVANCES', 'P03', 'Shareholder advances', 'PAPER', '', NULL, NULL),
    (4, 'T2_RETURN', 'P04', 'T2 return with T183', 'PAPER', 'ALWAYS', NULL, NULL),
    (5, 'LETTER_T2', 'P05', 'Letter - T2 filing and payment', 'LETTER', '', NULL, NULL),
    (6, 'LETTER_TAX_INSTALMENTS', 'P06', 'Letter - corporate tax instalments', 'LETTER', '', NULL, NULL),
    (7, 'HST_INSTALMENT_INSTRUCTIONS', 'P07', 'Letter - HST instalment instructions', 'LETTER', '', NULL, NULL),
    (8, 'LETTER_HST_INSTALMENTS', 'P08', 'Letter - HST instalments', 'LETTER', '', NULL, NULL),
    (9, 'LETTER_HST_PAYMENT', 'P09', 'Letter - payment of the HST return', 'LETTER', '', NULL, NULL),
    (10, 'GST_WORKING_COPY', 'P10', 'GST-HST return working copy', 'PAPER', 'GST', NULL, NULL),
    (11, 'ENGAGEMENT_LETTERS', 'P11', 'Engagement and representation letters', 'LETTER', '', NULL, NULL),
    (12, 'COURTESY_LETTER', 'P12', 'Legal courtesy letter', 'LETTER', '', NULL, NULL),
    (21, 'PAPER_INVENTORY', 'P21', 'Inventory and cost of sales', 'FURTHER', '', '{}', '{}'),
    (22, 'PAPER_RECEIVABLES', 'P22', 'Receivables and doubtful accounts', 'FURTHER', '', '{INVOICES}', '{INCOME_INVOICES}'),
    (23, 'PAPER_INVESTMENTS', 'P23', 'Investments', 'FURTHER', '', '{}', '{INVESTMENTS}'),
    (24, 'PAPER_LOANS', 'P24', 'Loans and interest', 'FURTHER', '', '{}', '{LOANS}'),
    (25, 'PAPER_ASSETS', 'P25', 'Assets and capital cost allowance', 'FURTHER', '', '{}', '{FIXED_ASSETS,CCA_SCHEDULE}'),
    (26, 'PAPER_LEASES', 'P26', 'Leases', 'FURTHER', '', '{}', '{LOANS}'),
    (27, 'PAPER_PREPAID', 'P27', 'Prepaid and accrued costs', 'FURTHER', '', '{}', '{DEFERRALS}'),
    (28, 'PAPER_PAYROLL', 'P28', 'Payroll against ledger and CRA payments', 'FURTHER', '', '{PAYROLL,CRA}', '{PAYROLL_REMITTANCES}'),
    (29, 'PAPER_GST', 'P29', 'GST-HST against ledger and returns', 'FURTHER', '', '{GST,CRA}', '{GST_ACCOUNT}'),
    (30, 'PAPER_RELATED_PARTIES', 'P30', 'Transactions with related parties', 'FURTHER', '', '{}', '{SHAREHOLDER_ACCOUNTS}'),
    (31, 'PAPER_CURRENCY', 'P31', 'Foreign currency', 'FURTHER', '', '{}', '{FOREIGN_CURRENCY}'),
    (32, 'PAPER_DIVIDENDS', 'P32', 'Dividends', 'FURTHER', '', '{}', '{DIVIDENDS}'),
    (33, 'PAPER_PAYABLES', 'P33', 'Payables and accrued liabilities', 'FURTHER', '', '{INVOICES,COSTS}', '{EXPENSE_INVOICES}'),
    (40, 'FREE_PAPER', 'P40', 'Paper', 'FREE', '', '{}', '{}')) v (n, code, number, title, kind, fixed, sources, reports)
$fn$;

-- which papers can cover an account, the first one is what the page proposes. RECONCILIATION: the account is compared with the bank by the reconciliation of the year
CREATE FUNCTION public.tfai_paper_cover(p_letter text, p_part text, p_gifi text, p_words text, p_role text, p_linked boolean) RETURNS text[]
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE
    WHEN p_part IN ('RV', 'CS', 'EX', 'FM', 'TX', '') THEN CASE WHEN p_letter = '20' THEN '{PAPER_INVENTORY}'::text[] WHEN p_words ~ '\m(payroll|wages?|salar(y|ies)|vacation pay|cpp|ei|wsib|eht|benefits?)\M' THEN '{PAPER_PAYROLL}'
        WHEN p_gifi BETWEEN '8710' AND '8714' THEN '{PAPER_LOANS}' WHEN p_gifi IN ('8570', '8670', '8210', '8211') THEN '{PAPER_ASSETS}' WHEN p_gifi = '8590' THEN '{PAPER_RECEIVABLES}' WHEN p_words ~ '\m(foreign currency|exchange (gain|loss))' THEN '{PAPER_CURRENCY}' ELSE '{}' END
    WHEN p_letter IN ('S', 'T') THEN CASE WHEN p_gifi BETWEEN '3700' AND '3702' THEN '{FINANCIAL_STATEMENTS,PAPER_DIVIDENDS}'::text[] ELSE '{FINANCIAL_STATEMENTS}' END
    WHEN p_linked THEN '{RECONCILIATION}'
    WHEN p_role = 'SHAREHOLDER' THEN '{SHAREHOLDER_ADVANCES,PAPER_RELATED_PARTIES}'
    WHEN p_letter = 'K' THEN '{PAPER_RELATED_PARTIES}'
    WHEN p_role = 'TAX' THEN '{GST_WORKING_COPY,PAPER_GST}'
    WHEN p_letter IN ('L', 'M', 'P') AND p_words ~ '\m(payroll|wages?|salar(y|ies)|vacation pay|source deductions?|cpp|ei|wsib|eht)\M' THEN '{PAPER_PAYROLL}'
    WHEN p_letter = 'N' THEN '{T2_RETURN}'
    WHEN p_letter = 'B' THEN '{PAPER_INVESTMENTS}' WHEN p_letter = 'C' THEN '{PAPER_RECEIVABLES}' WHEN p_letter = 'D' THEN '{PAPER_INVENTORY}' WHEN p_letter IN ('E', 'J') THEN '{PAPER_PREPAID}' WHEN p_letter IN ('F', 'G') THEN '{PAPER_ASSETS}'
    WHEN p_letter = 'H' THEN CASE WHEN p_words ~ '\m(loans?|notes?|mortgages?)\M' THEN '{PAPER_LOANS,PAPER_INVESTMENTS}'::text[] ELSE '{PAPER_INVESTMENTS,PAPER_LOANS}' END
    WHEN p_words ~ '\mleases?\M' THEN '{PAPER_LEASES,PAPER_LOANS}'
    WHEN p_letter IN ('L', 'Q') THEN '{PAPER_LOANS}' WHEN p_letter IN ('M', 'P', 'R') THEN '{PAPER_PAYABLES}' ELSE '{}' END
$fn$;

-- the accounts of a trial balance with their group, the figure of the year before and the papers that can cover them. t1: the trial balance of the last day of the
-- year before, NULL when none is on file: then no figure of last year is shown, never a zero in its place
CREATE FUNCTION public.tfai_paper_accounts(p_company uuid, tb jsonb, t1 jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH a AS MATERIALIZED (SELECT n, r ->> 'account' AS account, coalesce(nullif(r ->> 'name', ''), r ->> 'account') AS name, r ->> 'type' AS type, r ->> 'gifi' AS gifi, (r ->> 'debit')::bigint AS debit, (r ->> 'credit')::bigint AS credit,
                                 (r ->> 'adjusted')::bigint AS adjusted, (r ->> 'balance')::bigint AS balance FROM jsonb_array_elements(tb -> 'rows') WITH ORDINALITY z (r, n)),
  b AS MATERIALIZED (SELECT r ->> 'account' AS account, coalesce(nullif(r ->> 'name', ''), r ->> 'account') AS name, r ->> 'type' AS type, r ->> 'gifi' AS gifi, (r ->> 'balance')::bigint AS balance, n FROM jsonb_array_elements(coalesce(t1 -> 'rows', '[]'::jsonb)) WITH ORDINALITY z (r, n)),
  c AS MATERIALIZED (SELECT b.*, coalesce((SELECT a.account FROM a WHERE lower(a.account) = lower(b.account) LIMIT 1), (SELECT a.account FROM a WHERE lower(a.name) = lower(b.name) ORDER BY a.n LIMIT 1)) AS now FROM b),
  l AS (SELECT c.now, sum(c.balance)::bigint AS balance FROM c WHERE c.now IS NOT NULL GROUP BY 1),
  u AS (SELECT a.n, a.account, a.name, a.type, a.gifi, a.debit, a.credit, a.adjusted, a.balance, CASE WHEN t1 IS NOT NULL THEN coalesce(l.balance, 0) END AS last FROM a LEFT JOIN l ON l.now = a.account
        UNION ALL SELECT 1000000 + c.n, c.account, c.name, c.type, c.gifi, 0, 0, 0, 0, c.balance FROM c WHERE c.now IS NULL AND c.balance <> 0),
  o AS MATERIALIZED (SELECT DISTINCT ON (lower(x.account)) lower(x.account) AS account, x.role FROM public.tfai_invoice_roles(p_company) x ORDER BY lower(x.account)),
  k AS MATERIALIZED (SELECT DISTINCT x.ledger_key AS key FROM public.tfai_rec_link(p_company) x WHERE x.linked),
  s AS MATERIALIZED (SELECT DISTINCT lower(e.content ->> 'account') AS account FROM public.tfai_register_now(p_company, 'SHAREHOLDER') e WHERE e.content ? 'account')
  SELECT coalesce(jsonb_agg(jsonb_build_object('account', u.account, 'name', u.name, 'gifi', u.gifi, 'letter', g.letter, 'group', g.title, 'ord', g.ord, 'part', g.part, 'debit', u.debit, 'credit', u.credit, 'adjusted', u.adjusted, 'balance', u.balance, 'last', u.last,
           'cover', to_jsonb(public.tfai_paper_cover(g.letter, g.part, u.gifi, lower(u.account || ' ' || u.name), CASE WHEN EXISTS (SELECT 1 FROM s WHERE s.account IN (lower(u.account), lower(u.name))) THEN 'SHAREHOLDER' ELSE o.role END,
             EXISTS (SELECT 1 FROM k WHERE k.key IN (lower(u.account), lower(u.name)))))) ORDER BY g.ord, u.gifi NULLS LAST, lower(u.name), u.n), '[]'::jsonb)
    FROM u CROSS JOIN LATERAL public.tfai_lead_group(u.gifi, u.type) g LEFT JOIN o ON o.account = lower(u.account)
$fn$;

-- The sentences of the letters. The standard text is the program's own; the CPA replaces it by the sentences of the firm (letter_text_set), and an empty text
-- brings the standard back. A word in braces is filled from the records: what is not on file stays an empty line to be written by hand.
CREATE FUNCTION public.tfai_letter_codes() RETURNS TABLE (n int, code text, title text, paper text, places text[])
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT v.n, v.code, v.title, v.paper, '{company,firm,cpa,year_start,year_end,bn,tax_account,hst_account}'::text[] || v.places FROM (VALUES
    (1, 'COMPILATION_REPORT', 'Compilation engagement report', 'FINANCIAL_STATEMENTS', '{}'::text[]), (2, 'NOTE_1', 'Note 1, basis of accounting', 'FINANCIAL_STATEMENTS', '{basis}'),
    (3, 'T2_FILING', 'T2 filing and payment', 'LETTER_T2', '{table,filing_due,balance_due,balance}'), (4, 'TAX_INSTALMENTS', 'Corporate tax instalments', 'LETTER_TAX_INSTALMENTS', '{table,next_start,next_end,finding}'),
    (5, 'HST_INSTRUCTIONS', 'HST instalment instructions', 'HST_INSTALMENT_INSTRUCTIONS', '{table,next_start,next_end,net_tax,basis_end}'), (6, 'HST_INSTALMENTS', 'HST instalments, cover letter', 'LETTER_HST_INSTALMENTS', '{next_start,next_end,yearly,part}'),
    (7, 'HST_PAYMENT', 'Payment of the HST return', 'LETTER_HST_PAYMENT', '{table}'), (8, 'ENGAGEMENT', 'Engagement letter', 'ENGAGEMENT_LETTERS', '{}'), (9, 'REPRESENTATION', 'Representation letter', 'ENGAGEMENT_LETTERS', '{}'),
    (10, 'COURTESY', 'Legal courtesy letter', 'COURTESY_LETTER', '{table}')) v (n, code, title, paper, places)
$fn$;

CREATE FUNCTION public.tfai_letter_standard(p_code text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT btrim(CASE p_code
  WHEN 'COMPILATION_REPORT' THEN $t$
# Compilation Engagement Report

To the Management of {company}

On the basis of information provided by management, we have compiled the balance sheet of {company} as at {year_end}, the statement of income and retained earnings for the year then ended, and Note 1, which describes the basis of accounting applied in the preparation of the compiled financial information ("financial information").

Management is responsible for the accompanying financial information, including the accuracy and completeness of the underlying information used to compile it and the selection of the basis of accounting.

We performed this engagement in accordance with Canadian Standard on Related Services (CSRS) 4200, Compilation Engagements, which requires us to comply with relevant ethical requirements. Our responsibility is to assist management in the preparation of the financial information.

We did not perform an audit engagement or a review engagement, nor were we required to perform procedures to verify the accuracy or completeness of the information provided by management. Accordingly, we do not express an audit opinion or a review conclusion, or provide any form of assurance on the financial information.

Readers are cautioned that the financial information may not be appropriate for their purposes.

{firm}

Signature: ____________________________

Place and date: ____________________________
$t$
  WHEN 'NOTE_1' THEN $t$
# Note 1. Basis of accounting

The basis of accounting applied in the preparation of the balance sheet of {company} as at {year_end} and of the statement of income and retained earnings for the year then ended is on the historical cost basis, reflecting cash transactions with the addition of:

{basis}
$t$
  WHEN 'T2_FILING' THEN $t$
To the Directors of {company}

# Corporation income tax return for the tax year ended {year_end}

We enclose the corporation income tax return (T2) of {company} for the tax year from {year_start} to {year_end}, business number {bn}.

# What to sign

Please read the return and the financial statements. When you agree with them, sign and date Form T183 CORP and the copy of the return, and give both back to us. We file the return electronically after we have received the signed form. Keep a copy of the form; it is not sent to the Canada Revenue Agency unless the agency asks for it.

# What to pay

{table}

# Until when

The return is due on {filing_due}. The balance of tax is due on {balance_due}. The Canada Revenue Agency charges interest on an amount that is paid later, also when the return is filed in time.

# How to pay

You can pay through the online banking of your financial institution, with My Payment or a pre-authorized debit in My Business Account, or at your financial institution with a remittance voucher. Use account number {tax_account} and the tax year-end {year_end}.

Yours truly,

{firm}

Signature: ____________________________
$t$
  WHEN 'TAX_INSTALMENTS' THEN $t$
To the Directors of {company}

# Corporate income tax instalments for the tax year from {next_start} to {next_end}

{finding}

{table}

You can pay through the online banking of your financial institution, with a pre-authorized debit in My Business Account, or at your financial institution with a remittance voucher. Use account number {tax_account} and the tax year-end {next_end}.

The Canada Revenue Agency charges interest, and in some cases a penalty, on an instalment that is late or too small. When you expect a much lower income in the new year, tell us before the next date: the instalments can then be based on the estimated tax of that year.

Yours truly,

{firm}

Signature: ____________________________
$t$
  WHEN 'HST_INSTRUCTIONS' THEN $t$
To the Directors of {company}

# HST instalment instructions, reporting period from {next_start} to {next_end}

# Requirement

A registrant that files once a year pays instalments in four equal parts when the net tax of the year before reaches the limit set by the Canada Revenue Agency. This applies to {company}.

# Basis

The instalments are the minimum instalments. They are based on the net tax of the reporting period ended {basis_end}, which was {net_tax}.

# Payment

HST account number: {hst_account}

{table}

You can pay through the online banking of your financial institution, with a pre-authorized debit in My Business Account, or at your financial institution with a remittance voucher.

# If an instalment is not paid

The Canada Revenue Agency charges interest on an instalment that is late or too small, from the day it was due.

{firm}

Signature: ____________________________
$t$
  WHEN 'HST_INSTALMENTS' THEN $t$
To the Directors of {company}

# HST instalments for the reporting period from {next_start} to {next_end}

We enclose the instructions for the HST instalments of {company}, account number {hst_account}.

For the new period the company pays minimum instalments of {yearly} in total, in four quarterly payments of {part}. The dates and the ways to pay are in the enclosed instructions. The instalments are deducted when the HST return of the period is filed.

Please call us when the business changes in the year, so that we can look at the instalments again.

Yours truly,

{firm}

Signature: ____________________________
$t$
  WHEN 'HST_PAYMENT' THEN $t$
To the Directors of {company}

# HST return for the fiscal year ended {year_end}

We enclose the working copy of the HST return of {company}, account number {hst_account}. Please read it and sign it for our file.

{table}

An amount with a minus sign is a refund. Everything else is due on the day shown, together with the return.

You can pay through the online banking of your financial institution, in My Business Account, or at your financial institution with a remittance voucher. Use account number {hst_account} and the end of the reporting period.

Yours truly,

{firm}

Signature: ____________________________
$t$
  WHEN 'ENGAGEMENT' THEN $t$
To the Directors of {company}

# Engagement letter for the year ended {year_end}

This letter confirms the terms on which we compile the financial information of {company} and prepare its corporation income tax return for the year ended {year_end}.

# Our work

We compile, on the basis of the information you provide, the balance sheet as at {year_end}, the statement of income and retained earnings for the year then ended and a note that describes the basis of accounting, in accordance with Canadian Standard on Related Services (CSRS) 4200, Compilation Engagements, and we comply with the relevant ethical requirements. A compilation is not an audit or a review. We express no opinion and give no assurance.

We prepare the corporation income tax return and its schedules from the compiled financial information and your answers. We file the return after you have signed Form T183 CORP.

# Your responsibilities

You are responsible for the financial information, for the accuracy and completeness of the information you give us, for the choice of the basis of accounting, for the records and the supporting documents, and for attaching our report when you give the financial information to others.

You confirm that the financial information is meant for the management of the company and for the income tax return, and that a third party that uses it can obtain further information from the company or has agreed with the company on the basis of accounting.

# Fees and end of the engagement

Our fees follow the time needed and are invoiced when the work is complete. Each side can end the engagement in writing.

Please sign the copy of this letter when it agrees with your understanding.

{firm}

Signature: ____________________________

Accepted for {company}

Name and title: ____________________________

Signature and date: ____________________________
$t$
  WHEN 'REPRESENTATION' THEN $t$
To {firm}

# Representation letter for the year ended {year_end}

You have compiled the balance sheet of {company} as at {year_end}, the statement of income and retained earnings for the year then ended and Note 1, and prepared the corporation income tax return for the year. We confirm to the best of our knowledge:

We have given you all records, documents and explanations that belong to the year, and they are complete and correct.

We have read the financial information, including the basis of accounting in Note 1 and the adjusting entries, and we take responsibility for it.

All bank and card accounts, loans, leases, guarantees and other obligations of the company are recorded.

All transactions with shareholders, directors and related parties have been shown to you.

All income of the year is recorded, and the expenses were made to earn income of the business.

No event after {year_end} that would change the financial information is known to us that we have not told you.

Accepted for {company}

Name and title: ____________________________

Signature and date: ____________________________
$t$
  WHEN 'COURTESY' THEN $t$
To the lawyer of {company}

# Corporate records of {company} for the year ended {year_end}

We have completed our work on the financial information of {company} for the year ended {year_end}. So that you can keep the minute book up to date, we tell you what we know from our work.

Please prepare the annual resolutions of the directors and shareholders for the year, including the approval of the financial statements and the appointment of the accountant. The dividends of the year that are on record are listed below.

{table}

Please tell us when the minute book shows other dividends, a change of shares, shareholders or directors, or a new address.

Yours truly,

{firm}

Signature: ____________________________
$t$ END, E' \n')
$fn$;

CREATE FUNCTION public.tfai_letter_body(p_company uuid, p_code text) RETURNS text
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce((SELECT t.body FROM public.tfai_letter_text t WHERE t.company_id = p_company AND t.code = p_code ORDER BY t.version_no DESC LIMIT 1), public.tfai_letter_standard(p_code))
$fn$;

-- a value that is not on file stays an empty line
CREATE FUNCTION public.tfai_letter_fill(p_text text, p_values jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  k text;
  v text;
BEGIN
  FOR k, v IN SELECT * FROM jsonb_each_text(p_values) LOOP
    p_text := replace(p_text, '{' || k || '}', coalesce(nullif(translate(v, '{}', '()'), ''), '________________'));
  END LOOP;
  RETURN p_text;
END
$fn$;

-- a text as rows of one column: "# " makes a heading, a line {table} gives way to the table of the letter
CREATE FUNCTION public.tfai_letter_sheets(p_name text, p_text text, p_table jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_part text;
  v_out jsonb := '[]'::jsonb;
  v_rows jsonb;
  v_marks jsonb;
  i int := 0;
BEGIN
  FOREACH v_part IN ARRAY regexp_split_to_array(replace(p_text, E'\r', ''), '\n\s*\{table\}\s*(?:\n|$)') LOOP
    i := i + 1;
    IF i = 2 AND p_table IS NOT NULL THEN v_out := v_out || jsonb_build_array(p_table); END IF;
    v_part := btrim(v_part, E' \n');
    CONTINUE WHEN v_part = '';
    SELECT jsonb_agg(jsonb_build_array(regexp_replace(btrim(l), '^#\s+', '')) ORDER BY n), jsonb_agg(CASE WHEN l ~ '^\s*#\s' THEN 'H' ELSE '' END ORDER BY n) INTO v_rows, v_marks FROM regexp_split_to_table(v_part, '\n') WITH ORDINALITY q (l, n);
    v_out := v_out || jsonb_build_array(jsonb_build_object('name', p_name || CASE WHEN i > 1 THEN ' ' || i ELSE '' END, 'columns', '[{"title": "Text", "type": "TEXT"}]'::jsonb, 'rows', v_rows, 'marks', v_marks, 'text', true));
  END LOOP;
  RETURN v_out;
END
$fn$;

CREATE FUNCTION public.tfai_cpa_firm_now(p_company uuid) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce((SELECT jsonb_strip_nulls(jsonb_build_object('firm', f.firm, 'cpa_name', f.cpa_name, 'address', f.address, 'phone', f.phone, 'email', f.email)) FROM public.tfai_cpa_firm f WHERE f.company_id = p_company ORDER BY f.version_no DESC LIMIT 1), '{}'::jsonb)
$fn$;

-- What has to be answered before a paper of the year is made: open points of the reading and the confirmation, a reconciliation that did not run on the present
-- records, a trial balance that is missing or in question, an account without a CRA code. A difference that is only shown does not hold a paper back.
CREATE FUNCTION public.tfai_paper_gate(p_company uuid, per public.tfai_fiscal_period, tb jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT coalesce(jsonb_agg(q.w ORDER BY q.o, q.i), '[]'::jsonb) FROM (
    SELECT 1 AS o, z.i, jsonb_build_object('code', z.code, 'count', z.n) AS w FROM (SELECT v ->> 'code' AS code, sum(coalesce((v ->> 'count')::int, 1)) AS n, min(i) AS i FROM jsonb_array_elements(public.tfai_rec_open(p_company, per)) WITH ORDINALITY r (v, i) GROUP BY 1) z
    UNION ALL SELECT 2, 1, jsonb_build_object('code', 'NOT_RECONCILED', 'reason', v -> 'reason', 'count', 1) FROM public.tfai_rec_points(p_company, per) v WHERE v ->> 'code' = 'NOT_RECONCILED' AND v ->> 'reason' IN ('NO_RUN', 'OUT_OF_DATE')
    UNION ALL SELECT 3, 1, jsonb_strip_nulls(jsonb_build_object('code', tb ->> 'state', 'day', tb -> 'day', 'count', 1)) WHERE tb ->> 'state' <> 'OK'
    UNION ALL SELECT 4, 1, jsonb_build_object('code', 'ACCOUNT_WITHOUT_CODE', 'count', count(*), 'accounts', jsonb_agg(concat_ws(' ', r ->> 'account', nullif(r ->> 'name', r ->> 'account')) ORDER BY n))
      FROM jsonb_array_elements(tb -> 'rows') WITH ORDINALITY y (r, n) WHERE r ->> 'gifi' IS NULL AND ((r ->> 'balance')::bigint <> 0 OR (r ->> 'debit')::bigint <> 0 OR (r ->> 'credit')::bigint <> 0) HAVING count(*) > 0) q
$fn$;

-- what the list of papers needs to know of the year, without the calculation of the tax
CREATE FUNCTION public.tfai_paper_light(p_company uuid, per public.tfai_fiscal_period, tb jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  p1 public.tfai_fiscal_period := public.tfai_fiscal_period_prior(p_company, per);
  t1 jsonb;
  g record;
  v_on boolean;
BEGIN
  SELECT * INTO g FROM public.tfai_gst_registration(p_company);
  IF p1.id IS NOT NULL THEN
    t1 := public.tfai_tax_tb(p_company, p1);
    IF t1 ->> 'state' <> 'OK' THEN t1 := NULL; END IF;
  END IF;
  v_on := coalesce(g.registered, false) AND coalesce(g.since, per.start_date) <= per.end_date;
  RETURN jsonb_build_object('accounts', public.tfai_paper_accounts(p_company, tb, t1), 'last_year', t1 IS NOT NULL, 'last_end', p1.end_date, 'gst', jsonb_build_object('registered', v_on, 'number', g.number, 'basis', (public.tfai_gst_basis(p_company)).basis),
    'hst_next', CASE WHEN v_on THEN public.tfai_gst_instalments(p_company, per.end_date + 1, public.tfai_months_after(per.end_date, 12)) ELSE '{"state": "NOT_APPLICABLE", "why": "NOT_REGISTERED"}'::jsonb END);
END
$fn$;

CREATE FUNCTION public.tfai_paper_base(p_company uuid, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  x jsonb := public.tfai_tax_calc(p_company, per);
  l jsonb := public.tfai_paper_light(p_company, per, x -> 'tb');
  pr jsonb := (public.tfai_settings_accepted(p_company)).content -> 'profile';
  v_file date;
  v_pay date;
  v_pay2 date := public.tfai_months_after(per.end_date, ((public.tfai_calendar_rule('T2-BALANCE')).params ->> 'months')::int);
BEGIN
  SELECT max(c.day) FILTER (WHERE c.rule_id = 'T2-RETURN'), max(c.day) FILTER (WHERE c.rule_id = 'T2-BALANCE') INTO v_file, v_pay FROM public.tfai_calendar_expected(p_company, per.end_date + 1, per.end_date + 370) c WHERE c.to_date = per.end_date;
  -- the later day of a small Canadian-controlled corporation needs the deduction in the calculation too, not only in the settings: in doubt the earlier day
  IF v_pay > v_pay2 AND (x #>> '{answers,ccpc}' IS DISTINCT FROM 'YES' OR coalesce((x ->> 'sbd')::bigint, 0) = 0) THEN v_pay := v_pay2; END IF;
  RETURN x || l || jsonb_build_object('gate', public.tfai_paper_gate(p_company, per, x -> 'tb'), 'filing_due', coalesce(v_file, public.tfai_months_after(per.end_date, ((public.tfai_calendar_rule('T2-RETURN')).params ->> 'months')::int)), 'balance_due', coalesce(v_pay, v_pay2),
    'firm', public.tfai_cpa_firm_now(p_company),
    'who', jsonb_build_object('company', (SELECT c.legal_name FROM public.tfai_company c WHERE c.id = p_company), 'operating', pr -> 'F-011', 'bn', pr -> 'F-013', 'tax_account', (pr ->> 'F-013') || (pr ->> 'F-014'), 'hst_account', l #> '{gst,number}',
      'street', pr -> 'F-017', 'city', pr -> 'F-018', 'province', pr -> 'F-019', 'postal', pr -> 'F-020', 'email', pr -> 'F-021', 'phone', pr -> 'F-022', 'incorporated', pr -> 'F-016', 'law', pr -> 'F-015'));
END
$fn$;

-- The list of the papers: the rule of the program, over it the newest run of the AI, over that the last word of a person. What the law or the return needs in every
-- case stays needed. reason_code is the reason of the rule in a fixed word, reason the sentence of the AI or of the person.
CREATE FUNCTION public.tfai_paper_list(p_company uuid, per public.tfai_fiscal_period, x jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH a AS MATERIALIZED (SELECT r -> 'cover' AS cover FROM jsonb_array_elements(x -> 'accounts') r WHERE (r ->> 'balance')::bigint <> 0),
  f AS (SELECT (x #>> '{gst,registered}')::boolean AS gst, x #>> '{hst_next,state}' AS hst),
  c AS MATERIALIZED (SELECT q.*, (SELECT count(*) FROM a WHERE a.cover ? q.code) AS found FROM public.tfai_paper_catalogue() q),
  e AS MATERIALIZED (SELECT * FROM public.tfai_paper_event y WHERE y.company_id = p_company AND y.period_id = per.id AND y.kind IN ('PAPER', 'FREE')),
  ai AS MATERIALIZED (SELECT * FROM e WHERE e.actor = 'AI' AND e.batch = (SELECT y.batch FROM public.tfai_paper_event y WHERE y.company_id = p_company AND y.period_id = per.id AND y.actor = 'AI' ORDER BY y.seq DESC LIMIT 1)),
  one AS MATERIALIZED (SELECT * FROM (SELECT DISTINCT ON (y.kind, lower(y.code)) y.* FROM e y WHERE y.actor = 'PERSON' ORDER BY y.kind, lower(y.code), y.seq DESC) z WHERE z.state <> 'DEFAULT'),
  r AS (
    SELECT c.n, 'PAPER' AS kind, c.code, c.number, c.title, c.kind AS sort, c.found, c.fixed = 'ALWAYS' OR (c.fixed = 'GST' AND f.gst) AS fixed, v.state, v.why, NULL::jsonb AS accounts, NULL::text AS question
      FROM c CROSS JOIN f CROSS JOIN LATERAL (SELECT CASE WHEN c.fixed = 'ALWAYS' THEN 'FIXED' WHEN c.code IN ('HST_INSTALMENT_INSTRUCTIONS', 'LETTER_HST_INSTALMENTS', 'LETTER_HST_PAYMENT', 'GST_WORKING_COPY') AND NOT f.gst THEN 'NO_GST'
        WHEN c.code = 'GST_WORKING_COPY' THEN 'REGISTERED' WHEN c.code IN ('HST_INSTALMENT_INSTRUCTIONS', 'LETTER_HST_INSTALMENTS') THEN CASE WHEN f.hst = 'REQUIRED' THEN 'INSTALMENTS' ELSE 'NO_INSTALMENTS' END
        WHEN c.code = 'SHAREHOLDER_ADVANCES' OR c.kind = 'FURTHER' THEN CASE WHEN c.found > 0 THEN 'ACCOUNTS' ELSE 'NO_ACCOUNT' END ELSE 'START' END AS w) k
      CROSS JOIN LATERAL (SELECT k.w AS why, CASE WHEN k.w IN ('NO_GST', 'NO_INSTALMENTS', 'NO_ACCOUNT') OR c.kind = 'FURTHER' THEN 'NOT_NEEDED' ELSE 'NEEDED' END AS state) v WHERE c.kind <> 'FREE'
    UNION ALL
    SELECT 1000 + row_number() OVER (ORDER BY lower(z.code)), 'FREE', z.code, 'P40', z.title, 'FREE', NULL, false, NULL, NULL, z.accounts, z.question
      FROM (SELECT DISTINCT ON (lower(y.code)) y.code, y.title, y.accounts, y.question FROM (SELECT * FROM ai UNION ALL SELECT * FROM e WHERE e.actor = 'PERSON') y WHERE y.kind = 'FREE' AND y.state = 'NEEDED' ORDER BY lower(y.code), y.seq DESC) z),
  m AS (SELECT r.*, CASE WHEN r.fixed THEN 'RULE' WHEN o.id IS NOT NULL THEN 'PERSON' WHEN i.id IS NOT NULL THEN 'AI' ELSE 'RULE' END AS source, CASE WHEN r.fixed THEN 'NEEDED' ELSE coalesce(o.state, i.state, r.state) END AS now,
               CASE WHEN o.id IS NOT NULL THEN o.reason ELSE i.reason END AS reason, CASE WHEN o.id IS NOT NULL THEN o.fact ELSE i.fact END AS fact, coalesce(o.by_id, i.by_id) AS by_id, coalesce(o.at, i.at) AS at
          FROM r LEFT JOIN one o ON o.kind = r.kind AND lower(o.code) = lower(r.code) LEFT JOIN ai i ON i.kind = r.kind AND lower(i.code) = lower(r.code))
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('kind', m.kind, 'sort', m.sort, 'code', m.code, 'number', m.number, 'title', m.title, 'state', CASE WHEN m.now = 'NEEDED' AND m.sort IN ('FURTHER', 'FREE') THEN 'ADDITIONAL' ELSE m.now END,
           'source', m.source, 'reason_code', CASE WHEN m.source = 'RULE' THEN m.why END, 'count', CASE WHEN m.source = 'RULE' AND m.why = 'ACCOUNTS' THEN m.found END, 'suggested', CASE WHEN m.sort = 'FURTHER' AND m.source = 'RULE' AND m.found > 0 THEN true END,
           'reason', CASE WHEN m.source <> 'RULE' THEN m.reason END, 'fact', CASE WHEN m.source <> 'RULE' THEN m.fact END, 'by', CASE WHEN m.source = 'PERSON' THEN public.tfai_person_name(m.by_id) END, 'at', CASE WHEN m.source <> 'RULE' THEN m.at END,
           'fixed', CASE WHEN m.fixed THEN true END, 'accounts', m.accounts, 'question', m.question)) ORDER BY m.n), '[]'::jsonb)
    FROM m WHERE m.now IS NOT NULL
$fn$;

CREATE FUNCTION public.tfai_schedule_calculated(p_schedule text) RETURNS boolean
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT p_schedule IN ('1', '4', '5', '7', '8', '24', '50', '100', '101', '125', '141', '500', '524') $fn$;

-- the schedules of the return, in the same three layers. calculated: the program works the schedule out; one that is needed and not worked out is named so
CREATE FUNCTION public.tfai_paper_schedules(p_company uuid, per public.tfai_fiscal_period, x jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH e AS MATERIALIZED (SELECT * FROM public.tfai_paper_event y WHERE y.company_id = p_company AND y.period_id = per.id AND y.kind = 'SCHEDULE'),
  ai AS MATERIALIZED (SELECT * FROM e WHERE e.actor = 'AI' AND e.batch = (SELECT y.batch FROM public.tfai_paper_event y WHERE y.company_id = p_company AND y.period_id = per.id AND y.actor = 'AI' ORDER BY y.seq DESC LIMIT 1)),
  one AS MATERIALIZED (SELECT * FROM (SELECT DISTINCT ON (y.code) y.* FROM e y WHERE y.actor = 'PERSON' ORDER BY y.code, y.seq DESC) z WHERE z.state <> 'DEFAULT'),
  r AS (SELECT s.n, s.v ->> 'schedule' AS code, s.v ->> 'title' AS title, s.v ->> 'why' AS why, s.v ->> 'schedule' IN ('1', '100', '125', '141') AS fixed, CASE s.v ->> 'state' WHEN 'APPLICABLE' THEN 'NEEDED' WHEN 'NOT_APPLICABLE' THEN 'NOT_NEEDED' ELSE 'UNCLEAR' END AS state
          FROM jsonb_array_elements(public.tfai_tax_applies(p_company, per, x)) WITH ORDINALITY s (v, n)),
  m AS (SELECT r.*, CASE WHEN r.fixed THEN 'RULE' WHEN o.id IS NOT NULL THEN 'PERSON' WHEN i.id IS NOT NULL THEN 'AI' ELSE 'RULE' END AS source, CASE WHEN r.fixed THEN 'NEEDED' ELSE coalesce(o.state, i.state, r.state) END AS now,
               CASE WHEN o.id IS NOT NULL THEN o.reason ELSE i.reason END AS reason, CASE WHEN o.id IS NOT NULL THEN o.fact ELSE i.fact END AS fact, coalesce(o.by_id, i.by_id) AS by_id, coalesce(o.at, i.at) AS at
          FROM r LEFT JOIN one o ON o.code = r.code LEFT JOIN ai i ON i.code = r.code)
  SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('kind', 'SCHEDULE', 'code', m.code, 'title', m.title, 'state', m.now, 'source', m.source, 'rule', m.state, 'why', m.why, 'reason', CASE WHEN m.source <> 'RULE' THEN m.reason END, 'fact', CASE WHEN m.source <> 'RULE' THEN m.fact END,
           'by', CASE WHEN m.source = 'PERSON' THEN public.tfai_person_name(m.by_id) END, 'at', CASE WHEN m.source <> 'RULE' THEN m.at END, 'fixed', CASE WHEN m.fixed THEN true END, 'calculated', public.tfai_schedule_calculated(m.code))) ORDER BY m.n), '[]'::jsonb) FROM m
$fn$;

-- 12.18: an account of the balance sheet with a balance that no paper of the list covers, and that no person has answered for
CREATE FUNCTION public.tfai_paper_uncovered(p_company uuid, per public.tfai_fiscal_period, x jsonb, p_list jsonb) RETURNS SETOF jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH l AS MATERIALIZED (SELECT i ->> 'code' AS code, i -> 'accounts' AS accounts FROM jsonb_array_elements(p_list) i WHERE i ->> 'state' IN ('NEEDED', 'ADDITIONAL')),
  w AS MATERIALIZED (SELECT DISTINCT ON (lower(e.code)) lower(e.code) AS account, e.state FROM public.tfai_paper_event e WHERE e.company_id = p_company AND e.period_id = per.id AND e.kind = 'ACCOUNT' ORDER BY lower(e.code), e.seq DESC)
  SELECT jsonb_strip_nulls(jsonb_build_object('code', 'ACCOUNT_WITHOUT_PAPER', 'account', r -> 'account', 'name', r -> 'name', 'group', r -> 'group', 'amount_minor', r -> 'balance',
           'paper', (SELECT c.v FROM jsonb_array_elements_text(r -> 'cover') WITH ORDINALITY c (v, n) ORDER BY (SELECT k.kind = 'FURTHER' FROM public.tfai_paper_catalogue() k WHERE k.code = c.v) DESC NULLS LAST, c.n LIMIT 1)))
    FROM jsonb_array_elements(x -> 'accounts') WITH ORDINALITY z (r, n)
   WHERE r ->> 'part' IN ('CA', 'FA', 'CL', 'LL', 'EQ') AND (r ->> 'balance')::bigint <> 0 AND NOT r -> 'cover' ? 'RECONCILIATION'
     AND NOT EXISTS (SELECT 1 FROM l WHERE r -> 'cover' ? l.code) AND NOT EXISTS (SELECT 1 FROM l CROSS JOIN LATERAL jsonb_array_elements_text(l.accounts) t (v) WHERE lower(t.v) IN (lower(r ->> 'account'), lower(r ->> 'name')))
     AND NOT EXISTS (SELECT 1 FROM w WHERE w.account = lower(r ->> 'account') AND w.state = 'NOT_NEEDED') ORDER BY n
$fn$;

CREATE FUNCTION public.tfai_paper_points(p_company uuid, per public.tfai_fiscal_period) RETURNS SETOF jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT u FROM (SELECT public.tfai_paper_light(p_company, per, public.tfai_tax_tb(p_company, per)) AS x OFFSET 0) b CROSS JOIN LATERAL public.tfai_paper_uncovered(p_company, per, b.x, public.tfai_paper_list(p_company, per, b.x)) u
$fn$;

-- the facts of the year a reason can name. The page has the words and the link for each kind; a run of the AI must name one of these keys
CREATE FUNCTION public.tfai_paper_facts(p_company uuid, per public.tfai_fiscal_period, x jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH t AS (SELECT (public.tfai_settings_accepted(p_company)).content -> 'tax' AS j),
  q (o, key, kind, value, n, more) AS (
    SELECT 1, 'SETTING:GST', 'GST', CASE WHEN (x #>> '{gst,registered}')::boolean THEN 'YES' ELSE 'NO' END, NULL::bigint, '{}'::jsonb
    UNION ALL SELECT 2, 'SETTING:PAYROLL', 'PAYROLL_ACCOUNT', CASE t.j ->> 'F-041' WHEN 'true' THEN 'YES' WHEN 'false' THEN 'NO' ELSE 'UNKNOWN' END, NULL, '{}' FROM t
    UNION ALL SELECT 3, 'PAYROLL', 'PAY_RUNS', NULL, count(DISTINCT p.id), jsonb_build_object('people', count(DISTINCT l.employee_id)) FROM public.tfai_pay_period p JOIN public.tfai_pay_line l ON l.company_id = p.company_id AND l.period_id = p.id AND l.state = 'FINAL' WHERE p.company_id = p_company AND p.pay_date BETWEEN per.start_date AND per.end_date
    UNION ALL SELECT 10 + v.n, 'ANSWER:' || upper(v.k), 'ANSWER', coalesce(x #>> ARRAY['answers', v.k], 'UNKNOWN'), NULL, jsonb_build_object('question', v.k) FROM (VALUES (1, 'ccpc'), (2, 'associated'), (3, 'psb'), (4, 'establishments')) v (n, k)
    UNION ALL SELECT 20 + v.n, 'REGISTER:' || v.k, 'REGISTER', NULL, (SELECT count(*) FROM public.tfai_register_at(p_company, v.k, per.end_date) e WHERE v.k <> 'DIVIDEND' OR coalesce(e.content ->> 'paid', e.content ->> 'declared')::date BETWEEN per.start_date AND per.end_date), jsonb_build_object('register', v.k)
      FROM (VALUES (1, 'ASSET'), (2, 'LOAN'), (3, 'DEFERRAL'), (4, 'INVESTMENT'), (5, 'SHAREHOLDER'), (6, 'DIVIDEND'), (7, 'ASSOCIATE')) v (n, k)
    UNION ALL SELECT 30, 'CURRENCY:' || a.currency, 'CURRENCY', NULL, count(*), jsonb_build_object('currency', a.currency) FROM public.tfai_account a WHERE a.company_id = p_company AND a.currency <> coalesce((public.tfai_profile_current(p_company)).fields ->> 'functional_currency', 'CAD') GROUP BY a.currency
    UNION ALL SELECT 40, 'INSTALMENTS:HST', 'INSTALMENTS', x #>> '{hst_next,state}', NULL, '{"tax": "HST"}'
    UNION ALL SELECT 41, 'INSTALMENTS:TAX', 'INSTALMENTS', public.tfai_tax_instalments(p_company, per, x) #>> '{next,required}', NULL, '{"tax": "TAX"}'
    UNION ALL SELECT 50 + s.n, 'SCHEDULE:' || (s.v ->> 'schedule'), 'SCHEDULE', s.v ->> 'state', NULL, jsonb_build_object('schedule', s.v -> 'schedule', 'title', s.v -> 'title', 'why', s.v -> 'why') FROM jsonb_array_elements(public.tfai_tax_applies(p_company, per, x)) WITH ORDINALITY s (v, n)
    UNION ALL SELECT 1000 + z.n, 'ACCOUNT:' || (z.r ->> 'account'), 'ACCOUNT', z.r ->> 'letter', NULL, jsonb_build_object('account', z.r -> 'account', 'name', z.r -> 'name', 'group', z.r -> 'group', 'amount_minor', z.r -> 'balance', 'papers', z.r -> 'cover')
      FROM jsonb_array_elements(x -> 'accounts') WITH ORDINALITY z (r, n) WHERE (z.r ->> 'balance')::bigint <> 0)
  SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('key', left(q.key, 200), 'kind', q.kind, 'value', q.value, 'count', q.n)) || q.more ORDER BY q.o, q.key) FROM q
$fn$;

-- the list is made again when these change: which accounts have a balance and in which group they stand, the settings, answers, registers and schedules; not the amounts
CREATE FUNCTION public.tfai_paper_facts_sha(p_facts jsonb) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT encode(sha256(convert_to(coalesce(string_agg(concat_ws('|', f ->> 'key', f ->> 'value', (f ->> 'count')::bigint > 0), ';' ORDER BY f ->> 'key'), ''), 'UTF8')), 'hex') FROM jsonb_array_elements(p_facts) f
$fn$;

-- The two layouts. PAPER: the leadsheet of the CPA with company, year, number and empty places for the initials. LETTER: the letter of the firm. Each page of both says
-- that it is a draft; the place of the signature stays empty. marks: H a heading, S a subtotal, T a total
CREATE FUNCTION public.tfai_paper_doc(per public.tfai_fiscal_period, x jsonb, p_code text, p_title text, p_notes text[], p_sheets jsonb, p_trace jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('layout', 'PAPER', 'draft', 'Draft prepared for the CPA. Not filed.', 'title', coalesce(p_title, c.title), 'lines', jsonb_build_array(x #>> '{who,company}', 'Year ended ' || per.end_date || ', from ' || per.start_date || ', amounts in CAD'),
           'notes', to_jsonb(p_notes), 'head', jsonb_strip_nulls(jsonb_build_object('company', x #>> '{who,company}', 'title', coalesce(p_title, c.title), 'number', c.number, 'period', 'Year ended ' || per.end_date, 'firm', x #>> '{firm,firm}')), 'sheets', p_sheets, 'trace', p_trace)
    FROM public.tfai_paper_catalogue() c WHERE c.code = p_code
$fn$;

CREATE FUNCTION public.tfai_letter_doc(x jsonb, p_code text, p_sheets jsonb, p_trace jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('layout', 'LETTER', 'draft', 'Draft prepared for the CPA. Not filed.', 'title', c.title, 'lines', jsonb_build_array(x #>> '{who,company}'), 'notes', '[]'::jsonb,
           'head', jsonb_strip_nulls(jsonb_build_object('firm', x #>> '{firm,firm}', 'address', x #>> '{firm,address}', 'phone', x #>> '{firm,phone}', 'email', x #>> '{firm,email}', 'company', x #>> '{who,company}',
             'to', nullif(concat_ws(', ', x #>> '{who,street}', x #>> '{who,city}', x #>> '{who,province}', x #>> '{who,postal}'), ''))), 'sheets', p_sheets, 'trace', p_trace)
    FROM public.tfai_paper_catalogue() c WHERE c.code = p_code
$fn$;

-- a letter and the financial statements write a day and an amount in words of business: June 30, 2026 and $1,234.50
CREATE FUNCTION public.tfai_letter_day(p date) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT to_char(p::timestamp, 'FMMonth FMDD, YYYY') $fn$;

CREATE FUNCTION public.tfai_letter_money(p bigint) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$ SELECT CASE WHEN p < 0 THEN '-' ELSE '' END || '$' || to_char(abs(p) / 100.0, 'FM999,999,999,999,990.00') $fn$;

CREATE FUNCTION public.tfai_letter_values(per public.tfai_fiscal_period, x jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT jsonb_build_object('company', x #> '{who,company}', 'firm', x #> '{firm,firm}', 'cpa', x #> '{firm,cpa_name}', 'year_start', public.tfai_letter_day(per.start_date), 'year_end', public.tfai_letter_day(per.end_date), 'bn', x #> '{who,bn}', 'tax_account', x #> '{who,tax_account}', 'hst_account', x #> '{who,hst_account}',
    'filing_due', public.tfai_letter_day((x ->> 'filing_due')::date), 'balance_due', public.tfai_letter_day((x ->> 'balance_due')::date),
    'next_start', public.tfai_letter_day(per.end_date + 1), 'next_end', public.tfai_letter_day(public.tfai_months_after(per.end_date, 12)))
$fn$;

-- a sheet from rows that say themselves what they are: [{"m": mark, "r": [cells]}]
CREATE FUNCTION public.tfai_marked_sheet(p_name text, p_columns text, p_rows jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT public.tfai_cost_sheet(p_name, p_columns, coalesce((SELECT jsonb_agg(z.v -> 'r' ORDER BY z.n) FROM jsonb_array_elements(p_rows) WITH ORDINALITY z (v, n)), '[]'::jsonb))
      || jsonb_build_object('marks', coalesce((SELECT jsonb_agg(z.v ->> 'm' ORDER BY z.n) FROM jsonb_array_elements(p_rows) WITH ORDINALITY z (v, n)), '[]'::jsonb))
$fn$;

-- the entries of the CPA on the books of the year, each with its number, its place and the accounts of the trial balance its lines belong to
CREATE FUNCTION public.tfai_paper_entries(p_company uuid, per public.tfai_fiscal_period, x jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH a AS MATERIALIZED (SELECT r ->> 'account' AS account, r ->> 'name' AS name FROM jsonb_array_elements(x -> 'accounts') r),
  e AS MATERIALIZED (SELECT j.id, coalesce(j.reference, j.locator) AS locator, j.description, j.entry_date, j.lines, n.no, public.tfai_adjustment_place(p_company, j, public.tfai_year_tb(p_company, per)) ->> 'place' AS place
                       FROM public.tfai_cpa_adjustment j JOIN public.tfai_adjustment_numbers(p_company, per.id) n ON n.id = j.id WHERE j.company_id = p_company AND j.period_id = per.id AND j.kind = 'BOOK')
  SELECT coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'no', e.no, 'day', e.entry_date, 'locator', coalesce(e.locator, ''), 'description', coalesce(e.description, ''), 'place', e.place, 'reclass', concat_ws(' ', e.locator, e.description) ~* '\m(rje|reclass)',
           'lines', (SELECT jsonb_agg(jsonb_build_object('account', coalesce((SELECT a.account FROM a WHERE lower(a.account) = lower(btrim(l ->> 'account')) LIMIT 1), (SELECT a.account FROM a WHERE lower(a.name) = lower(btrim(l ->> 'account')) LIMIT 1), btrim(l ->> 'account')),
                                       'text', btrim(l ->> 'account'), 'debit', coalesce((l ->> 'debit_minor')::bigint, 0), 'credit', coalesce((l ->> 'credit_minor')::bigint, 0)) ORDER BY i) FROM jsonb_array_elements(e.lines) WITH ORDINALITY y (l, i))) ORDER BY e.no), '[]'::jsonb)
    FROM e WHERE e.place <> 'NONE'
$fn$;

-- 12.3: preliminary, adjustments, reclassifications and report of every account, to the cent; and each entry with its explanation
CREATE FUNCTION public.tfai_paper_trial(p_company uuid, per public.tfai_fiscal_period, x jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  e jsonb := public.tfai_paper_entries(p_company, per, x);
  v_rows jsonb;
  v_list jsonb;
BEGIN
  WITH r AS MATERIALIZED (
    SELECT z.n, v ->> 'account' AS account, v ->> 'name' AS name, (v ->> 'ord')::int AS ord, v ->> 'letter' AS letter, v ->> 'group' AS title, v ->> 'part' AS part, (v ->> 'debit')::bigint - (v ->> 'credit')::bigint AS prelim, (v ->> 'adjusted')::bigint AS adjusted, (v ->> 'balance')::bigint AS balance, (v ->> 'last')::bigint AS last,
           coalesce((SELECT sum((l ->> 'debit')::bigint - (l ->> 'credit')::bigint) FROM jsonb_array_elements(e) j CROSS JOIN LATERAL jsonb_array_elements(j -> 'lines') l WHERE j ->> 'place' = 'NOT_IN_LEDGER' AND (j ->> 'reclass')::boolean AND l ->> 'account' = v ->> 'account'), 0)::bigint AS reclass
      FROM jsonb_array_elements(x -> 'accounts') WITH ORDINALITY z (v, n)),
  s AS (SELECT ord, letter, title, sum(prelim)::bigint AS prelim, sum(adjusted - reclass)::bigint AS adj, sum(reclass)::bigint AS reclass, sum(balance)::bigint AS balance, sum(last)::bigint AS last FROM r GROUP BY 1, 2, 3),
  q (o, i, m, a, n, p, j, c, b, l) AS (
    SELECT s.ord, 0::bigint, 'H', s.letter, s.title, NULL::bigint, NULL::bigint, NULL::bigint, NULL::bigint, NULL::bigint FROM s
    UNION ALL SELECT r.ord, r.n, '', r.account, r.name, r.prelim, r.adjusted - r.reclass, r.reclass, r.balance, r.last FROM r
    UNION ALL SELECT s.ord, 100000000, 'S', '', 'Total ' || s.title, s.prelim, s.adj, s.reclass, s.balance, s.last FROM s
    UNION ALL SELECT 1000, 1, 'T', '', 'Total of all accounts', sum(s.prelim)::bigint, sum(s.adj)::bigint, sum(s.reclass)::bigint, sum(s.balance)::bigint, sum(s.last)::bigint FROM s
    UNION ALL SELECT 1000, 2, 'T', '', 'Net income', -coalesce(sum(r.prelim), 0)::bigint, -coalesce(sum(r.adjusted - r.reclass), 0)::bigint, -coalesce(sum(r.reclass), 0)::bigint, -coalesce(sum(r.balance), 0)::bigint, -sum(r.last)::bigint FROM r WHERE r.part IN ('RV', 'CS', 'EX', 'FM', 'TX'))
  SELECT jsonb_agg(jsonb_build_object('m', q.m, 'r', jsonb_build_array(q.a, q.n, q.p, q.j, q.c, q.b, q.l, CASE WHEN q.l <> 0 THEN round((q.b - q.l) * 100.0 / abs(q.l), 1)::text END)) ORDER BY q.o, q.i) INTO v_rows FROM q;
  SELECT coalesce(jsonb_agg(jsonb_build_object('m', '', 'r', jsonb_build_array('AJE ' || (j ->> 'no'), j ->> 'day', l ->> 'text', j ->> 'locator', CASE j ->> 'place' WHEN 'IN_LEDGER' THEN 'In the ledger, contained in the preliminary figures' WHEN 'NOT_IN_LEDGER' THEN 'Not in the ledger, added here' ELSE 'To be clarified' END,
           nullif((l ->> 'debit')::bigint, 0), nullif((l ->> 'credit')::bigint, 0), CASE WHEN i = 1 THEN j ->> 'description' ELSE '' END)) ORDER BY n, i), '[]'::jsonb) INTO v_list
    FROM jsonb_array_elements(e) WITH ORDINALITY y (j, n) CROSS JOIN LATERAL jsonb_array_elements(j -> 'lines') WITH ORDINALITY k (l, i);
  RETURN public.tfai_paper_doc(per, x, 'ADJUSTED_TRIAL_BALANCE', NULL, ARRAY['A debit is shown without a sign, a credit with a minus sign.', 'An entry that the ledger already holds stands in the preliminary figures and is not added a second time.', 'Entries that change only the tax return are not here; they stand on Schedule 1.']
      || CASE WHEN (x ->> 'last_year')::boolean THEN '{}'::text[] ELSE ARRAY['No trial balance of the last day of the year before is on file, so that column stays empty.'] END,
    jsonb_build_array(public.tfai_marked_sheet('Trial balance', 'Account:TEXT|Name:TEXT|Preliminary:MONEY|Adjustments:MONEY|Reclassifications:MONEY|Report:MONEY|Report last year:MONEY|Change %:DECIMAL', v_rows),
      public.tfai_marked_sheet('Adjusting entries', 'No.:TEXT|Date:DATE|Account:TEXT|Reference:TEXT|Note:TEXT|Debit:MONEY+|Credit:MONEY+|Explanation:TEXT', v_list)),
    '[{"figure": "Preliminary", "sources": "Trial balance of the ledger on the last day of the year", "rule": "Debit less credit"}, {"figure": "Adjustments, reclassifications", "sources": "Entries of the CPA that the ledger does not hold yet", "rule": "Each entry counts once; an entry marked RJE or reclass is a reclassification"},
      {"figure": "Report last year", "sources": "Trial balance of the last day of the year before with its entries", "rule": "Matched by account, then by name"}]'::jsonb);
END
$fn$;

-- the lines of the balance sheet and of the statement of income and retained earnings, this year and last year
CREATE FUNCTION public.tfai_statement_rows(x jsonb) RETURNS jsonb
LANGUAGE sql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  WITH a AS MATERIALIZED (SELECT r ->> 'letter' AS letter, (r ->> 'ord')::int AS ord, r ->> 'part' AS part, r ->> 'gifi' AS gifi, r ->> 'name' AS name, (r ->> 'balance')::bigint AS b, (r ->> 'last')::bigint AS l FROM jsonb_array_elements(x -> 'accounts') r),
  y AS (SELECT (x ->> 'last_year')::boolean AS yes),
  g AS MATERIALIZED (SELECT a.part, a.letter, a.ord, sum(a.b)::bigint AS b, sum(a.l)::bigint AS l FROM a WHERE a.part IN ('CA', 'FA', 'CL', 'LL', 'EQ') GROUP BY 1, 2, 3 HAVING sum(a.b) <> 0 OR coalesce(sum(a.l), 0) <> 0),
  p AS MATERIALIZED (SELECT a.part, min(a.name) AS name, sum(CASE WHEN a.part IN ('RV', 'FM') THEN -a.b ELSE a.b END)::bigint AS b, sum(CASE WHEN a.part IN ('RV', 'FM') THEN -a.l ELSE a.l END)::bigint AS l
                       FROM a WHERE a.part IN ('RV', 'CS', 'EX', 'FM', 'TX') GROUP BY a.part, lower(a.name) HAVING sum(a.b) <> 0 OR coalesce(sum(a.l), 0) <> 0),
  t AS MATERIALIZED (  -- the sums; a year without figures stays empty and is no zero
    SELECT v.k, v.b::bigint AS b, CASE WHEN y.yes THEN v.l::bigint END AS l FROM y CROSS JOIN LATERAL (
      SELECT 'ca' AS k, coalesce(sum(g.b), 0) AS b, coalesce(sum(g.l), 0) AS l FROM g WHERE g.part = 'CA'
      UNION ALL SELECT 'assets', coalesce(sum(g.b), 0), coalesce(sum(g.l), 0) FROM g WHERE g.part IN ('CA', 'FA')
      UNION ALL SELECT 'cl', -coalesce(sum(g.b), 0), -coalesce(sum(g.l), 0) FROM g WHERE g.part = 'CL'
      UNION ALL SELECT 'liabilities', -coalesce(sum(g.b), 0), -coalesce(sum(g.l), 0) FROM g WHERE g.part IN ('CL', 'LL')
      UNION ALL SELECT 'capital', -coalesce(sum(g.b), 0), -coalesce(sum(g.l), 0) FROM g WHERE g.part = 'EQ' AND g.letter <> 'T'
      UNION ALL SELECT 'opening', -coalesce(sum(a.b), 0), -coalesce(sum(a.l), 0) FROM a WHERE a.letter = 'T' AND a.gifi NOT BETWEEN '3700' AND '3702'
      UNION ALL SELECT 'dividends', coalesce(sum(a.b), 0), coalesce(sum(a.l), 0) FROM a WHERE a.letter = 'T' AND a.gifi BETWEEN '3700' AND '3702'
      UNION ALL SELECT 'revenue', coalesce(sum(p.b), 0), coalesce(sum(p.l), 0) FROM p WHERE p.part = 'RV'
      UNION ALL SELECT 'cost', coalesce(sum(p.b), 0), coalesce(sum(p.l), 0) FROM p WHERE p.part = 'CS'
      UNION ALL SELECT 'expenses', coalesce(sum(p.b), 0), coalesce(sum(p.l), 0) FROM p WHERE p.part = 'EX'
      UNION ALL SELECT 'farming', coalesce(sum(p.b), 0), coalesce(sum(p.l), 0) FROM p WHERE p.part = 'FM'
      UNION ALL SELECT 'tax', coalesce(sum(p.b), 0), coalesce(sum(p.l), 0) FROM p WHERE p.part = 'TX') v),
  u AS MATERIALIZED (SELECT jsonb_object_agg(t.k, t.b) AS b, jsonb_object_agg(t.k, t.l) AS l FROM t),
  w AS MATERIALIZED (SELECT s.i, (s.v ->> 'revenue')::bigint - (s.v ->> 'cost')::bigint AS gross, (s.v ->> 'revenue')::bigint - (s.v ->> 'cost')::bigint - (s.v ->> 'expenses')::bigint + (s.v ->> 'farming')::bigint AS before, s.v
                       FROM u CROSS JOIN LATERAL (VALUES (1, u.b), (2, u.l)) s (i, v)),
  n AS MATERIALIZED (SELECT w.i, w.gross, w.before, w.before - (w.v ->> 'tax')::bigint AS net, (w.v ->> 'opening')::bigint + w.before - (w.v ->> 'tax')::bigint - (w.v ->> 'dividends')::bigint AS retained,
                            (w.v ->> 'capital')::bigint + (w.v ->> 'opening')::bigint + w.before - (w.v ->> 'tax')::bigint - (w.v ->> 'dividends')::bigint AS equity, (w.v ->> 'liabilities')::bigint AS liabilities FROM w),
  c AS (SELECT n1.gross AS gross, n2.gross AS gross1, n1.before AS before, n2.before AS before1, n1.net AS net, n2.net AS net1, n1.retained AS retained, n2.retained AS retained1, n1.equity AS equity, n2.equity AS equity1, n1.liabilities + n1.equity AS both, n2.liabilities + n2.equity AS both1 FROM n n1, n n2 WHERE n1.i = 1 AND n2.i = 2),
  s (o, m, d, b, l) AS (
    SELECT 100.0, 'H', 'Assets', NULL::bigint, NULL::bigint
    UNION ALL SELECT 101, 'H', 'Current assets', NULL, NULL WHERE EXISTS (SELECT 1 FROM g WHERE g.part = 'CA')
    UNION ALL SELECT 102 + g.ord / 100.0, '', public.tfai_lead_line(g.letter, g.part), g.b, g.l FROM g WHERE g.part = 'CA'
    UNION ALL SELECT 104, 'S', 'Total current assets', t.b, t.l FROM t WHERE t.k = 'ca' AND EXISTS (SELECT 1 FROM g WHERE g.part = 'CA')
    UNION ALL SELECT 105 + g.ord / 100.0, '', public.tfai_lead_line(g.letter, g.part), g.b, g.l FROM g WHERE g.part = 'FA'
    UNION ALL SELECT 107, 'T', 'Total assets', t.b, t.l FROM t WHERE t.k = 'assets'
    UNION ALL SELECT 110, 'H', 'Liabilities', NULL, NULL
    UNION ALL SELECT 111, 'H', 'Current liabilities', NULL, NULL WHERE EXISTS (SELECT 1 FROM g WHERE g.part = 'CL')
    UNION ALL SELECT 112 + g.ord / 100.0, '', public.tfai_lead_line(g.letter, g.part), -g.b, -g.l FROM g WHERE g.part = 'CL'
    UNION ALL SELECT 114, 'S', 'Total current liabilities', t.b, t.l FROM t WHERE t.k = 'cl' AND EXISTS (SELECT 1 FROM g WHERE g.part = 'CL')
    UNION ALL SELECT 115 + g.ord / 100.0, '', public.tfai_lead_line(g.letter, g.part), -g.b, -g.l FROM g WHERE g.part = 'LL'
    UNION ALL SELECT 117, 'S', 'Total liabilities', t.b, t.l FROM t WHERE t.k = 'liabilities'
    UNION ALL SELECT 120, 'H', 'Shareholders'' equity', NULL, NULL
    UNION ALL SELECT 121 + g.ord / 100.0, '', public.tfai_lead_line(g.letter, g.part), -g.b, -g.l FROM g WHERE g.part = 'EQ' AND g.letter <> 'T'
    UNION ALL SELECT 123, '', 'Retained earnings', c.retained, c.retained1 FROM c
    UNION ALL SELECT 124, 'S', 'Total shareholders'' equity', c.equity, c.equity1 FROM c
    UNION ALL SELECT 125, 'T', 'Total liabilities and shareholders'' equity', c.both, c.both1 FROM c
    UNION ALL SELECT 200, 'H', 'Revenue', NULL, NULL
    UNION ALL SELECT 201, '', p.name, p.b, p.l FROM p WHERE p.part = 'RV'
    UNION ALL SELECT 202, 'S', 'Total revenue', t.b, t.l FROM t WHERE t.k = 'revenue'
    UNION ALL SELECT 210, 'H', 'Cost of sales', NULL, NULL WHERE EXISTS (SELECT 1 FROM p WHERE p.part = 'CS')
    UNION ALL SELECT 211, '', p.name, p.b, p.l FROM p WHERE p.part = 'CS'
    UNION ALL SELECT 212, 'S', 'Total cost of sales', t.b, t.l FROM t WHERE t.k = 'cost' AND EXISTS (SELECT 1 FROM p WHERE p.part = 'CS')
    UNION ALL SELECT 213, 'S', 'Gross profit', c.gross, c.gross1 FROM c WHERE EXISTS (SELECT 1 FROM p WHERE p.part = 'CS')
    UNION ALL SELECT 220, 'H', 'Expenses', NULL, NULL
    UNION ALL SELECT 221, '', p.name, p.b, p.l FROM p WHERE p.part = 'EX'
    UNION ALL SELECT 222, 'S', 'Total expenses', t.b, t.l FROM t WHERE t.k = 'expenses'
    UNION ALL SELECT 230, '', 'Net farming income', t.b, t.l FROM t WHERE t.k = 'farming' AND EXISTS (SELECT 1 FROM p WHERE p.part = 'FM')
    UNION ALL SELECT 240, 'S', 'Income before income taxes', c.before, c.before1 FROM c
    UNION ALL SELECT 241, '', 'Income taxes', t.b, t.l FROM t WHERE t.k = 'tax'
    UNION ALL SELECT 242, 'T', 'Net income', c.net, c.net1 FROM c
    UNION ALL SELECT 250, 'H', 'Retained earnings', NULL, NULL
    UNION ALL SELECT 251, '', 'Balance at the beginning of the year', t.b, t.l FROM t WHERE t.k = 'opening'
    UNION ALL SELECT 252, '', 'Net income of the year', c.net, c.net1 FROM c
    UNION ALL SELECT 253, '', 'Dividends', -t.b, -t.l FROM t WHERE t.k = 'dividends'
    UNION ALL SELECT 254, 'T', 'Balance at the end of the year', c.retained, c.retained1 FROM c)
  SELECT jsonb_build_object('balance', (SELECT jsonb_agg(jsonb_build_object('m', s.m, 'r', jsonb_build_array(s.d, s.b, s.l)) ORDER BY s.o, lower(s.d)) FROM s WHERE s.o < 200), 'income', (SELECT jsonb_agg(jsonb_build_object('m', s.m, 'r', jsonb_build_array(s.d, s.b, s.l)) ORDER BY s.o, lower(s.d)) FROM s WHERE s.o >= 200),
           'letters', (SELECT coalesce(jsonb_agg(DISTINCT a.letter), '[]'::jsonb) FROM a WHERE a.b <> 0), 'net', c.net, 'equal', c.both = (SELECT t.b FROM t WHERE t.k = 'assets'), 'loss', c.net < 0) FROM c
$fn$;

CREATE FUNCTION public.tfai_paper_statements(p_company uuid, per public.tfai_fiscal_period, x jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  s jsonb := public.tfai_statement_rows(x);
  v jsonb := public.tfai_letter_values(per, x);
  w jsonb := s -> 'letters';
  v_basis text;
  v_cols text := 'Description:TEXT|' || per.end_date || ':MONEY|' || coalesce(x ->> 'last_end', 'Year before') || ':MONEY';
BEGIN
  -- the note names only what the balance sheet holds
  SELECT string_agg('- ' || z.t || ';', E'\n' ORDER BY z.n) INTO v_basis FROM (VALUES (1, 'C', 'accounts receivable, less an allowance for doubtful accounts'), (2, 'D', 'inventories, valued at the lower of cost and net realizable value'), (3, 'E', 'prepaid expenses'),
      (4, 'F', 'property and equipment, recorded at historical cost and amortized'), (5, 'G', 'intangible assets, recorded at historical cost and amortized'), (6, 'H', 'investments, recorded at cost'), (7, 'M', 'accounts payable and accrued liabilities'), (8, 'P', 'deferred income'),
      (9, 'K', 'amounts due to and from shareholders and related parties'), (10, '40', 'current income taxes payable as at the reporting date')) z (n, l, t) WHERE w ? z.l;
  v_basis := coalesce(rtrim(v_basis, ';') || '.', '- no further items.');
  RETURN public.tfai_paper_doc(per, x, 'FINANCIAL_STATEMENTS', NULL, CASE WHEN (x ->> 'last_year')::boolean THEN '{}'::text[] ELSE ARRAY['No trial balance of the last day of the year before is on file, so the figures of that year stay empty.'] END,
    jsonb_build_array(
      jsonb_build_object('name', 'Cover', 'columns', '[{"title": "Text", "type": "TEXT"}]'::jsonb, 'text', true, 'marks', '["H", "", "H", "", "", "", ""]'::jsonb, 'rows', jsonb_build_array(jsonb_build_array(x #>> '{who,company}'), '[""]'::jsonb, '["Compiled financial information"]'::jsonb,
        jsonb_build_array('Year ended ' || public.tfai_letter_day(per.end_date)), '["(Unaudited)"]'::jsonb, '[""]'::jsonb, jsonb_build_array(coalesce(x #>> '{firm,firm}', '')))),
      jsonb_build_object('name', 'Contents', 'columns', '[{"title": "Text", "type": "TEXT"}]'::jsonb, 'text', true, 'page', true, 'marks', '["H", "", "", "", ""]'::jsonb, 'rows', '[["Contents"], ["Compilation engagement report"], ["Balance sheet"], ["Statement of income and retained earnings"], ["Note 1, basis of accounting"]]'::jsonb),
      (public.tfai_letter_sheets('Compilation report', replace(public.tfai_letter_fill(public.tfai_letter_body(p_company, 'COMPILATION_REPORT'), v), '{table}', ''), NULL) -> 0) || '{"page": true}',
      public.tfai_marked_sheet('Balance sheet', v_cols, s -> 'balance') || '{"page": true}', public.tfai_marked_sheet('Income and retained earnings', v_cols, s -> 'income') || '{"page": true}',
      (public.tfai_letter_sheets('Note 1', replace(public.tfai_letter_fill(public.tfai_letter_body(p_company, 'NOTE_1'), v || jsonb_build_object('basis', v_basis)), '{table}', ''), NULL) -> 0) || '{"page": true}'),
    '[{"figure": "Balance sheet", "sources": "Trial balance of the last day of the year with the entries of the CPA", "rule": "Accounts grouped by their CRA code; retained earnings are the opening balance, the net income and the dividends"},
      {"figure": "Income and retained earnings", "sources": "The same trial balance", "rule": "Income less expenses by account name; the net income is the one of Schedule 125 and of the first line of Schedule 1"}, {"figure": "Year before", "sources": "Trial balance of the last day of the year before with its entries", "rule": "The same groups"}]'::jsonb);
END
$fn$;

-- the accounts of the shareholders with every movement of the year. A minus sign means that the company owes the shareholder
CREATE FUNCTION public.tfai_paper_shareholder(p_company uuid, per public.tfai_fiscal_period, x jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  a jsonb;
  v_open jsonb;
  v_start bigint;
  v_moved bigint;
  v_debit bigint;
  v_credit bigint;
  v_rows jsonb := '[]'::jsonb;
  v_part jsonb;
  v_notes text[] := ARRAY['A debit raises what the shareholder owes to the company, a credit raises what the company owes. A balance with a minus sign is owed to the shareholder.'];
BEGIN
  FOR a IN SELECT r FROM jsonb_array_elements(x -> 'accounts') WITH ORDINALITY z (r, n) WHERE r -> 'cover' ? 'SHAREHOLDER_ADVANCES' ORDER BY n LOOP
    SELECT coalesce(sum(b.debit), 0), coalesce(sum(b.credit), 0) INTO v_debit, v_credit FROM public.tfai_book_row(p_company, per.start_date, per.end_date) b WHERE public.tfai_book_account_key(p_company, b.account) = public.tfai_book_account_key(p_company, a ->> 'account');
    v_moved := v_debit - v_credit;
    v_open := public.tfai_register_ledger(p_company, a ->> 'account', per.start_date - 1);
    IF v_open ->> 'day' = (per.start_date - 1)::text THEN v_start := (v_open ->> 'balance')::bigint;
    ELSIF a ->> 'last' IS NOT NULL THEN v_start := (a ->> 'last')::bigint;
    ELSE
      v_start := (a ->> 'balance')::bigint - v_moved;
      IF v_start <> 0 THEN v_notes := v_notes || ((a ->> 'name') || ': no balance of the day before the year is on file. The opening balance is the balance at the end less the movements.'); END IF;
    END IF;
    CONTINUE WHEN v_start = 0 AND v_debit = 0 AND v_credit = 0 AND (a ->> 'balance')::bigint = 0;
    IF v_start + v_moved <> (a ->> 'balance')::bigint THEN
      v_notes := v_notes || ((a ->> 'name') || ': the movements lead to ' || public.tfai_minor_decimal(v_start + v_moved, 'CAD') || ', the trial balance shows ' || public.tfai_minor_decimal((a ->> 'balance')::bigint, 'CAD') || '.');
    END IF;
    SELECT coalesce(jsonb_agg(jsonb_build_object('m', '', 'r', jsonb_build_array(q.day, q.text, nullif(q.debit, 0), nullif(q.credit, 0), v_start + q.run)) ORDER BY q.n), '[]'::jsonb) INTO v_part FROM (
      SELECT row_number() OVER w AS n, b.entry_date AS day, coalesce(b.description, '') AS text, b.debit, b.credit, (sum(b.debit - b.credit) OVER w)::bigint AS run FROM public.tfai_book_row(p_company, per.start_date, per.end_date) WITH ORDINALITY b
       WHERE public.tfai_book_account_key(p_company, b.account) = public.tfai_book_account_key(p_company, a ->> 'account') WINDOW w AS (ORDER BY b.entry_date, b.ordinality ROWS UNBOUNDED PRECEDING)) q;
    v_rows := v_rows || jsonb_build_array(jsonb_build_object('m', 'H', 'r', jsonb_build_array(NULL, concat_ws(' ', nullif(a ->> 'account', a ->> 'name'), a ->> 'name'), NULL, NULL, NULL)), jsonb_build_object('m', '', 'r', jsonb_build_array(per.start_date, 'Opening balance', NULL, NULL, v_start)))
      || v_part || jsonb_build_array(jsonb_build_object('m', 'S', 'r', jsonb_build_array(per.end_date, 'Closing balance', v_debit, v_credit, v_start + v_moved)));
  END LOOP;
  IF v_rows = '[]'::jsonb THEN RETURN NULL; END IF;
  RETURN public.tfai_paper_doc(per, x, 'SHAREHOLDER_ADVANCES', NULL, v_notes, jsonb_build_array(public.tfai_marked_sheet('Shareholder advances', 'Date:DATE|Description:TEXT|Debit:MONEY|Credit:MONEY|Balance:MONEY', v_rows)),
    '[{"figure": "Movements", "sources": "General ledger of the year and the entries of the CPA that it does not hold yet", "rule": "Every row on the accounts of the shareholders, in the order of the days"}, {"figure": "Opening balance", "sources": "Ledger balance of the day before the year, or the trial balance of the year before", "rule": "Taken over, not worked out, unless a note says so"}]'::jsonb);
END
$fn$;

-- 12.9: no day and no amount of a letter is typed by hand; each comes from the calculation of the tax, the return, the calendar or the register
CREATE FUNCTION public.tfai_paper_letter(p_company uuid, per public.tfai_fiscal_period, x jsonb, p_code text) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v jsonb := public.tfai_letter_values(per, x);
  h jsonb := x -> 'hst_next';
  i jsonb;
  n jsonb;
  t jsonb;
  v_every text;
  v_trace jsonb := '[{"figure": "Name, numbers and address", "sources": "Accepted settings of the company", "rule": "Taken over as they are"}]'::jsonb;
BEGIN
  IF p_code = 'LETTER_T2' THEN
    IF x ->> 'state' <> 'CALCULATED' THEN RETURN NULL; END IF;
    SELECT jsonb_agg(jsonb_build_object('m', CASE WHEN q.code = 'B' THEN 'T' ELSE '' END, 'r', jsonb_build_array(q.label, q.amount)) ORDER BY q.n) INTO t FROM (
      SELECT z.n, s ->> 'code' AS code, CASE s ->> 'code' WHEN '770' THEN 'Total tax of the year, federal and Ontario' WHEN '784' THEN 'Less dividend refund' WHEN '840' THEN 'Less instalments and payments on record'
               ELSE CASE WHEN (s ->> 'amount')::bigint < 0 THEN 'Refund' ELSE 'Balance to pay' END END AS label, CASE WHEN s ->> 'code' = 'B' THEN abs((s ->> 'amount')::bigint) ELSE (s ->> 'amount')::bigint END AS amount
        FROM jsonb_array_elements(x -> 'steps') WITH ORDINALITY z (s, n) WHERE s ->> 'code' IN ('770', '784', '840', 'B')) q;
    v := v || jsonb_build_object('balance', (SELECT public.tfai_letter_money((s ->> 'amount')::bigint) FROM jsonb_array_elements(x -> 'steps') s WHERE s ->> 'code' = 'B'));
    RETURN public.tfai_letter_doc(x, p_code, public.tfai_letter_sheets('Letter', public.tfai_letter_fill(public.tfai_letter_body(p_company, 'T2_FILING'), v), public.tfai_marked_sheet('Amounts', 'What:TEXT|Amount:MONEY', t)),
      v_trace || '[{"figure": "Amounts", "sources": "T2 draft of the year, lines 770, 784 and 840", "rule": "Tax less dividend refund less instalments"}, {"figure": "Days", "sources": "Calendar of the company", "rule": "CRA, T2 guide T4012: return six months, balance of tax two or three months after the end of the tax year"}]'::jsonb);
  ELSIF p_code = 'LETTER_TAX_INSTALMENTS' THEN
    i := public.tfai_tax_instalments(p_company, per, x);
    n := i -> 'next';
    v_every := CASE WHEN i ->> 'quarterly' = 'YES' THEN 'QUARTERLY' ELSE 'MONTHLY' END;
    IF n ->> 'required' = 'YES' THEN
      SELECT jsonb_agg(jsonb_build_array(r -> 'no', r -> 'day', r -> 'two') ORDER BY (r ->> 'no')::int) INTO t FROM jsonb_array_elements(n -> 'rows') r WHERE r ->> 'every' = v_every;
      t := public.tfai_cost_sheet('Instalments', 'No.:INT|Due:DATE|Amount:MONEY+', t);
    END IF;
    v := v || jsonb_build_object('finding', CASE n ->> 'required' WHEN 'YES' THEN 'The company pays instalments. ' || (n ->> 'why') || ' The amounts below rest on the tax of the year ended ' || public.tfai_letter_day(per.end_date) || '. '
        || CASE i ->> 'quarterly' WHEN 'YES' THEN 'The company meets the conditions for quarterly payments.' WHEN 'NO' THEN 'The payments are due every month.' ELSE 'The payments are shown by month. Quarterly payments are possible when every condition for them is confirmed.' END
      WHEN 'NO' THEN 'No instalments are required. ' || (n ->> 'why') ELSE 'It is not known whether instalments are required. ' || coalesce(n ->> 'why', '') END);
    RETURN public.tfai_letter_doc(x, p_code, public.tfai_letter_sheets('Letter', public.tfai_letter_fill(public.tfai_letter_body(p_company, 'TAX_INSTALMENTS'), v), t),
      v_trace || '[{"figure": "Instalments", "sources": "T2 draft of the year", "rule": "CRA, T2 instalment guide T7B-CORP: the tax of the year before in equal parts, above 3,000 of federal or provincial tax"}]'::jsonb);
  ELSIF p_code IN ('HST_INSTALMENT_INSTRUCTIONS', 'LETTER_HST_INSTALMENTS') THEN
    IF h ->> 'state' <> 'REQUIRED' THEN RETURN NULL; END IF;
    v := v || jsonb_build_object('net_tax', public.tfai_letter_money((h ->> 'net_tax')::bigint), 'basis_end', public.tfai_letter_day((h ->> 'before')::date), 'yearly', public.tfai_letter_money((h ->> 'yearly')::bigint), 'part', public.tfai_letter_money((h #>> '{dates,0,amount}')::bigint));
    IF p_code = 'HST_INSTALMENT_INSTRUCTIONS' THEN
      SELECT jsonb_agg(jsonb_build_array(d -> 'quarter_end', d -> 'due', d -> 'amount') ORDER BY o) INTO t FROM jsonb_array_elements(h -> 'dates') WITH ORDINALITY z (d, o);
      t := public.tfai_cost_sheet('Payments', 'Quarter ended:DATE|Due:DATE|Amount:MONEY+', t);
    END IF;
    RETURN public.tfai_letter_doc(x, p_code, public.tfai_letter_sheets('Letter', public.tfai_letter_fill(public.tfai_letter_body(p_company, CASE p_code WHEN 'LETTER_HST_INSTALMENTS' THEN 'HST_INSTALMENTS' ELSE 'HST_INSTRUCTIONS' END), v), t),
      v_trace || jsonb_build_array(jsonb_build_object('figure', 'Instalments', 'sources', CASE h ->> 'basis' WHEN 'DRAFT' THEN 'Net tax of the draft of the return' ELSE 'Net tax of the return on record' END || ' for the period to ' || (h ->> 'before'),
        'rule', 'CRA, RC4022: an annual filer with net tax of 3,000 or more pays one quarter of it within one month after each fiscal quarter')));
  ELSIF p_code = 'LETTER_HST_PAYMENT' THEN
    SELECT jsonb_agg(jsonb_build_array(q.from_date, q.to_date, q.l -> '109', q.l -> '110', (q.l ->> '115')::bigint - (q.l ->> '114')::bigint, q.due) ORDER BY q.to_date) INTO t
      FROM (SELECT g.from_date, g.to_date, g.due, public.tfai_gst_compute(p_company, g.from_date, g.to_date, NULL) -> 'lines' AS l FROM public.tfai_gst_periods(p_company) g WHERE g.fiscal_id = per.id OFFSET 0) q;
    IF t IS NULL THEN RETURN NULL; END IF;
    RETURN public.tfai_letter_doc(x, p_code, public.tfai_letter_sheets('Letter', public.tfai_letter_fill(public.tfai_letter_body(p_company, 'HST_PAYMENT'), v), public.tfai_cost_sheet('Amounts', 'From:DATE|To:DATE|Net tax:MONEY|Instalments:MONEY|To pay:MONEY|Due:DATE', t)),
      v_trace || '[{"figure": "Amounts", "sources": "Working copy of the GST/HST return, lines 109, 110, 114 and 115", "rule": "Net tax less instalments"}, {"figure": "Due", "sources": "Reporting periods of the settings", "rule": "CRA, RC4022: one month after the period, three months for an annual filer"}]'::jsonb);
  ELSIF p_code = 'ENGAGEMENT_LETTERS' THEN
    t := (public.tfai_letter_sheets('Representation letter', replace(public.tfai_letter_fill(public.tfai_letter_body(p_company, 'REPRESENTATION'), v), '{table}', ''), NULL) -> 0) || '{"page": true}';
    RETURN public.tfai_letter_doc(x, p_code, jsonb_build_array(public.tfai_letter_sheets('Engagement letter', replace(public.tfai_letter_fill(public.tfai_letter_body(p_company, 'ENGAGEMENT'), v), '{table}', ''), NULL) -> 0, t), v_trace);
  ELSIF p_code = 'COURTESY_LETTER' THEN
    SELECT coalesce(jsonb_agg(jsonb_build_array(e.content ->> 'recipient', e.content -> 'declared', e.content -> 'paid', coalesce(e.content ->> 'shares', ''), e.content -> 'amount', CASE e.content ->> 'designation' WHEN 'ELIGIBLE' THEN 'Eligible' WHEN 'NOT_ELIGIBLE' THEN 'Not eligible' ELSE 'Open' END)
             ORDER BY e.content ->> 'declared', e.id), '[]'::jsonb) INTO t FROM public.tfai_register_now(p_company, 'DIVIDEND') e WHERE (e.content ->> 'declared')::date BETWEEN per.start_date AND per.end_date;
    IF t = '[]'::jsonb THEN t := '[["No dividend on record", null, null, "", null, ""]]'::jsonb; END IF;
    RETURN public.tfai_letter_doc(x, p_code, public.tfai_letter_sheets('Letter', public.tfai_letter_fill(public.tfai_letter_body(p_company, 'COURTESY'), v), public.tfai_cost_sheet('Dividends', 'Shareholder:TEXT|Declared:DATE|Paid:DATE|Class of shares:TEXT|Amount:MONEY+|Designation:TEXT', t)),
      v_trace || '[{"figure": "Dividends", "sources": "Register of dividends", "rule": "Declared in the fiscal year"}]'::jsonb);
  END IF;
  RETURN NULL;
END
$fn$;

-- all lines of the return, one sheet for each reporting period of the year, with an empty place for the signature
CREATE FUNCTION public.tfai_paper_gst(p_company uuid, per public.tfai_fiscal_period, x jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_sheets jsonb;
  v_notes text[];
BEGIN
  SELECT jsonb_agg(public.tfai_marked_sheet('Period to ' || q.to_date, 'Line:TEXT|What it is:TEXT|Amount:MONEY', jsonb_build_array(jsonb_build_object('m', '', 'r', jsonb_build_array('', 'Reporting period from ' || q.from_date || ' to ' || q.to_date || ', due ' || q.due, NULL)))
        || (SELECT jsonb_agg(jsonb_build_object('m', CASE WHEN k IN ('105', '108') THEN 'S' WHEN k IN ('109', '114', '115') THEN 'T' ELSE '' END, 'r', jsonb_build_array(k, public.tfai_gst_line_text(k), q.r -> 'lines' -> k)) ORDER BY k) FROM unnest('{101,103,104,105,106,107,108,109,110,114,115}'::text[]) k))
        || CASE WHEN q.n > 1 THEN '{"page": true}'::jsonb ELSE '{}'::jsonb END ORDER BY q.to_date),
      ARRAY['GST/HST account ' || coalesce(x #>> '{gst,number}', '________________') || '. ' || CASE WHEN bool_or(q.r ->> 'method' = 'QUICK') THEN 'Quick Method: line 103 is the remittance rate times the sales with GST/HST.' ELSE 'Regular method.' END]
        || coalesce(array_agg('A return for the period to ' || q.to_date || ' is on record with net tax of ' || public.tfai_minor_decimal(q.filed, 'CAD') || '.' ORDER BY q.to_date) FILTER (WHERE q.filed IS NOT NULL), '{}'::text[])
    INTO v_sheets, v_notes
    FROM (SELECT row_number() OVER (ORDER BY g.to_date) AS n, g.*, public.tfai_gst_compute(p_company, g.from_date, g.to_date, NULL) AS r, (SELECT f.amount_minor FROM public.tfai_gst_filed(p_company) f WHERE f.to_date = g.to_date LIMIT 1) AS filed
            FROM public.tfai_gst_periods(p_company) g WHERE g.fiscal_id = per.id OFFSET 0) q;
  IF v_sheets IS NULL THEN RETURN NULL; END IF;
  RETURN public.tfai_paper_doc(per, x, 'GST_WORKING_COPY', NULL, v_notes, v_sheets || jsonb_build_array(jsonb_build_object('name', 'Signature', 'columns', '[{"title": "Text", "type": "TEXT"}]'::jsonb, 'text', true, 'marks', '["", "", "", ""]'::jsonb,
      'rows', '[["I have read this working copy. The figures agree with the records of the company."], ["Name and title: ____________________________"], ["Signature: ____________________________"], ["Date: ____________________________"]]'::jsonb)),
    '[{"figure": "Lines 101 and 103", "sources": "The confirmed invoices issued in the period", "rule": "CRA, RC4022 General Information for GST/HST Registrants, or RC4058 for the Quick Method"}, {"figure": "Line 106", "sources": "The confirmed bills of the period and of earlier periods not claimed yet", "rule": "Input Tax Credit Information (GST/HST) Regulations"},
      {"figure": "Lines 104, 107 and 110", "sources": "What is recorded for the period", "rule": "As recorded"}]'::jsonb);
END
$fn$;

CREATE FUNCTION public.tfai_rec_word(p text) RETURNS text
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE p WHEN 'BANK' THEN 'Bank and card' WHEN 'BALANCE' THEN 'Balance' WHEN 'INVOICES' THEN 'Invoices' WHEN 'COSTS' THEN 'Costs without an invoice' WHEN 'PAYROLL' THEN 'Payroll' WHEN 'GST' THEN 'GST/HST' WHEN 'CRA' THEN 'CRA account' WHEN 'FILES' THEN 'Files' WHEN 'MAILBOX' THEN 'Mailbox'
    WHEN 'DOCUMENTS_ONLY' THEN 'In the documents, not in the ledger' WHEN 'LEDGER_ONLY' THEN 'In the ledger, no document' WHEN 'DIFFERS' THEN 'Amount or date differs' WHEN 'TWICE' THEN 'Booked twice' WHEN 'OTHER_RATE' THEN 'Other exchange rate' WHEN 'MAILBOX_ONLY' THEN 'Only in the mailbox'
    WHEN 'WAITING' THEN 'Waiting' WHEN 'EXPLAINED' THEN 'Explained' ELSE p END
$fn$;

-- a further paper: the accounts it covers against last year, every entry of the year on them, their reconciliation and the figures of the registers that belong to them.
-- A free paper has its accounts and its question from the list. Its figures come from the ledger like all others
CREATE FUNCTION public.tfai_paper_lead(p_company uuid, per public.tfai_fiscal_period, x jsonb, p_code text, p_free jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  c record;
  a jsonb;
  r public.tfai_rec_run;
  k record;
  s jsonb;
  sh jsonb;
  v_sheets jsonb := '[]'::jsonb;
  v_rows jsonb;
  v_notes text[] := '{}';
  v_trace jsonb := '[{"figure": "Accounts", "sources": "Trial balance of the last day of the year with the entries of the CPA", "rule": "Debit less credit"}, {"figure": "Entries", "sources": "General ledger of the year", "rule": "Every row on these accounts"}]'::jsonb;
  v_name text;
  v_no int;
BEGIN
  SELECT * INTO c FROM public.tfai_paper_catalogue() q WHERE q.code = p_code;
  SELECT coalesce(jsonb_agg(z.v ORDER BY z.n), '[]'::jsonb) INTO a FROM jsonb_array_elements(x -> 'accounts') WITH ORDINALITY z (v, n)
   WHERE (z.v ->> 'balance' <> '0' OR coalesce(z.v ->> 'last', '0') <> '0' OR z.v ->> 'debit' <> z.v ->> 'credit' OR z.v ->> 'adjusted' <> '0')
     AND CASE WHEN p_code = 'FREE_PAPER' THEN EXISTS (SELECT 1 FROM jsonb_array_elements_text(p_free -> 'accounts') f (v) WHERE lower(f.v) IN (lower(z.v ->> 'account'), lower(z.v ->> 'name'))) ELSE z.v -> 'cover' ? p_code END;
  IF p_code = 'FREE_PAPER' THEN
    v_sheets := v_sheets || jsonb_build_array(jsonb_build_object('name', 'Question', 'columns', '[{"title": "Text", "type": "TEXT"}]'::jsonb, 'text', true, 'marks', '[""]'::jsonb, 'rows', jsonb_build_array(jsonb_build_array(p_free ->> 'question'))));
  END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('m', '', 'r', jsonb_build_array(z.v -> 'account', z.v -> 'name', z.v -> 'last', (z.v ->> 'debit')::bigint - (z.v ->> 'credit')::bigint, z.v -> 'adjusted', z.v -> 'balance', (z.v ->> 'balance')::bigint - (z.v ->> 'last')::bigint)) ORDER BY z.n), '[]'::jsonb)
      || coalesce((SELECT jsonb_build_array(jsonb_build_object('m', 'T', 'r', jsonb_build_array('', 'Total', sum((y ->> 'last')::bigint)::bigint, sum((y ->> 'debit')::bigint - (y ->> 'credit')::bigint)::bigint, sum((y ->> 'adjusted')::bigint)::bigint, sum((y ->> 'balance')::bigint)::bigint, (sum((y ->> 'balance')::bigint) - sum((y ->> 'last')::bigint))::bigint)))
                     FROM jsonb_array_elements(a) y HAVING count(*) > 0), '[]'::jsonb) INTO v_rows FROM jsonb_array_elements(a) WITH ORDINALITY z (v, n);
  v_sheets := v_sheets || jsonb_build_array(public.tfai_marked_sheet('Accounts', 'Account:TEXT|Name:TEXT|Last year:MONEY|This year before adjustments:MONEY|Adjustments:MONEY|This year:MONEY|Change:MONEY', v_rows));
  IF NOT (x ->> 'last_year')::boolean THEN v_notes := v_notes || 'No trial balance of the last day of the year before is on file, so its figures stay empty.'::text; END IF;
  SELECT count(*), coalesce(jsonb_agg(jsonb_build_array(b.account, b.entry_date, coalesce(b.description, ''), coalesce(b.party, ''), nullif(b.debit, 0), nullif(b.credit, 0), CASE b.origin WHEN 'CPA' THEN 'Entry of the CPA, not in the ledger' ELSE 'Ledger' END)
           ORDER BY public.tfai_book_account_key(p_company, b.account), b.entry_date, b.ordinality) FILTER (WHERE b.ordinality IS NOT NULL), '[]'::jsonb) INTO v_no, v_rows
    FROM public.tfai_book_row(p_company, per.start_date, per.end_date) WITH ORDINALITY b WHERE public.tfai_book_account_key(p_company, b.account) IN (SELECT public.tfai_book_account_key(p_company, y ->> 'account') FROM jsonb_array_elements(a) y);
  IF v_no > 15000 THEN v_notes := v_notes || ('The ' || v_no || ' entries of these accounts are too many for one paper. They stand in the paper General ledger of the year.');
  ELSE v_sheets := v_sheets || jsonb_build_array(public.tfai_cost_sheet('Entries', 'Account:TEXT|Date:DATE|Description:TEXT|Party:TEXT|Debit:MONEY+|Credit:MONEY+|From:TEXT', v_rows)); END IF;
  IF cardinality(c.sources) > 0 THEN
    r := public.tfai_rec_latest(p_company, per.id);
    IF r.id IS NOT NULL THEN
      SELECT coalesce(jsonb_agg(jsonb_build_array(i ->> 'source', i ->> 'group', i -> 'day', coalesce(i ->> 'text', ''), i -> 'amount', i -> 'ledger', i -> 'difference', CASE i ->> 'state' WHEN 'OPEN' THEN 'Open' WHEN 'PROPOSED' THEN 'Open' ELSE 'Explained' END,
               concat_ws('; ', CASE WHEN i ? 'adjusted' THEN 'Ledger amount with entries of the CPA of ' || public.tfai_minor_decimal((i ->> 'adjusted')::bigint, r.result ->> 'currency') END, nullif(i #>> '{said,reason}', ''))) ORDER BY n), '[]'::jsonb) INTO v_rows
        FROM (SELECT z.i, z.n FROM jsonb_array_elements(public.tfai_rec_state(p_company, per.id, r.result -> 'items')) WITH ORDINALITY z (i, n) WHERE z.i ->> 'source' = ANY (c.sources) ORDER BY z.n LIMIT 5000) q;
      v_sheets := v_sheets || jsonb_build_array(public.tfai_cost_sheet('Reconciliation', 'Records:TEXT|Kind:TEXT|Date:DATE|Text:TEXT|Records amount:MONEY|Ledger amount:MONEY|Difference:MONEY|State:TEXT|Explanation:TEXT',
        (SELECT coalesce(jsonb_agg(jsonb_build_array(public.tfai_rec_word(y ->> 0), public.tfai_rec_word(y ->> 1)) || (y - 0 - 0) ORDER BY n), '[]'::jsonb) FROM jsonb_array_elements(v_rows) WITH ORDINALITY z (y, n))));
      v_trace := v_trace || '[{"figure": "Reconciliation", "sources": "The newest reconciliation of the fiscal year", "rule": "Records against ledger; what agrees is counted and not listed"}]'::jsonb;
      IF v_rows = '[]'::jsonb THEN v_notes := v_notes || 'The reconciliation of the year found no difference for these accounts.'::text; END IF;
    END IF;
  END IF;
  FOR k IN SELECT o.report, o.fn FROM unnest(c.reports) WITH ORDINALITY u (v, n) JOIN public.tfai_output_kinds() o ON o.report = u.v ORDER BY u.n LOOP
    EXECUTE format('SELECT public.%I($1, $2, $3)', k.fn) INTO s USING p_company, public.tfai_fiscal_year_no(per), per;
    CONTINUE WHEN s IS NULL;
    FOR sh IN SELECT e FROM jsonb_array_elements(s -> 'sheets') WITH ORDINALITY z (e, n) ORDER BY n LOOP
      EXIT WHEN jsonb_array_length(v_sheets) = 20;
      CONTINUE WHEN sh -> 'rows' = '[]'::jsonb;
      v_name := left(sh ->> 'name', 31); v_no := 1;
      WHILE EXISTS (SELECT 1 FROM jsonb_array_elements(v_sheets) e WHERE lower(e ->> 'name') = lower(v_name)) LOOP v_no := v_no + 1; v_name := left(sh ->> 'name', 28) || ' ' || v_no; END LOOP;
      v_sheets := v_sheets || jsonb_build_array(sh || jsonb_build_object('name', v_name));
    END LOOP;
    v_trace := v_trace || (s -> 'trace');
  END LOOP;
  IF a = '[]'::jsonb AND jsonb_array_length(v_sheets) <= (CASE WHEN p_code = 'FREE_PAPER' THEN 3 ELSE 2 END) THEN RETURN NULL; END IF;
  RETURN public.tfai_paper_doc(per, x, p_code, p_free ->> 'title', v_notes, v_sheets, v_trace);
END
$fn$;

-- What stops one paper: the points of the year, a year that is not supported, a tax that is not worked out. A question of the T2 draft does not stop the
-- draft (12.10): its lines stay empty and the question is listed. The engagement letters and the courtesy letter need no figure of the ledger
CREATE FUNCTION public.tfai_paper_waits(x jsonb, p_code text) RETURNS jsonb
LANGUAGE sql IMMUTABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
  SELECT CASE WHEN p_code IN ('ENGAGEMENT_LETTERS', 'COURTESY_LETTER') THEN '[]'::jsonb
    ELSE (x -> 'gate') || CASE WHEN p_code NOT IN ('T2_RETURN', 'LETTER_T2', 'LETTER_TAX_INSTALMENTS') THEN '[]'::jsonb WHEN x -> 'unsupported' @> '[{"code": "DAYS_OUTSIDE"}]' THEN '[{"code": "TAX_YEAR_UNSUPPORTED", "count": 1}]'::jsonb
      WHEN p_code <> 'T2_RETURN' AND x ->> 'state' <> 'CALCULATED' AND x -> 'gate' = '[]'::jsonb THEN jsonb_build_array(jsonb_build_object('code', 'TAX_NOT_CALCULATED', 'count', greatest(jsonb_array_length(x -> 'missing') + jsonb_array_length(x -> 'unsupported'), 1))) ELSE '[]'::jsonb END END
$fn$;

CREATE FUNCTION public.tfai_paper_spec(p_company uuid, per public.tfai_fiscal_period, x jsonb, p_code text, p_item jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE
SET search_path = pg_catalog, pg_temp
AS $fn$
BEGIN
  RETURN CASE p_code WHEN 'FINANCIAL_STATEMENTS' THEN public.tfai_paper_statements(p_company, per, x) WHEN 'ADJUSTED_TRIAL_BALANCE' THEN public.tfai_paper_trial(p_company, per, x) WHEN 'SHAREHOLDER_ADVANCES' THEN public.tfai_paper_shareholder(p_company, per, x)
    WHEN 'T2_RETURN' THEN public.tfai_paper_t2(p_company, per, x) WHEN 'GST_WORKING_COPY' THEN public.tfai_paper_gst(p_company, per, x) WHEN 'FREE_PAPER' THEN public.tfai_paper_lead(p_company, per, x, p_code, p_item)
    ELSE CASE WHEN p_code LIKE 'PAPER\_%' THEN public.tfai_paper_lead(p_company, per, x, p_code, NULL) ELSE public.tfai_paper_letter(p_company, per, x, p_code) END END;
END
$fn$;

-- One paper of the list. The same figures give the paper that exists, others a new version (12.7); the earlier ones stay where they are
CREATE FUNCTION public.tfai_paper_order(p_company uuid, p_user bigint, per public.tfai_fiscal_period, x jsonb, p_item jsonb) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  v_report text := CASE WHEN p_item ->> 'kind' = 'FREE' THEN 'FREE_PAPER' ELSE p_item ->> 'code' END;
  v_variant text := CASE WHEN p_item ->> 'kind' = 'FREE' THEN p_item ->> 'title' ELSE '' END;
  v_out jsonb := jsonb_build_object('code', p_item -> 'code', 'title', p_item -> 'title');
  w jsonb := public.tfai_paper_waits(x, v_report);
  s jsonb;
  o public.tfai_output;
  v_before uuid;
  v_sha text;
BEGIN
  IF w <> '[]'::jsonb THEN RETURN v_out || jsonb_build_object('state', 'WAITS', 'waits', w); END IF;
  s := public.tfai_paper_spec(p_company, per, x, v_report, p_item);
  IF s IS NULL THEN RETURN v_out || '{"state": "NOT_APPLICABLE"}'::jsonb; END IF;
  SELECT z.id, z.spec_sha256 INTO v_before, v_sha FROM public.tfai_output z WHERE z.company_id = p_company AND z.report = v_report AND z.period_id = per.id AND z.variant = v_variant AND z.state IN ('REQUESTED', 'WRITTEN') ORDER BY z.version_no DESC LIMIT 1;
  o := public.tfai_output_order(p_company, p_user, v_report, public.tfai_fiscal_year_no(per), v_variant, s, per.id);
  RETURN v_out || jsonb_build_object('state', CASE WHEN o.id = v_before AND o.spec_sha256 = v_sha THEN 'UNCHANGED' ELSE 'ORDERED' END, 'output_id', o.id, 'name', o.name, 'version', o.version_no);
END
$fn$;

-- the papers of the list for the package of the CPA. A closed year gives what was made before it was closed
CREATE FUNCTION public.tfai_paper_package(p_company uuid, p_user bigint, per public.tfai_fiscal_period) RETURNS jsonb
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $fn$
DECLARE
  x jsonb := public.tfai_paper_base(p_company, per);
  v_closed boolean := public.tfai_year_locked(p_company, per.end_date) IS NOT NULL;
  i jsonb;
  r jsonb;
  o record;
  v_out jsonb := '[]'::jsonb;
BEGIN
  FOR i IN SELECT v FROM jsonb_array_elements(public.tfai_paper_list(p_company, per, x)) WITH ORDINALITY z (v, n) WHERE v ->> 'state' IN ('NEEDED', 'ADDITIONAL') ORDER BY n LOOP
    IF v_closed THEN
      SELECT z.id, z.name INTO o FROM public.tfai_output z WHERE z.company_id = p_company AND z.period_id = per.id AND z.state IN ('REQUESTED', 'WRITTEN') AND z.report = CASE WHEN i ->> 'kind' = 'FREE' THEN 'FREE_PAPER' ELSE i ->> 'code' END
         AND z.variant = CASE WHEN i ->> 'kind' = 'FREE' THEN i ->> 'title' ELSE '' END ORDER BY z.version_no DESC LIMIT 1;
      r := CASE WHEN o.id IS NULL THEN '{"state": "NOT_PREPARED"}'::jsonb ELSE jsonb_build_object('output_id', o.id, 'name', o.name) END;
    ELSE
      BEGIN
        r := public.tfai_paper_order(p_company, p_user, per, x, i);
      EXCEPTION WHEN SQLSTATE 'TFA01' THEN r := jsonb_build_object('state', SQLERRM);
      END;
    END IF;
    v_out := v_out || jsonb_build_array(jsonb_build_object('part', 'A Papers', 'report', CASE WHEN i ->> 'kind' = 'FREE' THEN 'FREE_PAPER' ELSE i ->> 'code' END, 'title', coalesce(r ->> 'name', concat_ws(' ', i ->> 'number', i ->> 'title', per.year_name)))
      || CASE WHEN r ? 'output_id' THEN jsonb_build_object('output_id', r -> 'output_id') ELSE jsonb_build_object('reason', CASE r ->> 'state' WHEN 'NOT_APPLICABLE' THEN 'NO_DATA' WHEN 'WAITS' THEN 'PAPER_WAITS' ELSE r ->> 'state' END) END);
  END LOOP;
  RETURN v_out;
END
$fn$;

RESET ROLE;
REVOKE CREATE ON SCHEMA public FROM tfai_svc;
