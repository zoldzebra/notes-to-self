# Phase 4 implementation

**Plan:** [Phase 4 implementation plan](../Plans/4_phase_4_implementation_plan.md)

## Scope and decisions

- Added owner-scoped Old-note listing to `NotesToSelf.Notes`.
- Old-note queries require `read_at IS NOT NULL`, decrypt only after owner/read-state authorization, and use deterministic read-time ordering.
- Added transactional permanent deletion that rejects unread/scheduled notes and returns authorization-safe results for missing or foreign IDs.
- Added the authenticated `/old` LiveView route with a due-notes/Old-notes navigation link and a two-step inline deletion confirmation.
- Preserved active due-note behavior, UTC-midnight refresh, creation, and mark-as-read transitions.
- Added terminal-style responsive cards, visible keyboard focus, skip navigation, semantic sections, status regions, and text-based destructive confirmation.
- Added a PostgreSQL partial read-state owner index for Old-note retrieval.

## Verification

- `mix format --check-formatted` passed.
- `MIX_ENV=test mix compile --warnings-as-errors` passed.
- `MIX_ENV=test mix ecto.migrate` applied the read-note index migration.
- Targeted context and LiveView suites passed.
- Full PostgreSQL-backed suite: 56 tests passed.
- `MIX_ENV=test mix coveralls`: 100% application-owned executable-line coverage.
- `mix assets.build` passed.
- `docker build -t notes-to-self-ci .` passed.
