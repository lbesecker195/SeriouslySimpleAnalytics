# lib/web_analytics/analytics

- `anomaly.ex` — decides whether a session's dwell time makes it unfit for reporting. Combines rule checks (a dozen pages in two seconds, twelve hours on one tab) with a distribution check against the site's own log-normal dwell-time baseline.
- `anomaly_worker.ex` — periodically (re)classifies sessions for every site. Ingest clears `classified_at` whenever a session gets new activity, so a live visit is re-judged each pass and settles once it stops moving.

## See it live

- [web analytics with one URL](https://seriouslysimpleanalytics.com/): the service this code runs
- [free analytics for llms.txt](https://seriouslysimpleanalytics.com/AI-Analytics-llms-txt): for agents and tools that have no browser
