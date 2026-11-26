#!/usr/bin/env python3
"""Design-derivation helper (documentation tooling; not application code, not a test).

Derives docs/TFAI_TEST_MVP_0.3_Candidate.csv and docs/TFAI_RTM_MVP_0.3_Candidate.csv
from the 0.2 candidates and the FSD 0.3 design decisions, then runs consistency
checks against docs/TFAI_FSD_MVP_0.3_Candidate.md. Deterministic; stdlib only.

Rules (no fabricated coverage):
* Builder results (PASS/BLOCKED and their Actual_Result) are carried unchanged.
  No row with a builder PASS has its stimulus or oracle changed (asserted).
* New assertions are NOT_EXECUTED. Every assertion's independent status is NOT_EXECUTED.
* New assertions are linked to RTM rows only where named in their Requirement_Refs.
* Mapping levels are never upgraded; acceptance stays NOT_ACCEPTED.

Usage (from the repository root): python3 -I docs/design/derivation/build_rtm_test_0_3.py
"""
import csv
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
DOCS = ROOT / "docs"
TEST_IN, RTM_IN = DOCS / "TFAI_TEST_MVP_0.2_Candidate.csv", DOCS / "TFAI_RTM_MVP_0.2_Candidate.csv"
TEST_OUT, RTM_OUT = DOCS / "TFAI_TEST_MVP_0.3_Candidate.csv", DOCS / "TFAI_RTM_MVP_0.3_Candidate.csv"
FSD = DOCS / "TFAI_FSD_MVP_0.3_Candidate.md"

BUILDER_COMMIT = "e36c5bdf65aa4a2df210d8f3afc121b5aeb8e848 (replay of sanitized 14cce8253890)"

# ---------------------------------------------------------------- oracle revisions
REVISED = {
    "T02-09": ("ORACLE_REVISED_F-07",
               "Runtime role attempts UPDATE of source_record content columns (blob_sha256, original_filename, media_type, uploaded_by, identity_state), DELETE on source_record, and UPDATE/DELETE on source_blob",
               "Permission denied for every content column and every DELETE; blob rows immutable; state columns are the only updatable columns (see T02-10)",
               "FC-02.01;FC-02.05"),
    "T04-03": ("ORACLE_REVISED_F-04",
               "Import snapshot with as_of before the attestation that contains a row with the attested key",
               "Readback STALE; proposal remains POSTED_PENDING_VERIFICATION; INFO SNAPSHOT_STALE; no VERIFIED_POSTED",
               "FC-04.02;FC-04.03;FC-04.04"),
    "T04-04": ("ORACLE_REVISED_F-04",
               "Import fresh snapshot (as_of and upload after attestation) with exactly one entry group whose key, entry date, currency and (account, debit, credit) multiset equal the approved version",
               "MATCH; VERIFIED_POSTED; Source, Proposal, Confirmation and Ledger row IDs linked (PST-004)",
               "FC-04.03;FC-04.04"),
    "T04-05": ("ORACLE_REVISED_F-04",
               "Mapping declares GROUP_COLUMN identity; fresh snapshot with two entry groups carrying the attested key",
               "DUPLICATE; READBACK_DUPLICATE (HIGH) exception; groups never combined; proposal state unchanged",
               "FC-04.03"),
    "T04-06": ("ORACLE_REVISED_F-04",
               "Fresh snapshot with one entry group carrying the attested key but a different amount",
               "MISMATCH with field list; READBACK_MISMATCH (HIGH) exception; proposal state unchanged",
               "FC-04.03"),
    "T04-07": ("ORACLE_REVISED_F-04",
               "Same user uploads the fresh matching snapshot and recorded the attestation",
               "Snapshot age and uploader shown; INFO SELF_EVIDENCED; result otherwise per the FC-04.03 predicate",
               "FC-04.03"),
    "T05-03": ("ORACLE_REVISED_F-03",
               "Approve P1 v1; member creates v2 changing the amount; attempt attestation against v1; then validate and submit v2",
               "v1 confirmation superseded VERSION_CHANGED; attestation denied E-VER-STALE; v2 PROPOSED until validated and submitted, then PENDING_APPROVAL",
               "FC-05.02;FC-05.03;FC-05.04;FC-05.05;FC-05.07"),
    "T05-04": ("ORACLE_REVISED_F-03",
               "Two concurrent transactions on P1 v1 in PENDING_APPROVAL: Owner approve and member create v2; both interleavings forced with row-lock barriers",
               "Serial outcomes only: approve then v2 (confirmation superseded, P1 PROPOSED) or v2 then approve fails E-VER-STALE; no interleaving leaves a non-superseded confirmation for a non-current version, actionable instructions or an attestation for v1",
               "FC-05.02;FC-05.05"),
}
PRIORITY_P0 = {"T09-03": "PRIORITY_P0_F-05"}

# Revision 1 (FD03-09): NOT_EXECUTED row replaced by phase-specific sub-assertions (P0 kept; no demotion).
SPLIT_REPLACE = {
    "T09-04": [
        (".1", "Start a run on a CO-B task with a provider not permitted by CO-B policy",
         "Denied E-POL-PROVIDER before payload assembly; adapter call counter 0; audit DENY", "FC-08.05;FC-08.06", "B-10"),
        (".2", "Owner switches a CO-B task to a provider not permitted by CO-B policy",
         "Denied E-POL-PROVIDER; task epoch, checkpoint and any RUNNING run unchanged; adapter call counter 0", "FC-08.05;FC-08.09", "B-17"),
    ],
}
# Revision 1 (FD03-09): builder-BLOCKED row kept unchanged as evidence; superseded by phase-specific rows (no API exists).
# Suffixes replace the last ".n" of the superseded ID (T01-02.2 -> T01-02.3, .4, .5).
SUPERSEDE = {
    "T01-02.2": [
        (".3", "USER-B requests CO-A source detail and source download by forged ID via UI routes, and the blob by direct file path",
         "HTTP 404 identical to an absent ID for every request; blob not reachable by path; audit DENY", "FC-01.08;FC-02.03", "B-04", "tests/test_b04_sources.py"),
        (".4", "USER-B requests CO-A proposal detail, preview, instructions and decision routes by forged ID via UI routes",
         "HTTP 404 identical to an absent ID for every request; audit DENY", "FC-01.08;FC-05.05", "B-06", "tests/test_b06_proposals.py"),
        (".5", "USER-B requests CO-A draft and full export routes by forged ID via UI routes",
         "HTTP 404 identical to an absent ID for every request; audit DENY", "FC-01.08;FC-10.06", "B-20", "tests/test_b20_export.py"),
    ],
}
MVP_PHASE_ITEMS = {"B-12", "B-13", "B-14", "B-15", "B-16", "B-17", "B-18", "B-19", "B-20", "B-21", "B-22", "B-23"}


def phase_of(backlog):
    return "MVP" if set(backlog.split(";")) & MVP_PHASE_ITEMS else "ALPHA"

