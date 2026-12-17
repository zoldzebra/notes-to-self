defmodule NotesToSelfWeb.UserAuth do
  @moduledoc false
  import Plug.Conn
  alias NotesToSelf.Accounts

  def init(opts), do: opts

  def call(conn, :require_authenticated) do
    case Accounts.get_user_by_session(get_session(conn, :user_token)) do
      nil -> conn |> Phoenix.Controller.redirect(to: "/login") |> halt()
      user -> assign(conn, :current_user, user)
    end
  end

  def on_mount(:require_authenticated, _params, session, socket) do
    token = session["user_token"]

    if Phoenix.LiveView.connected?(socket) and is_binary(token) do
      Phoenix.PubSub.subscribe(NotesToSelf.PubSub, Accounts.session_topic(token))
    end

    case Accounts.get_user_by_session(token) do
      nil ->
        {:halt, Phoenix.LiveView.redirect(socket, to: "/login")}

      user ->
        socket =
          socket
          |> Phoenix.Component.assign(:current_user, user)
          |> Phoenix.LiveView.attach_hook(
            :session_revocation,
            :handle_info,
            &handle_session_message/2
          )
          |> Phoenix.LiveView.attach_hook(:session_check, :handle_event, fn event,
                                                                            params,
                                                                            live_socket ->
            authorize_event(token, event, params, live_socket)
          end)

        {:cont, socket}
    end
  end

  defp handle_session_message(:session_revoked, socket) do
    {:halt, Phoenix.LiveView.redirect(socket, to: "/login")}
  end

  defp handle_session_message(_message, socket), do: {:cont, socket}

  @doc false
  def authorize_event(token, _event, _params, socket) do
    case Accounts.get_user_by_session(token) do
      nil -> {:halt, Phoenix.LiveView.redirect(socket, to: "/login")}
      _user -> {:cont, socket}
    end
  end
end
