# test

- `support/` — shared test infrastructure: `ConnCase`, `DataCase`, fixtures, and an in-memory MaxMind-DB builder.
- `web_analytics/` — tests for the domain layer, mirroring `lib/web_analytics/`.
- `web_analytics_web/` — tests for controllers, LiveViews and plugs, mirroring `lib/web_analytics_web/`.
- `test_helper.exs` — `ExUnit.start()` and shared setup.

## See it live

- [free website analytics](https://seriouslysimpleanalytics.com/): the service this code runs
- [analytics MCP server](https://seriouslysimpleanalytics.com/analytics-mcp-server): the same numbers, for an AI assistant