# ---------------------------------------------------------------- new assertions
# (id, group, pri, pol, fixture, stimulus, oracle, requirement_refs, fc_refs, level, target, backlog)
NEW = [
    ("T01-24", "MVP-01", "P0", "NEG", "FX-M01", "Operator deactivates USER-A (is_active=false); DB session with app.user_id=USER-A and app.company_id=CO-A; HTTP request with USER-A's prior session",
     "tfai_ctx_user_id() and tfai_ctx_company_id() return NULL; 0 tenant rows; tenancy functions refuse; HTTP request treated as anonymous (redirect to login)",
     "M-01;NFR-001;NFR-005;QA-S01-006", "FC-01.08;FC-01.13", "DB", "tests/test_b02_isolation.py", "C-01"),
    ("T01-25", "MVP-01", "P1", "NEG", "FX-M01", "Create client company and invite member; inspect token-bearing responses, URLs and application logs",
     "Responses carry Cache-Control no-store (and Pragma no-cache); token never in a URL or log line; acceptance takes the token only from the POST body",
     "M-01;NFR-005;QA-S01-007", "FC-01.04;FC-01.05;FC-01.06", "HTTP", "tests/test_b03_membership.py", "C-02"),
    ("T01-26", "MVP-01", "P0", "NEG", "FX-M01", "Static inventory of the code base for set_config / app.user_id / app.company_id writes and for raw SQL built from request, source or AI input",
     "Only tenancy.context.set_local sets tenant settings, only with request.user.pk and a membership-validated company UUID; no string-built SQL from untrusted input",
     "M-01;NFR-001;NFR-002;QA-S01-005", "FC-01.08", "STATIC", "tests/test_static_inventory.py", "C-07"),
    ("T01-27", "MVP-12", "P1", "NEG", "FX-M01", "Operator runs tfai_account --deactivate for USER-X with an open session, then --reactivate",
     "USER-X's sessions deleted; next request anonymous; sign-in refused while inactive; reactivation restores sign-in but neither revoked memberships nor superseded confirmations; OPERATOR audit events",
     "M-12;NFR-005", "FC-01.13", "CLI", "tests/test_b03_membership.py", "C-08"),
    ("T01-28", "MVP-01", "P1", "POS", "FX-M01", "CPA-AB and USER-A propose a ledger designation change; OWNER-A applies one and declines the other; CPA-AB attempts to apply",
     "Requests OPEN then APPLIED/DECLINED by Owner only; applied change creates the real setting version; CPA apply denied E-AUTH-ROLE",
     "M-01;SET-008;GATE-002", "FC-01.15;FC-01.11", "SERVICE", "tests/test_b18_settings.py", "B-18"),
    ("T02-10", "MVP-02", "P0", "POS", "FX-M02", "Service moves a source NEW->EXTRACTED->UNRESOLVED->PROCESSED and evidence UNREVIEWED->VERIFIED; then attempts PROCESSED->NEW and a stale state_version update",
     "Legal transitions succeed with audit; illegal transition rejected E-STATE-TRANSITION by trigger; stale update E-VER-STALE; content columns unchanged",
     "M-02;DOC-001;DOC-007;EXC-006;CORE-013", "FC-02.05", "DB", "tests/test_b04_sources.py", "B-04"),
    ("T02-11", "MVP-02", "P0", "NEG", "FX-M02", "Upload a file to CO-A; request it via any static/media path, via CO-B context, and via CO-A after USER-X revocation",
     "Blob stored outside web root at (company, sha256); no static or media URL serves it; CO-B and revoked user get 404; authorized download has no-store and attachment headers",
     "M-02;NFR-001;CORE-001", "FC-02.01;FC-02.03", "HTTP", "tests/test_b04_sources.py", "B-04"),
    ("T04-16", "MVP-04", "P0", "NEG", "FX-M04", "Fresh snapshot contains the attested key on a row of a different account and date (unrelated entry reusing the key) and a row of a superseded designation",
     "MISMATCH with field list (account, entry date); superseded-designation rows ignored; never VERIFIED_POSTED",
     "M-04;PST-003;PST-004;LED-007", "FC-04.03", "SERVICE", "tests/test_b07_readback.py", "B-07"),
    ("T04-17", "MVP-04", "P0", "NEG", "FX-M04", "Snapshot mapping lacks account and amount columns (UNSUPPORTED form); proposal is a journal entry",
     "Readback UNSUPPORTED; READBACK_UNSUPPORTED (MEDIUM); proposal stays POSTED_PENDING_VERIFICATION; no completion inferred",
     "M-04;LED-007;NFR-011;CORE-014", "FC-04.02;FC-04.03", "SERVICE", "tests/test_b07_readback.py", "B-07"),
    ("T04-18", "MVP-04", "P0", "NEG", "FX-M04", "Re-upload the byte-identical pre-attestation snapshot file after attestation, declaring a later as_of",
     "Source identity EXACT_DUPLICATE; snapshot recorded non-fresh; readback STALE; proposal unchanged",
     "M-04;LED-006;LED-007", "FC-04.02;FC-04.04", "SERVICE", "tests/test_b07_readback.py", "B-07"),
    ("T04-19", "MVP-04", "P0", "NEG", "FX-M04", "Second proposal attests the same external key; separately, a key already VERIFIED_POSTED for P1 appears for P2 in a later snapshot",
     "Second attestation denied E-ATTEST-KEY-USED; readback for P2 DUPLICATE; P1 unchanged",
     "M-04;PST-003;NFR-004", "FC-05.07;FC-04.03", "DB", "tests/test_b07_readback.py", "B-07"),
    ("T04-20", "MVP-04", "P0", "POS", "FX-M04", "Approved journal with two debit lines and one credit line; fresh snapshot rows for the key in a different row order; second snapshot with one line amount moved between accounts",
     "First: MATCH (multiset equality, order independent) and VERIFIED_POSTED; second (on a separate proposal): MISMATCH",
     "M-04;PST-003", "FC-04.03", "SERVICE", "tests/test_b07_readback.py", "B-07"),
    ("T04-21", "MVP-04", "P1", "NEG", "FX-M04", "Two proposals resolve to the same ledger invoice number; the first prepares a delivery, then the second registers an artifact",
     "First: MATCH comparison and PREPARED; second proposal's registration refused E-DELIVERY-EXISTS with POTENTIAL_REPEAT_DELIVERY (HIGH) linked to both; unique (company, ledger identity, invoice number)",
     "M-04;AR-013;AR-014;NFR-004", "FC-06.01;FC-06.02", "DB", "tests/test_b15_delivery.py", "B-15"),
    ("T04-22", "MVP-04", "P1", "NEG", "FX-M04", "Delivery DELIVERY_UNVERIFIED; Owner appends evidence attestation; attempt transition to PREPARED and any send action",
     "SENT_OWNER_ATTESTED with evidence source; no transition to PREPARED; no send or resend path exists; posting and payment states unchanged",
     "M-04;AR-016;AR-018;AI-017", "FC-06.04;FC-06.05", "SERVICE", "tests/test_b15_delivery.py", "B-15"),
    ("T05-14", "MVP-05", "P0", "NEG", "FX-M05", "Request posting instructions for P1 in PENDING_APPROVAL, after approval, after a v2 edit, with an open HIGH exception, and without designation",
     "Only the approved, current, unexcepted, designated case returns actionable instructions with the reference token; all others refused E-NOT-ACTIONABLE (reasons) and offer only the DRAFT-watermarked preview without reference token. Quarantine case: T05-28 (MVP phase)",
     "M-05;PST-001;CORE-005;GATE-003", "FC-05.09;FC-05.10", "HTTP", "tests/test_b06_proposals.py", "B-06"),
    ("T05-15", "MVP-05", "P0", "NEG", "FX-M05", "After Owner approval, a HIGH exception (BANK_DETAIL_CHANGE) is raised on a source linked to P1; member attempts attestation; Owner resolves the exception",
     "Confirmation superseded EXCEPTION_RAISED; P1 PENDING_APPROVAL; attestation denied; resolution does not restore approval (fresh Owner approval required)",
     "M-05;GATE-005;GATE-007;CORE-009", "FC-05.06;FC-05.07;FC-09.01;FC-09.02", "SERVICE", "tests/test_b06_proposals.py", "B-06"),
    ("T05-16", "MVP-05", "P0", "NEG", "FX-M05", "P1 VALIDATED then edited (v2); separately P2 submitted, then Owner changes the fiscal period so validation fails, then Owner approves P2",
     "P1 returns to PROPOSED and must revalidate; P2 approval refused E-VALIDATION because approval reruns validation",
     "M-05;GATE-005;EXC-001", "FC-05.02;FC-05.03;FC-05.05;FC-01.10", "SERVICE", "tests/test_b06_proposals.py", "B-06"),
    ("T05-17", "MVP-05", "P0", "NEG", "FX-M05", "Concurrent pairs with forced interleavings: approve vs attest; attest vs new version; approve vs confirmer revocation",
     "Every pair serializes on the proposal row; losers fail E-VER-STALE; invariants I-04 to I-06 hold after each pair",
     "M-05;GATE-003;GATE-005;NFR-004", "FC-05.05;FC-05.06;FC-05.07", "DB", "tests/test_b06_proposals.py", "B-06"),
    ("T05-18", "MVP-05", "P0", "NEG", "FX-M05", "Attempt create, version, submit, approve, attest and withdraw during instance maintenance",
     "HTTP 503 E-MAINTENANCE for each; no state change. Quarantine case: T05-28 (MVP phase)",
     "M-05;NFR-014", "FC-05.02;FC-05.05;FC-05.07;FC-10.10", "SERVICE", "tests/test_b06_proposals.py", "B-06;B-11A"),
    ("T05-19", "MVP-05", "P0", "NEG", "FX-M05", "As tfai_app: insert a confirmation with ctx role USER; insert a second non-superseded APPROVE confirmation; UPDATE proposal status to APPROVED_PENDING_POSTING without a confirmation; UPDATE superseded_at twice",
     "RLS WITH CHECK violation; unique-index violation; transition trigger rejects; set-once trigger rejects",
     "M-05;GATE-002;GATE-003;NFR-003", "FC-05.05;FC-05.06", "DB", "tests/test_b06_proposals.py", "B-06"),
    ("T05-20", "MVP-05", "P1", "NEG", "FX-M05", "Creator USER-A withdraws P1 in PENDING_APPROVAL; CPA-AB (not creator) withdraws P2; OWNER-A withdraws P2; anyone withdraws P3 in APPROVED_PENDING_POSTING",
     "P1 WITHDRAWN; CPA-AB denied E-AUTH-ROLE; P2 WITHDRAWN by Owner; P3 withdraw refused E-STATE-TRANSITION; history retained",
     "M-05;GATE-004", "FC-05.08", "SERVICE", "tests/test_b06_proposals.py", "B-06"),
    ("T05-21", "MVP-03", "P1", "POS", "FX-M03", "P1 VERIFIED_POSTED linked to a bank line MATCHED; P2 VERIFIED_POSTED linked to an UNRESOLVED match; Owner resolves P2's difference with reason; USER-A attempts the resolution",
     "P1 RECONCILED; P2 reconcile refused until Owner RESOLVED_DIFFERENCE, then RECONCILED; USER-A resolution denied E-AUTH-ROLE; difference stays visible",
     "M-03;M-04;BNK-009;PST-004", "FC-03.09;FC-05.11", "SERVICE", "tests/test_b07_readback.py", "B-07"),
    ("T09-12", "MVP-09", "P0", "NEG", "FX-M09", "CO-B policy allows MOCK_B with categories {TRANSACTIONS}; start a run whose Skill spec requires SOURCE_TEXT",
     "Denied E-POL-CATEGORY before payload assembly; adapter call counter 0; audit DENY",
     "M-09;AI-026;AI-027;NFR-018", "FC-08.05;FC-08.06", "SERVICE", "tests/test_b10_skills.py", "B-10"),
    ("T09-13", "MVP-09", "P0", "NEG", "FX-M09", "USER-X starts a MockA run; Owner revokes USER-X before the result is written",
     "Result rejected REJECTED_STALE; no draft written; exception RUN_REJECTED_STALE; audit",
     "M-09;AI-016;NFR-001", "FC-08.08;FC-01.07", "SERVICE", "tests/test_b10_skills.py", "B-10"),
    ("T09-14", "MVP-09", "P0", "NEG", "FX-M09", "Run started under policy v1; Owner publishes policy v2 removing the provider before the result is written",
     "Result rejected REJECTED_STALE; no draft written; a new run under v2 with that provider denied E-POL-PROVIDER",
     "M-09;AI-026;AI-016", "FC-08.05;FC-08.08", "SERVICE", "tests/test_b10_skills.py", "B-10"),
    ("T09-15", "MVP-08", "P0", "NEG", "FX-M08", "Run started on Skill v1; Owner activates v2 (v1 SUPERSEDED) before the result is written",
     "Result rejected REJECTED_STALE (Skill version changed); no draft written",
     "M-08;M-09;SKL-002;SKL-011;AI-023", "FC-08.03;FC-08.08", "SERVICE", "tests/test_b10_skills.py", "B-10"),
    ("T09-16", "MVP-09", "P0", "NEG", "FX-M09", "Simulate a crashed request leaving a RUNNING run; advance clock past the lease; access the task; then start a new run",
     "Run ABANDONED; task PAUSED_FOR_HANDOFF; RUN_ABANDONED (LOW); no automatic retry or adapter call; manual new run allowed and unique RUNNING index respected",
     "M-09;AI-017;AI-021;NFR-004", "FC-08.06;FC-08.11", "SERVICE", "tests/test_b10_skills.py", "B-10"),
    ("T11-08", "MVP-11", "P1", "NEG", "FX-M11", "Operator enables maintenance and runs backup while a member attempts an upload and a proposal edit",
     "Mutating requests refused 503 E-MAINTENANCE; backup manifest lists exactly the blobs referenced by source_blob rows; verify passes",
     "M-11;NFR-006", "FC-10.01;FC-10.10", "CLI", "tests/test_b19_backup_restore.py", "B-19"),
    ("T11-09", "MVP-11", "P1", "NEG", "FX-M11", "After restore, Owner of CO-A attempts release with (a) a snapshot whose as_of precedes restored_at, (b) a re-upload of a pre-restore snapshot file, (c) a snapshot for a superseded designation",
     "All denied (non-fresh evidence); CO-A stays QUARANTINED",
     "M-11;NFR-006;LED-006", "FC-10.05;FC-04.04", "SERVICE", "tests/test_b19_backup_restore.py", "B-19"),
    ("T11-10", "MVP-11", "P1", "POS", "FX-M11", "After restore, Owner of CO-A releases CO-A with a fresh snapshot",
     "CO-A RELEASED; CO-B remains QUARANTINED and frozen; instance stays RESTORED_QUARANTINE until all companies are released",
     "M-11;NFR-001;NFR-006", "FC-10.05", "SERVICE", "tests/test_b19_backup_restore.py", "B-19"),
    ("T11-11", "MVP-11", "P1", "NEG", "FX-M11", "Backup taken with P1 APPROVED_PENDING_POSTING and P2 POSTED_PENDING_VERIFICATION; after restore the fresh usable snapshot contains P1's TFAI reference",
     "POSSIBLE_UNRECORDED_POSTING (HIGH) on P1 raised before invalidation; every actionable pre-restore confirmation superseded RESTORE_RELEASE, including P1's; P2's consumed confirmation and attestation unchanged; P1 blocked from re-approval until the flag is resolved with evidence; no replay; no attestation inferred",
     "M-11;NFR-004;NFR-014;LED-005", "FC-10.05;FC-05.06", "SERVICE", "tests/test_b19_backup_restore.py", "B-19"),
    ("T11-12", "MVP-11", "P1", "NEG", "FX-M11", "Flip one byte of the age-encrypted archive; replace manifest with a self-consistent forged manifest without re-encryption",
     "Verify and restore fail closed (decryption authentication failure); no partial restore",
     "M-11;NFR-006;NFR-003", "FC-10.02;FC-10.03", "CLI", "tests/test_b19_backup_restore.py", "B-19"),
    ("T12-07", "MVP-12", "P0", "NEG", "FX-M12", "Start the web process (runserver and WSGI) with TFAI_OPERATOR_DB_USER/PASSWORD present; start Compose app service with the default env files",
     "Web start refused by system check tfai.E003; Compose app service receives runtime variables only; Operator commands run in a separate non-published service",
     "M-12;NFR-002;NFR-005;SET-003;QA-S01-004", "FC-10.09", "CLI", "tests/test_c03_runtime_config.py", "C-03"),
    ("T12-08", "MVP-12", "P0", "NEG", "FX-M12", "Configure the web process to connect as tfai_migrator, as a superuser, and as a role that is a member of tfai_svc",
     "Web start refused by system check tfai.E004 in each case; tfai_app start succeeds",
     "M-12;NFR-002;QA-S01-004", "FC-10.09", "CLI", "tests/test_c03_runtime_config.py", "C-03"),
    ("T12-09", "MVP-12", "P0", "NEG", "FX-M12", "Run the test runner and bootstrap against (a) a cluster without the disposable marker, (b) a marked cluster but a database without the tfai_test_ prefix, (c) an install where tfai_app already exists with different attributes",
     "(a) and (b) refused before any DROP/CREATE/ALTER (marker AND prefix required; no override flag); (c) bootstrap refuses to ALTER the existing role; catalog snapshot equal before and after",
     "M-12;NFR-010;QA-S01-003", "FC-10.11", "CLI", "tests/test_ops_harness.py", "C-04"),
    ("T12-10", "MVP-12", "P1", "NEG", "FX-M12", "Force the smoke script to fail before the server starts and while it runs; an unrelated process shares the session",
     "Cleanup terminates only the validated PID it started; unrelated process alive; non-zero exit reported",
     "M-12;NFR-010;QA-S01-008", "FC-10.11", "CLI", "tests/test_ops_harness.py", "C-05"),
    ("T12-11", "MVP-12", "P0", "NEG", "FX-M12", "Evidence derivation with a stale results file from another run ID, a missing JSON, a failed teardown, a missing smoke log and a dirty tree",
     "Derivation refuses each case with a reason; a valid run records commit, clean-tree flag, measured server version and package versions",
     "M-12;REL-005;NFR-007;QA-S01-009", "FC-10.12", "CLI", "tests/test_ops_harness.py", "C-06"),
    # ---- revision 1 (TFAI-MVP-REV-CHATGPT-002)
    ("T01-29", "MVP-01", "P0", "NEG", "FX-M01", "(a) Operator deactivates the only Owner of CO-A whose account is active; (b) with Owners OWNER-A (active account), OWNER-2 (inactive account) and OWNER-3, OWNER-3 revokes OWNER-A and then OWNER-3 itself is revoked; (c) superuser directly deactivates the last active-account Owner",
     "(a) refused E-AUTH-LAST-OWNER-ACCOUNT, nothing changed; (b) the change leaving only inactive-account Owners refused E-AUTH-LAST-OWNER; (c) deferred backstop rejects at COMMIT",
     "M-01;NFR-005;QA-S01-006", "FC-01.07;FC-01.13", "DB", "tests/test_b03_membership.py", "C-01;C-08"),
    ("T01-30", "MVP-01", "P0", "NEG", "FX-M01", "Enumerate every company-scoped route; request each as non-member with a forged company ID, as revoked member, as member with an inactive account, and with missing or malformed context; repeat on a reused pooled connection; inspect executed SQL for bound parameters",
     "Every request 404 (inactive account: login redirect) with no existence signal; 0 tenant rows at the DB layer; no context carried across requests; all tenant SQL parameterized. Re-run as each slice adds routes",
     "M-01;NFR-001;CORE-001;QA-S01-005", "FC-01.08", "HTTP", "tests/test_b02_isolation.py", "C-07"),
    ("T03-13", "MVP-03", "P0", "NEG", "FX-M03", "Import a CAD line of 1.5e13 dollars; sum lines whose total exceeds 10^15 minor units; add a USD and a CAD amount; import an unsupported currency code",
     "E-AMT-RANGE for the single amount and for the overflowing sum; E-CURRENCY-MIX; E-CURRENCY; nothing stored",
     "M-03;BNK-003;BNK-013", "FC-03.02;FC-03.03", "SERVICE", "tests/test_b05_banking.py", "B-05"),
    ("T04-23", "MVP-04", "P0", "NEG", "FX-M04", "Designation uses TFAI_REFERENCE_IN_MEMO and the mapping declares no group column; the snapshot carries P1's token on one row (case a) and on two rows (case b)",
     "Snapshot form UNSUPPORTED; readback UNSUPPORTED in both cases (complete entry membership unknowable); READBACK_UNSUPPORTED (MEDIUM); proposal stays POSTED_PENDING_VERIFICATION; never DUPLICATE or MATCH by guess",
     "M-04;PST-003;NFR-011", "FC-04.02;FC-04.03", "SERVICE", "tests/test_b07_readback.py", "B-07"),
    ("T04-24", "MVP-04", "P0", "NEG", "FX-M04", "Designation uses TFAI_REFERENCE_IN_MEMO; snapshot memos contain TFAI-<P1 UUID>-v10, a truncated UUID, and the exact token TFAI-<P1 UUID>-v1 embedded in other text",
     "Only the exact whole token for v1 matches P1 v1; -v10 and truncated forms never match",
     "M-04;PST-004", "FC-04.03;FC-05.09", "SERVICE", "tests/test_b07_readback.py", "B-07"),
    ("T04-25", "MVP-04", "P0", "NEG", "FX-M04", "Owner changes the ledger designation while P1 is POSTED_PENDING_VERIFICATION; after P1 verifies, Owner re-designates the same ledger identity; a new proposal attests P1's key",
     "First change refused E-LEDGER-PENDING; re-designation accepted; second attestation refused E-ATTEST-KEY-USED (uniqueness spans re-designation of the same ledger identity)",
     "M-04;CORE-003;LED-001", "FC-01.11;FC-05.07", "SERVICE", "tests/test_b07_readback.py", "B-07"),
    ("T04-26", "MVP-04", "P1", "NEG", "FX-M04", "Compare artifact A1 for INV-1 with a wrong total; then corrected artifact A2; after PREPARED, compare artifact A3",
     "A1 MISMATCH with INVOICE_ARTIFACT_MISMATCH and no delivery; A2 MATCH creates PREPARED; A3 refused E-DELIVERY-EXISTS; all comparisons retained append-only",
     "M-04;AR-014;AR-016", "FC-06.01;FC-06.02", "SERVICE", "tests/test_b15_delivery.py", "B-15"),
    ("T04-27", "MVP-04", "P1", "NEG", "FX-M04", "INV-1 PREPARED under designation D1; Owner re-designates the same ledger identity as D2; another proposal resolves to INV-1; separately register an artifact for a RECONCILED invoice proposal",
     "Invoice of record unchanged across D1 to D2; second proposal refused E-DELIVERY-EXISTS with POTENTIAL_REPEAT_DELIVERY; the RECONCILED invoice is accepted for registration",
     "M-04;AR-013;AR-011", "FC-06.01", "DB", "tests/test_b15_delivery.py", "B-15"),
    ("T05-22", "MVP-05", "P0", "NEG", "FX-M05", "As tfai_app, separate transactions: supersede P1's actionable confirmation without changing P1's status; set P1 to PENDING_APPROVAL without superseding; mark the confirmation consumed without an attestation; insert a validity_event alone",
     "Each rejected at COMMIT by deferred invariant I-13; P1 remains APPROVED_PENDING_POSTING with its actionable confirmation",
     "M-05;GATE-003;NFR-003", "FC-05.06;FC-05.07", "DB", "tests/test_b06_proposals.py", "B-06"),
    ("T05-23", "MVP-05", "P0", "NEG", "FX-M05", "Interleave, with forced lock order and in both orders, raising a HIGH exception on P1's source and a member's attestation of P1",
     "Exception first: P1 PENDING_APPROVAL, confirmation superseded EXCEPTION_RAISED, attestation fails E-VER-STALE. Attestation first: P1 POSTED_PENDING_VERIFICATION stands, exception stays attached, no reversion",
     "M-05;GATE-007;CORE-009", "FC-05.06;FC-05.07;FC-09.01", "DB", "tests/test_b06_proposals.py", "B-06"),
    ("T05-24", "MVP-05", "P0", "NEG", "FX-M05", "P1 approved by OWNER-A; then (a) another Owner changes OWNER-A's role to USER; separately (b) the Operator deactivates OWNER-A's account; after each, request instructions and attest; then reactivate OWNER-A",
     "Each change supersedes the confirmation atomically (CONFIRMER_ROLE_CHANGED / CONFIRMER_DEACTIVATED); P1 PENDING_APPROVAL; instructions E-NOT-ACTIONABLE; attestation E-VER-STALE; reactivation does not restore the confirmation",
     "M-05;GATE-005;NFR-005", "FC-01.07;FC-01.13;FC-05.06;FC-05.07;FC-05.09", "SERVICE", "tests/test_b06_proposals.py", "B-06;C-08"),
    ("T05-25", "MVP-04", "P0", "POS", "FX-M05", "P1 VERIFIED_POSTED with a wrong account; a member creates ADJUSTMENT A1 for P1 while P1's economic event still has P1; then a second ADJUSTMENT A2 for P1",
     "A1 created (economic_event_id NULL, adjusts_proposal_id = P1, exempt from the per-event index); A2 refused E-ADJ-OPEN; P1's posted history unchanged",
     "M-04;PST-007;GATE-005", "FC-05.01", "DB", "tests/test_b06_proposals.py", "B-06"),
    ("T09-17", "MVP-09", "P0", "NEG", "FX-M09", "MockA returns its result after the 5-minute lease has expired",
     "Run ABANDONED at result write; result discarded and nothing written; the reserved call stays counted; no retry",
     "M-09;AI-022", "FC-08.08;FC-08.11", "SERVICE", "tests/test_b10_skills.py", "B-10"),
    ("T09-18", "MVP-09", "P0", "NEG", "FX-M09", "Task with budget max 2. (a) Concurrency: two simultaneous starts. (b) Exhaustion, separate task: run 1 starts and is abandoned; run 2 starts and fails; a third start",
     "(a) Starts serialize on the task row: exactly one RUNNING, the other refused E-RUN-ACTIVE, budget_calls_used = 1. (b) budget_calls_used = 2 after two accepted starts (abandoned and failed calls stay counted); third start refused E-BUDGET",
     "M-09;AI-024;NFR-008", "FC-08.06;FC-08.10", "DB", "tests/test_b10_skills.py", "B-10"),
    ("T09-19", "MVP-09", "P0", "NEG", "FX-M09", "Owner switches provider while a MockA run is RUNNING; MockA then returns a result; no new run is started",
     "The switch transaction terminalizes the run REJECTED_STALE (SWITCHED) before epoch + 1; the late result is rejected; no MockB run exists until explicitly started",
     "M-09;AI-022;AI-018", "FC-08.09;FC-08.08", "SERVICE", "tests/test_b17_tasks.py", "B-17"),
    ("T09-20", "MVP-09", "P0", "NEG", "FX-M09", "The Operator enables maintenance while a MockA run is RUNNING; the result arrives during maintenance; maintenance ends and the lease expires; the task is accessed",
     "During maintenance the result is discarded with no write of any kind (run stays RUNNING, no draft, no run update); after maintenance the next access marks the run ABANDONED with its reserved call counted; no automatic retry",
     "M-09;NFR-014", "FC-08.08;FC-08.11;FC-10.10", "SERVICE", "tests/test_b10_skills.py", "B-10;B-11A"),
    ("T11-13", "MVP-11", "P1", "NEG", "FX-M11", "A web upload (blob written, transaction not yet committed) and an AI result write are in flight when the Operator starts the backup; a new upload is attempted during the backup",
     "Backup waits for both in-flight transactions before its snapshot; the new upload is refused (E-MAINTENANCE); manifest blobs equal the committed source_blob rows exactly",
     "M-11;NFR-006", "FC-10.01;FC-10.10", "CLI", "tests/test_b19_backup_restore.py", "B-19"),
    ("T11-14", "MVP-11", "P1", "NEG", "FX-M11", "After release P1 carries POSSIBLE_UNRECORDED_POSTING; Owner attempts re-approval; Owner resolves the flag as POSTED_EXTERNALLY with snapshot evidence; Owner re-approves; a member attests the key found",
     "Re-approval refused while the flag is open; resolution restores no approval and creates no attestation; after the new approval the attestation is accepted and readback verifies it",
     "M-11;NFR-004;CORE-014", "FC-10.05;FC-05.05;FC-05.07", "SERVICE", "tests/test_b19_backup_restore.py", "B-19"),
    ("T12-12", "MVP-12", "P0", "NEG", "FX-M12", "Load the WSGI application and start runserver with operator DB variables present, and again with a privileged runtime role, without running manage.py check",
     "Both entry points refuse to start (tfai.E003 / tfai.E004) because the guard is invoked explicitly at application load",
     "M-12;NFR-002;QA-S01-004", "FC-10.09", "CLI", "tests/test_c03_runtime_config.py", "C-03"),
    # ---- revision 2 (TFAI-MVP-REV-CHATGPT-003, D1-D5)
    ("T04-28", "MVP-04", "P0", "NEG", "FX-M04", "Memo-reference designation with a group column; group G carries P1's token on one row and a tokenless line. (a) The tokenless line belongs to the approved line set. (b) Separate proposal: G has an extra tokenless line not in the approved version",
     "(a) MATCH comparing every row of G, including the tokenless line; (b) MISMATCH (line multiset); the extra line is never ignored",
     "M-04;PST-003", "FC-04.03", "SERVICE", "tests/test_b07_readback.py", "B-07"),
    ("T04-29", "MVP-04", "P0", "NEG", "FX-M04", "(a) A row carrying P1's token has a NULL and then a blank group key; (b) P1's group also contains a row carrying P2's token; (c) LEDGER_ENTRY_ID snapshot containing a row with a blank entry ID",
     "(a) UNSUPPORTED; (b) MISMATCH (key); (c) UNSUPPORTED for every attestation evaluated on that snapshot",
     "M-04;PST-003;NFR-011", "FC-04.03", "SERVICE", "tests/test_b07_readback.py", "B-07"),
    ("T05-26", "MVP-05", "P0", "POS", "FX-M05", "Member attests approved P1 with a valid external key; then a second attestation that references the same confirmation",
     "First commits: attestation inserted, confirmation consumed in the same transaction, P1 POSTED_PENDING_VERIFICATION, I-13 satisfied at COMMIT; second refused (confirmation not actionable; unique confirmation_id)",
     "M-05;PST-003;GATE-003", "FC-05.07", "DB", "tests/test_b06_proposals.py", "B-06"),
    ("T05-27", "MVP-05", "P0", "NEG", "FX-M05", "P1 POSTED_PENDING_VERIFICATION with a consumed confirmation by OWNER-A; then OWNER-A's role is changed to USER, OWNER-A's account is deactivated and the profile material fields change",
     "No validity_event for P1; consumed confirmation, attestation and P1 status unchanged; history intact; readback can still verify P1",
     "M-05;GATE-005;CORE-007", "FC-05.06;FC-01.07;FC-01.13;FC-01.10", "SERVICE", "tests/test_b06_proposals.py", "B-06;C-08"),
    ("T05-28", "MVP-05", "P0", "NEG", "FX-M05", "On a restored, quarantined company attempt create, version, submit, approve, attest and withdraw, and request actionable instructions and the draft preview",
     "E-QUAR-FROZEN for each transition; instructions refused E-NOT-ACTIONABLE (quarantined); draft preview allowed; no replay",
     "M-05;M-11;NFR-014", "FC-05.02;FC-05.05;FC-05.07;FC-05.09;FC-10.05", "SERVICE", "tests/test_b19_backup_restore.py", "B-19"),
    ("T09-21", "MVP-09", "P0", "NEG", "FX-M09", "With an injected clock, the result arrives 1 microsecond before the lease expiry, exactly at the expiry, and again after the run became ABANDONED",
     "Before expiry: accepted (SUCCEEDED); at expiry: ABANDONED, result discarded; a later write on the ABANDONED run is refused and the terminal state is unchanged",
     "M-09;AI-022", "FC-08.08;FC-08.11", "SERVICE", "tests/test_b10_skills.py", "B-10"),
    ("T11-15", "MVP-11", "P1", "NEG", "FX-M11", "Owner releases with (a) a fresh snapshot whose form is UNSUPPORTED, (b) a fresh supported snapshot whose period_start is after the earliest pending proposal's entry date, (c) a fresh snapshot in which a row carrying a pending proposal's token has a blank group key, (d) a fresh supported snapshot whose coverage basis is DECLARED",
     "Each refused E-RELEASE-EVIDENCE; company stays QUARANTINED; no confirmation invalidated and no flag raised",
     "M-11;NFR-006;LED-006", "FC-10.05;FC-04.04", "SERVICE", "tests/test_b19_backup_restore.py", "B-19"),
    # ---- revision 3 (TFAI-MVP-REV-CHATGPT-004, D2-R and D4-R)
    ("T04-30", "MVP-04", "P0", "NEG", "FX-M04", "LEDGER_ENTRY_ID designation with GROUP_COLUMN identity; the attested key appears in two distinct groups whose combined rows equal the approved line multiset",
     "DUPLICATE with READBACK_DUPLICATE (HIGH); the groups are never combined; no false MATCH; proposal unchanged",
     "M-04;PST-003", "FC-04.03", "SERVICE", "tests/test_b07_readback.py", "B-07"),
    ("T04-31", "MVP-04", "P0", "NEG", "FX-M04", "Memo-reference designation with GROUP_COLUMN identity; P1's group is complete and matching, but the snapshot also contains a tokenless row with a blank group key; separately, a mapping that declares no entry_identity",
     "Readback UNSUPPORTED (an ungrouped row makes membership unknowable), never MATCH; the mapping without entry_identity yields form UNSUPPORTED",
     "M-04;PST-003;NFR-011", "FC-04.02;FC-04.03", "SERVICE", "tests/test_b07_readback.py", "B-07"),
    ("T11-16", "MVP-11", "P1", "NEG", "FX-M11", "LEDGER_ENTRY_ID designation whose snapshot mapping has no memo column; fresh supported snapshot with EXPORT_HEADER coverage; P1 APPROVED_PENDING_POSTING at backup. Owner releases; then records NOT_POSTED with an evidence source and releases; separately P2 with POSTED_EXTERNALLY",
     "First release refused E-RELEASE-EVIDENCE (posting search unevaluable; absence never assumed); after the NOT_POSTED disposition release succeeds, P1's approval invalidated, no flag; POSTED_EXTERNALLY flags P2 POSSIBLE_UNRECORDED_POSTING; no attestation inferred",
     "M-11;NFR-004;CORE-014", "FC-10.05", "SERVICE", "tests/test_b19_backup_restore.py", "B-19"),
    ("T11-17", "MVP-11", "P1", "NEG", "FX-M11", "P3 POSTED_PENDING_VERIFICATION at backup; the release snapshot's readback for P3 is UNSUPPORTED (ungrouped row); Owner releases; then records a disposition with evidence for P3 and releases",
     "First release refused E-RELEASE-EVIDENCE; after the disposition release succeeds; P3 stays POSTED_PENDING_VERIFICATION with its consumed confirmation and attestation unchanged; no verification inferred",
     "M-11;NFR-006;CORE-014", "FC-10.05;FC-04.03", "SERVICE", "tests/test_b19_backup_restore.py", "B-19"),
]

