# One-off check of the real API. Delete after one run.
fail = fn code ->
  IO.puts("LIVE FAIL #{code}")
  System.halt(1)
end

if String.trim(System.get_env("IPWHO_API_KEY") || "") == "", do: fail.("missing_key")

info =
  try do
    {:ok, _} =
      Supervisor.start_link([{IPWhoPlug, timeout: 15_000, on_error: fn _ -> :ok end}],
        strategy: :one_for_one
      )

    conn = %{Plug.Test.conn(:get, "/") | remote_ip: {91, 0, 0, 1}}
    IPWhoPlug.call(conn, IPWhoPlug.init([])).assigns.ipwho
  rescue
    error -> fail.(inspect(error.__struct__))
  catch
    kind, _ -> fail.(Atom.to_string(kind))
  end

case info do
  %{error: nil, country_code: <<_::binary-size(2)>> = country, currency: currency, timezone: zone}
  when is_binary(currency) and is_binary(zone) ->
    IO.puts("LIVE OK country=#{country} currency=#{currency} timezone=#{zone}")

  %{error: error} ->
    fail.(error || "missing_fields")
end
