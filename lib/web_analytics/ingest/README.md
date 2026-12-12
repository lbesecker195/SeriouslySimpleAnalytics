# lib/web_analytics/ingest

The pipeline a tracker beacon travels through, in order:

- `normalizer.ex` — turns a raw, attacker-controlled beacon payload into validated, bounded internal events (every type coerced, every string truncated, malformed events dropped individually rather than failing the whole batch).
- `crawler.ex` — identifies automated traffic and what kind it is. Crawlers are their own dimension, not an anomaly — a real AI-crawler visit is interesting data, just not the same bucket as a human session.
- `user_agent.ex` — minimal UA classification, just enough to segment traffic and feed the `bot_ua` anomaly signal without a parser dependency.
- `collector.ex` — buffers incoming batches and flushes them to Postgres on a timer, so consecutive beacons from the same session merge into one write instead of one transaction per beacon.
- `processor.ex` — applies a normalized batch to Postgres: folds events into a single plan first, then one upsert per table, keyed so retried or duplicated beacons are idempotent.
- `ping.ex` — turns the one-URL event API's (`GET /api/ping`) query params into an ingest batch; shared with the MCP server's `track_event` tool so the two paths mean exactly the same thing.

## See it live

- [free analytics for llms.txt](https://seriouslysimpleanalytics.com/AI-Analytics-llms-txt): for agents and tools that have no browser
- [free website analytics](https://seriouslysimpleanalytics.com/): the service this code runs
