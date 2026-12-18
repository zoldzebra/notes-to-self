defmodule NotesToSelf.NotesCryptoTest do
  use ExUnit.Case, async: false

  alias NotesToSelf.Notes.Crypto

  setup do
    key = Application.fetch_env!(:notes_to_self, :note_encryption_key)
    version = Application.fetch_env!(:notes_to_self, :note_key_version)

    on_exit(fn ->
      Application.put_env(:notes_to_self, :note_encryption_key, key)
      Application.put_env(:notes_to_self, :note_key_version, version)
    end)
  end

  test "encryption uses fresh nonces and detects tampered data and metadata" do
    body = "private"
    {:ok, first} = Crypto.encrypt(body, 42, ~D[2025-01-01])
    {:ok, second} = Crypto.encrypt(body, 42, ~D[2025-01-01])
    refute first.nonce == second.nonce
    refute first.ciphertext == second.ciphertext
    payload = Map.merge(first, %{user_id: 42, check_back_date: ~D[2025-01-01]})
    assert Crypto.decrypt(payload) == {:ok, body}
    assert Crypto.decrypt(%{payload | ciphertext: <<0>>}) == {:error, :authentication_failed}

    assert Crypto.decrypt(%{payload | tag: :binary.copy(<<0>>, 16)}) ==
             {:error, :authentication_failed}

    assert Crypto.decrypt(%{payload | key_version: 99}) == {:error, :unknown_key_version}
    assert Crypto.decrypt(%{payload | nonce: <<0>>}) == {:error, :invalid_payload}
    assert Crypto.decrypt(%{}) == {:error, :invalid_payload}

    Application.put_env(
      :notes_to_self,
      :note_encryption_key,
      Base.encode64(:binary.copy(<<1>>, 32))
    )

    assert Crypto.decrypt(payload) == {:error, :authentication_failed}

    Application.put_env(
      :notes_to_self,
      :note_encryption_key,
      Base.encode64(:binary.copy(<<0>>, 32))
    )

    assert Crypto.decrypt(payload) == {:ok, body}
  end

  test "missing and invalid keys and versions fail without exposing their values" do
    for key <- [nil, "invalid!", Base.encode64("short")] do
      Application.put_env(:notes_to_self, :note_encryption_key, key)
      assert Crypto.encrypt("body", 42, ~D[2025-01-01]) == {:error, :invalid_key_configuration}
    end

    Application.put_env(
      :notes_to_self,
      :note_encryption_key,
      Base.encode64(:binary.copy(<<0>>, 32))
    )

    {:ok, encrypted} = Crypto.encrypt("body", 42, ~D[2025-01-01])
    payload = Map.merge(encrypted, %{user_id: 42, check_back_date: ~D[2025-01-01]})
    Application.put_env(:notes_to_self, :note_key_version, 0)
    assert Crypto.decrypt(payload) == {:error, :invalid_key_configuration}
  end

  test "development uses its default key unless an environment override is provided" do
    previous = System.get_env("NOTES_ENCRYPTION_KEY")

    on_exit(fn ->
      if previous do
        System.put_env("NOTES_ENCRYPTION_KEY", previous)
      else
        System.delete_env("NOTES_ENCRYPTION_KEY")
      end
    end)

    System.delete_env("NOTES_ENCRYPTION_KEY")
    dev_config = Config.Reader.read!("config/config.exs", env: :dev)
    runtime_config = Config.Reader.read!("config/runtime.exs", env: :dev)
    dev_key = dev_config[:notes_to_self][:note_encryption_key]
    refute Keyword.has_key?(runtime_config[:notes_to_self], :note_encryption_key)

    assert_raise RuntimeError, ~r/NOTES_ENCRYPTION_KEY/, fn ->
      Config.Reader.read!("config/runtime.exs", env: :prod)
    end

    Application.put_env(:notes_to_self, :note_encryption_key, dev_key)
    assert {:ok, encrypted} = Crypto.encrypt("development", 42, ~D[2025-01-01])
    payload = Map.merge(encrypted, %{user_id: 42, check_back_date: ~D[2025-01-01]})
    assert {:ok, "development"} = Crypto.decrypt(payload)

    override = Base.encode64(:binary.copy(<<2>>, 32))
    System.put_env("NOTES_ENCRYPTION_KEY", override)
    runtime_config = Config.Reader.read!("config/runtime.exs", env: :dev)
    assert runtime_config[:notes_to_self][:note_encryption_key] == override
  end
end
