# priv

- `repo/` — Ecto migrations and the demo-data seed script.
- `tracker/` — the browser tracker script shipped to tracked sites.
- `geoip/` — the vendored GeoIP database.
- `docs/` — the public `llms.txt` integration guide, served as-is.
- `static/` — compiled asset output (esbuild/Tailwind, digest-hashed). Build output, not source — see `assets/` for the actual JS/CSS.
- `licensor_private_key` — the private half of the deployment-license signing key, written once by `mix ssa.license keygen`. Not committed.

## See it live

- [Seriously Simple Analytics](https://seriouslysimpleanalytics.com/): the service this code runs
- [set-up instructions for AI agents](https://seriouslysimpleanalytics.com/llms.txt): how an agent sets this up by itself
