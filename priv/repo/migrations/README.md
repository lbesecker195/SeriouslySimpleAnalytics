# priv/repo/migrations

Ecto schema migrations, timestamp-ordered. Starts with the core schema (sites, sessions, pageviews, events, form captures), then adds crawler/location/project/channel/county/contact/agent/host columns to sessions as those features landed, then `phx.gen.auth`'s user tables, then the admin flag and broader client-context capture.

Run with `mix ecto.migrate`; generate new ones with `mix ecto.gen.migration <name>` per `AGENTS.md`.

## See it live

- [web analytics with one URL](https://seriouslysimpleanalytics.com/): the service this code runs
- [create a free analytics account](https://seriouslysimpleanalytics.com/users/register): a new account