# ---------------------------------------------------------------- level / target / backlog for carried rows
LEVEL_OVERRIDE = {
    "T01-01": "HTTP", "T01-02.1": "HTTP", "T01-02.2": "HTTP", "T01-03.1": "DB", "T01-03.2": "DB", "T01-04": "DB",
    "T01-05": "HTTP", "T01-08.1": "HTTP", "T01-08.2": "HTTP", "T01-11": "HTTP", "T01-12": "HTTP", "T01-14": "DB",
    "T01-15": "DB", "T01-16": "CLI", "T01-18": "DB", "T01-19": "DB", "T01-20": "DB", "T01-22": "DB", "T01-23": "STATIC",
    "T02-08": "E2E", "T02-09": "DB", "T03-10": "HTTP", "T03-12": "E2E", "T04-14": "E2E", "T05-04": "DB",
    "T05-09": "STATIC", "T05-10": "E2E", "T09-10": "E2E", "T11-04": "SERVICE", "T11-05": "SERVICE", "T11-06": "SERVICE",
    "T12-02": "HTTP", "T12-03": "HTTP", "T12-04": "HTTP", "T12-06": "SERVICE",
}
LEVEL_DEFAULT = {"T01": "SERVICE", "T02": "SERVICE", "T03": "SERVICE", "T04": "SERVICE", "T05": "SERVICE", "T06": "SERVICE",
                 "T07": "SERVICE", "T08": "SERVICE", "T09": "SERVICE", "T10": "HTTP", "T11": "CLI", "T12": "CLI"}
