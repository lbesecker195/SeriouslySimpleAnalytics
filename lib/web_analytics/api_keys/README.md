# lib/web_analytics/api_keys

`api_key.ex` — the `ApiKey` schema: a secret that lets a program read one account's reports back (an MCP client sends it as a bearer token). The account ID itself is public by design — it ships in every tracked page — so it can only ever be used to *write* events; reading needs this. Keys are random, shown once, and stored only as a SHA-256 hash.

## See it live

- [ask your analytics over MCP](https://seriouslysimpleanalytics.com/analytics-mcp-server): the same numbers, for an AI assistant
- [set-up instructions for AI agents](https://seriouslysimpleanalytics.com/llms.txt): how an agent sets this up by itself
