defmodule IPWhoPlug.Config do
  @moduledoc false

  alias IPWhoPlug.{HTTP, Reporter}

  defstruct [
    :name,
    :key,
    :timeout,
    :cache_ttl,
    :max_entries,
    :trusted_proxies,
    :get_ip,
    :skip,
    :on_error,
    :transport,
    :counters
  ]

  @options [
    :name,
    :api_key,
    :timeout,
    :cache_ttl,
    :max_entries,
    :trusted_proxies,
    :get_ip,
    :skip,
    :on_error,
    :transport
  ]

  @counters %{warned: 1, direct: 2, reporters: 3}

  def new!(options) do
    # Messages here name options and never print their values: one is the key.
    unless Keyword.keyword?(options), do: fail("the options must be a keyword list")

    case Keyword.keys(options) -- @options do
      [] -> :ok
      unknown -> fail("unknown option #{Enum.map_join(unknown, ", ", &inspect/1)}")
    end

    transport = function!(options, :transport, 3)
    if is_nil(transport), do: certificates!()

    %__MODULE__{
      name: name!(Keyword.get(options, :name, IPWhoPlug)),
      key: key!(Keyword.get(options, :api_key)),
      timeout: integer!(options, :timeout, 1_500, 1, 600_000),
      cache_ttl: integer!(options, :cache_ttl, 86_400_000, 0, 31_536_000_000),
      max_entries: integer!(options, :max_entries, 10_000, 1, 10_000_000),
      trusted_proxies: integer!(options, :trusted_proxies, 0, 0, 100),
      get_ip: function!(options, :get_ip, 1),
      skip: function!(options, :skip, 1),
      on_error: function!(options, :on_error, 1) || (&Reporter.log/1),
      transport: transport || (&HTTP.get/3),
      counters: :atomics.new(map_size(@counters), [])
    }
  end

  @doc "True the first time it is asked."
  def first_warning?(config), do: :atomics.add_get(config.counters, @counters.warned, 1) == 1

  @doc "Takes one of `limit` places, or returns false."
  def take(config, counter, limit) do
    index = Map.fetch!(@counters, counter)

    if :atomics.add_get(config.counters, index, 1) <= limit do
      true
    else
      :atomics.sub(config.counters, index, 1)
      false
    end
  end

  def give_back(config, counter),
    do: :atomics.sub(config.counters, Map.fetch!(@counters, counter), 1)

  # With none, the default transport can check no certificate: every lookup would
  # fail, and country rules would let everyone through.
  defp certificates! do
    if not (Code.ensure_loaded?(CAStore) or os_certificates?()) do
      fail(
        "no CA certificates found. Install the system's ca-certificates, " <>
          "or add {:castore, \"~> 1.0\"} to your deps."
      )
    end
  end

  defp os_certificates? do
    :public_key.cacerts_get() != []
  rescue
    _ -> false
  end

  defp name!(name) when is_atom(name) and name not in [nil, true, false], do: name
  defp name!(_), do: fail(":name must be an atom")

  # The key is kept inside a function, so that printing the config (in a crash
  # report, say) can't show it.
  defp key!(given) do
    value = given || System.get_env("IPWHO_API_KEY") || ""
    unless is_binary(value), do: fail(":api_key must be a string")
    key = String.trim(value)

    cond do
      key == "" ->
        fail("set IPWHO_API_KEY or pass api_key:. Free key: https://www.ipwho.org/free-plan")

      not Regex.match?(~r/\A[\x21-\x7e]+\z/, key) ->
        fail("the API key has characters that can't be sent in a header")

      true ->
        fn -> key end
    end
  end

  defp integer!(options, option, default, least, most) do
    case Keyword.get(options, option, default) do
      value when is_integer(value) and value >= least and value <= most -> value
      _ -> fail("#{inspect(option)} must be a whole number from #{least} to #{most}")
    end
  end

  defp function!(options, option, arity) do
    case Keyword.get(options, option) do
      nil -> nil
      value when is_function(value, arity) -> value
      _ -> fail("#{inspect(option)} must be a function that takes #{arity} argument(s)")
    end
  end

  defp fail(message), do: raise(ArgumentError, "ipwho: " <> message)
end
