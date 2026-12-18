# Phase 2 implementation plan: note policy and persistence

**Status:** Ready for implementation

**Source:** [Notes-to-self PRD](0_notes_to_self_prd.md), section 11, Phase 2

## 1. Objective and scope

Implement the note domain without adding the due-note LiveView experience, Old notes UI, or read/deletion workflows. At the end of Phase 2:

- a centralized policy controls the 2,000-grapheme limit and [1, 3, 6, 12, 36] month intervals;
- authenticated users can create immutable notes through a server-owned `Notes` context;
- note bodies are encrypted with AES-256-GCM before PostgreSQL persistence;
- each note stores a UTC creation timestamp, resolved date-only check-back date, and key metadata;
- `Notes` context functions and database constraints enforce ownership and lifecycle invariants;
- tests prove grapheme counting, calendar-month date resolution, validation, encryption, tamper detection, key handling, and database privacy.

Phase 2 does not implement due/unread presentation, midnight refresh, mark-as-read, Old notes, or deletion. The existing authenticated account and session boundary remains the source of identity.

## 2. Decisions and constraints

- The policy is the only source of `max_note_length` and `check_back_intervals_months`. It is read dynamically from application configuration so tests can override values without recompilation or production defaults leaking into tests.
- The initial configuration uses `max_note_length: 2_000` and `check_back_intervals_months: [1, 3, 6, 12, 36]`.
- Development additionally offers a non-default **Today (development only)** choice. It resolves to the current UTC date; test and production defaults do not allow it.
- Validate configuration shape at startup or at first policy access: a positive integer maximum and a non-empty list of unique positive integer interval counts are required. Invalid configuration produces an explicit error; no fallback is permitted.
- Count content by Unicode grapheme cluster, using `String.graphemes/1`, not UTF-8 bytes or code points. Notes require non-whitespace content after trimming for validation, while retained text must not silently normalize or reorder user text.
- User-supplied interval values are integers or strings accepted only after normalization and exact membership in the configured allowlist, with the explicitly enabled development-only Today choice as the sole exception. Arbitrary dates, times, durations, and out-of-policy values are rejected.
- Calendar arithmetic adds whole calendar months and clamps the original UTC calendar day to the last day of the target month. It must not use fixed 30-day durations or roundtrip through local time.
- Creation is immutable: note text and interval are never changed by a later context update or API; the only later lifecycle fields in the model are `read_at` and deletion.
- Use application-level authenticated encryption with Erlang/OTP `:crypto`, AES-256-GCM. Generate a fresh cryptographically random nonce per encryption. Persist ciphertext and authentication metadata in separate columns or as a versioned binary payload; never add a plaintext note-body field.
- Use one long-lived encryption key for both encryption and decryption. Supply it through runtime configuration or deployment secret management, never PostgreSQL or source control. Store a non-secret key version identifier with each ciphertext.
- Automated key rotation, a multi-key keyring, and bulk re-encryption are out of scope. Changing the key without a deliberate migration makes existing notes unreadable; keep a restricted backup of the key separately from database backups and test recovery of both.
- The crypto module must fail explicitly for a missing or invalid key, a mismatched version, malformed payloads, or authentication failure. It must not return plaintext on any error.
- The `Notes` context requires the authenticated user or user ID on every operation and always includes the owner predicate in read and write queries. Context APIs must not accept a caller-selected owner for creation or retrieval.
- Use Ecto query DSL and bound parameters. Do not concatenate user input into SQL. Keep any fragment static and return invalid identifier/sort choices through a server-side error rather than dynamic SQL.
- PostgreSQL stores `check_back_date` as `DATE` and UTC timestamps as `:utc_datetime`; no timezone or wall-clock time is stored in the date field.
- Preserve existing resolved check-back dates when policy changes. Existing rows do not recalculate dates from the interval configuration.

### Encryption and decryption flows

The creation path below is implemented in Phase 2. Decryption is shown as a security contract for later read experiences; Phase 2 does not expose note-reading UI.

#### Encrypt before persistence

