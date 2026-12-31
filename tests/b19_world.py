"""B-19 test world: isolated synthetic instances for backup, verify, restore and quarantine release.

These instances are installed fresh on the same disposable test cluster (``tfai_test_*`` names, same
roles), so a backup and a restore act on a database of their own. H-2: sources are registered as
candidates and proven by the verifier's Operator commit against a synthetic Drive (tests/h2.py); the
archive holds the database only. Everything is synthetic.
"""
import datetime
import hashlib
import json
import os
import secrets
import subprocess
import sys
import uuid
from pathlib import Path
from urllib.parse import urlsplit, urlunsplit

import psycopg
import pytest
from django.contrib.auth.hashers import make_password

from . import h2
from .conftest import ACCEPT_LINES, RUN, record_test_compliance, set_data_class, synth_email
from .test_b05_banking import BANK_MAP

ROOT = Path(__file__).resolve().parent.parent
PY = os.environ.get("TFAI_PYTHON", sys.executable)

BASE = {"date_column": "date", "date_format": "%Y-%m-%d", "account_column": "account", "debit_column": "debit",
        "credit_column": "credit"}
HDR = {"header_rows": "2", "period_start_label": "From", "period_end_label": "To"}
MEMO_GROUP = dict({**BASE, **HDR}, memo_column="memo", group_column="journal", entry_identity="GROUP_COLUMN")
MEMO_NOGROUP = dict({**BASE, **HDR}, memo_column="memo")  # no entry identity: form UNSUPPORTED
KEY_NOMEMO = dict({**BASE, **HDR}, external_key_column="entry_id", entry_identity="EXTERNAL_KEY")
LEDGER_HEADER = ("entry_id", "journal", "date", "account", "debit", "credit", "memo")
LINES = [{"account": "6200 Office", "side": "DEBIT", "amount": "120.00", "currency": "CAD"},
         {"account": "1000 Bank", "side": "CREDIT", "amount": "120.00", "currency": "CAD"}]


def today():
    return datetime.datetime.now(datetime.timezone.utc).date().isoformat()


