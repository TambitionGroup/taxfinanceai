#!/usr/bin/env python3
"""Re-baseline v1.0 generator (TFAI-RB-03 step C-5; Owner decision TFAI-DEC-REBASELINE-001).

Reads the four Stage 1/3 CSV baselines at BASE_COMMIT (git show), applies the explicit data in
rebaseline_v1_data.py, and writes:
  - docs/rereview/stage1/TFAI_BRS_ReReview_Register.csv              (register rev 1.0)
  - docs/rereview/stage1/TFAI_Requirements_Traceability_Matrix.csv
  - docs/rereview/stage3/TFAI_R1_Work_Packet_Map.csv                 (adds Release, FSD_1.0_Ref)
  - docs/rereview/stage1/TFAI_Acceptance_Scenario_Inventory.csv      (adds AT-065...AT-078)
  - docs/design/TFAI_FSD_1.0_Acceptance_Criteria.csv                 (FSD 1.0 Part D)
and refreshes every <!-- GEN:name --> ... <!-- /GEN:name --> block in the documents listed in GEN_DOCS.
Every R1a/R1b criterion must contain a Pass statement and an explicit "Negative:" clause
(FSD 1.0 Part D.1, review TFAI-RR-RB-001 RB-REV-008); the run stops otherwise.
The FSD 1.0 annexes (blocks annex-fsd03 and annex-fds3) are the two source designs read at BASE_COMMIT,
headings demoted two levels, otherwise byte-identical; their SHA-256 is printed in the block.

Unchanged CSV rows keep their original bytes (the register is not reproducible with one quoting
style). Every replacement is anchor-checked: a missing anchor stops the run.

Usage (from the repository root):
  python3 tools/rebaseline/rebaseline_v1.py           write the outputs
  python3 tools/rebaseline/rebaseline_v1.py --check   exit 1 if any output differs from the working tree
"""
import collections
import csv
import hashlib
import io
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import rebaseline_v1_data as D  # noqa: E402

REG = "docs/rereview/stage1/TFAI_BRS_ReReview_Register.csv"
RTM = "docs/rereview/stage1/TFAI_Requirements_Traceability_Matrix.csv"
WPM = "docs/rereview/stage3/TFAI_R1_Work_Packet_Map.csv"
SCN = "docs/rereview/stage1/TFAI_Acceptance_Scenario_Inventory.csv"
CRIT = "docs/design/TFAI_FSD_1.0_Acceptance_Criteria.csv"
GEN_DOCS = [
    "docs/rereview/stage1/TFAI_Release_Roadmap.md",
    "docs/rereview/stage1/TFAI_Product_Capability_Map.md",
    "docs/rereview/stage1/TFAI_Product_Master_BRS.md",
    "docs/rereview/stage3/TFAI_R1_Work_Packet_Plan.md",
    "docs/design/TFAI_FSD_1.0.md",
]
RELEASES = ["R0", "R1a", "R1b", "R2", "R3", "R4", "R5", "R6", "ONGOING", "DEFERRED", "REMOVED"]
R1 = ("R1a", "R1b")
REL_LABEL = {"R0": "R0 (no further delivery)", "ONGOING": "Ongoing governance",
             "DEFERRED": "Deferred child rows", "REMOVED": "Removed from scope (kept for traceability)"}
REV = f"rev {D.REG_REV}"
NEW_STATUS = f"PROPOSED (added by Owner directive, {REV})"
AMENDED_STATUS = f"PROPOSED (amended by Owner directive, {REV})"
TDS_R1 = "CRITERION_SPECIFIC; executable tests defined in TFAI-FSD-1.0 Part D and the work packet"
TDS_R2NEW = "CRITERION_SPECIFIC; executable tests defined in the R2 release FSD"
TDS_REMOVED = "NOT_APPLICABLE; removed from scope (OD-070)"
OLD_TOKEN = re.compile(r"\bR[1-5]\b")
# FSD 1.0 annexes: GEN block name -> (source path at BASE_COMMIT, annex title)
ANNEXES = {
    "annex-fsd03": ("docs/TFAI_FSD_MVP_0.3_Candidate.md", "FSD MVP 0.3 revision 3 (TFAI-FSD-MVP)"),
    "annex-fds3": ("docs/rereview/stage3/TFAI_Functional_Design_S3.md", "FD-S3 rev 0.6 (TFAI-FD-S3-001)"),
}
FSD_UNITS = (["R0 baseline"] + [f"FU-{i}" for i in range(1, 36)] + ["TFAI-BDR-S3-001"])


def die(msg):
    sys.exit("rebaseline_v1: " + msg)


def git_show(path):
    out = subprocess.run(["git", "show", f"{D.BASE_COMMIT}:{path}"], capture_output=True)
    if out.returncode:
        die(f"git show {D.BASE_COMMIT}:{path} failed: {out.stderr.decode().strip()}")
    return out.stdout.decode("utf-8")


