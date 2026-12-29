# Run from the repository root:
#   IPWHO_API_KEY=your-key TRUSTED_PROXIES=1 elixir example/app.exs
#   curl -H 'X-Forwarded-For: 91.0.0.1' http://127.0.0.1:4000/
# TRUSTED_PROXIES=1 lets the header above stand in for a visitor's address while
# you test. In production, set it to the number of proxies you really have.
Mix.install([
  {:ipwho_plug, path: Path.expand("..", __DIR__)},
  {:bandit, "~> 1.5"}
])

defmodule Example.Shop do
  use Plug.Router

  # Refused for the listed countries.
  plug IPWhoPlug.BlockCountries, countries: ["AQ"]
  plug :match
  plug :dispatch

  get "/" do
    send_resp(conn, 200, "Shop open. Prices in #{conn.assigns.ipwho.currency || "USD"}.\n")
  end

  match _ do
    send_resp(conn, 404, "Not found\n")
  end
end

defmodule Example.Members do
  use Plug.Router

  # Only for Australia and New Zealand, and refused when the country is unknown.
  plug IPWhoPlug.AllowCountries, countries: ["AU", "NZ"], unknown: :block
  plug :match
  plug :dispatch

  get "/" do
    send_resp(conn, 200, "Kia ora, and g'day.\n")
  end

  match _ do
    send_resp(conn, 404, "Not found\n")
  end
end

defmodule Example.Router do
  use Plug.Router

  plug IPWhoPlug
  plug :match
  plug :dispatch

  forward "/shop", to: Example.Shop
  forward "/anz", to: Example.Members

  get "/" do
    info = conn.assigns.ipwho
    fields = Map.take(info, [:country_code, :currency, :timezone, :is_vpn, :is_tor, :error])
    body = :json.encode(Map.new(fields, fn {key, value} -> {key, value(value)} end))

    conn
    |> put_resp_content_type("application/json")
    |> send_resp(200, [body, "\n"])
  end

  match _ do
    send_resp(conn, 404, "Not found\n")
  end

  defp value(nil), do: :null
  defp value(value), do: value
end

port = String.to_integer(System.get_env("PORT", "4000"))
proxies = String.to_integer(System.get_env("TRUSTED_PROXIES", "0"))

{:ok, _} =
  Supervisor.start_link(
    [
      {IPWhoPlug, trusted_proxies: proxies},
      {Bandit, plug: Example.Router, ip: {127, 0, 0, 1}, port: port}
    ],
    strategy: :one_for_one
  )

Process.sleep(:infinity)
