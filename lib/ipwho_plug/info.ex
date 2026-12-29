defmodule IPWhoPlug.Info do
  @moduledoc """
  What is known about a request's visitor. Any field can be nil.

  `data` is the API's reply with its own key names (for example `"postal_Code"`),
  without `timezone.current_time`. `error` is nil when the API answered.
  """

  defstruct [
    :ip,
    :country_code,
    :country,
    :is_eu,
    :currency,
    :timezone,
    :is_vpn,
    :is_tor,
    :data,
    :error
  ]

  @type t :: %__MODULE__{
          ip: String.t() | nil,
          country_code: String.t() | nil,
          country: String.t() | nil,
          is_eu: boolean() | nil,
          currency: String.t() | nil,
          timezone: String.t() | nil,
          is_vpn: boolean() | nil,
          is_tor: boolean() | nil,
          data: map() | nil,
          error: String.t() | nil
        }

  @doc false
  def failed(ip, code), do: %__MODULE__{ip: ip, error: code}

  @doc false
  def from_data(ip, data) do
    geo = section(data, "geoLocation")
    security = section(data, "security")
    code = text(geo["countryCode"])

    %__MODULE__{
      ip: ip,
      country_code: code,
      country: text(geo["country"]),
      # With no country the API can still say is_in_eu: true, so it is not trusted.
      is_eu: if(code, do: flag(geo["is_in_eu"])),
      currency: text(section(data, "currency")["code"]),
      timezone: text(section(data, "timezone")["time_zone"]),
      is_vpn: flag(security["isVpn"]),
      is_tor: flag(security["isTor"]),
      data: data
    }
  end

  defp section(data, key) do
    case data do
      %{^key => %{} = section} -> section
      _ -> %{}
    end
  end

  defp text(value) when is_binary(value) and value != "", do: value
  defp text(_), do: nil

  defp flag(value) when is_boolean(value), do: value
  defp flag(_), do: nil
end
