defmodule NotesToSelf.NotesTest do
  use NotesToSelf.DataCase, async: true

  alias NotesToSelf.Accounts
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
end
