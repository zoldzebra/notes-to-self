defmodule NotesToSelfWeb.LoginLive do
  use NotesToSelfWeb, :live_view

  def render(assigns) do
    ~H"""
    <main>
      <h1>Sign in</h1>
      <p :if={Phoenix.Flash.get(@flash, :error)} role="alert">{Phoenix.Flash.get(@flash, :error)}</p>
      <form action={~p"/login"} method="post">
        <input type="hidden" name="_csrf_token" value={Plug.CSRFProtection.get_csrf_token()} />
        <label for="username">Username</label>
        <input id="username" name="user[username]" autocomplete="username" required />
        <label for="password">Password</label>
        <input
          id="password"
          type="password"
          name="user[password]"
          autocomplete="current-password"
          required
        />
        <button type="submit">Sign in</button>
      </form>
      <a href={~p"/register"}>Create an account</a>
    </main>
    """
  end
end