```mermaid
sequenceDiagram
    actor User
    participant Web as Authenticated web layer
    participant Notes as Notes context
    participant Policy as Notes policy
    participant Crypto as Notes crypto
    participant Secrets as Runtime key configuration
    participant DB as PostgreSQL

    User->>Web: Submit plaintext and interval
    Web->>Notes: create(authenticated_user, attrs)
    Notes->>Policy: Validate grapheme limit and allowed interval
    Policy-->>Notes: Validated input or validation error
    Notes->>Notes: Resolve UTC created_at and check_back_date
    Notes->>Crypto: encrypt(plaintext)
    Crypto->>Secrets: Load configured key and key version
    Secrets-->>Crypto: Key material and non-secret version
    Crypto->>Crypto: Generate nonce, AES-256-GCM encrypt
    Crypto-->>Notes: Ciphertext, nonce, tag, key version
    Notes->>DB: Insert owner, encrypted fields, and dates
    DB-->>Notes: Persisted note
    Notes-->>Web: Success metadata (never a decrypted body)
    Web-->>User: Creation confirmation

    Note over Crypto,DB: Key material and plaintext never enter PostgreSQL
    Note over Notes,DB: Validation, encryption, or insert failure creates no note
```

#### Authorize before decrypting (later phases)

```mermaid
sequenceDiagram
    actor User
    participant Web as Authenticated web layer
    participant Notes as Notes context
    participant DB as PostgreSQL
    participant Crypto as Notes crypto
    participant Secrets as Runtime key configuration

    User->>Web: Open a note
    Web->>Notes: read(authenticated_user, note_id, today_utc)
    Notes->>DB: Select by owner AND (due OR already read)
    DB-->>Notes: Encrypted row or no authorized row
    alt Missing, other owner, or not yet due
        Notes-->>Web: Not found / not authorized
        Web-->>User: No note content
    else Owner is authorized and note is due or read
        Notes->>Crypto: decrypt(ciphertext, nonce, tag, key_version)
        Crypto->>Secrets: Check recorded version against configured version
        Secrets-->>Crypto: Configured key or explicit error
        Crypto->>Crypto: Verify AES-GCM authentication before release
        alt Missing key, mismatched version, malformed payload, or tampering
            Crypto-->>Notes: Explicit decryption error
            Notes-->>Web: Error, no plaintext
            Web-->>User: No note content
        else Authentication succeeds
            Crypto-->>Notes: Plaintext
            Notes-->>Web: Authorized note content
            Web-->>User: Render escaped plain text
        end
    end

    Note over Notes,Crypto: Ownership and due/read authorization must precede decryption
    Note over Crypto,Web: Upcoming note plaintext is never loaded into the UI
```

## 3. Intended structure

| Area | Expected files or components | Responsibility |
| --- | --- | --- |
| Policy | `lib/notes_to_self/notes/policy.ex` | Centralized note limit, interval allowlist, normalization, configuration validation |
| Date calculation | `lib/notes_to_self/notes.ex` or a narrowly scoped date helper | UTC today, month-clamped calendar arithmetic, check-back calculation |
| Notes context | `lib/notes_to_self/notes.ex` | Creation and future owner-scoped lifecycle/query APIs |
| Persistence | `lib/notes_to_self/notes/note.ex`; `priv/repo/migrations/` | Note schema, changesets, migration, constraints and indexes |
| Crypto | `lib/notes_to_self/notes/crypto.ex` | Single-key configuration/version check, AES-256-GCM encryption and authenticated decryption |
| Tests | `test/notes_to_self/notes_test.exs`, `test/notes_to_self/notes/` | Policy, date, changeset, crypto, PostgreSQL ownership and SQL-binding tests |
| Configuration | `config/config.exs`, `config/runtime.exs`, `.railway/railway.ts` | Public policy defaults and key/key-version runtime secrets |
| Implementation record | `Documentation/Implementation_docs/1_phase_2_implementation.md` | Scope, decisions, changed modules, commands, results and coverage |

The exact module splitting may be adjusted only while preserving the same domain boundaries: policy, persistence/context, crypto, and web remain separate.

## 4. Implementation sequence

### 4.1 Add and validate centralized note policy

1. Add a `Notes.Policy` module with runtime application-environment reads and explicit public functions for:
   - maximum grapheme length;
   - configured interval list;
   - interval membership/normalization;
   - complete configuration validation.
