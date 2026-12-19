# API

Everything is under `/monday-rush`, with basic auth. The Monday page uses these calls.

| Call | What it does |
|---|---|
| `GET /` | the Monday page; files under `/web/` |
| `GET /api-docs`, `GET /openapi.yaml` | the interactive API page (Swagger UI, bundled) and the OpenAPI file it reads |
| `GET /selfcheck`, `GET /selfcheck.json` | 17 quick checks of the running app, as a page and as JSON (`status`, `passed`, `failed`, `seconds`, `checks`) |
| `GET /settings`, `POST /settings` | saved `asOf`, `minDays`, `mode`, `boundary`, and `state` (`ready` or `recalculating`) with a `revision`; change any, all checked first. A POST answers at once and the figures are worked out in the background |
| `GET /health` | versions, row counts, cube facts |
| `GET /lots/next?item=PART004` | next lot to pack; `item` is a part id or a product name in any letter case; optional `asOf`, `minDays`, `boundary` |
| `GET /suppliers/performance` | lateness by supplier |
| `GET /kpis/summary` | late orders, expiry, revenue, suppliers, KPI status |
| `GET /readiness` | the plan; `mode`, `asOf`, `minDays`, `spread`, `includePast` as what-if |
| `GET /actions` | action list, same parameters; each action has `explain` with a one-line `why`, at most five evidence `lines` and the `facts` they use, and `decideBy` with `decideByText` (the last day to decide and what it means; both null for a sell off, a write off and a call to a supplier, which have no honest date. Rules in [PLANNING.md](PLANNING.md)) |
| `GET /briefing` | the morning text |
| `POST /actions/sync` | update SCO issues; says what got none and why |
| `POST /actions/{id}/decision` | `{"decision":"approve"}`, `dismiss`, `snooze` (with `days`) or `reset`; optional `note` |
| `GET /decisions` | the decision log, newest first: `time`, `actionId`, `action`, `decision`, `channel` (`page` or `phone`) and `undone`. The last 200 are kept; `?limit=` is 1 to 200. Cleared by the demo reset |
| `POST /decisions/undo` | takes back a decision: the action waits for Sam again and its SCO issue goes back the way it was; a snooze date is cleared. `{}` (the JSON content type is needed, as for every POST) takes back the newest decision that is not undone, from any channel; `{"id":"REORDER-PART008"}` that action's. Answers 200 with `undone: false` and a one-line `message` when there is nothing to undo, and 404 when the action is no longer on the list (nothing changes) |
| `GET /weather/latest` | readings and open alerts |
| `POST /weather/poll` | poll now |
| `POST /weather/mode` | `{"mode":"replay"}` or `{"mode":"live"}`; `{"source":"recorded"}` or `{"source":"synthetic"}` picks what replay plays (the answer has `replaySource` and, for the recorded one, the credit line `attribution`) |
| `POST /weather/storm` | `{}` or `{"locationId":"..."}`; end with `{"reset":true}` |
| `GET /slack` | every supplier's delivery slack, cached; `?supplier=SUP-0004&days=2` for one what-if (0 to 14 days; an id, a name or part of a name), with `ordersChanged` and `ordersShipLater` |
| `POST /reviewed`, `GET /changes` | `{}` keeps the plan as it is now as a snapshot (the last ten are kept); `GET /changes` compares the plan with the last one: packable baskets, revenue at risk, new and gone actions, decisions, holds, humidity |
| `GET /holds`, `POST /holds` | lots on quality hold with the plan impact (`impact.ordersChanged` lists the store orders whose verdict changes); `{"lotId":"...","reason":"..."}` holds one (idempotent; 404 for an unknown lot, so send the whole lot id: only the WhatsApp `HOLD` and `RELEASE` take a prefix of 6 or more characters) |
| `DELETE /holds/{lotId}`, `DELETE /holds` | release one lot (404 when it is not held) or all |
| `GET /orders` | the store order desk: a `summary` (counts, baskets and revenue per verdict, already late, the parts that hold orders up) and one page of `rows`, one per open order, each with `verdict` (`SHIPS_NOW`, `SHIPS_WHEN` or `BLOCKED`), `shipDate`, `limitingPart`, `shortfall`, `supplier` and `alreadyLate`. Filters `verdict`, `product`, `alreadyLate`, `missesPromise`, `q`, `ids`; `sort` (a leading minus reverses), `limit` (1 to 500, 50 if left out) and `offset`. `?view=verdicts` answers only a map of order id to verdict |
| `GET /orders/{orderId}` | one order with its evidence lines (at most five) and the facts they quote; a unique prefix of 6 or more characters works, 400 when it is not unique, 404 when no open order has that id |
| `GET /lots/expiring?limit=8` | the unexpired lots that expire first, with `held`; `limit` is 1 to 50; anything else gives 8 |
| `GET /whatsapp/status` | channel mode, masked number, last 5 messages, webhook counts |
| `GET /whatsapp/check` | setup check for live mode: each check with `ok` and a one-line fix, never a secret ([WHATSAPP_SETUP.md](WHATSAPP_SETUP.md)). A number that starts with `00`, or a phone number id that looks like a phone number, adds a line that is not ok |
| `POST /whatsapp/settings` | `mode`, `samNumber`, `briefingTime`, `standInUrl`, `template`, `templateButton`, `decisionRequests`, `reminderMinutes`, `escalateMinutes`, `reminderSeconds`, `escalateSeconds`, `deputyNumber` ([WHATSAPP.md](WHATSAPP.md)) |
| `POST /whatsapp/briefing` | send the briefing now, `{}` |
| `POST /whatsapp/test` | `{"number": "...", "remember": false}`: send a test to that number (digits only, 8 to 15, country code first, no `+`, no `00`). Mock mode sends a text and a card with three buttons and answers with `standInUrl`; live mode sends the template or a short text. A refusal by Meta answers 200 with `sent: false`, a plain `reason` and a `fix` (codes 131030, 131047, 131026, 190, 131009; any other code shows Meta's text). The answer shows only the last four digits. `samNumber` changes only with `remember: true` |
| `POST /whatsapp/alerts` | run the alert check now, `{}` |

The POSTs to `settings`, `weather/mode`, `weather/storm`, `whatsapp/...`, `decisions/undo` and `actions/{id}/decision` need a JSON
object with `Content-Type: application/json`, or they answer 400 (which also blocks form posts from
other sites). Settings are shared by all users. A change is saved and answered in well under a second; the cubes and plan figures are then rebuilt in the background (3 to 5 s for a date change on a quiet machine). Requests for the plan wait for that (up to 40 s, then 503), so a read after a change never returns old figures; `GET /settings` says `recalculating` until it is done.

The WhatsApp webhook is a separate application without a login, `/monday-rush-whatsapp/webhook`: `GET`
answers the subscription handshake, `POST` needs a valid `X-Hub-Signature-256`.

`/lots/next` answers 400 for a blank item or a bad date, 404 with `{"error": "..."}` when the item is no part id
and no product name, and 200 otherwise. When nothing qualifies it is still a 200: `lot` is `null`, `status` is
`noUsableLot`, `reason` says why (`noStock`, `allExpired`, `allTooSoon`, `expiredOrTooSoon`, `allOnHold` or `expiredTooSoonOrOnHold`; lots on quality hold are skipped with the reason `held`), `skipped` lists the lots it
passed over with their reason, and `why` is the sentence for a person. `item` is always the stored id, whatever was typed;
`itemName` and `matchedBy` (`id` or `name`) say what it was matched on.

`boundary` decides a lot that expires exactly `minDays` after `asOf` (on 1 Jan 2027 for 11 Dec 2026 and 21 days).
`usable` (the default) takes it; `tooSoon` skips it. One setting changes the lookup, the plan, the expiry cube and the
KPIs; the `boundary` query parameter on `/lots/next` only asks the question for one call.

`GET /slack` without parameters answers in about 3 s the first time and from a cache after that (`cached` says which). With `supplier` and `days` it is
one what-if and is never cached; `days` outside 0 to 14 is a 400 and an unknown supplier a 404. A hold takes effect at once in every planning call.
Method and limits: [PLANNING.md](PLANNING.md#delivery-slack).
