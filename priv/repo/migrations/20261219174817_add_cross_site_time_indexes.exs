defmodule WebAnalytics.Repo.Migrations.AddCrossSiteTimeIndexes do
  use Ecto.Migration

  # Every existing index on these tables leads with site_id, because almost
  # every query is scoped to one account. The admin dashboard is the one
  # reader that is not — it asks "who is active across the whole deployment
  # right now", with no site_id to filter on — so none of those indexes help
  # it, and at 9M+ sessions that query was a 3.9 second sequential scan of the
  # entire table, run on every ten-second tick. These serve exactly that
  # cross-site, time-bounded access pattern.
  #
  # Concurrent, and the migration excluded from the usual transaction and
  # migration lock, so building them does not hold up ingest writes to the
  # same tables while they run.
  @disable_ddl_transaction true
  @disable_migration_lock true

  def change do
    create index(:sessions, [:last_seen_at], concurrently: true)
    create index(:sessions, [:started_at], concurrently: true)
    create index(:pageviews, [:entered_at], concurrently: true)
    create index(:events, [:occurred_at], concurrently: true)
  end
end
