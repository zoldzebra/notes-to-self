defmodule NotesToSelf.Accounts.User do
  @moduledoc false
  use Ecto.Schema
  import Ecto.Changeset

  schema "users" do
    field :username, :string
    field :password, :string, virtual: true, redact: true
    field :password_hash, :string, redact: true
    timestamps(type: :utc_datetime)
  end

  def registration_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:username, :password])
    |> validate_required([:username, :password])
    |> validate_length(:username, min: 3, max: 32)
    |> validate_format(:username, ~r/\A[A-Za-z0-9_]+\z/,
      message: "must contain only letters, numbers, and underscores"
    )
    |> unique_constraint(:username, name: :users_username_ci_index)
    |> validate_length(:password, min: 8)
    |> validate_length(:password, max: 1024, count: :bytes)
    |> maybe_hash_password(opts)
  end

  defp maybe_hash_password(%{valid?: true} = changeset, opts) do
    if Keyword.get(opts, :hash_password, true) do
      password = get_change(changeset, :password)

      changeset
      |> put_change(:password_hash, Argon2.hash_pwd_salt(password))
      |> delete_change(:password)
    else
      changeset
    end
  end

  defp maybe_hash_password(changeset, _opts), do: changeset
end
