import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :notes_to_self, NotesToSelf.Repo,
  username: System.get_env("PGUSER", "postgres"),
  password: System.get_env("PGPASSWORD", "postgres"),
  hostname: System.get_env("PGHOST", "localhost"),
  port: String.to_integer(System.get_env("PGPORT", "5432")),
  database: "notes_to_self_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: 10

config :argon2_elixir, t_cost: 1, m_cost: 8

config :notes_to_self, :note_encryption_key, Base.encode64(:binary.copy(<<0>>, 32))

if socket_dir = System.get_env("PGSOCKET") do
  config :notes_to_self, NotesToSelf.Repo, socket_dir: socket_dir
end

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :notes_to_self, NotesToSelfWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "cNyZPrC0CvyZBjvD4HO1cleUeCLkdknczD5XsDmPlzSilCg/U8e5RINEHmZBQANE",
  server: false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true
