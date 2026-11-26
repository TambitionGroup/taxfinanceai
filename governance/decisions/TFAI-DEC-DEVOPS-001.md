# TFAI-DEC-DEVOPS-001 — GitHub-based dual-AI workflow

Status: APPROVED (V1.0, V1.1, V1.2). Product scope DEV-06A only. Additional budget CAD 0.

- V1.0: complete security screening, initialize governance, migrate Sprint 01 history, create dev/QA branches, configure manual-only CI, create review PR. No Actions runs, product merge, public release or deployment.
- V1.1: sanitize prohibited private workspace metadata and regenerate SHAs; preserve original bundle in private custody, complete mapping, independent verification; no changes to application code or executable tests.
- V1.2: authorize GitHub API-based replay and regeneration of remote commit SHAs, preserve all nine logical commits, original and sanitized bundles, three-way SHA mapping, contents and modes. All other V1.0/V1.1 constraints remain unchanged.

Native Git transport was unavailable in the earlier execution environment. GitHub API replay uses exact blobs/trees and new commit metadata. Original and sanitized history remain private; never upload the unsanitized bundle. No product acceptance or DEV-06B authorization follows from this decision.

Approval authority: Product Owner, explicit approval in project conversation. This record is a transcription of that authorization, not a new approval.
