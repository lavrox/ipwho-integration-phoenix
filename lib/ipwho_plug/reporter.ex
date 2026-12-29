defmodule IPWhoPlug.Reporter do
  @moduledoc false

  require Logger

  alias IPWhoPlug.{Config, Error}

  # The most on_error calls running at once, so a slow one can't pile up processes.
  @limit 100

  # on_error runs in a process of its own, so that it can't slow or fail a request.
  def report(config, code, status \\ nil, message \\ nil) do
    message = message || "lookup failed (#{code}#{if status, do: ", HTTP #{status}"})"
    error = %Error{code: code, status: status, message: "ipwho: " <> message}

    if Config.take(config, :reporters, @limit) do
      spawn(fn -> run(config, error) end)
    end

    :ok
  end

  def log(%Error{message: message}), do: Logger.warning(message)

  defp run(config, error) do
    config.on_error.(error)
  catch
    _, _ -> Logger.warning("ipwho: the on_error function failed")
  after
    Config.give_back(config, :reporters)
  end
end
