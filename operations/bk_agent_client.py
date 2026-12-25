"""Signed agent requests (FSD 1.0 FU-1 "Canonical signed bytes") in Python, for the local K4 stand-in
(operations/bk_local_agent.py) and the tests. K4 (agent/k4/backup.js) signs the same way in Apps Script, and K2's backup
module (worker/src/backup.js) passes the envelope and the body text unchanged to the same K3 functions:

    string_to_sign = "TFAI-AGENT-1\\n" + method + "\\n" + agent_id + "\\n" + company_id_or_dash + "\\n"
                     + ts + "\\n" + nonce + "\\n" + hex(SHA-256(body_bytes))
    sig = hex(HMAC-SHA256(agent_key, UTF-8(string_to_sign)))

The registration code is the one the Operator command `tfai_bk agent-register` prints once:
TFAI-AGENT-1.<agent id>.<32-byte key, base64url without padding>. Synthetic data only."""
import base64
import hashlib
import hmac
import json
import re
import secrets
import time
from dataclasses import dataclass

TOOLS = ("agent_backup_begin", "agent_backup_part", "agent_backup_manifest", "agent_backup_complete",
         "agent_backup_release", "agent_backup_prune", "agent_daily_log_next", "agent_daily_log_ack")
# WP-02 intake tools (FSD 1.0 FU-2, FU-25 (3)): one signed entry, public.tfai_agent_call(method, binding, envelope, body)
INTAKE_TOOLS = ("agent_roots", "agent_run_requests", "agent_intake_progress", "agent_source_register",
                "agent_native_export_record", "agent_native_source_register", "agent_report_exception",
                # WP-03 E (FU-3): the text of an agent CSV or TXT file, derived sources and containers
                "agent_parse_source", "agent_derived_register", "agent_container_close",
                "agent_desk_next", "agent_desk_ack",  # WP-12: folders, log lines and reports for the Owner's Drive
                "agent_mail")  # TFAI-DEC-R1C-001: the invoices that arrive by e-mail
CODE = re.compile(r"^TFAI-AGENT-1\.([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.([A-Za-z0-9_-]{43})$")


@dataclass(frozen=True)
class Credential:
    agent_id: str
    key: bytes

    def __repr__(self):  # never print the key
        return f"Credential(agent_id={self.agent_id!r})"


def parse_code(code):
    """The agent id and key of a registration code (E-AGENT-CODE when it is not one)."""
    m = CODE.match((code or "").strip())
    if not m:
        raise ValueError("E-AGENT-CODE: not a TFAI-AGENT-1 registration code")
    key = base64.urlsafe_b64decode(m.group(2) + "=")
    if len(key) != 32:
        raise ValueError("E-AGENT-CODE: the key is not 32 bytes")
    return Credential(m.group(1), key)


def string_to_sign(method, agent_id, company, ts, nonce, body_bytes):
    return "\n".join(["TFAI-AGENT-1", method, agent_id, company, str(ts), nonce,
                      hashlib.sha256(body_bytes).hexdigest()])


def envelope(cred, method, body_text, company="-", ts=None, nonce=None):
    """The signed envelope of one request whose body is ``body_text`` exactly (the bytes K4 sends)."""
    ts = int(time.time()) if ts is None else ts
    nonce = secrets.token_hex(16) if nonce is None else nonce
    msg = string_to_sign(method, cred.agent_id, company, ts, nonce, body_text.encode("utf-8"))
    sig = hmac.new(cred.key, msg.encode("utf-8"), hashlib.sha256).hexdigest()
    return {"method": method, "agent_id": cred.agent_id, "company": company, "ts": str(ts), "nonce": nonce, "sig": sig}


def body_text(body):
    return body if isinstance(body, str) else json.dumps(body, separators=(",", ":"), sort_keys=True)


def call(cur, binding, cred, method, body, env=None, company="-"):
    """One signed backup or intake tool through the tfai_backup login (a psycopg cursor or connection). Returns K3's
    answer: {ok: true, result} or {ok: false, code, detail}. ``env`` replaces the envelope (negative tests); ``company``
    is the envelope's company (an intake tool of company scope)."""
    if method not in TOOLS + INTAKE_TOOLS:
        raise ValueError(f"E-AGENT-TOOL: {method}")
    text = body_text(body)
    env = envelope(cred, method, text, company=company) if env is None else env
    return send(cur, method, binding, env, text)


def send(cur, method, binding, env, text):
    """The tool call with the envelope and body text exactly as given (``text`` None is SQL NULL). Literal statements
    only (tests/test_static_inventory.py)."""
    args = [json.dumps(binding), json.dumps(env), text]
    if method == "agent_backup_begin":
        row = cur.execute("SELECT tfai_bk.agent_backup_begin(%s::jsonb, %s::jsonb, %s)", args).fetchone()
    elif method == "agent_backup_part":
        row = cur.execute("SELECT tfai_bk.agent_backup_part(%s::jsonb, %s::jsonb, %s)", args).fetchone()
    elif method == "agent_backup_manifest":
        row = cur.execute("SELECT tfai_bk.agent_backup_manifest(%s::jsonb, %s::jsonb, %s)", args).fetchone()
    elif method == "agent_backup_complete":
        row = cur.execute("SELECT tfai_bk.agent_backup_complete(%s::jsonb, %s::jsonb, %s)", args).fetchone()
    elif method == "agent_backup_release":
        row = cur.execute("SELECT tfai_bk.agent_backup_release(%s::jsonb, %s::jsonb, %s)", args).fetchone()
    elif method == "agent_backup_prune":
        row = cur.execute("SELECT tfai_bk.agent_backup_prune(%s::jsonb, %s::jsonb, %s)", args).fetchone()
    elif method == "agent_daily_log_next":
        row = cur.execute("SELECT tfai_bk.agent_daily_log_next(%s::jsonb, %s::jsonb, %s)", args).fetchone()
    elif method == "agent_daily_log_ack":
        row = cur.execute("SELECT tfai_bk.agent_daily_log_ack(%s::jsonb, %s::jsonb, %s)", args).fetchone()
    elif method in INTAKE_TOOLS:
        row = cur.execute("SELECT tfai_bk.agent_intake(%s, %s::jsonb, %s::jsonb, %s)", [method, *args]).fetchone()
    else:
        raise ValueError(f"E-AGENT-TOOL: {method}")
    return row[0]


def k2_binding(op_binding):
    """The binding a Worker build sends (worker/src/db.js bindingOf), from tfai_op_instance_binding()."""
    head = op_binding["schema_head"]
    return {"instance_uid": str(op_binding["instance_uid"]), "contract_digest": op_binding["contract_digest"],
            "schema_head_min": head, "schema_head_max": head, "deploy_epoch": op_binding["deploy_epoch"],
            "data_class": op_binding["data_class"]}
