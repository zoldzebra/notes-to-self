# notes-to-self

Notes-to-self is an Elixir/Phoenix LiveView application backed by PostgreSQL. Phase 1 provides username/password accounts; notes are not implemented yet.

## Local development

Install Elixir 1.15 or later, a compatible Erlang/OTP release, PostgreSQL, a C compiler and Make. The project was verified with Elixir 1.19.4, OTP 28.0 and PostgreSQL 14; OTP 28.0 emits a regex performance warning, so prefer OTP 28.1 or later where compatible.

Start PostgreSQL, then set `PGUSER`, `PGPASSWORD`, `PGHOST`, and `PGPORT` if the defaults (`postgres`, `postgres`, `localhost`, and `5432`) do not match your local server. `PGSOCKET` can instead specify a PostgreSQL Unix socket directory. Use an account allowed to create the development and test databases.

```sh
mix deps.get
mix ecto.setup
mix assets.setup
mix assets.build
mix phx.server
```

Open `http://localhost:4000/register`. Registration accepts a 3–32 character ASCII username (letters, digits, underscores) and a password of at least eight characters. Passwords may not exceed 1,024 UTF-8 bytes. There is no email or password recovery.

## Verification

```sh
mix format --check-formatted
MIX_ENV=test mix compile --warnings-as-errors
MIX_ENV=test mix ecto.create
MIX_ENV=test mix ecto.migrate
mix coveralls
```

The test database is `notes_to_self_test` (optionally suffixed by `MIX_TEST_PARTITION`). Coverage requires 100% of application-owned executable lines; `coveralls.json` lists exclusions for generated framework code and test support, and compile-time Phoenix quote definitions are excluded inline. CI runs the same PostgreSQL-backed gate.

## Production

Set `DATABASE_URL`, `SECRET_KEY_BASE`, `PHX_HOST`, `TLS_CERTFILE`, and `TLS_KEYFILE` via deployment secret management. `SECRET_KEY_BASE` must be a production-only secret generated with `mix phx.gen.secret`. The optional `DATABASE_SOCKET_DIR` selects a PostgreSQL Unix socket, `POOL_SIZE` controls the database pool, `PORT` sets the HTTPS listener port (default `4000`), and `PHX_BIND_IP` sets its bind address (default `::`).

Run `MIX_ENV=prod mix ecto.migrate` and `MIX_ENV=prod mix assets.deploy`, then start with `PHX_SERVER=true MIX_ENV=prod mix phx.server`. These commands require the production environment variables above. By default, terminate TLS at the application or use TLS pass-through. The default production endpoint has no HTTP listener, sends HSTS on HTTPS, and uses secure, HTTP-only, SameSite session cookies. If an external HTTP listener is added, reject unsafe requests before forwarding them and permit only safe redirects to the canonical HTTPS origin.

For Railway deployment, see [Railway deployment](./RAILWAY.md).

## Documentation naming

In each `Documentation/` subfolder, prefix document filenames with an incrementing number starting at `0`, followed by an underscore and a descriptive snake_case name (for example, `0_notes_to_self_prd.md`). Numbering is independent for each folder. `README.md` files are exempt.