2. Add tests for the initial values, alternate test configuration, invalid limits, empty/duplicate/negative interval lists, non-integer values, and unknown interval selections.
3. Keep no duplicate copy of the 2,000 limit or initial interval values in schemas, LiveViews, templates, or validation code. Existing defaults may appear once in application configuration and once in documentation.
4. Use the same policy API from server validation and later UI rendering. Do not cache a stale test override across configuration changes.

### 4.2 Implement UTC and calendar-month date calculation

1. Introduce one injectable clock/date source in `Notes` or a small date helper. Accept a controllable UTC `Date`, `DateTime`, or injected function in tests.
2. Implement `today_utc/0` and month addition from the UTC calendar date.
3. For target months lacking the source day, clamp to `Date.days_in_month/2`:
   - January 31 + 1 month -> February 28 or 29;
   - March 31 + 1 month -> April 30;
   - January 31 + 12 months -> January 31 of the following year.
4. Validate year/month overflow through Elixir date APIs or an explicit overflow check. Never wrap silently.
5. Persist the resolved date returned at creation. Do not recalculate from the interval or policy during reads.

### 4.3 Add note persistence and constraints

1. Create a `Note` Ecto schema with `user_id`, ciphertext, nonce, authentication tag, key identifier/version, `created_at`, `check_back_date`, and nullable `read_at`.
2. Add timestamps consistent with repository conventions. This phase's model is immutable for text and interval, so do not persist or expose editable interval fields after resolution.
3. Add a migration with:
   - a foreign key from `user_id` to `users.id`;
   - `ON DELETE` behavior consistent with owner/account lifecycle;
   - database not-null constraints for ciphertext metadata and check-back date;
   - a nullable `read_at`;
   - indexes for `(user_id, check_back_date, read_at)` or equivalent access patterns and owner-scoped lookup by `id`;
   - a check constraint preventing read-at-only inconsistencies if a lifecycle invariant is decided at this layer.
4. Ensure there is no `body` or plaintext text column.
5. Run migration rollback and re-migration against a fresh PostgreSQL test database. Verify migration changes are reversible.

### 4.4 Implement the note crypto boundary

1. Add a dedicated `Notes.Crypto` module and configuration contract for a base64-encoded 32-byte key and key identifier/version.
2. `encrypt/1` validates key availability and encodes a versioned authenticated payload. Generate a unique 12-byte nonce for each call.
3. Return field values suitable for persistence, without ever exposing plaintext or key material. AAD must bind protected metadata and include the key/version identifier as appropriate.
4. `decrypt/1` checks that the persisted key identifier matches the single configured key/version, verifies the GCM tag, and returns plaintext or an explicit tagged error.
5. Do not implement rotation, multiple keys, or bulk re-encryption in this phase. Document that a future key change requires a separate migration plan and that replacing or losing the current key makes existing ciphertext unreadable.
6. Protect key values from logger metadata, inspect output, changeset errors, exceptions, and telemetry.
7. Load production key material from runtime environment/deployment secrets, not compile-time configuration, so the same Docker image can be built without production credentials. Follow the production provisioning steps below.

#### Production key provisioning

1. Generate 32 cryptographically random bytes and encode them as standard Base64, for example with `openssl rand -base64 32` in a private environment. Treat the output as a secret; do not share it in chat, logs, or issue trackers.
2. Set `NOTES_ENCRYPTION_KEY` as a sealed environment variable on the Railway web service before deploying the crypto-enabled application. Supply the agreed non-secret key version alongside it; do not generate a new key on each deploy.
3. Implement `config/runtime.exs` to load the key in production, decode Base64, and require exactly 32 decoded bytes. Fail explicitly on missing or invalid values without including the secret in the error. This variable and its loading code are not implemented yet.
4. Keep a restricted backup of the same key outside Railway and separate from database backups; document and test recovery using both. Replacing or losing the key without migration makes existing notes unreadable.
5. Never commit the key or place it in `.railway/railway.ts`, Docker build arguments, image layers, or PostgreSQL. Production credentials must not be required to build the image.

### 4.5 Implement note creation and server validation

