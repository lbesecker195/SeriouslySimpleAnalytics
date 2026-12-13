# lib/web_analytics/sites

- `site.ex` — the `Site` schema: a tracked property. Its `key` is public (it ships inside the JS snippet) and identifies a site without granting anything beyond the right to send it events.
- `cache.ex` — an ETS-backed `site key => %Site{}` cache, owned by its own GenServer so the table dies with the process rather than leaking across restarts.

## See it live

- [web analytics with one URL](https://seriouslysimpleanalytics.com/): the service this code runs
- [sign up for free analytics](https://seriouslysimpleanalytics.com/users/register): a new account
