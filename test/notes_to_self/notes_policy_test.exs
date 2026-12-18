defmodule NotesToSelf.NotesPolicyTest do
  use NotesToSelf.DataCase, async: false

  alias NotesToSelf.Accounts
  alias NotesToSelf.Notes
  alias NotesToSelf.Notes.Note
  alias NotesToSelf.Notes.Policy

  setup do
    original = Application.fetch_env!(:notes_to_self, :note_policy)
    allow_today = Application.fetch_env!(:notes_to_self, :note_allow_today)

    on_exit(fn ->
      Application.put_env(:notes_to_self, :note_policy, original)
      Application.put_env(:notes_to_self, :note_allow_today, allow_today)
    end)
  end

  test "policy overrides drive validation and retain configured dates" do
    assert %{max_note_length: 2000, intervals: [1, 3, 6, 12, 36]} = Policy.get!()

    Application.put_env(:notes_to_self, :note_policy,
      max_note_length: 2,
      check_back_intervals_months: [2, 4]
    )

    assert %{max_note_length: 2, intervals: [2, 4]} = policy = Policy.get!()
    assert {:ok, "ab", 2} = Notes.validate(%{"body" => "ab", "interval" => "2"}, policy)

    assert {:error, %{body: _, interval: _}} =
             Notes.validate(%{"body" => "abc", "interval" => "1"})

    assert :error = Policy.interval(nil, policy)
    assert :error = Policy.interval("2 months", policy)
  end

  test "invalid policy fails explicitly" do
    for policy <- [
          [],
          [max_note_length: 0, check_back_intervals_months: [1]],
          [max_note_length: "2", check_back_intervals_months: [1]],
          [max_note_length: 2, check_back_intervals_months: []],
          [max_note_length: 2, check_back_intervals_months: [1, 1]],
          [max_note_length: 2, check_back_intervals_months: [1, -2]],
          [max_note_length: 2, check_back_intervals_months: ["1"]]
        ] do
      Application.put_env(:notes_to_self, :note_policy, policy)
      assert_raise ArgumentError, "invalid note policy configuration", fn -> Policy.get!() end
    end
  end

  test "today is enabled in development configuration only" do
    for {env, expected} <- [dev: true, test: false, prod: false] do
      config = Config.Reader.read!("config/config.exs", env: env)
      assert config[:notes_to_self][:note_allow_today] == expected
    end

    assert %{allow_today: false} = Policy.get!()
    assert :error = Policy.interval("0", Policy.get!())

    Application.put_env(:notes_to_self, :note_allow_today, true)
    assert %{allow_today: true} = policy = Policy.get!()
    assert {:ok, 0} = Policy.interval("0", policy)
    assert {:ok, 0} = Policy.interval(0, policy)
    assert :error = Policy.interval("-0", policy)
    assert :error = Policy.interval("00", policy)

    Application.put_env(:notes_to_self, :note_allow_today, "true")
    assert_raise ArgumentError, "invalid note policy configuration", fn -> Policy.get!() end
  end

  test "today creation requires the flag and persists the current UTC date" do
    {:ok, user} = Accounts.register_user(%{username: "today_owner", password: "password"})
    attrs = %{"body" => "today", "interval" => "0"}
    now = ~U[2024-12-31 23:59:59Z]
    assert {:error, %{interval: _}} = Notes.create_note(user, attrs, now)
    assert Repo.aggregate(Note, :count) == 0

    Application.put_env(:notes_to_self, :note_allow_today, true)
    assert {:ok, note} = Notes.create_note(user, attrs, now)
    assert note.user_id == user.id
    assert note.check_back_date == ~D[2024-12-31]
    assert note.ciphertext != attrs["body"]
    assert {:ok, "today"} = Notes.Crypto.decrypt(note)
  end

  test "changing configured intervals does not reschedule an existing note" do
    {:ok, user} = Accounts.register_user(%{username: "policy_owner", password: "password"})

    assert {:ok, note} =
             Notes.create_note(
               user,
               %{"body" => "saved", "interval" => "1"},
               ~U[2024-01-31 00:00:00Z]
             )

    Application.put_env(:notes_to_self, :note_policy,
      max_note_length: 2,
      check_back_intervals_months: [2]
    )

    assert Repo.get!(Note, note.id).check_back_date == ~D[2024-02-29]
    assert {:error, %{interval: _}} = Notes.validate(%{"body" => "ok", "interval" => "1"})
  end
end
