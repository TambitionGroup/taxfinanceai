# V-14 Neon free tier: pgcrypto, export time and size (builder evidence, 2026-12-11)

Environment: new Neon project `tfai-stage3-qa-synthetic` (id `nameless-surf-00931640`), created for Stage 3 in the Owner's Neon organization, synthetic data only, compute fixed at 0.25 CU, PostgreSQL 17.12 (aarch64). Production project `holy-math-19980538` was not touched. Run through the Neon MCP connector as `neondb_owner` (not superuser, `BYPASSRLS` true).

| Check | Result |
|---|---|
| `pgcrypto` 1.3 and `btree_gist` 1.7 install | OK |
| Whole-table serialization of 300,000 rows (62.4 MB JSON) into one value | **FAILED: out of memory** (SQLSTATE 53200) at 0.25 CU |
| Same data serialized in keyset batches of 5,000 rows, each batch encrypted with `pgp_pub_encrypt_bytea` (RSA-3072 test key, zlib) and stored, all in one REPEATABLE READ transaction | OK: 60 chunks, 18.1 MB ciphertext, **4.3 s** |
| Every chunk encrypted to the expected key (`pgp_key_id` = test encryption subkey `A2A7E4554025103F`) | OK |
| Branch logical size limit reported for the project | 1 GiB |

Consequence for the design (Architecture §4.4): the export must serialize **by row batches**, never a whole table in one value. The transient ciphertext (about 30% of the JSON size here) fits easily in the free allowance for the stated volume. Synthetic tables were dropped after the run; the project is kept for the maintainer QA profile (OD-037) and release drills, and can be deleted on the Owner's word.

Not covered here: data transfer quota of a nightly fetch by K4, compute hours per month (checked when K4 runs nightly).
