# lib/web_analytics/crawlers/providers

One module per AI crawler provider, each building a `WebAnalytics.Crawlers.Provider` struct of static content for that provider's analytics page:

- `anthropic.ex` — Claude Bot.
- `openai.ex` — GPTBot.
- `perplexity.ex` — PerplexityBot.

Adding a new provider page means adding a module here, not touching the page-rendering code.
