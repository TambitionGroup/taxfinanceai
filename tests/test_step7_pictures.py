# Copyright 2026 the TaxFinanceAI authors
# SPDX-License-Identifier: Apache-2.0
"""Next version, step 7 (TFAI-DEC-NEXT-007; R-255, R-258, R-260, R-278, R-279; criterion 5.36): the papers that a customer gets and the pages of the step as pictures.
An invented company makes its invoice, quote, credit note, receipt and statement of account in the three languages and the three layouts; a browser draws every page of them, and
every page of the app. The test measures them; a person looks at them one by one (docs/design/TFAI_NEXT7_Look_List.md). The reports, the internal reports and the resolution
are drawn from the books of the invented year (tests/test_invented_year.py). Synthetic data only."""
import base64
import struct
import zlib

import pytest

from . import pictures
from .test_sale_papers import (
    NOW,
    act,
    customer,
    income,
    invoice,
    leave,
    look,
    row,
    sale,
)
from .test_settle_papers import company, did, do, given, money, settle
from .test_trade_records import add, call
from .test_wp02_intake import at
from .test_wp13_invoices import web
from .test_wp15_registers import made

HERE = "tests/test_step7_pictures.py"
LAYOUTS = ("CLEAR", "FRAMED", "TWO_LANGUAGES")
# who buys, the words of the paper, and what was sold; the names are invented
BUYERS = {
    "EN": {"name": "Synthetic Harbour Design Ltd.", "contact": "Robin Example", "ship": {"ship_name": "Workshop of Harbour Design", "ship_line1": "200 Example Avenue", "ship_line2": "Unit 5", "ship_city": "Hamilton", "ship_province": "ON",
                                                                                        "ship_postal": "L8P 1A1", "ship_country": "CA", "ship_phone": "905-555-0142", "ship_note": "Deliver at the back door"},
           "title": "Invoice for the sign", "subheading": "First part of the order", "reference": "PO-2041", "reason": "One of the signs came back",
           "lines": ["Design of a sign for the front door, with two drafts and one correction", "Printing of 500 cards"], "product": "Workshop hour", "unit": "hour",
           "notes": "Payment by e-transfer or cheque.\nPlease name the number of this invoice.", "footer": "Thank you for your order.", "quote": "Quote for the second sign"},
    "ZH": {"name": "合成设计有限公司", "contact": "王先生", "ship": {"ship_name": "合成设计有限公司 工作间", "ship_line1": "200 Example Avenue", "ship_city": "Hamilton", "ship_province": "ON", "ship_postal": "L8P 1A1", "ship_country": "CA",
                                                            "ship_phone": "905-555-0142", "ship_note": "请送到后门"},
           "title": None, "subheading": "第一部分", "reference": "PO-2042", "reason": "退回一个门牌",
           "lines": ["按客户要求设计门牌，包括两次初稿和一次修改", "印刷名片 500 张"], "product": "制作工时", "unit": "小时", "notes": "可用电子转账或支票付款。\n付款时请注明发票号码。", "footer": "感谢合作。", "quote": None},
    "ZHT": {"name": "合成設計有限公司", "contact": "王先生", "ship": {"ship_name": "合成設計有限公司 工作間", "ship_line1": "200 Example Avenue", "ship_city": "Hamilton", "ship_province": "ON", "ship_postal": "L8P 1A1", "ship_country": "CA",
                                                             "ship_phone": "905-555-0142", "ship_note": "請送到後門"},
            "title": None, "subheading": "第一部分", "reference": "PO-2043", "reason": "退回一個門牌",
            "lines": ["按客戶要求設計門牌，包括兩次初稿和一次修改", "印刷名片 500 張"], "product": "製作工時", "unit": "小時", "notes": "可用電子轉帳或支票付款。\n付款時請註明發票號碼。", "footer": "感謝合作。", "quote": None},
}


def logo():
    """A picture with colours: a blue field with a light ring."""
    def part(name, data):
        return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))

    w, h, rows = 300, 100, []
    for y in range(h):
        line = b"\x00"
        for x in range(w):
            far = ((x - 50) ** 2 + (y - 50) ** 2) ** 0.5
            line += b"\xf2\xc1\x4e" if 26 < far < 40 else b"\xff\xff\xff" if x > 110 and 30 < y < 70 and (x // 22) % 2 else b"\x1f\x4e\x79"
        rows.append(line)
    return base64.b64encode(b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(b"".join(rows))) + part(b"IEND", b"")).decode()


