#!/usr/bin/env python3
# HISTORICAL (Sprint 01 0.2 derivation, superseded by tools/derive_test_status.py for TEST/RTM 0.3; C-06).
# Not used by ops/evidence_run.sh. Kept unchanged for traceability of evidence/ (sprint01-builder-run-01).
"""Derive TEST 0.2 and RTM 0.2 candidates from the 0.1 baseline and an actual
pytest results file (evidence/test_results.json written by tests/conftest.py).

Rules (no fabricated coverage):
* PASS  - at least one executed test carries the ID and every such test passed;
* FAIL  - any executed test carrying the ID failed or errored;
* BLOCKED - the assertion (or sub-assertion) needs a module outside B-01..B-03;
* NOT_EXECUTED - everything else (unchanged from 0.1).

Usage: derive_test_status.py RESULTS_JSON TESTED_COMMIT OUT_DIR [SMOKE_LOG]

T12-01.1 additionally requires the fresh-install smoke log to end with SMOKE_OK.
"""
import csv
import json
import sys
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BASE = ROOT / "docs" / "baseline_0.1"

# Assertions split because part of the oracle needs a later module.
# key: original ID -> list of (suffix, stimulus, oracle, executed_tid or None, blocked_reason)
SPLITS = {
    "T01-02": [
        (".1", "USER-B requests CO-A company routes by forged ID via UI", "HTTP 404 identical to absent ID (no existence signal); audit DENY event", "T01-02", None),
        (".2", "USER-B requests CO-A source, proposal, export and file by forged ID via UI, API and direct file path", "HTTP 404 for every request; audit DENY event", None, "BLOCKED: sources/files (B-04), proposals (B-06) and export (B-20) not authorized in DEV-06A"),
    ],
    "T01-03": [
        (".1", "Runtime DB session with app.company_id=CO-B: SELECT CO-A row by PK; JOIN across companies; INSERT row scoped to CO-A", "0 rows; 0 rows; RLS WITH CHECK violation", "T01-03", None),
        (".2", "INSERT child row referencing CO-A parent", "Composite FK violation", None, "BLOCKED: no tenant parent-child table exists until B-04/B-05 (composite keys defined with those tables)"),
    ],
    "T01-07": [
        (".1", "CPA-AB creates CO-C; authority guard evaluated for proposal confirmation", "CO-C OWNER_PENDING; CPA membership only; guard denies E-AUTH-ROLE", "T01-07", None),
        (".2", "CPA-AB attempts proposal confirmation through the proposal route", "Denied E-AUTH-ROLE", None, "BLOCKED: proposal confirmation route (FC-05.05) is B-06"),
    ],
    "T01-08": [
        (".1", "Intended recipient OWNER-C authenticates and accepts one-use invitation", "OWNER-C Owner atomically; CO-C ACTIVE; invitation consumed; authority guard permits confirmation", "T01-08", None),
        (".2", "OWNER-C confirms a proposal", "Confirmation recorded", None, "BLOCKED: proposal confirmation (FC-05.05) is B-06"),
    ],
    "T12-01": [
        (".1", "Fresh native install from pinned instructions (venv + hash-locked deps + PostgreSQL 17); run smoke suite", "Boot succeeds; smoke passes", "T12-01", None),
        (".2", "Fresh install with Docker Compose", "Boot succeeds; smoke passes", None, "NOT_EXECUTED: Docker Hub/PGDG unreachable from the development workspace (allowlist); compose.yaml defined only"),
    ],
}
WHOLE_BLOCKED = {
    "T01-06": "BLOCKED: source upload and hashing (FC-02.01) is B-04",
}
NEW_ROWS = [
    # Test_ID, Priority, Polarity, Stimulus, Oracle, Req refs, FC refs
    ("T01-14", "P0", "POS", "Clean install; inspect catalog", "Role attributes per FSD §3A.1; RLS enabled+forced on all tenant tables; no PUBLIC policy or EXECUTE; definer functions owned by tfai_svc with fixed search_path; tfai_app owns nothing", "M-01;NFR-001;F-01", "FC-01.08"),
    ("T01-15", "P0", "NEG", "Runtime role issues INSERT/UPDATE/DELETE on company, membership, entitlement; UPDATE/DELETE/TRUNCATE on audit (also as superuser)", "Permission denied; audit append-only trigger E-AUDIT-APPEND-ONLY", "M-01;F-01", "FC-01.08;FC-09.03"),
    ("T01-16", "P0", "NEG", "User without entitlement, CPA entitlement, Owner without entitlement create companies; self-grant entitlement; Operator revokes entitlement", "E-AUTH-ENTITLEMENT; INSERT denied; revocation effective; OPERATOR audit", "M-01;F-02", "FC-01.02;FC-01.03;FC-01.04"),
    ("T01-17", "P0", "POS", "Entitled user creates first company", "Company ACTIVE; caller sole OWNER (COMPANY_CREATOR); audit COMPANY_CREATED", "M-01;F-01;F-02", "FC-01.03"),
    ("T01-18", "P1", "POS", "Owner, User, CPA and non-member list members and invitations", "All members list members; only Owner manages; invitations visible to Owner/creator only; token hash unreadable; non-member 0 rows", "M-01;F-01", "FC-01.06;FC-01.07"),
    ("T01-19", "P0", "NEG", "Function calls with wrong company context, non-Owner, revoked Owner, no/malformed context, role without EXECUTE, bad token/TTL", "E-NOT-FOUND / E-AUTH-ROLE / E-AUTH-REQUIRED / E-INPUT-*; permission denied for Operator role", "M-01;F-01", "FC-01.05;FC-01.06;FC-01.07"),
    ("T01-20", "P0", "NEG", "Two Owners revoke each other (and themselves) concurrently; superuser direct revocation of all Owners", "Second transaction blocks on company lock then fails; exactly 1 ACTIVE Owner; backstop rejects ownerless ACTIVE company at COMMIT", "M-01;F-01", "FC-01.07"),
    ("T01-21", "P0", "NEG", "Protected actions in OWNER_PENDING workspace (matrix and forged-Owner DB path)", "Only draft preparation permitted; E-WS-PENDING / E-AUTH-ROLE", "M-01;M-05;F-02", "FC-01.12;FC-01.06;FC-01.07"),
    ("T01-22", "P0", "NEG", "Malformed or forged app.user_id / app.company_id at DB layer", "0 rows; no cast error; helper returns NULL", "M-01;NFR-001;F-01", "FC-01.08"),
    ("T01-23", "P1", "NEG", "Non-loopback ALLOWED_HOSTS; Compose port publication", "System check tfai.E001; ports published on 127.0.0.1 only", "M-12;NFR-002", "FC-01.09"),
]


