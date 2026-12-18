defmodule NotesToSelf.Notes.Policy do
  @moduledoc "Runtime configuration and validation for note creation."

  def get! do
    policy = Application.fetch_env!(:notes_to_self, :note_policy)
    allow_today = Application.fetch_env!(:notes_to_self, :note_allow_today)

    with true <- Keyword.keyword?(policy),
         true <- is_boolean(allow_today),
         max when is_integer(max) and max > 0 <- policy[:max_note_length],
         intervals when is_list(intervals) and intervals != [] <-
           policy[:check_back_intervals_months],
         true <- Enum.all?(intervals, &(is_integer(&1) and &1 > 0)),
         true <- length(Enum.uniq(intervals)) == length(intervals) do
      %{max_note_length: max, intervals: intervals, allow_today: allow_today}
    else
      _ -> raise ArgumentError, "invalid note policy configuration"
    end
  end

  def interval(value, %{allow_today: true}) when value in [0, "0"], do: {:ok, 0}
  def interval(value, policy) when is_integer(value), do: allowed(value, policy)

  def interval(value, policy) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} when integer > 0 -> allowed(integer, policy)
      _ -> :error
    end
  end

  def interval(_value, _policy), do: :error

  defp allowed(value, policy) do
    if value in policy.intervals, do: {:ok, value}, else: :error
  end
end