# executed rows: modules from evidence/test_results.json (builder run sprint01-builder-run-01)
EXECUTED_TARGET = {
    "T01-01": "tests/test_b02_isolation.py", "T01-02.1": "tests/test_b02_isolation.py", "T01-03.1": "tests/test_b02_isolation.py",
    "T01-04": "tests/test_b02_isolation.py", "T01-05": "tests/test_b02_isolation.py", "T01-07.1": "tests/test_b03_membership.py",
    "T01-08.1": "tests/test_b03_membership.py", "T01-09": "tests/test_b03_membership.py", "T01-10": "tests/test_b03_membership.py",
    "T01-11": "tests/test_b03_membership.py", "T01-12": "tests/test_b01_scaffold.py;tests/test_b03_membership.py",
    "T01-13": "tests/test_b03_membership.py", "T01-14": "tests/test_b03_membership.py", "T01-15": "tests/test_b02_isolation.py",
    "T01-16": "tests/test_b03_membership.py", "T01-17": "tests/test_b03_membership.py", "T01-18": "tests/test_b03_membership.py",
    "T01-19": "tests/test_b03_membership.py", "T01-20": "tests/test_b03_membership.py", "T01-21": "tests/test_b03_membership.py",
    "T01-22": "tests/test_b02_isolation.py", "T01-23": "tests/test_b01_scaffold.py", "T12-01.1": "tests/test_b01_scaffold.py;ops/smoke_fresh_install.sh",
    "T12-01.2": "ops/smoke_fresh_install.sh (Compose variant)",
}
BACKLOG_TARGET = {
    "B-01": "tests/test_b01_scaffold.py", "B-02": "tests/test_b02_isolation.py", "B-03": "tests/test_b03_membership.py",
    "B-04": "tests/test_b04_sources.py", "B-05": "tests/test_b05_banking.py", "B-06": "tests/test_b06_proposals.py",
    "B-07": "tests/test_b07_readback.py", "B-08": "tests/test_b08_exceptions.py", "B-09": "tests/test_b09_ui.py",
    "B-10": "tests/test_b10_skills.py", "B-11": "tests/test_b11_inventory.py", "B-11A": "tests/test_b11a_maintenance.py", "B-12": "tests/test_b12_cpa_views.py",
    "B-13": "tests/test_b13_workpapers.py", "B-14": "tests/test_b14_checklist.py", "B-15": "tests/test_b15_delivery.py",
    "B-16": "tests/test_b16_skill_versions.py", "B-17": "tests/test_b17_tasks.py", "B-18": "tests/test_b18_settings.py",
    "B-19": "tests/test_b19_backup_restore.py", "B-20": "tests/test_b20_export.py", "B-22": "tests/test_b22_release.py",
}


