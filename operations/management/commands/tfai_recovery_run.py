"""Operator CLI of the recovery runbook after a loss, and of its drill (WP-09b; TFAI-BDR-S3-001 §§11, 12; docs/runbook/TFAI_Runbook.md;
OPS-003, OPS-009, NFR-006, NFR-015). One drill file (--drill) takes the state, the times and the result of every step. Actions in the
order of the runbook, all of them on the recovery workstation:

  before      from time to time while the installation works, right after a backup set: its results and the lineage of 20 transactions
              of each company, by ids and hashes, to --out. Keep the file beside the offline key. It is the only action that reads the
              database in use
  choose      steps 1 and 2: the recovery point from the sets in --folder (the newest RESTORE_VERIFIED one, else the newest complete one;
              --at a time, or --set). Makes the drill file and starts the clock. --recovery: not a drill, a real loss
  restore     steps 3 to 11 with --key-file: as tfai_recover restore, into the fresh database of TFAI_RECOVER_TARGET_URL
  config      step 12: channel key, Google identity, agent; the Worker secrets that are set (--secret NAME, one for each); the key of the
              social insurance numbers against its mark in the database (--sin-key-file)
  references  step 13: the result of tfai_source_sweep --restore for every company
  compute     step 14: balances, approvals, reports, reconciliations and lineage computed again; --before compares them with the record
              made before the loss
  open        step 15: what may have happened in the ledger or bank and is not known here. A list for the user, never a failure
  intake      step 16: a dry run of the intake over local copies of the Inbox folders (--inbox COMPANY=FOLDER, one for each company)
  companies   step 17: the companies released (company_release) and the ones kept frozen, each with the step that found the reason.
              --release: first release every company without an outside ledger whose files were looked at and that no step left open
  finish      the measured RPO (--lost-at) and RTO; with steps 1 to 17 passed the record goes beside the set as
              <set>.RESTORE_VERIFIED.json. --record: also mark the set in the database in use

The steps from restore on read the restored database only. A step that does not pass answers DRILL_STEP_FAILED with what is open and
ends with an error; correct it and run the step again."""
import json
from pathlib import Path

from django.core.management.base import BaseCommand, CommandError
from django.db import DatabaseError, connections, transaction

from operations import recover, recovery_run as steps
from operations.management.commands.tfai_bk import _bk_write
from tenancy.operator import operator_alias

ACTIONS = ("before", "choose", "restore", "config", "references", "compute", "open", "intake", "companies", "finish")
STEP = {"config": 12, "references": 13, "compute": 14, "open": 15, "intake": 16, "companies": 17}


