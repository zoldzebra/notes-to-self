defmodule NotesToSelfWeb.TransportSecurityTest do
  use ExUnit.Case, async: false
  import Plug.Test
  import Plug.Conn
  alias NotesToSelfWeb.TransportSecurity

  setup do
    previous = Application.get_env(:notes_to_self, :enforce_https)
    previous_proxy = Application.get_env(:notes_to_self, :trust_railway_proxy)
    Application.put_env(:notes_to_self, :enforce_https, true)
    Application.put_env(:notes_to_self, :trust_railway_proxy, false)

    on_exit(fn ->
      if is_nil(previous),
        do: Application.delete_env(:notes_to_self, :enforce_https),
        else: Application.put_env(:notes_to_self, :enforce_https, previous)

      if is_nil(previous_proxy),
        do: Application.delete_env(:notes_to_self, :trust_railway_proxy),
        else: Application.put_env(:notes_to_self, :trust_railway_proxy, previous_proxy)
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

  test "accepts the Railway HTTPS header only in proxy mode" do
    Application.put_env(:notes_to_self, :trust_railway_proxy, true)

    conn =
      conn(:post, "http://example.test/login")
      |> put_req_header("x-forwarded-proto", "https")
      |> TransportSecurity.call([])

    assert conn.scheme == :https
    assert get_resp_header(conn, "strict-transport-security") == ["max-age=31536000"]
    refute conn.halted
  end

  test "rejects missing and ambiguous forwarded schemes in proxy mode" do
    Application.put_env(:notes_to_self, :trust_railway_proxy, true)

    for headers <- [[], [{"x-forwarded-proto", "http"}], [{"x-forwarded-proto", "https, http"}]] do
      conn = %{conn(:post, "http://example.test/login") | req_headers: headers}
      conn = TransportSecurity.call(conn, [])
      assert conn.status == 400
      assert conn.halted
    end
  end
end
