# TFAI-DEC-MVP-DEV-06H: phase-1 go-live (platform neutrality, phase-1 admission without drill or backup attestation)

Version: 1.0
Status: APPROVED (Product Owner decision)
Date: 2026-12-04 (America/Toronto)
Classification: PRIVATE

**Authority.** The Product Owner wrote in the TaxFinanceAI project conversation on 2026-12-04:

- 17:13: "1. 项目第一阶段不用合规决定；2.Claude和ChatGPT是平等地位，可以一个平台就能完成·，而不是强制必须2个平台；3. 不演练，直接用我自己公司数据，看结果，找问题，留待下一版更正升级。现在进入收尾，还有什么要做，定义项目准备上线。"
- 19:38, after the builder asked how to read item 2: "1. 改为执行合规；2.产品本身要支持只用 ChatGPT 或只用 Claude 运行；3.不需要备份，数据我已备份，项目现在是空的。"
- 19:40, on the builder's phase-1 plan (decision record, code package P1, ChatGPT connection test, compliance decision, Desktop clients, release, deployment and admission, merge, known-issue list): "1.同意；2.由你自审".

This record transcribes those messages. It is not a new approval and not a cryptographic signature. Where 17:13 and 19:38 differ, the later message governs.

## 1. Decisions

| ID | Decision | Replaces |
|---|---|---|
| H-01 | **Compliance decision is executed.** Before real data the Owner records a compliance decision (runbook §8.3) for every path. Nothing in this record waives it. | (19:38 replaces item 1 of 17:13) |
| H-02 | **Platform neutrality.** The product must run with only ChatGPT or only Claude as the AI assistant. No step may require a particular assistant. Where an assistant cannot do a step (for example copying a file between Drive folders), an Operator command does it. | — |
| H-03 | **Phase 1 without recovery drill and without backup attestation.** The real-data admission of phase 1 does not require the recovery drill receipt (H2-DRILL-1) nor the drill company's backup attestation. The Owner keeps his own backup of the source documents; the instance holds no data. The Owner records this waiver in the database (`tfai_phase1_waiver`) with a typed phrase before the admission. Phase 1 uses the Owner's own company data; defects found are corrected in the next version. | D-13 (independent backup before real data) and D-15 (tested backup restore before real data), for phase 1 only |
| H-04 | **Review of package P1 by the builder.** Code package P1 (H-02, H-03) is reviewed by the builder itself; the record is a builder self-review stored like the independent records and listed as the final implementation review. An independent ChatGPT review is optional. | D-16, for P1 only (the exchange format stays) |

## 2. Risk accepted by the Owner

- No tested restore of the instance before real data; a database loss is recovered from the Owner's own source backup by re-entering the documents.
- The phase-1 code (P1) is not independently reviewed.
- Defects found with real data are corrected in the next version, not before go-live.

## 3. Controls that remain

Every other admission check stays: the Owner's typed SHA-256 of the review list, every stored review record re-fetched and compared, the release record and the recorded deployment of that release, the compliance decision (all paths `PERMITTED` or `NOT_USED`, the verifier `PERMITTED`, account and projects), the typed admission phrase, company isolation (RLS), audit, deterministic financial calculations, and manual external financial actions (no automatic payments, filing, posting or sending).

## 4. Status

| Item | Status |
|---|---|
| This record | APPROVED (transcription) |
| Package P1 | to be implemented, builder-tested and builder-reviewed on `dev/sprint-04` |
| Merge to `main`, deployment, admission | Owner actions, after P1 |
