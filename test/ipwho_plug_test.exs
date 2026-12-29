defmodule IPWhoPlugTest do
  use ExUnit.Case, async: false

  import IPWhoPlug.Test.Fake

  alias IPWhoPlug.Info

  test "sets country, currency, time zone and VPN/Tor flags" do
    name = start(api())
    conn = request(name, "91.0.0.1")
    info = conn.assigns.ipwho

    assert %Info{ip: "91.0.0.1", country_code: "DE", country: "Germany", is_eu: true} = info
    assert %Info{currency: "EUR", timezone: "Europe/Berlin", error: nil} = info
    assert info.is_vpn == false
    assert info.is_tor == false
    # the API's own key names
    assert info.data["geoLocation"]["postal_Code"] == "40211"
    refute Map.has_key?(info.data["timezone"], "current_time")
    assert IPWhoPlug.get(conn) == info
  end

  test "an address with no known country gives nils, not \"in the EU\"" do
    body = %{
      success: true,
      data: %{currency: nil, geoLocation: %{countryCode: nil, country: nil, is_in_eu: true}}
    }

    name = start(api(fn _, _ -> reply(200, body) end))
    info = visitor(name, "2606:4700:4700::1111")

    assert %Info{country_code: nil, is_eu: nil, currency: nil, timezone: nil, is_vpn: nil} = info
    assert info.error == nil
  end

  test "sends the key in a header only" do
    api = api()
    visitor(start(api), "91.0.0.1")
    [{url, headers, timeout}] = api.calls.()

    assert url == "https://api.ipwho.org/ip/91.0.0.1?get=geoLocation,timezone,currency,security"
    assert {"x-api-key", "test-key"} in headers
    assert {"user-agent", "ipwho-plug/0.1.0"} in headers
    assert timeout == 1500
  end

  test "one lookup for repeat and simultaneous requests from one address" do
    api =
      api(fn _, _ ->
        Process.sleep(50)
        germany()
      end)

    name = start(api)

    1..20
    |> Enum.map(fn _ -> Task.async(fn -> visitor(name, "91.0.0.1") end) end)
    |> Task.await_many()
    |> Enum.each(&assert(&1.country_code == "DE"))

    visitor(name, "91.0.0.1")
    assert length(api.calls.()) == 1
  end

  test "looks an address up again when the cache time is over" do
    api = api()
    name = start(api, cache_ttl: 1)
    visitor(name, "91.0.0.1")
    Process.sleep(10)
    visitor(name, "91.0.0.1")
    assert length(api.calls.()) == 2
  end

  test "keeps at most max_entries addresses" do
    api = api()
    name = start(api, max_entries: 1)
    for ip <- ["91.0.0.1", "91.0.0.2", "91.0.0.1"], do: visitor(name, ip)
    assert length(api.calls.()) == 3
    assert :ets.info(name, :size) == 1
  end

  test "private, reserved and unreadable addresses are not sent to the API" do
    api = api()
    name = start(api)

    for ip <- [
          nil,
          "10.0.0.1",
          "100.64.0.1",
          "172.31.255.255",
          "192.168.1.5",
          "169.254.1.1",
          "192.0.2.1",
          "198.51.100.7",
          "203.0.113.9",
          "224.0.0.1",
          "255.255.255.255",
          "::",
          "::1",
          "fd00::1",
          "fe80::1%eth0",
          "ff02::1",
          "2001:db8::1",
          "64:ff9b::5b00:1",
          "::ffff:127.0.0.1",
          "::ffff:a00:1",
          "127.1",
          "garbage",
          <<255, 254, 0>>,
          String.duplicate("1", 5_000)
        ] do
      assert visitor(name, ip).error == "no_public_ip", inspect(ip)
    end

    assert api.calls.() == []
  end

  test "cleans ports, brackets and zones, and handles IPv6" do
    name = start(api())
    assert visitor(name, "91.0.0.1:5555").ip == "91.0.0.1"
    assert visitor(name, "[2a02:8100::1]:443").ip == "2a02:8100::1"
    assert visitor(name, " 2a02:8100::2%eth0 ").ip == "2a02:8100::2"
  end

  test "IPv4 written as IPv6, in any spelling, is looked up as that IPv4 address" do
    api = api()
    name = start(api)

    cases = [
      {"::ffff:5b00:1", "91.0.0.1"},
      {"::FFFF:5B00:0002", "91.0.0.2"},
      {"0:0:0:0:0:ffff:5b00:3", "91.0.0.3"},
      {"0000:0000:0000:0000:0000:ffff:91.0.0.4", "91.0.0.4"},
      {"[::ffff:91.0.0.5]:443", "91.0.0.5"}
    ]

    for {sent, ip} <- cases, do: assert(visitor(name, sent).ip == ip, sent)
    # one each: they are different visitors
    assert length(api.calls.()) == length(cases)
  end

  test "a visitor cannot pick their address past the trusted proxy" do
    name = start(api())
    assert visitor(name, "8.8.4.4, 91.0.0.1").ip == "91.0.0.1"
  end

  test "all X-Forwarded-For lines are counted, from the right" do
    api = api()
    conn = Plug.Test.conn(:get, "/")

    conn = %{
      conn
      | req_headers: [{"x-forwarded-for", "8.8.4.4"}, {"x-forwarded-for", "91.0.0.1"}]
    }

    assert IPWhoPlug.call(conn, start(api)).assigns.ipwho.ip == "91.0.0.1"
    assert IPWhoPlug.call(conn, start(api, trusted_proxies: 2)).assigns.ipwho.ip == "8.8.4.4"
  end

  test "forwarded headers are ignored by default" do
    name = start(api(), trusted_proxies: 0)
    conn = %{Plug.Test.conn(:get, "/") | remote_ip: {91, 0, 0, 2}}
    conn = Plug.Conn.put_req_header(conn, "x-forwarded-for", "8.8.4.4")
    assert IPWhoPlug.call(conn, name).assigns.ipwho.ip == "91.0.0.2"
  end

  test "get_ip may return text or a tuple" do
    assert visitor(start(api(), get_ip: fn _ -> "91.0.0.9" end)).ip == "91.0.0.9"
    assert visitor(start(api(), get_ip: fn _ -> {91, 0, 0, 8} end)).ip == "91.0.0.8"
    assert visitor(start(api(), get_ip: fn _ -> nil end)).error == "no_public_ip"
  end

  test "skip makes no lookup" do
    api = api()
    name = start(api, skip: &match?(%{path_info: ["health"]}, &1))
    assert visitor(name, "91.0.0.1", "/health").error == "skipped"
    assert api.calls.() == []
  end

  test "failures never fail the request, and say why" do
    cases = [
      {"not_found",
       reply(404, %{success: false, message: "Reserved range/Invalid IP address"})},
      {"http_404", reply(404, "<html>not found</html>")},
      {"invalid_api_key", reply(401, %{error: "invalid_api_key"})},
      {"missing_entitlement", reply(403, %{error: "missing_entitlement"})},
      {"rate_limit_exceeded", reply(429, %{error: "rate_limit_exceeded"})},
      {"runtime_unavailable", reply(503, %{error: "runtime_unavailable"})},
      {"http_500", reply(500, %{success: false, message: "lookup error"})},
      {"http_302", reply(302, "")},
      {"bad_response", reply(200, "<html>")},
      {"bad_response", reply(200, "{\"success\":true}")},
      {"timeout", {:error, :timeout}},
      {"network_error", {:error, :network}},
      {"network_error", :nonsense}
    ]

    for {code, answer} <- cases do
      name = start(api(fn _, _ -> answer end))
      info = visitor(name, "91.0.0.1")
      assert info.error == code
      assert info.country_code == nil, code
      assert info.data == nil, code
      assert info.ip == "91.0.0.1"
    end
  end

  test "a transport that raises or exits is a network error" do
    for answer <- [fn _, _ -> raise "boom" end, fn _, _ -> exit(:boom) end] do
      assert visitor(start(api(answer)), "91.0.0.1").error == "network_error"
    end
  end

  test "a failure is reported, a \"not found\" is not" do
    name = start(api(fn _, _ -> reply(500, %{}) end))
    visitor(name, "91.0.0.1")
    assert_receive {:ipwho_error, %IPWhoPlug.Error{code: "http_500", status: 500}}

    name = start(api(fn _, _ -> reply(404, %{success: false}) end))
    visitor(name, "91.0.0.1")
    refute_receive {:ipwho_error, _}, 100
  end

  test "a slow API is given up on after :timeout, whatever the transport does" do
    api =
      api(fn _, _ ->
        Process.sleep(5_000)
        germany()
      end)

    name = start(api, timeout: 30)
    started = System.monotonic_time(:millisecond)
    assert visitor(name, "91.0.0.1").error == "timeout"
    assert System.monotonic_time(:millisecond) - started < 1_000
    assert_receive {:ipwho_error, %{code: "timeout"}}
  end

  test "at most 100 lookups run at once" do
    api =
      api(fn _, _ ->
        Process.sleep(2_000)
        germany()
      end)

    name = start(api, timeout: 5_000)
    tasks = for n <- 1..100, do: Task.async(fn -> visitor(name, "91.0.1.#{n}") end)
    wait_until(fn -> length(api.calls.()) == 100 end)

    assert visitor(name, "91.0.2.1").error == "timeout"
    assert length(api.calls.()) == 100
    tasks |> Task.await_many(10_000) |> Enum.each(&assert(&1.country_code == "DE"))
  end

  test "after a refusal it stops calling for a while" do
    for status <- [401, 403, 429] do
      api = api(fn _, _ -> reply(status, %{error: "rate_limit_exceeded"}) end)
      name = start(api)
      visitor(name, "91.0.0.1")
      assert visitor(name, "91.0.0.2").error == "rate_limit_exceeded"
      assert length(api.calls.()) == 1, "#{status}"
    end
  end

  test "after a burst limit it calls again about a second later" do
    api =
      api(fn
        1, _ -> reply(429, %{error: "burst_limit_exceeded"})
        _, _ -> germany()
      end)

    name = start(api)
    visitor(name, "91.0.0.1")
    Process.sleep(1_100)
    assert visitor(name, "91.0.0.1").country_code == "DE"
  end

  test "a late burst refusal does not cut a longer pause short" do
    api =
      api(fn _, url ->
        burst = String.contains?(url, "91.0.0.2")
        Process.sleep(if burst, do: 300, else: 100)
        code = if burst, do: "burst_limit_exceeded", else: "rate_limit_exceeded"
        reply(429, %{error: code})
      end)

    name = start(api)

    ["91.0.0.1", "91.0.0.2"]
    |> Enum.map(fn ip -> Task.async(fn -> visitor(name, ip) end) end)
    |> Task.await_many()

    Process.sleep(1_100)
    assert visitor(name, "91.0.0.3").error == "rate_limit_exceeded"
    assert length(api.calls.()) == 2
  end

  test "a known country is kept when a later lookup fails or is refused" do
    for status <- [500, 429] do
      api =
        api(fn
          1, _ -> germany()
          _, _ -> reply(status, %{error: "rate_limit_exceeded"})
        end)

      name = start(api, cache_ttl: 1)

      for attempt <- 1..3 do
        info = visitor(name, "91.0.0.1")
        assert info.country_code == "DE", "#{status}, request #{attempt}"
        assert info.error == nil
        Process.sleep(10)
      end

      assert length(api.calls.()) == 2
    end
  end

  test "IPv6 addresses in one /64 share a lookup, each keeping its own ip" do
    api = api()
    name = start(api)
    assert visitor(name, "2a02:8100:1:2::1").ip == "2a02:8100:1:2::1"
    second = visitor(name, "2a02:8100:0001:0002:ffff:ffff:ffff:ffff")
    assert second.ip == "2a02:8100:1:2:ffff:ffff:ffff:ffff"
    assert second.country_code == "DE"
    assert length(api.calls.()) == 1
    visitor(name, "2a02:8100:1:3::1")
    visitor(name, "2a02:8100::1")
    assert length(api.calls.()) == 3
  end

  test "warns once when a forwarded request has no public address" do
    name = start(api())
    visitor(name)
    # local development: nothing forwarded, nothing to say
    refute_receive {:ipwho_error, _}, 100

    visitor(name, "10.0.0.1")
    visitor(name, "10.0.0.2")
    assert_receive {:ipwho_error, %{code: "no_public_ip", message: message}}
    assert message =~ "trusted_proxies"
    refute_receive {:ipwho_error, _}, 100
  end

  test "an on_error that fails does not fail the request" do
    test = self()

    for failure <- [fn -> raise "logger down" end, fn -> throw(:no) end, fn -> exit(:no) end] do
      on_error = fn _ ->
        send(test, :called)
        failure.()
      end

      name = start(api(fn _, _ -> reply(500, %{}) end), on_error: on_error)
      assert visitor(name, "91.0.0.1").error == "http_500"
      assert_receive :called
      assert visitor(name, "91.0.0.2").error == "http_500"
    end
  end

  test "a hanging on_error does not slow the request" do
    name = start(api(fn _, _ -> reply(500, %{}) end), on_error: fn _ -> Process.sleep(:infinity) end)
    assert visitor(name, "91.0.0.1").error == "http_500"
  end

  test "errors, child specs and state never show the key" do
    api = api(fn _, _ -> raise "bad header: secret-key-123" end)
    name = start(api, api_key: "secret-key-123")
    visitor(name, "91.0.0.1")
    assert_receive {:ipwho_error, error}
    refute inspect(error, limit: :infinity) =~ "secret-key-123"

    spec = IPWhoPlug.child_spec(api_key: "secret-key-123")
    refute inspect(spec, limit: :infinity, printable_limit: :infinity) =~ "secret-key-123"

    state = :sys.get_state(name)
    refute inspect(state, limit: :infinity, printable_limit: :infinity) =~ "secret-key-123"

    for options <- [[apikey: "secret-key-123"], [api_key: "secret key 123"]] do
      raised = assert_raise(ArgumentError, fn -> IPWhoPlug.child_spec(options) end)
      refute raised.message =~ "secret"
    end
  end

  test "looks up without the cache when its process is not running, and says so" do
    api = api()
    name = start(api)
    :ok = stop_supervised({IPWhoPlug, name})

    assert visitor(name, "91.0.0.1").country_code == "DE"
    assert_receive {:ipwho_error, %{code: "cache_unavailable"}}
    assert length(api.calls.()) == 1
  end

  test "a cache that dies during a lookup does not double the wait" do
    test = self()

    api =
      api(fn _, _ ->
        send(test, :called)
        Process.sleep(:infinity)
      end)

    name = start(api, timeout: 2_000)
    started = System.monotonic_time(:millisecond)
    request = Task.async(fn -> visitor(name, "91.0.0.1") end)

    assert_receive :called
    Process.sleep(1_200)
    Process.exit(Process.whereis(name), :kill)

    assert Task.await(request, 5_000).error == "timeout"
    assert System.monotonic_time(:millisecond) - started < 2_800
  end

  test "a request killed while looking up without the cache gives its place back" do
    test = self()

    api =
      api(fn _, _ ->
        send(test, :called)
        Process.sleep(:infinity)
      end)

    name = start(api, timeout: 60_000)
    config = IPWhoPlug.Server.config!(name)
    :ok = stop_supervised({IPWhoPlug, name})

    {pid, ref} = spawn_monitor(fn -> visitor(name, "91.0.0.1") end)
    assert_receive :called
    assert :atomics.get(config.counters, 2) == 1

    Process.exit(pid, :kill)
    assert_receive {:DOWN, ^ref, :process, ^pid, :killed}
    Process.sleep(200)
    assert :atomics.get(config.counters, 2) == 0
  end

  test "with no CA certificates the default transport fails at start" do
    Application.load(:public_key)
    previous = Application.fetch_env(:public_key, :cacerts_path)
    Application.put_env(:public_key, :cacerts_path, "/nonexistent/ca.pem")
    :public_key.cacerts_clear()

    on_exit(fn ->
      case previous do
        {:ok, path} -> Application.put_env(:public_key, :cacerts_path, path)
        :error -> Application.delete_env(:public_key, :cacerts_path)
      end

      :public_key.cacerts_clear()
    end)

    assert_raise ArgumentError, ~r/ca-certificates/, fn ->
      IPWhoPlug.child_spec(api_key: "test-key")
    end

    # A transport of your own checks certificates its own way.
    own = fn _, _, _ -> {:error, :unused} end
    assert %{id: _} = IPWhoPlug.child_spec(api_key: "test-key", transport: own)
  end

  test "a plug with no started process says what to add" do
    assert_raise RuntimeError, ~r/supervision tree/, fn -> request(:never_started) end
  end

  test "the plug takes only :name" do
    assert IPWhoPlug.init([]) == IPWhoPlug
    assert IPWhoPlug.init(name: :other) == :other
    options = Enum.into([api_key: "k"], [])
    assert_raise ArgumentError, ~r/only :name/, fn -> IPWhoPlug.init(options) end
  end

  test "a missing key fails at start; the environment variable is used" do
    previous = System.get_env("IPWHO_API_KEY")
    System.delete_env("IPWHO_API_KEY")

    on_exit(fn ->
      if previous,
        do: System.put_env("IPWHO_API_KEY", previous),
        else: System.delete_env("IPWHO_API_KEY")
    end)

    assert_raise ArgumentError, ~r/IPWHO_API_KEY.*free-plan/, fn -> IPWhoPlug.child_spec([]) end
    assert_raise ArgumentError, ~r/IPWHO_API_KEY/, fn -> IPWhoPlug.child_spec(api_key: "  ") end

    System.put_env("IPWHO_API_KEY", "from-env\n")
    api = api()
    name = :ipwho_env_test
    start_supervised!({IPWhoPlug, name: name, transport: api.transport, trusted_proxies: 1})
    visitor(name, "91.0.0.1")
    [{_, headers, _}] = api.calls.()
    assert {"x-api-key", "from-env"} in headers
  end

  test "options of the wrong type or range fail at start" do
    for bad <- [
          [api_key: 1],
          [timeout: "1500"],
          [timeout: 0],
          [cache_ttl: "50"],
          [max_entries: 0],
          [max_entries: 1.5],
          [trusted_proxies: true],
          [trusted_proxies: -1],
          [get_ip: "x-real-ip"],
          [skip: true],
          [on_error: fn -> :ok end],
          [transport: :httpc],
          [name: "ipwho"],
          [unknown_option: 1]
        ] do
      assert_raise ArgumentError, fn -> IPWhoPlug.child_spec(Keyword.merge([api_key: "k"], bad)) end
    end
  end

  defp wait_until(check, tries \\ 300) do
    cond do
      check.() ->
        :ok

      tries == 0 ->
        flunk("never happened")

      true ->
        Process.sleep(10)
        wait_until(check, tries - 1)
    end
  end
end
