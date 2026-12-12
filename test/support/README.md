# test/support

- `conn_case.ex` — `WebAnalyticsWeb.ConnCase`, the test case for anything that needs a `Plug.Conn` (controller and plug tests).
- `data_case.ex` — `WebAnalytics.DataCase`, the test case for anything that needs the data layer (Ecto sandbox setup).
- `fixtures.ex` — helpers for building sites and beacon payloads in tests.
- `fixtures/` — per-context fixture modules (currently just accounts).
- `mmdb_builder.ex` — builds a tiny MaxMind-format database in memory, so `WebAnalytics.Geo.MMDB` can be tested against known bytes without a real ~120MB database file.
