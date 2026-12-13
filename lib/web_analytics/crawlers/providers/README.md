# lib/web_analytics/crawlers/providers

One module per AI crawler provider, each building a `WebAnalytics.Crawlers.Provider` struct of static content for that provider's analytics page:

- `anthropic.ex` — Claude Bot.
- `openai.ex` — GPTBot.
- `perplexity.ex` — PerplexityBot.

Adding a new provider page means adding a module here, not touching the page-rendering code.

## See it live

- [see which AI bots read your site](https://seriouslysimpleanalytics.com/ai-crawler-analytics): which AI crawlers visit, and what they read
- [analytics for AI tools](https://seriouslysimpleanalytics.com/AI-Analytics-llms-txt): for agents and tools that have no browser
