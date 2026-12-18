# Notes-to-self — Product Requirements Document

**Status:** Product and architecture baseline
**Document type:** PRD with high-level technical architecture and delivery phases

## 1. Product summary

Notes-to-self is a private web application for writing short notes to revisit in the future. A user writes a note, chooses one of five configured check-back intervals, and the application keeps the note out of their active notes page until its check-back date. It becomes visible at 00:00 UTC on that date as unread. The user can mark it as read, moving it to a secondary Old notes list, or delete it after it has been read.

The application is built with Elixir, Phoenix, and LiveView, backed by PostgreSQL. Its visual language is minimal and terminal-inspired: monochrome black and green, with monospace typography.

## 2. Problem and goals

People want to capture a thought now and deliberately encounter it later, without relying on an external reminder or remembering to search an archive.

### Goals

- Make it quick to create a note and choose a future check-back interval.
- Keep upcoming note content private from the user's application views and server responses until it is due.
- Put every due, unread note on the primary page, where it stays until marked as read.
- Preserve read notes in a secondary, user-accessible Old notes list.
- Keep the note length limit and interval choices centralized, configurable, and testable.
- Protect stored note content with application-level authenticated encryption while storing passwords only as one-way hashes.
- Deliver a clean, modular Phoenix application with comprehensive automated tests.

### Success criteria

- A registered user can create a note with a valid configured interval and later see it when due.
- Upcoming notes are not returned by active-note reads or exposed through LiveView assigns/events before their due time.
- Every due, unread note is represented on the primary page; marking one read moves it to Old notes.
- The configured character limit is enforced consistently in the interface and on the server.
- Note content is encrypted in the database and decryptable only for an authorized owner when the note is due or has been read.
- Production application traffic is served only over HTTPS, and production sessions use secure cookie settings.
- Automated CI reports 100% executable-line coverage for application-owned production code, with unit and module-level tests for the application behavior.

## 3. Users and access model

The MVP supports individual accounts. A visitor registers with a username and password, then signs in to access their own notes. Email addresses are neither collected nor used, and the product sends no email.

### Account requirements

- Usernames must be unique. Comparisons should be consistent and case-insensitive; preserve a display form for presentation if desired.
- Passwords must be stored as salted, computationally expensive hashes using a maintained password-hashing library. Plaintext passwords must never be persisted or logged.
- A user may access only their own notes. Enforce ownership in data-access functions and server-side authorization, not only in rendered UI.
- Provide registration, login, and logout.
- Email-based verification and password recovery are out of scope. A forgotten-password recovery flow is not promised in this release.

## 4. Scope

### In scope

- Username/password registration and authentication, with no email field or email delivery.
- Creating plain-text notes up to the configured character limit.
- Selecting exactly one interval from the centrally configured set; users cannot enter arbitrary dates or durations.
- Hiding upcoming note content until the check-back date is reached.
- Showing all due, unread notes on the user's primary page.
- Marking a due note as read and moving it to Old notes.
- Opening and reading Old notes; deleting notes only after they have been marked read.
- Application-level authenticated encryption of note content at rest, with encryption keys managed separately from the database.
- A responsive, accessible, minimal terminal-style interface.
- Automated unit and module-level tests, with 100% executable-line coverage of application-owned production code as a release gate.
- Documentation under `Documentation/Plans/` and `Documentation/Implementation_docs/`.

### Out of scope for the MVP

- Email or push notifications, reminders, or integrations.
- Sharing notes, teams, public profiles, or administrative access to note content.
- Note editing, including changing the text or check-back date after creation.
- User-selected arbitrary dates, custom interval entry, or more than the configured choices.
- Tags, folders, attachments, rich text, full-text search, or note export/import.
- Email verification and email-based account recovery.

## 5. Core user journeys

### 5.1 Register and sign in

1. A visitor chooses a username and password and submits registration.
2. The system validates the fields, hashes the password, creates the account, and starts an authenticated session.
3. A returning user signs in with username and password.
4. An authenticated user can log out; subsequent requests no longer expose their notes.

### 5.2 Create a note

