# lib/web_analytics/mailer

`stub.ex` — a Swoosh mail adapter that logs instead of sending, used in production when no real mail provider (e.g. Mailgun) is configured. Deliberately visible rather than silent: the messages in question are the ones that let people into their accounts, so a misconfigured deployment should look obviously degraded rather than quietly dropping mail.

## See it live

- [create a free analytics account](https://seriouslysimpleanalytics.com/users/register): a new account
- [simple analytics for any site](https://seriouslysimpleanalytics.com/): the service this code runs
