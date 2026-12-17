"""Operator CLI for the WP-09a backup layer (FSD 1.0 FU-7; OPS-009; TFAI-BDR-S3-001 §§2, 6, 8). Actions:

  roles-check      the two backup roles and their memberships equal ops/db/10_backup_roles.sql's contract (works before
                   the migration too; release/upgrade.sh step ROLES)
  roles-grant      the database grants the backup roles need before the WP-09a migration has run: CONNECT, and EXECUTE
                   on the fence key and the R0 table and sequence readers (ISSUE-0027: the pre-upgrade Operator backup
                   on a cluster without a superuser reads through tfai_bk_owner). The migration grants the same again
  key-register     register the installation's OpenPGP public key (--public-key FILE, ASCII armored). The fingerprint
                   is read with gpg; the private key never comes near this command, the database or the Worker (BDR §8)
  key-show         the active key's fingerprint and key id
  config           show, or set (--storage-limit-bytes, --headroom-pct, --source), the capacity check of begin (BDR §6)
  status           sets, staging size, database size, newest runs and the class check, as JSON
  agent-register   a backup agent (--label, --backup-authority) and its key (FSD FU-1); prints its id and the one-time
                   registration code TFAI-AGENT-1.<id>.<key>, which K4's setup stores. The code is shown once and kept
                   nowhere else: the audit event records the label only
  agent-revoke     revoke an agent (--agent); its open sets become ABANDONED
  local-cycle      one nightly cycle of the local K4 stand-in (operations/bk_local_agent.py) into --folder, through the
                   tfai_backup login in TFAI_BK_LOGIN_URL, signed with the registration code in --code-file (builder
                   tests and the Owner-run QA phase only)
  reset-verify     submit the restore verification record (--record FILE, TFAI-RESTORE-VERIFICATION-1, as tfai_recover
                   verify-company --out writes it) for a reset request (--request) waiting for its verification (FSD
                   FU-33 (b) step 3). A record of another set or company changes nothing; a record that is not a clean,
                   equal restore of the request's snapshot aborts the request (ABORTED_BACKUP_UNVERIFIED)
  reset-abort      abort a reset request waiting for its backup or verification (--request, --reason): a backup or
                   recovery failure found by the Operator (FU-33 (b) step 3)

Writes take the shared backup lock and are refused in MAINTENANCE (writer_guard), and each writes an OPERATOR audit
event. Nothing here deletes data."""
import json
import os
import shutil
import subprocess
import uuid

from django.core.management.base import BaseCommand, CommandError
from django.db import DatabaseError, connections, transaction

from tenancy.operator import operator_alias, operator_audit, writer_guard

ACTIONS = ("roles-check", "roles-grant", "key-register", "key-show", "config", "status", "agent-register", "agent-revoke",
           "local-cycle", "reset-verify", "reset-abort")

ROLE_CHECK = """
SELECT jsonb_build_object(
  'roles', (SELECT coalesce(jsonb_object_agg(rolname, jsonb_build_object('login', rolcanlogin, 'bypassrls', rolbypassrls,
            'superuser', rolsuper, 'createrole', rolcreaterole, 'createdb', rolcreatedb, 'inherit', rolinherit)), '{}')
              FROM pg_roles WHERE rolname IN ('tfai_bk_owner', 'tfai_backup')),
  'memberships', (SELECT coalesce(jsonb_agg(jsonb_build_array(g.rolname, m.rolname, a.inherit_option, a.set_option,
                  a.admin_option) ORDER BY g.rolname, m.rolname), '[]')
                    FROM pg_auth_members a JOIN pg_roles g ON g.oid = a.roleid JOIN pg_roles m ON m.oid = a.member
                   WHERE m.rolname IN ('tfai_bk_owner', 'tfai_backup', 'tfai_migrator', 'tfai_app')
                     AND g.rolname IN ('tfai_bk_owner', 'tfai_backup', 'pg_read_all_data')))
"""
WANT_ROLES = {"tfai_bk_owner": {"login": False, "bypassrls": True, "superuser": False, "createrole": False,
                                "createdb": False, "inherit": True},
              "tfai_backup": {"login": True, "bypassrls": False, "superuser": False, "createrole": False,
                              "createdb": False, "inherit": True}}
WANT_MEMBERSHIPS = [["pg_read_all_data", "tfai_bk_owner", True, False, False],
                    ["tfai_bk_owner", "tfai_migrator", False, True, False]]


def _fail(exc):
    msg = str(exc).strip().splitlines()[0] if str(exc).strip() else repr(exc)
    raise CommandError(msg) from None


