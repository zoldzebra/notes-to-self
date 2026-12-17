defmodule NotesToSelf.AccountsTest do
  use NotesToSelf.DataCase, async: true

  alias NotesToSelf.Accounts
  alias NotesToSelf.Accounts.{User, UserToken}
  alias NotesToSelf.Repo

  @attrs %{username: "Test_User", password: "password123"}

  test "registers with a secure hash and authenticates case-insensitively" do
    assert {:ok, user} = Accounts.register_user(@attrs)
    assert user.username == "Test_User"
    assert user.password == nil
    assert user.password_hash != @attrs.password
    assert Argon2.verify_pass(@attrs.password, user.password_hash)
    assert {:ok, found} = Accounts.authenticate("test_user", @attrs.password)
    assert found.id == user.id
    assert {:error, :invalid_credentials} = Accounts.authenticate("test_user", "wrong")
    assert {:error, :invalid_credentials} = Accounts.authenticate("missing", "password")
    assert {:error, :invalid_credentials} = Accounts.authenticate(nil, nil)
    assert {:error, :invalid_credentials} = Accounts.authenticate("' OR true --", "password")
  end

  test "validates username and password constraints" do
    for attrs <- [
          %{username: "ab", password: "password"},
          %{username: "bad name", password: "password"},
          %{username: String.duplicate("a", 33), password: "password"},
          %{username: "valid", password: "1234567"},
          %{username: "valid", password: String.duplicate("a", 1025)},
          %{username: "", password: ""}
        ] do
      assert {:error, %Ecto.Changeset{valid?: false}} = Accounts.register_user(attrs)
    end

    assert {:ok, _} = Accounts.register_user(%{username: "valid", password: "12345678"})
    assert {:error, _} = Accounts.register_user(%{username: "unicode", password: "éééé"})
  end

  test "uniqueness is enforced case-insensitively" do
    assert {:ok, _} = Accounts.register_user(@attrs)

    assert {:error, changeset} =
             Accounts.register_user(%{username: "test_user", password: "password"})

    assert %{username: ["has already been taken"]} = errors_on(changeset)

    assert Repo.aggregate(
             from(u in User, where: fragment("lower(?)", u.username) == "test_user"),
             :count
           ) == 1
  end

  test "concurrent case variants cannot both register" do
    tasks =
      for username <- ["Race_User", "race_user"] do
        task =
          Task.async(fn ->
            receive do
              :start -> Accounts.register_user(%{username: username, password: "password"})
            end
          end)

        Ecto.Adapters.SQL.Sandbox.allow(Repo, self(), task.pid)
        task
      end

    Enum.each(tasks, &send(&1.pid, :start))
    results = Enum.map(tasks, &Task.await/1)
    assert Enum.count(results, &match?({:ok, _}, &1)) == 1
    assert Enum.count(results, &match?({:error, %Ecto.Changeset{}}, &1)) == 1
  end

  test "change registration validates without hashing" do
    changeset = Accounts.change_registration(@attrs)
    assert changeset.valid?
    refute Ecto.Changeset.get_change(changeset, :password_hash)
    refute Accounts.change_registration(%{username: "x", password: "short"}).valid?
  end

  test "sessions use hashed tokens, expire, and can be individually revoked" do
    assert {:ok, user} = Accounts.register_user(@attrs)
    assert {:ok, token} = Accounts.create_session(user)
    assert {:ok, other} = Accounts.create_session(user)
    stored = Repo.all(UserToken)
    refute Enum.any?(stored, &(&1.token_hash == token))
    assert Accounts.get_user_by_session(token).id == user.id
    assert Accounts.get_user_by_session(token, DateTime.add(DateTime.utc_now(), 31, :day)) == nil
    assert Accounts.get_user_by_session("bad!") == nil
    assert Accounts.get_user_by_session(nil) == nil
    assert Accounts.revoke_session("bad!") == {0, nil}
    assert Accounts.revoke_session(nil) == {0, nil}
    assert {1, _} = Accounts.revoke_session(token)
    assert Accounts.get_user_by_session(token) == nil
    assert Accounts.get_user_by_session(other).id == user.id
  end
end
