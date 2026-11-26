# Synthetic fixture definitions — Sprint 01 (FX-M01 subset, FX-M12 smoke)

All data is synthetic and generated at test time. Emails use the reserved `.invalid` TLD (RFC 2606): `<label>-<random>-<run>@synthetic.invalid`. Passwords are random per run (`secrets.token_urlsafe`) and never stored in the repository. No real person, company or financial record is used.

## FX-M01 identities (created through the Operator CLI `tfai_provision_user`)

| Label | Entitlement | Memberships (B-03 module, created via product paths) |
|---|---|---|
| OWNER-A | COMPANY_CREATE | CO-A Owner (creator) |
| USER-A | — | CO-A User (invitation) |
| CPA-AB | CPA_CLIENT_CREATE | CO-A CPA, CO-B CPA (invitations); CO-C and CO-P creator (CPA) |
| OWNER-B | COMPANY_CREATE | CO-B Owner; creator of CO-R, CO-RACE-1..3 |
| USER-B | — | CO-B User |
| USER-X | — | granted then revoked in CO-A (T01-11) |
| OWNER-C | — | intended first Owner of CO-C |
| OWNER-A2 | — | second Owner in CO-R / CO-RACE-* |
| NOENT | — | none (entitlement denial) |
| OUTSIDER | — | none; forged Owner row in CO-P (test-only, superuser) |
| ENT-REV | COMPANY_CREATE then revoked | CO-ENT Owner |

## FX-M01 companies

| Label | Legal name (synthetic) | Created by | State |
|---|---|---|---|
| CO-A | CO-A Synthetic Ltd | OWNER-A | ACTIVE |
| CO-B | CO-B Synthetic Inc | OWNER-B | ACTIVE |
| CO-C | CO-C Synthetic Client | CPA-AB (client) | OWNER_PENDING → ACTIVE on OWNER-C acceptance |
| CO-P | CO-P Pending | CPA-AB (client) | OWNER_PENDING (never accepted) |
| CO-R, CO-RACE-1..3, CO-ENT | various | OWNER-B / ENT-REV | ACTIVE |

## Fixture paths and their limits

- `tests/fixtures.py::make_user` — Operator CLI path (real).
- `tests/test_b03_membership.py` — companies, invitations and memberships only through HTTP views and SECURITY DEFINER functions (real).
- `tests/test_b02_isolation.py` — companies/memberships inserted by the PostgreSQL superuser (`super_company`, `super_membership`) so that isolation is tested independently of the B-03 write path. Test-only.
- Superuser is also used for: back-dating one invitation expiry (T01-09), forging an Owner row in an OWNER_PENDING company (T01-21 DB guard), attempting audit tampering and ownerless commits (T01-15, T01-20). None of these has a product path.

## FX-M12 smoke (`ops/smoke_fresh_install.sh`)

Database `tfai_smoke`; identity `smoke-first@synthetic.invalid`; company "Smoke Synthetic Ltd".
