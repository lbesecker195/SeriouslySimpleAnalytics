# config

Standard Phoenix config split by when it runs, not by environment alone:

- `config.exs` — base config, compiled in, shared by every environment.
- `dev.exs` — local development: database credentials from `PGUSER`/`PGPASSWORD`/`$USER`, watchers, live reload.
- `test.exs` — test-only overrides (fast bcrypt rounds, test database).
- `prod.exs` — compile-time production config, plus the digested-assets cache manifest path.
- `runtime.exs` — read after compilation, right before boot. This is where real secrets and environment variables (database URL, mail credentials, `SSA_ACCOUNT_ID`-style settings) are read, since compile-time config can't see a release's actual deployment environment.
- `license.exs` — the licensor's public key, written once by `mix ssa.license keygen`. Safe to commit: it only verifies signatures, it can't create them. The private key never lives here.

## See it live

- [Seriously Simple Analytics](https://seriouslysimpleanalytics.com/): the service this code runs
- [llms.txt](https://seriouslysimpleanalytics.com/llms.txt): how an agent sets this up by itself