# ---------------------------------------------------------------------------
# Raw-preserving CSV table
# ---------------------------------------------------------------------------
class _Tap:
    def __init__(self, lines):
        self.it, self.buf = iter(lines), []

    def __iter__(self):
        return self

    def __next__(self):
        line = next(self.it)
        self.buf.append(line)
        return line


def csv_line(fields):
    s = io.StringIO()
    csv.writer(s, lineterminator="\n").writerow(fields)
    return s.getvalue()


class Row:
    def __init__(self, f, raw=None):
        self.f, self.raw, self.orig = f, raw, dict(f) if raw is not None else None


class Table:
    def __init__(self, text, cols=None):
        tap = _Tap(text.splitlines(keepends=True))
        recs = []
        for rec in csv.reader(tap):
            recs.append((rec, "".join(tap.buf)))
            tap.buf = []
        self.cols = recs[0][0]
        self.header_raw = recs[0][1]
        self.rows = [Row(dict(zip(self.cols, r)), raw) for r, raw in recs[1:]]
        for r, _ in recs[1:]:
            if len(r) != len(self.cols):
                die(f"bad field count in {r[0]}")
        if self.render() != text:
            die("raw round trip is not byte-identical")
        if cols:  # structural change: every row is rewritten
            self.cols, self.header_raw = cols, None
            for row in self.rows:
                row.raw = None

    def render(self):
        out = [self.header_raw or csv_line(self.cols)]
        for row in self.rows:
            if row.raw is not None and row.f == row.orig:
                out.append(row.raw)
            else:
                out.append(csv_line([row.f.get(c, "") for c in self.cols]))
        return "".join(out)

    def index(self, key):
        return {row.f[key]: row for row in self.rows}

    def insert_after_family(self, key, new_rows, family_of):
        for nr in new_rows:
            fam = family_of(nr.f[key])
            pos = max((i for i, r in enumerate(self.rows) if family_of(r.f[key]) == fam), default=len(self.rows) - 1)
            self.rows.insert(pos + 1, nr)


def family(rid):
    return rid.split("-")[0]


def add_ids(cell, ids):
    have = [x for x in cell.split(";") if x]
    for i in ids.split(";"):
        if i and i not in have:
            have.append(i)
    return ";".join(have)


def replace_checked(where, cell, pairs):
    for old, new in pairs:
        if cell.count(old) != 1:
            die(f"{where}: anchor found {cell.count(old)} times: {old!r}")
        cell = cell.replace(old, new)
    return cell


def fu_refs(*texts):
    """FSD 1.0 unit references (FU-n, sorted by number) plus the BDR design when cited."""
    fus, bdr, r0 = set(), False, False
    for t in texts:
        fus.update(re.findall(r"FU-\d+", t or ""))
        bdr = bdr or "BDR" in (t or "")
        r0 = r0 or bool(re.search(r"§0 R0", t or ""))
    out = sorted(fus, key=lambda x: int(x[3:]))
    if r0:
        out.insert(0, "R0 baseline")
    if bdr:
        out.append("TFAI-BDR-S3-001")
    return "; ".join(out)


# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------
def build():
    report = []
    reg = Table(git_show(REG))
    rtm = Table(git_show(RTM))
    wp_base = Table(git_show(WPM))
    scn = Table(git_show(SCN))
    by = reg.index("Requirement_ID")
    wp_of = {r.f["Requirement_ID"]: r.f["Work_Packet"] for r in wp_base.rows}
    fdref_of = {r.f["Requirement_ID"]: r.f["FD_Ref_rev0.6"] for r in wp_base.rows}
    old_rel = {rid: r.f["Delivery_Release"] for rid, r in by.items()}
    base_text = {rid: dict(r.f) for rid, r in by.items()}

    # --- data corrections (disclosed in the BRS rev 0.9 change notes) ---
    nfr020 = by["NFR-020"].f
    if (nfr020["Review08_Line"], nfr020["Delivered_In_v0.1"], nfr020["Release_v0.1_Status"]) != ("—", "NO", "NOT_DELIVERED"):
        die("NFR-020 correction anchor changed")
    nfr020["Review08_Line"], nfr020["Delivered_In_v0.1"], nfr020["Release_v0.1_Status"] = "NEW", "NONE", "NONE"

    # --- release renumbering (D-12) ---
    for rid, row in by.items():
        old = old_rel[rid]
        if rid in D.RELEASE_OVERRIDE:
            new = D.RELEASE_OVERRIDE[rid]
        elif rid in D.SPLIT_WP_RELEASE:
            new = D.SPLIT_WP_RELEASE[rid][0]
        elif old == "R1":
            if wp_of.get(rid) not in D.WP_RELEASE:
                die(f"R1 row {rid} has no single work packet ({wp_of.get(rid)})")
            new = D.WP_RELEASE[wp_of[rid]]
        else:
            new = D.RELEASE_MAP[old]
        row.f["Delivery_Release"] = new
    for rid, (_, ms) in D.SPLIT_WP_RELEASE.items():
        if rid in by:
            prev = by[rid].f["Milestones"]
            by[rid].f["Milestones"] = ms + (f" | Earlier milestones: {prev}" if prev else "")

    # --- explicit release-token rewrites in text cells ---
    for (rid, col), pairs in D.TOKEN_EDITS.items():
        by[rid].f[col] = replace_checked(f"{rid}.{col}", by[rid].f[col], pairs)
    for rid, ms in D.MILESTONE_SET.items():
        if rid in by:
            by[rid].f["Milestones"] = ms

    # --- amendments (OR-01...OR-13) ---
    prev_crit = {rid: r.f["Acceptance_Criteria"] for rid, r in by.items()}
    for rid, a in D.AMEND.items():
        f = by[rid].f
        if "od" in a:
            f["Owner_Directive"] = add_ids(f["Owner_Directive"], a["od"])
        if "rv" in a:
            f["Review_Recommendation"] = add_ids(f["Review_Recommendation"], a["rv"])
        if "text" in a:
            note = f"AMENDED {REV} by {a['od']} (earlier proposed text kept here): {f['Proposed_Revised_Requirement']}"
            crit_changes = "criterion" in a or (f["Delivery_Release"] in R1 and rid in D.CRITERIA and D.CRITERIA[rid][0] != "OR+")
            if crit_changes:
                note += f" | Earlier criterion: {prev_crit[rid]}"
            if f["Text_Change"].startswith("AMENDED"):
                note += f" || Earlier amendment: {f['Text_Change']}"
            f["Text_Change"] = note
            f["Proposed_Revised_Requirement"] = a["text"]
            f["Revision_Status"] = AMENDED_STATUS
            if f["Scope_Disposition"] == "RETAINED":
                f["Scope_Disposition"] = "ENHANCED"
        if "scope" in a:
            f["Scope_Disposition"] = a["scope"]
        if "successors" in a:
            f["Successor_IDs"] = add_ids(f["Successor_IDs"], a["successors"])
        if "criterion" in a:
            f["Acceptance_Criteria"] = a["criterion"]
            f["Acceptance_Criterion_Type"] = a["type"]
        elif "text" in a and f["Acceptance_Criterion_Type"] == "OUTCOME_RESTATEMENT" and f["Delivery_Release"] not in R1:
            m = re.search(r" Scenario\(s\): ([A-Z0-9;-]+)\.$", prev_crit[rid])
            scen = add_ids(m.group(1) if m else "", D.ROW_SCENARIOS.get(rid, ""))
            f["Acceptance_Criteria"] = ("Pass when a synthetic test at an exact commit shows: " + a["text"]
                                        + (f" Scenario(s): {scen}." if scen else ""))
        if old_rel[rid] == "R0" and f["Delivery_Release"] in R1:
            f["Implementation_Gap"] = (f"R0 delivered the earlier obligation; the amended scope ({a['od']}) is the "
                                       f"{f['Delivery_Release']} gap (see Milestones).")
    for rid, (text, od) in D.DEFERRED_PART_SET.items():
        f = by[rid].f
        if not f["Deferred_or_Conditional_Part"]:
            die(f"{rid}: no deferred/conditional part to replace")
        f["Deferred_or_Conditional_Part"] = text
        f["Owner_Directive"] = add_ids(f["Owner_Directive"], od)
        if rid not in D.AMEND:
            f["Revision_Status"] = AMENDED_STATUS
    rm = by["SET-012.D"].f
    rm["Implementation_Gap"] = "Removed from scope (OD-070); no release."
    rm["Revision_Status"] = AMENDED_STATUS

    # --- new rows ---
    cap_purpose = collections.Counter((r.f["Capability_ID"], r.f["Business_Purpose"]) for r in reg.rows)
    purpose_of = {}
    for (cap, p), _ in cap_purpose.most_common():
        purpose_of.setdefault(cap, p)
    new_reg = []
    for n in D.NEW_ROWS:
        if n["id"] in by:
            die(f"new row {n['id']} already exists")
        f = {c: "" for c in reg.cols}
        f.update({
            "Requirement_ID": n["id"], "Family": n["family"], "Capability_ID": n["cap"], "Review08_Line": "NEW",
            "Original_Requirement": "(new requirement)", "Business_Purpose": purpose_of[n["cap"]],
            "MVP_0.2_Disposition": "N/A", "Release_v0.1_Status": "NONE", "Delivered_In_v0.1": "NONE",
            "Implementation_Evidence": "Not in v0.1.0-phase1.",
            "Builder_Execution_Evidence": "No assertion mapped in the release run",
            "Independent_Static_Review": "N/A", "Independent_Test_Execution": "NOT_EXECUTED",
            "Deployment": "NOT_DEPLOYED", "Acceptance": "NOT_ACCEPTED", "Review_Recommendation": n["rv"],
            "Owner_Directive": n["od"], "Scope_Disposition": "NEW", "Text_Change": "NEW",
            "Proposed_Revised_Requirement": n["text"], "Revision_Status": NEW_STATUS,
            "Implementation_Gap": n["gap"], "Delivery_Release": n["release"],
            "Milestones": D.MILESTONE_SET.get(n["id"], D.SPLIT_WP_RELEASE.get(n["id"], ("", ""))[1]),
            "Deferred_or_Conditional_Part": n["deferred"], "Dependencies_and_Risks": n["dep"],
            "Acceptance_Criteria": n.get("criterion", ""),
            "Acceptance_Criterion_Type": "SPECIFIC" if n.get("criterion") or n["release"] in R1 else "OUTCOME_RESTATEMENT",
            "Stage1_Restore_Class": "NEW",
        })
        new_reg.append(Row(f))
        if n["release"] not in R1 and not n.get("criterion"):
            die(f"new row {n['id']} outside R1 needs a criterion")
    reg.insert_after_family("Requirement_ID", new_reg, family)
    by = reg.index("Requirement_ID")

    # --- FSD 1.0 Part D criteria for every R1a/R1b row ---
    crit_src = {}
    for k in D.CRITERIA:
        if k not in by or by[k].f["Delivery_Release"] not in R1:
            die(f"CRITERIA entry {k} is not an R1a/R1b row")
    for rid, row in by.items():
        f = row.f
        if f["Delivery_Release"] not in R1:
            continue
        if rid in D.CRITERIA:
            src, _ref, text = D.CRITERIA[rid]
            if "{reg}" in text:
                if src != "OR+":
                    die(f"{rid}: {{reg}} only allowed for OR+")
                text = text.replace("{reg}", prev_crit[rid])
            f["Acceptance_Criteria"] = text
            f["Acceptance_Criterion_Type"] = "SPECIFIC"
            crit_src[rid] = src
        else:
            if f["Acceptance_Criterion_Type"] != "SPECIFIC":
                die(f"{rid} ({f['Delivery_Release']}) has no specific criterion")
            crit_src[rid] = "REGISTER_REV_0.9"
        crit = f["Acceptance_Criteria"]
        if "Pass" not in crit or "Negative:" not in crit:
            die(f"{rid}: an R1a/R1b criterion needs a Pass statement and an explicit 'Negative:' clause (FSD 1.0 D.1)")

    # --- test definition status ---
    new_ids = {n["id"] for n in D.NEW_ROWS}
    for rid, row in by.items():
        f = row.f
        rel = f["Delivery_Release"]
        if rel == "REMOVED":
            f["Test_Definition_Status"] = TDS_REMOVED
        elif rel in R1:
            f["Test_Definition_Status"] = TDS_R1
        elif f["Acceptance_Criterion_Type"] == "OUTCOME_RESTATEMENT":
            f["Test_Definition_Status"] = f"OUTCOME_ONLY; executable test definition due in the release FSD of {rel}"
        elif rid in new_ids or rid in D.AMEND and "criterion" in D.AMEND[rid]:
            f["Test_Definition_Status"] = TDS_R2NEW if rel == "R2" else f"CRITERION_SPECIFIC; executable tests defined in the release FSD of {rel}"

    # --- validations ---
    if len(reg.rows) != 402 + len(D.NEW_ROWS):
        die(f"register has {len(reg.rows)} rows")
    for rid, row in by.items():
        if row.f["Delivery_Release"] not in RELEASES:
            die(f"{rid}: unknown release {row.f['Delivery_Release']}")
        if row.f["Delivery_Release"] in R1 and row.f["Acceptance_Criterion_Type"] != "SPECIFIC":
            die(f"{rid}: R1a/R1b row is not SPECIFIC")
    # untouched text cells that still carry an old release token (report for review)
    for rid, row in by.items():
        if rid not in base_text:
            continue
        for col in ("Proposed_Revised_Requirement", "Milestones", "Deferred_or_Conditional_Part",
                     "Full_As_Revised_Rationale", "Implementation_Gap", "Dependencies_and_Risks", "Acceptance_Criteria"):
            v = row.f[col]
            if v == base_text[rid][col] and OLD_TOKEN.search(v):
                report.append(f"token-review {rid}.{col}: {', '.join(sorted(set(OLD_TOKEN.findall(v))))}: {v[:140]}")

    # --- work packet map (adds Release and FSD_1.0_Ref) ---
    wcols = ["Requirement_ID", "Family", "FD_Ref_rev0.6", "Work_Packet", "Release", "FSD_1.0_Ref", "Status"]
    wpm = Table(git_show(WPM), cols=wcols)
    add_wp = []
    for rid, wpk in D.NEW_WP.items():
        if rid in wp_of:
            die(f"{rid} already in the work packet map")
        add_wp.append(Row({"Requirement_ID": rid, "Family": family(rid), "FD_Ref_rev0.6": f"— (added in register {REV})",
                           "Work_Packet": wpk, "Status": "PROPOSED"}))
    wpm.insert_after_family("Requirement_ID", add_wp, family)
    fsd_ref = {}
    for row in wpm.rows:
        rid = row.f["Requirement_ID"]
        row.f["Release"] = by[rid].f["Delivery_Release"]
        ref = fu_refs(row.f["FD_Ref_rev0.6"], D.CRITERIA.get(rid, ("", "", ""))[1])
        if not ref:
            die(f"{rid}: no FSD 1.0 unit")
        row.f["FSD_1.0_Ref"] = ref
        fsd_ref[rid] = ref
    r1_ids = {rid for rid, r in by.items() if r.f["Delivery_Release"] in R1}
    if r1_ids != set(fsd_ref):
        die(f"work packet map and R1a/R1b rows differ: {sorted(r1_ids ^ set(fsd_ref))}")
    wp_of = {r.f["Requirement_ID"]: r.f["Work_Packet"] for r in wpm.rows}

    # --- RTM ---
    rby = rtm.index("Requirement_ID")
    new_rtm = []
    for n in D.NEW_ROWS:
        new_rtm.append(Row({
            "Requirement_ID": n["id"], "Capability_ID": n["cap"], "Design_Ref_Existing": "None", "Code_Ref": "None",
            "Test_Ref_Existing": "None", "Builder_Execution_Evidence": "No assertion mapped in the release run",
            "Acceptance_Scenarios": "", "Independent_Test_Execution": "NOT_EXECUTED", "Deployment": "NOT_DEPLOYED",
            "Acceptance": "NOT_ACCEPTED", "Design_Ref_Planned": "",
            "Trace_Note": f"Added in register {REV} (TFAI-RB-02 §4, {n['od']}). Scenario mapping is candidate."}))
    rtm.insert_after_family("Requirement_ID", new_rtm, family)
    if [r.f["Requirement_ID"] for r in rtm.rows] != [r.f["Requirement_ID"] for r in reg.rows]:
        die("RTM order differs from the register")
    r2_units = {"PLN-008": "FU-29", "PLN-009": "FU-29", "CLS-003": "FU-31", "YIN-011": "FU-33", "SHL-011": "FU-34"}
    for row in rtm.rows:
        rid = row.f["Requirement_ID"]
        g = by[rid].f
        row.f["Scope_Disposition"] = g["Scope_Disposition"]
        row.f["Delivery_Release"] = g["Delivery_Release"]
        row.f["Milestones"] = wp_of[rid] if g["Delivery_Release"] in R1 else g["Milestones"]
        row.f["Acceptance_Criterion_Type"] = g["Acceptance_Criterion_Type"]
        row.f["Test_Definition_Status"] = g["Test_Definition_Status"]
        row.f["Requirement_Revision_Status"] = g["Revision_Status"]
        if rid in D.ROW_SCENARIOS:
            row.f["Acceptance_Scenarios"] = add_ids(row.f["Acceptance_Scenarios"], D.ROW_SCENARIOS[rid])
        if g["Delivery_Release"] in R1:
            row.f["Design_Ref_Planned"] = f"TFAI-FSD-1.0 {fsd_ref[rid]}; criterion in Part D (proposed)"
        elif rid in r2_units:
            row.f["Design_Ref_Planned"] = f"TFAI-FSD-1.0 {r2_units[rid]} (outline; detailed in the R2 release FSD)"
        elif g["Delivery_Release"] == "REMOVED":
            row.f["Design_Ref_Planned"] = "None (removed from scope, OD-070)"

    # --- scenario inventory ---
    sby = scn.index("AT_ID")
    for at, row in sby.items():
        tr = row.f["Target_Release"]
        row.f["Target_Release"] = D.SCENARIO_R1[at] if tr == "R1" else D.RELEASE_MAP[tr]
    for at, e in D.SCENARIO_EDITS.items():
        f = sby[at].f
        for col, v in e.items():
            f[col] = v if col == "Target_Release" else replace_checked(f"{at}.{col}", f[col], v)
    for at, row in sby.items():
        for col in ("Milestones", "Fixture_Note"):
            if row.f[col] == row.orig[col] and OLD_TOKEN.search(row.f[col]):
                report.append(f"token-review {at}.{col}: {row.f[col][:140]}")
    od_of = {"OR-%02d" % i: "OD-%03d" % (57 + i) for i in range(1, 14)}
    for at, title, orq, rel, cov, ms, oracle, fx, fams in D.SCENARIOS_NEW:
        scn.rows.append(Row({
            "AT_ID": at, "Generic_Title": title, "Review08_Line": "—",
            "Historical_MVP_Treatment": f"NEW (TFAI-RB-02 {orq} / {od_of[orq]})", "Target_Release": rel,
            "Target_Release_Meaning": "Release in which the FULL scenario is executed for acceptance",
            "Coverage_Type": cov, "Milestones": ms,
            "Partial_Coverage_Rule": "A partial milestone passing is never reported as the scenario passing",
            "Oracle_Type": oracle, "Fixture_Note": fx, "Families": fams, "Builder_Execution": "NOT_EXECUTED",
            "Independent_Execution": "NOT_EXECUTED", "Acceptance": "NOT_ACCEPTED"}))
    known_at = {r.f["AT_ID"] for r in scn.rows}
    for row in rtm.rows:
        for at in filter(None, row.f["Acceptance_Scenarios"].split(";")):
            if at not in known_at and at != "(process)":
                die(f"{row.f['Requirement_ID']} names unknown scenario {at}")

    # --- FSD 1.0 Part D criteria file ---
    rtm_by = rtm.index("Requirement_ID")
    s = io.StringIO()
    w = csv.writer(s, lineterminator="\n")
    w.writerow(["Requirement_ID", "Release", "Work_Packet", "FSD_1.0_Units", "Criterion_Source",
                "Acceptance_Criterion", "Acceptance_Scenarios"])
    for row in reg.rows:
        rid = row.f["Requirement_ID"]
        if row.f["Delivery_Release"] in R1:
            w.writerow([rid, row.f["Delivery_Release"], wp_of[rid], fsd_ref[rid], crit_src[rid],
                        row.f["Acceptance_Criteria"], rtm_by[rid].f["Acceptance_Scenarios"]])
    crit_text = s.getvalue()

    return {"reg": reg, "rtm": rtm, "wpm": wpm, "scn": scn, "crit": crit_text, "report": report,
            "old_rel": old_rel, "crit_src": crit_src, "fsd_ref": fsd_ref}


