# Sprint 01 API migration evidence

Approved sanitized ZIP SHA-256: 581b1d2b9c85efcb73147b16fd500adee3fbbf280c42537f5973c63ff7265303

Sanitized bundle SHA-256: 3ec0852f0982dbb3a45b0bd6e8ce58c528ea8085d31551541ee40fd42d0e6508

The current migration reverified ZIP CRC, inner manifest, local strict Git integrity, nine commits and expected sanitized HEAD. Re-scanned sanitized blobs and commit objects for known workspace URL/path, private-key and common API-token patterns: zero matches in these patterns. This is not a comprehensive secret detector or public-release clearance. Prior sanitization review classified example local connection strings as placeholders. No unsanitized Git objects were uploaded.

99 unique blob SHA values matched API responses. All nine reconstructed root tree SHAs matched sanitized source, preserving all file bytes, paths and modes. All nine replayed commits were read back by API and verified against tree SHA and expected parent. Replay starts from existing initial main commit 7e6eb926685f87aaa0aff12b6e91c8cb7e0add92. Source HEAD b3f8efc45575dca4b041e076a60e5c3ff530237c maps to b0a987af03477c945bfe1c32ceda31201bf5293f. See complete mapping CSV.

Original builder-tested commit 39307e78e858af55b864bd133646ec9626e6b56f maps to sanitized 14cce8253890a9924e8ad09262acf02fbf4e76e9 and replay e36c5bdf65aa4a2df210d8f3afc121b5aeb8e848. This mapping preserves historical evidence only; it is not a new execution or independent test result. Builder reported 59 passing pytest tests and fresh-install smoke success; independent tests NOT_EXECUTED.

Original and sanitized bundles remain in private custody. API commit metadata and SHA differ by explicit V1.2 authorization; original signature identity was not independently verified. A separate governance integration commit is required to include main governance without changing the source tree's product files. Final remote ref/PR evidence will be recorded on the QA branch after readback.
