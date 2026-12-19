# The WhatsApp adapter for IRIS Interoperability

The package `MondayRush.WhatsApp` (`src/MondayRush/WhatsApp`) sends and receives messages through the WhatsApp
Business Cloud API. It is a business operation with a custom outbound adapter, a business service for the
webhook calls, and a REST class for the web application that receives them. It knows nothing about Monday Rush
or SCO, so it can go into any production. Not made or endorsed by Meta or WhatsApp.

## The four parts

<p align="center"><img src="img/whatsapp-architecture.png" width="760" alt="Out through an adapter, in through a signed webhook: the operation and its outbound adapter send to Meta, the webhook and the inbound service bring messages into your business process"></p>

**`OutboundAdapter`** (`Ens.OutboundAdapter`) builds the Cloud API calls and sends them with `%Net.HttpRequest`.
It has `SendText`, `SendTemplate` (with an optional quick reply button), `SendButtons` and `SendList`. Texts
that are too long for their place are shortened with three dots, and more buttons or rows than the API
allows are refused with a clear error. A send is repeated after a connection failure, HTTP 429 or a 5xx answer.
If an answer gets lost after the API accepted a message, the repeat sends it twice.

**`Operation`** (`Ens.BusinessOperation`) is the item you send to. It takes a `TextRequest`, `TemplateRequest`,
`ButtonsRequest` or `ListRequest` and answers a `SendResponse` with the message id. Its invocation is `Queue`.

**`InboundService`** (`Ens.BusinessService`, no adapter) turns the body of a webhook call into one
`InboundMessage` per message and sends each to the item named in `TargetConfigName`. Text messages, taps on
reply buttons, taps on list rows and taps on a template button all arrive as an `InboundMessage` whose `Text` is
the words, the button id, the row id or the payload. Only numbers in `AllowedSenders` get through, a message id
is handled once, and delivery and read callbacks are only counted.

**`Webhook`** (`%CSP.REST`) is the dispatch class of the web application. `GET /webhook` answers the
subscription handshake (it echoes `hub.challenge` when `hub.verify_token` is the user name of the webhook
credentials entry). `POST /webhook` checks the `X-Hub-Signature-256` header against the app secret, and passes
the body to the service. A bad signature is counted and answered with 403.

## Settings

`OutboundAdapter` (on the operation item, target Adapter):

| Setting | Default | Meaning |
|---|---|---|
| `Server` | `graph.facebook.com` | host of the API |
| `Port` | `443` | |
| `UseHTTPS` | on | |
| `SSLConfig` | empty | an SSL configuration in %SYS, used when `UseHTTPS` is on |
| `BasePath` | empty | put in front of the version, for a proxy or a stand-in under a path |
| `ApiVersion` | `v23.0` | |
| `CredentialsName` | empty | the credentials entry with the phone number id and the access token |
| `Retries` | `2` | extra attempts after a connection failure, 429 or 5xx |
| `RetryDelay` | `2` | seconds between attempts |
| `TimeoutSeconds` | `20` | |

`InboundService` (target Host):

| Setting | Default | Meaning |
|---|---|---|
| `TargetConfigName` | empty | the business process or operation that gets each `InboundMessage` |
| `AllowedSenders` | empty | comma separated numbers as the API writes them, digits only. Empty means nobody |
| `WebhookCredentials` | empty | the credentials entry with the verify token and the app secret |

`Operation` has no settings of its own. `Webhook` has the class parameters `SERVICE`
(`MondayRush.WhatsApp.InboundService`, the item name it looks for) and `MAXBODY` (1000000 bytes).

## Credentials

Two entries in Interoperability, Configure, Credentials. Put the values there and nowhere else: not in code,
not in a file, not in a screenshot.

| Entry (your names) | User name | Password |
|---|---|---|
| for `CredentialsName` | the **phone number id** (the long id of the API Setup page, not the phone number) | the access token |
| for `WebhookCredentials` | the verify token, which you make up | the app secret of the Meta app |

Monday Rush uses `MondayRushWhatsApp` and `MondayRushWhatsAppWebhook`; the sample uses `SampleWhatsApp` and
`SampleWhatsAppWebhook`, with the fixed fake values of the stand-in.

## Use it in your own production

1. **Copy the package.** Load `src/MondayRush/WhatsApp/*.cls` into the namespace of your production and compile.
   Nothing else from this repository is needed.
2. **Create the two Credentials entries** described above.
3. **Add the operation** `MondayRush.WhatsApp.Operation` to the production. Set `CredentialsName`. For the real
   API also choose an `SSLConfig`; keep `Server` and `Port` as they are.
4. **Add the service** `MondayRush.WhatsApp.InboundService`, pool size 0, with `TargetConfigName` (your process),
   `AllowedSenders` and `WebhookCredentials`. Keep the item name, because the webhook finds it by name. Another
   name needs a subclass of `Webhook` with `SERVICE` changed.
5. **Create the web application**, for example `/whatsapp`, with `MondayRush.WhatsApp.Webhook` as dispatch class
   and no login (unauthenticated). Its role needs read and write on the database that holds the global
   `^MondayRush.WhatsApp`, and read on the database that holds the credential passwords. If both are in the
   same database, list it once with read and write. `Sample.WhatsApp.Setup.WebApp` shows the code.
