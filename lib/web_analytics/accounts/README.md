# lib/web_analytics/accounts

- `scope.ex` — `WebAnalytics.Accounts.Scope`, the struct threaded through context calls to say who's calling (which user, if any, and whether they're an admin) — see the `current_scope` conventions in `AGENTS.md`.
- `user.ex` — the `User` schema and its changesets (registration, email change, password change).
- `user_token.ex` — login tokens, session tokens, and email-change tokens, each hashed before storage.
- `user_notifier.ex` — builds and sends the account emails (confirmation, password reset, email change) through `WebAnalytics.Mailer`.
