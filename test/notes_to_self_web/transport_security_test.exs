defmodule NotesToSelfWeb.TransportSecurityTest do
  use ExUnit.Case, async: false
  import Plug.Test
  import Plug.Conn
  alias NotesToSelfWeb.TransportSecurity

  setup do
    previous = Application.get_env(:notes_to_self, :enforce_https)
    Application.put_env(:notes_to_self, :enforce_https, true)

    on_exit(fn ->
      if is_nil(previous),
        do: Application.delete_env(:notes_to_self, :enforce_https),
        else: Application.put_env(:notes_to_self, :enforce_https, previous)
    end)
  end

  test "rejects HTTP even with a spoofed forwarded scheme" do
    conn =
      conn(:post, "http://example.test/login")
      |> put_req_header("x-forwarded-proto", "https")
      |> TransportSecurity.call([])

    assert conn.status == 400
    assert conn.halted
  end

  test "sets HSTS on HTTPS" do
    conn = TransportSecurity.call(conn(:get, "https://example.test/"), [])
    assert get_resp_header(conn, "strict-transport-security") == ["max-age=31536000"]
  end
end
