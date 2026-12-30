defmodule IPWhoPlug.HTTP do
  @moduledoc false
  # The default transport, on Mint. Mint verifies TLS certificates by default and
  # does not follow redirects, so the key can't be sent anywhere else.

  @max_body 1_048_576

  def get(url, headers, timeout) do
    deadline = now() + timeout
    %URI{scheme: scheme, host: host, port: port, path: path, query: query} = URI.parse(url)
    scheme = if scheme == "http", do: :http, else: :https
    target = if query, do: "#{path}?#{query}", else: path

    options = [mode: :passive, protocols: [:http1], transport_opts: [timeout: timeout]]

    case Mint.HTTP.connect(scheme, host, port, options) do
      {:ok, conn} -> request(conn, target, headers, deadline)
      {:error, reason} -> failure(reason)
    end
  end

  defp request(conn, target, headers, deadline) do
    case Mint.HTTP.request(conn, "GET", target, headers, nil) do
      {:ok, conn, ref} ->
        read(conn, ref, deadline, %{status: nil, body: [], size: 0, done: false})

      {:error, conn, reason} ->
        close(conn, failure(reason))
    end
  end

  defp read(conn, ref, deadline, reply) do
    case Mint.HTTP.recv(conn, 0, max(deadline - now(), 0)) do
      {:ok, conn, responses} ->
        reply = collect(responses, ref, reply)

        cond do
          reply.size > @max_body -> close(conn, {:error, :too_large})
          reply.done -> close(conn, finished(reply))
          true -> read(conn, ref, deadline, reply)
        end

      {:error, conn, reason, responses} ->
        reply = collect(responses, ref, reply)
        close(conn, if(reply.done, do: finished(reply), else: failure(reason)))
    end
  end

  defp collect(responses, ref, reply) do
    Enum.reduce(responses, reply, fn
      {:status, ^ref, status}, reply ->
        %{reply | status: status}

      {:data, ^ref, data}, reply ->
        %{reply | body: [reply.body, data], size: reply.size + byte_size(data)}

      {:done, ^ref}, reply ->
        %{reply | done: true}

      _, reply ->
        reply
    end)
  end

  defp finished(reply), do: {:ok, reply.status, IO.iodata_to_binary(reply.body)}

  defp close(conn, result) do
    Mint.HTTP.close(conn)
    result
  end

  defp failure(%Mint.TransportError{reason: :timeout}), do: {:error, :timeout}
  defp failure(_), do: {:error, :network}

  defp now, do: System.monotonic_time(:millisecond)
end
