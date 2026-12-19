# WP-03 build note: extraction, dependencies and exceptions

| Field | Value |
|---|---|
| Packet | WP-03 (release R1a): INT-001…INT-007, INT-014, INT-015, INT-017, DOC-005, DOC-006, DOC-013, BNK-003, CORE-006, CORE-007, CORE-009, SKL-009, EXC-001…EXC-005, EXC-008, NFR-007, NFR-021 (26 requirements). FSD 1.0 Part B FU-3, FU-15, FU-21, FU-25 (2)(4)(5), FU-32, FU-11 item 0; Annex B §4, §18, §24 |
| Authority | TFAI-DEC-R1A-002 (Owner, 2026-12-18 13:14 UTC; same terms as D-13: synthetic data only, no production change, deployment or cost; one PR per packet) |
| Plan | `/mnt/project-files/r1a/WP-03_Plan.md` (project files): increments A (K3 extraction core), B (K3 parser over signed bytes, statement checks, WP01-REV-001), C (K3 dependencies), D (K3 exceptions and trace), E (K4 formats, ZIP, EML, DOCM), F (K2 Worker and web views), G (fixtures, regression, QA) |
| Branch | `r1a/wp-03-extraction`, stacked on `r1a/wp-02-intake` (`5836881`, PR #59 not merged); the draft PR is retargeted to `main` when #59 merges |
| Closes | WP01-REV-001 (Owner-recorded deviation, NFR-020: verbatim CSV text in `tfai_source_text`), in increment B; R1a cannot be accepted before it |
| Acceptance | AT-056, AT-061, AT-066, AT-074 (R1a milestone); cross-format statement test; DOCM and ZIP guard tests |
| Status | Started. Nothing implemented yet. Not independently verified |

## 1. What was built

Nothing yet. Each increment adds its section here with its commit.

## 2. Design decisions and deviations

None yet.

## 3. Builder evidence

None yet. Status words follow the project rule: Implemented, Builder-tested; never Independently verified by the builder.
