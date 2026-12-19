# WhatsApp channel

Messages go through the WhatsApp Business Cloud API, or through a local stand-in. This project is
not made or endorsed by Meta or WhatsApp. Sending the briefing and an alert to a real phone through Meta's Cloud API was verified live on Dec 18, 2026. Receiving
Sam's replies from Meta was not verified: no message events reached the webhook. Everything else (buttons, lists, decision
requests, the deputy) was tried on the stand-in only. A step-by-step setup guide is
in [WHATSAPP_SETUP.md](WHATSAPP_SETUP.md), a scripted morning on the stand-in in [SAMS_MONDAY.md](SAMS_MONDAY.md).

## Reusing the classes

Nothing in `MondayRush.WhatsApp` knows about Monday Rush, so the package can go into another
production. [samples/whatsapp-adapter](../samples/whatsapp-adapter/README.md) is a small production that uses
only these classes, and `scripts/adapter-sample-check.sh` proves it in a new empty namespace. What the package
needs from its surroundings is listed there.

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
| `decisionRequests`, `reminderMinutes`, `escalateMinutes`, `deputyNumber` | see [Decision requests](#decision-requests) |
| `templateButton` | empty by default. The text of the quick reply button the template has (at most 25 characters). With a template set as well, the pushed briefing carries that button and a tap on it comes back as `START`. See [Buttons and lists](#buttons-and-lists) |

**Commands:** `BRIEF`, `ACTIONS`, `APPROVE 1`, `DISMISS 2`, `SNOOZE 3` (3 days) or `SNOOZE 3 7`,
`CHANGES`, `ORDERS`, `ORDER 6b5b39c2`, `UNDO`, `LOG`, `MENU`, `NEXT` and `HELP`. A number means a line of the list last sent to that chat, and every list ends with a tag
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

## Buttons and lists

Besides text, the adapter sends reply buttons and list messages, and the service understands the
taps. Nothing changes for the typed commands: they answer with the same text as before, and the
buttons come through new commands only.

**What Sam sees.** `MENU` (or the button of the briefing template, below) sends a list message,
"Top actions", with the top 5 waiting actions as rows. Each row has a short title and a line such as
`Severity 1, $121,954 at stake`. Choosing a row sends the action as a card: the action text, one line
why, the decide-by line when it has one, and three buttons: Approve, Snooze 1 day and Dismiss. After a
decision the confirmation (the same words as for `APPROVE 1`, without the list line) comes with the buttons
Undo and Next action. `NEXT` sends the list again without the action just decided, `UNDO` takes the
decision back as always. The decision is recorded as a phone decision, in the log and on the page, and
the SCO issue follows as it does for a typed command.

**Id forms.** A button, a row or a typed command can name an action by its id instead of a list number,
which cannot drift when the plan moves: `APPROVE:<actionId>`, `DISMISS:<actionId>`, `SNOOZE:<actionId>:<days>`
(the days are optional, 3 by default) and `ACTION:<actionId>` for the card. Typed, `APPROVE REORDER-PART008`
works too, since an id has a dash in it and a list number does not. An id that is no longer in the plan answers
`That action is no longer on the list.` and changes nothing.

**Reply to a tap.** The service turns a tapped reply button, a chosen list row and a tapped template button
into one inbound message each, whose command text is the button id, the row id or the payload. The `context`
member that names the message the person answered is not used. Signature, allowed senders, the repeat
check and the counting of status callbacks are the same as for text.

**Limits.** The adapter keeps to the limits of the Cloud API and cuts longer texts with three dots:

| What | Limit |
|---|---|
| reply buttons | 3, title 20 characters, id 256 |
| body | 1024 characters |
| header, footer | 60 characters |
| list rows | 10 in all, title 24, description 72, row id 200 |
| section title, list button label | 24 and 20 characters |

More buttons or rows than that are refused with an error, and so are an id that is too long and two
buttons or rows with the same id. Like free text, these messages can only be sent within 24 hours of Sam's
last message.

**The Start button of the briefing.** Outside the 24 hour window only an approved template can start a
conversation. With `template` and `templateButton` both set, the pushed briefing is that template with a
quick reply button, and Sam's tap on it comes back with the payload `START`, which answers like `MENU`.
The tap also opens the 24 hour window, so the list and the cards that follow can be sent as normal messages.
With `templateButton` empty (the default) the pushed messages are exactly as before. The template and its
button text belong to the WhatsApp Business account: create the template with one quick reply button there,
and put its text in `templateButton`.

**Tested against.** The stand-in and the message formats in Meta's documentation. These messages have not
been tried against live WhatsApp, and templates with buttons need the approval of Meta first.

`HELP` lists `MENU` and `NEXT` as well.

## Decision requests

With `decisionRequests` on, a new severity 1 action no longer goes out as a line in the alert. It starts the
business process `MondayRush.WhatsAppDecision`, one run for each action, which looks after it until somebody
decides:

```
new severity 1 action
        |
   Send card ---------- Sam gets the card: the action, why, decide by, and Approve / Snooze / Dismiss
        |
   Wait for reminder -- a real delay of the process (reminderMinutes, 30 by default)
        |
   decided? yes --> Done (nothing is sent)
        | no
   Reminder ----------- one short text to Sam
        |
   Wait for escalation  the rest of escalateMinutes (60 by default, counted from the card)
        |
   decided? yes --> Done (nothing is sent)
        | no
   deputy set?  yes --> Escalate to deputy: a text with the action and what to reply
                no  --> a line in the log and in the trace, then Done
```

![The diagram of MondayRush.WhatsAppDecision in the Business Process Designer](img/production-decision-bpl.png)

At every wake-up the process asks whether the action still waits. An action that was approved, dismissed or
snoozed, on the page, through the API or by phone, ends the run at once, and an action that left the plan
does too. Each step is a message in the Message Viewer and the Visual Trace: the card, the two alarms, the
reminder and the deputy text.

| Setting | Meaning |
|---|---|
| `decisionRequests` | `false` by default. Only new severity 1 actions are affected, humidity alerts stay one line |
| `reminderMinutes`, `escalateMinutes` | minutes from the card to the reminder and to the deputy, 30 and 60 by default. The second wait is the difference, at least a second |
| `reminderSeconds`, `escalateSeconds` | for tests. When set they replace the minutes. `0` or empty clears them |
| `deputyNumber` | empty by default. Digits with the country code. The channel also accepts messages from it, so the deputy can answer with `APPROVE:<actionId>`, `SNOOZE:<actionId>:1` or `DISMISS:<actionId>` |

The demo reset clears all of them.

**The limit for the deputy.** The deputy gets plain text. Outside the 24 hour window Meta does not deliver a
free text to a number that has not written to the business number recently, so the deputy has to message
the number once first, for example by sending `HELP`. For a deputy who has not, a template would be
needed, and this version has none for it. Sam's own card is a button message and has the same window, which
Sam's morning tap on the briefing template opens (see above). In the stand-in there is no window, and
`http://localhost:8089/?number=000000000003` shows the chat of a second phone for the deputy.

## Stand-in on a public address

The page frames the stand-in phone from this page's own host name on port 8089 (on localhost it stays `http://localhost:8089/`). The setting `standInUrl` (default empty, saved with `POST /monday-rush/whatsapp/settings`) overrides that with a path of the same host such as `/standin/`, or with a full address, so a reverse proxy can serve the stand-in under `/standin/` of the same HTTPS address. Forward the path to the stand-in's port on this machine, with the trailing slash; if the proxy does not remove the prefix, start the stand-in with `PATH_PREFIX=/standin`. Anyone who can open the stand-in can act as Sam, so protect that path with a login at the proxy.

## Test message

The **Send me a test message** button of the WhatsApp panel (or `POST /monday-rush/whatsapp/test`) sends a test to any number: in mock mode a text and a card with three buttons, in live mode the template or a short text. A refusal by Meta comes back as a sentence and a fix. On the stand-in, a number that starts with `999000` and ends in an error code, for example `999000131030`, is refused with that error.

## Live mode

The full guide, with what we saw in the live test on Dec 18, is [WHATSAPP_SETUP.md](WHATSAPP_SETUP.md);
`scripts/whatsapp-check.sh` (or `.ps1`) lists what is still missing. In short: you need a Meta business account with a WhatsApp business number, its phone number id, an access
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
API payload format. It shows reply buttons under a message, a list as a Choose button that opens
the rows, and the button of a template. A tap posts the same call the app would, with the id of the message in
`context`, and a message takes one tap. It answers an invalid interactive message the way the API does (HTTP 400
with an error object, code 131009): more than 3 buttons, a title above its limit, more than 10 rows or an empty
body. `POST /api/tap` with `{"id": "<message id>", "choice": "<button or row id>"}` does the tap without the page.
Its token, secret and number are fixed stand-ins that anyone can read in this
repository. In mock mode, whoever can reach the web port can therefore sign a message as Sam. Keep
mock mode on trusted machines.
