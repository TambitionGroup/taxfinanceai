# REVIEW-RESPONSE TFAI-RR-S1-REV-003

| Field | Value |
|---|---|
| Responds to | REVIEW-RECORD TFAI-RR-S1-REV-003 (PR #16 comment 7626646938), stored unchanged as `docs/reviews/independent/TFAI-RR-S1-REV-003.md` |
| Reviewed commit of REV-003 | `333c33dc2be61e3f04c71189667b054990fde459` (baseline rev 0.3) |
| Correcting commit | The commit that adds this file; its SHA is named in the PR comments REVIEW-RESPONSE and STAGE1-COMPLETION |
| Review status of the corrections | **Not independently reviewed.** By Owner direction OD-034 no REV-004 follows. The corrections are builder changes only |

All six findings are accepted; none is disputed.

| Finding | Severity | Correction | Where |
|---|---|---|---|
| S1R3-01 AI-host execution control | BLOCKING | AI-001 no longer says checkpoints are unnecessary: task and control state are the durable task record. AI-029 gains a minimal state model (OPEN, RUNNING, WAITING_OPERATOR, CANCELLED, TIMED_OUT, DONE), an execution generation, operator cancel/restart/retry and automatic idle timeout, with no persistent lock. AI-030 rejects writes from a superseded generation or stale version and uses idempotency keys so external operations cannot repeat. AI-031 blocks only dependent actions. AI-012, AI-013, AI-018, AI-021…AI-024 rewritten: their outcome is required from R1 on the AI-host path, the task record is the provider-neutral checkpoint, and only the runtime mechanism stays conditional (R5). Runtime stays frozen | Register AI-001, AI-029…AI-031, AI-012, AI-013, AI-018, AI-021…AI-024; BRS C19 |
| S1R3-02 Generic acceptance criteria | MAJOR | New columns Acceptance_Criterion_Type (78 SPECIFIC, 313 OUTCOME_RESTATEMENT) and Test_Definition_Status. Outcome restatements keep the observable outcome; executable tests are defined in the release FSD. No Owner review of individual technical tests | Register; RTM; BRS §7 |
| S1R3-03 Scenario milestones | MAJOR | AT inventory: Target_Release now means the release of the full scenario; new Coverage_Type (FULL 40, PARTIAL_MILESTONES + FULL 8, REGRESSION_CARRY_FORWARD + FULL 4) and a rule that a partial milestone never counts as the scenario passing. AT-016, AT-018, AT-025, AT-026 carried forward as regression from R1. AT-001 full in R3, AT-027 full in R4, AT-028 full in R2 | AT inventory; Roadmap R1/R2 exit criteria; BRS §7 |
| S1R3-04 Release record sequencing | MAJOR | OPS-007 is one record completed in stages PRE_DEPLOYMENT, DEPLOYED, ACCEPTED, each depending only on earlier stages. OPS-008 BLOCKED is local to the affected step; unrelated work continues; mandatory controls never bypassed | Register OPS-007, OPS-008; BRS §6; Roadmap §2.1 |
| S1R3-05 Email connector scope | MAJOR | EML-008: scope enforced on the retrieval request itself; where a provider cannot scope retrieval, only identifiers and folder metadata are read before the folder check; fail closed; custom mailbox integration only with written justification. EML-012: restart-safe, de-duplicated, late and out-of-order messages handled, with acceptance tests | Register EML-008, EML-012; BRS C08 |
| S1R3-06 Consistency | MINOR | SET-002.D references corrected to SET-001.D. R1 web email-folder configuration removed from UI-012 and the BRS (OD-029). BRS, register, RTM, roadmap, capability map, upgrade proposal regenerated or aligned | Register SET-002; UI-012; all companion documents |

## Owner directives (REV-003 §5)

Recorded in the Owner Directive Register §3.6 with the IDs given in the record, separate from the findings:

| ID | Applied as |
|---|---|
| OD-027 CPA adjusting entries | LED-004 rewritten (IDENTIFIED, ADJUSTED_PENDING_REIMPORT, VERIFIED_IN_LEDGER; offline ledger adjustment and re-import; no CPA-only state; tax-only differences stay in tax workpapers). OQ-03 closed |
| OD-028 Authorization document drafts | New SET-014 (R1); SET-013 amended |
| OD-029 Settings/Profile files | EML-011, SET-008 (now ENHANCED), UI-012 |
| OD-030 Drive backup files | New OPS-009 (R1); OPS-003 and NFR-006 amended |
| OD-031 Fiscal-year intake | New YIN-009 (R1); YIN-001 amended |
| OD-032 Parking | New VEH-018 (R2) |
| OD-033 Single-operator control model | New CORE-015 (R1); AI-029…AI-031, OPS-007, OPS-008, UI-012 aligned |
| OD-034 Final Stage 1 review | Stage 1 Completion Record; BRS status and §9 |

## Numbers after this revision

391 register rows: 330 original, 59 new, 2 deferred child rows. Delivery_Release: R0 101, R1 117, R2 90, R3 16, R4 27, R5 28, ONGOING 10, DEFERRED 2. AT inventory full-scenario targets: R1 16, R2 15, R3 6, R4 12, R5 3.
