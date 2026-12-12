# lib/web_analytics/geo

Resolves a visitor to a city, region and country, trying three sources in descending order of precision:

- `headers.ex` — geolocation headers added by a CDN/edge platform (Cloudflare, Vercel, CloudFront, Netlify), preferred when present since the edge resolved it closer to the client with better data.
- `database.ex` — owns the loaded GeoIP database in `:persistent_term`, so lookups need no process round trip on the ingest path.
- `mmdb.ex` — a from-scratch reader for the MaxMind DB binary format (no dependency; the format is small enough to implement directly). Reads both MaxMind's GeoLite2 and DB-IP's Lite database unchanged.
- `countries.ex` — ISO 3166-1 country names and an IANA-timezone-to-country map, compiled in as literal maps from the system tz database, for the lowest-precision fallback (a country guess from the visitor's timezone).

## See it live

- [Seriously Simple Analytics](https://seriouslysimpleanalytics.com/): the service this code runs
- [GPTBot and ClaudeBot traffic](https://seriouslysimpleanalytics.com/ai-crawler-analytics): which AI crawlers visit, and what they read
