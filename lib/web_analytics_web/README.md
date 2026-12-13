# lib/web_analytics_web

Everything that talks to the outside world.

- `controllers/` — HTTP controllers: the public landing pages, the tracker/collector/ping endpoints, account provisioning, the MCP HTTP transport.
- `live/` — LiveViews: the customer dashboard, the admin cross-account dashboard, auth pages, the getting-started page.
- `components/` — shared UI building blocks (core components, dashboard-specific components, the integration snippet shown on both landing pages and the dashboard) and layouts.
- `mcp/` — the Model Context Protocol server: this product's data exposed as tools an AI assistant can call.
- `plugs/` — cross-cutting HTTP concerns: CORS, beacon body parsing, crawler visit reporting.
- `router.ex` — route definitions and pipelines.
- `endpoint.ex` — the Phoenix endpoint.
- `account_provisioning.ex` — the self-service account-creation flow shared by the HTTP API and the MCP tool.
- `client_ip.ex` — extracts a request's real client IP, accounting for trusted proxy headers.
- `telemetry.ex` — `:telemetry` metrics/reporters.
- `user_auth.ex` — the `phx.gen.auth`-generated authentication plugs and `on_mount` hooks.

## See it live

- [Seriously Simple Analytics](https://seriouslysimpleanalytics.com/): the service this code runs
- [analytics MCP server](https://seriouslysimpleanalytics.com/analytics-mcp-server): the same numbers, for an AI assistant
