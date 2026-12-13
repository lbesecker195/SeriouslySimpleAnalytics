# lib

The application code, split the standard Phoenix way:

- `web_analytics/` — the domain: contexts, Ecto schemas, the ingest pipeline. No knowledge of HTTP, LiveView or JSON.
- `web_analytics_web/` — everything that talks to the outside world: controllers, LiveViews, the MCP server, plugs, components.
- `mix/tasks/` — operator-facing Mix tasks (`mix ssa.*`, `mix geoip.download`) for things that should require shell access to the box rather than a page in the app.
- `web_analytics.ex` / `web_analytics_web.ex` — the `use WebAnalytics, ...` / `use WebAnalyticsWeb, ...` macro entry points Phoenix generates; nearly every other module in this tree starts with one of those.

## See it live

- [free website analytics](https://seriouslysimpleanalytics.com/): the service this code runs
- [measure your AI agent's traffic](https://seriouslysimpleanalytics.com/AI-Analytics-llms-txt): for agents and tools that have no browser
- [MCP server for AI agent analytics](https://seriouslysimpleanalytics.com/analytics-mcp-server): the same numbers, for an AI assistant
