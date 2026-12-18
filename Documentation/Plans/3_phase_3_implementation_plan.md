# Phase 3 implementation plan: due-note experience

**Status:** Implemented

**Source:** [Notes-to-self PRD](0_notes_to_self_prd.md), section 11, Phase 3

## 1. Objective and scope

Add the active due-note experience to the authenticated `HomeLive` page:

- query and decrypt only notes that belong to the current user and satisfy `read_at IS NULL AND check_back_date <= today_utc`;
- show every due, unread note in a deterministic order;
- keep scheduled note ciphertext and plaintext out of LiveView assigns and rendered responses;
- refresh the active list at UTC midnight while the LiveView remains open;
- let the owner mark a due, unread note read;
- move a marked-read note out of the active list and leave it for the Phase 4 Old notes feature;
- preserve the existing creation form and server-side note validation.

Phase 3 does **not** add Old notes navigation, read-note display, or permanent deletion. Those behaviors belong to Phase 4. It also does not add note editing or arbitrary check-back-date input.

## 2. Decisions and constraints

- `Notes` remains the domain boundary for due queries and lifecycle transitions. `HomeLive` calls context APIs and does not implement owner predicates, due predicates, read eligibility, or decryption rules.
- The active-list predicate is exactly `read_at IS NULL AND check_back_date <= today_utc`. Compare a persisted PostgreSQL `DATE` to a UTC calendar date; do not compare against a local timezone or a creation timestamp.
- Use an injectable clock/date source for deterministic tests. LiveView and context functions should accept optional UTC date/time values where useful instead of reading wall-clock functions in every business rule.
- Creation and read timestamps use UTC. `read_at` is nullable and is set once by a successful mark-read transition.
- Due-list order is deterministic: oldest `check_back_date` first, then oldest `inserted_at`, then note ID. A tied result must not depend on database iteration order.
- Scope every query and mutation by `user.id`. Never trust a caller-supplied owner or note ID without an owner predicate.
- Decrypt a note only after the context has selected the row through the owner-and-due/read authorization predicate and before assigning plaintext to the LiveView.
- Crypto and context errors must be explicit. A missing key, unknown key version, malformed payload, or authentication failure must not yield decrypted content or a success-shaped response.
- Escape all note plaintext in HEEx. Never include scheduled-note bodies in assigns, hidden DOM, event responses, logs, telemetry metadata, flash messages, or exception messages.
- Continue to reject future `Today`-option use outside explicitly enabled development configuration.
- Repeating mark-read for an already-read note must be idempotent and must not create duplicate state or look like a state transition. Scheduled and due-unread notes have different transition eligibility:
  - already read and owned: return success without changing `read_at`;
  - due and unread and owned: set `read_at` once and return success;
  - scheduled, unread, missing, or owned by another user: return an authorization-safe error.
- Do not alter the existing AES-GCM payload or migration. Reuse the existing encrypted fields and `read_at` column.

## 3. Intended structure

| Area | Expected files or modules | Responsibility |
| --- | --- | --- |
| Notes context | `lib/notes_to_self/notes.ex` | Owner-scoped due/read queries, decrypt-after-authorize flow, mark-read transition, UTC clock inputs |
| Note model | `lib/notes_to_self/notes/note.ex` | Existing read lifecycle field and unchanged immutable creation behavior |
| Crypto | `lib/notes_to_self/notes/crypto.ex` | Reuse existing decrypt-only-after-authorized boundary |
| Active LiveView | `lib/notes_to_self_web/live/home_live.ex` | Query due notes on mount, refresh at UTC midnight, render due plaintext, handle mark-read events |
| Tests | `test/notes_to_self/notes_test.exs`, `test/notes_to_self_web/home_live_test.exs` | Context predicates, clock boundaries, privacy, transition behavior and LiveView refresh |
| Documentation | `Documentation/Implementation_docs/2_phase_3_implementation.md` | Actual decisions, changed modules, commands, results and coverage |

