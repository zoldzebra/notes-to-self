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

    assert Enum.any?(
             [today_before, today_after],
             &(html =~ "Check-back date: #{readable_date(&1)}")
           )

    html =
      render_submit(view, "create_note", %{"note" => %{"body" => "today", "interval" => "0"}})

    note = Repo.one!(Note)
    assert note.user_id == user.id
    assert note.check_back_date in [today_before, today_after, Date.utc_today()]
    assert html =~ "Note saved for #{readable_date(note.check_back_date)}"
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

  test "mount and midnight refresh show only authorized due unread notes", %{
    conn: conn,
    user: user
  } do
    today = Date.utc_today()
    tomorrow = Date.add(today, 1)
    {:ok, due} = insert_note(user, "visible due body", ~D[2000-02-05])
    {:ok, future} = insert_note(user, "hidden future body", tomorrow)

    {:ok, view, html} = live(conn, "/")
    assert html =~ "visible due body"
    assert html =~ "Created: January 1, 2024 at 00:00 UTC"
    assert html =~ "Check-back date: February 5, 2000"
    refute html =~ "hidden future body"
    assert has_element?(view, "#active-note-#{due.id}")

    Repo.delete!(future)
    {:ok, _future_due} = insert_note(user, "hidden future body", today)

    send(view.pid, :utc_midnight)
    html = render(view)
    assert html =~ "visible due body"
    assert html =~ "hidden future body"
  end

  test "due note is escaped and mark-read removes it from the active page", %{
    conn: conn,
    user: user
  } do
    today = Date.utc_today()
    {:ok, due} = insert_note(user, "<script>alert('x')</script>", today)

    {:ok, view, html} = live(conn, "/")
    assert html =~ "&lt;script&gt;alert"
    refute html =~ "<script>alert"

    html = render_click(view, "mark_note_read", %{"note_id" => due.id})

    assert html =~ "Note marked as read."
    assert html =~ "No due unread notes."
    refute has_element?(view, "#active-note-#{due.id}")
    assert Repo.reload!(due).read_at != nil

    html = render_click(view, "mark_note_read", %{"note_id" => due.id})
    assert html =~ "Note marked as read."
  end

  test "scheduled and cross-user mark-read attempts cannot change state", %{
    conn: conn,
    user: user
  } do
    today = Date.utc_today()
    tomorrow = Date.add(today, 1)
    {:ok, future} = insert_note(user, "must remain private", tomorrow)

    {:ok, other} = Accounts.register_user(%{username: "phase_three_other", password: "password"})
    {:ok, other_note} = insert_note(other, "other private body", today)

    {:ok, view, html} = live(conn, "/")
    refute html =~ "must remain private"
    refute html =~ "other private body"

    html = render_click(view, "mark_note_read", %{"note_id" => future.id})
    assert html =~ "That note is not due yet."
    assert Repo.reload!(future).read_at == nil

    html = render_click(view, "mark_note_read", %{"note_id" => other_note.id})
    assert html =~ "That note could not be found."
    assert Repo.reload!(other_note).read_at == nil

    html = render_click(view, "mark_note_read", %{})
    assert html =~ "Could not mark the note as read."
  end

  test "invalid mark-read IDs and due-list decryption failures show generic feedback", %{
    conn: conn,
    user: user
  } do
    {:ok, view, _html} = live(conn, "/")

    html = render_click(view, "mark_note_read", %{"note_id" => "not-an-id"})
    assert html =~ "Could not mark the note as read."

    today = Date.utc_today()
    {:ok, tampered} = insert_note(user, "tampered live body", today)

    tampered
    |> Ecto.Changeset.change(ciphertext: <<0>>)
    |> Repo.update!()

    send(view.pid, :utc_midnight)
    html = render(view)
    assert html =~ "Due notes could not be loaded."
  end

  test "Old notes route lists only read notes and supports confirmed permanent deletion", %{
    conn: conn,
    user: user
  } do
    today = Date.utc_today()
    {:ok, unread} = insert_note(user, "private unread body", Date.add(today, 1))
    {:ok, read} = insert_note(user, "<script>old body</script>", today)

    read =
      read
      |> Ecto.Changeset.change(read_at: ~U[2025-01-02 12:00:00Z])
      |> Repo.update!()

    {:ok, _view, html} = live(conn, "/")
    assert html =~ "Old notes"
    refute html =~ "private unread body"
    refute html =~ "old body"

    {:ok, old_view, old_html} = live(conn, "/old")
    assert old_html =~ "old body"
    assert old_html =~ "&lt;script&gt;"
    assert old_html =~ "Read: January 2, 2025 at 12:00 UTC"
    assert old_html =~ "Created: January 1, 2024 at 00:00 UTC"
    assert old_html =~ "Check-back date:"
    refute old_html =~ "private unread body"
    refute has_element?(old_view, "#old-note-#{unread.id}")
    assert has_element?(old_view, "#old-note-#{read.id}")

    html = render_click(old_view, "request_delete", %{"note_id" => read.id})
    assert html =~ "Permanently delete this note?"

    html = render_click(old_view, "cancel_delete", %{})
    refute html =~ "Permanently delete this note?"
    assert Repo.reload!(read).read_at != nil

    render_click(old_view, "request_delete", %{"note_id" => Integer.to_string(read.id)})
    html = render_click(old_view, "confirm_delete", %{"note_id" => Integer.to_string(read.id)})
    assert html =~ "Note permanently deleted."
    assert html =~ "No old notes."
    refute Repo.reload(read)

    assert Repo.reload!(unread).read_at == nil
  end

  test "Old notes guards unread, foreign, malformed, and revoked deletion", %{
    conn: conn,
    user: user,
    token: token
  } do
    today = Date.utc_today()
    {:ok, unread} = insert_note(user, "still unread", today)
    {:ok, other} = Accounts.register_user(%{username: "old_live_other", password: "password"})
    {:ok, foreign} = insert_note(other, "foreign old body", today)

    foreign =
      foreign
      |> Ecto.Changeset.change(read_at: ~U[2025-01-02 12:00:00Z])
      |> Repo.update!()

    {:ok, view, html} = live(conn, "/old")
    refute html =~ "still unread"
    refute html =~ "foreign old body"

    html = render_click(view, "request_delete", %{"note_id" => unread.id})
    assert html =~ "That note is not read yet."
    assert Repo.reload!(unread).read_at == nil

    html = render_click(view, "request_delete", %{})
    assert html =~ "Could not prepare the note for deletion."

    html = render_click(view, "confirm_delete", %{"note_id" => unread.id})
    assert html =~ "That note is not read yet."

    html = render_click(view, "request_delete", %{"note_id" => foreign.id})
    assert html =~ "That note could not be found."

    html = render_click(view, "confirm_delete", %{"note_id" => foreign.id})
    assert html =~ "That note could not be found."
    assert Repo.reload!(foreign).read_at != nil

    html = render_click(view, "request_delete", %{"note_id" => "not-an-id"})
    assert html =~ "Could not prepare the note for deletion."

    html = render_click(view, "confirm_delete", %{})
    assert html =~ "Could not delete the note."

    html = render_click(view, "confirm_delete", %{"note_id" => "not-an-id"})
    assert html =~ "Could not delete the note."

    {:ok, tampered} = insert_note(user, "tampered old body", today)

    tampered
    |> Ecto.Changeset.change(
      read_at: ~U[2025-01-02 12:00:00Z],
      ciphertext: <<0>>
    )
    |> Repo.update!()

    {:ok, _tampered_view, tampered_html} = live(conn, "/old")
    assert tampered_html =~ "Old notes could not be loaded."

    Accounts.revoke_session(token)
    render_click(view, "confirm_delete", %{"note_id" => foreign.id})
    assert_redirect(view, "/login")
  end

  defp readable_date(date), do: "#{Calendar.strftime(date, "%B")} #{date.day}, #{date.year}"

  defp insert_note(user, body, check_back_date) do
    {:ok, encrypted} = Crypto.encrypt(body, user.id, check_back_date)

    %Note{}
    |> Note.create_changeset(
      Map.merge(encrypted, %{
        user_id: user.id,
        check_back_date: check_back_date,
        inserted_at: ~U[2024-01-01 00:00:00Z]
      })
    )
    |> Repo.insert()
  end
end
