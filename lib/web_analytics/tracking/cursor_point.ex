defmodule WebAnalytics.Tracking.CursorPoint do
  @moduledoc """
  Mouse-movement density for one page view, bucketed into a grid at ingest
  time (see `WebAnalytics.Ingest.Processor`). One row per `(pageview, bucket_x,
  bucket_y)` with `count` incremented on every beacon that samples that cell,
  rather than one row per sample.
  """
  use Ecto.Schema

  # The grid both the ingest side (bucketing a sample) and the read side
  # (bucketing a click, for the layer that reuses `events` instead of this
  # table) must agree on, so the two heatmap layers line up.
  @grid 20

  @doc "Buckets per axis. Same grid clicks are bucketed into at read time."
  def grid, do: @grid

  schema "cursor_points" do
    belongs_to :site, WebAnalytics.Sites.Site
    belongs_to :session, WebAnalytics.Tracking.Session
    belongs_to :pageview, WebAnalytics.Tracking.Pageview

    field :path, :string
    field :bucket_x, :integer
    field :bucket_y, :integer
    field :count, :integer, default: 0

    timestamps(type: :utc_datetime_usec)
  end
end
