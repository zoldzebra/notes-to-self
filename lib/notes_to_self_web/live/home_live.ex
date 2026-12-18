defmodule NotesToSelfWeb.HomeLive do
  use NotesToSelfWeb, :live_view
  require Logger

  alias NotesToSelf.Notes
  alias NotesToSelf.Notes.Policy

  def mount(_params, _session, socket) do
    today = Date.utc_today()

    socket =
      case socket.assigns.live_action do
        :old ->
          socket
          |> assign(old_notes: [], delete_confirm_id: nil)
          |> refresh_old_notes()

        _ ->
          socket
          |> assign_form(%{}, %{})
          |> assign(today_utc: today)
          |> refresh_due_notes(today)
      end

    if socket.assigns.live_action == :index, do: schedule_midnight_refresh()
    {:ok, socket}
  end

  def handle_params(_params, _uri, socket) do
    {:noreply, assign(socket, delete_confirm_id: nil)}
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

  def handle_event("request_delete", %{"note_id" => note_id}, socket) do
    case Notes.authorize_read_note(socket.assigns.current_user, note_id) do
      {:ok, _note} ->
        {:noreply, assign(socket, delete_confirm_id: normalize_confirm_id(note_id))}

      {:error, :not_read} ->
        {:noreply, put_flash(socket, :error, "That note is not read yet.")}

      {:error, :not_found} ->
        {:noreply, put_flash(socket, :error, "That note could not be found.")}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Could not prepare the note for deletion.")}
    end
  end

  def handle_event("request_delete", _params, socket) do
    {:noreply, put_flash(socket, :error, "Could not prepare the note for deletion.")}
  end

  def handle_event("confirm_delete", %{"note_id" => note_id}, socket) do
    case Notes.delete_read_note(socket.assigns.current_user, note_id) do
      {:ok, _deleted} ->
        {:noreply,
         socket
         |> assign(delete_confirm_id: nil)
         |> refresh_old_notes()
         |> put_flash(:info, "Note permanently deleted.")}

      {:error, :not_read} ->
        {:noreply,
         socket
         |> assign(delete_confirm_id: nil)
         |> put_flash(:error, "That note is not read yet.")}

      {:error, :not_found} ->
        {:noreply,
         socket
         |> assign(delete_confirm_id: nil)
         |> put_flash(:error, "That note could not be found.")}

      {:error, _reason} ->
        Logger.error("Deleting old note failed")

        {:noreply,
         socket
         |> assign(delete_confirm_id: nil)
         |> put_flash(:error, "Could not delete the note.")}
    end
  end

  def handle_event("confirm_delete", _params, socket) do
    {:noreply, put_flash(socket, :error, "Could not delete the note.")}
  end

  def handle_event("cancel_delete", _params, socket) do
    {:noreply, assign(socket, delete_confirm_id: nil)}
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

  defp format_read_at(%DateTime{} = datetime) do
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

  defp refresh_old_notes(socket) do
    case Notes.list_old_notes(socket.assigns.current_user) do
      {:ok, old_notes} ->
        assign(socket, old_notes: old_notes)

      {:error, _reason} ->
        Logger.error("Loading old notes failed")

        socket
        |> assign(old_notes: [])
        |> put_flash(:error, "Old notes could not be loaded.")
    end
  end

  defp normalize_confirm_id(note_id) when is_integer(note_id), do: note_id

  defp normalize_confirm_id(note_id) when is_binary(note_id) do
    {parsed, ""} = Integer.parse(note_id)
    parsed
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
    <a class="skip-link" href="#main-content">Skip to main content</a>
    <main id="main-content">
      <h1>Notes to self</h1>
      <p class="signed-in">Signed in as <span>{@current_user.username}</span>.</p>
      <nav aria-label="Notes sections" class="section-nav">
        <a :if={@live_action == :old} href={~p"/"}>Due notes</a>
        <a :if={@live_action == :index} href={~p"/old"}>Old notes</a>
      </nav>
      <p :if={Phoenix.Flash.get(@flash, :info)} role="status">{Phoenix.Flash.get(@flash, :info)}</p>
      <p :if={Phoenix.Flash.get(@flash, :error)} role="alert">{Phoenix.Flash.get(@flash, :error)}</p>
      <section :if={@live_action == :index} aria-labelledby="due-heading">
        <h2 id="due-heading">Due notes</h2>
        <p :if={@active_notes == []} id="active-empty">No due unread notes.</p>
        <article
          :for={note <- @active_notes}
          id={"active-note-#{note.id}"}
          class="note-card active-note"
        >
          <p class="note-body">{note.body}</p>
          <p>Created: {format_created_at(note.inserted_at)}</p>
          <p>Check-back date: {format_date(note.check_back_date)}</p>
          <button type="button" phx-click="mark_note_read" phx-value-note_id={note.id}>
            Mark as read
          </button>
        </article>
      </section>
      <section :if={@live_action == :old} aria-labelledby="old-heading">
        <h2 id="old-heading">Old notes</h2>
        <p :if={@old_notes == []} id="old-empty">No old notes.</p>
        <article :for={note <- @old_notes} id={"old-note-#{note.id}"} class="note-card old-note">
          <p class="note-body">{note.body}</p>
          <p>Read: {format_read_at(note.read_at)}</p>
          <p>Created: {format_created_at(note.inserted_at)}</p>
          <p>Check-back date: {format_date(note.check_back_date)}</p>
          <button
            :if={@delete_confirm_id != note.id}
            type="button"
            phx-click="request_delete"
            phx-value-note_id={note.id}
          >
            Delete
          </button>
          <div
            :if={@delete_confirm_id == note.id}
            class="delete-confirm"
            role="group"
            aria-label="Confirm permanent deletion"
          >
            <p>Permanently delete this note?</p>
            <button type="button" phx-click="confirm_delete" phx-value-note_id={note.id}>
              Delete permanently
            </button>
            <button type="button" phx-click="cancel_delete">Cancel</button>
          </div>
        </article>
      </section>
      <h2 :if={@live_action == :index}>Write a note</h2>
      <.create_form
        :if={@live_action == :index}
        note_errors={@note_errors}
        note_body={@note_body}
        note_count={@note_count}
        note_policy={@note_policy}
        note_interval={@note_interval}
        note_date={@note_date}
      />
      <form action={~p"/logout"} method="post" class="sign-out">
        <input type="hidden" name="_csrf_token" value={Plug.CSRFProtection.get_csrf_token()} />
        <input type="hidden" name="_method" value="delete" />
        <button type="submit">Sign out</button>
      </form>
    </main>
    """
  end

  defp create_form(assigns) do
    ~H"""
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
    """
  end
end
