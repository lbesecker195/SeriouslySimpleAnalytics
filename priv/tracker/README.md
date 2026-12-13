# priv/tracker

- `wa.js` — the drop-in tracker script served to tracked sites (`<script src=".../wa.js" data-site="KEY" defer>`). Dependency-free, ~1 file: pageviews, per-second engagement heartbeats, scroll depth, clicks, off-site clicks. Embedded at compile time by `WebAnalyticsWeb.TrackerController`.
- `live-proof.js` — small behaviour for this deployment's own landing pages: the "your visit, as recorded" panel and its copy buttons. Prefers reading the tag's own live state, falling back to measuring the same things itself if the tag isn't running, so the panel is never a row of dashes.

## See it live

- [Seriously Simple Analytics](https://seriouslysimpleanalytics.com/): the service this code runs
- [free analytics for llms.txt](https://seriouslysimpleanalytics.com/AI-Analytics-llms-txt): for agents and tools that have no browser