@pytest.fixture(scope="module")
def sold(tmp_path_factory, bootstrapped):
    w0 = made(tmp_path_factory, "pic", ledger=False, accept=False)
    inst = w0["inst"]
    inst.as_delivered()
    at(inst, NOW)
    inst.bank_rates(("USD", "2026-07-10", "1.37"))
    w = company(w0, "PIC", usd=True)
    web(w, "catalog_logo_set", data=logo())
    for lang, b in BUYERS.items():
        b["record"] = customer(w, b["name"], language=lang, contact=b["contact"], phone="416-555-0123", email=f"{lang.lower()}@synthetic.invalid", **b["ship"])
        b["item"] = add(w, "PRODUCT", b["product"], price="85.00", unit=b["unit"], income_account=income(w))["id"]
    return w


def a_year_of_papers(w):
    """Five kinds of paper, each in three layouts and three languages; an invoice in US dollars with its amount in Canadian dollars, and one that takes more than a page."""
    def lines(b):
        return [row(b["lines"][0], "1250.00"), row(b["lines"][1], "0.38", quantity="500"), {"product": b["item"], "quantity": "7.5", "unit": b["unit"], "price": "85.00"}]

    for n, layout in enumerate(LAYOUTS, 1):
        look(w, layout=layout, colour=("1F4E79", "7A1F1F", "24502F")[n - 1])
        for b in BUYERS.values():
            c = b["record"]
            words = {k: b[k] for k in ("title", "subheading", "reference", "notes", "footer") if b[k]}
            r = leave(w, invoice(w, c, *lines(b), date=f"2026-0{3 + n}-0{n}", discount_kind="PERCENT", discount="5", **words))
            q = {**words, "title": b["quote"]} if b["quote"] else words
            leave(w, sale(w, "QUOTE", customer=c["id"], lines=lines(b), date="2026-07-10", until="2026-08-10", deposit="500.00", **q))
            did(act(w, r, "CREDIT", amount="226.00", reason=b["reason"]))
            p = settle(w, "PAYMENT", {"customer": c["id"], "account": money(w), "day": f"2026-0{4 + n}-10", "amount": "1000.00", "method": ("ETRANSFER", "CHEQUE", "CARD")[n - 1], "shares": given((r, "1000.00"))})
            assert do(w, p, "PAPER")["state"] == "REQUESTED"
            assert call(w, "settle_do", action="STATEMENT", customer=c["id"], view="PERIOD", **{"from": f"2026-04-0{n}", "to": "2026-07-10"})["state"] == "REQUESTED"
    look(w, layout="CLEAR", colour="1F4E79")
    usd = customer(w, "Synthetic Lake Trading Inc.", bill_line1="12 Example Road", bill_city="Buffalo", bill_province="NY", bill_postal="14201", bill_country="US", currency="USD", taxes=["GST_ZERO"])
    leave(w, invoice(w, usd, row("Design of a sign for the export", "900.00"), date="2026-07-10"))
    leave(w, invoice(w, BUYERS["EN"]["record"], *(row(f"Synthetic part {i} of the work at the workshop, with the material that was used", f"{20 + i}.00", quantity="2") for i in range(1, 46)), date="2026-07-10"))


# 5.36
def test_every_paper_for_a_customer_is_drawn_in_three_languages_and_three_layouts(sold, tmp_path, capsys):
    w = sold
    a_year_of_papers(w)
    rows = w["inst"].sql("SELECT o.report, o.name, o.spec, public.tfai_sale_logo(o) ->> 'logo' FROM public.tfai_output o WHERE o.company_id = %s AND o.spec ->> 'layout' = 'SALE' ORDER BY o.report, o.requested_at, o.name", [w["bk"].cid])
    kinds = {"SALE_INVOICE": 11, "SALE_QUOTE": 9, "SALE_CREDIT": 9, "SALE_RECEIPT": 9, "SALE_STATEMENT": 9}
    assert {k: sum(r[0] == k for r in rows) for k in {r[0] for r in rows}} == kinds
    both = {(r[2]["sale"]["layout"], r[2]["sale"]["language"]) for r in rows}
    assert both == {(a, b) for a in LAYOUTS for b in BUYERS} and all(r[3] for r in rows)
    said = pictures.papers(capsys, tmp_path, "sale", HERE, rows)
    assert [s["name"] for s in said if s["sheets"] != 1] == [r[1] for r in rows if len(r[2]["sale"].get("lines") or []) == 45]


# 5.36, 5.37
def test_every_page_of_the_step_is_drawn(tmp_path, capsys):
    said = pictures.draw(capsys, tmp_path, "page", HERE, "pages")
    assert len({s["name"] for s in said}) == 106 and {(s["lang"], s["width"]) for s in said} == {("en", 1440), ("zh", 390), ("en", 1100), ("zht", 1440)}
