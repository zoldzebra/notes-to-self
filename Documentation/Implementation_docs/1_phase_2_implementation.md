# Phase 2 implementation

**Plan:** [Phase 2 implementation plan](../Plans/2_phase_2_implementation_plan.md)

## Scope and decisions

- Added runtime note policy validation, grapheme-aware creation validation and UTC calendar-month date calculation.
- Added an owner-associated notes table with a resolved PostgreSQL date and encrypted body fields. The `Notes` context creates notes without accepting a client-supplied owner or check-back date.
- Encrypt bodies with AES-256-GCM using a fresh random nonce and one runtime-provided key. Authentication data binds the owner, check-back date and key version. No plaintext body or key is stored in PostgreSQL. Automatic key rotation is not implemented.
- `NOTES_ENCRYPTION_KEY` is a Base64-encoded 32-byte key. Production startup and migrations require it. Development uses a publicly known default unless overridden, and tests use a separate test-only key; neither protects sensitive data. See the [README](../../README.md) and [Railway deployment](../../RAILWAY.md) for provisioning and backup requirements.
- **Telemetry decision:** The user chose a standard LiveView creation form, accepting that LiveView event telemetry contains plaintext note bodies. Phoenix parameter filtering excludes the `body` field from its event logs, but it does not redact telemetry metadata; telemetry handlers must be trusted not to record or export it. This is an explicit exception to the PRD's original no-plaintext-in-telemetry requirement.
- The creation form uses the centralized policy for interval choices and the character count. Due/read/deletion interfaces remain out of scope.
- Development adds a non-default Today option that stores the current UTC date; test and production defaults reject it. Due-note display remains Phase 3 work.

## Verification

- Fresh PostgreSQL migrations, rollback and re-migration passed in a dedicated temporary test database, which was subsequently dropped.
- `mix format --check-formatted`, `MIX_ENV=test mix compile --warnings-as-errors`, and `mix coveralls` passed; 42 tests passed with 100% executable-line coverage.
- `mix assets.build` and `docker build -t notes-to-self-ci .` passed. Production container runtime accepted a valid test key and rejected a malformed key.
- Note policy, Unicode validation, calendar-month calculation, crypto authentication and PostgreSQL creation tests cover the domain boundary.
- A browser check against a temporary isolated database verified registration, character counting, date preview, note submission and form reset. The temporary database was removed afterward.

## Remaining checks

- Verify the sealed Railway key is available before deploying or running pre-deploy migrations. No Railway deployment or backup restore was performed.
- Review telemetry handlers before adding integrations or deploying; the standard LiveView form exposes plaintext bodies in event metadata.
