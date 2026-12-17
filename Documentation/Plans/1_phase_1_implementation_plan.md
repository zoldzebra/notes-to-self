# Phase 1 implementation plan: project foundation and accounts

**Status:** Ready for implementation

**Source:** [Notes-to-self PRD](0_notes_to_self_prd.md), section 11, Phase 1

## 1. Objective and scope

Create the Phoenix/LiveView and PostgreSQL foundation and deliver username/password registration, login, logout, authenticated session protection, and account-scoping primitives. Establish automated tests and CI coverage reporting for the code delivered in this phase.

Phase 1 ends with an authenticated placeholder page, not a working notes feature. Note creation, note encryption, check-back dates, note queries, and Old notes belong to later phases. Account recovery and email collection, delivery, confirmation, and password reset are outside this phase.

## 2. Decisions and constraints

- Register and sign in using a username and password only. Registration signs the user in automatically. There is no email address or email workflow.
- Usernames contain 3–32 ASCII letters, digits, or underscores. Comparison and uniqueness are case-insensitive; preserve the entered casing for display.
- Passwords contain at least 8 characters, with no mandatory character classes. Never silently truncate a password; reject unsupported lengths explicitly and document any library-imposed limit.
- Store salted password hashes using a maintained password-hashing implementation, preferably Argon2. Never persist plaintext passwords or emit them in logs, telemetry, form responses, or errors.
- Provide an `Accounts` context that owns account validation and authentication; web modules and LiveViews call context functions instead of querying accounts directly.
- Model and enforce authenticated-user ownership at the context and route boundaries. Phase 1 establishes the authenticated identity/scope; concrete note ownership checks must be implemented and tested with the note feature in later phases.
- Use Ecto parameter binding for user-controlled query values; do not construct SQL by concatenating inputs. Keep required SQL fragments static and allowlist dynamic identifiers.
- Apply the PRD's 100% executable-line coverage gate to application-owned production code. Exclusions may cover dependencies, test support, and generated framework code, not hand-written application or business logic.
- Do not overwrite or discard existing repository files, documentation, staged changes, or local configuration during scaffolding.

## 3. Intended structure

The exact generated paths may follow the installed Phoenix generator's conventions; keep domain logic and web concerns separate.

| Area | Expected files or components | Responsibility |
| --- | --- | --- |
| Project | `mix.exs`, lockfile, `config/`, formatter and asset configuration | Phoenix, LiveView, Ecto, PostgreSQL, dependency and environment setup |
| Accounts | `lib/notes_to_self/accounts.ex`, account schemas and session-token schema | Registration, validation, password verification, authenticated identity and session tokens |
| Persistence | `priv/repo/migrations/` | Users, case-insensitive unique username enforcement, session-token storage |
| Web | `lib/notes_to_self_web/`, router, authentication plug/hooks, LiveViews, session controller | Registration/login forms, session issuance and revocation, guarded pages |
| Tests | `test/` context, schema, controller/plug and LiveView tests | Unit, module, database and request/LiveView behavior |
| CI | `.github/workflows/` | Reproducible PostgreSQL-backed tests and coverage gate |
| Implementation record | `Documentation/Implementation_docs/0_phase_1_implementation.md` | Scope, decisions, changed modules, commands, results and coverage |

## 4. Implementation sequence

### 4.1 Bootstrap Phoenix and PostgreSQL

1. Verify installed Elixir/OTP, Phoenix generator, PostgreSQL and project tooling. Select compatible maintained versions and record version requirements and reproducible setup commands in the repository README. If a tool is unavailable, report the exact prerequisite rather than silently skipping verification.
2. Generate or integrate a Phoenix project with LiveView, Ecto and PostgreSQL. Generate into a separate temporary directory or otherwise inspect changes before applying them; preserve existing documentation and `.gitignore`.
3. Configure development and test databases through environment-specific settings. Document required environment variables and PostgreSQL setup without committing secrets. Keep test data isolated with Ecto SQL Sandbox.
4. Configure a production database connection and Phoenix runtime secret from deployment-provided environment variables; fail clearly when required values are missing. Do not store credentials in the repository.
5. Confirm the application compiles, migrations run on a fresh test database, and a minimal LiveView renders. Remove or adapt generated email-oriented authentication artifacts rather than leaving unused email behavior.

### 4.2 Implement accounts and persistence

1. Add a user schema and migration with a username, password hash and timestamps. Apply the agreed username validation. Enforce case-insensitive uniqueness in PostgreSQL as well as through an Ecto changeset so concurrent registrations cannot create case-only duplicates; use the same normalization/comparison rule for registration and login.
2. Keep the submitted password virtual and redacted. Validate the agreed minimum before hashing; reject blank or unsupported input without ever storing plaintext. Hash on the server with a maintained salted password-hashing library and production-appropriate work factors.
3. Implement `Accounts` registration and credential-verification functions. Bind username values through Ecto. Return generic login failure feedback for both unknown users and incorrect passwords, and perform appropriate password-hash verification work for nonexistent accounts to reduce timing differences.
4. Provide a server-issued, cryptographically random session token with a server-side stored verifier, user association and expiry. Store only a token hash in the database; make session creation, lookup and revocation explicit context operations. Define expiry in configuration and test expiration against a controllable clock.
5. Handle database uniqueness violations and other expected failures explicitly. Protect password and token fields from inspection and logs; do not place secrets in flash messages or URLs.

