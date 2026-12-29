defmodule IPWhoPlug do
  @moduledoc """
  IP geolocation for Plug and Phoenix, using the [IPWho.org](https://www.ipwho.org)
  IP geolocation API.

  Start it in your supervision tree, which reads the key and holds the cache:

      children = [
        IPWhoPlug,
        MyAppWeb.Endpoint
      ]

  and add the plug to a router or pipeline:

      plug IPWhoPlug

  Each request then has an `IPWhoPlug.Info` in `conn.assigns.ipwho`. A lookup
  never fails the request. `IPWhoPlug.BlockCountries` and
  `IPWhoPlug.AllowCountries` are country rules that use it.

  ## Options

  Given to the child, `{IPWhoPlug, options}`:

    * `:api_key` - default: the `IPWHO_API_KEY` environment variable.
    * `:trusted_proxies` - number of proxies you control in front of the app.
      Default 0: forwarded headers are ignored.
    * `:get_ip` - `fn conn -> address end`, in place of `conn.remote_ip` and
      `:trusted_proxies`.
    * `:skip` - `fn conn -> boolean end`; true makes no lookup.
    * `:timeout` - longest a request waits, in milliseconds. Default 1500.
    * `:cache_ttl` - how long an answer is kept, in milliseconds. Default 24 hours.
    * `:max_entries` - most addresses kept in memory. Default 10000.
    * `:on_error` - `fn %IPWhoPlug.Error{} -> any end`. Default: `Logger.warning/1`.
    * `:transport` - `fn url, headers, timeout -> {:ok, status, body} | {:error, reason} end`,
      for tests or an outbound proxy.
    * `:name` - only if you run more than one. Default `IPWhoPlug`; give the plug
      the same `name:`.
  """

  @behaviour Plug

  alias IPWhoPlug.{Address, Config, Info, Reporter, Server}

  @doc false
  def child_spec(options) do
    # The options are checked here, so the supervisor never holds the bare key.
    config = Config.new!(options)
    %{id: {__MODULE__, config.name}, start: {Server, :start_link, [config]}}
  end

  @doc "Starts the process that holds the cache. See the module docs for the options."
  def start_link(options \\ []), do: options |> Config.new!() |> Server.start_link()

  @doc "What is known about this request's visitor, or nil if the plug has not run."
  @spec get(Plug.Conn.t()) :: Info.t() | nil
  def get(%Plug.Conn{} = conn), do: conn.private[:ipwho_plug]

  @impl Plug
  def init(options) do
    case options do
      [] ->
        __MODULE__

      [name: name] when is_atom(name) ->
        name

      _ ->
        raise ArgumentError,
              "plug IPWhoPlug takes only :name. Give the other options to {IPWhoPlug, ...} " <>
                "in your supervision tree."
    end
  end

  @impl Plug
  def call(conn, name) do
    info = resolve(conn, Server.config!(name))

    conn
    |> Plug.Conn.put_private(:ipwho_plug, info)
    |> Plug.Conn.assign(:ipwho, info)
  end

  defp resolve(conn, config) do
    if config.skip && config.skip.(conn) do
      Info.failed(nil, "skipped")
    else
      case Address.public(address(conn, config)) do
        nil ->
          warn_no_public_ip(conn, config)
          Info.failed(nil, "no_public_ip")

        ip ->
          text = Address.to_text(ip)
          # Addresses in one IPv6 block share an answer, so put this visitor's own on it.
          %{Server.lookup(config, Address.cache_key(ip), text) | ip: text}
      end
    end
  end

  defp address(conn, %{get_ip: get_ip}) when is_function(get_ip, 1), do: get_ip.(conn)
  defp address(conn, %{trusted_proxies: 0}), do: conn.remote_ip

  defp address(conn, %{trusted_proxies: trusted}) do
    forwarded =
      conn
      |> Plug.Conn.get_req_header("x-forwarded-for")
      |> Enum.flat_map(&:binary.split(&1, ",", [:global]))

    # Counted from the right: what is further left was written by the visitor.
    chain = forwarded ++ [conn.remote_ip]
    Enum.at(chain, max(length(chain) - 1 - trusted, 0))
  end

  # A forwarded request with no public address usually means a proxy setting
  # is wrong, and then no visitor's country is ever known.
  defp warn_no_public_ip(conn, config) do
    if Plug.Conn.get_req_header(conn, "x-forwarded-for") != [] and Config.first_warning?(config) do
      Reporter.report(
        config,
        "no_public_ip",
        nil,
        "no public address for a forwarded request. Check trusted_proxies or get_ip."
      )
    end
  end
end