No schema migration is required unless implementation reveals an existing index or constraint gap. The current migration already provides `read_at`, a due-date owner index, and crypto metadata constraints.

## 4. Context API design

Keep creation APIs unchanged unless small additive helpers are needed.

### 4.1 Active due-notes query

Add an owner-scoped context function with an injectable UTC date:

```elixir
{:ok, [%NoteView{}]} = Notes.list_due_notes(user, today)
```

or equivalent existing-context conventions. The returned values may be view structs or small maps containing only `id`, `check_back_date`, `inserted_at`, and plaintext `body`. Do not return an encrypted `Note` with plaintext stored in a new assignable field if it creates ambiguity about authorization.

Implementation requirements:

1. Require a valid authenticated `User`; reject nil, mismatched, or non-persisted users.
2. Query `Note` with `user_id == user.id`, `read_at IS NULL`, and `check_back_date <= today`.
3. Order by `check_back_date ASC`, `inserted_at ASC`, and `id ASC`.
4. Reuse Ecto query DSL and bound parameters; do not concatenate dates or IDs.
5. Decrypt each selected row only after the complete owner/due predicate succeeds.
6. If any row fails decryption, return an explicit error and do not assign partial plaintext note content to the LiveView.
7. Return an empty list without a pending scheduled-note body or a success-shaped fake body.

Exposed upcoming content must not be present in query results. The LiveView must also not preload upcoming notes and must not send the query row's ciphertext into the browser.

### 4.2 Mark as read

Add an owner-scoped transition with injectable UTC date/time:

```elixir
Notes.mark_note_read(user, note_id, today, now)
```

Implementation requirements:

1. Require authenticated user plus a valid note ID.
2. Inside a transaction or a lock-backed update, reload the note by owner and ID.
3. If it belongs to another user or does not exist, return `{:error, :not_found}` without revealing whether the ID exists.
4. Reject unread notes whose `check_back_date > today` with `{:error, :not_due}`.
5. If `read_at` is already set, return success without changing the timestamp.
6. For a due, unread note, update `read_at` atomically to the injected UTC `DateTime` and return the note metadata.
7. Do not decrypt the body while marking read. Marking read is a server-side state transition, not a read operation.
8. A concurrent second mark/read event must not create inconsistent read state or expose scheduled content.

Prefer an Ecto optimistic or transactional update so the repeated operation remains idempotent. Keep unread notes unable to move to Old notes.

### 4.3 Readable/read-only lookup

If a future Phase 4 API needs a read-note decryption helper, implement it only with owner plus due/read eligibility. Do not create a generic context `get_note(user, id)` that decrypts before authorization.

Phase 3 may keep decryption private to the due-list flow.

## 5. LiveView behavior

### 5.1 Mount

On mount:

1. The existing live-session and on_mount authentication boundary remains authoritative.
2. Capture the initial UTC date.
3. Query only due, unread notes for the current user.
4. Assign:
   - `active_notes` containing only authorized, decrypted due-note view values;
   - `today_utc`;
   - no upcoming or read-note bodies.
5. Preserve the creation-form assigns and existing validation behavior.
6. Schedule one UTC-midnight refresh timer.

Do not assign the database `Note` struct unless it contains no plaintext body. The simplest safe representation is a dedicated view struct/map created after successful decryption.

### 5.2 UTC-midnight refresh

Implement a LiveView `handle_info/2` message for UTC rollover.

1. Use the UTC date and the next UTC midnight, not a fixed 24-hour wall-clock timer across clock/DST issues.
2. At each refresh, derive `today_utc` again and re-run `Notes.list_due_notes/2` from the server.
3. Replace `active_notes` with the server result.
4. Schedule the next midnight refresh.
5. For deterministic tests, allow a test-specific DateTime or inject a refresh message. Do not rely on sleeping until real midnight for normal tests.

