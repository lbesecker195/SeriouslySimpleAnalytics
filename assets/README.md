# assets

Frontend source, bundled by esbuild and Tailwind into `priv/static/assets` (not checked in — see that directory's own notes under `priv/static`).

- `css/` — the app's own Tailwind entry point.
- `js/` — the app's own JavaScript entry point (Phoenix LiveView socket setup, hooks).
- `vendor/` — small vendored third-party scripts, checked in directly rather than pulled through a package manager.
- `tsconfig.json` — editor/type-checking config for the JS, not part of the build itself.
- `AI-Agent-Analytics.png` — an image used on the marketing pages.

## See it live

- [web analytics with one URL](https://seriouslysimpleanalytics.com/): the service this code runs
- [create a free analytics account](https://seriouslysimpleanalytics.com/users/register): a new account
