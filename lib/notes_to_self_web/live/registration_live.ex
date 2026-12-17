defmodule NotesToSelfWeb.RegistrationLive do
  use NotesToSelfWeb, :live_view
  alias NotesToSelf.Accounts

  def mount(_params, _session, socket) do
    {:ok, assign(socket, :form, to_form(Accounts.change_registration(), as: :user))}
  end

  def handle_event("validate", %{"user" => attrs}, socket) do
    changeset = attrs |> Accounts.change_registration() |> Map.put(:action, :validate)
    {:noreply, assign(socket, :form, to_form(changeset, as: :user))}
  end

  def render(assigns) do
    ~H"""
    <main>
      <h1>Register</h1>
      <p>Start a private account. There is no password recovery.</p>
      <p :if={Phoenix.Flash.get(@flash, :error)} role="alert">{Phoenix.Flash.get(@flash, :error)}</p>
      <.form for={@form} action={~p"/register"} method="post" phx-change="validate">
        <label for="user_username">Username</label>
        <input
          id="user_username"
          name="user[username]"
          value={@form[:username].value}
          autocomplete="username"
          aria-invalid={@form[:username].errors != []}
          aria-describedby="username_errors"
          required
        />
        <div id="username_errors" aria-live="polite">
          <p :for={error <- @form[:username].errors} class="error">{translate_error(error)}</p>
        </div>
        <label for="user_password">Password</label>
        <input
          id="user_password"
          type="password"
          name="user[password]"
          autocomplete="new-password"
          aria-invalid={@form[:password].errors != []}
          aria-describedby="password_errors"
          required
        />
        <div id="password_errors" aria-live="polite">
          <p :for={error <- @form[:password].errors} class="error">{translate_error(error)}</p>
        </div>
        <button type="submit">Create account</button>
      </.form>
      <a href={~p"/login"}>Already have an account? Sign in</a>
    </main>
    """
  end
end
