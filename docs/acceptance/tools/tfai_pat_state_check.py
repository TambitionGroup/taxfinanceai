#!/usr/bin/env python3
"""TFAI-PAT-P1 AT-F03 (KI-20): read-only check of the production admission state against expected values
taken from Git and from Cloudflare, never from the database under test.

Run by the Owner in the Ubuntu terminal after `source ~/tfai-neon-env.sh` (Operator role tfai_migrator):

    python3 tfai_pat_state_check.py \
        --release-record ~/taxfinanceai/release/20261205T024244Z-a60656/TFAI_Release_Record.json \
        --worker-version-id <Version ID shown by: cd ~/taxfinanceai/worker && npx wrangler deployments list>

Everything runs in one READ ONLY transaction over TLS (rolled back). It prints no secret; it prints
operational identifiers (instance uid, record ids, hashes): sanitize them before publishing the output (plan §1.6). Exit 0 = PAT_STATE_OK, 1 = PAT_STATE_FAIL, 2 = cannot run.
"""
import argparse
import json
import os
import sys

EXPECTED_FIXED = {  # from Git (tag v0.1.0-phase1) and recorded Owner decisions; not from the database
    "data_class": "REAL",
    "mode": "NORMAL",
    "schema_head": 4,
    "deploy_epoch": 1,
    "waiver_decision_ref": "TFAI-DEC-MVP-DEV-06H",
}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--release-record", required=True)
    ap.add_argument("--worker-version-id", required=True, help="from `npx wrangler deployments list` (Cloudflare)")
    a = ap.parse_args()
    try:
        import psycopg
    except ImportError:
        print("PAT_STATE_CANNOT_RUN psycopg not importable (activate the TaxFinanceAI virtualenv)")
        return 2
    rec = json.load(open(os.path.expanduser(a.release_record), encoding="utf-8"))
    exp = dict(EXPECTED_FIXED)
    exp.update(release_id=rec["release_id"], tested_commit=rec["tested_commit"],
               worker_src_sha256=rec["worker_release"]["src_sha256"],
               contract_digest=rec["contract"]["tool_catalogue_digest"], worker_version_id=a.worker_version_id)
    need = ["TFAI_DB_HOST", "TFAI_DB_NAME", "TFAI_OPERATOR_DB_USER", "TFAI_OPERATOR_DB_PASSWORD"]
    missing = [n for n in need if not os.environ.get(n)]
    if missing:
        print("PAT_STATE_CANNOT_RUN missing environment: " + ", ".join(missing) + " (source ~/tfai-neon-env.sh)")
        return 2
    conn = psycopg.connect(host=os.environ["TFAI_DB_HOST"], port=os.environ.get("TFAI_DB_PORT", "5432"),
                           dbname=os.environ["TFAI_DB_NAME"], user=os.environ["TFAI_OPERATOR_DB_USER"],
                           password=os.environ["TFAI_OPERATOR_DB_PASSWORD"], sslmode="require", connect_timeout=15)
    fails = []

    def check(label, got, want):
        ok = got == want
        print(("OK    " if ok else "FAIL  ") + f"{label}: {got!r}" + ("" if ok else f" (expected {want!r})"))
        if not ok:
            fails.append(label)

    with conn:
        conn.read_only = True
        with conn.cursor() as cur:
            cur.execute("SHOW transaction_read_only")
            check("transaction read only", cur.fetchone()[0], "on")
            cur.execute("SELECT current_user, ssl FROM pg_stat_ssl WHERE pid = pg_backend_pid()")
            user, ssl = cur.fetchone()
            check("role", user, os.environ["TFAI_OPERATOR_DB_USER"])
            check("tls", ssl, True)
            cur.execute("SELECT public.tfai_op_admission_state()")
            st = cur.fetchone()[0]
            i, d, c, w = st["instance"], st.get("deployment") or {}, st.get("compliance") or {}, st.get("phase1_waiver")
            for k in ("data_class", "mode", "schema_head", "deploy_epoch"):
                check(f"instance {k}", i.get(k), exp[k])
            check("instance contract digest", i.get("contract_digest"), exp["contract_digest"])
            check("latest deployment release", d.get("release_id"), exp["release_id"])
            check("latest deployment tested commit", d.get("tested_commit"), exp["tested_commit"])
            check("latest deployment Worker source sha256", d.get("worker_src_sha256"), exp["worker_src_sha256"])
            check("latest deployment Worker version (Cloudflare)", d.get("worker_version_id"), exp["worker_version_id"])
            check("latest deployment epoch", d.get("deploy_epoch"), exp["deploy_epoch"])
            print(f"INFO  latest deployment id {d.get('id')} recorded_at {d.get('recorded_at')}")
            print(f"INFO  latest compliance event id {c.get('id')}")
            check("phase-1 waiver present", w is not None, True)
            if w:
                check("phase-1 waiver decision", w.get("decision_ref"), exp["waiver_decision_ref"])
                check("phase-1 waiver instance", w.get("instance_uid"), i.get("instance_uid"))
                print(f"INFO  phase-1 waiver id {w.get('id')} recorded_at {w.get('recorded_at')}")
            cur.execute("SELECT id, admitted_at, release_id, deployment_id, compliance_event_id, deploy_epoch,"
                        " contract_digest, drill_receipt_id IS NULL, backup_attestation_id IS NULL, instance_uid::text"
                        " FROM public.tfai_admission ORDER BY admitted_at")
            rows = cur.fetchall()
            check("admission records", len(rows), 1)
            if rows:
                r = rows[-1]
                check("admission release", r[2], exp["release_id"])
                check("admission epoch", r[5], exp["deploy_epoch"])
                check("admission contract digest", r[6], exp["contract_digest"])
                check("admission without drill and attestation (waiver route)", (r[7], r[8]), (True, True))
                check("admission instance", r[9], str(i.get("instance_uid")))
                check("admission compliance event is the latest", r[4], c.get("id"))
                print(f"INFO  admission id {r[0]} admitted_at {r[1]} deployment_id {r[3]}"
                      f" (the REAL deployment may be recorded after the admission)")
        conn.rollback()
    print("PAT_STATE_OK" if not fails else "PAT_STATE_FAIL " + "; ".join(fails))
    return 0 if not fails else 1


if __name__ == "__main__":
    sys.exit(main())