class Inst:
    """One installed instance: its database and Operator environment."""

    def __init__(self, label, tmp):
        self.db = f"tfai_test_b19{label}_{RUN}"
        self.tmp = tmp
        self.creds = {}
        self.drive = h2.Drive(self.sql, self.migrator_dsn, self.call)

    def super_url(self, db=None):
        parts = urlsplit(os.environ["TFAI_PG_SUPER_URL"])
        return urlunsplit(parts._replace(path="/" + (db or self.db)))

    def env(self, **extra):
        e = dict(os.environ, TFAI_DB_NAME=self.db, TFAI_BACKUP_DB_URL=self.super_url(),
                 TFAI_DB_USER="tfai_app", TFAI_OPERATOR_DB_USER="tfai_migrator")
        e.update(extra)
        return e

    def install(self):
        res = subprocess.run(["ops/install_local.sh"], cwd=ROOT, env=self.env(), capture_output=True, text=True)
        assert res.returncode == 0, res.stdout + res.stderr
        return self

    inbox_kept = None  # the functions of the Inbox as delivered, while accept_inbox() stands in their place

    def manage(self, *args, check=True, **env):
        stands_in = self.inbox_kept if args and args[0] == "migrate" else None
        if stands_in:  # a migration changes the functions as delivered
            for q in stands_in:
                self.sql(q)
            self.inbox_kept = None
        res = subprocess.run([PY, "manage.py", *args], cwd=ROOT, env=self.env(**env), capture_output=True, text=True)
        if stands_in:
            self.accept_inbox()
        if check:
            assert res.returncode == 0, (args, res.stdout, res.stderr)
        if args and args[0] in ("tfai_bootstrap", "tfai_restore") and res.returncode == 0:
            set_data_class(self.super_url(), "REAL")  # a synthetic test instance (conftest.set_data_class)
        if args and args[0] == "tfai_bootstrap" and res.returncode == 0:
            record_test_compliance(self.super_url())  # a restore brings the backed-up compliance record along
        return res

    def sql(self, q, params=None):
        with psycopg.connect(self.super_url(), autocommit=True) as c:
            cur = c.execute(q, params)
            return cur.fetchall() if cur.description else None

    def bank_rates(self, *rates):
        """Exchange rates of the Bank of Canada as the download leaves them: (currency, day, rate). One finished request covers
        the days from the first to the last; the download itself has its own tests in tests/test_exchange_rates.py."""
        for cur in sorted({r[0] for r in rates}):
            mine = sorted((d, v) for c, d, v in rates if c == cur)
            q = self.sql("INSERT INTO tfai_fx_request (kind, currencies, from_day, to_day, asked_at, state, changed, finished_at) "
                         "VALUES ('BACKFILL', ARRAY[%s], %s, %s, public.tfai_clock(), 'RECORDED', %s, public.tfai_clock()) RETURNING id",
                         [cur, mine[0][0], mine[-1][0], len(mine)])[0][0]
            for d, v in mine:
                self.sql("INSERT INTO tfai_fx_rate (currency, day, version_no, rate, request_id, retrieved_at) SELECT %s, %s, 1 + count(*), %s, %s, public.tfai_clock() "
                         "FROM tfai_fx_rate WHERE currency = %s AND day = %s", [cur, d, v, q, cur, d])

    def accept_inbox(self):
        """The world of the tests that are about what follows: every file of the Inbox counts as accepted by the CPA. The
        acceptance itself (TFAI-DEC-R1C-001) has its own tests in tests/test_r1c_clients.py, with the functions as delivered."""
        kept = self.sql("SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('tfai_inbox_see', 'tfai_inbox_require')")
        if len(kept) != 2:
            return self  # a head from before the Inbox review
        if self.inbox_kept is None:
            self.inbox_kept = [q for (q,) in kept]
        self.sql("CREATE OR REPLACE FUNCTION public.tfai_inbox_see(p_company uuid, p_file text, p_revision text, p_name text, p_folder text, p_done boolean) "
                 "RETURNS boolean LANGUAGE sql SET search_path = pg_catalog, pg_temp AS 'SELECT true'")
        self.sql("CREATE OR REPLACE FUNCTION public.tfai_inbox_require(p_company uuid, p_file text, p_revision text) RETURNS void LANGUAGE sql STABLE "
                 "SET search_path = pg_catalog, pg_temp AS 'SELECT'")
        return self

    def accept_invoices(self):
        """The world of the tests that are about what follows: an invoice counts as accepted by a person as soon as it is taken
        in. The review itself (TFAI-DEC-NEXT-003, step 4) has its own tests in tests/test_invoice_review.py, without this."""
        self.sql("CREATE SCHEMA IF NOT EXISTS tfai_test")
        self.sql("CREATE OR REPLACE FUNCTION tfai_test.accept_invoice() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $f$ BEGIN "
                 "IF to_regclass('public.tfai_invoice_mark') IS NOT NULL AND to_jsonb(NEW) ->> 'made_id' IS NULL THEN "  # an invoice that is made here has its mark from the program
                 "INSERT INTO public.tfai_invoice_mark (company_id, source_id, mark, marked_by_id, marked_at) VALUES (NEW.company_id, NEW.source_id, 'ACCEPTED', NEW.registered_by_id, NEW.registered_at) "
                 "ON CONFLICT (company_id, source_id) DO UPDATE SET mark = 'ACCEPTED', note = NULL WHERE public.tfai_invoice_mark.mark = 'WAITING'; END IF; RETURN NULL; END $f$")
        for t in ("tfai_supplier_document", "tfai_customer_invoice"):
            self.sql(f"CREATE OR REPLACE TRIGGER tfai_test_accept AFTER INSERT ON public.{t} FOR EACH ROW EXECUTE FUNCTION tfai_test.accept_invoice()")
        self.sql("GRANT USAGE ON SCHEMA tfai_test TO PUBLIC")
        return self

    def accept_lines(self):
        """The world of the tests that are about what follows: every line of a bank or card statement counts as confirmed."""
        for q in ACCEPT_LINES:
            self.sql(q)
        return self

    def forget_marks(self):
        """Before a test takes the migrations back: the marks that only accept_invoices() made are no history of a company."""
        self.sql("DELETE FROM tfai_invoice_mark")

    def as_delivered(self):
        """Before a backup is compared with a fresh installation: the triggers of accept_invoices() and accept_lines() go, what they wrote stays."""
        for t in ("tfai_supplier_document", "tfai_customer_invoice"):
            self.sql(f"DROP TRIGGER IF EXISTS tfai_test_accept ON public.{t}")
        self.sql("DROP TRIGGER IF EXISTS tfai_test_accept_line ON public.tfai_txn_line")

    def accept_all(self):
        """After a way back and forward: the triggers again, and every invoice that is there counts as accepted."""
        self.accept_invoices()
        self.sql("INSERT INTO tfai_invoice_mark (company_id, source_id, mark, marked_by_id, marked_at) SELECT DISTINCT ON (company_id, source_id) company_id, source_id, 'ACCEPTED', registered_by_id, registered_at FROM ("
                 "SELECT company_id, source_id, registered_by_id, registered_at FROM tfai_supplier_document UNION ALL SELECT company_id, source_id, registered_by_id, registered_at FROM tfai_customer_invoice) x ON CONFLICT (company_id, source_id) DO NOTHING")

    def migrator_dsn(self):
        return f"host={os.environ['TFAI_DB_HOST']} port={os.environ['TFAI_DB_PORT']} dbname={self.db} " \
               f"user=tfai_migrator password={os.environ['TFAI_OPERATOR_DB_PASSWORD']}"

    def app_dsn(self):
        return f"host={os.environ['TFAI_DB_HOST']} port={os.environ['TFAI_DB_PORT']} dbname={self.db} user=tfai_app " \
               f"password={os.environ['TFAI_DB_PASSWORD']}"

    # ------------------------------------------------------------ identities and the call contract
    def user(self, label):
        """A synthetic account created by the harness. FSD 1.0 FU-35: the instance's one user comes from
        tfai_bootstrap and tfai_provision_user refuses a second one, so the further accounts of this world (each
        company's Owner and its former CPA and User identities, all OWNER now) are written directly."""
        email = synth_email(f"{label}-{secrets.token_hex(3)}")
        uid = self.sql("INSERT INTO auth_user (password, is_superuser, username, first_name, last_name, email, is_staff, "
                       "is_active, date_joined) VALUES (%s, false, %s, '', '', %s, false, true, now()) RETURNING id",
                       [make_password(secrets.token_urlsafe(18)), email, email])[0][0]
        return {"id": uid, "email": email}

    def cred(self, user):
        if user["id"] not in self.creds:
            sub = hashlib.sha256(f"b19:{user['id']}:{secrets.token_hex(8)}".encode()).hexdigest()
            cid = self.sql("INSERT INTO tfai_connection (user_id, provider, subject_sha256) VALUES (%s, 'TEST', %s) "
                           "RETURNING id", [user["id"], sub])[0][0]
            self.creds[user["id"]] = {"user_id": str(user["id"]), "connection_id": str(cid)}
        return self.creds[user["id"]]

    def call(self, user, tool, **inp):
        """A company's first call of a tool that names accounts brings the synthetic chart of accounts first
        (tests.coa_seed, R1B-REV-005)."""
        from . import coa_seed
        chart = coa_seed.plan(tool, inp, self.sql)
        if chart:
            try:
                src = self.register(user, inp["company_id"], chart[0], coa_seed.name(), "text/csv", kind="LEDGER_SNAPSHOT")
            except AssertionError:
                src = None  # a refusal is left to the call that needed the chart
            if src:
                with psycopg.connect(self.app_dsn(), autocommit=True) as c:
                    res = c.execute("SELECT tfai_api_call(%s, %s::jsonb, %s::jsonb)",
                                    ["ledger_report_import", json.dumps(self.cred(user)),
                                     json.dumps({"company_id": str(inp["company_id"]), "source_id": str(src),
                                                 "kind": "CHART_OF_ACCOUNTS", "columns": coa_seed.COLS})]).fetchone()[0]
                if res.get("ok") is True:
                    coa_seed.seeded(self.sql, inp["company_id"], chart[1])
        with psycopg.connect(self.app_dsn(), autocommit=True) as c:
            return c.execute("SELECT tfai_api_call(%s, %s::jsonb, %s::jsonb)",
                             [tool, json.dumps(self.cred(user)), json.dumps(inp, default=str)]).fetchone()[0]

    def web_call(self, user, tool, **inp):
        """A tool call through the web channel, as the Worker sends it (tfai_web_call: the user's web session, the
        installation binding): the user's own act in the web app (R1A2-REV-002). One bound synthetic Google identity
        and one session per user; a session lost to a restore or a new deployment epoch is opened again."""
        for attempt in (0, 1):
            w = self.web_session(user, fresh=bool(attempt))
            with psycopg.connect(self.app_dsn(), autocommit=True) as c:
                res = c.execute("SELECT tfai_web_call(%s::jsonb, %s, %s, %s::jsonb)",
                                [w["binding"], w["token"], tool, json.dumps(inp, default=str)]).fetchone()[0]
            if res.get("code") not in ("E-WEB-SESSION", "E-BINDING-MISMATCH"):
                return res
        return res

    def web_session(self, user, fresh=False):
        """The user's web session as the Worker holds it: {"binding": the installation binding (JSON text), "token": the
        SHA-256 of the session token}, for tfai_web_call. Opened once per user, again when fresh."""
        def sha(text):
            return hashlib.sha256(text.encode()).hexdigest()

        webs = self.__dict__.setdefault("_webs", {})
        if user["id"] not in webs or fresh:
            sub = self.web_subject(user)
            b = self.sql("SELECT tfai_op_instance_binding()")[0][0]
            binding = json.dumps({"instance_uid": b["instance_uid"], "contract_digest": b["contract_digest"],
                                  "schema_head_min": b["schema_head"], "schema_head_max": b["schema_head"],
                                  "deploy_epoch": b["deploy_epoch"], "data_class": b["data_class"]})
            token = secrets.token_urlsafe(32)
            with psycopg.connect(self.app_dsn(), autocommit=True) as c:
                r = c.execute("SELECT tfai_web_session_open(%s::jsonb, %s, %s, %s)",
                              [binding, sha(sub), sha(token), sha(sha(f"csrf:{token}"))]).fetchone()[0]
            assert r["ok"], r
            webs[user["id"]] = {"binding": binding, "token": sha(token)}
        return webs[user["id"]]

    def web_subject(self, user):
        """The synthetic Google subject bound to ``user`` (one per user: a second binding is E-SIGNIN-CONFLICT)."""
        subs = self.__dict__.setdefault("_subs", {})
        if user["id"] not in subs:
            subs[user["id"]] = f"google-b19-{secrets.token_hex(6)}"
            self.sql("SELECT tfai_op_identity_bind(%s::jsonb)",
                     [json.dumps({"email": user["email"],
                                  "subject_sha256": hashlib.sha256(subs[user["id"]].encode()).hexdigest(),
                                  "bound_by": "operator"})])
        return subs[user["id"]]

    def ok(self, user, tool, **inp):
        res = self.call(user, tool, **inp)
        assert res.get("ok") is True, (tool, res)
        return res

    def code(self, user, tool, **inp):
        res = self.call(user, tool, **inp)
        assert res.get("ok") is False, (tool, res)
        return res["code"]

    def decide(self, user, tool, **inp):
        """R1B-REV-012: a decision reserved to the user (see tests.mcp.decide): proposed over MCP, where it only answers
        AWAITING_USER_CONFIRMATION with a pending decision, then confirmed by the user in the web app
        (``decision_confirm`` on the web channel), which runs the tool. A refusal of the proposal comes back as it is."""
        res = self.call(user, tool, **inp)
        if res.get("ok") is True and res.get("outcome") == "AWAITING_USER_CONFIRMATION":
            res = self.web_call(user, "decision_confirm", company_id=inp["company_id"], decision_id=res["decision_id"],
                                decision_sha256=res["decision_sha256"])
            if res.get("ok") is True:
                assert res.pop("decision") == "CONFIRMED" and res.pop("decision_id"), res
        return res

    def dok(self, user, tool, **inp):
        res = self.decide(user, tool, **inp)
        assert res.get("ok") is True, (tool, res)
        return res

    def settle(self, user, tool, **inp):
        """A settings tool followed by the user's confirmation of the version it submitted (see tests.mcp.settle)."""
        from .mcp import confirm_pending
        return confirm_pending(self.ok, user, self.ok(user, tool, **inp), inp["company_id"])

    def register(self, user, cid, data, filename, media="text/plain", kind=None):
        """Candidate by ``user``, proven by the Owner-run verifier against the synthetic Drive (H-2)."""
        res = self.drive.verify(user, cid, data, filename, media=media, kind=kind)
        assert res["ok"], res
        return res["source_id"]

    def uploaded_at(self, src):
        return self.sql("SELECT uploaded_at FROM tfai_source_record WHERE id = %s", [src])[0][0]