1. The user opens the new-note form.
2. The form presents a note text field and a selector populated from the configured check-back intervals; it displays the resulting check-back date without a time-of-day value.
3. The UI displays the configured character limit and current character count.
4. The user submits the note. The server independently validates the note length and selected interval.
5. The system stores the note, its creation time, its calculated check-back date, and its owner. The note does not appear on the active page before it is due.
6. On success, the user receives a clear confirmation and the note form is ready for another note or returns to the active list.

### 5.3 Revisit and read a due note

1. At 00:00 UTC on the check-back date, the note appears on the user's primary page as unread.
2. The primary page includes every due, unread note; there is no default filter that hides any of them.
3. The user reads the note and chooses **Mark as read**.
4. The system records the read time and removes it from the active list. It becomes available in Old notes.

### 5.4 Open Old notes or delete a read note

1. The Old notes entry point is secondary and initially hidden behind an explicit option/menu action.
2. The user opens Old notes to view notes previously marked read.
3. The user may delete a read note after confirming the action.
4. The user cannot delete a scheduled or due-but-unread note.

## 6. Functional requirements and acceptance criteria

### FR-1: Registration and authentication

- The application accepts a username and password without requiring an email address.
- Duplicate usernames are rejected consistently, including case-only variations.
- Password hashes, not plaintext passwords, are stored.
- Note bodies are encrypted before persistence and decrypted only after server-side ownership and visibility checks. Password hashing and note encryption are distinct protections.
- Authenticated sessions are invalidated on logout.
- Every note query and mutation is scoped to the current authenticated user.

**Acceptance:** User A cannot read, mark read, or delete a note belonging to User B by changing a URL, event payload, or submitted identifier. Authentication checks are enforced at the server boundary.

### FR-2: Configurable note constraints

- The initial maximum note length is **2,000 Unicode grapheme clusters**.
- The initial allowed check-back intervals are **1, 3, 6, 12, and 36 calendar months**.
- Both the length limit and the interval list are held in one centralized application configuration/policy source, not duplicated as literals across form code, validation, and persistence logic.
- The form obtains its displayed limit and selector options from that source. Server-side validation accepts only values in the configured interval list and rejects notes exceeding the configured limit.
- Configuration can be overridden in tests and changed without editing multiple feature modules. Invalid configuration must be surfaced clearly during startup or validation, not silently replaced with a fallback.
- Existing notes retain their stored check-back date if configured options later change.

**Acceptance:** Changing the configured limit updates the UI count and server validation together. Changing the configured interval list updates selector choices and the server allowlist together. Tests can supply alternate configuration and verify both behaviors without depending on production defaults.

### FR-3: Note creation and immutability

- Notes contain plain text; no title is required.
- A note must contain non-whitespace content and be within the configured maximum length.
- A note must use one of the currently configured intervals.
- The user cannot supply an arbitrary check-back date or time.
- After successful creation, note text and interval are immutable. There is no edit operation in the UI or API.
- Encrypt the note body with authenticated encryption before storing it. Persist the encrypted payload and the metadata required to decrypt and authenticate it; never persist a plaintext body field.
- The system stores a UTC creation timestamp and a date-only `check_back_date`, calculated by adding the selected number of calendar months to the current UTC calendar date at creation. If the target month lacks the original day (for example, January 31 plus one month), use the last valid day of that target month.
- Persist `check_back_date` using PostgreSQL's `DATE` type. It contains no time or timezone component; show it in the UI as a readable date such as `January 1, 2024`, not a timestamp.
- Store the resolved date so future configuration changes do not reschedule existing notes.

**Acceptance:** Invalid length, blank text, unsupported intervals, unauthenticated creation, and attempts to edit are rejected server-side and leave persisted data unchanged. A persisted note row contains no plaintext note body.

### FR-4: Scheduled visibility and active notes

- A note is scheduled while `check_back_date > today_utc`. It becomes due at 00:00 UTC on its check-back date.
- Scheduled note content is excluded from active-note query results and must not be assigned to or rendered by the user's LiveView.
- The server authorizes a note as readable only when it is due or has already been marked read; possession of a note ID is not sufficient.
- Due, unread notes appear on the primary page without requiring the user to know their IDs or navigate to another section.
- The active-note predicate is `read_at IS NULL AND check_back_date <= today_utc`. Read notes are excluded from the active page and appear in Old notes.
- While the page remains open, the server re-evaluates the due list at each UTC date rollover so notes appear at 00:00 UTC without requiring a logout or a new browser session.
- The primary page includes every due, unread note. Use a clear deterministic order, oldest check-back date first.

