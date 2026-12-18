# WhatsApp setup, from zero to a first live message

> **Written from Meta's documentation. Live mode has not been tested end to end yet.**
> Meta changes its pages and names from time to time. Where a screen here does not match yours, follow
> Meta's current documentation and keep the values this page asks for. Everything else in Monday Rush
> (the stand-in, the buttons and lists, the decision requests) has been tried against the local
> stand-in only. Not made or endorsed by Meta or WhatsApp.

If you only want to see how it works, skip to [Run it without Meta](#12-run-it-without-meta): no
account is needed.

## 1. What you need

- A Meta account (a Facebook login) that can use Meta for Developers, and a business portfolio to link
  the app to.
- A phone with WhatsApp, for Sam. Its number is added as a recipient of the test number.
- A tunnel tool, because Meta can only call a public HTTPS address (see step 6).
- A Monday Rush stack that is running, with the sync task active.

Cost: the test number Meta gives you is free. Service messages (free text and buttons within 24 hours
of Sam's last message) and message templates outside that window can be charged per message once you
use your own number or go past the free allowances. Check Meta's current pricing before you rely on it.

## 2. Create the Meta app

1. Open Meta for Developers and sign in.
2. My Apps, Create App.
3. At the use case, choose **Connect with customers through WhatsApp**.
4. Give the app a name and link it to a business portfolio when asked.
5. Open the app's dashboard and add the **WhatsApp** product if it is not there yet.

## 3. The API Setup page

In the app, WhatsApp, API Setup. You will find:

| Value | Where it is used |
|---|---|
| Test phone number | the number the messages come from |
| **Phone number ID** | the user name of the credentials entry `MondayRushWhatsApp` |
| WhatsApp Business Account ID | needed in step 7 to create templates; not stored by Monday Rush |
| Temporary access token | the password of `MondayRushWhatsApp`. It lasts 24 hours |

Add Sam's phone as a recipient: in the "To" field choose to manage the phone number list, add the
number and enter the code WhatsApp sends to that phone. **The test number can message only the numbers
you add here.** Meta's page offers a button to send a test message; use it once to see that the token
and the number work.

## 4. A permanent token

A temporary token stops working after 24 hours, which is fine for a first try and not for anything
longer. For a longer run Meta describes a system user of the business portfolio with a token that does
not expire quickly. Follow Meta's own instructions for it (search their documentation for "system user
access token" for the WhatsApp Business Platform) and put the result in the same place as the
temporary token. This page does not repeat the steps, so that it does not drift from Meta's pages.

## 5. Put the credentials into IRIS

In the Management Portal, namespace `SC`: **Interoperability, Configure, Credentials**. Add two entries
with exactly these names:

| Entry | User name | Password |
|---|---|---|
| `MondayRushWhatsApp` | the phone number ID | the access token |
| `MondayRushWhatsAppWebhook` | a verify token you make up (any long random text) | the app secret (App settings, Basic) |

**Never put a token, a secret or a verify token into the repository, a file, a screenshot or a chat.**
They belong in these two entries and nowhere else. The setup check below reports only whether each one
is set, never its value. If a value was ever shown somewhere it should not have been, make a new one at
Meta.

## 6. Expose the webhook

Meta sends Sam's replies and button taps to a public **HTTPS** address, and cannot reach
`localhost`. A tunnel tool gives your machine a temporary public address. Two that work for this:

- **ngrok**: `ngrok http 52773`
- **Cloudflare Tunnel**: `cloudflared tunnel --url http://localhost:52773`

Either prints an `https://...` address. The callback URL you give Meta is that address followed by the
path of the Monday Rush webhook:

```
https://<your tunnel address>/monday-rush-whatsapp/webhook
```

In the app: WhatsApp, Configuration, Webhook, Edit.

1. **Callback URL**: the address above.
2. **Verify token**: the user name of the entry `MondayRushWhatsAppWebhook`. Meta calls the address
   with a challenge and Monday Rush answers it only when the token matches.
3. Then subscribe to the webhook field **messages**. Without that subscription no reply and no button
   tap arrives.

Replies are signed by Meta with the app secret (the header `X-Hub-Signature-256`). Monday Rush checks
that signature against the password of the same entry and drops anything that does not match.

The tunnel exposes only what you point it at, which here is the whole web port. Close the tunnel when
you are done, and use a fresh token afterwards if you shared the address.

## 7. The briefing template, with a Start button

Outside the 24-hour window only an approved template can start a conversation. In WhatsApp Manager,
Message templates, create one:

- Category **Utility**.
- Language English (US), `en_US`, which is what Monday Rush sends.
- A body with exactly one value, for example `Monday Rush: {{1}}`. Monday Rush puts the short briefing
  line in it.
- One **quick reply** button, with the text you want Sam to see, for example `Start`.

Submit it and wait for approval; the status shows in the template list. Then tell Monday Rush:

```
POST /monday-rush/whatsapp/settings
{"template": "<the template name>", "templateButton": "Start"}
```

`templateButton` is the button's text as it is in the template. Monday Rush sends the payload `START`
with it, and a tap on the button comes back as `START`, which opens the menu.

## 8. Switch to live mode, check, send

1. Put Sam's number in and switch the mode (digits with the country code, no plus sign):
   `POST /monday-rush/whatsapp/settings` with `{"mode": "live", "samNumber": "<digits>"}`.
2. Run the setup check: `scripts/whatsapp-check.sh` or `scripts/whatsapp-check.ps1` (it prints
   `GET /monday-rush/whatsapp/check`). Every line marked `TODO` has a one-line fix. The check shows
   whether things are set, never their values.
3. Send the first briefing: `POST /monday-rush/whatsapp/briefing`. With a template set it arrives as
   the template; without one it is a plain text, which works only if Sam has written to the number in
   the last 24 hours.
4. Tap Start (or write `MENU`), and look at the check again: "A webhook call has arrived" and "The last
   message went out" should now be ok.

## 9. The 24-hour window

WhatsApp lets a business send free text and interactive messages only within 24 hours of the person's
last message to the business. After that only an approved template goes through. For Monday Rush:

- **Replies and buttons**: answers to Sam's commands, the menu list and the cards are sent right after
  Sam wrote or tapped, so they are inside the window.
- **The morning briefing and alerts**: Sam may not have written for a day. That is why a template is
  needed to start. Sam's tap on its Start button opens a new 24 hours, and the menu and cards that
  follow are normal messages.
- **Alerts and decision requests during the day**: a card or reminder to Sam goes out as free text or
  buttons, so it is delivered only inside the window.
- **The deputy**: gets plain text. A number that has not written to the business number is outside the
  window, so Meta does not deliver the text. The deputy has to message the number once first, for
  example `HELP`. A template for the deputy would be needed otherwise, and this version has none.

## 10. Troubleshooting

Only things Meta documents. The detail of an error is shown by the setup check ("The last message went
out").

| Symptom | Likely cause | What to do |
|---|---|---|
| Meta says the callback URL or verify token could not be validated | the tunnel is down, the path is wrong, or the verify token differs from the user name of `MondayRushWhatsAppWebhook` | open the tunnel address with the path in a browser: it should answer 403, not 404. Fix the path or the token and save again |
| Messages arrive in Meta's log but Monday Rush ignores them | signature mismatch: the app secret in the entry is not the app's secret | copy the app secret again into the password of `MondayRushWhatsAppWebhook`. The status shows a count of bad signatures |
| Error 131030, recipient phone number not in allowed list | the test number can message only recipients you added | add Sam's number on the API Setup page and confirm the code |
| Error 190 or HTTP 401, access token expired or invalid | a temporary token lasts 24 hours | make a new token and put it into the password of `MondayRushWhatsApp` (or switch to a permanent one) |
| Error 131047, re-engagement message | free text outside the 24-hour window | send the template (step 7) or have Sam write first |
| Error 132001, template does not exist | the template name or language is wrong | use the exact name and `en_US`, and wait for the approval |
| Template stays pending or is rejected | Meta reviews each template | read the reason in WhatsApp Manager and change the text |
| No inbound messages at all | the field `messages` is not subscribed, or the tunnel address changed | subscribe in the webhook settings, and update the callback URL after a new tunnel start |
| Taps on buttons do not arrive | the same as above, or the message was sent outside the window and never delivered | check "A webhook call has arrived" in the setup check |
| Monday Rush does not answer Sam | `samNumber` differs from the number Sam writes from | the number is digits only, country code first |

If you hit an error not listed here, look the code up in Meta's list of WhatsApp Business Platform
error codes.

## 11. The whole path

```mermaid
flowchart LR
    phone["Sam's phone"] <--> wa["WhatsApp"]
    wa <--> meta["Meta Cloud API"]
    meta -- "messages, taps (HTTPS)" --> tunnel["tunnel"]
    tunnel --> hook["IRIS web port<br/>/monday-rush-whatsapp/webhook"]
    hook --> svc["InboundService"]
    svc --> bp["WhatsAppCommands<br/>WhatsAppDecision"]
    bp <--> mr["Monday Rush<br/>plan and decisions"]
    mr <--> sco["SCO<br/>issues"]
    bp --> op["WhatsApp.Operation<br/>OutboundAdapter"]
    op -- "HTTPS, access token" --> meta
```

Inbound is the upper path: Sam writes or taps, Meta calls the webhook, the service hands the text to the
business process, which answers through the operation. Outbound pushes (briefing, alerts, reminders)
start in Monday Rush and use the same operation.

## 12. Run it without Meta

The stand-in plays the phone and the Meta API on your machine, with no account and no tunnel.

1. Page, "WhatsApp for Sam", mode `mock`, or `POST /monday-rush/whatsapp/settings` with `{"mode":"mock"}`.
2. Open http://localhost:8089/ and type `ACTIONS`, or use the buttons. `?view=both` shows Sam's phone and
   a deputy's phone side by side.
3. `scripts/sams-monday.sh` (or `.ps1`) plays a whole morning on it: see [SAMS_MONDAY.md](SAMS_MONDAY.md).

See [WHATSAPP.md](WHATSAPP.md) for the commands, the buttons and lists, and the decision requests.