6. **Give Meta the callback address and the verify token:** `https://<public address>/whatsapp/webhook` and the
   user name of the webhook entry, and subscribe to the field `messages`. Meta needs a public HTTPS address,
   so use a tunnel while you try it. The steps at Meta are in [WHATSAPP_SETUP.md](WHATSAPP_SETUP.md).

What the package needs from its surroundings, all found by running it in an empty namespace:

- the global `^MondayRush.WhatsApp` (counters, seen message ids, time and result of the last calls). It is
  created on first use. The name comes from Monday Rush and was kept so existing data still reads;
- the web application and its role, as in step 5;
- the credentials entries;
- the service item name `MondayRush.WhatsApp.InboundService`;
- an SSL configuration when `UseHTTPS` is on.

## Sending from ObjectScript

Send to the operation with a request. The operation answers with a `SendResponse`. The snippets below are the
body of a method in a business service or business process, because `SendRequestSync` belongs to the host.
`scripts/adapter-sample-check` runs them from such a method against the stand-in, so they stay correct.

A text:

```objectscript
set request = ##class(MondayRush.WhatsApp.TextRequest).%New()
set request.To = "4915112345678", request.Text = "Hello"
set sc = ..SendRequestSync("MondayRush.WhatsApp.Operation", request, .response)
// response.MessageId
```

Reply buttons (one to three):

```objectscript
set request = ##class(MondayRush.WhatsApp.ButtonsRequest).%New()
set request.To = "4915112345678", request.Body = "Approve the order?", request.Footer = "Decide by today"
do request.ButtonIds.Insert("APPROVE:ORD-1"), request.ButtonTitles.Insert("Approve")
do request.ButtonIds.Insert("DISMISS:ORD-1"), request.ButtonTitles.Insert("Dismiss")
set sc = ..SendRequestSync("MondayRush.WhatsApp.Operation", request, .response)
```

A list (up to ten rows in all):

```objectscript
set request = ##class(MondayRush.WhatsApp.ListRequest).%New()
set request.To = "4915112345678", request.Body = "Choose one", request.ButtonLabel = "Choose", request.SectionTitle = "Orders"
do request.RowIds.Insert("ORDER:1"), request.RowTitles.Insert("Order 1"), request.RowDescriptions.Insert("12 units, due today")
set sc = ..SendRequestSync("MondayRush.WhatsApp.Operation", request, .response)
```

A template, with one body value and an optional quick reply button. A tap on the button comes back as an
`InboundMessage` whose `Text` is the payload:

```objectscript
set request = ##class(MondayRush.WhatsApp.TemplateRequest).%New()
set request.To = "4915112345678", request.Name = "daily_briefing", request.Language = "en_US"
do request.Params.Insert("3 actions are waiting")
set request.ButtonPayload = "START"
set sc = ..SendRequestSync("MondayRush.WhatsApp.Operation", request, .response)
```

Numbers are digits only, country code first, no plus sign and no `00`. Free text, buttons and lists can
only be sent within 24 hours of the person's last message to your number. Outside that window only an approved
template goes through.

## Limits

The adapter shortens longer text with three dots. It refuses a message with no body, no or too many
buttons, or too many rows.

| Part | Limit |
|---|---|
| text message | 4096 characters (longer is refused) |
| interactive body | 1024 |
| header, footer | 60 each |
| reply buttons | 3, each with a unique id of at most 256 characters |
| button title | 20 |
| list rows | 10 in all |
| row id | 200 |
| row title | 24 |
| row description | 72 |
| section title | 24 |
| list button label | 20 |
| template button payload | 256 |

These are the figures in the adapter's class parameters, taken from Meta's documentation.

## Testing with the stand-in

`tools/whatsapp-mock` is a small container that plays both Meta's API and a phone. It answers the send endpoint
like the real one (including a Meta style 400 with `code` and `message` for more than 3 buttons, a title over the
limit, more than 10 rows and an empty body), shows the chat at http://localhost:8089/, and posts what you type or
tap to the webhook, signed with the fixed app secret `mock-app-secret`. Buttons and rows can be tapped, and
`/?number=<digits>` plays another phone. Its values are fixed fakes: phone number id `000000000000000`, token
`mock-access-token`, verify token `mock-verify-token`.

`samples/whatsapp-adapter` is a production with just these classes, and `scripts/adapter-sample-check.sh` (or
`.ps1`) loads only the package and the sample into a new namespace and plays one message out and one in.

## Status

- **Verified live, Dec 18, 2026, with Meta's test number:** the production sent a briefing and an alert through
  Meta's Cloud API to a real phone, and Meta accepted the callback URL and verify token.
- **Not verified:** receiving Sam's replies from Meta. No message events reached the webhook during that test.
- **Stand-in only:** reply buttons, lists, template quick reply buttons, decision requests with a deputy, and
  everything in [SAMS_MONDAY.md](SAMS_MONDAY.md). Their formats follow Meta's documentation.

## Links

- [WHATSAPP_SETUP.md](WHATSAPP_SETUP.md): setting up the Meta app, credentials and webhook, and what we saw on Dec 18
- [WHATSAPP.md](WHATSAPP.md): how Monday Rush uses the adapter
- [samples/whatsapp-adapter](../samples/whatsapp-adapter/README.md): the smallest production
