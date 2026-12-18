# Phase 3 implementation

**Plan:** [Phase 3 implementation plan](../Plans/3_phase_3_implementation_plan.md)

## Scope and decisions

- Added owner-scoped due-note listing to `NotesToSelf.Notes`.
- The active query requires `read_at IS NULL` and `check_back_date <= today_utc`, with deterministic ordering by check-back date, insertion time, and ID.
- Note plaintext is decrypted only after the owner and due-list authorization predicate has selected the note.
- Added a transactional, owner-scoped mark-as-read transition. Repeated reads are idempotent; scheduled notes and foreign note IDs cannot change state.
- Updated `HomeLive` to assign only due unread notes, render escaped plaintext, refresh at UTC midnight, and provide a mark-as-read event.
- Scheduled and already-read notes remain outside the active page. Old notes and deletion are not implemented.
- Malformed or unauthorized transitions return generic LiveView feedback without note plaintext or ID existence details.

## Verification

- Full PostgreSQL-backed suite: 50 tests passed.
- `mix coveralls`: 100% application-owned executable-line coverage.
- `mix format --check-formatted` passed.
- `MIX_ENV=test mix compile --warnings-as-errors` passed.
- `mix assets.build` passed.