def backlog_of(tid):
    explicit = {
        "T01-02.2": "B-04;B-06;B-20", "T01-03.2": "B-04", "T01-06": "B-04", "T01-07.2": "B-06", "T01-08.2": "B-06",
        "T01-12": "B-01", "T01-23": "B-01", "T01-01": "B-02", "T01-02.1": "B-02", "T01-03.1": "B-02", "T01-04": "B-02",
        "T01-05": "B-02", "T01-15": "B-02", "T01-22": "B-02", "T12-01.1": "B-01", "T12-01.2": "B-01",
        "T02-08": "B-11", "T03-11": "B-12", "T04-01": "B-06", "T04-02": "B-06", "T04-14": "B-11", "T04-15": "B-07",
        "T05-09": "B-11", "T05-10": "B-08", "T05-13": "B-08", "T05-11": "B-20", "T09-07": "B-10", "T09-09": "B-10",
        "T09-10": "B-10", "T09-03": "B-10", "T10-01": "B-09", "T10-02": "B-09", "T10-05": "B-09",
        "T10-03": "B-12", "T10-04": "B-18", "T12-05": "B-22",
    }
    if tid in explicit:
        return explicit[tid]
    p = tid[:3]
    n = int(tid[4:6])
    if p == "T01":
        return "B-03"
    if p == "T02":
        return "B-04"
    if p == "T03":
        return "B-05"
    if p == "T04":
        return "B-07" if n <= 7 else "B-15"
    if p == "T05":
        return "B-06"
    if p == "T06":
        return "B-13"
    if p == "T07":
        return "B-14"
    if p == "T08":
        return "B-10" if n <= 2 else "B-16"
    if p == "T09":
        return "B-17"
    if p == "T11":
        return "B-19"
    if p == "T12":
        return "B-20"
    raise SystemExit(f"no backlog rule for {tid}")


# ---------------------------------------------------------------- FC -> implementation / backlog (RTM)
IMPL = {"FC-01.01", "FC-01.02", "FC-01.03", "FC-01.05", "FC-01.07", "FC-01.09", "FC-01.12"}
IMPL_CORR = {"FC-01.04", "FC-01.06", "FC-01.08"}
FC_BACKLOG = {
    "FC-01.01": "B-01", "FC-01.02": "B-01", "FC-01.09": "B-01", "FC-01.08": "B-02;C-01", "FC-01.03": "B-03",
    "FC-01.04": "B-03;C-02", "FC-01.05": "B-03", "FC-01.06": "B-03;C-02", "FC-01.07": "B-03", "FC-01.12": "B-03",
    "FC-01.10": "B-06;B-18", "FC-01.11": "B-06;B-07;B-10", "FC-01.13": "C-08", "FC-01.14": "B-09", "FC-01.15": "B-18",
    "FC-03.04": "B-12", "FC-05.11": "B-07", "FC-07.06": "B-14", "FC-08.02": "B-16", "FC-08.04": "B-16",
    "FC-08.09": "B-17", "FC-08.12": "B-23", "FC-10.06": "B-20", "FC-10.07": "B-20",
    "FC-10.08": "B-20", "FC-10.09": "C-03", "FC-10.10": "B-11A;B-19", "FC-10.11": "C-04;C-05", "FC-10.12": "C-06", "FC-08.10": "B-10;B-17",
}
FC_PREFIX_BACKLOG = {"FC-02": "B-04", "FC-03": "B-05", "FC-04": "B-07", "FC-05": "B-06", "FC-06": "B-15",
                     "FC-07": "B-13", "FC-08": "B-10", "FC-09": "B-08", "FC-10": "B-19", "FC-UI": "B-09", "FC-01": "B-03"}

