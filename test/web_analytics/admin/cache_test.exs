defmodule WebAnalytics.Admin.CacheTest do
  use ExUnit.Case, async: true

  alias WebAnalytics.Admin.Cache

  # Each test gets its own instance, started enabled: the application's own
  # cache is switched off under test so that LiveView tests see fresh numbers.
  setup do
    name = :"admin_cache_#{System.unique_integer([:positive])}"
    start_supervised!({Cache, name: name, enabled: true})
    calls = start_supervised!({Agent, fn -> 0 end})

    counting = fn value ->
      fn ->
        Agent.update(calls, &(&1 + 1))
        value
      end
    end

    %{cache: name, calls: fn -> Agent.get(calls, & &1) end, counting: counting}
  end

  test "a fresh entry is served without running the function again", ctx do
    assert {:first, at} = Cache.fetch(:k, 60_000, ctx.counting.(:first), ctx.cache)
    assert {:first, ^at} = Cache.fetch(:k, 60_000, ctx.counting.(:second), ctx.cache)
    assert ctx.calls.() == 1
    assert %DateTime{} = at
  end

  test "an entry older than the caller's time-to-live is computed again", ctx do
    Cache.fetch(:k, 60_000, ctx.counting.(:first), ctx.cache)

    assert {:second, _at} = Cache.fetch(:k, 0, ctx.counting.(:second), ctx.cache)
    assert ctx.calls.() == 2
  end

  test "different keys are different answers", ctx do
    assert {:a, _} = Cache.fetch({:counters, %{domain: "a"}}, 60_000, fn -> :a end, ctx.cache)
    assert {:b, _} = Cache.fetch({:counters, %{domain: "b"}}, 60_000, fn -> :b end, ctx.cache)
  end

  test "callers that ask while it is being computed share one computation", ctx do
    test_pid = self()

    slow = fn ->
      send(test_pid, {:started, self()})

      receive do
        :go -> :ok
      end

      ctx.counting.(:shared).()
    end

    tasks = for _ <- 1..5, do: Task.async(fn -> Cache.fetch(:slow, 60_000, slow, ctx.cache) end)

    assert_receive {:started, worker}
    # Every caller is queued on the one computation before it is let go.
    wait_until(fn -> waiters(ctx.cache, :slow) == 5 end)
    send(worker, :go)

    results = Task.await_many(tasks)
    assert Enum.all?(results, &match?({:shared, _}, &1))
    assert results |> Enum.uniq() |> length() == 1
    assert ctx.calls.() == 1
    refute_received {:started, _}
  end

  test "a failure reaches the caller and is not cached", ctx do
    assert_raise RuntimeError, "boom", fn ->
      Cache.fetch(:k, 60_000, fn -> raise "boom" end, ctx.cache)
    end

    assert {:ok, _} = Cache.fetch(:k, 60_000, fn -> :ok end, ctx.cache)
  end

  test "clear/1 makes the next fetch compute afresh", ctx do
    Cache.fetch(:k, 60_000, ctx.counting.(:first), ctx.cache)
    :ok = Cache.clear(ctx.cache)

    assert {:second, _} = Cache.fetch(:k, 60_000, ctx.counting.(:second), ctx.cache)
  end

  test "disabled, it runs the function in the caller every time", ctx do
    name = :"admin_cache_off_#{System.unique_integer([:positive])}"
    start_supervised!(Supervisor.child_spec({Cache, name: name, enabled: false}, id: name))

    assert {:x, _} = Cache.fetch(:k, 60_000, ctx.counting.(:x), name)
    assert {:x, _} = Cache.fetch(:k, 60_000, ctx.counting.(:x), name)
    assert ctx.calls.() == 2
  end

  defp waiters(cache, key),
    do: cache |> :sys.get_state() |> Map.get(:inflight) |> Map.get(key, []) |> length()

  # Each check is a :sys.get_state/1 round trip to the cache, which lets the
  # callers' tasks run between attempts; no sleeping.
  defp wait_until(fun, attempts \\ 10_000) do
    cond do
      fun.() -> :ok
      attempts == 0 -> flunk("condition never held")
      true -> wait_until(fun, attempts - 1)
    end
  end
end
