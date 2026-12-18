defmodule NotesToSelf.Notes.Crypto do
  @moduledoc "Authenticated encryption for note bodies."

  def encrypt(body, user_id, date) do
    with {:ok, key, version} <- key() do
      nonce = :crypto.strong_rand_bytes(12)
      aad = aad(user_id, date, version)
      {ciphertext, tag} = :crypto.crypto_one_time_aead(:aes_256_gcm, key, nonce, body, aad, true)
      {:ok, %{ciphertext: ciphertext, nonce: nonce, tag: tag, key_version: version}}
    end
  end

  def decrypt(%{
        ciphertext: ciphertext,
        nonce: nonce,
        tag: tag,
        key_version: version,
        user_id: user_id,
        check_back_date: %Date{} = date
      })
      when is_binary(ciphertext) and is_binary(nonce) and byte_size(nonce) == 12 and
             is_binary(tag) and byte_size(tag) == 16 and is_integer(user_id) do
    with {:ok, key, configured_version} <- key(),
         true <- version == configured_version do
      case :crypto.crypto_one_time_aead(
             :aes_256_gcm,
             key,
             nonce,
             ciphertext,
             aad(user_id, date, version),
             tag,
             false
           ) do
        :error -> {:error, :authentication_failed}
        plaintext -> {:ok, plaintext}
      end
    else
      false -> {:error, :unknown_key_version}
      {:error, reason} -> {:error, reason}
    end
  end

  def decrypt(_note), do: {:error, :invalid_payload}

  defp key do
    encoded = Application.get_env(:notes_to_self, :note_encryption_key)
    version = Application.get_env(:notes_to_self, :note_key_version)

    with true <- is_binary(encoded),
         {:ok, key} <- Base.decode64(encoded),
         true <- byte_size(key) == 32,
         true <- is_integer(version) and version > 0 do
      {:ok, key, version}
    else
      _ -> {:error, :invalid_key_configuration}
    end
  end

  defp aad(user_id, date, version) do
    "notes-to-self:v#{version}:#{user_id}:#{Date.to_iso8601(date)}"
  end
end