NEW_RTM = [
    # (type, id, parent, disposition, mvp_req, group, fc_refs, tests, mapping, design_status, impl_status, backlog)
    ("CORRECTION", "F-03", "TFAI-MVP-REV-CHATGPT-001", "OPEN_REDESIGNED_0.3R1", "M-04;M-05", "MVP-04;MVP-05",
     "FC-05.02;FC-05.03;FC-05.04;FC-05.05;FC-05.06;FC-05.07;FC-05.09;FC-05.10",
     "T05-03;T05-04;T05-14;T05-15;T05-16;T05-17;T05-18;T05-19;T05-22;T05-23;T05-24;T05-25;T05-26;T05-27;T05-28", "ASSERTION", "FSD_MVP_0.3R2_REDESIGNED", "NOT_IMPLEMENTED", "B-06"),
    ("CORRECTION", "F-04", "TFAI-MVP-REV-CHATGPT-001", "OPEN_REDESIGNED_0.3R1", "M-04;M-11", "MVP-04;MVP-11",
     "FC-04.02;FC-04.03;FC-04.04;FC-10.05",
     "T04-03;T04-04;T04-05;T04-06;T04-07;T04-16;T04-17;T04-18;T04-19;T04-20;T04-23;T04-24;T04-25;T04-28;T04-29;T04-30;T04-31;T11-09;T11-15;T11-16;T11-17", "ASSERTION", "FSD_MVP_0.3R3_REDESIGNED", "NOT_IMPLEMENTED", "B-07;B-19"),
    ("CORRECTION", "F-05", "TFAI-MVP-REV-CHATGPT-001", "OPEN_REDESIGNED_0.3R1", "M-08;M-09", "MVP-08;MVP-09",
     "FC-08.05;FC-08.06;FC-08.07;FC-08.08;FC-08.11",
     "T09-03;T09-04.1;T09-04.2;T09-12;T09-13;T09-14;T09-15;T09-16;T09-17;T09-18;T09-19;T09-20;T09-21", "ASSERTION", "FSD_MVP_0.3R2_REDESIGNED", "NOT_IMPLEMENTED", "B-10;B-17"),
    ("CORRECTION", "F-06", "TFAI-MVP-REV-CHATGPT-001", "OPEN_REDESIGNED_0.3R1", "M-11", "MVP-11",
     "FC-10.01;FC-10.02;FC-10.03;FC-10.04;FC-10.05;FC-10.10",
     "T11-03;T11-04;T11-05;T11-06;T11-08;T11-09;T11-10;T11-11;T11-12;T11-13;T11-14;T11-15;T11-16;T11-17", "ASSERTION", "FSD_MVP_0.3R3_REDESIGNED", "NOT_IMPLEMENTED", "B-19"),
    ("CORRECTION", "F-07", "TFAI-MVP-REV-CHATGPT-001", "OPEN_REDESIGNED_0.3R1", "M-02;M-04", "MVP-02;MVP-04",
     "FC-02.01;FC-02.05;FC-06.01;FC-06.03;FC-06.04;FC-06.05",
     "T02-09;T02-10;T04-12;T04-13;T04-21;T04-22;T04-26;T04-27", "ASSERTION", "DESIGN_RESOLVED_REV003", "NOT_IMPLEMENTED", "B-04;B-15"),
    ("CORRECTION", "F-08", "TFAI-MVP-REV-CHATGPT-001", "OPEN_APPLIED_0.3", "", "",
     "PROCESS_GOVERNANCE", "T01-04", "PROCESS", "FSD_MVP_0.3_APPLIED", "NOT_APPLICABLE", "B-21"),
    ("REVIEW_NOTE", "N-1", "TFAI-MVP-REV-CLAUDE-003", "RESOLVED_DESIGN_0.3", "M-12", "MVP-12",
     "PROCESS_GOVERNANCE", "T12-01.1;T12-01.2", "PROCESS", "FSD_MVP_0.3_RESOLVED", "IMPLEMENTED_BUILDER_TESTED", ""),
    ("REVIEW_NOTE", "N-2", "TFAI-MVP-REV-CLAUDE-003", "RESOLVED_DESIGN_0.3", "M-01", "MVP-01",
     "FC-01.08", "T01-04;T01-05;T01-22", "ASSERTION", "FSD_MVP_0.3_RESOLVED", "IMPLEMENTED_BUILDER_TESTED", "B-02"),
    ("QA_FINDING", "QA-S01-001", "CP-02-INTERIM@e1bc245", "OPEN_QA", "", "",
     "PROCESS_GOVERNANCE", "", "PROCESS", "NO_FUNCTIONAL_IMPACT", "NOT_APPLICABLE", ""),
    ("QA_FINDING", "QA-S01-002", "CP-02-INTERIM@e1bc245", "OPEN_QA", "", "",
     "PROCESS_GOVERNANCE", "", "PROCESS", "SOURCES_REGISTERED_PR3_PENDING_QA_CLOSURE", "NOT_APPLICABLE", ""),
    ("QA_FINDING", "QA-S01-003", "CP-02-INTERIM@e1bc245", "OPEN_QA", "M-12", "MVP-12",
     "FC-10.11", "T12-09", "ASSERTION", "CORRECTION_DESIGNED_0.3R1", "CORRECTION_NOT_IMPLEMENTED", "C-04"),
    ("QA_FINDING", "QA-S01-004", "CP-02-INTERIM@e1bc245", "OPEN_QA", "M-12", "MVP-12",
     "FC-10.09", "T12-07;T12-08;T12-12", "ASSERTION", "CORRECTION_DESIGNED_0.3R1", "CORRECTION_NOT_IMPLEMENTED", "C-03"),
    ("QA_FINDING", "QA-S01-005", "CP-02-INTERIM@e1bc245", "OPEN_QA", "M-01", "MVP-01",
     "FC-01.08", "T01-26;T01-30", "ASSERTION", "TRUST_BOUNDARY_CLARIFIED_0.3R1", "CORRECTION_NOT_IMPLEMENTED", "C-07"),
    ("QA_FINDING", "QA-S01-006", "CP-02-INTERIM@e1bc245", "OPEN_QA", "M-01", "MVP-01",
     "FC-01.08;FC-01.13", "T01-24;T01-29", "ASSERTION", "CORRECTION_DESIGNED_0.3R1", "CORRECTION_NOT_IMPLEMENTED", "C-01"),
    ("QA_FINDING", "QA-S01-007", "CP-02-INTERIM@e1bc245", "OPEN_QA", "M-01", "MVP-01",
     "FC-01.04;FC-01.05;FC-01.06", "T01-25", "ASSERTION", "CORRECTION_DESIGNED_0.3", "CORRECTION_NOT_IMPLEMENTED", "C-02"),
    ("QA_FINDING", "QA-S01-008", "CP-02-INTERIM@e1bc245", "OPEN_QA", "M-12", "MVP-12",
     "FC-10.11", "T12-10", "ASSERTION", "CORRECTION_DESIGNED_0.3", "CORRECTION_NOT_IMPLEMENTED", "C-05"),
    ("QA_FINDING", "QA-S01-009", "CP-02-INTERIM@e1bc245", "OPEN_QA", "M-12", "MVP-12",
     "FC-10.12", "T12-11", "ASSERTION", "CORRECTION_DESIGNED_0.3", "CORRECTION_NOT_IMPLEMENTED", "C-06"),
    ("QA_FINDING", "QA-S01-010", "CP-02-INTERIM@e1bc245", "OPEN_QA", "M-12", "MVP-12",
     "FC-01.01", "T12-01.1;T12-01.2", "ASSERTION", "INDEPENDENT_EXECUTION_REQUIRED", "IMPLEMENTED_BUILDER_TESTED", "C-09"),
    # revision 1: TFAI-MVP-REV-CHATGPT-002 findings
    ("REVIEW_FINDING", "FD03-01", "TFAI-MVP-REV-CHATGPT-002", "RESOLVED_DESIGN_REV004", "M-05", "MVP-05",
     "FC-01.07;FC-01.13;FC-05.06;FC-05.07;FC-05.09", "T05-22;T05-23;T05-24;T05-25", "ASSERTION", "CORRECTED_0.3R1_PENDING_DELTA_REVIEW", "NOT_IMPLEMENTED", "B-06;C-08"),
    ("REVIEW_FINDING", "FD03-02", "TFAI-MVP-REV-CHATGPT-002", "PARTIAL_REV004_CORRECTED_0.3R3", "M-04", "MVP-04",
     "FC-01.11;FC-04.02;FC-04.03", "T04-05;T04-19;T04-20;T04-23;T04-24;T04-25", "ASSERTION", "CORRECTED_0.3R1_PENDING_DELTA_REVIEW", "NOT_IMPLEMENTED", "B-07"),
    ("REVIEW_FINDING", "FD03-03", "TFAI-MVP-REV-CHATGPT-002", "RESOLVED_DESIGN_REV004", "M-09", "MVP-09",
     "FC-08.06;FC-08.08;FC-08.09;FC-08.11", "T09-16;T09-17;T09-18;T09-19;T09-20", "ASSERTION", "CORRECTED_0.3R1_PENDING_DELTA_REVIEW", "NOT_IMPLEMENTED", "B-10;B-17"),
    ("REVIEW_FINDING", "FD03-04", "TFAI-MVP-REV-CHATGPT-002", "PARTIAL_REV004_CORRECTED_0.3R3", "M-11", "MVP-11",
     "FC-10.01;FC-10.05;FC-10.10", "T11-06;T11-08;T11-11;T11-13;T11-14", "ASSERTION", "CORRECTED_0.3R1_PENDING_DELTA_REVIEW", "NOT_IMPLEMENTED", "B-19"),
    ("REVIEW_FINDING", "FD03-05", "TFAI-MVP-REV-CHATGPT-002", "RESOLVED_DESIGN_REV003", "M-04", "MVP-04",
     "FC-06.01;FC-06.02", "T04-21;T04-22;T04-26;T04-27", "ASSERTION", "CORRECTED_0.3R1_PENDING_DELTA_REVIEW", "NOT_IMPLEMENTED", "B-15"),
    ("REVIEW_FINDING", "FD03-06", "TFAI-MVP-REV-CHATGPT-002", "RESOLVED_DESIGN_REV003", "M-12", "MVP-12",
     "FC-10.09;FC-10.11", "T12-07;T12-08;T12-09;T12-12", "ASSERTION", "CORRECTED_0.3R1_PENDING_DELTA_REVIEW", "CORRECTION_NOT_IMPLEMENTED", "C-03;C-04"),
    ("REVIEW_FINDING", "FD03-07", "TFAI-MVP-REV-CHATGPT-002", "RESOLVED_DESIGN_REV003", "M-01", "MVP-01",
     "FC-01.07;FC-01.08;FC-01.13", "T01-24;T01-27;T01-29;T05-24", "ASSERTION", "CORRECTED_0.3R1_PENDING_DELTA_REVIEW", "CORRECTION_NOT_IMPLEMENTED", "C-01;C-08"),
    ("REVIEW_FINDING", "FD03-08", "TFAI-MVP-REV-CHATGPT-002", "RESOLVED_DESIGN_REV003", "M-01", "MVP-01",
     "FC-01.08", "T01-26;T01-30;T01-02.1;T01-04;T01-05;T01-22;T01-24", "ASSERTION", "CORRECTED_0.3R1_PENDING_DELTA_REVIEW", "CORRECTION_NOT_IMPLEMENTED", "C-07;C-09"),
    ("REVIEW_FINDING", "FD03-09", "TFAI-MVP-REV-CHATGPT-002", "RESOLVED_DESIGN_REV004", "", "",
     "PROCESS_GOVERNANCE", "T09-04.1;T09-04.2;T01-02.3;T01-02.4;T01-02.5;T12-09;T12-10;T12-11", "PROCESS", "CORRECTED_0.3R1_PENDING_DELTA_REVIEW", "NOT_APPLICABLE", "B-21"),
    ("REVIEW_FINDING", "FD03-10", "TFAI-MVP-REV-CHATGPT-002", "RESOLVED_DESIGN_REV003", "M-03", "MVP-03",
     "FC-03.02;FC-03.03", "T03-13", "ASSERTION", "CORRECTED_0.3R1_PENDING_DELTA_REVIEW", "NOT_IMPLEMENTED", "B-04;B-05"),
    # revision 2: TFAI-MVP-REV-CHATGPT-003 remaining findings
    ("REVIEW_FINDING", "D1", "TFAI-MVP-REV-CHATGPT-003", "RESOLVED_DESIGN_REV004", "M-05;M-11", "MVP-05;MVP-11",
     "FC-05.02;FC-05.06;FC-05.07;FC-10.05", "T05-22;T05-26;T05-27;T11-11", "ASSERTION", "CORRECTED_0.3R2_PENDING_DELTA_REVIEW", "NOT_IMPLEMENTED", "B-06;B-19"),
    ("REVIEW_FINDING", "D2", "TFAI-MVP-REV-CHATGPT-003", "PARTIAL_REV004_CORRECTED_0.3R3", "M-04", "MVP-04",
     "FC-04.02;FC-04.03", "T04-23;T04-28;T04-29", "ASSERTION", "CORRECTED_0.3R2_PENDING_DELTA_REVIEW", "NOT_IMPLEMENTED", "B-07"),
    ("REVIEW_FINDING", "D3", "TFAI-MVP-REV-CHATGPT-003", "RESOLVED_DESIGN_REV004", "M-09", "MVP-09",
     "FC-08.06;FC-08.08;FC-08.11;FC-10.10", "T09-18;T09-20;T09-21", "ASSERTION", "CORRECTED_0.3R2_PENDING_DELTA_REVIEW", "NOT_IMPLEMENTED", "B-10;B-11A"),
    ("REVIEW_FINDING", "D4", "TFAI-MVP-REV-CHATGPT-003", "PARTIAL_REV004_CORRECTED_0.3R3", "M-11", "MVP-11",
     "FC-10.05;FC-04.04", "T11-11;T11-15", "ASSERTION", "CORRECTED_0.3R2_PENDING_DELTA_REVIEW", "NOT_IMPLEMENTED", "B-19"),
    ("REVIEW_FINDING", "D5", "TFAI-MVP-REV-CHATGPT-003", "RESOLVED_DESIGN_REV004", "", "",
     "PROCESS_GOVERNANCE", "T05-14;T05-18;T05-28;T09-20;T01-29;T05-24", "PROCESS", "CORRECTED_0.3R2_PENDING_DELTA_REVIEW", "NOT_APPLICABLE", "B-11A"),
    # revision 3: TFAI-MVP-REV-CHATGPT-004 remaining findings
    ("REVIEW_FINDING", "D2-R", "TFAI-MVP-REV-CHATGPT-004", "OPEN_CORRECTED_0.3R3", "M-04", "MVP-04",
     "FC-04.02;FC-04.03", "T04-05;T04-23;T04-28;T04-29;T04-30;T04-31", "ASSERTION", "CORRECTED_0.3R3_PENDING_DELTA_REVIEW", "NOT_IMPLEMENTED", "B-07"),
    ("REVIEW_FINDING", "D4-R", "TFAI-MVP-REV-CHATGPT-004", "OPEN_CORRECTED_0.3R3", "M-11", "MVP-11",
     "FC-10.05;FC-04.03", "T11-15;T11-16;T11-17", "ASSERTION", "CORRECTED_0.3R3_PENDING_DELTA_REVIEW", "NOT_IMPLEMENTED", "B-19"),
]