class Books:
    """One synthetic company in an instance, with its Owner, two further OWNER identities (the former CPA and User)
    and a designated ledger."""

    def __init__(self, inst, name, spec=MEMO_GROUP, readback_key="TFAI_REFERENCE_IN_MEMO", owner=None):
        self.i, self.name, self.spec = inst, name, spec
        self.owner = owner or inst.user(f"owner-{name}")
        inst.manage("tfai_entitlement", "--email", self.owner["email"], "--grant", "COMPANY_CREATE")
        self.cid = inst.ok(self.owner, "company_create", legal_name=f"CO-{name} Synthetic")["company_id"]
        self.cpa, self.usr = inst.user(f"cpa-{name}"), inst.user(f"user-{name}")
        for member in (self.cpa, self.usr):  # test-only: the former CPA and User identities, OWNER since FU-35 (D-04)
            inst.sql("INSERT INTO tfai_membership (company_id, user_id, role, status, identity_assurance) "
                     "VALUES (%s, %s, 'OWNER', 'ACTIVE', 'INVITE_TOKEN_ONLY')", [self.cid, member["id"]])
        inst.settle(self.owner, "profile_set", company_id=self.cid, fiscal_year_end="12-31",
                fiscal_period_start="2026-01-01", functional_currency="CAD")
        self.acct = inst.settle(self.owner, "account_register", company_id=self.cid, kind="BANK", currency="CAD",
                            institution="Synthetic Bank", display_name="Chequing", identifier="4321")["account_id"]
        self.smap = inst.ok(self.owner, "mapping_create", company_id=self.cid, kind="STATEMENT", spec=BANK_MAP)["mapping_id"]
        self.designate(spec, readback_key)
        self.n = 0

    def designate(self, spec, readback_key="TFAI_REFERENCE_IN_MEMO", identity=None):
        lmap = self.i.ok(self.owner, "mapping_create", company_id=self.cid, kind="LEDGER_SNAPSHOT", spec=spec)["mapping_id"]
        self.identity = identity or f"books-{self.name.lower()}"
        self.readback_key = readback_key
        return self.i.settle(self.owner, "ledger_designate", company_id=self.cid, system_name="Synthetic Books",
                         ledger_identity=self.identity, readback_key=readback_key, snapshot_mapping_id=lmap)

    def approved(self, day=None):
        """An EXPENSE proposal approved by the Owner (APPROVED_PENDING_POSTING)."""
        i, cid = self.i, self.cid
        self.n += 1
        day = day or f"2026-03-{self.n + 9:02d}"
        csv = f"date,description,amount,ref\n{day},Synthetic {self.name} {self.n},-120.00,\n".encode()
        src = i.register(self.usr, cid, csv, f"st-{uuid.uuid4().hex[:8]}.csv", "text/csv")
        opening = self.opening(day)  # WP-03 BNK-003: the statements of the account chain (no CONTINUITY_GAP)
        st = i.ok(self.usr, "statement_import", company_id=cid, source_id=src, account_id=self.acct, mapping_id=self.smap,
                  period_start=day, period_end=day, opening=f"{opening / 100:.2f}",
                  closing=f"{(opening - 12000) / 100:.2f}")["statement_id"]
        line = str(i.sql("SELECT id FROM tfai_txn_line WHERE statement_id = %s", [st])[0][0])
        ev = i.ok(self.usr, "event_confirm", company_id=cid, kind="EXPENSE", members=[["TXN_LINE", line]])["event_id"]
        p = i.ok(self.usr, "proposal_create", company_id=cid, kind="EXPENSE", economic_event_id=ev,
                 content={"entry_date": day, "memo": "Synthetic chair", "lines": LINES})
        p = i.ok(self.usr, "proposal_validate", company_id=cid, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
        p = i.ok(self.usr, "proposal_submit", company_id=cid, proposal_id=p["proposal_id"], lock_version=p["lock_version"])
        r = i.ok(self.owner, "proposal_decide", company_id=cid, proposal_id=p["proposal_id"], lock_version=p["lock_version"],
                 version_no=p["version_no"], content_sha256=p["content_sha256"], decision="APPROVE")
        assert r["status"] == "APPROVED_PENDING_POSTING"
        return {"proposal_id": r["proposal_id"], "lock_version": r["lock_version"], "version_no": r["version_no"],
                "token": f"TFAI-{r['proposal_id']}-v{r['version_no']}", "day": day}

    def opening(self, day):
        """The opening balance (minor units) that continues the account's statements around ``day``: the closing of the
        latest earlier statement, else the opening of the earliest later one plus 120.00 (each statement spends 120.00)."""
        rows = self.i.sql("SELECT period_start::text, opening_minor, closing_minor FROM tfai_statement WHERE account_id = %s "
                          "ORDER BY period_start", [self.acct])
        before = [r for r in rows if r[0] < day]
        after = [r for r in rows if r[0] > day]
        if before and after:
            assert before[-1][2] == after[0][1] + 12000, "no continuous place for a statement on " + day
        if before:
            return before[-1][2]
        return after[0][1] + 12000 if after else 1000000

    def posted(self, key=None):
        """An approved proposal attested as posted (POSTED_PENDING_VERIFICATION)."""
        p = self.approved()
        key = key or f"JE-{uuid.uuid4().hex[:6]}"
        att = self.i.ok(self.usr, "posting_attest", company_id=self.cid, proposal_id=p["proposal_id"],
                        lock_version=p["lock_version"], external_key=key)
        return dict(p, key=key, attestation_id=att["attestation_id"])

    def entry(self, p, group=None, key=None, memo=None):
        """Ledger rows of the entry posting ``p`` (in LEDGER_HEADER order)."""
        group = group if group is not None else f"J-{p['proposal_id'][:6]}"
        memo = p["token"] if memo is None else memo
        out = []
        for n, ln in enumerate(LINES):
            debit, credit = (ln["amount"], "") if ln["side"] == "DEBIT" else ("", ln["amount"])
            out.append((key if key is not None else p.get("key", ""), group, p["day"], ln["account"], debit, credit,
                        memo if n == 0 else "Synthetic line"))
        return out

    def snapshot_source(self, rows, start="2026-01-01", end=None, who=None):
        lines = [f"From,{start}", f"To,{end or today()}", ",".join(LEDGER_HEADER)] + [",".join(r) for r in rows]
        data = ("\n".join(lines) + "\n").encode()
        return self.i.register(who or self.owner, self.cid, data, f"ledger-{uuid.uuid4().hex[:8]}.csv", "text/csv",
                               kind="LEDGER_SNAPSHOT"), data

    def snapshot(self, rows=(), basis="EXPORT_HEADER", src=None, **kw):
        src = src or self.snapshot_source(rows)[0]
        inp = {"coverage_basis": basis} | kw
        if basis == "DECLARED":
            inp.setdefault("period_start", "2026-01-01")
            inp.setdefault("period_end", today())
        inp.setdefault("as_of", self.i.uploaded_at(src))
        return self.i.ok(self.owner, "snapshot_import", company_id=self.cid, source_id=src, **inp)

    def status(self, pid):
        return self.i.sql("SELECT status FROM tfai_proposal WHERE id = %s", [pid])[0][0]


def age_keys(tmp):
    key = tmp / "operator.agekey"
    subprocess.run(["age-keygen", "-o", str(key)], check=True, capture_output=True)
    pub = next(line.split(": ", 1)[1] for line in key.read_text().splitlines() if line.startswith("# public key: "))
    return key, pub.strip()


@pytest.fixture(scope="session")
def b19(tmp_path_factory, bootstrapped):
    """Source instance with one company per release scenario, backed up and restored into a target."""
    tmp = tmp_path_factory.mktemp("b19")
    src = Inst("src", tmp).install()
    tgt = Inst("tgt", tmp).install()
    for inst in (src, tgt):
        pw = tmp / f"{inst.db}-first.pw"
        pw.write_text(secrets.token_urlsafe(18))
        if inst is src:
            inst.manage("tfai_bootstrap", "--email", synth_email(f"first-{inst.db[-6:]}"), "--password-file", str(pw))
    w = {"src": src, "tgt": tgt, "tmp": tmp}
    # one company per scenario
    w["frozen"] = Books(src, "FRZ")                       # T05-28, T11-04 (frozen transitions)
    w["frozen"].pending = w["frozen"].approved()
    w["frozen"].draft = None
    w["basic"] = Books(src, "BAS")                        # T11-05, T11-06
    w["basic"].p = w["basic"].approved()
    w["basic"].pre_snap_src = w["basic"].snapshot_source([])[0]
    w["basic"].pre_snap = w["basic"].snapshot(src=w["basic"].pre_snap_src)
    w["fresh"] = Books(src, "FRE")                        # T11-09, T11-15 (b)-(d)
    w["fresh"].d1_snap_src, w["fresh"].d1_data = w["fresh"].snapshot_source([])
    w["fresh"].d1_snap = w["fresh"].snapshot(src=w["fresh"].d1_snap_src)
    w["fresh"].designate(MEMO_GROUP, identity="books-fre-2")  # D1 superseded by D2
    w["fresh"].p = w["fresh"].approved(day="2026-02-10")
    w["unsup"] = Books(src, "UNS", spec=MEMO_NOGROUP)    # T11-15 (a)
    w["unsup"].p = w["unsup"].approved()
    w["one"], w["two"] = Books(src, "ONE"), Books(src, "TWO")  # T11-10
    w["one"].p, w["two"].p = w["one"].approved(), w["two"].approved()
    w["flag"] = Books(src, "FLG")                         # T11-11, T11-14
    w["flag"].p1 = w["flag"].approved()
    w["flag"].p2 = w["flag"].posted()
    w["nomemo"] = Books(src, "NOM", spec=KEY_NOMEMO, readback_key="LEDGER_ENTRY_ID")  # T11-16
    w["nomemo"].p1, w["nomemo"].p2 = w["nomemo"].approved(), w["nomemo"].approved()
    w["unsupported_rb"] = Books(src, "URB")               # T11-17
    w["unsupported_rb"].p3 = w["unsupported_rb"].posted()
    w["exc"] = Books(src, "EXC")                          # REV-012 D06D-R01-T01
    w["exc"].p = w["exc"].approved()
    w["ver"] = Books(src, "VER")                          # REV-012 D06D-R01-T02
    w["ver"].p = w["ver"].posted()
    w["rbx"] = Books(src, "RBX")                          # REV-016 R16-B01 (fallback MATCH evidence recoverable)
    w["rbx"].p = w["rbx"].posted()
    w["nosweep"] = Books(src, "NSW")                      # H-2 I-2 §10: release needs a complete restore sweep
    w["nosweep"].p = w["nosweep"].approved()
    # backup in maintenance, then restore into the empty target
    src.manage("tfai_maintenance", "--on")
    key, pub = age_keys(tmp)
    archive = tmp / "backup-1.tfai.age"
    out = src.manage("tfai_backup", "--out", str(archive), "--recipient", pub).stdout
    src.manage("tfai_maintenance", "--off")
    w.update(key=key, pub=pub, archive=archive, backup=json.loads(out.strip().splitlines()[-1]))
    w["restore_out"] = tgt.manage("tfai_restore", "--archive", str(archive), "--identity", str(key))
    tgt.drive.fake = src.drive.fake  # one Owner's Google Drive: the restored instance reads the same originals
    for name in ("frozen", "basic", "fresh", "unsup", "one", "two", "flag", "nomemo", "unsupported_rb", "exc", "ver",
                 "rbx", "nosweep"):
        w[name].i = tgt  # the restored copy: same ids, users and connections (credentials restored with it)
        w[name].i.creds = src.creds
        if name != "nosweep":  # H-2 §6, §10: the Owner-run restore sweep of each company before its release
            done = tgt.drive.sweep(w[name].cid, restore=True)
            assert done["complete"] and done["counts"]["checked"] == done["counts"]["unchanged"] > 0, (name, done)
    return w
