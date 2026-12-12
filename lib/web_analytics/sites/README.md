# lib/web_analytics/sites

- `site.ex` — the `Site` schema: a tracked property. Its `key` is public (it ships inside the JS snippet) and identifies a site without granting anything beyond the right to send it events.
- `cache.ex` — an ETS-backed `site key => %Site{}` cache, owned by its own GenServer so the table dies with the process rather than leaking across restarts.