def _bk_read(alias, sql, args=()):
    """One row, one column of literal SQL in its own Operator transaction (JSON text decoded)."""
    try:
        with transaction.atomic(using=alias):
            with connections[alias].cursor() as cur:
                cur.execute(sql, list(args))
                row = cur.fetchone()
    except DatabaseError as exc:
        _fail(exc)
    val = row[0] if row else None
    return json.loads(val) if isinstance(val, str) and val[:1] in "{[" else val


def _bk_write(alias, sql, args, action, subject, detail=None):
    """Literal SQL under writer_guard (shared fence, MAINTENANCE refused) with an OPERATOR audit event in the same
    transaction unless the K3 function writes its own (action None)."""
    try:
        with transaction.atomic(using=alias):
            writer_guard(alias)
            with connections[alias].cursor() as cur:
                cur.execute(sql, list(args))
                row = cur.fetchone()
            val = row[0] if row else None
            val = json.loads(val) if isinstance(val, str) and val[:1] in "{[" else val
            if action:
                subject = subject(val) if callable(subject) else subject
                operator_audit(alias, action, subject, json.dumps(detail if detail is not None else val, default=str))
    except DatabaseError as exc:
        _fail(exc)
    return val


def gpg_fingerprint(path):
    """The primary key fingerprint of an ASCII-armored public key file, read with gpg (never imported)."""
    gpg = shutil.which("gpg")
    if not gpg:
        raise CommandError("E-BK-KEY: gpg is not installed (the recovery workstation needs it to decrypt sets anyway)")
    res = subprocess.run([gpg, "--batch", "--with-colons", "--import-options", "show-only", "--import", str(path)],
                         capture_output=True, text=True, timeout=60)
    lines = res.stdout.splitlines()
    if res.returncode or any(line.startswith("sec:") for line in lines):
        raise CommandError("E-BK-KEY: the file is not a single OpenPGP public key (a private key is never registered)")
    pubs = [i for i, line in enumerate(lines) if line.startswith("pub:")]
    if len(pubs) != 1:
        raise CommandError(f"E-BK-KEY: expected exactly one public key, found {len(pubs)}")
    for line in lines[pubs[0] + 1:]:
        if line.startswith("fpr:"):
            return line.split(":")[9].upper()
    raise CommandError("E-BK-KEY: gpg reported no fingerprint")


def _request_id(text):
    """A reset request id as the Operator typed it (refused before any SQL when it is not a UUID)."""
    try:
        return str(uuid.UUID(str(text)))
    except ValueError:
        raise CommandError("E-NOT-FOUND: not a reset request id") from None


def reset_verify(alias, request, record):
    """FU-33 (b) step 3: tfai_bk.reset_verify, which writes its own OPERATOR audit event; a refusal or an abort is
    committed first and then reported as an error."""
    res = _bk_write(alias, "SELECT tfai_bk.reset_verify(%s::uuid, %s::jsonb)", [_request_id(request), json.dumps(record)],
                    None, None)
    if not res.get("ok"):
        raise CommandError(f"{res.get('code')}: {json.dumps(res, sort_keys=True, default=str)}")
    return res


def reset_abort(alias, request, code, reason):
    """FU-33 (b) step 3: tfai_bk.reset_abort (its own OPERATOR audit event)."""
    res = _bk_write(alias, "SELECT tfai_bk.reset_abort(%s::uuid, %s, %s)", [_request_id(request), code, reason[:300]],
                    None, None)
    if not res.get("ok"):
        raise CommandError(f"{res.get('code')}: {json.dumps(res, sort_keys=True, default=str)}")
    return res


