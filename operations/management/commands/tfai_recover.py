"""Operator CLI for the recovery of TFAI-BACKUP-3 sets (FSD 1.0 FU-8, FU-33 (b) step 3; TFAI-BDR-S3-001 §§8 to 11;
OPS-015; OPS-003 and NFR-006 mechanism). Runs on the Operator's workstation with a local copy of the Drive folder
TFAI-Backups and the offline private key; never on the Worker. Actions:

  list            the sets in --folder (markers and manifests only, newest first)
  verify          one set (--set): marker, manifest SHA-256, strict manifest schema, part numbering, strict file list,
                  every ciphertext SHA-256 (BDR §11 steps 2 and 3); no key needed
  decrypt         verify, then every part decrypted with --key-file (and --passphrase-file) in a private temporary
                  directory and checked against the manifest (steps 4 to 6); the plaintext is removed afterwards
  restore         decrypt, then restore into the fresh isolated database named by TFAI_RECOVER_TARGET_URL (as the
                  release table owner tfai_migrator; steps 7 to 11). The target is checked first and used once: a
                  failed restore marks it FAILED, and it is dropped and created again, never reused
  verify-company  restore, with the per-table row counts and content hashes of --company computed in the target
                  before its reinitialization (FU-33 step 3). --company may be repeated: every named company is
                  compared in the one restore (the QA phase RESTORE of release/qa/qa_run.sh compares each company
                  of the set). With --reset-request the set and the company are the
                  request's (a different --set or --company is refused before the restore), and the record is submitted
                  to the database in use (tfai_bk.reset_verify): equal to the request's snapshot, the request is
                  VERIFIED; otherwise, and on a damaged or undecryptable set, a wrong key or a failed restore, the
                  request is aborted (ABORTED_BACKUP_UNVERIFIED). Before the record is submitted, the company's
                  readable copy <set>.<company>.readable.zip is written beside the set's folder (FU-33 (b)); the record
                  names it, and K3 verifies no request without it. A copy that cannot be written (E-RECOVER-COPY,
                  E-EXPORT-SECRET) submits nothing: the request waits, and its 24-hour deadline still runs
  restore-company one --company of the set back into the installation that made it (TFAI_RECOVER_TARGET_URL names the
                  database in use, as tfai_migrator; TFAI-DEC-NEXT-006), without touching the others: its rows are those of
                  the set again, every other row is compared before and after. The logs and the present rights stay.
                  Without --confirm it is a rehearsal: everything is done, compared and undone. Refused for a set of
                  another release or installation, and while entries of the company are in no complete set (--unsaved)

--out writes the verification record (TFAI-RESTORE-VERIFICATION-1) to a file. The target's password is read from the
environment only, never from the command line. The restore never touches the database in use: the target must be empty
and is refused when it is the installation the set came from. Only two actions write to the database in use:
verify-company --reset-request, the state of that request (through the Operator functions tfai_bk.reset_verify and
tfai_bk.reset_abort), and restore-company --confirm, which replaces the rows of the one named company."""
import json
from pathlib import Path

from django.core.management.base import BaseCommand, CommandError

from operations import recover
from operations.management.commands.tfai_bk import _bk_read, _bk_write, _request_id, reset_abort, reset_verify
from tenancy.operator import operator_alias

ACTIONS = ("list", "verify", "decrypt", "restore", "verify-company", "restore-company")
TAGS = {"list": "SETS", "verify": "SET_VERIFIED", "decrypt": "SET_DECRYPTED", "restore": "RESTORE_VERIFIED",
        "verify-company": "COMPANY_RESTORE_VERIFIED", "restore-company": "COMPANY_RESTORED"}
# FU-33 (b) step 3: a failure of the backup set or of its restore aborts the reset request it was made for (a damaged,
# missing or undecryptable part, a wrong key, a set that does not list the release's tables, a failed or unequal
# restore). An Operator mistake that says nothing about the set (another folder, a missing argument, a target that is
# not empty or not this release, capacity, an unknown commit outcome) leaves the request waiting.
ABORT_CODES = {"E-RECOVER-MARKER", "E-RECOVER-FILES", "E-RECOVER-MANIFEST", "E-RECOVER-CHECKSUM", "E-RECOVER-KEY",
               "E-RECOVER-DECRYPT", "E-RECOVER-PLAINTEXT", "E-BK-COVERAGE", "E-RECOVER-FAILED", "E-RECOVER-VERIFY"}


