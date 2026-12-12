# assets/js

`app.js` — the browser entry point for the application itself (not the tracker — that's `priv/tracker/wa.js`, shipped to *other* people's sites). Wires up the Phoenix LiveView socket, topbar progress indicator, and any client-side hooks the dashboard's LiveViews use.
