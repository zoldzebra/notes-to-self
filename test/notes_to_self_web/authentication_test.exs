defmodule NotesToSelfWeb.AuthenticationTest do
  use NotesToSelfWeb.ConnCase, async: true
  import Phoenix.LiveViewTest
  alias NotesToSelf.Accounts

  @attrs %{"username" => "Tester", "password" => "password123"}

  test "registration signs in, logout revokes, and login works", %{conn: conn} do
    assert {:ok, _view, html} = live(conn, "/register")
    assert html =~ "Create account"

    conn = post(conn, "/register", %{"user" => @attrs})
    assert redirected_to(conn) == "/"
    token = get_session(conn, :user_token)
    assert Accounts.get_user_by_session(token).username == "Tester"

    conn = get(recycle(conn), "/")
    assert html_response(conn, 200) =~ "Tester"
    conn = delete(recycle(conn), "/logout")
    assert redirected_to(conn) == "/login"
    assert Accounts.get_user_by_session(token) == nil
    assert redirected_to(get(recycle(conn), "/")) == "/login"

    conn =
      post(recycle(conn), "/login", %{
        "user" => %{"username" => "tester", "password" => "password123"}
      })

    assert redirected_to(conn) == "/"
    assert get_session(conn, :user_token) != token
  end

  test "invalid registration displays error and no password", %{conn: conn} do
    conn = post(conn, "/register", %{"user" => %{"username" => "x", "password" => "short"}})
    assert redirected_to(conn) == "/register"
    response = get(recycle(conn), "/register")
    html = html_response(response, 200)
    assert html =~ "username:"
    refute html =~ "value=\"short\""
  end

  test "invalid login has generic error", %{conn: conn} do
    conn = post(conn, "/login", %{"user" => %{"username" => "missing", "password" => "wrong"}})
    assert redirected_to(conn) == "/login"
    assert html_response(get(recycle(conn), "/login"), 200) =~ "Invalid username or password"
  end

  test "malformed registration and login requests are rejected", %{conn: conn} do
    assert response(post(conn, "/register", %{}), 400) == "Invalid registration"
    assert response(post(recycle(conn), "/login", %{}), 400) == "Invalid credentials"
  end

  test "register live validation displays errors", %{conn: conn} do
    {:ok, view, _} = live(conn, "/register")

    html =
      render_change(view, "validate", %{"user" => %{"username" => "a", "password" => "short"}})

    assert html =~ "should be at least 3 character"
    refute html =~ "value=\"short\""
  end

  test "unauthenticated and revoked sessions cannot mount protected view", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/login"}}} = live(conn, "/")

    assert {:halt, _} =
             NotesToSelfWeb.UserAuth.on_mount(
               :require_authenticated,
               %{},
               %{},
               %Phoenix.LiveView.Socket{endpoint: NotesToSelfWeb.Endpoint}
             )

    {:ok, user} = Accounts.register_user(@attrs)
    {:ok, token} = Accounts.create_session(user)
    conn = init_test_session(conn, user_token: token)
    assert {:ok, view, html} = live(conn, "/")
    assert html =~ "Tester"
    socket = %Phoenix.LiveView.Socket{endpoint: NotesToSelfWeb.Endpoint}
    assert {:cont, ^socket} = NotesToSelfWeb.UserAuth.authorize_event(token, "event", %{}, socket)
    Accounts.revoke_session(token)
    render_hook(view, "future_event", %{})
    assert_redirect(view, "/login")
    assert {:error, {:redirect, %{to: "/login"}}} = live(conn, "/")
  end

  test "logout disconnects the current live session without affecting another", %{conn: conn} do
    {:ok, user} = Accounts.register_user(@attrs)
    {:ok, other_token} = Accounts.create_session(user)
    signed_in = post(conn, "/login", %{"user" => @attrs})
    current_token = get_session(signed_in, :user_token)
    {:ok, view, _} = live(recycle(signed_in), "/")
    send(view.pid, :unrelated_message)
    assert render(view) =~ "Tester"
    logout = delete(recycle(signed_in), "/logout")
    assert redirected_to(logout) == "/login"
    assert_redirect(view, "/login")
    assert Accounts.get_user_by_session(current_token) == nil
    assert Accounts.get_user_by_session(other_token).id == user.id
  end
end
