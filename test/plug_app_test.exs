defmodule IPWhoPlug.PlugAppTest do
  # A plain Plug app served by Bandit over real HTTP.
  use ExUnit.Case, async: false

  import IPWhoPlug.Test.Fake

  alias IPWhoPlug.HTTP

  setup do
    start_supervised!(
      {IPWhoPlug,
       name: :ipwho_app, api_key: "test-key", trusted_proxies: 1, transport: api().transport}
    )

    server = start_supervised!({Bandit, plug: IPWhoPlug.Test.App, ip: {127, 0, 0, 1}, port: 0})
    {:ok, {_, port}} = ThousandIsland.listener_info(server)
    %{base: "http://127.0.0.1:#{port}"}
  end

  defp get(base, path, headers \\ [{"x-forwarded-for", "91.0.0.1"}]),
    do: HTTP.get(base <> path, headers, 5_000)

  test "the lookup is on every request", %{base: base} do
    assert get(base, "/") == {:ok, 200, "91.0.0.1 DE "}
  end

  test "several header lines are counted from the right", %{base: base} do
    headers = [{"x-forwarded-for", "8.8.4.4"}, {"x-forwarded-for", "91.0.0.1"}]
    assert get(base, "/", headers) == {:ok, 200, "91.0.0.1 DE "}
  end

  test "a rule in a forwarded router holds for every spelling of the path", %{base: base} do
    assert {:ok, 403, _} = get(base, "/shop")

    for path <- ["/shop/", "//shop", "/shop//item", "/%73hop", "/s%68op/", "/SHOP", "/shop/a/b"] do
      {:ok, status, body} = get(base, path)
      refute status == 200 and body == "shop open", path
      assert status in [400, 403, 404], "#{path}: #{status}"
    end
  end
end
