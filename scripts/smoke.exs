# Loads the built package (IPWHO_PACKAGE is its unpacked folder) the way a user
# would, and runs one lookup against a stand-in reply. No key, no network call
# to the API.
Mix.install([{:ipwho_plug, path: System.fetch_env!("IPWHO_PACKAGE")}])

reply = File.read!(Path.expand("../test/fixtures/reply-91.0.0.1.json", __DIR__))
transport = fn _url, _headers, _timeout -> {:ok, 200, reply} end

{:ok, _} =
  Supervisor.start_link([{IPWhoPlug, api_key: "ci-not-a-key", transport: transport}],
    strategy: :one_for_one
  )

conn = %{Plug.Test.conn(:get, "/") | remote_ip: {91, 0, 0, 1}}
conn = IPWhoPlug.call(conn, IPWhoPlug.init([]))
"DE" = conn.assigns.ipwho.country_code

rule = IPWhoPlug.BlockCountries.init(countries: ["DE"])
403 = IPWhoPlug.BlockCountries.call(conn, rule).status

IO.puts("The built package works.")
