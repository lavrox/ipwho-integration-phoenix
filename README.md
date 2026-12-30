# ipwho_plug

IP geolocation plug for [Plug](https://hexdocs.pm/plug) and [Phoenix](https://www.phoenixframework.org), using the [IPWho.org](https://www.ipwho.org) IP geolocation API. Add one line and each request carries the visitor's country, currency, time zone and VPN and Tor flags. Block or allow countries with one more.

Depends on Plug and [Mint](https://hexdocs.pm/mint) only. Tested with Elixir 1.17 (Erlang/OTP 27) and 1.20 (Erlang/OTP 29), Plug 1.21 and Phoenix 1.8.

## Install

```elixir
def deps do
  [{:ipwho_plug, "~> 0.1"}]
end
```

Until the first release, install from GitHub: `{:ipwho_plug, github: "lavrox/ipwho-integration-phoenix"}`.

## Set up

Get an API key from the [free plan](https://www.ipwho.org/free-plan) (2,000 lookups a day, no card), and keep it on your server:

```bash
export IPWHO_API_KEY=your-key
```

Add `IPWhoPlug` to your supervision tree, before your endpoint. It reads the key and holds the cache, and your app does not start without a key.

```elixir
# lib/my_app/application.ex
children = [
  {IPWhoPlug, Application.get_env(:my_app, IPWhoPlug, [])},
  MyAppWeb.Endpoint
]
```

For your own test suite, give it a key that isn't real:

```elixir
# config/test.exs
config :my_app, IPWhoPlug, api_key: "test-key"
```

Test connections come from `127.0.0.1`, so nothing is sent to the API. Their country is unknown, so your country rules let them through unless they say `unknown: :block`.

## Use

With Phoenix:

```elixir
# lib/my_app_web/router.ex
pipeline :lookup do
  plug IPWhoPlug                  # sets conn.assigns.ipwho
end

pipeline :no_aq do
  plug IPWhoPlug.BlockCountries, countries: ["AQ"]
end

pipeline :anz_only do
  plug IPWhoPlug.AllowCountries, countries: ["AU", "NZ"]
end

scope "/", MyAppWeb do
  pipe_through [:browser, :lookup]
  get "/", PageController, :home
end

scope "/shop", MyAppWeb do
  pipe_through [:browser, :lookup, :no_aq]
  get "/", ShopController, :index
end

scope "/members", MyAppWeb do
  pipe_through [:browser, :lookup, :anz_only]
  get "/", MemberController, :index
end
```

```elixir
def home(conn, _params) do
  info = conn.assigns.ipwho

  json(conn, %{
    country_code: info.country_code,
    currency: info.currency,
    timezone: info.timezone,
    is_vpn: info.is_vpn
  })
end
```

Static files served by `Plug.Static` in your endpoint never reach the router: no lookups, and no country rules.

With plain Plug:

```elixir
defmodule MyApp.Shop do
  use Plug.Router

  plug IPWhoPlug.BlockCountries, countries: ["AQ"]
  plug :match
  plug :dispatch

  get "/" do
    send_resp(conn, 200, "Shop open")
  end

  match _ do
    send_resp(conn, 404, "Not found")
  end
end

defmodule MyApp.Router do
  use Plug.Router

  plug IPWhoPlug
  plug :match
  plug :dispatch

  forward "/shop", to: MyApp.Shop

  get "/" do
    send_resp(conn, 200, "Hello, #{conn.assigns.ipwho.country || "visitor"}")
  end

  match _ do
    send_resp(conn, 404, "Not found")
  end
end
```

## What `conn.assigns.ipwho` holds

An `IPWhoPlug.Info` struct (also `IPWhoPlug.get(conn)`). For the address `91.0.0.1`:

| Field | Example | |
| --- | --- | --- |
| `ip` | `"91.0.0.1"` | The public address that was looked up. |
| `country_code` | `"DE"` | Two-letter country code. |
| `country` | `"Germany"` | |
| `is_eu` | `true` | Is the country in the EU. |
| `currency` | `"EUR"` | The currency of the country. |
| `timezone` | `"Europe/Berlin"` | IANA time zone name. |
| `is_vpn` | `false` | VPN flag. |
| `is_tor` | `false` | Tor flag. |
| `data` | `%{"geoLocation" => …, "timezone" => …, "currency" => …, "security" => …}` | The API's reply, with its own key names (for example `"postal_Code"`). |
| `error` | `nil` | Why there is no answer, if there is none. A string. |

Any field can be `nil`. The API often has no region or city. Location from an IP address is an estimate, and a visitor using a VPN can appear to be in another country. The VPN and Tor flags are basic signals, not a fraud check.

## Block or allow countries

```elixir
plug IPWhoPlug.BlockCountries, countries: ["AQ"]                    # 403 for these
plug IPWhoPlug.BlockCountries, countries: ["AQ"], status: 451       # your own status
plug IPWhoPlug.AllowCountries, countries: ["AU"], unknown: :block   # only these
plug IPWhoPlug.BlockCountries,
  countries: ["AQ"],
  on_block: &MyAppWeb.CountryBlock.redirect_away/1                  # your own response
```

```elixir
def redirect_away(conn) do
  Phoenix.Controller.redirect(conn, to: "/not-available")
end
```

In a controller, a rule can guard some actions: `plug IPWhoPlug.BlockCountries, [countries: ["AQ"]] when action in [:create]`.

`plug IPWhoPlug` must run before a rule; a rule without it raises an error. Phoenix reads a plug's options when it compiles in production, so give `on_block` as `&Module.function/1` and write the country list out. A custom response that sends nothing gets the default refusal. A refusal is marked `Cache-Control: private, no-store`. If a CDN or page cache answers without running your app, your rules don't run, so don't let it cache the pages you guard.

**What a rule does not cover.**

- It covers the routes whose pipeline or plugs run it. Put it in the router, not behind your own comparison of `conn.request_path`.
- Anything that answers before it runs, such as `Plug.Static` or an authentication plug earlier in the pipeline that redirects or halts, is not covered.
- A rule is a plug, so it checks HTTP requests. It does not cover sockets declared with `socket` in your endpoint, LiveView events, live navigation or channels. A rule on a LiveView route checks the page load, so give guarded LiveViews their own [`live_session`](https://hexdocs.pm/phoenix_live_view/Phoenix.LiveView.Router.html#live_session/3): moving into it from another one is then a full page load.
- A request that upgrades to a WebSocket in your own plug after a rule is checked first: a refused one gets the ordinary refusal and is never upgraded.

## When there is no answer

**By default, a visitor whose country is unknown is let through**, by both `BlockCountries` and `AllowCountries`. This includes the case where your daily lookups have run out. Add `unknown: :block` to refuse unknown visitors instead. That also refuses visitors on your own machine or private network, and every new visitor while lookups can't be made.

A country that is already known stays known: if a later lookup for that address fails or is refused, the last answer is used.

A failed lookup never fails the request (an error raised by your own `get_ip` or `skip` is an ordinary error in your app). `conn.assigns.ipwho.error` says what happened:

| `error` | Meaning |
| --- | --- |
| `no_public_ip` | The address is private, local or missing. Nothing was sent. |
| `not_found` | The API does not recognise the address. |
| `skipped` | Your `skip` function returned true. |
| `timeout`, `network_error`, `bad_response`, `http_500`, `runtime_unavailable` and similar | The lookup failed. It is tried again after a minute. |
| `invalid_api_key`, `missing_entitlement`, `rate_limit_exceeded`, `burst_limit_exceeded` and other [API refusals](https://www.ipwho.org/docs/gettingstarted/errors) (401, 403, 429) | The API refused. The plug stops calling for a minute (a second for the burst limit), then tries again. |

Failures are logged with `Logger.warning`. Set `on_error` to send them elsewhere; it runs in a process of its own. Your key is never in them.

## Behind a proxy

The plug looks up `conn.remote_ip`, the address of whoever connected. Plug has no trusted-proxy setting, so by default forwarded headers are ignored. Behind a proxy or load balancer, set `trusted_proxies` to the number of proxies you control:

```elixir
# config/runtime.exs
if config_env() == :prod do
  config :my_app, IPWhoPlug, trusted_proxies: 1
end
```

The visitor's address is counted that far from the right of `X-Forwarded-For`. Too low, and every visitor looks like your proxy: they all get no country, or the proxy's country, and no error says so for the latter. Too high, and a visitor can choose their own address and get past your rules. With no proxy, leave it at 0.

If something in your app already sets `conn.remote_ip` to the visitor's address, leave `trusted_proxies` at 0 and make sure it runs before `plug IPWhoPlug`. Note that [`Plug.RewriteOn`](https://hexdocs.pm/plug/Plug.RewriteOn.html) with `:x_forwarded_for` takes the *first* address in the header, which a visitor can write unless your proxy overwrites the header.

On a host that puts the address in its own header, pass `get_ip`:

```elixir
defmodule MyAppWeb.ClientIP do
  # Only if Cloudflare is in front and the app can't be reached another way.
  def get(conn), do: conn |> Plug.Conn.get_req_header("cf-connecting-ip") |> List.first()
end

# lib/my_app/application.ex
{IPWhoPlug, get_ip: &MyAppWeb.ClientIP.get/1}
```

The guide to [a visitor's real IP address](https://www.ipwho.org/guides/get-visitor-ip-address) covers common hosts.

## Lookups and caching

Each new visitor address uses one lookup (IPv6 addresses in the same /64 share one). The answer is kept in memory for 24 hours, and requests that arrive together share one lookup. A restart empties the cache, and each node keeps its own. At most 100 lookups run at once; a request that would start another does not wait, and gets the last known answer or none (`error` is `timeout`). If the cache process is restarting, lookups are made without it and `on_error` is told (`cache_unavailable`). Bots have IP addresses too, so count their traffic when you choose a plan.

Each lookup opens its own HTTPS connection to `api.ipwho.org`, checking the certificate against your operating system's CA certificates. A system without them (a slim container image, for example) needs its `ca-certificates` package, or `{:castore, "~> 1.0"}` in your deps: with neither, the app stops at start and says so.

## Options

Given to the child in your supervision tree: `{IPWhoPlug, options}`.

| Option | Default | |
| --- | --- | --- |
| `api_key` | `IPWHO_API_KEY` | Sent in the `X-API-Key` header, never in the URL. |
| `trusted_proxies` | `0` | Proxies you control in front of the app. |
| `timeout` | `1500` | Longest a request waits for a lookup, in milliseconds. A backed-up cache process can add about 100. |
| `cache_ttl` | 24 hours | How long an answer is kept, in milliseconds. |
| `max_entries` | `10000` | Most addresses kept in memory. |
| `get_ip` | `conn.remote_ip` | `fn conn -> address end`. Used in place of `trusted_proxies`. |
| `skip` | none | `fn conn -> boolean end`. True makes no lookup. Country rules then treat the country as unknown. |
| `on_error` | `Logger.warning` | `fn error -> ... end`; `error.code` and `error.status`. |
| `transport` | Mint | `fn url, headers, timeout -> {:ok, status, body} \| {:error, :timeout \| term} end`, for tests or an outbound proxy. It must not follow redirects. |
| `name` | `IPWhoPlug` | Only if you run more than one: `plug IPWhoPlug, name: MyApp.OtherIPWho`. |

A `skip` that leaves out health checks: `skip: &match?(%{path_info: ["health"]}, &1)`.

## Privacy

The plug sends visitors' IP addresses to IPWho.org. IP addresses can be personal data, so say so in your privacy notice.

## Links

- [IPWho.org](https://www.ipwho.org)
- [Free API key](https://www.ipwho.org/free-plan)
- [API documentation](https://www.ipwho.org/docs)
- [Source](https://github.com/lavrox/ipwho-integration-phoenix)

Built and run by [Lavrox](https://lavrox.com). MIT licence.
