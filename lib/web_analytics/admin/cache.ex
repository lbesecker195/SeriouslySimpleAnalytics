defmodule WebAnalytics.Admin.Cache do
  @moduledoc """
  One shared answer per question for the admin page, however many tabs ask it.

  Every admin tab used to run its own copy of every query on its own timer. Two
  tabs were twice the load, a reconnecting tab ran everything again, and a
  page slow enough to miss LiveView's join timeout reloaded itself and started
  over — on a box that is also serving the traffic the page reports on. The
  numbers are the same for every reader, so they are worked out once:

    * a result younger than its time-to-live is served from ETS;
    * otherwise exactly one process computes it, and every caller that asks
      while it is running waits for that same computation rather than
      starting another (single flight);
    * the result carries the time it was computed, so the page can say how
      old a number is instead of implying it is current.

  Disabled under test, like `WebAnalytics.Sites.Cache`: a cached answer would
  outlive the sandbox transaction that produced it and leak into the next test.
  With the cache off, `fetch/4` simply runs the function in the caller.
  """
  use GenServer

  # Long enough for the heaviest admin query on a large table, short enough
  # that a wedged computation does not hold a tab's async task forever.
  @call_timeout :timer.minutes(2)

  # Entries for scopes nobody is looking at any more (a domain filter someone
  # tried once) are dropped once they are this old.
  @max_age_ms :timer.minutes(10)

  def start_link(opts) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, Keyword.put(opts, :name, name), name: name)
  end

  @doc """
  Returns `{value, computed_at}` for `key`, computing it with `fun` when there
  is no entry younger than `ttl_ms`.

  `computed_at` is a UTC `DateTime`. An exception or exit in `fun` is raised
  in every caller waiting on it, and nothing is cached.
  """
  def fetch(key, ttl_ms, fun, server \\ __MODULE__) when is_function(fun, 0) do
    if enabled?(server) do
      case lookup(server, key, ttl_ms) do
        {:ok, entry} -> entry
        :miss -> server |> GenServer.call({:fetch, key, ttl_ms, fun}, @call_timeout) |> unwrap()
      end
    else
      {fun.(), DateTime.utc_now()}
    end
  end

  @doc "Drops every entry, so the next `fetch/4` of each key computes afresh."
  def clear(server \\ __MODULE__) do
    if enabled?(server), do: :ets.delete_all_objects(server)
    :ok
  end

  # The table only exists when the cache was started enabled, so its presence
  # is the switch.
  defp enabled?(server), do: :ets.whereis(server) != :undefined

  defp lookup(server, key, ttl_ms) do
    case :ets.lookup(server, key) do
      [{^key, value, at, stored_ms}] ->
        if now_ms() - stored_ms < ttl_ms, do: {:ok, {value, at}}, else: :miss

      [] ->
        :miss
    end
  rescue
    # The table vanished between the check and the read: the cache restarted.
    ArgumentError -> :miss
  end

  defp unwrap({:ok, entry}), do: entry
  defp unwrap({:error, {kind, reason, stacktrace}}), do: :erlang.raise(kind, reason, stacktrace)

  @impl true
  def init(opts) do
    enabled =
      Keyword.get_lazy(opts, :enabled, fn ->
        :web_analytics |> Application.get_env(__MODULE__, []) |> Keyword.get(:enabled, true)
      end)

    table = Keyword.fetch!(opts, :name)
    if enabled, do: :ets.new(table, [:named_table, :set, :public, read_concurrency: true])

    {:ok, %{table: table, inflight: %{}, refs: %{}}}
  end

  @impl true
  def handle_call({:fetch, key, ttl_ms, fun}, from, state) do
    # Looked up again here: the entry may have been stored while this caller
    # was queued behind the computation that produced it.
    case lookup(state.table, key, ttl_ms) do
      {:ok, entry} ->
        {:reply, {:ok, entry}, state}

      :miss ->
        case state.inflight do
          %{^key => waiters} ->
            {:noreply, put_in(state.inflight[key], [from | waiters])}

          %{} ->
            {_pid, ref} = spawn_monitor(fn -> exit({:computed, compute(fun)}) end)

            {:noreply,
             %{
               state
               | inflight: Map.put(state.inflight, key, [from]),
                 refs: Map.put(state.refs, ref, key)
             }}
        end
    end
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, reason}, state) do
    {key, refs} = Map.pop(state.refs, ref)
    {waiters, inflight} = Map.pop(state.inflight, key, [])

    reply =
      case reason do
        {:computed, {:ok, value}} ->
          at = DateTime.utc_now()
          :ets.insert(state.table, {key, value, at, now_ms()})
          {:ok, {value, at}}

        {:computed, {:error, _} = error} ->
          error

        other ->
          {:error, {:exit, other, []}}
      end

    Enum.each(waiters, &GenServer.reply(&1, reply))
    sweep(state.table)

    {:noreply, %{state | refs: refs, inflight: inflight}}
  end

  def handle_info(_message, state), do: {:noreply, state}

  # Caught here and re-raised in each caller, so a failing query surfaces in the
  # page that asked for it rather than as a crash of this shared process.
  defp compute(fun) do
    {:ok, fun.()}
  catch
    kind, reason -> {:error, {kind, reason, __STACKTRACE__}}
  end

  defp sweep(table) do
    cutoff = now_ms() - @max_age_ms
    :ets.select_delete(table, [{{:_, :_, :_, :"$1"}, [{:<, :"$1", cutoff}], [true]}])
  end

  defp now_ms, do: System.monotonic_time(:millisecond)
end
