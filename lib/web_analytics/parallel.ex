defmodule WebAnalytics.Parallel do
  @moduledoc """
  Runs independent queries concurrently instead of one after another on the
  same connection. A caller with a handful of unrelated queries pays for the
  slowest one rather than their sum.
  """

  @doc """
  Takes a list of `{key, fun}` pairs and returns `%{key => fun.()}`, with each
  `fun` run in its own process.
  """
  def run(jobs) do
    owner = self()

    jobs
    |> Task.async_stream(
      fn {key, fun} ->
        allow_sandbox(owner)
        {key, fun.()}
      end,
      timeout: :infinity
    )
    |> Map.new(fn {:ok, pair} -> pair end)
  end

  # A task spawned to run a query needs the test's sandboxed connection
  # explicitly shared with it. Outside test the repo's pool is never the
  # Sandbox adapter, so this does nothing.
  defp allow_sandbox(owner) do
    if WebAnalytics.Repo.config()[:pool] == Ecto.Adapters.SQL.Sandbox do
      Ecto.Adapters.SQL.Sandbox.allow(WebAnalytics.Repo, owner, self())
    end
  end
end
