defmodule IPWhoPlug.RulesTest do
  use ExUnit.Case, async: false

  import IPWhoPlug.Test.Fake

  alias IPWhoPlug.{AllowCountries, BlockCountries}

  defp guard(name, rule, options, ip \\ "91.0.0.1"),
    do: name |> request(ip) |> rule.call(rule.init(options))

  test "BlockCountries refuses a listed country and lets others through" do
    name = start(api())

    blocked = guard(name, BlockCountries, countries: [" de "])
    assert blocked.status == 403
    assert blocked.halted
    assert blocked.resp_body == "Sorry, this is not available in your country."
    assert Plug.Conn.get_resp_header(blocked, "cache-control") == ["private, no-store"]

    assert guard(name, BlockCountries, countries: ["DE"], status: 451).status == 451

    passed = guard(name, BlockCountries, countries: ["FR", ""])
    refute passed.halted
    assert passed.state == :unset
  end

  test "AllowCountries lets through only the listed countries" do
    name = start(api())
    refute guard(name, AllowCountries, countries: ["DE", "FR"]).halted
    assert guard(name, AllowCountries, countries: ["AU"]).status == 403
  end

  test "an unknown country is let through, unless unknown: :block" do
    name = start(api(fn _, _ -> reply(500, %{}) end))
    refute guard(name, AllowCountries, countries: ["AU"]).halted
    refute guard(name, BlockCountries, countries: ["DE"]).halted
    assert guard(name, BlockCountries, countries: ["DE"], unknown: :block).status == 403
    assert guard(name, AllowCountries, countries: ["AU"], unknown: :block).status == 403
  end

  test "on_block gives your own response" do
    name = start(api())

    sent =
      guard(name, BlockCountries,
        countries: ["DE"],
        on_block: &Plug.Conn.send_resp(&1, 302, "elsewhere")
      )

    assert sent.status == 302
    assert sent.halted
    assert Plug.Conn.get_resp_header(sent, "cache-control") == ["private, no-store"]

    set = guard(name, BlockCountries, countries: ["DE"], on_block: &Plug.Conn.resp(&1, 410, "gone"))
    assert set.state == :sent
    assert set.status == 410
  end

  test "an on_block that sends nothing still refuses" do
    name = start(api())
    silent = guard(name, BlockCountries, countries: ["DE"], on_block: fn conn -> conn end)
    assert silent.state == :sent
    assert silent.status == 403
    assert silent.halted
  end

  test "an on_block that fails or returns something else does not let the request through" do
    name = start(api())

    assert_raise ArgumentError, ~r/must return the conn/, fn ->
      guard(name, BlockCountries, countries: ["DE"], on_block: fn _ -> :ok end)
    end

    assert_raise RuntimeError, "view missing", fn ->
      guard(name, BlockCountries, countries: ["DE"], on_block: fn _ -> raise "view missing" end)
    end
  end

  test "a rule in a compiled pipeline takes a remote capture" do
    name = start(api())

    conn = name |> request("91.0.0.1") |> IPWhoPlug.Test.Guarded.call([])
    assert conn.status == 302
    assert Plug.Conn.get_resp_header(conn, "location") == ["/elsewhere"]
  end

  test "a rule without the lookup step raises, never passes" do
    for rule <- [BlockCountries, AllowCountries] do
      assert_raise RuntimeError, ~r/add `plug IPWhoPlug` before it/, fn ->
        rule.call(Plug.Test.conn(:get, "/"), rule.init(countries: ["DE"]))
      end
    end
  end

  test "rule mistakes fail at start" do
    for {bad, message} <- [
          {["DE"], ~r/countries:/},
          {[], ~r/list of two-letter/},
          {[countries: "DE"], ~r/list of two-letter/},
          {[countries: ["Germany"]], ~r/two-letter/},
          {[countries: ["D1"]], ~r/two-letter/},
          {[countries: [:de]], ~r/two-letter/},
          {[countries: ["uk"]], ~r/GB/},
          {[countries: ["EU"]], ~r/not a country/},
          {[countries: ["DE"], unknown: :deny], ~r/unknown:/},
          {[countries: ["DE"], status: "403"], ~r/status:/},
          {[countries: ["DE"], on_block: :redirect], ~r/on_block:/},
          {[countries: ["DE"], staus: 451], ~r/unknown option/}
        ] do
      assert_raise ArgumentError, message, fn -> BlockCountries.init(bad) end
    end

    for empty <- [[], [""]] do
      assert_raise ArgumentError, ~r/empty/, fn -> AllowCountries.init(countries: empty) end
    end

    assert BlockCountries.init(countries: [])
  end
end
