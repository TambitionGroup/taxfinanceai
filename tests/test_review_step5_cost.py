# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Probe of the independent review of step 5 (head 3d9abcc), limit 39 of step 4. It records what the program does today: a pass confirms the behaviour
described. Synthetic data only. Not part of the builder's branch."""
from .test_cost_items import cw  # noqa: F401
from .test_wp03_dependency import val
from .test_wp05_supplier import doc
from .test_wp13_invoices import full, web
from .test_wp17_costs import Y


def test_observed_an_ai_private_flag_makes_the_form_default_replace_the_reviewed_part(cw):  # noqa: F811
    w, i, bk = cw, cw["inst"], cw["bk"]
    src = i.register(bk.usr, bk.cid, b"%PDF-1.4 a synthetic yearly bill of the review", "yearly review.pdf", "application/pdf")
    item = web(w, "cost_item_enter", source_id=src, use="HOME_INSURANCE", party="Quarry Mutual", from_date="2026-05-01", to_date="2026-05-31", date="2026-05-20", total="240.00", tax="0", payer="OWNER", paid_by="Sam Example")["item"]
    web(w, "cost_item_review", item_id=item["item_id"], version_no=1, decision="ACCEPT")
    copy, sha = i.sql("SELECT b.copy_file_id, s.blob_sha256 FROM tfai_custody_binding b JOIN tfai_source_record s ON s.id = b.source_id WHERE s.id = %s ORDER BY b.binding_no DESC LIMIT 1", [src])[0]
    rec = i.ok(bk.owner, "extraction_submit", company_id=bk.cid, source_id=src, copy_file_id=copy, host="claude", model="synthetic-model-1", observed_sha256=sha, classification={"kind": "BILL", "evidence": ["supplier header"]},
               values=[val(k, v, 10 + m) for m, (k, v) in enumerate(doc("Quarry Mutual", "240.00", "2026-05-20", "QM-R", buyer="CO-INV Synthetic"))])
    i.ok(bk.owner, "invoice_review", company_id=bk.cid, record_id=rec["record_id"], result="OK", private_cost=True)
    seen = web(w, "invoice_documents", fiscal_year=Y, view="REVIEW", source_id=src)["review"]["invoice"]
    # the page then preselects PERSONAL (worker/src/invoice_review_view.js:104) and says that the invoice takes over the part
    assert (seen.get("cost"), float(seen["entered_cost"]["share"])) == ("COMPANY", 27.5), seen
    web(w, "invoice_mark", source_id=src, mark="ACCEPTED", cost="PERSONAL")  # one press, the form as it stands; no reason is asked
    got = next(d for d in full(w, "EXPENSE")["documents"] if d["number"] == "QM-R")
    assert (got["value"], float(got["share"]), got["use"]) == (24000, 0.0, "HOME_INSURANCE"), got
