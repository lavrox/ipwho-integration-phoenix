# A plain Plug app.
defmodule IPWhoPlug.Test.Shop do
  use Plug.Router

  plug IPWhoPlug.BlockCountries, countries: ["DE"]
  plug :match
  plug :dispatch

  match _ do
    send_resp(conn, 200, "shop open")
  end
end

defmodule IPWhoPlug.Test.App do
  use Plug.Router

  plug IPWhoPlug, name: :ipwho_app
  plug :match
  plug :dispatch

  forward "/shop", to: IPWhoPlug.Test.Shop

  get "/" do
    info = conn.assigns.ipwho
    send_resp(conn, 200, "#{info.ip} #{info.country_code} #{info.error}")
  end

  match _ do
    send_resp(conn, 404, "not found")
  end
end

# A rule in a compiled pipeline, with the response given as a remote capture.
defmodule IPWhoPlug.Test.Guarded do
  use Plug.Builder

  plug IPWhoPlug.BlockCountries, countries: ["DE"], on_block: &__MODULE__.away/1
  plug :page

  def away(conn) do
    conn
    |> Plug.Conn.put_resp_header("location", "/elsewhere")
    |> Plug.Conn.send_resp(302, "")
  end

  def page(conn, _), do: Plug.Conn.send_resp(conn, 200, "page")
end

# A Phoenix app.
defmodule IPWhoPlug.Test.Phx.Controller do
  use Phoenix.Controller, formats: [:json]

  plug IPWhoPlug.BlockCountries, [countries: ["DE"]] when action == :members

  def home(conn, _), do: text(conn, "home #{conn.assigns.ipwho.country_code}")
  def shop(conn, _), do: text(conn, "shop open")
  def members(conn, _), do: text(conn, "members")

  def away(conn) do
    conn
    |> put_resp_header("location", "/elsewhere")
    |> send_resp(302, "")
  end
end

defmodule IPWhoPlug.Test.Phx.Router do
  use Phoenix.Router

  pipeline :lookup do
    plug IPWhoPlug, name: :ipwho_phx
  end

  pipeline :not_de do
    plug IPWhoPlug.BlockCountries, countries: ["DE"]
  end

  pipeline :anz do
    plug IPWhoPlug.AllowCountries,
      countries: ["AU", "NZ"],
      on_block: &IPWhoPlug.Test.Phx.Controller.away/1
  end

  scope "/shop", IPWhoPlug.Test.Phx do
    pipe_through [:lookup, :not_de]
    get "/", Controller, :shop
    get "/:item", Controller, :shop
  end

  scope "/anz", IPWhoPlug.Test.Phx do
    pipe_through [:lookup, :anz]
    get "/", Controller, :shop
  end

  scope "/broken", IPWhoPlug.Test.Phx do
    pipe_through [:not_de]
    get "/", Controller, :shop
  end

  scope "/", IPWhoPlug.Test.Phx do
    pipe_through [:lookup]
    get "/", Controller, :home
    get "/members", Controller, :members
  end
end

defmodule IPWhoPlug.Test.Phx.ErrorJSON do
  def render(_template, _assigns), do: %{error: true}
end

defmodule IPWhoPlug.Test.Phx.Endpoint do
  use Phoenix.Endpoint, otp_app: :ipwho_plug

  plug IPWhoPlug.Test.Phx.Router
end
