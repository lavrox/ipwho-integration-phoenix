defmodule IPWhoPlug.Test.Fake do
  @moduledoc "A stand-in for the API, and helpers. No key, no network."

  # A reply captured from GET /ip/91.0.0.1?get=geoLocation,timezone,currency,security
  @germany File.read!(Path.expand("../fixtures/reply-91.0.0.1.json", __DIR__))

  def germany, do: {:ok, 200, @germany}

  def reply(status, body) when is_binary(body), do: {:ok, status, body}
  def reply(status, term), do: {:ok, status, Jason.encode!(term)}

  @doc "`answer` gets the number of the call (from 1) and the URL."
  def api(answer \\ fn _n, _url -> germany() end) do
    {:ok, log} = Agent.start_link(fn -> [] end)

    transport = fn url, headers, timeout ->
      n =
        Agent.get_and_update(log, fn calls ->
          {length(calls) + 1, calls ++ [{url, headers, timeout}]}
        end)

      answer.(n, url)
    end

    %{transport: transport, calls: fn -> Agent.get(log, & &1) end}
  end

  def start(api, options \\ []) do
    name = :"ipwho_test_#{System.unique_integer([:positive])}"
    test = self()

    defaults = [
      name: name,
      api_key: "test-key",
      trusted_proxies: 1,
      transport: api.transport,
      on_error: fn error -> send(test, {:ipwho_error, error}) end
    ]

    ExUnit.Callbacks.start_supervised!({IPWhoPlug, Keyword.merge(defaults, options)})
    name
  end

  def request(name, forwarded \\ nil, path \\ "/") do
    conn = Plug.Test.conn(:get, path)

    conn =
      if forwarded,
        do: Plug.Conn.put_req_header(conn, "x-forwarded-for", forwarded),
        else: conn

    IPWhoPlug.call(conn, name)
  end

  def visitor(name, forwarded \\ nil, path \\ "/"),
    do: request(name, forwarded, path).assigns.ipwho
end