The message is untrusted only as a trigger. It must not include a date or note IDs that can promote scheduled notes. The server always re-queries with its controlled UTC date.

### 5.3 Mark-read event

For an event such as `"mark_note_read"`:

1. Read only the note ID from event params.
2. Call the context transition for `socket.assigns.current_user`.
3. On success, refresh the active list immediately and show a concise status message.
4. On `:not_due`, `:not_found`, or crypto/persistence errors, show an actionable generic error and do not expose note content or whether a foreign note exists.
5. Log only the reason/code plus identifiers that are already safe to log; never log plaintext bodies or event parameters that contain note content.

Forged IDs must not read or mutate another user's note and must not be reflected into plaintext.

### 5.4 Creation interaction

Preserve existing create and validate events. After a successful creation:

- clear the form;
- show the existing date confirmation;
- refresh the active list so a development-only Today note appears only if it is actually due;
- never change a future note into due behavior in client code.

## 6. UI requirements

Phase 3 can remain terminal-style in structure without implementing the broader Phase 4 polish.

1. Keep a primary active section with an explicit empty state: "No due unread notes."
2. Render each due note as escaped plain text inside `<p>` or a reusable component.
3. Show check-back date and an adjacent **Mark as read** button for every active note.
4. Do not display "Old notes" or offer deletion during this phase.
5. Keep form labels and status messages accessible.
6. Use a real button with a clear form/event binding and keyboard activation.
7. Use text for state; do not rely on color alone.
8. Continue to show validation and flash errors as role/status regions already established in the LiveView.
9. Recreated DOM after mark-read or midnight refresh must not retain plaintext in hidden fields or stale client assigns.

The final visual polish and Old notes list remain Phase 4.

## 7. Test plan

### 7.1 Context and database tests

Add focused PostgreSQL-backed cases:

- active due query excludes future notes for the owner;
- active due query includes check-back date equal to today;
- active due query excludes already-read notes;
- active due query excludes another user's notes;
- active due query decrypts the owner's due rows and does not return plaintext for scheduled rows;
- tampered or wrong-owner payloads fail explicitly and do not leak plaintext;
- deterministic order is oldest check-back date, oldest insertion, then ID;
- multiple due unread notes are all included;
- mark-read sets a UTC timestamp for a due unread note;
- mark-read is idempotent when repeated;
- scheduled unread note cannot be marked read;
- read-at state is excluded from subsequent active queries;
- forged/cross-owner note IDs return an authorization-safe error;
- SQL-injection-shaped note IDs remain data and cannot alter predicates.

Use direct row inserts or the existing create API to establish fixtures, and inject dates/times instead of sleeping or depending on `Date.utc_today/0`.

### 7.2 LiveView tests

Add to the existing HomeLive test suite:

- mount shows only due unread notes;
- mount never renders future note plaintext or ciphertext;
- mount with no due notes shows the active empty state;
- create/Today behavior refreshes active content only when due;
- due note appears after a simulated UTC-midnight refresh;
- a page staying open does not show a future body before a controlled rollover;
- mark-read removes the note from active DOM and refreshes the list;
- repeated mark-read event has no duplicate or error-shaped success behavior;
- scheduled mark-read event fails without changing `read_at`;
- cross-user forged mark-read event changes nothing and exposes no note body;
- malformed event params show generic feedback and leave state unchanged;
- revoked sessions cannot refresh or mark read and redirect to login;
- due note plaintext is HTML escaped;
- active section remains keyboard accessible.

Existing event telemetry remains an exception from Phase 2 for creation form plaintext. Phase 3 mark-read events should contain only note IDs, never note bodies.

### 7.3 UTC boundary tests

Test the exact date predicate with fixed dates:

- date preceding check-back date is scheduled;
- date equal to check-back date is due;
- date following check-back date remains due;
- midnight refresh sent before/after the date transition uses the server date;
- no client-provided refresh date can promote a note.

## 8. Implementation sequence