### 4.3 Implement authentication and session boundaries

1. Add LiveView registration and login forms with semantic labels, actionable validation and password fields that are not repopulated after failure. After successful registration or login, use a CSRF-protected server endpoint to establish the session and redirect to the authenticated placeholder page.
2. Renew the session on authentication to prevent fixation. Use Phoenix's CSRF protections and production cookies with `Secure`, `HttpOnly`, and `SameSite=Lax` or stricter where compatible.
3. Add a plug for ordinary HTTP requests and a LiveView `on_mount` hook for initial render and reconnect. Both must validate the server-side token and load the authenticated account. Unauthenticated or revoked sessions must not access the placeholder page.
4. Implement logout as a CSRF-protected state-changing request. Revoke the current server-side session token, clear the browser session, and disconnect authenticated LiveView sockets associated with that token. Do not revoke unrelated sessions unless the user explicitly logs those out.
5. Ensure live events and reconnects cannot continue to act on a revoked session; revalidate authorization on sensitive operations and handle logout/revocation races explicitly. Never trust a user ID supplied by the browser as the current identity.
6. Pass the server-authenticated user or a scope containing it into future domain context functions. Do not introduce a note schema, note queries, or a fake ownership check in this phase.

### 4.4 Production transport and basic UI

1. Document and implement the application's part of the PRD's production HTTPS boundary: secure cookies, HTTPS-only application access, HSTS sent only over HTTPS, and proxy protocol handling that trusts only configured proxies. TLS termination and HTTP listener behavior must be checked in the chosen deployment; do not assume an untrusted forwarded header is authoritative.
2. Require unsafe HTTP methods to be rejected before their bodies reach application processing. If an HTTP listener is retained, permit only safe `GET`/`HEAD` redirects to the configured HTTPS origin. Document that credentials sent over HTTP are already exposed on the network even if the request is rejected.
3. Supply a minimal responsive, keyboard-accessible registration/login experience and authenticated placeholder in the black-and-green monospace style. Include visible focus, labels, accessible errors and sufficient contrast. Full notes UI is not part of this phase.

### 4.5 Establish tests, CI and documentation

1. Configure the project's coverage runner and CI to run the test suite against PostgreSQL and report executable-line coverage. Gate application-owned production code at 100%, with exclusions limited to the PRD's permitted categories and documented in configuration.
2. Add focused tests from the matrix below. Use appropriate test-only password hashing settings without weakening production defaults. Run formatting, compilation with warnings treated as errors, migrations and the PostgreSQL-backed test/coverage suite.
3. Document local setup, environment variables, database creation/migration, development server and test/coverage commands in the repository README. Add the numbered phase 1 implementation record after work is complete, including actual commands and results.

## 5. Verification matrix

| Area | Required cases |
| --- | --- |
| Registration | Valid username/password create a user and sign in; whitespace, invalid characters and lengths are rejected; duplicate usernames including case-only variations are rejected; concurrent duplicates cannot bypass the database constraint; no email is required. |
| Passwords | Seven-character password rejected; eight-character password accepted; wrong password rejected; stored hash differs from input and verifies correctly; password is neither persisted nor returned after validation errors; unsupported lengths fail explicitly rather than truncating. |
| Login and injection | Correct credentials work across username case variants; incorrect or nonexistent users receive generic failure; SQL-injection-shaped usernames stay data and cannot authenticate as another user or broaden a query. |
| Session and logout | Login renews the session; unauthenticated, expired, malformed and revoked tokens cannot access protected HTTP routes or LiveViews; logout invalidates the current token, clears the session, and disconnects its live sockets; another session remains valid. |
| LiveView authorization | Initial HTTP render and connected mount/reconnect enforce authentication; revoked or expired sessions cannot perform sensitive live events; client-supplied user IDs do not choose the authenticated account. |
| Transport | Tests verify production cookie flags, HSTS on HTTPS, and untrusted forwarded-protocol headers cannot spoof HTTPS. Deployment checks cover proxy configuration, HTTP rejection/redirect behavior and real HTTPS endpoints. |
| Database | Fresh migrations apply, rollback/reapply works for the phase's migrations, case-insensitive uniqueness is enforced by PostgreSQL, and Ecto tests remain isolated. |
| Quality | Formatter, warnings-as-errors compilation, tests and coverage pass; CI reports 100% executable-line coverage for application-owned production code under the documented exclusions. |

## 6. Completion criteria and handoff

- A new user can register without email, is signed in, can log out, and can sign in again using case-insensitive username matching.
- Password hashes are securely stored; no plaintext passwords or session tokens are persisted.
- HTTP and LiveView entry points reject unauthenticated or revoked sessions, including after logout.
- PostgreSQL enforces case-insensitive username uniqueness and account queries bind user-controlled values.
- Production transport controls are implemented and verified at the applicable application and deployment boundaries; deployment-only checks are explicitly recorded if no production environment exists yet.
- CI and the local PostgreSQL-backed suite pass with the specified coverage gate. Documentation includes actual commands, results, configuration requirements and any blockers.
- Phase 2 receives a stable authenticated user/scope interface; actual per-note authorization and associated tests remain mandatory when notes are implemented.