# ---------------------------------------------------------------------------
# Generated document blocks
# ---------------------------------------------------------------------------
def gen_blocks(b):
    reg, scn = b["reg"], b["scn"]
    rows = [r.f for r in reg.rows]
    orig = lambda f: f["Review08_Line"] != "NEW"
    rel_count = collections.Counter(f["Delivery_Release"] for f in rows)
    blocks = {}

    # release counts
    t = ["| Release | Original requirements | New requirements | Total |", "|---|---|---|---|"]
    tot = [0, 0]
    for rel in RELEASES:
        o = sum(1 for f in rows if f["Delivery_Release"] == rel and orig(f))
        n = sum(1 for f in rows if f["Delivery_Release"] == rel and not orig(f))
        tot[0] += o
        tot[1] += n
        t.append(f"| {REL_LABEL.get(rel, rel)} | {o} | {n} | {o + n} |")
    t.append(f"| **Total** | **{tot[0]}** | **{tot[1]}** | **{tot[0] + tot[1]}** |")
    revised = sum(1 for f in rows if orig(f) and f["Text_Change"] not in ("NO", "NEW"))
    revised_r0 = sum(1 for f in rows if orig(f) and f["Text_Change"] not in ("NO", "NEW") and f["Delivery_Release"] == "R0")
    t.append("")
    t.append(f"Text changes are counted apart from delivery (S1R2-04): {revised} original rows have revised text "
             f"(Text_Change YES or AMENDED); {revised_r0} of them need no delivery and stay in R0. "
             f"R1 = R1a + R1b: {rel_count['R1a'] + rel_count['R1b']} rows.")
    blocks["release-counts"] = "\n".join(t)

    # release id lists
    lines = []
    for rel in RELEASES:
        ids = [f["Requirement_ID"] for f in rows if f["Delivery_Release"] == rel]
        if ids:
            lines.append(f"- **{REL_LABEL.get(rel, rel)}** ({len(ids)}): {', '.join(ids)}")
    blocks["release-ids"] = "\n".join(lines)

    # release mapping (old to new) with row counts
    old_rel = b["old_rel"]
    m = collections.Counter((old_rel.get(f["Requirement_ID"], "(new in rev 1.0)"), f["Delivery_Release"]) for f in rows)
    t = ["| Register rev 0.9 release | Register rev 1.0 release | Rows |", "|---|---|---|"]
    order = {r: i for i, r in enumerate(["R0", "R1", "R2", "R3", "R4", "R5", "ONGOING", "DEFERRED", "(new in rev 1.0)"])}
    for (o, n), c in sorted(m.items(), key=lambda x: (order[x[0][0]], RELEASES.index(x[0][1]))):
        t.append(f"| {o} | {n} | {c} |")
    blocks["release-mapping"] = "\n".join(t)

    # capability table
    caps = {}
    capname = {}
    for f in rows:
        caps.setdefault(f["Capability_ID"], []).append(f)
    dl = lambda f: f["Delivered_In_v0.1"]
    full = ("FULL", "FULL_AS_REVISED", "PROHIBITION_HOLDS")
    part = ("PARTIAL", "PARTIAL_SIMPLIFIED", "DIFFERENT_MECHANISM")
    head = ["Original", "New", "Delivered in v0.1", "Partly delivered", "Not delivered", "Process only"] + RELEASES
    t = ["| Cap | Families | " + " | ".join(head) + " |", "|---|---|" + "---|" * len(head)]
    totals = collections.Counter()
    for cap in sorted(caps):
        fs = caps[cap]
        vals = [sum(1 for f in fs if orig(f)), sum(1 for f in fs if not orig(f)),
                sum(1 for f in fs if dl(f) in full), sum(1 for f in fs if dl(f) in part),
                sum(1 for f in fs if dl(f) == "NONE"), sum(1 for f in fs if dl(f) == "PROCESS")]
        vals += [sum(1 for f in fs if f["Delivery_Release"] == rel) for rel in RELEASES]
        for i, v in enumerate(vals):
            totals[i] += v
        fams = ", ".join(sorted({f["Family"] for f in fs}))
        t.append(f"| {cap} | {fams} | " + " | ".join(str(v) for v in vals) + " |")
    t.append("| **Total** | | " + " | ".join(f"**{totals[i]}**" for i in range(len(head))) + " |")
    blocks["capability-table"] = "\n".join(t)

    # capability releases (for the cards)
    t = ["| Cap | Releases with deliveries (rows) |", "|---|---|"]
    for cap in sorted(caps):
        c = collections.Counter(f["Delivery_Release"] for f in caps[cap])
        t.append(f"| {cap} | " + ", ".join(f"{rel} ({c[rel]})" for rel in RELEASES if c[rel]) + " |")
    blocks["capability-releases"] = "\n".join(t)

    # brs summary line
    nnew = sum(1 for f in rows if not orig(f))
    blocks["brs-counts"] = (f"{len(rows)} rows: {sum(1 for f in rows if orig(f))} original (Review-08) and {nnew} new "
                            f"(including deferred and removed child rows); R1a {rel_count['R1a']}, R1b {rel_count['R1b']}, "
                            f"R2 {rel_count['R2']}, R3 {rel_count['R3']}, R4 {rel_count['R4']}, R5 {rel_count['R5']}, "
                            f"R6 {rel_count['R6']}, R0 {rel_count['R0']}, ongoing {rel_count['ONGOING']}, "
                            f"deferred {rel_count['DEFERRED']}, removed {rel_count['REMOVED']}")

    # criterion types
    ct = collections.Counter(f["Acceptance_Criterion_Type"] for f in rows)
    blocks["criterion-types"] = (f"Register rev {D.REG_REV}: {ct['SPECIFIC']} rows SPECIFIC and {ct['OUTCOME_RESTATEMENT']} "
                                 f"OUTCOME_RESTATEMENT. Every R1a and R1b row is SPECIFIC "
                                 f"({rel_count['R1a'] + rel_count['R1b']} rows; criteria in TFAI-FSD-1.0 Part D).")

    # work packets per release
    wpc = collections.Counter((r.f["Release"], r.f["Work_Packet"]) for r in b["wpm"].rows)
    t = ["| Release | Work packet | Requirement rows |", "|---|---|---|"]
    wpo = ["WP-00", "WP-01", "WP-09a", "WP-02", "WP-03", "WP-04", "WP-05", "WP-06", "WP-07", "WP-08",
           "WP-09a/WP-09b", "WP-09b", "WP-10", "WP-11", "WP-01/WP-08"]
    for (rel, wpk), c in sorted(wpc.items(), key=lambda x: (x[0][0], wpo.index(x[0][1]) if x[0][1] in wpo else 99)):
        t.append(f"| {rel} | {wpk} | {c} |")
    t.append(f"| **Total** | | **{sum(wpc.values())}** |")
    blocks["wp-release-counts"] = "\n".join(t)

    # criteria sources
    cs = collections.Counter(b["crit_src"].values())
    blocks["criteria-sources"] = "\n".join(
        ["| Criterion source | Meaning | Rows |", "|---|---|---|",
         f"| NEW | Written for FSD 1.0 (the rev 0.9 criterion restated the requirement) | {cs['NEW']} |",
         f"| OR | Taken from the Owner requirement analysis (TFAI-RB-02 §4) | {cs['OR']} |",
         f"| OR+ | Register rev 0.9 criterion kept and the Owner requirement criterion added | {cs['OR+']} |",
         f"| REGISTER_REV_0.9 | Register rev 0.9 criterion was already specific; kept unchanged | {cs['REGISTER_REV_0.9']} |",
         f"| RB | Revised for independent review TFAI-RR-RB-001 (RB-REV-001…012): finding corrections and explicit negative clauses | {cs['RB']} |",
         f"| **Total** | R1a and R1b rows | **{sum(cs.values())}** |"])

    # scenario counts
    sc = collections.Counter(r.f["Target_Release"] for r in scn.rows)
    blocks["scenario-counts"] = "\n".join(
        ["| Target release | Scenarios |", "|---|---|"] + [f"| {rel} | {sc[rel]} |" for rel in RELEASES if sc[rel]]
        + [f"| **Total** | **{sum(sc.values())}** |"])
    tgt = {rel: [r.f["AT_ID"] for r in scn.rows if r.f["Target_Release"] == rel] for rel in RELEASES}
    blocks["scenario-targets"] = "\n".join(f"- **{rel}** ({len(v)}): {', '.join(v)}" for rel, v in tgt.items() if v)

    # FSD 1.0: requirements per unit, and the two annexes
    blocks["fsd-unit-requirements"] = unit_block(b)
    for name, (path, title) in ANNEXES.items():
        blocks[name] = annex_block(path, title)
    return blocks


