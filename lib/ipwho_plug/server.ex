defmodule IPWhoPlug.Server do
  @moduledoc false
  # Owns the cache. Answers that are still fresh are read straight from the ETS
  # table by the request's own process; only the rest come here. This process
  # never waits for the network: each lookup runs in a process of its own, which
  # is stopped when the time limit is up.

  use GenServer

  alias IPWhoPlug.{API, Config, Info, Reporter}

  # The most lookups running at once, so that a transport or name server that
  # hangs can't pile them up without limit.
  @max_in_flight 100
  @retry_after 60_000
  # How much longer than the time limit a request waits for this process, so
  # that its own "timeout" answer can arrive.
  @grace 100

  def start_link(%Config{} = config),
    do: GenServer.start_link(__MODULE__, config, name: config.name)

  def config!(name) do
    case :persistent_term.get({IPWhoPlug, name}, nil) do
      nil ->
        raise "ipwho: #{inspect(name)} has not been started. " <>
                "Add IPWhoPlug to your supervision tree."

      config ->
        config
    end
  end

  # Called in the request's process.
  def lookup(config, key, ip) do
    # One time limit for the request, whichever way the lookup goes.
    deadline = now() + config.timeout

    case read(config, key) do
      {:hit, info} -> info
      :miss -> miss(config, key, ip, deadline)
      :down -> lookup_without_cache(config, ip, deadline)
    end
  end

  defp miss(config, key, ip, deadline) do
    case ask(config, key, ip) do
      {:ok, info} ->
        info

      :no_reply ->
        Reporter.report(config, "timeout")
        Info.failed(ip, "timeout")

      :down ->
        lookup_without_cache(config, ip, deadline)
    end
  end

  defp read(config, key) do
    case :ets.lookup(config.name, key) do
      [{_, _, expires, answer, _}] -> if expires > now(), do: {:hit, answer}, else: :miss
      [] -> :miss
    end
  rescue
    ArgumentError -> :down
  end

  defp ask(config, key, ip) do
    {:ok, GenServer.call(config.name, {:lookup, key, ip}, config.timeout + @grace)}
  catch
    :exit, {:timeout, _} -> :no_reply
    :exit, _ -> :down
  end

  # The cache process is restarting or gone: the visitor is still looked up.
  defp lookup_without_cache(config, ip, deadline) do
    Reporter.report(
      config,
      "cache_unavailable",
      nil,
      "the cache process is not running; looking up without it"
    )

    {info, kind} = API.interpret(ip, fetch_directly(config, ip, max(deadline - now(), 0)))
    report_failure(config, info, kind)
    info
  end

  # The place under the limit is held by a process of its own, not by the
  # request's: a killed request runs no clean-up, and would keep it for good.
  defp fetch_directly(config, ip, wait) do
    request = self()
    {keeper, ref} = spawn_monitor(fn -> exit({:ipwho, hold(config, ip, wait, request)}) end)

    receive do
      {:DOWN, ^ref, :process, ^keeper, reason} -> outcome(reason)
    end
  end

  defp hold(config, ip, wait, request) do
    gone = Process.monitor(request)

    if Config.take(config, :direct, @max_in_flight) do
      try do
        {pid, ref} = start_fetch(config, ip)

        receive do
          {:DOWN, ^ref, :process, ^pid, reason} -> outcome(reason)
          {:DOWN, ^gone, :process, _, _} -> abandon(pid, ref)
        after
          wait -> abandon(pid, ref)
        end
      after
        Config.give_back(config, :direct)
      end
    else
      :timeout
    end
  end

  defp abandon(pid, ref) do
    stop_fetch(pid, ref)
    :timeout
  end

  # The answer comes back as the exit reason, so one message covers every ending.
  defp start_fetch(config, ip),
    do: spawn_monitor(fn -> exit({:ipwho, API.fetch(config, ip)}) end)

  defp stop_fetch(pid, ref) do
    Process.demonitor(ref, [:flush])
    Process.exit(pid, :kill)
  end

  defp outcome({:ipwho, outcome}), do: outcome
  defp outcome(_), do: :network_error

  defp report_failure(_config, _info, :answered), do: :ok

  defp report_failure(config, info, {:failed, status}),
    do: Reporter.report(config, info.error, status)

  defp report_failure(config, info, {:refused, status, _}),
    do: Reporter.report(config, info.error, status)

  # The server.

  @impl true
  def init(config) do
    state = %{
      config: config,
      table: :ets.new(config.name, [:set, :protected, :named_table, read_concurrency: true]),
      # Insertion order, for dropping the oldest entry.
      order: :ets.new(:ipwho_order, [:ordered_set, :private]),
      sequence: 0,
      flights: %{},
      refs: %{},
      # After a refusal that would only repeat.
      paused_until: nil,
      paused_code: nil
    }

    :persistent_term.put({IPWhoPlug, config.name}, config)
    {:ok, state}
  end

  @impl true
  def handle_call({:lookup, key, ip}, from, state) do
    now = now()

    case :ets.lookup(state.table, key) do
      [{_, _, expires, answer, _}] when expires > now ->
        {:reply, answer, state}

      entry ->
        # The last real answer. It is used when a new lookup can't be made, so
        # a failure doesn't turn a known country into an unknown one.
        known =
          case entry do
            [{_, _, _, _, known}] -> known
            [] -> nil
          end

        cond do
          flight = state.flights[key] ->
            flight = %{flight | waiters: [from | flight.waiters]}
            {:noreply, %{state | flights: Map.put(state.flights, key, flight)}}

          state.paused_until != nil and state.paused_until > now ->
            {:reply, known || Info.failed(ip, state.paused_code), state}

          map_size(state.flights) >= @max_in_flight ->
            {:reply, known || Info.failed(ip, "timeout"), state}

          true ->
            {:noreply, take_off(state, key, ip, known, from)}
        end
    end
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _, reason}, state) do
    case state.refs do
      %{^ref => key} ->
        Process.cancel_timer(state.flights[key].timer)
        {:noreply, land(state, key, outcome(reason))}

      _ ->
        {:noreply, state}
    end
  end

  def handle_info({:deadline, ref}, state) do
    case state.refs do
      %{^ref => key} ->
        stop_fetch(state.flights[key].pid, ref)
        {:noreply, land(state, key, :timeout)}

      _ ->
        {:noreply, state}
    end
  end

  def handle_info(_, state), do: {:noreply, state}

  defp take_off(state, key, ip, known, from) do
    {pid, ref} = start_fetch(state.config, ip)
    timer = Process.send_after(self(), {:deadline, ref}, state.config.timeout)
    flight = %{ip: ip, pid: pid, ref: ref, timer: timer, known: known, waiters: [from]}

    %{state | flights: Map.put(state.flights, key, flight), refs: Map.put(state.refs, ref, key)}
  end

  defp land(state, key, outcome) do
    {flight, flights} = Map.pop!(state.flights, key)
    state = %{state | flights: flights, refs: Map.delete(state.refs, flight.ref)}
    {info, kind} = API.interpret(flight.ip, outcome)
    report_failure(state.config, info, kind)
    {answer, state} = settle(state, key, flight.known, info, kind)
    Enum.each(flight.waiters, &GenServer.reply(&1, answer))
    state
  end

  # What the waiting requests get, and what is kept.
  defp settle(state, key, _known, info, :answered),
    do: {info, store(state, key, now() + state.config.cache_ttl, info, info)}

  defp settle(state, key, known, info, {:failed, _}) do
    answer = known || info
    {answer, store(state, key, now() + @retry_after, answer, known)}
  end

  defp settle(state, key, known, info, {:refused, _, pause}) do
    state = pause(state, info.error, pause)

    case known do
      nil -> {info, forget(state, key)}
      known -> {known, store(state, key, now(), known, known)}
    end
  end

  # A short pause arriving late must not cut a longer one.
  defp pause(state, code, milliseconds) do
    until = now() + milliseconds

    if state.paused_until == nil or until > state.paused_until do
      %{state | paused_until: until, paused_code: code}
    else
      state
    end
  end

  defp store(state, key, expires, answer, known) do
    drop_order(state, key)
    sequence = state.sequence + 1
    :ets.insert(state.table, {key, sequence, expires, answer, known})
    :ets.insert(state.order, {sequence, key})
    trim(state)
    %{state | sequence: sequence}
  end

  defp forget(state, key) do
    drop_order(state, key)
    :ets.delete(state.table, key)
    state
  end

  defp drop_order(state, key) do
    case :ets.lookup(state.table, key) do
      [{_, sequence, _, _, _}] -> :ets.delete(state.order, sequence)
      [] -> true
    end
  end

  defp trim(state) do
    if :ets.info(state.table, :size) > state.config.max_entries do
      oldest = :ets.first(state.order)
      [{_, key}] = :ets.take(state.order, oldest)
      :ets.delete(state.table, key)
      trim(state)
    end
  end

  defp now, do: System.monotonic_time(:millisecond)
end