**Acceptance:** Tests with a controllable UTC date prove that a note is inaccessible on the preceding date and visible starting at 00:00 UTC on `check_back_date`. Query tests verify that only notes with `read_at IS NULL AND check_back_date <= today_utc` are in the active list. A LiveView test verifies that a note becomes visible when an open view crosses UTC midnight.

### FR-5: Mark as read

- Only a due, unread note can be marked read.
- Marking read records a UTC read timestamp and removes the note from the active list.
- A read note is visible in Old notes and remains readable unless deleted.
- Repeating the operation must not create duplicate state or an error-shaped success response.

**Acceptance:** A scheduled note cannot be marked read early. A due note transitions once from unread to read, and is subsequently returned by the Old notes query rather than the active query.

### FR-6: Old notes and deletion

- Old notes contains notes marked read by the current user and not deleted.
- The Old notes interface is not expanded or shown by default; the user must choose its secondary entry point.
- Deletion is permitted only after the note is marked read and is scoped to the current user.
- Deletion is permanent for the MVP and requires an explicit confirmation.

**Acceptance:** The server rejects deletion of scheduled and due-unread notes, including forged events. A read note can be deleted by its owner and no longer appears in Old notes. Another user cannot delete it.

### FR-7: Errors and feedback

- Forms show actionable field-level validation messages without echoing passwords or exposing implementation details.
- Failed requests do not look like successful note creation, read transitions, or deletion.
- Unexpected server errors are logged without note content or credentials.
- Empty states distinguish “no due notes yet” from an empty Old notes list.

### FR-8: Production transport security

- Production application pages and endpoints must be available only over HTTPS.
- If an HTTP listener is retained, it may redirect safe `GET`/`HEAD` navigation to the canonical HTTPS origin. It must reject other methods before forwarding or processing request bodies; credentials and note content must never be accepted over HTTP.
- Send an HSTS header on HTTPS responses with an explicitly configured `max-age`. Enable `includeSubDomains` only when every affected subdomain is HTTPS-capable.
- Production session cookies must set `Secure`, `HttpOnly`, and `SameSite=Lax` (or stricter where compatible).
- When TLS terminates at a reverse proxy, trust forwarded-protocol headers only from explicitly configured proxy addresses; discard or ignore client-supplied forwarded headers from untrusted sources.

**Acceptance:** Production deployment checks verify that HTTP cannot authenticate or access application data, unsafe HTTP requests are not forwarded with their bodies, HTTPS responses include the configured HSTS policy, and session cookies have the required flags. Tests verify forwarded-protocol spoofing from an untrusted client cannot cause an HTTP request to be treated as secure.

### FR-9: Safe database query construction

- Treat all values received from HTTP requests and LiveView events as untrusted, including usernames, note identifiers, interval selections, and sort/filter choices. Phoenix validation and CSRF protections do not make SQL construction safe.
- Use Ecto's query DSL and bound parameters for all user-controlled values in database queries. Never build SQL or fragment source by concatenating or string-interpolating untrusted input. In Ecto queries, use `^` interpolation to bind the value as a parameter.
- Use raw SQL only when needed; bind every value through the adapter's parameter list/placeholders.
- Keep SQL fragments static. Dynamic identifiers, column names, and sort directions must be selected through a finite server-side allowlist, never copied directly from client input.
- Keep ownership predicates in server-controlled query structure so untrusted input cannot remove or broaden the current-user restriction.

**Acceptance:** PostgreSQL integration tests use SQL-injection-shaped values in usernames, note text, submitted identifiers, and sort/filter inputs. Values remain data, cannot alter query structure or ownership scope, and cannot expose another user's rows. Invalid dynamic identifier/sort choices are rejected.

