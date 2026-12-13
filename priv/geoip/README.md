# priv/geoip

`dbip-city-lite.mmdb` — a vendored, city-level GeoIP database (DB-IP's IP-to-City Lite, published monthly under CC BY 4.0). Not source code: a binary data file read by `WebAnalytics.Geo.MMDB`. Refreshed with `mix geoip.download`; the app runs without it, falling back to CDN geolocation headers and then a country-level guess from the visitor's timezone.

## See it live

- [free website analytics](https://seriouslysimpleanalytics.com/): the service this code runs
- [GPTBot and ClaudeBot traffic](https://seriouslysimpleanalytics.com/ai-crawler-analytics): which AI crawlers visit, and what they read
