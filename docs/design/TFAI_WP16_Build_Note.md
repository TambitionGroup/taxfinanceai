# WP-16 build note: 40-CPA-Worksheets, the T2 draft, the CPA package and the archive

| Field | Value |
|---|---|
| Packet | WP-16 (R1b, update 4): the requirements that `TFAI_R1B_Full_Acceptance_Criteria.csv` lists for WP-16 |
| Design | TFAI-FD-R1B2-001 section 8 (FU-73 to FU-79) |
| Authority | TFAI-DEC-R1B-002 (Owner, 2026-12-24): D-13 terms, synthetic data only, no production change, deployment or cost |
| Branch | `feat/wp-16-cpa-package`, stacked on `feat/wp-15-corp-reports` (schema head 56) |
| Status | Implemented, builder-tested. Not independently verified, not deployed |

## 1. What was built

- **Database**, migration banking 0043, schema head 57: `banking/sql/cpa_base.sql` (one table of package orders, six kinds of register entries, the words of the papers), `cpa_run.sql` (rates with their source, capital cost allowance, the tax calculation, which schedules apply, slips, returns, instalments, comparison, the steps of a package), `cpa_out.sql` (the papers and the changes of earlier functions) and `cpa_reverse.sql`. The table has forced RLS, is written only by definer functions, is classed for the backup and is cleared for a company by the reset.
- **Two tools**: `cpa_package` and `tax_worksheets`. An order acts at once, from the web application and from an AI host, as `output_request` does: it writes papers into the user's own Google Drive and nothing else. The description of the tool tells the AI host to call it only on the word of the user.
- **Papers** in 40-CPA-Worksheets/YYYY as XLSX and PDF, the trial balance and the general ledger also as CSV; an index with the reason of every absent paper; ZIP files of the papers and of the source documents. The archive of a finished year is a ZIP in 90-Archive/YYYY.
- **Worker**: the page CPA (`worker/src/cpa_view.js`) and six more kinds on the page Registers, in English and Chinese.
- **Agent** (K4): `agent/k4/desk.js` changed. It writes CSV files, and it builds a ZIP from files it reads by their ids and compares with their SHA-256. An upgrade to head 57 needs the database, the Worker and this script.

## 2. Design choices

1. Without the answers of the CPA no figure of tax is shown. The page and the papers name each missing answer.
2. A rate is a row with its first and last day, its source and the day it was read. A tax year outside the list gets worksheets and no tax.
3. An estimate is shown and never used in a calculation.
4. The step from papers to index to ZIP happens in the database when the agent asks for work, so an interrupted run goes on by itself. An order and a step take the same lock before the row of the package.
5. A package is never called complete while a paper that every year needs is missing.
6. Files of 26-Timesheet-Payroll and the private employee list are listed, never packed.
7. The fields of the pages are F-313 to F-354 of the companion table `docs/design/TFAI_R1B_Field_Rule_Table.csv`.

## 3. Known limits

