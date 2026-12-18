# WhatsApp adapter sample

The smallest production that uses the WhatsApp adapter of this repository and nothing else of it. It
shows that the package `MondayRush.WhatsApp` (`src/MondayRush/WhatsApp`) can go into any production:
no Monday Rush class and no SCO class is needed.

The sample is not made or endorsed by Meta or WhatsApp. It runs against the local stand-in
(`tools/whatsapp-mock`), not against WhatsApp.

## What is in it

| Item | Class | What it does |
|---|---|---|
| `MondayRush.WhatsApp.Operation` | from the package | sends text, template, button and list messages through `OutboundAdapter` |
| `MondayRush.WhatsApp.InboundService` | from the package | takes the webhook body and sends one `InboundMessage` for each message to `Sample.WhatsApp.Echo` |
| `Sample.WhatsApp.Echo` | `src/Sample/WhatsApp/Echo.cls` | business process: answers every message with `You wrote: <the words>` |
| `Sample.WhatsApp.Sender` | `src/Sample/WhatsApp/Sender.cls` | business service without an adapter, to send one text by hand |

`Sample.WhatsApp.Production` holds the four items with the settings of the stand-in. `Sample.WhatsApp.Setup`
makes what is not an item: the two credentials entries, the web application for the webhook, and it starts
the production.

| Credentials entry | User name | Password |
|---|---|---|
| `SampleWhatsApp` | `000000000000000` (the stand-in's phone number id) | `mock-access-token` |
| `SampleWhatsAppWebhook` | `mock-verify-token` | `mock-app-secret` |

They are the fixed fake values of the stand-in, not secrets. For the real API use your own entries.

## Load it

In a namespace with Interoperability enabled, with the stand-in running (`docker compose up -d`, port 8089):

```objectscript
set sc = $system.OBJ.LoadDir("/path/to/src/MondayRush/WhatsApp", "ck", .errors, 1)
set sc = $system.OBJ.LoadDir("/path/to/samples/whatsapp-adapter/src", "ck", .errors, 1)
set sc = ##class(Sample.WhatsApp.Setup).Run()
```

`Run` creates the credentials, a web application `/sample-whatsapp` (no login, the caller proves itself with the
verify token and the signature) and starts `Sample.WhatsApp.Production`. The operation reaches the stand-in at
`whatsapp-mock:8080`, which is its name inside the compose network. Change `Server` and `Port` on the item
if yours is elsewhere.

## Try it

Send one text out:

```objectscript
set sc = ##class(Sample.WhatsApp.Setup).Send("000000000001", "Hello", .messageId)
```

Open http://localhost:8089/. Sam's phone shows `Hello`.

Receive one: the stand-in posts to the webhook of Monday Rush by default. To post to this sample instead, give the
address in the request (it has to be on the same host and port):

```bash
curl -X POST http://localhost:8089/api/reply -H "Content-Type: application/json" \
  -d '{"text": "hello", "webhook": "http://sco:52773/sample-whatsapp/webhook"}'
```

The phone shows `You wrote: hello`. A browser call to
`http://localhost:52773/sample-whatsapp/webhook?hub.mode=subscribe&hub.verify_token=mock-verify-token&hub.challenge=12345`
prints `12345`.

## The check

`scripts/adapter-sample-check.sh` (or `.ps1`) does all of this in a new namespace, `SAMPLEWA`, that holds
only the package classes and the sample: it creates the namespace, loads the classes, runs `Setup.Run`, sends
one text out, sends one message in, waits for the echo, and removes the namespace and everything made outside
it. It takes about 20 seconds and runs as one check in `verify`.

## What the package needs from its surroundings

The check found these, and none is hidden:

- **A global `^MondayRush.WhatsApp`** in the namespace of the production. The inbound service keeps its
  counters and the ids of messages it has seen there, and the adapter and the service keep the time and
  result of the last call. The name is from Monday Rush, kept so that existing data still reads. It is created
  on first use and needs no setup, but the webhook's web application has to be allowed to write it.
- **A web application for the webhook**, with `MondayRush.WhatsApp.Webhook` as its dispatch class and no login.
  Its role needs read and write on the database that holds that global and read on the database that holds
  the credential passwords. `Sample.WhatsApp.Setup.WebApp` shows it. In a new namespace both globals can be in
  the same database, which must then be listed once.
- **Two credentials entries**: phone number id with the access token, and verify token with the app secret.
- **The item names**: the webhook finds the service by the name in `Webhook.SERVICE`
  (`MondayRush.WhatsApp.InboundService`). With another item name, subclass `Webhook` and change the parameter.
- **An SSL configuration** for the real API (`UseHTTPS` on, port 443). The stand-in is plain HTTP.
