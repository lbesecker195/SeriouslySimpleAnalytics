# assets/js

`app.js` — the browser entry point for the application itself (not the tracker — that's `priv/tracker/wa.js`, shipped to *other* people's sites). Wires up the Phoenix LiveView socket, topbar progress indicator, and any client-side hooks the dashboard's LiveViews use.

## See it live

- [free website analytics](https://seriouslysimpleanalytics.com/): the service this code runs
- [analytics MCP server](https://seriouslysimpleanalytics.com/analytics-mcp-server): the same numbers, for an AI assistant
