# lib/web_analytics_web/live

- `dashboard_live.ex` / `.html.heex` — the per-site customer dashboard. All view state lives in the query string, so any view is a shareable URL.
- `admin_live.ex` / `.html.heex` — the operator's cross-account view of the whole deployment, behind the admin flag.
- `getting_started_live.ex` / `.html.heex` — the standalone "get data flowing" instructions page, split out so neither an account with traffic nor one without has to scroll past content meant for the other.
- `reload_on_deploy.ex` — reloads a long-lived open tab after the server redeploys, so it isn't left running stale markup against a server that's moved on.
- `user_live/` — authentication LiveViews (login, registration, confirmation, settings).
