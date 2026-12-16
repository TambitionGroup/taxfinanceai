# TaxFinanceAI — WP-01 field rule verification (F-013, F-020, F-022, F-053)

| Field | Value |
|---|---|
| Document | TFAI-WP01-RULE-VER-001, revision 0.1 (2026-12-16) |
| Prepared by | Claude (builder). Builder evidence only; not independently verified |
| Purpose | FSD 1.0 FU-27 and the WP-01 plan §3 (D.4): the rules F-013, F-020 and F-022 are read from the issuer's primary source before they are coded, and the tax-year length used by F-053 is read from the Act. A part that no primary source states is not coded |
| Rule file | `tools/field_rules.py` (generator) → `proposals/rules/tfai_field_rules.json`, `worker/src/field_rules.js`, `proposals/sql/wp01_field_rules_data.sql`. Each verified rule carries a `verification` text that points to a section of this document |
| Retrieval | Every source below was retrieved on 2026-12-16 (UTC). Quotations are verbatim |

Status words: **Verified** means the coded part is stated by the source quoted; **Not coded** means a commonly assumed rule that the source does not state, so the product does not enforce it.

## §1 F-013 Business number (BN9)

| Item | Result |
|---|---|
| Coded | `^[0-9]{9}$`: exactly nine digits; unique per installation (BN9); stored in full in its declared field (NFR-020) |
| Not coded | A check digit and any rule on the first digit |

Sources:

1. Canada Revenue Agency, *Business number and CRA program accounts*, <https://www.canada.ca/en/revenue-agency/services/tax/businesses/topics/business-registration/business-number-program-account.html> (page date modified 2026-12-02): "When you register your business, you get a unique 9-digit business number (BN) that identifies your business." and "a program identifier and reference number are added to your existing BN." The page states no check digit and no first-digit rule.
2. Government of Ontario, *GO-ITS 59 Business Number Standard*, version 1.1, <https://www.ontario.ca/files/2025-08/go-its-59-business-number-standard-version-1-1.pdf> (last review date 2015-09-30): "Business Number includes a nine digit registration number and a six character account identifier." and "The account identifier uses two letters to identify a program and four digits". The standard gives no check-digit algorithm or validation rule for the nine digits.

Conclusion: the nine-digit form is verified. No primary source read here publishes a check digit or a first-digit rule, so neither is coded; a nine-digit value that is not a real BN is accepted by the format check (the uniqueness check still applies). The program-account fields F-014 (RC), F-037 (RT) and F-042 (RP) follow source 2: two letters fixed by the field and four digits.

## §2 F-020 Postal code

| Item | Result |
|---|---|
| Coded | `^[ABCEGHJKLMNPRSTVXY][0-9][A-Z] [0-9][A-Z][0-9]$`: the form ANA NAN with one space, upper case; the 18 first letters; the first letter must match the province (F-019) by the mapping below |
| Not coded | The exclusion of D, F, I, O, Q, U (and of W, Z after the first position) in the third and fifth positions, as written in the PWA field rule table's "rejected input" column. No Canada Post source read here states it; positions 3 and 5 accept A–Z (recorded as the rule's `deviation`) |

Sources:

1. Canada Post, *Addressing Guidelines* (PDF, last updated 2021-06-14), <https://prd11.wsl.canadapost.ca/cpc/doc/en/support/addressing-guidelines.pdf>, section 6 "Postal codes": the postal code has the form "ANA NAN" where "A" is an alphabetic character and "N" is a numeric character; the first three characters (alpha-numeric-alpha) are the forward sortation area and the last three (numeric-alpha-numeric) the local delivery unit. The first-letter list has 18 entries: A Newfoundland and Labrador; B Nova Scotia; C Prince Edward Island; E New Brunswick; G Eastern Quebec; H Metropolitan Montréal; J Western Quebec; K Eastern Ontario; L Central Ontario; M Metropolitan Toronto; N Southwestern Ontario; P Northern Ontario; R Manitoba; S Saskatchewan; T Alberta; V British Columbia; X Northwest Territories and Nunavut; Y Yukon.
2. Canada Post, *Addressing guidelines – Important information*, <https://www.canadapost-postescanada.ca/cpc/en/support/articles/addressing-guidelines/important-information.page>: "Print the postal code in uppercase with the first three characters separated from the last three by one space. Don't use hyphens."

Neither source states that any letter is excluded in any position. The coded first-letter set and province mapping follow source 1; X maps to both NT and NU.

## §3 F-022 Contact phone

| Item | Result |
|---|---|
| Coded | `^[2-9][0-9]{2}[2-9][0-9]{6}$`: ten digits; the area code (NPA) and the central office code (NXX) start with 2 to 9 |
| Not coded | Lists of assigned area codes or N11 service codes (a valid-looking but unassigned number is accepted) |

Sources:

1. Canadian Numbering Administrator, *North American Numbering Plan*, <https://cnac.ca/npa_codes/na_numbering_plan.htm>: "they are in the format NXX-NXX-XXXX, where N is any digit 2-9 and X is any digit 0-9." The first three digits are the numbering plan area code and the next three the central office code.
2. Canadian Numbering Administrator, *Canadian Numbering Plan and Dialling Plan*, version 9.0 (updated 2022-04-25), <https://cnac.ca/canadian_dial_plan/Canadian_Numbering_and_Dialling_Plan.pdf>: "where N = digits 2 through 9, and X = any digit of 0 through 9"; section 6.3: "the 0XX and 1XX NPA and CO Codes are not NANP numbers".

Conclusion: verified as coded.

## §4 F-053 Period end date (tax-year length)

| Item | Result |
|---|---|
| Coded | A period's end date is after its start date and at most 371 days (53 weeks) after it (`max_days` 371) |
| Correction | The earlier citation ("CRA, Determining your corporation's tax year and T4012 chapter 1") is replaced by the Act. The T4012 page read below says the tax year is generally the fiscal period but its verbatim text read here does not state the 53-week limit |

Sources:

1. *Income Tax Act* (R.S.C., 1985, c. 1 (5th Supp.)), section 249.1, definition of fiscal period, Justice Laws Website, <https://laws-lois.justice.gc.ca/eng/acts/i-3.3/section-249.1.html> (Act current to 2026-03-17, last amended 2026-03-12): "but no fiscal period may end ... (a) in the case of a corporation, more than 53 weeks after the period began,".
2. Canada Revenue Agency, *T2 Corporation – Income Tax Guide – Before you start*, <https://www.canada.ca/en/revenue-agency/services/forms-publications/publications/t4012/t2-corporation-income-tax-guide-before-you-start.html> (page date 2026-05-28): "The tax year of a corporation is generally its fiscal period."

Conclusion: 53 weeks is 371 days; a period whose end falls more than 371 days after its start is refused. Shorter first and last periods (F-054 SHORT) and the rules for a change of fiscal period are not judged by this field check.

## §5 Limits

- The sources were read through a web fetch on 2026-12-16; a later change to a source is not tracked automatically. The rule file records the table hash, so a table or rule change shows up in the `--check` step of the build.
- This document verifies formats only. Whether a number is assigned to the company (a real BN, a working phone number) is not checked anywhere in R1a.
