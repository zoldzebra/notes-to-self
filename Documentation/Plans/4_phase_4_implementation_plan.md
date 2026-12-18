# Phase 4 implementation plan: Old notes and visual polish

**Status:** Implemented

**Source:** [Notes-to-self PRD](0_notes_to_self_prd.md), section 11, Phase 4

## 1. Objective and scope

Complete the note lifecycle and visual experience:

- add a secondary Old notes entry point and route;
- list only the authenticated user's read notes;
- decrypt read-note bodies only after owner and read-state authorization;
- require an explicit in-page confirmation before permanent deletion;
- reject deletion of scheduled or due-but-unread notes;
- apply the terminal-style monochrome design responsively and accessibly;
- preserve the existing account, creation, due-list, midnight-refresh, and mark-as-read behavior.

Phase 4 does not add account recovery, note editing, arbitrary date entry, trash/restore, key rotation, bulk actions, or changes to the note policy. It does not weaken owner or due/read authorization established in earlier phases.

## 2. Decisions and constraints

- `Notes` remains the domain boundary for Old-note queries and deletion. LiveViews call context APIs and do not implement owner, read-state, or decryption rules.
- Old notes contains exactly rows with `user_id == current_user.id AND read_at IS NOT NULL`. Scheduled and due-but-unread rows remain excluded.
- Query only the owner and read-state predicates before decryption. Decryption of an authorized Old-note row reuses the existing AES-GCM payload and key metadata.
- A successful mark-as-read transition from Phase 3 is the only normal way for a row to enter Old notes. Repeated mark-read remains idempotent.
- Preserve the existing encrypted schema and `read_at` column. No migration is required unless implementation reveals a missing read-state owner index.
- Old-note ordering is deterministic: newest `read_at` first, then oldest `check_back_date`, then oldest `inserted_at`, then note ID.
- Deletion is permanent and owner-scoped. Delete only `read_at IS NOT NULL` rows. Scheduled or unread rows return `{:error, :not_read}`.
- Authorization-safe errors use `:not_found` for missing or cross-owner IDs. Context APIs must not reveal whether a foreign or nonexistent row exists.
- Deletion occurs in a locked Ecto transaction or with an owner/read-state predicate and re-check. A repeated or concurrent delete returns `:not_found` or the same authorization-safe result.
- The browser sends only a note ID for confirmation and deletion events. The server repeats owner/read eligibility checks for every event.
- Keep plaintext out of logs, telemetry metadata, flash messages, exception messages, assigns for unrelated notes, and browser data where it is not currently authorized. Creation form plaintext remains subject to the existing telemetry exception documented in earlier phases.
- Escape all note text in HEEx. Preserve ordinary line breaks with CSS/markup; do not interpret text as HTML or Markdown.
- Use UTC date/time values for read ordering and no local-time date comparisons for the read-state predicate.
- Continue to serve CSS from the existing static asset path. Update existing project styles rather than introducing a framework or adding a design dependency.

## 3. Intended structure

| Area | Expected files or modules | Responsibility |
| --- | --- | --- |
| Notes context | `lib/notes_to_self/notes.ex` | Owner-scoped Old-note query, read-state decryption, and guarded permanent deletion |
| Note model | `lib/notes_to_self/notes/note.ex` | Existing read and ciphertext fields; no plaintext/body field |
| Active/Old LiveView | `lib/notes_to_self_web/live/home_live.ex` | `/` active view and `/old` secondary route, confirmation state and events |
| Router | `lib/notes_to_self_web/router.ex` | Add the authenticated `/old` LiveView route |
| Layout | `lib/notes_to_self_web/components/layouts/root.html.heex` | Page metadata and existing static CSS/JS loading |
| Styles | `priv/static/css/app.css` | Terminal palette, responsive layout, focus, control and status styles |
| Context tests | `test/notes_to_self/notes_test.exs` | Old-note predicates, decryption, ordering, ownership and deletion |
| LiveView tests | `test/notes_to_self_web/home_live_test.exs` | Navigation, read display, confirmation, guarded deletion and accessibility |
| Documentation | `Documentation/Implementation_docs/3_phase_4_implementation.md` | Actual decisions, changed modules, commands, results and coverage |

No Note model field or migration is expected. Reconsider a migration only if query plans show an owner/read ordering index is missing.

## 4. Context API design

### 4.1 Old-note query

Add an owner-scoped context function:

