# priv/repo

- `migrations/` — Ecto schema migrations, in order.
- `seeds.exs` — generates demo traffic for the dashboard (`mix run priv/repo/seeds.exs`). Pushes everything through the real ingest pipeline rather than inserting rows directly, so seeded data exercises the same normalization, rollup and classification paths as live traffic, including a deliberate minority of anomalous sessions.
