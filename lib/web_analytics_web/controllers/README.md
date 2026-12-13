# lib/web_analytics_web/controllers

- `tracker_controller.ex` — serves `wa.js`, embedded at compile time from `priv/tracker/wa.js` so editing it recompiles this module.
- `collect_controller.ex` — the beacon endpoint. Unauthenticated, always answers 204 regardless of whether the site key was real, so the response never leaks which keys exist.
- `ping_controller.ex` — the one-URL event API (`GET /api/ping`) for integrations that can't post a JSON body.
- `account_controller.ex` — self-service account creation for agents (`POST /api/v1/accounts`).
- `landing_controller.ex` / `landing_html.ex` / `landing_html/` — the public marketing pages and the machine-readable `llms.txt` integration guide.
- `provider_controller.ex` / `provider_html.ex` / `provider_html/` — the per-AI-crawler-provider analytics pages, built from `WebAnalytics.Crawlers.Provider` structs.
- `mcp_controller.ex` — the MCP server's Streamable HTTP transport at `/mcp`.
- `user_session_controller.ex` — login/logout.
- `error_html.ex` / `error_json.ex` — standard Phoenix error-view rendering.

## See it live

- [web analytics with one URL](https://seriouslysimpleanalytics.com/): the service this code runs
- [set-up instructions for AI agents](https://seriouslysimpleanalytics.com/llms.txt): how an agent sets this up by itself