1. Add a note changeset that receives only `{user, attrs}` or a required user ID, plus the plaintext and normalized interval. Cast no owner ID or arbitrary check-back date from client data.
2. Validate:
   - plaintext is a binary;
   - trimming leaves non-whitespace content;
   - grapheme count is at most the configured maximum;
   - interval is in the policy allowlist;
   - interval and owner are not browser-controlled during persistence.
3. Calculate `check_back_date` during context creation, before encryption.
4. Encrypt before constructing the Ecto insert struct. Do not insert plaintext into Ecto changeset values or any persisted field.
5. Return `{ok, note}` or `{error, changeset_or_error}`. Preserve Ecto/crypto errors without leaking ciphertext contents or plaintext in messages.
6. Add future context operations only when they are needed by later phases; do not implement UI-facing due/read/delete behavior prematurely. If owner-scoped lookup helpers are introduced, keep plaintext decryption behind the same due/read eligibility rule established by the PRD.

### 4.6 Add database and authorization boundaries

1. Scope all note operations to `user.id` or `user_id`. Creation sets the owner from the authenticated user argument, never from attrs.
2. Add parameterized Ecto queries for owner and note ID lookups. Do not use raw SQL unless the test suite needs a targeted constraint verification.
3. Add tests for cross-user lookup/insert attempts, including forged note IDs and owner values. Verify no note data or plaintext is returned across account boundaries.
4. Add SQL-injection-shaped values as note text and owner/identifier inputs; verify they remain data and cannot alter the query or bypass ownership.
5. Add database constraints for foreign-key integrity and required encrypted fields. Verify invalid direct inserts cannot create a plaintext or ownerless note.

### 4.7 Keep deployment integration safe

1. Preserve the existing default direct-TLS production configuration. The Railway HTTP listener is an explicit opt-in via `TRUST_RAILWAY_PROXY`; do not broaden trust of `X-Forwarded-Proto` to arbitrary deployments or callers.
2. Keep the note encryption key runtime-only. The Docker image build and CI container build must not need production key material; production startup or the first encryption operation must fail explicitly if required key configuration is absent or invalid.
3. Railway runs `mix ecto.migrate` as a pre-deploy command while the previous application version may still be serving traffic. Keep this phase's migration additive and compatible with the currently deployed application; document any operational sequencing required for a later incompatible schema change.
4. Add or update Railway's sealed runtime environment configuration for the encryption key and non-secret key version, then verify the deployed service can create and decrypt an authorized test note without logging either key material or note content.
5. Keep the existing CI container build (`docker build -t notes-to-self-ci .`) passing without deployment secrets. Run the existing formatter, compile, PostgreSQL, coverage and asset checks under the repository-pinned Elixir/OTP versions.

### 4.8 Add a development-only immediate check-back option

1. Enable an explicit Today policy flag in `config/dev.exs`, disabled by default in test and production. Validate and expose it through `Notes.Policy`; keep the configured calendar-month list non-empty, unique and strictly positive.
2. Accept the dedicated `"0"` interval only when the flag is enabled. Reject forged submissions when disabled, including direct context calls. Keep the five existing intervals unchanged and the blank choice as the default.
3. Resolve the validated Today choice to the current UTC date in the existing date calculation. Display **Today (development only)** and its date preview in `HomeLive`, using the same policy for display and server validation. Use the existing injected creation clock for deterministic persistence tests.
4. Verify actual development, test and production configuration; test that the option appears only when enabled, is rejected when disabled, and persists an encrypted note with today's UTC date for the authenticated owner. Test existing intervals and dates remain unchanged. Restore configuration overrides after non-async tests.
5. Document local use, the UTC date boundary and the public development-key warning. This option prepares immediately due notes but does not show them: due-note display and authorization remain Phase 3 work. No migration or existing-note changes are required.

## 5. Verification matrix

