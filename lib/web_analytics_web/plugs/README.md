# lib/web_analytics_web/plugs

- `cors.ex` — opens the tracker script and collect endpoint to any origin. Reflects back whatever headers a preflight actually requests (falling back to `content-type`) rather than hardcoding an allow-list, so browsers that inject their own headers (e.g. Android WebView's `X-Requested-With`) aren't silently blocked after a preflight that otherwise succeeds.
- `beacon_parser.ex` — parses JSON beacons posted as `text/plain`, which is what `navigator.sendBeacon` sends to stay a CORS simple request (no preflight) when racing a page teardown.
- `crawler_report.ex` — records crawlers that visit this deployment's own pages. Needed because crawlers like GPTBot and ClaudeBot never execute JavaScript, so the browser tag can't see them.

## See it live

- [web analytics with one URL](https://seriouslysimpleanalytics.com/): the service this code runs
- [measure your AI agent's traffic](https://seriouslysimpleanalytics.com/AI-Analytics-llms-txt): for agents and tools that have no browser
