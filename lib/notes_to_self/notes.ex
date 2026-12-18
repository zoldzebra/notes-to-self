defmodule NotesToSelf.Notes do
  @moduledoc "Creation, policy, and lifecycle operations for private notes."
  import Ecto.Query

  alias NotesToSelf.Accounts.User
  alias NotesToSelf.Notes.{Crypto, Note, Policy}
  alias NotesToSelf.Repo

  def validate(attrs, policy \\ Policy.get!()) do
    body = Map.get(attrs, "body")
    interval = Policy.interval(Map.get(attrs, "interval"), policy)

    errors =
      cond do
        not is_binary(body) or not String.valid?(body) -> %{body: "Enter a note."}
        String.trim(body) == "" -> %{body: "Enter a note."}
        String.length(body) > policy.max_note_length -> %{body: "Note is too long."}
        true -> %{}
      end

    errors =
      if interval == :error, do: Map.put(errors, :interval, "Choose an interval."), else: errors

    if errors == %{} do
      {:ok, months} = interval
      {:ok, body, months}
    else
      {:error, errors}
    end
  end

  def create_note(user, attrs, now \\ DateTime.utc_now())

  def create_note(%User{id: id}, attrs, %DateTime{} = now)
      when is_integer(id) and is_map(attrs) do
    now = DateTime.shift_zone!(now, "Etc/UTC")

    with {:ok, body, months} <- validate(attrs),
         {:ok, date} <- check_back_date(DateTime.to_date(now), months),
         {:ok, encrypted} <- Crypto.encrypt(body, id, date) do
      %Note{}
      |> Note.create_changeset(
        Map.merge(encrypted, %{
          user_id: id,
          check_back_date: date,
          inserted_at: DateTime.truncate(now, :second)
        })
      )
      |> Repo.insert()
    end
  end

  def create_note(_user, _attrs, _now), do: {:error, :unauthorized}

  def list_due_notes(%User{id: id}, %Date{} = today) when is_integer(id) do
    notes =
      from(note in Note,
        where:
          note.user_id == ^id and
            is_nil(note.read_at) and
            note.check_back_date <= ^today,
        order_by: [asc: note.check_back_date, asc: note.inserted_at, asc: note.id],
        select: note
      )
      |> Repo.all()

    Enum.reduce_while(notes, {:ok, []}, fn note, {:ok, active_notes} ->
      with {:ok, body} <- decrypt_authorized_note(note, id, today) do
        active_note = %{
          id: note.id,
          body: body,
          check_back_date: note.check_back_date,
          inserted_at: note.inserted_at
        }

        {:cont, {:ok, [active_note | active_notes]}}
      else
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, active_notes} -> {:ok, Enum.reverse(active_notes)}
      {:error, reason} -> {:error, reason}
    end
  end

  def list_due_notes(%User{id: id}, nil) when is_integer(id),
    do: list_due_notes(%User{id: id}, Date.utc_today())

  def list_due_notes(%User{}, _today), do: {:error, :invalid_date}
  def list_due_notes(_user, _today), do: {:error, :unauthorized}
  def list_due_notes(%User{} = user), do: list_due_notes(user, Date.utc_today())

  def mark_note_read(user, note_id)

  def mark_note_read(%User{} = user, note_id),
    do: mark_note_read(user, note_id, Date.utc_today(), DateTime.utc_now())

  def mark_note_read(%User{id: id}, note_id, %Date{} = today, %DateTime{} = now)
      when is_integer(id) do
    with {:ok, normalized_id} <- normalize_note_id(note_id),
         true <- id > 0 do
      now = now |> DateTime.shift_zone!("Etc/UTC") |> DateTime.truncate(:second)

      case Repo.transaction(fn ->
             note =
               from(note in Note,
                 where: note.user_id == ^id and note.id == ^normalized_id,
                 lock: "FOR UPDATE"
               )
               |> Repo.one()

             cond do
               is_nil(note) ->
                 Repo.rollback(:not_found)

               not is_nil(note.read_at) ->
                 note

               Date.compare(note.check_back_date, today) == :gt ->
                 Repo.rollback(:not_due)

               true ->
                 note
                 |> Ecto.Changeset.change(read_at: now)
                 |> Repo.update!()
             end
           end) do
        {:ok, note} -> {:ok, note}
        {:error, reason} -> {:error, reason}
      end
    else
      false -> {:error, :unauthorized}
      :error -> {:error, :invalid_note_id}
    end
  end

  def mark_note_read(_user, _note_id, _today, _now), do: {:error, :unauthorized}

  def list_old_notes(%User{id: id}) when is_integer(id) do
    notes =
      from(note in Note,
        where: note.user_id == ^id and not is_nil(note.read_at),
        order_by: [
          desc: note.read_at,
          asc: note.check_back_date,
          asc: note.inserted_at,
          asc: note.id
        ],
        select: note
      )
      |> Repo.all()

    Enum.reduce_while(notes, {:ok, []}, fn note, {:ok, old_notes} ->
      with {:ok, body} <- decrypt_authorized_read_note(note, id) do
        old_note = %{
          id: note.id,
          body: body,
          check_back_date: note.check_back_date,
          read_at: note.read_at,
          inserted_at: note.inserted_at
        }

        {:cont, {:ok, [old_note | old_notes]}}
      else
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, old_notes} -> {:ok, Enum.reverse(old_notes)}
      {:error, reason} -> {:error, reason}
    end
  end

  def list_old_notes(_user), do: {:error, :unauthorized}

  def authorize_read_note(%User{id: id}, note_id)
      when is_integer(id) do
    with {:ok, normalized_id} <- normalize_note_id(note_id),
         true <- id > 0 do
      note =
        from(note in Note,
          where: note.user_id == ^id and note.id == ^normalized_id
        )
        |> Repo.one()

      cond do
        is_nil(note) -> {:error, :not_found}
        is_nil(note.read_at) -> {:error, :not_read}
        true -> {:ok, %{id: note.id, read_at: note.read_at}}
      end
    else
      false -> {:error, :unauthorized}
      :error -> {:error, :invalid_note_id}
    end
  end

  def authorize_read_note(_user, _note_id), do: {:error, :unauthorized}

  def delete_read_note(%User{id: id}, note_id) when is_integer(id) do
    with {:ok, normalized_id} <- normalize_note_id(note_id),
         true <- id > 0 do
      case Repo.transaction(fn ->
             note =
               from(note in Note,
                 where: note.user_id == ^id and note.id == ^normalized_id,
                 lock: "FOR UPDATE"
               )
               |> Repo.one()

             cond do
               is_nil(note) ->
                 Repo.rollback(:not_found)

               is_nil(note.read_at) ->
                 Repo.rollback(:not_read)

               true ->
                 deleted = Repo.delete!(note)
                 %{id: deleted.id, read_at: deleted.read_at}
             end
           end) do
        {:ok, deleted} -> {:ok, deleted}
        {:error, reason} -> {:error, reason}
      end
    else
      false -> {:error, :unauthorized}
      :error -> {:error, :invalid_note_id}
    end
  end

  def delete_read_note(_user, _note_id), do: {:error, :unauthorized}

  defp decrypt_authorized_note(note, user_id, today) do
    if not is_nil(note.read_at) or Date.compare(note.check_back_date, today) == :gt do
      {:error, :not_authorized}
    else
      Crypto.decrypt(%{
        ciphertext: note.ciphertext,
        nonce: note.nonce,
        tag: note.tag,
        key_version: note.key_version,
        user_id: user_id,
        check_back_date: note.check_back_date
      })
    end
  end

  defp decrypt_authorized_read_note(note, user_id) do
    if is_nil(note.read_at) do
      {:error, :not_authorized}
    else
      Crypto.decrypt(%{
        ciphertext: note.ciphertext,
        nonce: note.nonce,
        tag: note.tag,
        key_version: note.key_version,
        user_id: user_id,
        check_back_date: note.check_back_date
      })
    end
  end

  defp normalize_note_id(id) when is_integer(id) and id > 0, do: {:ok, id}

  defp normalize_note_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {parsed, ""} when parsed > 0 -> {:ok, parsed}
      _ -> :error
    end
  end

  defp normalize_note_id(_id), do: :error

  def check_back_date(%Date{} = date, 0), do: {:ok, date}

  def check_back_date(%Date{} = date, months) when is_integer(months) and months > 0 do
    total = date.year * 12 + date.month - 1 + months
    year = div(total, 12)
    month = rem(total, 12) + 1

    if year in 1..9999 do
      first = Date.new!(year, month, 1)
      {:ok, Date.new!(year, month, min(date.day, Date.days_in_month(first)))}
    else
      {:error, :date_out_of_range}
    end
  end
end