class Command(BaseCommand):
    help = "Run and record the steps of a recovery or of a recovery drill (Operator CLI only)."

    def add_arguments(self, parser):
        parser.add_argument("action", choices=ACTIONS)
        parser.add_argument("--drill", help="the drill file (made by choose)")
        parser.add_argument("--folder", help="choose, restore, finish: local copy of TFAI-Backups (or its parent folder)")
        parser.add_argument("--set", help="choose: this set instead of the newest proven one")
        parser.add_argument("--at", help="choose: the last moment that was still good, with its offset")
        parser.add_argument("--by", help="choose: who runs it")
        parser.add_argument("--recovery", action="store_true", help="choose: a real loss, not a drill")
        parser.add_argument("--key-file", help="restore: ASCII-armored OpenPGP private key (offline key, BDR §8)")
        parser.add_argument("--passphrase-file")
        parser.add_argument("--storage-limit-bytes", type=int)
        parser.add_argument("--secret", action="append", default=[], help="config: the name of a Worker secret that is set")
        parser.add_argument("--sin-key-file", action="append", default=[])
        parser.add_argument("--before", help="compute: the record made before the loss")
        parser.add_argument("--inbox", action="append", default=[], metavar="COMPANY=FOLDER")
        parser.add_argument("--release", action="store_true", help="companies: release the companies without an outside ledger first")
        parser.add_argument("--lost-at", help="finish: when the installation was lost (default: the start of the recovery)")
        parser.add_argument("--record", action="store_true", help="finish: mark the set in the database in use")
        parser.add_argument("--out", help="before: the file to write")

    def handle(self, *args, **o):
        try:
            tag, res = getattr(self, "do_" + o["action"], self.step)(o)
        except recover.RecoverError as e:
            raise CommandError(str(e)) from None
        self.stdout.write(tag)
        self.stdout.write(json.dumps(res, sort_keys=True, default=str))
        if tag == "DRILL_STEP_FAILED":
            raise CommandError(f"E-RECOVER-STEP: step {STEP[o['action']]} ({steps.STEPS[STEP[o['action']]]}) did not pass")

    def need(self, o, *names):
        for n in names:
            if not o[n]:
                raise recover.RecoverError(f"E-RECOVER-INPUT: --{n.replace('_', '-')} is required")

    def do_before(self, o):
        self.need(o, "out")
        alias = operator_alias()
        try:
            with transaction.atomic(using=alias), connections[alias].cursor() as cur:
                cur.execute("SELECT instance_uid::text FROM tfai_instance WHERE id = 1")
                rec = steps.before(cur, cur.fetchone()[0])
        except DatabaseError as exc:
            raise CommandError(f"E-RECOVER-DB: {exc}") from None
        Path(o["out"]).write_text(json.dumps(rec, indent=1, sort_keys=True) + "\n", encoding="utf-8")
        return "RECORDED_BEFORE", {"file": o["out"], "taken_at": rec["taken_at"],
                                   "companies": {c: len(v["lineage"]) for c, v in rec["companies"].items()}}

    def do_choose(self, o):
        self.need(o, "folder", "drill", "by")
        return "RECOVERY_POINT", steps.choose(o["folder"], o["drill"], at=o["at"], set_ref=o["set"],
                                              kind="RECOVERY" if o["recovery"] else "DRILL", by=o["by"])

    def do_restore(self, o):
        self.need(o, "folder", "drill", "key_file")
        d = steps.Drill(o["drill"])
        done = []

        def passed(*numbers):
            d.step(numbers, "PASSED")
            done.extend(numbers)

        try:
            res = recover.restore(o["folder"], d.rec["set_id"], o["key_file"], o["passphrase_file"],
                                  storage_limit=o["storage_limit_bytes"], passed=passed)
        except recover.RecoverError as e:
            d.step([(done or [2])[-1] + 1], "FAILED", {"error": str(e)})
            raise
        return "RESTORE_VERIFIED", res

    def step(self, o):
        d = steps.Drill(o["drill"])
        action = o["action"]
        args = {"config": [o["secret"], o["sin_key_file"]], "compute": [o["before"]], "intake": [self.inboxes(o["inbox"])]}.get(action, [])
        check = {"open": steps.outside}.get(action) or getattr(steps, action)
        now = steps.release(d) if o["release"] and action == "companies" else None
        ok, res = steps.run(d, STEP[action], check, *args)
        if now:
            res = {**res, "release": now["companies"]}
        return ("DRILL_STEP_PASSED" if ok else "DRILL_STEP_FAILED"), res

    def inboxes(self, pairs):
        out = {}
        for p in pairs:
            cid, sep, folder = p.partition("=")
            if not sep or not folder:
                raise recover.RecoverError("E-RECOVER-INPUT: --inbox COMPANY=FOLDER")
            out[cid.strip()] = folder
        return out

    def do_finish(self, o):
        self.need(o, "folder", "drill")
        rec = steps.finish(steps.Drill(o["drill"]), o["folder"], o["lost_at"])
        res = {k: rec[k] for k in ("set_id", "kind", "by", "result", "measured", "file")}
        if o["record"]:
            got = _bk_write(operator_alias(), "SELECT tfai_bk.drill_record(%s::jsonb)", [json.dumps({k: v for k, v in rec.items() if k != "file"})], None, None)
            if not got["ok"]:
                raise CommandError(f"{got['code']}: the set is not marked in the database in use; the drill record is beside the set")
            res["recorded"] = got["restore_verified_at"]
        return "DRILL_PASSED", res
