# PAT-P1 automated production checks, 2026-12-11

| Field | Value |
|---|---|
| Plan | TFAI-PAT-P1-001 v0.2 (`docs/acceptance/TFAI_Phase1_Production_Acceptance_Test_Plan.md`) |
| Executor | Builder (Claude), through the TaxFinanceAI Claude connector (Owner identity) and the Owner's desktop browser pane |
| Classes run | `R` and one `RA` only. No `M`/`MO` test was run |
| Owner direction | 2026-12-11 10:43 UTC: start real use now; no manual acceptance tests; only tests the builder runs automatically; record issues during use and fix them in the next version. Fixture decision PAT-FX closed as option 3 (no fixture) |
| Sanitized | No credentials, e-mail addresses, client or connection ids, instance uid or Drive ids |

| ID | Class | Time (UTC) | Result | Evidence |
|---|---|---|---|---|
| AT-A01 | R | 10:45 | PASS | `GET /healthz` 200 `{"ok":true,"schema_head":4,"schema_range":[4,4],"bindings_ok":true,"data_class":"REAL"}`. Binding and class only, not the Worker version |
| AT-A02 | R | 10:45 | PASS | Connector lists 90 tools; identical to the `tfai_tool` catalogue defined by the release SQL at `554159c` (93 inserted, minus the 3 deleted retired tools `source_register`, `source_download`, `source_upload_authorize`) |
| AT-A03 (part) | R | 10:45 | PASS | `company_list`: only `ZZ Synthetic Test Co`, role `OWNER` (caller's companies only) |
| AT-C02 | RA | 10:45 | PASS | `worklist` with a random well-formed company id: `{"ok":false,"code":"E-NOT-FOUND"}`; no row added to the test company's `history` (instance-level deny, visible only to the Operator, not read here) |
| AT-F02 | R | 10:46 | PASS | `history` of `ZZ Synthetic Test Co`: still 5 events, last at 01:15:43 UTC |

Not run: AT-A04, A05, B01–B05, C01, C03, C04, D01–D04, E01–E07, F01, F03 (each needs an Owner action or a production mutation). Status: limited operational checks only; production isolation, roles, custody and Owner Gate are **not verified in production** and rest on the builder's tests (TESTED, builder only). Phase 1 is in real use (DEPLOYED); not ACCEPTED.