def read(path):
    with path.open(newline="", encoding="utf-8") as fh:
        rd = csv.DictReader(fh)
        return rd.fieldnames, list(rd)


def write(path, fields, rows):
    with path.open("w", newline="", encoding="utf-8") as fh:
        w = csv.DictWriter(fh, fieldnames=fields, lineterminator="\n")
        w.writeheader()
        w.writerows(rows)


def fsd_fc_ids(text):
    """FC ids defined in the FSD: rows '| xx.yy …' under '### FC-xx' headings, and '| UI.nn' screen rows."""
    ids = set()
    section = None
    for line in text.splitlines():
        h = re.match(r"^### FC-(\d\d) ", line)
        if h:
            section = h.group(1)
            continue
        if line.startswith("## ") or line.startswith("### "):
            section = None
        r = re.match(r"^\| (\d\d)\.(\d\d) ", line)
        if r and section == r.group(1):
            ids.add(f"FC-{r.group(1)}.{r.group(2)}")
        u = re.match(r"^\| (UI\.\d\d) ", line)
        if u:
            ids.add(f"FC-{u.group(1)}")
    return ids


def expand_fc(ref, known):
    """Return concrete FC ids a reference denotes, or None for non-FC markers."""
    if ref in ("DISABLED", "PROCESS_GOVERNANCE", ""):
        return None
    if ref.endswith(".*"):
        pre = ref[:-1]
        hits = {k for k in known if k.startswith(pre)}
        if not hits:
            raise SystemExit(f"wildcard {ref} matches no FC")
        return hits
    m = re.match(r"^(FC-UI)\.(\d\d)-FC-UI\.(\d\d)$", ref)
    if m:
        return {f"FC-UI.{i:02d}" for i in range(int(m.group(2)), int(m.group(3)) + 1)}
    return {ref}


