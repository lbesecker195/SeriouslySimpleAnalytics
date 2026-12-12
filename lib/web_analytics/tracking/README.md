# lib/web_analytics/tracking

The Ecto schemas a beacon eventually becomes:

- `session.ex` — one visit, rolled up continuously from heartbeats rather than rebuilt from raw events, so the dashboard reads totals without aggregating.
- `pageview.ex` — a single page within a session; `from_*`/`to_*` fields are denormalized hops so flow (path-to-path, title-to-title) can be read without a self join.
- `event.ex` — an auto-captured interaction, mostly clicks; element identity is split into `el_id`, `classes` and `selector` so clicks can be grouped by any of them.
- `form_capture.ex` — a form the visitor touched, recorded on submit and on abandonment.
- `cursor_point.ex` — mouse-movement density for one page view, pre-bucketed into a grid at ingest time; one row per `(pageview, bucket_x, bucket_y)` rather than one row per raw sample.

## See it live

- [measure your AI agent's traffic](https://seriouslysimpleanalytics.com/AI-Analytics-llms-txt): for agents and tools that have no browser
- [llms.txt](https://seriouslysimpleanalytics.com/llms.txt): how an agent sets this up by itself
