defmodule NotesToSelfWeb.HomeLive do
  use NotesToSelfWeb, :live_view

  def render(assigns) do
    ~H"""
    <main>
      <h1>Notes to self</h1>
      <p>Signed in as {@current_user.username}.</p>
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
