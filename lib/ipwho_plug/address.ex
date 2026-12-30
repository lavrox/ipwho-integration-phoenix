defmodule IPWhoPlug.Address do
  @moduledoc false

  # Private, local and reserved ranges have no location, and asking about them
  # still uses a lookup, so these are not sent.
  @v4 [
    {{0, 0, 0, 0}, 8},
    {{10, 0, 0, 0}, 8},
    {{100, 64, 0, 0}, 10},
    {{127, 0, 0, 0}, 8},
    {{169, 254, 0, 0}, 16},
    {{172, 16, 0, 0}, 12},
    {{192, 168, 0, 0}, 16},
    {{192, 0, 0, 0}, 24},
    {{192, 0, 2, 0}, 24},
    {{198, 18, 0, 0}, 15},
    {{198, 51, 100, 0}, 24},
    {{203, 0, 113, 0}, 24},
    {{224, 0, 0, 0}, 4},
    {{240, 0, 0, 0}, 4}
  ]

  @v6 [
    {{0, 0, 0, 0, 0, 0, 0, 0}, 128},
    {{0, 0, 0, 0, 0, 0, 0, 1}, 128},
    {{0x64, 0xFF9B, 0, 0, 0, 0, 0, 0}, 96},
    {{0x2001, 0xDB8, 0, 0, 0, 0, 0, 0}, 32},
    {{0xFC00, 0, 0, 0, 0, 0, 0, 0}, 7},
    {{0xFE80, 0, 0, 0, 0, 0, 0, 0}, 10},
    {{0xFF00, 0, 0, 0, 0, 0, 0, 0}, 8}
  ]

  @doc "A public address as an `:inet` tuple, or nil. Takes a tuple or text."
  def public(value) when is_binary(value) do
    if byte_size(value) <= 100 and String.valid?(value) do
      # A port, brackets and a zone ID are removed.
      [text | _zone] = value |> String.trim() |> strip_port() |> String.split("%")

      case :inet.parse_strict_address(String.to_charlist(text)) do
        {:ok, ip} -> public(ip)
        {:error, _} -> nil
      end
    end
  end

  # An IPv4 address written as IPv6, in any spelling, is looked up as IPv4.
  def public({0, 0, 0, 0, 0, 0xFFFF, high, low}),
    do: public({div(high, 256), rem(high, 256), div(low, 256), rem(low, 256)})

  def public(ip) do
    if :inet.is_ip_address(ip) do
      ranges = if tuple_size(ip) == 4, do: @v4, else: @v6
      if not Enum.any?(ranges, &within?(ip, &1)), do: ip
    end
  end

  def to_text(ip), do: ip |> :inet.ntoa() |> List.to_string()

  # IPv4 addresses are cached one by one. IPv6 addresses are cached by their /64,
  # the block one connection usually gets.
  def cache_key({a, b, c, d, _, _, _, _}), do: {:net64, a, b, c, d}
  def cache_key(ip), do: ip

  defp strip_port(text) do
    cond do
      match = Regex.run(~r/\A\[([^\]]*)\](?::\d+)?\z/, text) -> Enum.at(match, 1)
      match = Regex.run(~r/\A([\d.]+):\d+\z/, text) -> Enum.at(match, 1)
      true -> text
    end
  end

  defp within?(ip, {network, size}) do
    <<prefix::bitstring-size(^size), _::bitstring>> = bits(network)
    match?(<<^prefix::bitstring-size(^size), _::bitstring>>, bits(ip))
  end

  defp bits(ip) do
    width = if tuple_size(ip) == 4, do: 8, else: 16
    for part <- Tuple.to_list(ip), into: <<>>, do: <<part::size(width)>>
  end
end