1. Add the UTC clock inputs and due-list helper APIs to `Notes`.
2. Implement one owner/due Ecto query with deterministic ordering and no plaintext projection before authorization.
3. For each authorized row, construct the existing crypto payload and decrypt after the query predicate is satisfied.
4. Add mark-read context logic with owner lookup, due/re-read eligibility, and an atomic read timestamp update.
5. Add focused context tests before changing LiveView behavior.
6. Update `HomeLive.mount/3` to assign an initial due-list view and schedule UTC-midnight refresh.
7. Add `handle_info/2` for server-side re-query at UTC midnight.
8. Add the mark-read event handler and generic feedback.
9. Render active notes and escaped bodies; preserve the existing creation form.
10. Add LiveView privacy, rollover, ownership, malformed-event and mark-read tests.
11. Run formatter and targeted context/LiveView suites.
12. Run the full PostgreSQL test and coverage gate.
13. Run assets build and container build checks.
14. Add the Phase 3 implementation record with actual commands and results.
15. Update [README.md](../../README.md) from "reading is not yet available" to accurately state that due active notes are available and Old notes remain Phase 4.

## 9. Verification matrix

| Area | Required cases |
| --- | --- |
| Due visibility | Only `read_at IS NULL` and `check_back_date <= today_utc` rows are returned; exact midnight/date boundaries pass |
| Privacy | Upcoming bodies are absent from DB query results, LiveView assigns, HTML, logs and event params |
| Ownership | Cross-user due queries and forged mark-read IDs cannot reveal or mutate content |
| Decryption | Authorized due or read eligibility precedes decrypt; key/tamper/version failures remain explicit |
| Midnight | Open LiveView refreshes from the server at UTC midnight; client-provided dates cannot advance visibility |
| Mark-read | Due unread rows transition once; repeat is idempotent; scheduled rows cannot transition |
| Ordering | Oldest due date, then insertion time, then ID is stable |
| UI | Active empty state, escaped plaintext, mark-read control, status/validation roles and keyboard behavior |
| Creation | Existing validation and Today behavior remain unchanged; successful immediate creation refreshes only if due |
| Database | Existing constraints and owner/due index remain effective; no migration or plaintext column is introduced |
| Quality | Formatter, warnings-as-errors compile, PostgreSQL tests, 100% application-owned executable-line coverage and assets/container builds pass |

## 10. Test and quality commands

Run targeted suites while implementing, then the full repository gate:

```bash
mix format --check-formatted
MIX_ENV=test mix compile --warnings-as-errors
MIX_ENV=test mix ecto.create
MIX_ENV=test mix ecto.migrate
MIX_ENV=test mix test test/notes_to_self/notes_test.exs
MIX_ENV=test mix test test/notes_to_self_web/home_live_test.exs
MIX_ENV=test mix test
MIX_ENV=test mix coveralls
mix assets.build
docker build -t notes-to-self-ci .
```

Keep the CI coverage target at 100% executable-line coverage for application-owned production code. Exclude only dependencies, test support and generated framework code; no due-query, authorization, clock, crypto or LiveView logic may be excluded.

## 11. Completion criteria and handoff

- The active LiveView contains every due, unread note for only the authenticated owner.
- Future note plaintext is never decrypted, assigned or rendered before its persisted UTC date.
- Opening the page and leaving it open both produce correct server-derived due results.
- Mark-read is owner-scoped, due-gated and idempotent, and removes the note from active results.
- Scheduled and cross-user mark-read attempts cannot change state or reveal content.
- Existing note creation, policy validation, crypto metadata and database privacy remain intact.
- Old notes navigation, read-note display and deletion are not implemented in Phase 3.
- Context and LiveView tests prove the exact UTC date boundary, midnight refresh and authorization privacy.
- Phase 3 documentation records implementation decisions and verification results.
- The repository is ready for Phase 4 to add read-note listing and guarded deletion without expanding active-list behavior.
