import Config

if System.get_env("PHX_SERVER") do
  config :notes_to_self, NotesToSelfWeb.Endpoint, server: true
end

if config_env() == :prod do
  config :notes_to_self, NotesToSelf.Repo,
    url: System.fetch_env!("DATABASE_URL"),
    pool_size: String.to_integer(System.get_env("POOL_SIZE", "10"))

  if socket_dir = System.get_env("DATABASE_SOCKET_DIR") do
    config :notes_to_self, NotesToSelf.Repo, socket_dir: socket_dir
  end

  bind_ip = System.get_env("PHX_BIND_IP", "::")
  {:ok, bind_address} = :inet.parse_address(String.to_charlist(bind_ip))

  config :notes_to_self, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :notes_to_self, NotesToSelfWeb.Endpoint,
    url: [host: System.fetch_env!("PHX_HOST"), port: 443, scheme: "https"],
    http: false,
    https: [
      ip: bind_address,
      port: String.to_integer(System.get_env("PORT", "4000")),
      cipher_suite: :strong,
      certfile: System.fetch_env!("TLS_CERTFILE"),
      keyfile: System.fetch_env!("TLS_KEYFILE")
    ],
    secret_key_base: System.fetch_env!("SECRET_KEY_BASE")
else
  config :notes_to_self, NotesToSelfWeb.Endpoint,
    http: [port: String.to_integer(System.get_env("PORT", "4000"))]
end
