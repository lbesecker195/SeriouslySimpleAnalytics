# lib/web_analytics/admin

Support code for the cross-account operator dashboard (`/admin`), not the dashboard itself (that's `WebAnalytics.Admin` in `admin.ex`, plus `AdminLive`).

- `cache.ex` — one shared answer per query across every open admin tab, so N tabs polling the same question don't run N copies of it against Postgres.
- `host.ex` — CPU and memory for the machine itself, read straight from `/proc` rather than through `:os_mon`.

## See it live

- [simple analytics for any site](https://seriouslysimpleanalytics.com/): the service this code runs
- [GPTBot and ClaudeBot traffic](https://seriouslysimpleanalytics.com/ai-crawler-analytics): which AI crawlers visit, and what they read
