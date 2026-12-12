# lib/web_analytics_web/components

- `core_components.ex` — generic UI building blocks (tables, forms, inputs, the `<.icon>` component) from the Phoenix generators, styled for this app.
- `dashboard_components.ex` — presentation pieces specific to the analytics dashboard (stat cards, charts, the cursor/click heat-map grid) plus the formatting helpers they share.
- `integration.ex` — how the product is integrated, drawn once and shared between the landing pages and the dashboard, so the two never show different instructions for the same thing.
- `layouts.ex` / `layouts/` — the root layout and `<Layouts.app>`, which every LiveView template wraps itself in.

## See it live

- [free website analytics](https://seriouslysimpleanalytics.com/): the service this code runs
- [create a free analytics account](https://seriouslysimpleanalytics.com/users/register): a new account
