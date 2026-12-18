defmodule NotesToSelfWeb.HomeLive do
  use NotesToSelfWeb, :live_view
  require Logger

  alias NotesToSelf.Notes
  alias NotesToSelf.Notes.Policy

  def mount(_params, _session, socket) do
    {:ok, assign_form(socket, %{}, %{})}
  end

  def handle_event("validate_note", %{"note" => attrs}, socket) when is_map(attrs) do
    policy = Policy.get!()
    errors = validation_errors(attrs, policy)
    {:noreply, assign_form(socket, attrs, errors, policy)}
  end

  def handle_event("create_note", %{"note" => attrs}, socket) when is_map(attrs) do
    case Notes.create_note(socket.assigns.current_user, attrs) do
      {:ok, note} ->
        {:noreply,
         socket
         |> put_flash(:info, "Note saved for #{Date.to_iso8601(note.check_back_date)}.")
         |> assign_form(%{}, %{})}

      {:error, errors} when is_map(errors) and not is_struct(errors) ->
        {:noreply, assign_form(socket, attrs, errors)}

      {:error, _reason} ->
        Logger.error("Note creation failed")

        {:noreply,
         socket
         |> put_flash(:error, "Could not save your note. Please try again.")
         |> assign_form(attrs, %{})}
    end
  end

  def handle_event(event, _params, socket) when event in ["validate_note", "create_note"] do
    {:noreply,
     assign_form(socket, %{}, %{body: "Enter a note.", interval: "Choose an interval."})}
  end

  defp validation_errors(attrs, policy) do
    case Notes.validate(attrs, policy) do
      {:ok, _, _} -> %{}
      {:error, errors} -> errors
    end
  end

  defp assign_form(socket, attrs, errors, policy \\ Policy.get!()) do
    body = text_value(attrs["body"])
    interval = text_value(attrs["interval"])

    date =
      with {:ok, months} <- Policy.interval(interval, policy),
           {:ok, date} <- Notes.check_back_date(Date.utc_today(), months) do
        Date.to_iso8601(date)
      else
        :error ->
          nil

        {:error, _reason} ->
          Logger.error("Note check-back date calculation failed")
          "Unable to calculate date"
      end

    assign(socket,
      note_body: body,
      note_interval: interval,
      note_errors: errors,
      note_count: String.length(body),
      note_policy: policy,
      note_date: date
    )
  end

  defp text_value(value) when is_binary(value) do
    if String.valid?(value), do: value, else: ""
  end

  defp text_value(_value), do: ""

  def render(assigns) do
    ~H"""
    <main>
      <h1>Notes to self</h1>
      <p>Signed in as {@current_user.username}.</p>
      <p :if={Phoenix.Flash.get(@flash, :info)} role="status">{Phoenix.Flash.get(@flash, :info)}</p>
      <p :if={Phoenix.Flash.get(@flash, :error)} role="alert">{Phoenix.Flash.get(@flash, :error)}</p>
      <h2>Write a note</h2>
      <form id="note-form" phx-change="validate_note" phx-submit="create_note">
        <label for="note_body">Note</label>
        <textarea
          id="note_body"
          name="note[body]"
          rows="6"
          aria-describedby="note_count note_body_error"
          aria-invalid={Map.has_key?(@note_errors, :body)}
          required
        >{@note_body}</textarea>
        <p id="note_count" aria-live="polite">
          {@note_count} / {@note_policy.max_note_length} characters
        </p>
        <p id="note_body_error" class="error" aria-live="polite">
          {@note_errors[:body]}
        </p>
        <label for="note_interval">Check back after</label>
        <select
          id="note_interval"
          name="note[interval]"
          aria-describedby="note_interval_error note_date"
          aria-invalid={Map.has_key?(@note_errors, :interval)}
          required
        >
          <option value="">Choose an interval</option>
          <option :if={@note_policy.allow_today} value="0" selected={@note_interval == "0"}>
            Today (development only)
          </option>
          <option
            :for={months <- @note_policy.intervals}
            value={months}
            selected={@note_interval == Integer.to_string(months)}
          >
            {months} {if months == 1, do: "month", else: "months"}
          </option>
        </select>
        <p id="note_interval_error" class="error" aria-live="polite">
          {@note_errors[:interval]}
        </p>
        <p id="note_date" aria-live="polite">
          <span :if={@note_date}>Check-back date: {@note_date}</span>
        </p>
        <button type="submit" phx-disable-with="Saving...">Save note</button>
      </form>
      <p>Your notes will appear here.</p>
      <form action={~p"/logout"} method="post">
        <input type="hidden" name="_csrf_token" value={Plug.CSRFProtection.get_csrf_token()} />
        <input type="hidden" name="_method" value="delete" />
        <button type="submit">Sign out</button>
      </form>
    </main>
    """
  end
end
