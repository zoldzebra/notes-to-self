defmodule NotesToSelfWeb.SessionController do
  use NotesToSelfWeb, :controller
  alias NotesToSelf.Accounts

  def register(conn, %{"user" => attrs}) when is_map(attrs) do
    case Accounts.register_user(attrs) do
      {:ok, user} ->
        sign_in(conn, user)

      {:error, changeset} ->
        messages =
          Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
            Enum.reduce(opts, message, fn {key, value}, result ->
              String.replace(result, "%{#{key}}", to_string(value))
            end)
          end)

        message =
          messages
          |> Enum.map(fn {field, errors} -> "#{field}: #{Enum.join(errors, ", ")}" end)
          |> Enum.join("; ")

        conn |> put_flash(:error, message) |> redirect(to: ~p"/register")
    end
  end

  def register(conn, _params), do: send_resp(conn, :bad_request, "Invalid registration")

  def create(conn, %{"user" => attrs}) when is_map(attrs) do
    case Accounts.authenticate(attrs["username"], attrs["password"]) do
      {:ok, user} ->
        sign_in(conn, user)

      {:error, :invalid_credentials} ->
        conn |> put_flash(:error, "Invalid username or password") |> redirect(to: ~p"/login")
    end
  end

  def create(conn, _params), do: send_resp(conn, :bad_request, "Invalid credentials")

  def delete(conn, _params) do
    token = get_session(conn, :user_token)
    Accounts.revoke_session(token)

    if token do
      topic = Accounts.session_topic(token)
      Phoenix.PubSub.broadcast(NotesToSelf.PubSub, topic, :session_revoked)
      NotesToSelfWeb.Endpoint.broadcast(topic, "disconnect", %{})
    end

    conn |> configure_session(drop: true) |> redirect(to: ~p"/login")
  end

  defp sign_in(conn, user) do
    {:ok, token} = Accounts.create_session(user)

    conn
    |> configure_session(renew: true)
    |> clear_session()
    |> put_session(:user_token, token)
    |> put_session(:live_socket_id, Accounts.session_topic(token))
    |> redirect(to: ~p"/")
  end
end