def annex_block(path, title):
    """Source design at BASE_COMMIT with Markdown headings demoted two levels (not inside fences)."""
    raw = git_show(path)
    if os.path.exists(path) and open(path, encoding="utf-8").read() != raw:
        die(f"{path} differs from {D.BASE_COMMIT}; Annex would not match the working tree")
    sha = hashlib.sha256(raw.encode("utf-8")).hexdigest()
    out, fence = [], False
    for line in raw.split("\n"):
        if line.startswith("```") or line.startswith("~~~"):
            fence = not fence
        if not fence and re.match(r"#{1,4} ", line):
            line = "##" + line
        out.append(line)
    body = "\n".join(out).rstrip("\n")
    head = (f"> Source: `{path}` at commit `{D.BASE_COMMIT}`, {title}; SHA-256 `{sha}`; "
            f"{raw.count(chr(10))} lines. Headings are demoted two levels; every other byte is unchanged. "
            f"Generated by `tools/rebaseline/rebaseline_v1.py`; `--check` fails if this copy differs from the source.")
    return head + "\n\n" + body


def unit_block(b):
    """R1a/R1b requirements per FSD 1.0 unit, from the criteria file data."""
    reg = b["reg"]
    by_unit = collections.OrderedDict((u, []) for u in FSD_UNITS)
    for row in reg.rows:
        rid, rel = row.f["Requirement_ID"], row.f["Delivery_Release"]
        if rel not in R1:
            continue
        for u in filter(None, b["fsd_ref"][rid].split("; ")):
            if u not in by_unit:
                die(f"{rid}: unknown FSD 1.0 unit {u}")
            by_unit[u].append(f"{rid} ({rel})")
    t = ["| Unit | R1a and R1b requirements whose criterion cites the unit | Count |", "|---|---|---|"]
    for u, ids in by_unit.items():
        if ids:
            t.append(f"| {u} | {', '.join(ids)} | {len(ids)} |")
    return "\n".join(t)


