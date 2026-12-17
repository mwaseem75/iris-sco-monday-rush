# WhatsApp channel

Messages go through the WhatsApp Business Cloud API, or through a local stand-in. This project is
not made or endorsed by Meta or WhatsApp. Live mode has not been tested.

## Reusing the classes

Nothing in `MondayRush.WhatsApp` knows about Monday Rush, so the package can go into another
production.

| Class | Role |
|---|---|
| `OutboundAdapter` | `SendText(to, text)` and `SendTemplate(to, name, language, params)`. Settings: server, port, HTTPS, SSL configuration, base path, API version, credentials, retries |
| `Operation` | takes `TextRequest` and `TemplateRequest`, answers `SendResponse` with the message id |
| `InboundService` | turns a webhook body into one `InboundMessage` per message and sends it to `TargetConfigName`. Only `AllowedSenders` get through. Status callbacks are counted |
| `Webhook` | REST dispatch class: `GET` handshake, `POST` with the `X-Hub-Signature-256` check. Subclass it and change `SERVICE` if the item has another name |

To use them elsewhere: add the operation and the service to your production, point
`TargetConfigName` at your process, create two credentials entries (phone number id and access
token; verify token and app secret) and a web application without a login whose dispatch class is
`Webhook`. That application needs read and write on the namespace database and read on the database
that holds credential passwords (`MondayRush.Setup.WebhookApp` shows how). Counts and seen message
ids are kept in `^MondayRush.WhatsApp`.

A send is retried after a connection failure, HTTP 429 or a 5xx answer. If an answer gets lost
after the API accepted a message, the retry sends it twice.

## Monday Rush on top

`MondayRush.WhatsAppCommands` (business process) answers Sam and sends pushed messages;
`MondayRush.WhatsAppGate` is the way in for the REST class and the tasks. Settings live in
`^MondayRush("whatsapp")` and are applied to the production item settings.

| Setting (`POST /monday-rush/whatsapp/settings`) | Meaning |
|---|---|
| `mode` | `off` (default), `mock` or `live` |
| `samNumber` | live only: digits with country code, no plus sign |
| `briefingTime` | `HH:MM` in UTC, the container's clock, not Sam's local time; empty suspends the task `MondayRush WhatsApp briefing` |
| `template` | name of an approved template with one body value; pushed messages then use it |

**Commands:** `BRIEF`, `ACTIONS`, `APPROVE 1`, `DISMISS 2`, `SNOOZE 3` (3 days) or `SNOOZE 3 7`,
`CHANGES`, `ORDERS`, `ORDER 6b5b39c2`, `UNDO`, `LOG` and `HELP`. A number means a line of the list last sent to that chat, and every list ends with a tag
such as `List 7`. Add it to be safe: `APPROVE 2 L7` does nothing if another list has arrived since,
and the current one is sent instead. Without a tag the number is taken from the current list, and
the answer names the action.

**Undo and the log:** `UNDO` takes back the newest decision that is not undone, whether it was made on the
phone or on the page. The action waits for Sam again, its SCO issue goes back the way it was, and a snooze
date is cleared. The answer is one line, for example `Undone: Approved (1) Reorder 11,136 Dark Chocolate Santas
(PART008) is waiting again.` Asking again says `There is nothing to undo.`, and an action that has left the plan since
answers `That action is no longer on the list.` and changes nothing. `LOG` lists the last 5 decisions, newest first,
one line each with the time (UTC), the decision, the action, the channel (`page` or `phone`) and `undone` where it applies.
The page shows the same list under "Decisions today" (the newest five, times in UTC like the phone), and `GET /decisions` returns the last 200. The stand-in has quick buttons for `BRIEF`, `ACTIONS`, `APPROVE 1`, `UNDO`, `LOG` and `HELP`.

