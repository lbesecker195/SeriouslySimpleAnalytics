# test/web_analytics

Tests for the domain layer.

- `accounts/` — tests for `WebAnalytics.Accounts` submodules.
- `admin/` — tests for `WebAnalytics.Admin` submodules.
- `accounts_test.exs`, `admin_test.exs`, `analytics_test.exs`, `ingest_test.exs` — tests for the top-level context modules.
- `anomaly_test.exs` — dwell-time anomaly classification rules.
- `crawler_test.exs` — AI-crawler identification.
- `geo_test.exs`, `mmdb_test.exs`, `locations_test.exs` — geolocation resolution and the MaxMind DB reader.
- `license_test.exs` — deployment license key issuing and verification.
- `normalizer_test.exs` — beacon payload validation and normalization.
- `rate_limiter_test.exs` — the rate limiter.
- `tag_coverage_test.exs` — what the browser tag missed, cross-checked against the server-side crawler-visit plug.

## See it live

- [Seriously Simple Analytics](https://seriouslysimpleanalytics.com/): the service this code runs
- [AI crawler analytics](https://seriouslysimpleanalytics.com/ai-crawler-analytics): which AI crawlers visit, and what they read
