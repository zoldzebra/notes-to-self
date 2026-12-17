defmodule NotesToSelf.Accounts do
  @moduledoc "Account registration, authentication, and session management."
  import Ecto.Query
  alias NotesToSelf.Accounts.{User, UserToken}
  alias NotesToSelf.Repo

  def change_registration(attrs \\ %{}) do
    User.registration_changeset(%User{}, attrs, hash_password: false)
  end

  def register_user(attrs) do
    %User{} |> User.registration_changeset(attrs) |> Repo.insert()
  end

  def authenticate(username, password) when is_binary(username) and is_binary(password) do
    user =
      Repo.one(
        from u in User, where: fragment("lower(?)", u.username) == ^String.downcase(username)
      )

    if user && Argon2.verify_pass(password, user.password_hash) do
      {:ok, user}
    else
      unless user, do: Argon2.no_user_verify()
      {:error, :invalid_credentials}
    end
  end

  def authenticate(_username, _password) do
    Argon2.no_user_verify()
    {:error, :invalid_credentials}
  end

  def create_session(user) do
    token = :crypto.strong_rand_bytes(32)
    token_hash = :crypto.hash(:sha256, token)
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    Repo.insert!(%UserToken{user_id: user.id, token_hash: token_hash, inserted_at: now})
    {:ok, Base.url_encode64(token, padding: false)}
  end

  def get_user_by_session(token, now \\ DateTime.utc_now())

  def get_user_by_session(token, now) when is_binary(token) do
    with {:ok, raw} <- Base.url_decode64(token, padding: false),
         true <- byte_size(raw) == 32 do
      cutoff = DateTime.add(now, -session_seconds(), :second)
      hash = :crypto.hash(:sha256, raw)

      Repo.one(
        from t in UserToken,
          join: u in assoc(t, :user),
          where: t.token_hash == ^hash and t.inserted_at > ^cutoff,
          select: u
      )
    else
      _ -> nil
    end
  end

  def get_user_by_session(_token, _now), do: nil

  def revoke_session(token) when is_binary(token) do
    case Base.url_decode64(token, padding: false) do
      {:ok, raw} ->
        hash = :crypto.hash(:sha256, raw)
        Repo.delete_all(from t in UserToken, where: t.token_hash == ^hash)

      :error ->
        {0, nil}
    end
  end

  def revoke_session(_token), do: {0, nil}

  def session_topic(token) when is_binary(token) do
    "users_sessions:" <> Base.url_encode64(:crypto.hash(:sha256, token), padding: false)
  end

  defp session_seconds do
    Application.fetch_env!(:notes_to_self, :session_validity_days) * 86_400
  end
end
