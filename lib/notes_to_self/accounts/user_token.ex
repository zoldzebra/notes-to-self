defmodule NotesToSelf.Accounts.UserToken do
  @moduledoc false
  use Ecto.Schema

  schema "user_tokens" do
    field :token_hash, :binary, redact: true
    belongs_to :user, NotesToSelf.Accounts.User
    field :inserted_at, :utc_datetime
  end
end
