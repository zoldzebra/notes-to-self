# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :notes_to_self,
  ecto_repos: [NotesToSelf.Repo],
  generators: [timestamp_type: :utc_datetime],
  session_validity_days: 30,
  note_policy: [max_note_length: 2_000, check_back_intervals_months: [1, 3, 6, 12, 36]],
  note_allow_today: false,
  note_key_version: 1

config :phoenix, :filter_parameters, ["password", "token", "body"]

# Configure the endpoint
config :notes_to_self, NotesToSelfWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: NotesToSelfWeb.ErrorHTML, json: NotesToSelfWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: NotesToSelf.PubSub,
  live_view: [signing_salt: "skQcQwZx"]

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  notes_to_self: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