```elixir
{:ok, [%{id: integer(), body: binary(), check_back_date: Date.t(), read_at: DateTime.t(), inserted_at: DateTime.t()}]}
```

or an equivalent existing context convention.

Implementation requirements:

1. Require a valid authenticated `User`; reject nil or non-persisted users.
2. Query `Note` with `user_id == user.id AND read_at IS NOT NULL`.
3. Do not include null-`read_at` rows, including scheduled or due-unread notes.
4. Order by `read_at DESC`, `check_back_date ASC`, `inserted_at ASC`, and `id ASC`.
5. Reuse Ecto query DSL and bound parameters.
6. Decrypt each selected row only after the owner/read-state predicate succeeds.
7. If any row fails decryption, return an explicit error and no partial plaintext list. Do not assign a partial Old-note list.
8. An empty result is a valid empty list.

Keep due-active queries unchanged. Add a private read-authorized decrypt helper so read decryption does not become a generic `get_note/2` that returns arbitrary plaintext.

### 4.2 Permanent deletion

Add:

```elixir
Notes.delete_read_note(user, note_id)
```

or an equivalent owner/read-state API.

Implementation requirements:

1. Require a valid authenticated user and normalize a positive integer note ID.
2. Invalid ID shapes return `{:error, :invalid_note_id}`; no mutation occurs.
3. In a transaction or equivalent locked operation, reload by owner and ID.
4. Missing or cross-owner rows return `{:error, :not_found}`.
5. Rows with `read_at IS NULL` return `{:error, :not_read}`; never delete future or due-unread rows.
6. Read rows are deleted permanently.
7. Return `{:ok, deleted_note_metadata}` for one successful deletion or success metadata that contains no plaintext body.
8. Repeated deletion for the same ID returns `:not_found`, unless the product's UI maps a repeated event to an already-confirmed empty state.

Do not catch database exceptions broadly or turn them into successful responses. Preserve explicit database and context errors and map them to generic LiveView feedback.

## 5. Routing and LiveView behavior

### 5.1 Routes

Add an authenticated route:

```elixir
live "/old", HomeLive, :old
```

Keep the existing `/` route as `:index`. Put both routes in the live-session authenticated boundary.

The primary page displays a secondary **Old notes** link or menu action. It must not show Old-note bodies by default. The Old page displays a link back to **Due notes**.

### 5.2 Mount and navigation

On `/`:

- preserve existing mount behavior;
- assign only due-unread active notes;
- preserve creation form assigns;
- keep the midnight refresh and mark-read behavior;
- assign no Old-note bodies.

On `/old`:

- do not load active due-note bodies unless a shared page shell requires them;
- query Old notes only for the current owner;
- assign `old_notes` and `delete_confirm_id: nil`;
- show a distinct empty state: "No old notes.";
- provide only the read-note body, read time, check-back date, and delete controls.

`handle_params/3` may be used to ensure route transitions reset confirmation state. Navigation must not leave a stale confirm state or expose a stale decrypted body.

### 5.3 Read-note rendering

Render each Old note as a `<article>` with:

- an escaped plaintext `<p>`;
- read timestamp in UTC;
- check-back date;
- a real **Delete** button.

Preserve readable line breaks without HTML interpretation.

Display no scheduled or unread body on `/old`. A read row remains readable regardless of later policy changes or local-time timezone differences.

### 5.4 Explicit confirmation

Use a two-step UI state rather than relying only on a browser `confirm()`:

1. Delete button event sends `request_delete` and only the note ID.
2. Server sets `delete_confirm_id` to that owner/read state after a server-side eligibility check.
3. Render a nearby confirmation state with body text such as "Permanently delete this note?".
4. Provide real **Delete permanently** and **Cancel** buttons.
5. Confirm event re-queries and deletes through `Notes.delete_read_note/2`.
6. Cancel clears `delete_confirm_id` and leaves the note unchanged.

No body is placed in a confirmation event or hidden event payload. A foreign or forged ID must not become the selected confirmation ID or mutate state.

Use `role="group"` or an equivalent semantic confirmation region with an accessible label. Do not use only color to communicate the destructive state.

### 5.5 Deletion feedback

On success:

- clear `delete_confirm_id`;
- refresh Old notes;
- show a concise `role="status"` flash: "Note permanently deleted.";

On `:not_read`, `:not_found`, malformed ID, or unexpected error:

