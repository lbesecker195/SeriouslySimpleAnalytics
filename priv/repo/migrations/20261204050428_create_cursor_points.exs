defmodule WebAnalytics.Repo.Migrations.CreateCursorPoints do
  use Ecto.Migration

  def change do
    # Mouse-movement density, pre-bucketed at ingest time into a 20x20 grid
    # (percent of viewport width by percent of page height) so the heatmap
    # reads off a GROUP BY SUM rather than scanning raw samples. Click density
    # reuses the existing `events` table instead of a second copy of the same
    # idea — it already carries a position on every click.
    create table(:cursor_points) do
      add :site_id, references(:sites, on_delete: :delete_all), null: false
      add :session_id, references(:sessions, on_delete: :delete_all), null: false
      add :pageview_id, references(:pageviews, on_delete: :delete_all), null: false

      # Denormalised like events.path, so the aggregate-by-page query never
      # has to join back to pageviews.
      add :path, :string, null: false

      add :bucket_x, :integer, null: false
      add :bucket_y, :integer, null: false
      add :count, :integer, null: false, default: 0

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:cursor_points, [:pageview_id, :bucket_x, :bucket_y])
    create index(:cursor_points, [:site_id, :path])
    create index(:cursor_points, [:session_id])
  end
end
