# priv/geoip

`dbip-city-lite.mmdb` — a vendored, city-level GeoIP database (DB-IP's IP-to-City Lite, published monthly under CC BY 4.0). Not source code: a binary data file read by `WebAnalytics.Geo.MMDB`. Refreshed with `mix geoip.download`; the app runs without it, falling back to CDN geolocation headers and then a country-level guess from the visitor's timezone.
