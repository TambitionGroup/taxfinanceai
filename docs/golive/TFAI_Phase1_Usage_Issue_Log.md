# TaxFinanceAI phase 1: real-use issue log

Started 2026-12-11 by Owner direction: real use begins with last year's documents; issues are recorded here as they occur and corrected in the next version. Builder record. Real client or financial data never goes into this file: describe the issue with tool names, error codes and counts only.

| ID | Date (UTC) | Area | Observed | Effect | Workaround | Next-version item |
|---|---|---|---|---|---|---|
| UL-001 | 2026-12-11 | MCP tool catalogue | Every TaxFinanceAI tool is published with an empty input schema (`additionalProperties: true`, no `properties`, no `required`), e.g. `company_create`, `profile_set`, `statement_import`. Parameter names appear only in some descriptions (`source_batch_open`, `source_candidate`). Generalises KI-07. | Assistants guess parameter names; each wrong guess costs a refused call. | Builder reads the database function signatures in Git before calling. | Publish a JSON Schema (`properties`, `required`, types, enums) for every MCP tool, generated from the same source as the database function. |
| UL-002 | 2026-12-11 | `company_list` | The synthetic test company is still the only company and will be listed beside the real one (KI-08). | Risk of acting on the wrong company. | Pass the real `company_id` explicitly and confirm the legal name before each mutation. | KI-08: `CLOSED` state hidden from `company_list`. |
