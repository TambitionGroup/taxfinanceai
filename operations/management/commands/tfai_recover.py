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
                  before its reinitialization (FU-33 step 3); the K3 comparison is WP-09a increment D. --company may
                  be repeated: every named company is compared in the one restore (the QA phase RESTORE of
                  release/qa/qa_run.sh compares each company of the set)

--out writes the verification record (TFAI-RESTORE-VERIFICATION-1) to a file. The target's password is read from the
environment only, never from the command line. Nothing here touches the database in use: the target must be empty
and is refused when it is the installation the set came from. Nothing here deletes data."""
import json
from pathlib import Path

from django.core.management.base import BaseCommand, CommandError

from operations import recover

ACTIONS = ("list", "verify", "decrypt", "restore", "verify-company")
TAGS = {"list": "SETS", "verify": "SET_VERIFIED", "decrypt": "SET_DECRYPTED", "restore": "RESTORE_VERIFIED",
        "verify-company": "COMPANY_RESTORE_VERIFIED"}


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

    def handle(self, *args, **o):
        action = o["action"]
        try:
            if action != "list" and not o["set"]:
                raise recover.RecoverError("E-RECOVER-SET: --set is required")
            if action in ("decrypt", "restore", "verify-company") and not o["key_file"]:
                raise recover.RecoverError("E-RECOVER-KEY: --key-file is required")
            if action == "verify-company" and not o["company"]:
                raise recover.RecoverError("E-BK-COMPANY: --company is required")
            if action == "list":
                res = recover.list_sets(o["folder"])
            elif action == "verify":
                res = recover.summary(recover.read_set(o["folder"], o["set"]))
            elif action == "decrypt":
                res = recover.check_decrypt(o["folder"], o["set"], o["key_file"], o["passphrase_file"])
            else:
                res = recover.restore(o["folder"], o["set"], o["key_file"], o["passphrase_file"],
                                      companies=o["company"] if action == "verify-company" else [],
                                      storage_limit=o["storage_limit_bytes"])
        except recover.RecoverError as e:
            raise CommandError(str(e)) from None
        text = json.dumps(res, sort_keys=True, default=str)
        if o["out"]:
            Path(o["out"]).write_text(text + "\n", encoding="utf-8")
        self.stdout.write(TAGS[action])
        self.stdout.write(text)