- clear or preserve confirmation safely;
- show a generic actionable `role="alert"` message;
- log only the reason code and safe identifier or no identifier;
- never echo the note body or reveal cross-owner existence.

Do not map `:not_read` to deletion success. A forged unread or scheduled ID must remain in the database and return visible failure feedback.

### 5.6 Revoked sessions

Continue to enforce the live-session authentication boundary. Revoke-session tests must cover Old-note mount, delete request, and delete confirmation, with redirects to login and no mutation or decryption.

## 6. Visual and accessibility requirements

### 6.1 Terminal visual language

- Preserve an almost-black background and green primary text/control palette.
- Keep monospace typography.
- Communicate hierarchy with brightness, weight, borders, and spacing rather than multiple hues.
- Style active and Old-note cards distinctly from the primary create form.
- Use text labels for state, including "Due unread", "Read", and empty states; do not rely on color.
- Keep destructive controls visibly distinct through borders/text and explicit confirmation without using red as the only cue.
- Preserve sufficient contrast for normal text, controls, borders, and visible keyboard focus.

### 6.2 Layout and responsive behavior

- Keep the primary content in a constrained centered column.
- On narrow screens:
  - remove unnecessary horizontal padding;
  - keep forms and cards full-width;
  - stack action buttons;
  - avoid horizontal overflow for long usernames, URLs, and note text;
  - break or wrap note text safely.
- Preserve the same behavior at desktop and narrow widths.
- Keep horizontal navigation compact and text-based.

### 6.3 Keyboard and screen readers

- Use semantic headings for Due notes, Write a note, and Old notes.
- Use real `<button>` controls for mark-read, delete, confirmation, and cancellation.
- Add a skip link for the main content.
- Preserve visible `:focus-visible` styles for links, inputs, selects, textareas, and buttons.
- Keep flash/status regions available to assistive technology.
- Ensure LiveView updates announce success or errors through `role="status"` and `role="alert"`.
- Add accessible labels to icon-free controls and confirmation regions.
- Use no positive or custom focus order that bypasses document order.
- Do not rely on hover.

No JavaScript-specific visual behavior is required unless it is needed for keyboard focus in the confirmation state.

### 6.4 Existing creation and active UI

Preserve:

- 2,000/default policy text and remaining-character display;
- server-authoritative validation;
- Today (development only) behavior;
- due empty state;
- escaped active-note text;
- UTC-midnight refresh;
- mark-read behavior and generic mark-read feedback.

Phase 4 should improve structure and spacing, not change active-domain behavior or policy.

## 7. Test plan

### 7.1 Context and database tests

Add focused PostgreSQL-backed cases to the existing Notes test suite:

- Old-note query includes only the current owner's read rows;
- scheduled and due-unread rows are excluded from Old notes;
- future read rows are excluded only if an invariant violation makes read_at and future date inconsistent; normal list eligibility remains read-state-only;
- Old-note plaintext decrypts for the owner;
- tampered or wrong-owner payloads fail explicitly and do not leak plaintext;
- Old-note order is newest read timestamp, then check-back date, insertion time and ID;
- cross-user Old-note IDs are excluded;
- delete succeeds for a read row and removes it from PostgreSQL;
- deletion of a scheduled unread row returns `:not_read`;
- deletion of a due unread row returns `:not_read`;
- repeated deletion returns authorization-safe `:not_found`;
- cross-owner deletion returns `:not_found` and no state change;
- invalid/deletion ID shapes return `:invalid_note_id`;
- SQL-injection-shaped note IDs remain data and cannot alter predicates;
- due and Old-note queries never return another owner's ciphertext or plaintext;
- successful context deletion contains no note body.

Keep direct inserts or existing create APIs for fixtures. Inject dates/times where context APIs accept them.

### 7.2 LiveView tests

Add to `HomeLiveTest`:

- `/` contains an explicit Old notes link and does not render read-note bodies;
- `/old` renders only read notes and not scheduled/due-unread bodies;
- `/old` shows "No old notes." for an empty list;
- read-note text is HTML escaped;
- long or multiline read text renders safely and preserves line breaks;
- `/old` includes a link back to the due-note page;
- Delete button opens an inline confirmation state;
- Cancel clears confirmation without deleting;
- Confirm permanently deletes a read note and refreshes the list;
- confirmation of a repeated/deleted ID shows generic failure and no body;
- forged delete-request ID does not expose or select a foreign/read note;
- forged confirm event cannot delete another user's note;
- unread scheduled/due notes cannot be deleted through request or confirm events;
- malformed delete/confirm events show generic feedback;
- revoked sessions cannot open `/old`, request confirmation, or confirm deletion;
- old-page route and active route remain keyboard-accessible through real buttons and links;
- status and alert regions are present for success and failure feedback.

