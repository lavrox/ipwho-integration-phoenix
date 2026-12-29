defmodule IPWhoPlug.API do
  @moduledoc false

  alias IPWhoPlug.Info

  unless Code.ensure_loaded?(:json), do: raise("ipwho_plug needs Erlang/OTP 27 or later")

  @url "https://api.ipwho.org/ip/"
  @fields "geoLocation,timezone,currency,security"
  @user_agent "ipwho-plug/#{Mix.Project.config()[:version]}"

  # Runs in a process of its own. Whatever goes wrong, nothing is raised from
  # here: an exception report would show the request, and so the key.
  def fetch(config, ip) do
    headers = [
      {"x-api-key", config.key.()},
      {"user-agent", @user_agent},
      {"accept", "application/json"}
    ]

    case config.transport.("#{@url}#{ip}?get=#{@fields}", headers, config.timeout) do
      {:ok, status, body} when is_integer(status) and is_binary(body) ->
        {:http, status, decode(body)}

      {:error, :timeout} ->
        :timeout

      _ ->
        :network_error
    end
  catch
    _, _ -> :network_error
  end

  @doc """
  Turns an outcome into `{info, kind}`, where kind is `:answered`,
  `{:failed, status}` or `{:refused, status, pause_in_milliseconds}`.
  """
  def interpret(ip, {:http, 200, %{"success" => true, "data" => %{} = data}}),
    do: {Info.from_data(ip, drop_current_time(data)), :answered}

  # Only the API's own "no such address" reply counts. Any other 404 (a proxy
  # or routing fault) is a failure that is tried again.
  def interpret(ip, {:http, 404, %{"success" => false}}),
    do: {Info.failed(ip, "not_found"), :answered}

  def interpret(ip, {:http, status, body}) do
    code =
      case body do
        %{"error" => code} when is_binary(code) and byte_size(code) <= 64 -> code
        _ when status == 200 -> "bad_response"
        _ -> "http_#{status}"
      end

    kind =
      cond do
        status not in [401, 403, 429] -> {:failed, status}
        code == "burst_limit_exceeded" -> {:refused, status, 1_000}
        true -> {:refused, status, 60_000}
      end

    {Info.failed(ip, code), kind}
  end

  def interpret(ip, failure) when failure in [:timeout, :network_error],
    do: {Info.failed(ip, Atom.to_string(failure)), {:failed, nil}}

  defp decode(body) do
    case :json.decode(body, :ok, %{null: nil}) do
      {value, :ok, rest} -> if String.trim(rest) == "", do: value
    end
  catch
    _, _ -> nil
  end

  # current_time is the time of the lookup; kept in a cache it would be wrong.
  defp drop_current_time(%{"timezone" => %{} = timezone} = data),
    do: %{data | "timezone" => Map.delete(timezone, "current_time")}

  defp drop_current_time(data), do: data
end
