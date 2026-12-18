import Config

if System.get_env("PHX_SERVER") do
  config :notes_to_self, NotesToSelfWeb.Endpoint, server: true
end

if config_env() != :test do
  key = System.get_env("NOTES_ENCRYPTION_KEY")

  if config_env() == :prod do
    case key && Base.decode64(key) do
      {:ok, decoded} when byte_size(decoded) == 32 -> :ok
      _ -> raise "NOTES_ENCRYPTION_KEY must be Base64-encoded 32-byte key material"
    end
  end

  if key do
    config :notes_to_self, :note_encryption_key, key
  end
end

if config_env() == :prod do
  railway_proxy =
    case System.get_env("TRUST_RAILWAY_PROXY", "false") do
      "true" -> true
      "false" -> false
      value -> raise "invalid TRUST_RAILWAY_PROXY: #{inspect(value)} (expected true or false)"
    end

  config :notes_to_self, :trust_railway_proxy, railway_proxy

  config :notes_to_self, NotesToSelf.Repo,
    url: System.fetch_env!("DATABASE_URL"),
    pool_size: String.to_integer(System.get_env("POOL_SIZE", "10")),
    socket_options: if(railway_proxy, do: [:inet6], else: [])

  if socket_dir = System.get_env("DATABASE_SOCKET_DIR") do
    config :notes_to_self, NotesToSelf.Repo, socket_dir: socket_dir
  end

  bind_ip = System.get_env("PHX_BIND_IP", "::")
  {:ok, bind_address} = :inet.parse_address(String.to_charlist(bind_ip))

  config :notes_to_self, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  host =
    System.get_env("PHX_HOST") ||
      (railway_proxy && System.get_env("RAILWAY_PUBLIC_DOMAIN")) ||
      raise "PHX_HOST is required"

  listener =
    if railway_proxy do
      [http: [ip: bind_address, port: String.to_integer(System.get_env("PORT", "4000"))]]
    else
      [
        http: false,
        https: [
          ip: bind_address,
          port: String.to_integer(System.get_env("PORT", "4000")),
          cipher_suite: :strong,
          certfile: System.fetch_env!("TLS_CERTFILE"),
          keyfile: System.fetch_env!("TLS_KEYFILE")
        ]
      ]
    end

  config :notes_to_self,
         NotesToSelfWeb.Endpoint,
         Keyword.merge(listener,
           url: [host: host, port: 443, scheme: "https"],
           secret_key_base: System.fetch_env!("SECRET_KEY_BASE")
         )
else
  config :notes_to_self, NotesToSelfWeb.Endpoint,
    http: [port: String.to_integer(System.get_env("PORT", "4000"))]
end
