# Contributing to ipwho_plug

Notes for maintainers. To use the package, see the [README](README.md).

## Development

```bash
mix deps.get
mix test          # plain Plug and Phoenix apps against a stand-in API
mix hex.build     # what would be published
IPWHO_API_KEY=... TRUSTED_PROXIES=1 elixir example/app.exs   # the example (uses live lookups; never commit or paste the key)
```

CI (`.github/workflows/ci.yml`) runs the tests on every pull request with Elixir 1.17 / OTP 27 and Elixir 1.20 / OTP 29, then builds the Hex package, loads the built copy from a script and starts the example. It has no API key and makes no calls to api.ipwho.org.

`test/fixtures/reply-91.0.0.1.json` is a reply captured from the live API.

## Publishing to Hex

From a fresh clone of `main`: `mix deps.get && mix test && mix hex.publish`. Before the first release, delete the "Until the first release" line from the README. The version is set in `mix.exs`.

## Layout

`lib/ipwho_plug.ex` (the plug) · `lib/ipwho_plug/server.ex` (cache and lookups) · `api.ex` and `http.ex` (the request) · `address.ex` · `rule.ex` (country rules) · `test/` · `example/app.exs` · `scripts/smoke.exs`.
