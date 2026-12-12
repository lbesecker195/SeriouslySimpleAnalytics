# lib

The application code, split the standard Phoenix way:

- `web_analytics/` — the domain: contexts, Ecto schemas, the ingest pipeline. No knowledge of HTTP, LiveView or JSON.
- `web_analytics_web/` — everything that talks to the outside world: controllers, LiveViews, the MCP server, plugs, components.
- `mix/tasks/` — operator-facing Mix tasks (`mix ssa.*`, `mix geoip.download`) for things that should require shell access to the box rather than a page in the app.
- `web_analytics.ex` / `web_analytics_web.ex` — the `use WebAnalytics, ...` / `use WebAnalyticsWeb, ...` macro entry points Phoenix generates; nearly every other module in this tree starts with one of those.
