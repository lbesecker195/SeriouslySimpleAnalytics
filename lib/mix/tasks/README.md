# lib/mix/tasks

Operator-facing Mix tasks — things deliberately kept as shell commands rather than pages in the app, because they need access to the box, not just a logged-in session.

- `ssa.account.ex` — creates or lists analytics accounts.
- `ssa.admin.ex` — grants or revokes the admin flag that unlocks `/admin`.
- `ssa.license.ex` — generates, issues and checks deployment license keys.
- `ssa.login.ex` — prints a fresh sign-in link or sets a password from the shell, for when email can't be relied on.
- `geoip.download.ex` — fetches the free DB-IP city-level GeoIP database into `priv/geoip/` (gitignored, re-downloaded monthly).

Run `mix help <task_name>` for full usage on any of these.
