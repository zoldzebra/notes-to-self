defmodule NotesToSelfWeb.HomeLiveTest do
  use NotesToSelfWeb.ConnCase, async: false
  import Phoenix.LiveViewTest

  alias NotesToSelf.Accounts
  alias NotesToSelf.Notes.{Crypto, Note}
  alias NotesToSelf.Repo

  setup %{conn: conn} do
    policy = Application.fetch_env!(:notes_to_self, :note_policy)
    allow_today = Application.fetch_env!(:notes_to_self, :note_allow_today)

    on_exit(fn ->
      Application.put_env(:notes_to_self, :note_policy, policy)
      Application.put_env(:notes_to_self, :note_allow_today, allow_today)
    end)

    {:ok, user} = Accounts.register_user(%{username: "note_writer", password: "password"})
    {:ok, token} = Accounts.create_session(user)
    %{conn: init_test_session(conn, user_token: token), user: user, token: token}
  end

  test "creates an encrypted note and clears the form", %{conn: conn, user: user} do
    {:ok, view, html} = live(conn, "/")
    assert html =~ "0 / 2000 characters"
    assert has_element?(view, "select#note_interval option[value='1']")
    body = "Secret <script>alert('x')</script> 👨‍👩‍👧‍👦"

    html =
      view
      |> form("#note-form", note: %{body: body, interval: "1"})
      |> render_change()

    assert html =~ "Check-back date:"
    assert html =~ "&lt;script&gt;"
    refute html =~ "<script>alert"

    html =
      view
      |> form("#note-form", note: %{body: body, interval: "1"})
      |> render_submit()

    assert html =~ "Note saved for"
    refute html =~ "Secret"
    assert html =~ "0 / 2000 characters"
    note = Repo.one!(Note)
    assert note.user_id == user.id
    assert {:ok, ^body} = Crypto.decrypt(note)
  end

  test "policy overrides drive form options and server validation", %{conn: conn} do
    Application.put_env(:notes_to_self, :note_policy,
      max_note_length: 2,
      check_back_intervals_months: [2, 4]
    )

    {:ok, view, html} = live(conn, "/")
    assert html =~ "0 / 2 characters"
    assert has_element?(view, "option[value='2']")
    refute has_element?(view, "option[value='1']")

    html =
      render_change(view, "validate_note", %{"note" => %{"body" => "abc", "interval" => "2"}})

    assert html =~ "3 / 2 characters"
    assert html =~ "Note is too long."
    assert html =~ "Check-back date:"

    html = render_submit(view, "create_note", %{"note" => %{"body" => "ok", "interval" => "1"}})
    assert html =~ "Choose an interval."
    assert Repo.aggregate(Note, :count) == 0

    html = render_submit(view, "create_note", %{"note" => %{"body" => "👨‍👩‍👧‍👦é", "interval" => "2"}})
    assert html =~ "Note saved for"
    assert Repo.aggregate(Note, :count) == 1
  end

  test "today option is development-only and previews and stores the UTC date", %{
    conn: conn,
    user: user
  } do
    {:ok, disabled_view, _} = live(conn, "/")
    refute has_element?(disabled_view, "option[value='0']")

    html =
      render_submit(disabled_view, "create_note", %{
        "note" => %{"body" => "no", "interval" => "0"}
      })

    assert html =~ "Choose an interval."
    assert Repo.aggregate(Note, :count) == 0

    Application.put_env(:notes_to_self, :note_allow_today, true)
    {:ok, view, _} = live(conn, "/")
    assert has_element?(view, "option[value='0']", "Today (development only)")
    assert has_element?(view, "option[value='1']")
    assert has_element?(view, "option[value='36']")
    today_before = Date.utc_today()

    html =
      render_change(view, "validate_note", %{"note" => %{"body" => "today", "interval" => "0"}})

    today_after = Date.utc_today()
    assert Enum.any?([today_before, today_after], &(html =~ "Check-back date: #{&1}"))

    html =
      render_submit(view, "create_note", %{"note" => %{"body" => "today", "interval" => "0"}})

    note = Repo.one!(Note)
    assert note.user_id == user.id
    assert note.check_back_date in [today_before, today_after, Date.utc_today()]
    assert html =~ "Note saved for #{note.check_back_date}"
    assert {:ok, "today"} = Crypto.decrypt(note)
  end

  test "logs filter note bodies but live telemetry contains event parameters", %{conn: conn} do
    body = "do-not-log-my-note"
    parent = self()
    id = {__MODULE__, make_ref()}

    :telemetry.attach(
      id,
      [:phoenix, :live_view, :handle_event, :start],
      fn _event, _measurements, metadata, target ->
        send(target, {:event_params, metadata.params})
      end,
      parent
    )

    on_exit(fn -> :telemetry.detach(id) end)

    {:ok, view, _} = live(conn, "/")
    render_change(view, "validate_note", %{"note" => %{"body" => body, "interval" => "1"}})

    assert Phoenix.Logger.filter_values(%{"note" => %{"body" => body}}) ==
             %{"note" => %{"body" => "[FILTERED]"}}

    assert_receive {:event_params, %{"note" => %{"body" => ^body}}}
  end

  test "revoked sessions cannot create notes", %{conn: conn, token: token} do
    {:ok, view, _} = live(conn, "/")
    Accounts.revoke_session(token)
    render_submit(view, "create_note", %{"note" => %{"body" => "blocked", "interval" => "1"}})
    assert_redirect(view, "/login")
    assert Repo.aggregate(Note, :count) == 0
  end

  test "malformed events show validation errors", %{conn: conn} do
    {:ok, view, _} = live(conn, "/")

    for event <- ["validate_note", "create_note"] do
      html = render_hook(view, event, %{"note" => "invalid"})
      assert html =~ "Enter a note."
      assert html =~ "Choose an interval."
    end

    assert Repo.aggregate(Note, :count) == 0
  end

  @tag capture_log: true
  test "key failures do not save notes and return actionable feedback", %{conn: conn} do
    original_key = Application.fetch_env!(:notes_to_self, :note_encryption_key)
    on_exit(fn -> Application.put_env(:notes_to_self, :note_encryption_key, original_key) end)
    {:ok, view, _} = live(conn, "/")
    Application.delete_env(:notes_to_self, :note_encryption_key)

    html =
      render_submit(view, "create_note", %{"note" => %{"body" => "draft", "interval" => "1"}})

    assert html =~ "Could not save your note. Please try again."
    assert html =~ "draft"
    assert Repo.aggregate(Note, :count) == 0
  end

  @tag capture_log: true
  test "out-of-range interval dates are reported instead of saved", %{conn: conn} do
    Application.put_env(:notes_to_self, :note_policy,
      max_note_length: 2_000,
      check_back_intervals_months: [120_000]
    )

    {:ok, view, _} = live(conn, "/")

    html =
      render_change(view, "validate_note", %{
        "note" => %{"body" => "draft", "interval" => "120000"}
      })

    assert html =~ "Unable to calculate date"

    html =
      render_submit(view, "create_note", %{"note" => %{"body" => "draft", "interval" => "120000"}})

    assert html =~ "Could not save your note"
    assert Repo.aggregate(Note, :count) == 0
  end
end