class Command(BaseCommand):
    help = "Backup layer administration (WP-09a): roles, public key, capacity, status, agents (Operator CLI)."

    def add_arguments(self, parser):
        parser.add_argument("action", choices=ACTIONS)
        parser.add_argument("--public-key", help="key-register: ASCII-armored OpenPGP public key file")
        parser.add_argument("--storage-limit-bytes", type=int)
        parser.add_argument("--headroom-pct", type=int)
        parser.add_argument("--source", help="config: where the storage limit was read (vendor page and date)")
        parser.add_argument("--label", help="agent-register: a short name")
        parser.add_argument("--backup-authority", action="store_true", help="agent-register: may run the backup")
        parser.add_argument("--agent", help="agent-revoke: the agent id")
        parser.add_argument("--code-file", help="local-cycle: a file holding the agent's registration code")
        parser.add_argument("--folder", help="local-cycle: the local folder standing in for the Owner's Drive")
        parser.add_argument("--batch", type=int, default=500, help="local-cycle: rows per part (1 to 10000)")
        parser.add_argument("--request", help="reset-verify, reset-abort: the reset request id")
        parser.add_argument("--record", help="reset-verify: the verification record file (tfai_recover --out)")
        parser.add_argument("--reason", help="reset-abort: why the backup or its verification failed")

    def emit(self, tag, obj):
        self.stdout.write(tag)
        self.stdout.write(json.dumps(obj, sort_keys=True, default=str))

    def handle(self, *args, **o):
        alias = operator_alias()
        getattr(self, "do_" + o["action"].replace("-", "_"))(alias, o)

    # ------------------------------------------------------------------ read-only
    def do_roles_check(self, alias, o):
        try:
            with transaction.atomic(using=alias):
                with connections[alias].cursor() as cur:
                    cur.execute(ROLE_CHECK)
                    got = json.loads(cur.fetchone()[0])
        except DatabaseError as exc:
            _fail(exc)
        problems = []
        for role, want in WANT_ROLES.items():
            if got["roles"].get(role) != want:
                problems.append(f"{role}: {got['roles'].get(role, 'absent')}")
        if sorted(m for m in got["memberships"] if m[0] != "tfai_backup") != WANT_MEMBERSHIPS or \
                any(m[0] == "tfai_backup" or m[1] == "tfai_backup" for m in got["memberships"]):
            problems.append(f"memberships: {got['memberships']}")
        if problems:
            raise CommandError("E-BK-ROLES-MISSING: run ops/db/10_backup_roles.sql as the installer (" +
                               "; ".join(problems) + ")")
        self.emit("BACKUP_ROLES_OK", got)

    def do_roles_grant(self, alias, o):
        self.do_roles_check(alias, o)
        res = _bk_read(alias, "SELECT current_database()")
        try:
            with transaction.atomic(using=alias):
                writer_guard(alias)
                with connections[alias].cursor() as cur:
                    cur.execute("SET LOCAL ROLE tfai_svc")
                    cur.execute("GRANT EXECUTE ON FUNCTION public.tfai_backup_lock_key(), public.tfai_op_table_rows(text), "
                                "public.tfai_op_sequences() TO tfai_bk_owner")
                    cur.execute("RESET ROLE")
                    cur.execute("DO $g$ BEGIN EXECUTE format('GRANT CONNECT ON DATABASE %I TO tfai_bk_owner, "
                                "tfai_backup', current_database()); END $g$")
                operator_audit(alias, "BACKUP_ROLES_GRANTED", f"database:{res}",
                               json.dumps({"roles": ["tfai_bk_owner", "tfai_backup"]}))
        except DatabaseError as exc:
            _fail(exc)
        self.emit("BACKUP_ROLES_GRANTED", {"database": res})

    def do_key_show(self, alias, o):
        row = _bk_read(alias, "SELECT to_jsonb(k) - 'armored' FROM tfai_bk.backup_key k WHERE active")
        if not row:
            raise CommandError("E-BK-NO-KEY: no backup public key is registered (tfai_bk key-register)")
        self.emit("BACKUP_KEY", row)

    def do_status(self, alias, o):
        self.emit("BACKUP_STATUS", _bk_read(alias, """
          SELECT jsonb_build_object(
            'config', (SELECT to_jsonb(c) FROM tfai_bk.config c),
            'key', (SELECT to_jsonb(k) - 'armored' FROM tfai_bk.backup_key k WHERE active),
            'sets', (SELECT coalesce(jsonb_agg(x ORDER BY x->>'created_at' DESC), '[]') FROM (
                       SELECT to_jsonb(s) - 'manifest' - 'snapshot' AS x FROM tfai_bk.backup_set s
                        ORDER BY created_at DESC LIMIT 10) q),
            'runs', (SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.run_no DESC), '[]') FROM (
                       SELECT * FROM tfai_bk.backup_run ORDER BY run_no DESC LIMIT 10) r),
            'staging_bytes', pg_total_relation_size('tfai_bk.backup_part'),
            'database_bytes', pg_database_size(current_database()),
            'class_check', tfai_bk.class_check(),
            'retention', tfai_bk.retention(),
            'pruned', (SELECT jsonb_build_object('count', count(*), 'latest', coalesce(jsonb_agg(x) FILTER (WHERE n <= 50), '[]'))
                         FROM (SELECT jsonb_build_object('set_id', set_id, 'pruned_at', at, 'rule', detail->>'rule',
                                                         'set_created_at', detail->>'set_created_at',
                                                         'manifest_sha256', detail->>'manifest_sha256') AS x,
                                      row_number() OVER (ORDER BY run_no DESC) AS n
                                 FROM tfai_bk.backup_run WHERE outcome = 'PRUNED') p),
            -- authorized, trash step not reported yet: K4 retries it the next night (W9A1-REV-001)
            'prune_pending', (SELECT coalesce(jsonb_agg(jsonb_build_object('set_id', set_id, 'authorized_at', prune_authorized_at,
                                                                           'manifest_sha256', manifest_sha256)
                                                        ORDER BY prune_authorized_at), '[]')
                                FROM tfai_bk.backup_set WHERE prune_authorized_at IS NOT NULL AND pruned_at IS NULL),
            'agents', (SELECT coalesce(jsonb_agg(to_jsonb(a) ORDER BY a.registered_at), '[]') FROM public.tfai_agent a),
            'reset_requests', (SELECT coalesce(jsonb_agg(x ORDER BY x->>'requested_at' DESC), '[]') FROM (
                       SELECT to_jsonb(q) - 'snapshot' - 'verification' - 'preview' AS x FROM public.tfai_reset_request q
                        ORDER BY (q.state IN ('REQUESTED', 'BACKED_UP', 'VERIFIED')) DESC, q.requested_at DESC
                        LIMIT 20) r))"""))

    # ------------------------------------------------------------------ writes
    def do_key_register(self, alias, o):
        if not o["public_key"]:
            raise CommandError("E-BK-KEY: --public-key FILE is required")
        armored = open(o["public_key"], encoding="ascii").read()
        fpr = gpg_fingerprint(o["public_key"])
        # key_register writes its own audit event (BACKUP_KEY_REGISTERED)
        self.emit("BACKUP_KEY_REGISTERED", _bk_write(alias, "SELECT tfai_bk.key_register(%s, %s)", [armored, fpr],
                                                       None, None))

    def do_config(self, alias, o):
        if o["storage_limit_bytes"] is None and o["headroom_pct"] is None and o["source"] is None:
            self.emit("BACKUP_CONFIG", _bk_read(alias, "SELECT to_jsonb(c) FROM tfai_bk.config c"))
            return
        if o["storage_limit_bytes"] is not None and not o["source"]:
            raise CommandError("E-BK-CONFIG: --source is required with --storage-limit-bytes (vendor page and date)")
        res = _bk_write(alias, """
          UPDATE tfai_bk.config SET storage_limit_bytes = coalesce(%s, storage_limit_bytes),
                 headroom_pct = coalesce(%s, headroom_pct), limit_source = coalesce(%s, limit_source), updated_at = now()
           WHERE id = 1 RETURNING to_jsonb(config)""", [o["storage_limit_bytes"], o["headroom_pct"], o["source"]],
                          "BACKUP_CONFIG_SET", "backup-config:1")
        self.emit("BACKUP_CONFIG_SET", res)

    def do_agent_register(self, alias, o):
        if not o["label"]:
            raise CommandError("E-AGENT-INPUT: --label is required")
        # agent_register writes its own audit event (AGENT_REGISTERED, without the key)
        res = _bk_write(alias, "SELECT tfai_bk.agent_register(%s, %s)", [o["label"], o["backup_authority"]], None, None)
        self.stderr.write("The registration code below is shown once. Enter it in the K4 setup; it is not stored "
                          "anywhere else.")
        self.emit("AGENT_REGISTERED", res)

    def do_agent_revoke(self, alias, o):
        if not o["agent"]:
            raise CommandError("E-AGENT-INPUT: --agent is required")
        # agent_revoke writes its own audit event (AGENT_REVOKED)
        self.emit("AGENT_REVOKED", _bk_write(alias, "SELECT tfai_bk.agent_revoke(%s)", [o["agent"]], None, None))

    def do_reset_verify(self, alias, o):
        if not o["request"] or not o["record"]:
            raise CommandError("E-RESET-INPUT: --request and --record FILE are required")
        try:
            record = json.loads(open(o["record"], encoding="utf-8").read())
        except (OSError, ValueError):
            raise CommandError("E-BK-FORMAT: the record file is not a JSON verification record") from None
        self.emit("RESET_VERIFY", reset_verify(alias, o["request"], record))

    def do_reset_abort(self, alias, o):
        if not o["request"] or not o["reason"]:
            raise CommandError("E-RESET-INPUT: --request and --reason are required")
        self.emit("RESET_ABORTED", reset_abort(alias, o["request"], "E-RESET-ABORTED", o["reason"]))

    # ------------------------------------------------------------------ the local K4 stand-in
    def do_local_cycle(self, alias, o):
        from operations.bk_local_agent import Agent, AgentError

        from operations.bk_agent_client import k2_binding

        dsn = os.environ.get("TFAI_BK_LOGIN_URL", "")
        if not dsn or not o["code_file"] or not o["folder"]:
            raise CommandError("E-AGENT-INPUT: TFAI_BK_LOGIN_URL (the tfai_backup login), --code-file and --folder are "
                               "required")
        binding = k2_binding(_bk_read(alias, "SELECT public.tfai_op_instance_binding()"))
        try:
            code = open(o["code_file"], encoding="ascii").read()
            res = Agent(dsn, code, o["folder"], binding, batch=o["batch"]).run_cycle()
        except (AgentError, ValueError) as exc:
            raise CommandError(str(exc)) from None
        self.emit("BACKUP_CYCLE", {"outcome": res["outcome"], "set_id": res["set_id"], "log": res["log"]})
