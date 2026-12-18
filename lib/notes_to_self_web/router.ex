defmodule NotesToSelfWeb.Router do
  use NotesToSelfWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {NotesToSelfWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :authenticated do
    plug NotesToSelfWeb.UserAuth, :require_authenticated
  end

  scope "/", NotesToSelfWeb do
    pipe_through :browser

    live "/register", RegistrationLive, :new
    live "/login", LoginLive, :new
    post "/register", SessionController, :register
    post "/login", SessionController, :create
    delete "/logout", SessionController, :delete
  end

  scope "/", NotesToSelfWeb do
    pipe_through [:browser, :authenticated]

    live_session :authenticated, on_mount: [{NotesToSelfWeb.UserAuth, :require_authenticated}] do
      live "/", HomeLive, :index
      live "/old", HomeLive, :old
    end
  end
end