def load_results(path):
    data = json.loads(Path(path).read_text())
    by_tid = defaultdict(list)
    for r in data["results"]:
        for tid in r["tids"]:
            by_tid[tid].append(r)
    return data, by_tid


def status_of(tid, by_tid):
    runs = by_tid.get(tid, [])
    if not runs:
        return "NOT_EXECUTED", ""
    failed = [r for r in runs if r["outcome"] != "passed"]
    st = "FAIL" if failed else "PASS"
    return st, f"{st}: {len(runs) - len(failed)}/{len(runs)} tests passed"


def main(results_json, commit, out_dir, smoke_log=None):
    data, by_tid = load_results(results_json)
    if data["exitstatus"] != 0 and not any(r["outcome"] != "passed" for r in data["results"]):
        sys.exit("pytest exit status non-zero without recorded failure: refusing to derive")
    out = Path(out_dir)
    suffix = f" (commit {commit[:12]}, run {data['run']}, PostgreSQL 17.12)"

    rows = list(csv.DictReader((BASE / "TFAI_TEST_MVP_0.1_Candidate.csv").open(encoding="utf-8")))
    fields = list(rows[0].keys())
    new, status = [], {}
    for row in rows:
        tid = row["Test_ID"]
        if tid in SPLITS:
            for sfx, stim, oracle, exec_tid, reason in SPLITS[tid]:
                r = dict(row, Test_ID=tid + sfx, Stimulus=stim, Expected_Oracle=oracle)
                if exec_tid:
                    st, res = status_of(exec_tid, by_tid)
                    if tid == "T12-01":
                        ok = smoke_log and Path(smoke_log).read_text().rstrip().endswith("SMOKE_OK")
                        if not ok:
                            st = "FAIL" if st == "PASS" else st
                        res += "; fresh-install smoke " + ("SMOKE_OK" if ok else "FAILED/MISSING")
                    r["Execution_Status"], r["Actual_Result"] = st, (res + suffix) if res else ""
                else:
                    st = reason.split(":")[0]
                    r["Execution_Status"], r["Actual_Result"] = st, reason
                status[tid + sfx] = r["Execution_Status"]
                new.append(r)
            continue
        if tid in WHOLE_BLOCKED:
            row["Execution_Status"], row["Actual_Result"] = "BLOCKED", WHOLE_BLOCKED[tid]
        elif tid in by_tid:
            st, res = status_of(tid, by_tid)
            row["Execution_Status"], row["Actual_Result"] = st, res + suffix
        status[tid] = row["Execution_Status"]
        new.append(row)
    for tid, pri, pol, stim, oracle, reqs, fcs in NEW_ROWS:
        st, res = status_of(tid, by_tid)
        new.append({"Test_ID": tid, "Group": "MVP-01", "Priority": pri, "Polarity": pol, "Fixture_ID": "FX-M01",
                    "Stimulus": stim, "Expected_Oracle": oracle, "Requirement_Refs": reqs, "Original_AT_Refs": "",
                    "FC_Refs": fcs, "Execution_Status": st, "Actual_Result": (res + suffix) if res else ""})
        status[tid] = st
    split_tids = {x[3] for v in SPLITS.values() for x in v if x[3]}
    unknown = set(by_tid) - {r["Test_ID"] for r in new} - split_tids
    if unknown:
        sys.exit(f"results reference IDs with no TEST row: {sorted(unknown)}")
    with (out / "TFAI_TEST_MVP_0.2_Candidate.csv").open("w", newline="", encoding="utf-8") as fh:
        w = csv.DictWriter(fh, fieldnames=fields, lineterminator="\n")
        w.writeheader()
        w.writerows(new)

    # RTM: carry execution status of referenced assertions; acceptance stays NOT_ACCEPTED.
    rtm = list(csv.DictReader((BASE / "TFAI_RTM_MVP_0.1_Candidate.csv").open(encoding="utf-8")))
    rfields = list(rtm[0].keys())
    expand = {tid: [tid + x[0] for x in v] for tid, v in SPLITS.items()}
    for r in rtm:
        refs = [x for x in r["Test_Assertion_Refs"].split(";") if x]
        refs = [y for x in refs for y in expand.get(x, [x])]
        r["Test_Assertion_Refs"] = ";".join(refs)
        if any(x.startswith(("T01-", "T12-01")) for x in refs) or any(
            f in r["FC_Refs"] for f in ("FC-01.01", "FC-01.03", "FC-01.04", "FC-01.05", "FC-01.06", "FC-01.07", "FC-01.08", "FC-01.09")
        ):
            r["Design_Status"] = "FSD_MVP_0.2_PROPOSED"
        executed = [f"{x}:{status[x]}" for x in refs if status.get(x, "NOT_EXECUTED") != "NOT_EXECUTED"]
        if executed:
            pending = [x for x in refs if status.get(x, "NOT_EXECUTED") == "NOT_EXECUTED"]
            r["Execution_Status"] = ";".join(executed + [f"{x}:NOT_EXECUTED" for x in pending])
    for trace, finding, tests in (
        ("F-01", "REV-CHATGPT-001 F-01 tenancy RLS/bootstrap correction", "T01-01;T01-03.1;T01-04;T01-05;T01-14;T01-15;T01-17;T01-18;T01-19;T01-20;T01-22"),
        ("F-02", "REV-CHATGPT-001 F-02 creation entitlement and account path correction", "T01-07.1;T01-08.1;T01-09;T01-16;T01-17;T01-21"),
    ):
        refs = tests.split(";")
        rtm.append({"Record_Type": "CORRECTION", "Trace_ID": trace, "Parent_ID": "TFAI-MVP-REV-CHATGPT-001",
                    "BRS_Line": "", "Disposition_0.2": "RETAIN", "MVP_Requirement": "M-01;M-05",
                    "MVP_Test_Group": "MVP-01", "FC_Refs": "FC-01.01;FC-01.02;FC-01.03;FC-01.04;FC-01.05;FC-01.06;FC-01.07;FC-01.08;FC-01.12",
                    "Test_Assertion_Refs": tests, "Mapping_Level": "ASSERTION", "Design_Status": "FSD_MVP_0.2_PROPOSED",
                    "Execution_Status": ";".join(f"{x}:{status[x]}" for x in refs), "Acceptance_Status": "NOT_ACCEPTED"})
    with (out / "TFAI_RTM_MVP_0.2_Candidate.csv").open("w", newline="", encoding="utf-8") as fh:
        w = csv.DictWriter(fh, fieldnames=rfields, lineterminator="\n")
        w.writeheader()
        w.writerows(rtm)

    summary = defaultdict(int)
    for st in status.values():
        summary[st] += 1
    print(json.dumps({"tested_commit": commit, "run": data["run"], "status_counts": dict(summary)}, indent=1))


if __name__ == "__main__":
    main(*sys.argv[1:5])
