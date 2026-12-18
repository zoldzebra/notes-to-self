defmodule NotesToSelfWeb.HomeLive do
  use NotesToSelfWeb, :live_view
  require Logger

  alias NotesToSelf.Notes
  alias NotesToSelf.Notes.Policy

  def mount(_params, _session, socket) do
    today = Date.utc_today()

    socket =
      socket
      |> assign_form(%{}, %{})
      |> assign(today_utc: today)
      |> refresh_due_notes(today)

    schedule_midnight_refresh()
    {:ok, socket}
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
         |> put_flash(:info, "Note saved for #{format_date(note.check_back_date)}.")
         |> assign_form(%{}, %{})
         |> refresh_due_notes(Date.utc_today())}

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

  def handle_event("mark_note_read", params, socket) when is_map(params) do
    case params do
      %{"note_id" => note_id} ->
        today = Date.utc_today()

        case Notes.mark_note_read(socket.assigns.current_user, note_id, today, DateTime.utc_now()) do
          {:ok, _note} ->
            {:noreply,
             socket
             |> put_flash(:info, "Note marked as read.")
             |> assign(today_utc: today)
             |> refresh_due_notes(today)}

          {:error, :not_due} ->
            {:noreply, put_flash(socket, :error, "That note is not due yet.")}

          {:error, :not_found} ->
            {:noreply, put_flash(socket, :error, "That note could not be found.")}

          {:error, _reason} ->
            Logger.error("Marking note read failed")
            {:noreply, put_flash(socket, :error, "Could not mark the note as read.")}
        end

      _ ->
        {:noreply, put_flash(socket, :error, "Could not mark the note as read.")}
    end
  end

  def handle_info(:utc_midnight, socket) do
    today = Date.utc_today()
    schedule_midnight_refresh()

    {:noreply,
     socket
     |> assign(today_utc: today)
     |> refresh_due_notes(today)}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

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
        format_date(date)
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

  defp format_created_at(%DateTime{} = datetime) do
    "#{format_date(datetime)} at #{Calendar.strftime(datetime, "%H:%M")} UTC"
  end

  defp format_date(date), do: "#{Calendar.strftime(date, "%B")} #{date.day}, #{date.year}"

  defp refresh_due_notes(socket, today) do
    case Notes.list_due_notes(socket.assigns.current_user, today) do
      {:ok, active_notes} ->
        assign(socket, active_notes: active_notes)

      {:error, _reason} ->
        Logger.error("Loading due notes failed")

        socket
        |> assign(active_notes: [])
        |> put_flash(:error, "Due notes could not be loaded.")
    end
  end

  defp schedule_midnight_refresh do
    now = DateTime.utc_now()
    tomorrow = Date.add(DateTime.to_date(now), 1)
    midnight = DateTime.new!(tomorrow, ~T[00:00:00], "Etc/UTC")
    delay = max(DateTime.diff(midnight, now, :millisecond), 0)
    Process.send_after(self(), :utc_midnight, delay)
  end

  def render(assigns) do
    ~H"""
    <main>
      <h1>Notes to self</h1>
      <p>Signed in as {@current_user.username}.</p>
      <p :if={Phoenix.Flash.get(@flash, :info)} role="status">{Phoenix.Flash.get(@flash, :info)}</p>
      <p :if={Phoenix.Flash.get(@flash, :error)} role="alert">{Phoenix.Flash.get(@flash, :error)}</p>
      <h2>Due notes</h2>
      <p :if={@active_notes == []} id="active-empty">No due unread notes.</p>
      <article :for={note <- @active_notes} id={"active-note-#{note.id}"} class="active-note">
        <p>{note.body}</p>
        <p>Created: {format_created_at(note.inserted_at)}</p>
        <p>Check-back date: {format_date(note.check_back_date)}</p>
        <button type="button" phx-click="mark_note_read" phx-value-note_id={note.id}>
          Mark as read
        </button>
      </article>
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
      <form action={~p"/logout"} method="post">
        <input type="hidden" name="_csrf_token" value={Plug.CSRFProtection.get_csrf_token()} />
        <input type="hidden" name="_method" value="delete" />
        <button type="submit">Sign out</button>
      </form>
    </main>
    """
  end
end
