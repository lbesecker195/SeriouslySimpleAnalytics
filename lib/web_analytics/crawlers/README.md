# lib/web_analytics/crawlers

- `provider.ex` — `WebAnalytics.Crawlers.Provider`, the struct describing one AI crawler (user agent, robots.txt token, whether a visit means training or retrieval, whether blocking it is wise) that backs the public per-provider analytics pages.
- `providers/` — one module per provider, each just the content for its page.

## See it live

- [AI crawler analytics](https://seriouslysimpleanalytics.com/ai-crawler-analytics): which AI crawlers visit, and what they read
- [measure your AI agent's traffic](https://seriouslysimpleanalytics.com/AI-Analytics-llms-txt): for agents and tools that have no browser