1. The calculation covers a corporation with all establishments in Ontario, for tax years that begin on or after 2022-04-07 and end by 2027-12-31. It covers no tax credits, no foreign income and no Ontario minimum tax; the draft says which schedules the system does not know.
2. The classes 13, 14, zero-emission vehicles and manufacturing equipment are left to the CPA.
3. The refundable tax of the year is not added to the RDTOH. The dividend refund rests on the confirmed balance at the start.
4. Donations above 75 percent of net income and losses above the income of the year are not used, and the paper says so. The higher donation limit for gifts of capital property and the periods for carrying losses are not worked out. The CPA states what is used.
5. The outcome of a GST/HST return in the register of returns is one per year. The page GST/HST has each period.
6. The system does not know whether a supplier or a recipient of dividends lives outside Canada. It asks.
7. When a file of a package is changed or taken away in Google Drive, the ZIP is refused with `E-PACKAGE-FILE`. The next order writes the papers of that package as new versions, because the refusal does not say which file differs. It does not write anew what belongs to another action: a timesheet, a payslip, a GST/HST return, or a report that only the archive holds. For these and for a source document the user puts the earlier content back in Google Drive, from the versions of the file or from the trash. Google Drive keeps old versions for a limited time only.
8. When a later package has fewer document ZIP files, the surplus files of the earlier one stay in the folder. The index names the files that count.
9. The time and memory that Google Apps Script needs for a ZIP of 40 MB were not measured on a real Google Drive. This is a step of the Owner after deployment.
10. A package is called complete although a paper that not every year needs failed to be written. The index names that paper with its reason, but the close checklist takes the package.
11. A class whose assets were all disposed of in earlier years still asks for its cost at the start when no year before was calculated.
12. A shareholder that is a corporation, entered with the relation SHAREHOLDER, gets a T5 draft with the recipient type of an individual. The relation RELATED_COMPANY gives the right one.
13. The ceiling for a class 10.1 vehicle acquired from 2027-01-01 is not in the list, because no official figure was found. The paper asks for it.
14. For instalments a short year before is compared with $3,000 as it stands, before it is counted up to 365 days. The higher threshold announced for tax years that begin after 2027 is not used.
15. When the CPA gives only a total for the tax of the next year, the instalments use the whole total, also where the system leaves a part out.
16. Without a trial balance the paper can say that a loss is above the income although the income is not known yet.

## 4. Builder evidence (2026-12-24, synthetic data, local PostgreSQL 17)

Builder evidence only, not independent testing. The continuous integration run of the pull request is the run of the whole suite in one piece at the pull request's head.

The whole suite ran at `b654f79`, before the corrections of the reviews, in three parallel parts: 1,932 passed, 3 failed, 3 skipped.

| Failed test | Reason | State |
|---|---|---|
| `test_ops_harness.py::test_coverage_declarations_match_the_collected_markers` | It compares the markers of the whole suite and cannot pass when the suite runs in parts | The continuous integration run has the suite in one piece |
| `test_wp01_settings.py::test_no_user_visible_text_mentions_roles_invitations_or_members` | The refusal code held the word MEMBER, which the page shows | The code is now `E-PACKAGE-FILE`. Passed |
| `test_wp01_cpa.py::test_no_k3_function_tool_view_or_web_code_reads_the_record` | An older test listed every tool whose name begins with `cpa` | The test names `cpa_package`, which does not read the authorization record. Passed |

After the corrections the tests they touch ran again: the two tests above with their files, the tests of WP-15 and WP-16 with their pages, the scope guard, the lock order and the agent (`test_wp12_k4.py`), 123 passed. Skipped: two tests need Docker, one needs the log of the database server.

## 5. Corrections after the review rounds

A review inside Claude by another model (not independent, not ChatGPT) read the packet at `b654f79`. It found eight points that give a wrong figure or a wrong statement. All eight were confirmed in the code and corrected, each with a test unless the point is text only.

| Point | Correction |
|---|---|
| The first year the system knows was taken as the first tax year. The question on passive income and the instalments were left out | The first tax year is the year of the incorporation (F-016). Without that day a year is not the first |
| Dividends without a slip, and a taxable gain covered by a capital loss, became active business income | Interest, all dividends and the taxable gain are taken out of the active income; a dividend that is not deducted is investment income |
| A CCA claim marked as an estimate was used | It is not used and stands as an open point |
| The build note said that an order of an AI host waits in Decisions | The note says what the code does |
| The list held a class 10.1 ceiling for 2027 without a source | Removed; the paper asks |
| Instalments tested the federal and the provincial tax against $3,000 only for the year before | Each part is tested in the year and in the year before; a part that is left out counts in none of the three bases |
| A loss or donation above the income was shown as used in full | Used up to the income (donations up to 75 percent of it); the paper names the rest |
| After `E-PACKAGE-FILE` a new order met the same changed file again | The papers of that package are written anew |

The second round read only these corrections and found nothing that gives a wrong figure. It found the text on a changed file too broad; limits 15 and 16 were added.

The third and last round read only the changes of the second. It found that the new text told the user to order a timesheet or payslip again, which the product does not offer. The page, the design and limit 7 now say to put the earlier content back.