**Framework guidance:** Ecto's query DSL supports bound values through interpolation; Phoenix itself does not sanitize arbitrary SQL. Raw SQL and fragments must be parameterized and dynamic identifiers allowlisted. See the official [Ecto.Query interpolation and casting](https://ecto.hexdocs.pm/Ecto.Query.html#module-interpolation-and-casting), [Ecto.Query fragments](https://ecto.hexdocs.pm/Ecto.Query.html#module-fragments), and [Ecto.Adapters.SQL](https://ecto-sql.hexdocs.pm/Ecto.Adapters.SQL.html) documentation.

## 7. Data model (logical)

### User

- `id`
- `username` (unique under the application's normalized comparison rule)
- `password_hash`
- inserted/updated timestamps

### Note

- `id`
- `user_id` (foreign key to owner)
- `body_ciphertext` (authenticated-encryption payload; no plaintext body column)
- Encryption metadata required by the chosen implementation, including nonce, authentication tag, and key/version identifier (in the payload or separate columns)
- `created_at` (UTC timestamp)
- `check_back_date` (PostgreSQL `DATE`, interpreted against the UTC calendar date)
- `read_at` (nullable UTC timestamp; null means not read)

Use database constraints and indexes to support ownership-safe queries, uniqueness, and efficient retrieval of due-unread notes ordered by `check_back_date`. Deletion removes the note from the database; no trash/restore workflow is required.

Plaintext note text exists only transiently in authorized application memory for validation or display. Encryption keys are not stored in PostgreSQL.

## 8. UX and visual requirements

- Terminal-inspired, minimal layout with a black background, green primary text/controls, and a monospace font.
- Keep the visual palette monochrome; use brightness, weight, borders, and spacing to communicate hierarchy and state.
- The active notes page prioritizes due, unread notes and a simple create-note action.
- The Old notes entry point is secondary and hidden until explicitly selected.
- The note form displays remaining characters and communicates the configured maximum. Client-side checks are advisory; the server remains authoritative.
- Use semantic labels, visible keyboard focus, keyboard-operable controls, and screen-reader announcements for LiveView updates.
- Do not rely on color alone for unread/read state. Maintain sufficient text/background contrast.
- Escape note text when rendering and preserve readable line breaks without interpreting it as HTML.
- Provide responsive layouts for narrow screens without changing core behavior.

## 9. High-level technical architecture

### Stack and boundaries

- **Language/runtime:** Elixir.
- **Web framework:** Phoenix.
- **Interactive UI:** Phoenix LiveView and reusable function components.
- **Persistence:** PostgreSQL via Ecto.
- **Application boundaries:** Organize by domain contexts rather than one monolithic LiveView or controller:
  - `Accounts` owns registration, credential verification, session-facing account operations, and user access.
  - `Notes` owns note creation, due-date calculation, ownership-scoped reads, state transitions, and deletion eligibility.
  - `Web` owns LiveViews, components, layouts, and form presentation; it calls context APIs rather than implementing persistence rules.
  - A centralized note policy/configuration module provides the character limit and allowed intervals to both contexts and UI.
- **Authentication boundary:** Phoenix plugs/live-session checks authenticate requests and LiveViews. Context functions require the authenticated user or user ID and always scope note access to that owner.
- **Persistence boundary:** Ecto schemas/changesets enforce field and relational constraints, while context functions enforce lifecycle and ownership rules. PostgreSQL constraints backstop uniqueness and referential integrity.
- **Database-query safety boundary:** Build queries with Ecto and bind user-controlled values. Do not construct SQL by concatenating input; parameterize raw SQL and keep fragments static. Resolve dynamic sort/field choices through server-side allowlists.
- **Date boundary:** Use the UTC calendar date for creation-date calculations and due checks. Provide a single injectable clock/date source for deterministic tests. Calendar-month arithmetic must follow the month-end rule in FR-3.
- **Note-crypto boundary:** A dedicated crypto service encrypts note bodies before persistence and decrypts only after the `Notes` context has verified ownership and due/read eligibility. Use a maintained, authenticated-encryption implementation rather than custom cryptographic code.

### LiveView behavior

- On mount, authenticate the session and query only due-unread notes for that user.
- Do not preload upcoming note bodies into assigns or hidden DOM elements.
- Re-evaluate the due list at UTC midnight while the active page remains mounted. Refresh from the server so a client cannot promote its own scheduled note.
- Handle create, mark-read, and delete events through context functions that re-check authentication, ownership, due status, and read status on every event.
- Keep Old notes behind an explicit navigation/menu action and query them only when requested.

### Configuration and testability

- Keep the initial note policy values centralized in application configuration: `max_note_length = 2_000` and `check_back_intervals_months = [1, 3, 6, 12, 36]`.
- Expose a typed policy API used by both LiveViews/components and the `Notes` context. Do not repeat these constants in templates, validation changesets, or database logic.
- Read configuration through an approach that tests can override (for example, application environment configuration with explicit test setup); avoid compile-time reads that prevent isolated test variants.
- Validate configuration shape and values explicitly: the maximum must be positive, and intervals must be a non-empty list of unique positive month counts. The production configuration supplies the five approved initial options.
- Validate the selected interval against the same policy API used to render the selector. Do not trust client-supplied values merely because they were previously rendered.
- Use the persisted `check_back_date` rather than recalculating due dates from current configuration.
- Keep note-encryption keys outside the database and source control, supplied through deployment secret management/runtime configuration. Store a key/version identifier with each encrypted payload so a deliberate key-rotation process can identify which key is needed.
- Fail explicitly if the encryption key is unavailable or authentication/decryption fails; never fall back to storing or returning plaintext.

### Security and privacy

- Hash passwords with a maintained, salted password-hashing implementation; use constant-time credential verification and never log secrets.
- Encrypt note bodies at the application layer with authenticated encryption before they reach PostgreSQL. This is reversible encryption, not hashing: users must be able to read their notes later.
- Keep encryption keys separate from note data and restrict key access to the application runtime. Never store keys in the database, repository, logs, or client.
- Decrypt note content only after server-side account ownership and due/read authorization checks. Do not decrypt upcoming notes for rendering or send their plaintext to the client.
- Treat tampered ciphertext, invalid tags, unknown key versions, and missing keys as explicit errors; do not return corrupted content as if decryption succeeded.
- Require HTTPS for production application traffic. If TLS terminates at a reverse proxy, configure that proxy as trusted and do not trust forwarded-protocol headers from arbitrary clients.
- Send HSTS only over HTTPS. Set production session cookies with the `Secure`, `HttpOnly`, and `SameSite` attributes.
- If HTTP remains enabled for canonical redirects, redirect only safe `GET`/`HEAD` requests and reject unsafe methods before application processing; never accept credentials or note content over HTTP.
- Use normal Phoenix CSRF protections.
- Enforce account ownership for every note query and mutation, and prevent IDOR through explicit context-level ownership checks.
- Apply server-side note and interval validation even when LiveView/client-side validation succeeds.
- Exclude upcoming note bodies from all user-facing responses until due; do not rely on CSS hiding or client-side filtering.
- Encrypt note content in the database and in database backups. Manage and back up encryption keys separately under restricted access; a database backup without its key must not expose note plaintext.
- Render user-supplied content as escaped plain text.
- Do not log note bodies, passwords, session tokens, or other sensitive values.
- Apply production secret management, dependency updates, and PostgreSQL backup/restore procedures appropriate to deployment.

## 10. Quality attributes and testing

### Coverage and test strategy

- Release requirement: **100% executable-line coverage for application-owned production code**, reported in CI. Exclude generated framework code, dependencies, and test support from the denominator; do not exclude application business logic.
- Unit tests cover configuration validation/access, changesets, interval allowlisting, Unicode grapheme limits, month-end date calculation, UTC date-boundary rules, and state transition rules.
- Crypto tests cover encryption/decryption round trips, ciphertext differing from plaintext, authentication failure on tampering, key-version handling, and absence of plaintext in persisted note fields.
- Module-level tests cover `Accounts` and `Notes` context APIs against PostgreSQL, including account isolation and all invalid transitions.
- LiveView tests cover registration/login/logout flows, form validation, future-note privacy, live due-note appearance, mark-as-read movement, Old notes navigation, and guarded deletion.
- Authorization tests verify that future note content is not decrypted or returned, while a due note can be decrypted for its owner and never for another user.
- Add database integration tests for unique usernames, constraints, and ownership-scoped access.
- Add PostgreSQL integration tests for SQL-injection-shaped values in usernames, note text, identifiers, and sort/filter choices; verify values cannot alter query structure or bypass owner scoping.
- Use a controllable clock and isolated application configuration in tests. Tests should not depend on wall-clock timing or production configuration values.
- Coverage is not a substitute for meaningful assertions: each behavior and boundary must have explicit tests.

### Reliability, privacy, and performance

- A user's note list and state changes remain correct across reloads and sessions because PostgreSQL is the source of truth.
- Due-note comparisons use the documented UTC date predicate (`check_back_date <= today_utc`).
- Query only the current user's records and index the fields used for due-note lookup and ordering.
- Do not record note bodies in logs, analytics, or exception messages. **Phase 2 decision:** the standard LiveView creation form sends plaintext note bodies in event telemetry metadata. Event logs filter `body`, but telemetry handlers must be trusted not to record or export that metadata.
- Fail clearly if required configuration or persistence operations are invalid; never silently broaden the allowed intervals or return success-shaped fallbacks.

## 11. Delivery phases

### Phase 1 — Project foundation and accounts

- Establish the Phoenix application structure, PostgreSQL connection, Ecto setup, and test/coverage reporting.
- Implement username/password registration, password hashing, login/logout, session protection, and ownership primitives.
- **Exit criteria:** Account flows pass automated tests; password hashes are verified not to equal submitted passwords; unauthenticated access is blocked.

### Phase 2 — Note policy and persistence

- Add centralized, overrideable note policy configuration for the 2,000-grapheme limit and initial five intervals.
- Implement the Note schema, database migration/indexes, validated immutable creation, and calendar-month timestamp calculation.
- Add the note-crypto boundary and authenticated encryption before note content is persisted.
- **Exit criteria:** Config-driven UI/server validation agrees; invalid values are rejected; date-only and month-end tests pass. Crypto round-trip and tamper-detection tests pass, persisted rows contain ciphertext rather than plaintext, and no key is stored with the database.

### Phase 3 — Due-note experience

- Build the active LiveView, unread-and-due date query, UTC-midnight refresh, and mark-as-read transition.
- Implement server-side protection that excludes future note content from all active views and event paths.
- **Exit criteria:** Tests prove content is inaccessible before the check-back date and appears from 00:00 UTC on that date, including when a page stays open.

### Phase 4 — Old notes and visual polish

- Add the secondary Old notes entry point, read-note list, and owner-guarded confirmed deletion.
- Apply the terminal-style black/green monospace design and responsive/accessibility requirements.
- **Exit criteria:** Read notes can be revisited and deleted; unread notes cannot be deleted; keyboard and screen-reader behaviors are tested.

### Phase 5 — Quality gate and release readiness

- Complete unit, module-level, database, and LiveView tests; resolve gaps until the CI coverage target is met.
- Review access control, data exposure, configuration validation, error reporting, migrations, and operational documentation.
- Verify HTTPS-only application access, HTTP method handling, HSTS, production cookie flags, and trusted-proxy configuration in deployment checks.
- **Exit criteria:** CI passes and reports 100% executable-line coverage for application-owned production code; transport-security checks pass; documented release and database recovery procedures are ready.

## 12. Assumptions and decisions to revisit

- “Character” means a Unicode grapheme cluster, so what a user perceives as one character is counted consistently.
- Month intervals use calendar arithmetic, not fixed 30-day durations; target dates clamp to the last day of a shorter month.
- The check-back field is a date, not an instant; it becomes due at 00:00 UTC when `check_back_date <= today_utc`.
- A user who forgets their password has no email-based recovery path in the MVP. Confirm an alternative only if account recovery is required before launch.
- The five interval values and 2,000-character limit are defaults in centralized configuration and may be changed deliberately; this does not permit users to choose arbitrary values.
- Note content must be reversibly encrypted at rest so it can be read later; unlike password hashes, note ciphertext is decrypted only for an authorized user after the note is due or has been read.
- Note bodies are plain text. Rich-text/Markdown behavior is not implied by the terminal visual style.
