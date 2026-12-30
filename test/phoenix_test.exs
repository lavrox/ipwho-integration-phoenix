defmodule IPWhoPlug.PhoenixTest do
  # A Phoenix app served by Bandit over real HTTP.
  use ExUnit.Case, async: false

  alias IPWhoPlug.HTTP
  alias IPWhoPlug.Test.Fake
  alias IPWhoPlug.Test.Phx.{Endpoint, ErrorJSON}

  setup_all do
    Application.put_env(:ipwho_plug, Endpoint,
      adapter: Bandit.PhoenixAdapter,
      server: true,
      http: [ip: {127, 0, 0, 1}, port: 0],
      secret_key_base: String.duplicate("a", 64),
      render_errors: [formats: [json: ErrorJSON], layout: false]
    )

    start_supervised!(
      {IPWhoPlug,
       name: :ipwho_phx,
       api_key: "test-key",
       trusted_proxies: 1,
       transport: fn _, _, _ -> Fake.germany() end}
    )

    start_supervised!(Endpoint)
    {:ok, {_, port}} = Endpoint.server_info(:http)
    %{base: "http://127.0.0.1:#{port}"}
  end

  defp get(base, path),
    do: HTTP.get(base <> path, [{"x-forwarded-for", "91.0.0.1"}], 5_000)

  test "the pipeline gives a controller the visitor", %{base: base} do
    assert get(base, "/") == {:ok, 200, "home DE"}
  end

  test "a rule in a scope holds for every spelling of the path", %{base: base} do
    assert {:ok, 403, _} = get(base, "/shop")

    for path <- ["/shop/", "//shop", "/%73hop", "/s%68op/", "/SHOP", "/shop/thing", "/shop//thing"] do
      {:ok, status, body} = get(base, path)
      refute body == "shop open", path
      assert status in [400, 403, 404], "#{path}: #{status}"
    end
  end

  test "your own response, and a rule on a controller action", %{base: base} do
    assert {:ok, 302, ""} = get(base, "/anz")
    assert {:ok, 403, _} = get(base, "/members")
  end

  test "a rule without the lookup is a 500, not a pass", %{base: base} do
    assert {:ok, 500, body} = get(base, "/broken")
    refute body =~ "shop open"
  end
end