GEN_RE = re.compile(r"(<!-- GEN:([a-z0-9-]+) -->\n)(.*?)(<!-- /GEN:\2 -->)", re.S)


def refresh(text, blocks, path):
    def sub(m):
        name = m.group(2)
        if name not in blocks:
            die(f"{path}: unknown GEN block {name}")
        return m.group(1) + blocks[name] + "\n" + m.group(4)
    return GEN_RE.sub(sub, text)


def main():
    check = "--check" in sys.argv[1:]
    b = build()
    outputs = {REG: b["reg"].render(), RTM: b["rtm"].render(), WPM: b["wpm"].render(),
               SCN: b["scn"].render(), CRIT: b["crit"]}
    blocks = gen_blocks(b)
    for p in GEN_DOCS:
        if os.path.exists(p):
            cur = open(p, encoding="utf-8").read()
            outputs[p] = refresh(cur, blocks, p)
    bad = []
    for p, text in outputs.items():
        cur = open(p, encoding="utf-8").read() if os.path.exists(p) else None
        if cur != text:
            bad.append(p)
            if not check:
                with open(p, "w", encoding="utf-8", newline="") as fh:
                    fh.write(text)
    for line in b["report"]:
        print(line)
    if check:
        if bad:
            print("OUT OF DATE: " + ", ".join(bad))
            sys.exit(1)
        print("rebaseline_v1 --check: all outputs up to date")
    else:
        print("written: " + (", ".join(bad) if bad else "nothing (already up to date)"))


if __name__ == "__main__":
    main()
