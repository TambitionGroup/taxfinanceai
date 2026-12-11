# TaxFinanceAI real-use issue log (phase 1, tax year 2025 processing)

Status: Builder record. Started 2026-12-11. Feeds the next version backlog (with `docs/golive/TFAI_Phase1_Known_Issues.md`, KI-01..KI-20 on PR #13).

## Context

- Owner decision 2026-12-11: start real use of production now; no further manual acceptance testing. Automated tests by the builder remain allowed.
- Consequence recorded: phase 1 stays DEPLOYED and TAGGED (`v0.1.0-phase1`), not ACCEPTED; acceptance plan v0.2 (PR #13) is not executed. Defects are found on real data and fixed in the next version.
- First goal: process all 2025 tax-year records of the Owner's real company through the TaxFinanceAI MCP connector as Owner.

## Production check before first use (read-only, 2026-12-11 ~10:45 UTC)

| Check | Result | Evidence |
|---|---|---|
| `GET /healthz` (Owner desktop browser pane, KI-19) | `ok:true`, `schema_head 4`, `schema_range [4,4]`, `bindings_ok:true`, `data_class REAL` | VERIFIED |
| `company_list` (MCP, Owner) | one company: `ZZ Synthetic Test Co` (`fdaac56f-…`), OWNER, ACTIVE | VERIFIED |

## Issue log

Severity: `D` defect (wrong result or data risk), `F` friction (works, but costs time or a retry), `G` gap (missing function), `O` observation.

| ID | Date | Area / tool | Sev | What happened | Effect | Workaround | Next-version proposal | Status |
|---|---|---|---|---|---|---|---|---|
| UL-001 | 2026-12-11 | MCP tool catalogue | F | The connector publishes every TaxFinanceAI tool with an empty input schema (`additionalProperties: true`, no `properties`, no `required`), e.g. `company_create`, `profile_set`, `statement_import`. Parameter names are only in prose descriptions for some tools (`source_batch_open`, `source_candidate`) and absent for others. Generalises KI-07. | Assistants must guess parameter names; each guess costs a refused call. | Builder reads the database function signatures in Git before calling. | Publish a JSON Schema (`properties`, `required`, types, enums) for every MCP tool from the same source as the database function. | Open |
| UL-002 | 2026-12-11 | `company_list` | O | The synthetic test company is still the only entry and will appear beside the real company (KI-08). | Risk of choosing the wrong company in a session. | Always pass the real `company_id` explicitly; confirm legal name before any mutation. | KI-08 `CLOSED` state. | Open (known) |
