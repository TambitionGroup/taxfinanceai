# V-10 restore method on Neon: owner-role check (builder evidence)

Date: 2026-12-11. Target: the Stage 3 QA Neon test project (synthetic, PostgreSQL 17.12). Run through the Neon
connector as the project owner role `neondb_owner`. Builder evidence, not independent verification (OD-040).
Project identifiers are kept out of the repository.

## Facts read

| Check | Result |
|---|---|
| `neondb_owner` attributes | NOSUPERUSER, BYPASSRLS, CREATEROLE; member of `pg_read_all_data` with ADMIN |
| `has_parameter_privilege('session_replication_role','SET')` | false (agrees with TFAI-RR-S3-REV-001) |
| Owner creates `tfai_s3_backup_probe NOLOGIN BYPASSRLS NOINHERIT` + `GRANT pg_read_all_data` | succeeded: role is NOSUPERUSER, BYPASSRLS, read-only member of `pg_read_all_data` (dropped afterwards) |

Neon documentation (https://neon.com/docs/manage/roles, read 2026-12-11): roles created with SQL get no
`neon_superuser` membership; roles created in the Console/API do. A SQL-created reader therefore has exactly
the privileges granted to it.

## Owner-method restore, one transaction

A NOLOGIN role `tfai_s3_owner_probe` (NOSUPERUSER, NOBYPASSRLS) owned a scratch schema with a parent table
(ENABLE + FORCE RLS, tenant policy, statement-level append-only trigger blocking UPDATE/DELETE/TRUNCATE) and a
child table (FK to parent and a self-FK). As that role, in one transaction:

1. `ALTER TABLE ... NO FORCE ROW LEVEL SECURITY`; `DISABLE TRIGGER USER`;
2. drop both foreign keys; `TRUNCATE` both tables (the TRUNCATE-blocking trigger was disabled);
3. insert the child rows before their parent (order no longer matters);
4. re-add both foreign keys (full validation); `setval` on the identity sequence;
5. `ENABLE TRIGGER USER`; `FORCE ROW LEVEL SECURITY`.

Result: `current_user = tfai_s3_owner_probe`, `bypass = false`; after step 5 the owner saw 0 parent rows under
forced RLS (policy enforced on the owner again), 2 child rows, `relforcerowsecurity = true`, 1 user trigger
enabled, 2 validated FKs; a later orphan insert raised `foreign_key_violation`. The scratch schema and role were
dropped in the same transaction.

Conclusion: the restore method of Functional Design rev 0.3 FU-8 needs only table ownership, which the release
owner role has on Neon. No superuser, no BYPASSRLS, no `session_replication_role`. The full-schema run of the same
method is `V-10_owner_restore_builder.json` (local PostgreSQL 17.12, fresh release install as target).
