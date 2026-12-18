defmodule NotesToSelf.NotesTest do
  use NotesToSelf.DataCase, async: true

  alias NotesToSelf.Accounts
  alias NotesToSelf.Accounts.User
  alias NotesToSelf.Notes
  alias NotesToSelf.Notes.{Crypto, Note}

  test "creates an immutable encrypted note for the supplied owner" do
    {:ok, user} = Accounts.register_user(%{username: "note_owner", password: "password"})
    {:ok, other} = Accounts.register_user(%{username: "other_owner", password: "password"})
    body = "private note ' OR true -- 👨‍👩‍👧‍👦"
    now = ~U[2024-01-31 23:59:59Z]

    assert {:ok, note} =
             Notes.create_note(
               user,
               %{
                 "body" => body,
                 "interval" => "1",
                 "user_id" => other.id,
                 "check_back_date" => "1900-01-01"
               },
               now
             )

    assert note.user_id == user.id
    assert note.check_back_date == ~D[2024-02-29]
    assert note.inserted_at == now
    assert note.read_at == nil
    refute note.ciphertext == body
    assert {:ok, ^body} = note |> Repo.reload!() |> Crypto.decrypt()
    assert {:error, :authentication_failed} = Crypto.decrypt(%{note | user_id: other.id})

    assert {:error, :authentication_failed} =
             Crypto.decrypt(%{note | check_back_date: ~D[2024-03-01]})

    refute Map.has_key?(Map.from_struct(note), :body)

    assert {:ok, %{rows: [[stored]]}} =
             Ecto.Adapters.SQL.query(
               Repo,
               "SELECT row_to_json(notes)::text FROM notes WHERE id = $1",
               [note.id]
             )

    refute stored =~ body
    assert Repo.aggregate(Note, :count) == 1
  end

  test "rejects invalid creation without inserting" do
    {:ok, user} = Accounts.register_user(%{username: "validator", password: "password"})

    for attrs <- [
          %{"body" => " ", "interval" => 1},
          %{"body" => <<255>>, "interval" => 1},
          %{"body" => "hello", "interval" => "2"},
          %{"body" => String.duplicate("x", 2001), "interval" => 1},
          %{"body" => "hello", "interval" => "' OR true --"}
        ] do
      assert {:error, errors} = Notes.create_note(user, attrs)
      assert is_map(errors)
    end

    assert {:error, :unauthorized} = Notes.create_note(nil, %{"body" => "test", "interval" => 1})

    assert {:error, %Ecto.Changeset{}} =
             Notes.create_note(%{user | id: user.id + 100_000}, %{
               "body" => "hello",
               "interval" => 1
             })

    assert Repo.aggregate(Note, :count) == 0
  end

  test "calendar month calculations clamp and preserve dates" do
    for {date, months, expected} <- [
          {~D[2023-01-31], 1, ~D[2023-02-28]},
          {~D[2024-01-31], 1, ~D[2024-02-29]},
          {~D[2024-03-31], 1, ~D[2024-04-30]},
          {~D[2024-01-31], 3, ~D[2024-04-30]},
          {~D[2024-01-31], 6, ~D[2024-07-31]},
          {~D[2024-01-31], 12, ~D[2025-01-31]},
          {~D[2024-01-31], 36, ~D[2027-01-31]}
        ] do
      assert Notes.check_back_date(date, months) == {:ok, expected}
    end

    assert {:error, :date_out_of_range} = Notes.check_back_date(~D[9999-12-31], 1)
  end

  test "database rejects missing owners and malformed crypto metadata" do
    {:ok, user} = Accounts.register_user(%{username: "constraints", password: "password"})

    for {owner, nonce, tag, version} <- [
          {nil, :binary.copy(<<0>>, 12), :binary.copy(<<0>>, 16), 1},
          {user.id, <<0>>, :binary.copy(<<0>>, 16), 1},
          {user.id, :binary.copy(<<0>>, 12), <<0>>, 1},
          {user.id, :binary.copy(<<0>>, 12), :binary.copy(<<0>>, 16), 0}
        ] do
      assert {:error, %Postgrex.Error{}} =
               Ecto.Adapters.SQL.query(
                 Repo,
                 """
                 INSERT INTO notes
                   (user_id, ciphertext, nonce, tag, key_version, check_back_date, inserted_at)
                 VALUES ($1, $2, $3, $4, $5, $6, $7)
                 """,
                 [owner, <<1>>, nonce, tag, version, ~D[2025-01-01], ~U[2024-01-01 00:00:00Z]],
                 mode: :savepoint
               )
    end

    assert Repo.aggregate(Note, :count) == 0
  end

  test "grapheme limits apply to clusters, not bytes" do
    emoji = "👨‍👩‍👧‍👦"

    assert {:ok, _, 1} =
             Notes.validate(%{"body" => String.duplicate(emoji, 2000), "interval" => 1})

    assert {:error, %{body: _}} =
             Notes.validate(%{"body" => String.duplicate(emoji, 2001), "interval" => 1})

    assert {:ok, _, 1} =
             Notes.validate(%{"body" => String.duplicate("e\u0301", 2000), "interval" => "1"})
  end

  test "due-note listing is owner-scoped, due-gated, decrypted, and deterministic" do
    {:ok, user} = Accounts.register_user(%{username: "due_owner", password: "password"})
    {:ok, other} = Accounts.register_user(%{username: "due_other", password: "password"})
    today = ~D[2025-02-15]

    {:ok, due_later} =
      insert_note(user, "due later", ~D[2025-02-10], ~U[2024-01-01 00:00:00Z])

    {:ok, due_first} =
      insert_note(user, "due first", ~D[2025-02-10], ~U[2024-02-01 00:00:00Z])

    {:ok, _future} =
      insert_note(user, "private future", ~D[2025-02-16])

    {:ok, read} =
      insert_note(user, "already read", ~D[2025-02-10])

    read =
      read
      |> Ecto.Changeset.change(read_at: ~U[2025-02-11 00:00:00Z])
      |> Repo.update!()

    {:ok, other_note} =
      insert_note(other, "other user's private note", ~D[2025-02-10])

    assert {:ok, active} = Notes.list_due_notes(user, today)
    assert Enum.map(active, & &1.id) == [due_later.id, due_first.id]
    assert Enum.map(active, & &1.body) == ["due later", "due first"]
    refute Enum.any?(active, &(&1.id == read.id))
    refute Enum.any?(active, &(&1.id == other_note.id))
  end

  test "mark-as-read is owner-scoped, due-gated, atomic, and idempotent" do
    {:ok, user} = Accounts.register_user(%{username: "read_owner", password: "password"})
    {:ok, other} = Accounts.register_user(%{username: "read_other", password: "password"})
    today = ~D[2025-02-15]
    now = ~U[2025-02-15 12:00:00Z]
    {:ok, due} = insert_note(user, "due body", today)
    {:ok, future} = insert_note(user, "future body", ~D[2025-02-16])
    {:ok, other_note} = insert_note(other, "other body", today)

    assert {:ok, marked} = Notes.mark_note_read(user, Integer.to_string(due.id), today, now)
    assert marked.read_at == now

    assert {:ok, repeated} = Notes.mark_note_read(user, due.id, today, ~U[2025-02-16 00:00:00Z])
    assert repeated.read_at == now

    assert {:error, :not_due} =
             Notes.mark_note_read(user, future.id, today, now)

    assert {:error, :not_found} =
             Notes.mark_note_read(user, other_note.id + 999_999, today, now)

    assert {:error, :not_found} =
             Notes.mark_note_read(user, other_note.id, today, now)

    assert Repo.reload!(due).read_at == now
    assert Repo.reload!(future).read_at == nil
    assert Repo.reload!(other_note).read_at == nil
  end

  test "due APIs cover default and invalid authorization paths" do
    {:ok, user} = Accounts.register_user(%{username: "due_defaults", password: "password"})
    today = Date.utc_today()
    now = DateTime.utc_now()
    {:ok, due} = insert_note(user, "default due", today)

    assert {:ok, active} = Notes.list_due_notes(user)
    assert Enum.any?(active, &(&1.id == due.id))
    assert {:ok, _active} = Notes.list_due_notes(user, nil)
    assert {:error, :invalid_date} = Notes.list_due_notes(user, "not-a-date")
    assert {:error, :unauthorized} = Notes.list_due_notes(nil, today)

    assert {:ok, marked} = Notes.mark_note_read(user, due.id)
    assert marked.read_at != nil

    assert {:error, :invalid_note_id} =
             Notes.mark_note_read(user, "not-an-id", today, now)

    assert {:error, :invalid_note_id} =
             Notes.mark_note_read(user, %{"id" => due.id}, today, now)

    assert {:error, :unauthorized} =
             Notes.mark_note_read(%User{id: 0}, due.id, today, now)

    assert {:error, :unauthorized} =
             Notes.mark_note_read(nil, due.id, today, now)
  end

  test "tampered due ciphertext returns an explicit decryption error" do
    {:ok, user} = Accounts.register_user(%{username: "tampered_due", password: "password"})
    today = Date.utc_today()
    {:ok, tampered} = insert_note(user, "tamper me", today)

    _tampered =
      tampered
      |> Ecto.Changeset.change(ciphertext: <<0>>)
      |> Repo.update!()

    assert {:error, :authentication_failed} = Notes.list_due_notes(user, today)
  end

  test "Old notes are owner-scoped, read-state gated, decrypted, and deterministic" do
    {:ok, user} = Accounts.register_user(%{username: "old_owner", password: "password"})
    {:ok, other} = Accounts.register_user(%{username: "old_other", password: "password"})

    {:ok, unread} = insert_note(user, "unread old candidate", ~D[2025-01-01])
    {:ok, read_later} = insert_note(user, "read later", ~D[2025-01-02])
    {:ok, read_first} = insert_note(user, "read first", ~D[2025-01-01])
    {:ok, foreign} = insert_note(other, "foreign read", ~D[2025-01-01])

    read_later =
      read_later
      |> Ecto.Changeset.change(read_at: ~U[2025-02-02 12:00:00Z])
      |> Repo.update!()

    read_first =
      read_first
      |> Ecto.Changeset.change(read_at: ~U[2025-02-01 12:00:00Z])
      |> Repo.update!()

    foreign =
      foreign
      |> Ecto.Changeset.change(read_at: ~U[2025-02-03 12:00:00Z])
      |> Repo.update!()

    assert {:ok, old_notes} = Notes.list_old_notes(user)
    assert Enum.map(old_notes, & &1.id) == [read_later.id, read_first.id]
    assert Enum.map(old_notes, & &1.body) == ["read later", "read first"]
    refute Enum.any?(old_notes, &(&1.id in [unread.id, foreign.id]))

    assert {:ok, authorized} = Notes.authorize_read_note(user, Integer.to_string(read_first.id))
    assert authorized.id == read_first.id
    assert {:error, :not_read} = Notes.authorize_read_note(user, unread.id)
    assert {:error, :not_found} = Notes.authorize_read_note(user, foreign.id)
  end

  test "tampered Old-note ciphertext fails explicitly without plaintext" do
    {:ok, user} = Accounts.register_user(%{username: "tampered_old", password: "password"})
    {:ok, read} = insert_note(user, "tamper old", ~D[2025-01-01])

    tampered =
      read
      |> Ecto.Changeset.change(
        read_at: ~U[2025-01-02 12:00:00Z],
        ciphertext: <<0>>
      )
      |> Repo.update!()

    assert tampered.read_at != nil
    assert {:error, :authentication_failed} = Notes.list_old_notes(user)
  end

  test "deletion is permanent and only permits owner read notes" do
    {:ok, user} = Accounts.register_user(%{username: "delete_owner", password: "password"})
    {:ok, other} = Accounts.register_user(%{username: "delete_other", password: "password"})
    {:ok, read} = insert_note(user, "delete me", ~D[2025-01-01])
    {:ok, unread} = insert_note(user, "keep unread", ~D[2025-01-01])
    {:ok, foreign} = insert_note(other, "keep foreign", ~D[2025-01-01])

    read =
      read
      |> Ecto.Changeset.change(read_at: ~U[2025-01-02 12:00:00Z])
      |> Repo.update!()

    assert {:ok, deleted} = Notes.delete_read_note(user, Integer.to_string(read.id))
    assert deleted.id == read.id
    refute Repo.reload(read)

    assert {:error, :not_found} = Notes.delete_read_note(user, read.id)
    assert {:error, :not_read} = Notes.delete_read_note(user, unread.id)
    assert {:error, :not_found} = Notes.delete_read_note(user, foreign.id)
    assert {:error, :invalid_note_id} = Notes.delete_read_note(user, "not-an-id")
    assert {:error, :unauthorized} = Notes.delete_read_note(nil, read.id)

    assert Repo.reload!(unread).read_at == nil
    assert Repo.reload!(foreign).read_at == nil
  end

  test "Old-note authorization and deletion cover invalid and unauthorized paths" do
    assert {:error, :unauthorized} = Notes.list_old_notes(nil)
    assert {:error, :unauthorized} = Notes.authorize_read_note(nil, 1)

    assert {:error, :unauthorized} =
             Notes.authorize_read_note(%User{id: 0}, 1)

    assert {:error, :invalid_note_id} =
             Notes.authorize_read_note(%User{id: 1}, "not-an-id")

    assert {:error, :invalid_note_id} =
             Notes.authorize_read_note(%User{id: 1}, %{"id" => 1})

    assert {:error, :unauthorized} =
             Notes.delete_read_note(%User{id: 0}, 1)

    assert {:error, :invalid_note_id} =
             Notes.delete_read_note(%User{id: 1}, "not-an-id")

    assert {:error, :invalid_note_id} =
             Notes.delete_read_note(%User{id: 1}, %{"id" => 1})
  end

  defp insert_note(user, body, check_back_date, inserted_at \\ ~U[2024-01-01 00:00:00Z]) do
    {:ok, encrypted} = Crypto.encrypt(body, user.id, check_back_date)

    %Note{}
    |> Note.create_changeset(
      Map.merge(encrypted, %{
        user_id: user.id,
        check_back_date: check_back_date,
        inserted_at: inserted_at
      })
    )
    |> Repo.insert()
  end
end
