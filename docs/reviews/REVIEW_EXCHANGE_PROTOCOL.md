# Review exchange through pull requests (D-16)

Applies from TFAI-MVP-REV-CHATGPT-019 on. Records up to REV-018 were exchanged by attachment and are stored verbatim in `docs/reviews/independent/`.

1. **Request.** The builder commits the review request under `docs/reviews/` and posts a PR comment that starts with `REVIEW-REQUEST <record id>` and contains: the commit to review, the documents, the access granted by the Owner, the full reviewer prompt, and the expected output format.
2. **Record.** The reviewer posts the complete record as **one PR comment** (or a PR review) that starts with `REVIEW-RECORD <record id>`. If the reviewer cannot write to GitHub, the Owner posts the record unchanged in the same form.
3. **Storage.** The builder copies the comment body byte-for-byte to `docs/reviews/independent/<record id>.md`. The builder adds a header line with the comment URL, the comment author and the SHA-256 of the body, and replies to the comment with the storing commit.
4. **Response.** Corrections go into new commits on the same PR. The builder answers each finding in a PR comment that starts with `REVIEW-RESPONSE <record id>`, then posts the next `REVIEW-REQUEST`.
5. **Rules.** The builder never edits, summarises in place of, or marks as closed a reviewer's record. Only a reviewer record closes a finding. Only the Owner accepts work. The PR comment URL and body hash are the evidence that §11.3 of the H-2 design refers to.
