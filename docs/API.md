# API

Everything is under `/monday-rush`, with basic auth. The Monday page uses these calls.

| Call | What it does |
|---|---|
| `GET /` | the Monday page; files under `/web/` |
| `GET /settings`, `POST /settings` | saved `asOf`, `minDays`, `mode`, `boundary`; change any, all checked first |
| `GET /health` | versions, row counts, cube facts |
| `GET /lots/next?item=PART004` | next lot to pack; `item` is a part id or a product name in any letter case; optional `asOf`, `minDays`, `boundary` |
| `GET /suppliers/performance` | lateness by supplier |
| `GET /kpis/summary` | late orders, expiry, revenue, suppliers, KPI status |
| `GET /readiness` | the plan; `mode`, `asOf`, `minDays`, `spread`, `includePast` as what-if |
| `GET /actions` | action list, same parameters |
| `GET /briefing` | the morning text |
| `POST /actions/sync` | update SCO issues; says what got none and why |
| `POST /actions/{id}/decision` | `{"decision":"approve"}`, `dismiss`, `snooze` (with `days`) or `reset`; optional `note` |
| `GET /weather/latest` | readings and open alerts |
| `POST /weather/poll` | poll now |
| `POST /weather/mode` | `{"mode":"replay"}` or `{"mode":"live"}` |
| `POST /weather/storm` | `{}` or `{"locationId":"..."}`; end with `{"reset":true}` |
| `GET /whatsapp/status` | channel mode, masked number, last 5 messages, webhook counts |
| `POST /whatsapp/settings` | `mode`, `samNumber`, `briefingTime`, `template` ([WHATSAPP.md](WHATSAPP.md)) |
| `POST /whatsapp/briefing` | send the briefing now, `{}` |
| `POST /whatsapp/alerts` | run the alert check now, `{}` |

The POSTs to `settings`, `weather/mode`, `weather/storm`, `whatsapp/...` and `actions/{id}/decision` need a JSON
object with `Content-Type: application/json`, or they answer 400 (which also blocks form posts from
other sites). Settings are shared by all users; changing the date or day limit rebuilds cubes (up
to about 30 s).

The WhatsApp webhook is a separate application without a login, `/monday-rush-whatsapp/webhook`: `GET`
answers the subscription handshake, `POST` needs a valid `X-Hub-Signature-256`.

`/lots/next` answers 400 for a blank item or a bad date, 404 with `{"error": "..."}` when the item is no part id
and no product name, and 200 otherwise. When nothing qualifies it is still a 200: `lot` is `null`, `status` is
`noUsableLot`, `reason` says why (`noStock`, `allExpired`, `allTooSoon` or `expiredOrTooSoon`), `skipped` lists the lots it
passed over with their reason, and `why` is the sentence for a person. `item` is always the stored id, whatever was typed;
`itemName` and `matchedBy` (`id` or `name`) say what it was matched on.

`boundary` decides a lot that expires exactly `minDays` after `asOf` (on 1 Jan 2027 for 11 Dec 2026 and 21 days).
`usable` (the default) takes it; `tooSoon` skips it. One setting changes the lookup, the plan, the expiry cube and the
KPIs; the `boundary` query parameter on `/lots/next` only asks the question for one call.