Existing active-page tests must remain green:

- active due query/privacy;
- UTC midnight refresh;
- mark-read;
- creation validation and policy;
- HTML escaping;
- revoked session behavior.

### 7.3 Visual requirements tests

Add focused static or rendered assertions:

- the root layout has viewport metadata;
- `:focus-visible` styling exists;
- the stylesheet includes a narrow-screen media query;
- destructive and confirmation controls have text and semantic grouping;
- live flash regions remain `role="status"` or `role="alert"`;
- text uses no HTML injection path.

If browser automation is available for the final implementation, add only targeted checks for overflow and keyboard focus; do not make it a placeholder test suite.

## 8. Implementation sequence

1. Add owner/read-state `list_old_notes/2` and private read-authorized decryption helper to `Notes`.
2. Add owner/read-state transactional `delete_read_note/2`.
3. Add focused context tests for old-list privacy, ordering, tamper failures, and guarded deletion.
4. Add `/old` route and `:old` LiveView action.
5. Update `HomeLive` mount/params handling to assign Old-note or active-note state according to route.
6. Add Old-note navigation and back navigation to the HEEx template.
7. Add `request_delete`, `confirm_delete`, and `cancel_delete` events with server-side eligibility checks.
8. Render the old-note list, empty state, confirmation controls and generic feedback.
9. Refresh active and Old-note lists after mark-read/deletion without assigning unrelated plaintext.
10. Add LiveView Old-note, ownership, malformed-event, revoke-session and escaped-text tests.
11. Update the terminal CSS for cards, navigation, destructive controls, status regions, narrow layouts and focus states.
12. Run formatter and targeted context/LiveView suites.
13. Run full PostgreSQL tests and coverage.
14. Run assets build and container build checks.
15. Add the Phase 4 implementation record with actual commands and results.
16. Update [README.md](../../README.md) to describe Old notes and permanent deletion accurately.

## 9. Verification matrix

| Area | Required cases |
| --- | --- |
| Old visibility | Only owner rows with `read_at IS NOT NULL` are returned and decrypted |
| Privacy | Scheduled and unread bodies stay outside Old-note queries, LiveView assigns, HTML, logs and event params |
| Ownership | Cross-owner list and deletion IDs cannot reveal or mutate content |
| Decryption | Read-state/owner authorization precedes decrypt; tamper/key/version failures remain explicit |
| Deletion | Only read rows can be deleted; unread/scheduled rows return `:not_read`; repeated/cross-owner deletes are authorization-safe |
| Confirmation | Delete requires a separate explicit server-backed confirmation step and supports cancellation |
| Ordering | Read newest first, with stable check-back/date/insertion/ID tie-breaks |
| UI | Explicit secondary entry, empty state, escaped text, UTC timestamps, real controls and status regions |
| Responsive/a11y | Narrow layout, no overflow, semantic headings, visible focus, real keyboard controls and screen-reader announcements |
| Active behavior | Due list, creation, policy, mark-read and midnight refresh remain unchanged |
| Revocation | Old-note mount and delete events require a live authenticated session |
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

Keep the CI coverage target at 100% executable-line coverage for application-owned production code. Exclude only dependencies, test support and generated framework code. No Old-note query, decryption, deletion, confirmation or LiveView logic may be excluded merely to meet the target.

## 11. Completion criteria and handoff

- Authenticated users can reach a secondary Old notes route and return to the active page.
- Old notes contains only owner read rows with decrypted bodies.
- Scheduled and due-unread notes cannot appear or be deleted.
- Deletion is permanent and requires explicit confirmation.
- Cross-owner, forged, malformed and repeated delete events cannot mutate state or reveal note existence/content.
- The active due-list, creation, midnight refresh and mark-read flows remain unchanged.
- The terminal-style UI is readable, responsive, keyboard-operable and screen-reader accessible.
- Revoked sessions cannot access or mutate Old notes.
- Context and LiveView tests prove read-state visibility, owner scoping, decryption privacy and guarded deletion.
- Phase 4 documentation records implementation decisions and verification results.
- The repository is ready for the Phase 5 quality gate and release-readiness work.
