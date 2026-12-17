defmodule NotesToSelfWeb.TransportSecurity do
  @moduledoc false
  import Plug.Conn

  def init(opts), do: opts

  def call(conn, _opts) do
    if Application.get_env(:notes_to_self, :enforce_https, false) do
      conn =
        if Application.get_env(:notes_to_self, :trust_railway_proxy, false) and
             get_req_header(conn, "x-forwarded-proto") == ["https"] do
          %{conn | scheme: :https}
        else
          conn
        end

      case conn.scheme do
        :https -> put_resp_header(conn, "strict-transport-security", "max-age=31536000")
        _ -> conn |> send_resp(:bad_request, "HTTPS required") |> halt()
      end
    else
      conn
    end
  end
end
