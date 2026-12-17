# Phase 1 implementation

**Plan:** [Phase 1 implementation plan](../Plans/1_phase_1_implementation_plan.md)

## Scope and decisions

- Generated a Phoenix 1.8/LiveView application with PostgreSQL and an `Accounts` context. Registration uses case-insensitive unique usernames and Argon2 password hashes; no email or account recovery is provided.
- Added hashed server-side session tokens, HTTP and LiveView authentication, session renewal, logout revocation, live-session disconnection, and per-event revalidation. Note-specific ownership remains for the notes phase.
- Production uses direct TLS or TLS pass-through, not trusted forwarded-protocol headers. HTTPS is required; HSTS and secure session-cookie flags are enabled in production.
- Added a minimal black-and-green interface, a PostgreSQL-backed CI workflow, and a 100% executable-line coverage gate. `coveralls.json` excludes generated framework modules and test support, not application business logic.

## Verification

- `mix format --check-formatted` and `MIX_ENV=test mix compile --warnings-as-errors` passed.
- Against an isolated PostgreSQL 14 instance: fresh `MIX_ENV=test mix ecto.create`, `mix ecto.migrate`, rollback, and re-migration passed.
- `mix coveralls`: 19 tests passed and 100.0% executable-line coverage for the included application modules.
- `mix assets.build` and production `mix assets.deploy` passed. A temporary production-mode HTTPS server was checked for HSTS, `Secure`/`HttpOnly`/`SameSite=Lax` cookies, and successful CSRF-protected registration and authenticated redirect.
- Local Elixir 1.19.4 / OTP 28.0 emitted its warning about regex recompilation; prefer OTP 28.1+.

## Remaining deployment checks

Real DNS, certificates, firewall/load-balancer configuration, production PostgreSQL connectivity and backups must be verified in the target environment. No live production deployment was performed. Future notes work must enforce ownership, due-date visibility and encryption independently of the session checks established here.
