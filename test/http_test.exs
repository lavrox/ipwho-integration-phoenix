defmodule IPWhoPlug.HTTPTest do
  use ExUnit.Case, async: false

  alias IPWhoPlug.HTTP

  # A server that answers one connection with `response`, or never answers.
  defp serve(response) do
    {:ok, listen} =
      :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}, reuseaddr: true])

    {:ok, port} = :inet.port(listen)
    test = self()

    spawn_link(fn ->
      {:ok, socket} = :gen_tcp.accept(listen)
      send(test, {:request, port, read_request(socket, "")})

      if response do
        :gen_tcp.send(socket, response)
        :gen_tcp.close(socket)
      else
        Process.sleep(:infinity)
      end
    end)

    port
  end

  defp read_request(socket, so_far) do
    if String.contains?(so_far, "\r\n\r\n") do
      so_far
    else
      {:ok, more} = :gen_tcp.recv(socket, 0, 5_000)
      read_request(socket, so_far <> more)
    end
  end

  test "sends the path and headers, and reads the reply" do
    port = serve("HTTP/1.1 200 OK\r\ncontent-length: 7\r\n\r\n{\"a\":1}")

    assert HTTP.get("http://127.0.0.1:#{port}/ip/91.0.0.1?get=a,b", [{"x-api-key", "k"}], 2_000) ==
             {:ok, 200, "{\"a\":1}"}

    assert_receive {:request, ^port, request}
    assert request =~ "GET /ip/91.0.0.1?get=a,b HTTP/1.1\r\n"
    assert String.downcase(request) =~ "\r\nx-api-key: k\r\n"
  end

  test "reads a chunked reply" do
    port =
      serve("HTTP/1.1 200 OK\r\ntransfer-encoding: chunked\r\n\r\n2\r\n{}\r\n0\r\n\r\n")

    assert HTTP.get("http://127.0.0.1:#{port}/", [], 2_000) == {:ok, 200, "{}"}
  end

  test "does not follow a redirect" do
    other = serve("HTTP/1.1 200 OK\r\ncontent-length: 0\r\n\r\n")

    port =
      serve(
        "HTTP/1.1 302 Found\r\nlocation: http://127.0.0.1:#{other}/\r\ncontent-length: 0\r\n\r\n"
      )

    assert HTTP.get("http://127.0.0.1:#{port}/", [{"x-api-key", "k"}], 2_000) == {:ok, 302, ""}
    refute_receive {:request, ^other, _}, 200
  end

  test "gives up after the time limit" do
    port = serve(nil)
    started = System.monotonic_time(:millisecond)
    assert HTTP.get("http://127.0.0.1:#{port}/", [], 200) == {:error, :timeout}
    assert System.monotonic_time(:millisecond) - started < 2_000
  end

  test "refuses a reply that is far too big" do
    size = 2_000_000

    port =
      serve("HTTP/1.1 200 OK\r\ncontent-length: #{size}\r\n\r\n" <> String.duplicate("a", size))

    assert HTTP.get("http://127.0.0.1:#{port}/", [], 5_000) == {:error, :too_large}
  end

  test "refuses a certificate it cannot verify" do
    chain = %{
      root: [digest: :sha256, key: {:rsa, 2048, 65_537}],
      intermediates: [],
      peer: [digest: :sha256, key: {:rsa, 2048, 65_537}]
    }

    %{server_config: server} =
      :public_key.pkix_test_data(%{server_chain: chain, client_chain: chain})

    {:ok, listen} =
      :ssl.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}, reuseaddr: true] ++ server)

    {:ok, {_, port}} = :ssl.sockname(listen)
    test = self()
    spawn_link(fn -> accept_tls(listen, test) end)

    assert HTTP.get("https://localhost:#{port}/", [{"x-api-key", "k"}], 5_000) ==
             {:error, :network}

    refute_receive {:tls_request, _}, 200

    # The control: the same server is reachable when nothing is verified.
    # (It comes second, so that no TLS session can be carried over.)
    assert {:ok, conn} =
             Mint.HTTP.connect(:https, "localhost", port,
               mode: :passive,
               protocols: [:http1],
               transport_opts: [verify: :verify_none]
             )

    Mint.HTTP.close(conn)
  end

  defp accept_tls(listen, test) do
    case :ssl.transport_accept(listen) do
      {:ok, pending} ->
        with {:ok, socket} <- :ssl.handshake(pending, 5_000),
             {:ok, request} <- :ssl.recv(socket, 0, 1_000) do
          send(test, {:tls_request, request})
        end

        accept_tls(listen, test)

      {:error, _} ->
        :ok
    end
  end

  test "a closed port is a network error" do
    {:ok, listen} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
    {:ok, port} = :inet.port(listen)
    :gen_tcp.close(listen)
    assert HTTP.get("http://127.0.0.1:#{port}/", [], 2_000) == {:error, :network}
  end
end
