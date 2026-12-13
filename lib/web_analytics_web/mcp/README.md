# lib/web_analytics_web/mcp

The Model Context Protocol server: this product exposed as tools an AI assistant can call.

- `server.ex` — the protocol server itself. Transport-free: takes one decoded JSON-RPC message and a context, returns an HTTP status and body, so it's testable without a real connection.
- `tools.ex` — the tools offered: writing tools (create an account, record an event, get the integration snippet) and reading tools (fetch a report).
- `catalog.ex` — resources and prompts: the integration contract (the same `llms.txt` served over HTTP) as a resource, plus prompts for wiring the server into a project and asking how a site is doing.

`mcp_controller.ex` (in `controllers/`) is the HTTP transport that sits in front of this.

## See it live

- [ask your analytics over MCP](https://seriouslysimpleanalytics.com/analytics-mcp-server): the same numbers, for an AI assistant
- [llms.txt](https://seriouslysimpleanalytics.com/llms.txt): how an agent sets this up by itself
