defmodule WebAnalytics.ParallelTest do
  use WebAnalytics.DataCase, async: true

  alias WebAnalytics.Parallel

  test "returns each job's value keyed the same way a map literal would" do
    assert Parallel.run(a: fn -> 1 end, b: fn -> 2 end) == %{a: 1, b: 2}
  end

  test "runs jobs in their own process, not the caller's" do
    caller = self()

    %{pid: pid} = Parallel.run(pid: fn -> self() end)

    assert pid != caller
  end

  test "a job can use the caller's sandboxed database connection" do
    assert %{count: 0} =
             Parallel.run(
               count: fn -> WebAnalytics.Repo.aggregate(WebAnalytics.Sites.Site, :count) end
             )
  end
end
