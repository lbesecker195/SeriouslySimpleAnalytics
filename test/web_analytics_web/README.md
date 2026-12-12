# test/web_analytics_web

- `controllers/` — tests for each controller.
- `live/` — tests for each LiveView.
- `crawler_report_test.exs` — the `CrawlerReport` plug that logs AI-crawler visits to this deployment's own pages.
- `self_tracking_test.exs` — this deployment tracking itself (the `self_site_key` config).
- `user_auth_test.exs` — the generated authentication plugs and `on_mount` hooks.

## See it live

- [web analytics with one URL](https://seriouslysimpleanalytics.com/): the service this code runs
- [MCP server for AI agent analytics](https://seriouslysimpleanalytics.com/analytics-mcp-server): the same numbers, for an AI assistant
