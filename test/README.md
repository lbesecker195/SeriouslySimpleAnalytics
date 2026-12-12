# test

- `support/` — shared test infrastructure: `ConnCase`, `DataCase`, fixtures, and an in-memory MaxMind-DB builder.
- `web_analytics/` — tests for the domain layer, mirroring `lib/web_analytics/`.
- `web_analytics_web/` — tests for controllers, LiveViews and plugs, mirroring `lib/web_analytics_web/`.
- `test_helper.exs` — `ExUnit.start()` and shared setup.
