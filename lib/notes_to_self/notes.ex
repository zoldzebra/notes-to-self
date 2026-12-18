defmodule NotesToSelf.Notes do
  @moduledoc "Creation and policy for private notes."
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