| Area | Required cases |
| --- | --- |
| Policy | Initial limit and intervals match PRD defaults; test overrides update context validation; invalid limits and interval lists fail explicitly; duplicates, zero, negative and non-integer values are rejected. |
| Grapheme validation | 2,000 ASCII clusters accepted and 2,001 rejected; combined emoji and composed/decomposed Unicode are counted as grapheme clusters; blank, whitespace-only and over-limit text are rejected; bytes differ from perceived characters. |
| Interval validation | All five defaults accepted; unknown, negative, arbitrary date and string-lookalike values are rejected; zero is rejected except for the explicitly enabled development-only Today choice; list changes update validation without edits to feature modules. |
| Development Today | Actual dev configuration enables the additional choice; test and production defaults disable it. UI preview and encrypted persistence use the same current UTC date; forged disabled submissions fail; the five existing choices remain unchanged. Showing due notes remains Phase 3. |
| Calendar dates | 1, 3, 6, 12 and 36-month calculations resolve correctly; Jan 31 clamps across February and April; leap years handled; resolved date is persisted and remains unchanged if configuration later changes. |
| Creation | Authenticated creation returns a note; unauthenticated or invalid creation leaves no row; owner comes from the authenticated user; text and interval have no edit operation; plaintext is not found in the persisted row or database column. |
| Crypto | Known plaintext round-trips; repeated encryption differs because of nonce; ciphertext and plaintext differ; wrong key, wrong version and tampered ciphertext/tag return explicit failures; missing key fails; key material is absent from persisted rows, logs and exceptions. |
| Ownership | Cross-user note IDs and owner substitutions cannot return or mutate another user's note; all context operations require the authenticated owner; injection-shaped values remain data. |
| Database | Migration applies, rolls back and reapplies; foreign key and not-null constraints block invalid rows; indexes support owner/due lookup paths; Ecto SQL sandbox isolates test data. |
| Runtime/deployment | Production `NOTES_ENCRYPTION_KEY` loads at runtime; missing, malformed Base64 and wrong-length keys fail clearly without revealing their value; no key is required during Docker image build; restore a test database and its separately backed-up key and verify decryption; Railway migration remains compatible with the running version; direct-TLS defaults and explicit Railway proxy opt-in remain distinct. |
| Controllable time | Configured/UTC clock values produce deterministic creation and date values; tests do not depend on wall-clock timing or `Date.utc_today/0` except for its injected boundary. |
| Quality | Formatter, warnings-as-errors compilation, PostgreSQL-backed tests and 100% application-owned executable-line coverage pass; assets remain buildable; Docker CI build passes without production secrets. |

## 6. Test and quality commands

Run the smallest relevant suite while implementing, then the full phase gate before completion:

```bash
mix format --check-formatted
MIX_ENV=test mix compile --warnings-as-errors
MIX_ENV=test mix ecto.create
MIX_ENV=test mix ecto.migrate
MIX_ENV=test mix test test/notes_to_self/notes_test.exs
MIX_ENV=test mix test
MIX_ENV=test mix coveralls
mix assets.build
docker build -t notes-to-self-ci .
```

CI must continue to run PostgreSQL-backed tests and report 100% executable-line coverage for application-owned production code. Update `coveralls.json` only to exclude dependencies, test support, and generated framework code; no hand-written policy, schema, context, date, or crypto logic may be excluded.

## 7. Completion criteria and handoff

- The centralized policy supplies both UI-facing option/limit APIs and server validation.
- Invalid policy, interval, length, owner, and plaintext persistence attempts are rejected without partial note creation.
- Calendar-month date resolution and UTC date storage pass deterministic month-end and leap-year tests.
- The development-only Today option stores today's UTC date; test and production defaults reject it. Note display remains a Phase 3 responsibility.
- A persisted note contains only encrypted text and required key metadata; no key or plaintext body is stored in PostgreSQL or source control.
- AES-256-GCM round trips, nonce separation, unknown/missing key handling, and tamper/authentication failures pass.
- A single key is used for this phase; its separately stored backup and recovery procedure are documented and tested. Rotation and bulk re-encryption remain future work.
- A note can be created only by an authenticated user and cannot be read or mutated by another user in context tests.
- Migration rollback/reapply, database constraints, owner-scoped queries, and Ecto SQL Sandbox tests pass.
- Railway runtime secrets are provisioned outside the image and source; the existing container build remains secret-free, and the pre-deploy migration is compatible with the currently running release.
- Phase 2 documentation records actual commands, migration decisions, crypto configuration, changed modules, test results and coverage.
- The implementation leaves due visibility, mark-as-read, Old notes, and deletion ready for Phase 3/4 while Phase 2 itself exposes no future note or read lifecycle behavior.
