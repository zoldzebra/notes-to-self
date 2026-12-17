defmodule NotesToSelf.Repo do
  use Ecto.Repo,
    otp_app: :notes_to_self,
    adapter: Ecto.Adapters.Postgres
end