class Command(BaseCommand):
    help = "Read, decrypt and restore TFAI-BACKUP-3 sets into a fresh isolated database (Operator CLI only)."

    def add_arguments(self, parser):
        parser.add_argument("action", choices=ACTIONS)
        parser.add_argument("--folder", required=True, help="local copy of TFAI-Backups (or its parent folder)")
        parser.add_argument("--set", help="set id, or the path of the set's folder")
        parser.add_argument("--key-file", help="ASCII-armored OpenPGP private key (offline key, BDR §8)")
        parser.add_argument("--passphrase-file")
        parser.add_argument("--company", action="append",
                            help="company id (verify-company); repeat it to compare several companies in one restore")
        parser.add_argument("--storage-limit-bytes", type=int,
                            help="refuse the restore when the target cluster would exceed this size (E-RECOVER-CAPACITY)")
        parser.add_argument("--out", help="write the verification record to this file")
        parser.add_argument("--confirm", metavar="COMPANY", help="restore-company: the company id again; without it nothing is kept")
        parser.add_argument("--unsaved", action="store_true", help="restore-company: what is newer than the newest complete set may be lost")
        parser.add_argument("--reset-request", help="verify-company: the reset request whose backup set is verified")

    def handle(self, *args, **o):
        action = o["action"]
        request = None
        if o["reset_request"]:
            if action != "verify-company":
                raise CommandError("E-RESET-INPUT: --reset-request goes with verify-company only")
            request = self.reset_request(o)
        try:
            if action != "list" and not o["set"]:
                raise recover.RecoverError("E-RECOVER-SET: --set is required")
            if action in ("decrypt", "restore", "verify-company", "restore-company") and not o["key_file"]:
                raise recover.RecoverError("E-RECOVER-KEY: --key-file is required")
            if action == "verify-company" and not o["company"]:
                raise recover.RecoverError("E-BK-COMPANY: --company is required")
            if action == "restore-company" and len(o["company"] or []) != 1:
                raise recover.RecoverError("E-BK-COMPANY: exactly one --company is required")
            if action == "list":
                res = recover.list_sets(o["folder"])
            elif action == "verify":
                res = recover.summary(recover.read_set(o["folder"], o["set"]))
            elif action == "decrypt":
                res = recover.check_decrypt(o["folder"], o["set"], o["key_file"], o["passphrase_file"])
            elif action == "restore-company":
                res = recover.restore_company(o["folder"], o["set"], o["key_file"], o["passphrase_file"], o["company"][0], o["confirm"], o["unsaved"])
            else:
                try:
                    res = recover.restore(o["folder"], o["set"], o["key_file"], o["passphrase_file"],
                                          companies=o["company"] if action == "verify-company" else [],
                                          storage_limit=o["storage_limit_bytes"], readable_copy=bool(request))
                except recover.RecoverError as e:
                    code = str(e).split(":", 1)[0]
                    if request and code in ABORT_CODES:
                        reset_abort(operator_alias(), request, code, str(e))
                    raise
        except recover.RecoverError as e:
            raise CommandError(str(e)) from None
        text = json.dumps(res, sort_keys=True, default=str)
        if o["out"]:
            Path(o["out"]).write_text(text + "\n", encoding="utf-8")
        self.stdout.write("COMPANY_RESTORE_REHEARSED" if res.__class__ is dict and res.get("executed") is False else TAGS[action])
        self.stdout.write(text)
        if request:
            res = reset_verify(operator_alias(), request, res)
            self.stdout.write("RESET_VERIFY")
            self.stdout.write(json.dumps(res, sort_keys=True, default=str))

    def reset_request(self, o):
        """The request's set and company (FU-33 (b) step 3); a request that does not wait for its verification, or a
        --set or --company that is not the request's, is refused before anything is read or restored."""
        rid = _request_id(o["reset_request"])
        _bk_write(operator_alias(), "SELECT public.tfai_reset_expire(NULL)", [], None, None)  # deadlines first
        req = _bk_read(operator_alias(), """
          SELECT jsonb_build_object('state', q.state, 'set_id', q.set_id, 'company_id', q.subject_company,
                                    'set_state', (SELECT s.state FROM tfai_bk.backup_set s WHERE s.set_id = q.set_id))
            FROM public.tfai_reset_request q WHERE q.request_id = %s::uuid""", [rid])
        if not req:
            raise CommandError("E-NOT-FOUND: no such reset request")
        if req["state"] != "BACKED_UP":
            raise CommandError(f"E-RESET-STATE: the request is {req['state']}, not waiting for its verification")
        if req["set_state"] not in ("COMPLETE", "RELEASED"):
            # K4 has not finished writing the set to Drive yet: nothing to verify (the 24-hour deadline still runs)
            raise CommandError(f"E-RESET-SET-NOT-IN-DRIVE: the backup set {req['set_id']} is {req['set_state']}")
        if o["set"] and Path(o["set"]).name.lower() != req["set_id"]:
            raise CommandError(f"E-RESET-VERIFY-SET: the request's backup set is {req['set_id']}")
        if o["company"] and [str(c).lower() for c in o["company"]] != [req["company_id"]]:
            raise CommandError(f"E-RESET-VERIFY-COMPANY: the request is for company {req['company_id']}")
        o["set"], o["company"] = req["set_id"], [req["company_id"]]
        return rid
