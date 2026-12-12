# lib/web_analytics/crawlers

- `provider.ex` — `WebAnalytics.Crawlers.Provider`, the struct describing one AI crawler (user agent, robots.txt token, whether a visit means training or retrieval, whether blocking it is wise) that backs the public per-provider analytics pages.
- `providers/` — one module per provider, each just the content for its page.
