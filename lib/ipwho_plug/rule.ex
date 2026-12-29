defmodule IPWhoPlug.Rule do
  @moduledoc false
  # What BlockCountries and AllowCountries share.

  import Plug.Conn

  @message "Sorry, this is not available in your country."

  def init(kind, options) do
    name = if kind == :block, do: "IPWhoPlug.BlockCountries", else: "IPWhoPlug.AllowCountries"

    unless is_list(options) and Keyword.keyword?(options) do
      fail(name, "write the list as countries: [\"AQ\"]")
    end

    case Keyword.keys(options) -- [:countries, :unknown, :status, :on_block] do
      [] -> :ok
      unknown -> fail(name, "unknown option #{inspect(unknown)}")
    end

    codes = Keyword.get(options, :countries)

    unless is_list(codes),
      do: fail(name, "countries: must be a list of two-letter country codes")

    countries = codes |> Enum.map(&code(&1, name)) |> Enum.reject(&is_nil/1) |> MapSet.new()

    if kind == :allow and MapSet.size(countries) == 0,
      do: fail(name, "the list is empty, which would block every country")

    unknown = Keyword.get(options, :unknown, :allow)
    unless unknown in [:allow, :block], do: fail(name, "unknown: must be :allow or :block")

    status = Keyword.get(options, :status, 403)

    unless is_integer(status) and status >= 200 and status <= 599,
      do: fail(name, "status: must be an HTTP status from 200 to 599")

    on_block = Keyword.get(options, :on_block)

    unless is_nil(on_block) or is_function(on_block, 1),
      do: fail(name, "on_block: must be a function that takes the conn")

    %{
      name: name,
      kind: kind,
      countries: countries,
      unknown: unknown,
      status: status,
      on_block: on_block
    }
  end

  def call(conn, rule) do
    info =
      IPWhoPlug.get(conn) ||
        raise "#{rule.name}: add `plug IPWhoPlug` before it"

    if blocked?(rule, info.country_code), do: refuse(conn, rule), else: conn
  end

  defp fail(name, message), do: raise(ArgumentError, "#{name}: #{message}")

  defp code(value, name) when is_binary(value) do
    case value |> String.trim() |> String.upcase(:ascii) do
      "" ->
        nil

      "UK" ->
        fail(name, ~s(use "GB" for the United Kingdom))

      "EU" ->
        fail(name, ~s("EU" is not a country. List each one, or check conn.assigns.ipwho.is_eu))

      <<a, b>> = code when a in ?A..?Z and b in ?A..?Z ->
        code

      _ ->
        fail(name, "#{inspect(value)} is not a two-letter country code")
    end
  end

  defp code(value, name), do: fail(name, "#{inspect(value)} is not a two-letter country code")

  defp blocked?(rule, nil), do: rule.unknown == :block

  defp blocked?(rule, code) do
    listed = MapSet.member?(rule.countries, String.upcase(code, :ascii))
    if rule.kind == :block, do: listed, else: not listed
  end

  defp refuse(conn, rule) do
    conn
    |> put_resp_header("cache-control", "private, no-store")
    |> respond(rule)
    |> halt()
  end

  defp respond(conn, %{on_block: nil} = rule), do: refusal(conn, rule.status)

  # A hook that sends nothing still refuses.
  defp respond(conn, rule) do
    case rule.on_block.(conn) do
      %Plug.Conn{state: :unset} = answered -> refusal(answered, rule.status)
      %Plug.Conn{state: :set} = answered -> send_resp(answered)
      %Plug.Conn{} = answered -> answered
      _ -> raise ArgumentError, "#{rule.name}: on_block must return the conn"
    end
  end

  defp refusal(conn, status) do
    conn
    |> put_resp_content_type("text/plain")
    |> send_resp(status, @message)
  end
end