**What-if and holds:** `WHATIF Ribbon 3` runs the plan with that supplier (an id such as `SUP-0004`,
a name or part of one) 3 days late, from 0 to 14 days. The answer gives the baskets that can still be
packed, the change, the revenue at risk and the first basket to fail with the limiting part. A wrong
supplier or number gets a short message with an example. `HOLD 7af6f84a` puts the lot whose id starts
with those characters (at least 6) on quality hold and `RELEASE 7af6f84a` lifts it. Both answer in two
lines: what happened to the lot, and what it did to the plan. Holding a held lot or releasing a lot that
is not held says so and changes nothing. They are in `HELP`, and they change the plan for everyone, just
as the Hold button on the page does.

**Store orders:** `ORDERS` answers in four lines: how many open orders there are and their revenue, how many
ship now, ship later or are blocked, how many are already late and how many will miss their promise, and
(when something is blocked) the part that holds up the most revenue. `ORDER 59b1ba45` takes the first 6 or more
characters of an order id and answers in three lines: the verdict with the ship date, the promised date, and
the reason (the delivery it waits for, or the part it is short of). An id that matches nothing, or more than
one order, gets a one-line answer. Both stay well under 1,000 characters. On the contest data:

```
Store orders on 11 Dec 2026: 504 open, $46,321.
Ships now 185, ships later 319, blocked 0.
82 already late, 85 will miss their promise.
ORDER <id> explains one.

Order 59b1ba45, Hilltop General Store: ships 12 Dec 2026.
Promised 23 Jan 2027.
Waiting for a delivery from Cocoa Ridge Chocolatiers.
```

The rule behind the verdicts is in [PLANNING.md](PLANNING.md), under "Store orders".

**What changed:** `CHANGES` compares the plan with the one saved by "Mark as reviewed" on the page
(or `POST /monday-rush/reviewed`) and answers in two or three lines: packable baskets and revenue at risk
now against then, new or gone actions, holds, humidity. With nothing saved it says how to save one.
The `ACTIONS` list adds a "Why:" line under an action when the whole message still fits the 1,000
characters; otherwise the line is left out.

**Alerts:** the 10 minute sync sends one message for severity 1 actions and humidity alerts that
were not sent before, five actions at a time. The same thing is sent again only after its level
changed. Changing the mode forgets what was sent.

**Other numbers:** messages from numbers other than Sam's get 200, so the API does not send them
again. They are logged in the production's event log and counted
(`GET /monday-rush/whatsapp/status`). A bad or missing signature gets 403.

## Live mode

You need a Meta business account with a WhatsApp business number, its phone number id, an access
token, the app secret, and a public HTTPS address.

1. Management Portal, namespace `SC`, Interoperability, Configure, Credentials. Create
   `MondayRushWhatsApp` (user name: phone number id; password: access token) and
   `MondayRushWhatsAppWebhook` (user name: a verify token you choose; password: app secret).
2. Forward your public HTTPS address to the web port, for the path `/monday-rush-whatsapp/webhook`
   only. In the app's webhook settings enter that address and the verify token, and subscribe to
   `messages`.
3. `POST /monday-rush/whatsapp/settings` with `{"mode":"live","samNumber":"<digits>"}`.
4. The API delivers free text only within 24 hours of Sam's last message. For the scheduled
   briefing and the alerts, get a template with one body value approved and set `template`. A
   pushed briefing then carries one line with the top 3 actions, under 1000 characters, and says to
   reply `BRIEF` for the full list. Alerts are put on one line the same way.

## The stand-in

`tools/whatsapp-mock/mock.py` is a standard library Python script in a stock `python:3.12-alpine`
container (`whatsapp-mock` in `docker-compose.yml`). It imitates the send endpoint, shows what Sam
receives on `http://localhost:8089/` and posts Sam's replies to the webhook, signed, in the Cloud
API payload format. Its token, secret and number are fixed stand-ins that anyone can read in this
repository. In mock mode, whoever can reach the web port can therefore sign a message as Sam. Keep
mock mode on trusted machines.