def main():
    fsd = FSD.read_text(encoding="utf-8")
    known_fc = fsd_fc_ids(fsd)
    t_fields, t_rows = read(TEST_IN)
    r_fields, r_rows = read(RTM_IN)
    by_id = {r["Test_ID"]: r for r in t_rows}
    assert len(by_id) == len(t_rows), "duplicate TEST ids in 0.2"

    # ---- TEST 0.3
    extra = ["Test_Level", "Pytest_Target", "Backlog_Ref", "Phase", "Change_0.3", "Evidence_Commit", "Independent_Status"]
    out = []
    for r in t_rows:
        r = dict(r)
        tid = r["Test_ID"]
        if tid in SPLIT_REPLACE:
            assert r["Execution_Status"] == "NOT_EXECUTED", tid
            for suf, stim, orc, fcs, bl in SPLIT_REPLACE[tid]:
                n = dict(r)
                n.update({"Test_ID": tid + suf, "Priority": "P0", "Stimulus": stim, "Expected_Oracle": orc, "FC_Refs": fcs,
                          "Test_Level": "SERVICE", "Pytest_Target": BACKLOG_TARGET[bl], "Backlog_Ref": bl, "Phase": phase_of(bl),
                          "Change_0.3": f"NEW_SPLIT_OF_{tid}_FD03-09", "Evidence_Commit": "", "Independent_Status": "NOT_EXECUTED"})
                out.append(n)
            continue
        change = "UNCHANGED"
        if tid in REVISED:
            change, stim, orc, fcs = REVISED[tid]
            if r["Execution_Status"] != "NOT_EXECUTED":
                raise SystemExit(f"refusing to revise executed row {tid}")
            r["Stimulus"], r["Expected_Oracle"], r["FC_Refs"] = stim, orc, fcs
        if tid in PRIORITY_P0:
            assert r["Priority"] == "P1" and r["Execution_Status"] == "NOT_EXECUTED"
            r["Priority"], change = "P0", PRIORITY_P0[tid]
        bl = backlog_of(tid)
        r["Test_Level"] = LEVEL_OVERRIDE.get(tid, LEVEL_DEFAULT[tid[:3]])
        r["Pytest_Target"] = EXECUTED_TARGET.get(tid) or ";".join(BACKLOG_TARGET[b] for b in bl.split(";"))
        r["Backlog_Ref"] = bl
        r["Phase"] = phase_of(bl)
        r["Change_0.3"] = change
        if tid in SUPERSEDE:
            r["Phase"] = "SUPERSEDED"
            r["Change_0.3"] = "SUPERSEDED_BY_" + "_".join(tid[:-2] + x[0] for x in SUPERSEDE[tid]) + "_FD03-09"
        r["Evidence_Commit"] = BUILDER_COMMIT if r["Actual_Result"] else ""
        r["Independent_Status"] = "NOT_EXECUTED"
        out.append(r)
        for suf, stim, orc, fcs, bl, tgt in SUPERSEDE.get(tid, ()):
            out.append({**{k: r[k] for k in t_fields}, "Test_ID": tid[:-2] + suf, "Stimulus": stim, "Expected_Oracle": orc,
                        "FC_Refs": fcs, "Execution_Status": "NOT_EXECUTED", "Actual_Result": "", "Test_Level": "HTTP",
                        "Pytest_Target": tgt, "Backlog_Ref": bl, "Phase": phase_of(bl), "Change_0.3": f"NEW_SPLIT_OF_{tid}_FD03-09",
                        "Evidence_Commit": "", "Independent_Status": "NOT_EXECUTED"})
    for (tid, grp, pri, pol, fx, stim, orc, reqs, fcs, lvl, tgt, bl) in NEW:
        if tid in by_id:
            raise SystemExit(f"new id {tid} collides")
        out.append({"Test_ID": tid, "Group": grp, "Priority": pri, "Polarity": pol, "Fixture_ID": fx, "Stimulus": stim,
                    "Expected_Oracle": orc, "Requirement_Refs": reqs, "Original_AT_Refs": "", "FC_Refs": fcs,
                    "Execution_Status": "NOT_EXECUTED", "Actual_Result": "", "Test_Level": lvl, "Pytest_Target": tgt,
                    "Backlog_Ref": bl, "Phase": phase_of(bl), "Change_0.3": "NEW", "Evidence_Commit": "", "Independent_Status": "NOT_EXECUTED"})
    ids = [r["Test_ID"] for r in out]
    assert len(set(ids)) == len(ids), "duplicate TEST ids in 0.3"

    # builder evidence preserved
    for r in out:
        old = by_id.get(r["Test_ID"])
        if old and old["Execution_Status"] != "NOT_EXECUTED":
            for k in ("Stimulus", "Expected_Oracle", "Execution_Status", "Actual_Result", "Priority"):
                assert r[k] == old[k], f"builder evidence changed for {r['Test_ID']} {k}"

    # FC references resolve
    for r in out:
        for ref in filter(None, r["FC_Refs"].split(";")):
            for fc in expand_fc(ref, known_fc) or ():
                if fc not in known_fc:
                    raise SystemExit(f"{r['Test_ID']}: unknown FC {fc}")

    write(TEST_OUT, t_fields + extra, out)
    status = {r["Test_ID"]: r["Execution_Status"] for r in out}

    # ---- RTM 0.3
    rtm_by_id = {r["Trace_ID"]: r for r in r_rows}
    link = {}
    for (tid, _g, _p, _po, _f, _s, _o, reqs, fcs, *_rest) in NEW:
        for req in reqs.split(";"):
            if re.match(r"^M-\d\d$", req) or req.startswith("QA-S01-"):
                continue
            row = rtm_by_id.get(req)
            if row is None:
                raise SystemExit(f"{tid}: requirement {req} not in RTM")
            if row["Disposition_0.2"] in ("DEFER", "SPLIT.C"):
                raise SystemExit(f"{tid}: requirement {req} is out of MVP scope ({row['Disposition_0.2']})")
            link.setdefault(req, []).append((tid, fcs))

    def exec_status(tests):
        vals = [(t, status[t]) for t in tests if t]
        for t, _ in vals:
            if t not in status:
                raise SystemExit(f"RTM references unknown test {t}")
        if not vals or all(s == "NOT_EXECUTED" for _, s in vals):
            return "NOT_EXECUTED"
        return ";".join(f"{t}:{s}" for t, s in vals)

    def impl_status(row):
        if row["Design_Status"] == "DEFERRED_NOT_DESIGNED":
            return "DEFERRED"
        if row["Record_Type"] == "ORIGINAL_AT":
            return "NOT_APPLICABLE"
        fcs = set()
        wildcard = False
        for ref in filter(None, row["FC_Refs"].split(";")):
            if ref.endswith(".*") or "-FC-" in ref:
                wildcard = True
                continue
            if ref in ("DISABLED", "PROCESS_GOVERNANCE"):
                continue
            fcs.add(ref)
        if not fcs and not wildcard:
            return "NOT_APPLICABLE"
        done = fcs & (IMPL | IMPL_CORR)
        if fcs and done == fcs and not wildcard:
            return "IMPLEMENTED_CORRECTION_PENDING" if fcs & IMPL_CORR else "IMPLEMENTED_BUILDER_TESTED"
        if done or (wildcard and "FC-01.*" in row["FC_Refs"]):
            return "PARTIALLY_IMPLEMENTED"
        return "NOT_IMPLEMENTED"

    def backlog(row):
        out_b = set()
        for ref in filter(None, row["FC_Refs"].split(";")):
            if ref in ("DISABLED", "PROCESS_GOVERNANCE"):
                continue
            if ref in FC_BACKLOG:
                out_b.update(FC_BACKLOG[ref].split(";"))
            elif ref[:5] in FC_PREFIX_BACKLOG:
                out_b.add(FC_PREFIX_BACKLOG[ref[:5]])
        return ";".join(sorted(out_b))

    new_rows = []
    for row in r_rows:
        row = dict(row)
        refs = [t for t in row["Test_Assertion_Refs"].split(";") if t]
        rewritten = []
        for t in refs:
            if t in SPLIT_REPLACE:
                rewritten += [t + x[0] for x in SPLIT_REPLACE[t]]
            else:
                rewritten.append(t)
                rewritten += [t[:-2] + x[0] for x in SUPERSEDE.get(t, ())]
        row["Test_Assertion_Refs"] = ";".join(rewritten)
        if row["Trace_ID"] in link:
            tests = [t for t in row["Test_Assertion_Refs"].split(";") if t]
            fcs = [f for f in row["FC_Refs"].split(";") if f]
            for tid, tfcs in link[row["Trace_ID"]]:
                if tid not in tests:
                    tests.append(tid)
                for f in tfcs.split(";"):
                    if f not in fcs:
                        fcs.append(f)
            row["Test_Assertion_Refs"] = ";".join(tests)
            row["FC_Refs"] = ";".join(fcs)
        if row["Design_Status"] in ("FSD_MVP_0.1_PROPOSED", "FSD_MVP_0.2_PROPOSED"):
            row["Design_Status"] = "FSD_MVP_0.3_CANDIDATE"
        row["Execution_Status"] = exec_status([t for t in row["Test_Assertion_Refs"].split(";") if t])
        row["Implementation_Status"] = impl_status(row)
        row["Backlog_Ref"] = backlog(row)
        assert row["Acceptance_Status"] == "NOT_ACCEPTED"
        new_rows.append(row)
    for (typ, tid, parent, disp, mreq, grp, fcs, tests, mapping, dstat, istat, bl) in NEW_RTM:
        if tid in rtm_by_id:
            raise SystemExit(f"RTM id {tid} collides")
        new_rows.append({"Record_Type": typ, "Trace_ID": tid, "Parent_ID": parent, "BRS_Line": "", "Disposition_0.2": disp,
                         "MVP_Requirement": mreq, "MVP_Test_Group": grp, "FC_Refs": fcs, "Test_Assertion_Refs": tests,
                         "Mapping_Level": mapping, "Design_Status": dstat,
                         "Execution_Status": exec_status([t for t in tests.split(";") if t]),
                         "Acceptance_Status": "NOT_ACCEPTED", "Implementation_Status": istat, "Backlog_Ref": bl})
    ids = [r["Trace_ID"] for r in new_rows]
    assert len(set(ids)) == len(ids), "duplicate RTM ids"
    # every RTM test reference resolves; every RTM FC resolves
    for row in new_rows:
        for t in filter(None, row["Test_Assertion_Refs"].split(";")):
            assert t in status, f"RTM {row['Trace_ID']} -> unknown test {t}"
        for ref in filter(None, row["FC_Refs"].split(";")):
            for fc in expand_fc(ref, known_fc) or ():
                assert fc in known_fc, f"RTM {row['Trace_ID']} -> unknown FC {fc}"
    write(RTM_OUT, r_fields + ["Implementation_Status", "Backlog_Ref"], new_rows)

    # ---- FSD cross-checks: every test id cited in the FSD exists; every new test is cited
    cited = set(re.findall(r"T\d\d-\d\d(?:\.\d)?", fsd))
    for g, a, b in re.findall(r"T(\d\d)-(\d\d)…(?:T\d\d-)?(\d\d)", fsd):  # ranges such as T04-16…T04-20
        cited.update(f"T{g}-{n:02d}" for n in range(int(a), int(b) + 1))
    unknown = {c for c in cited if c not in status and not any(s.startswith(c + ".") for s in status)}
    if unknown:
        raise SystemExit(f"FSD cites unknown tests: {sorted(unknown)}")
    uncited = [t for (t, *_r) in NEW if t not in cited]
    if uncited:
        raise SystemExit(f"new tests not cited in FSD: {uncited}")

    # ---- summary
    from collections import Counter
    pri = Counter(r["Priority"] for r in out)
    st = Counter(r["Execution_Status"] for r in out)
    n_new = sum(1 for r in out if r["Change_0.3"].startswith("NEW"))
    print(f"TEST 0.3: {len(out)} rows ({len(out) - n_new} carried from 0.2, {n_new} new incl. splits; "
          f"{len(SPLIT_REPLACE)} 0.2 row(s) replaced by splits); priority {dict(pri)}; builder {dict(st)}")
    print(f"TEST 0.3 changes: {dict(Counter(r['Change_0.3'] for r in out))}")
    print(f"TEST 0.3 phase: {dict(Counter(r['Phase'] for r in out))}; "
          f"P0 by phase: {dict(Counter(r['Phase'] for r in out if r['Priority'] == 'P0'))}")
    print(f"RTM 0.3: {len(new_rows)} rows ({len(r_rows)} carried, {len(NEW_RTM)} new); "
          f"record types {dict(Counter(r['Record_Type'] for r in new_rows))}")
    print(f"RTM implementation: {dict(Counter(r['Implementation_Status'] for r in new_rows))}")
    print(f"RTM rows gaining new assertions: {len(link)}; mapping levels unchanged")
    print(f"FSD FC ids parsed: {len(known_fc)}")


if __name__ == "__main__":
    sys.exit(main())
