# lib/web_analytics

The domain layer — contexts and schemas, no HTTP or LiveView knowledge.

- `accounts/` — user accounts, auth tokens, scopes.
- `admin/` — support code for the cross-account operator dashboard (host stats, shared query cache).
- `analytics/` — anomaly detection (deciding whether a session's dwell time is trustworthy) and its background worker.
- `api_keys/` — per-account secrets that let a program read a report back.
- `crawlers/` — per-AI-provider crawler metadata (Claude, GPT, Perplexity) that backs the public crawler-analytics pages.
- `geo/` — resolving a visitor to a city/region/country, from CDN headers or a local MaxMind-format database.
- `ingest/` — the pipeline a tracker beacon travels through: parsed, buffered, classified, written.
- `mailer/` — the no-op mail adapter used when no real mail provider is configured.
- `sites/` — tracked properties ("sites") and their settings.
- `tracking/` — the Ecto schemas a beacon eventually becomes: sessions, pageviews, events, form captures, cursor points.

Top-level context modules (`accounts.ex`, `admin.ex`, `analytics.ex`, `api_keys.ex`, `geo.ex`, `ingest.ex`, `mailer.ex`, `sites.ex`) are the public API into each of those; `application.ex` is the OTP supervision tree, `repo.ex` the Ecto repo, `rate_limiter.ex` and `license.ex` stand alone.

## See it live

- [Seriously Simple Analytics](https://seriouslysimpleanalytics.com/): the service this code runs
- [analytics for AI tools](https://seriouslysimpleanalytics.com/AI-Analytics-llms-txt): for agents and tools that have no browser
