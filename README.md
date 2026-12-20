# Monday Rush

[![install-test](https://github.com/mwaseem75/iris-sco-monday-rush/actions/workflows/install-test.yml/badge.svg)](https://github.com/mwaseem75/iris-sco-monday-rush/actions/workflows/install-test.yml) [![Licence: MIT](https://img.shields.io/badge/licence-MIT-blue.svg)](LICENSE) ![Supply Chain Orchestrator 1.7.3](https://img.shields.io/badge/SCO-1.7.3-0b6b8a.svg) ![InterSystems IRIS 2026.1](https://img.shields.io/badge/IRIS-2026.1-00b2a9.svg) ![Install: docker compose](https://img.shields.io/badge/install-docker%20compose-2496ed.svg?logo=docker&logoColor=white) [![WhatsApp live send](https://img.shields.io/badge/WhatsApp-live%20send%20verified-25d366.svg?logo=whatsapp&logoColor=white)](https://github.com/mwaseem75/iris-sco-monday-rush#verified-live-on-whatsapp) [![Online demo](https://img.shields.io/badge/online-demo-1f6f8b.svg)](https://54-208-117-133.sslip.io/) [![Power BI](https://img.shields.io/badge/Power%20BI-project-f2c811.svg?logo=powerbi&logoColor=black)](docs/POWER_BI.md) [![IRIS Analytics](https://img.shields.io/badge/IRIS-Analytics%20dashboard-1f6f8b.svg)](https://github.com/mwaseem75/iris-sco-monday-rush#the-four-contest-tasks) [![Embedded Python](https://img.shields.io/badge/Embedded%20Python-supplier%20score-3776ab.svg?logo=python&logoColor=white)](https://github.com/mwaseem75/iris-sco-monday-rush#more-than-the-four-tasks) [![IPM module](https://img.shields.io/badge/IPM-module-6f42c1.svg)](docs/IPM.md) [![OpenAPI](https://img.shields.io/badge/OpenAPI-REST%20API-6ba539.svg?logo=openapiinitiative&logoColor=white)](docs/API.md) [![Checks](https://img.shields.io/badge/checks-verify%20and%20self--check-2ea44f.svg)](https://github.com/mwaseem75/iris-sco-monday-rush#how-to-verify)

<!-- tldr:start -->
**TL;DR**
Monday Rush is an add-on for InterSystems Supply Chain Orchestrator (SCO) Community Edition. It answers one question for Sam, who packs holiday gift baskets: can we pack the plan, and what do I do first today? On the sample data, 7,202 of 10,577 planned baskets can be packed, $190,716 of revenue is at risk, and 52 ranked actions say what to do first, each with its reason and the numbers behind it.
- The four contest tasks: a supplier on-time KPI, the next lot to pack (skips expired and soon-to-expire lots), humidity alerts that open SCO issues, and a warehouse dashboard.
- More: a verdict for every open store order, delivery slack per supplier, quality holds on lots, a "what changed" view, a print sheet, a guided tour, and approve or dismiss from a phone with WhatsApp (idea DPI-I-882).
- Also: a REST API with an OpenAPI page, a Power BI project, an IPM module, Embedded Python, and a self-check page.
- Try it online, no install and no login: https://54-208-117-133.sslip.io/ (the data resets every 3 hours; WhatsApp there is the local test phone).
- Guided walkthrough, 7 minutes online and 10 more on your own install, with what you should see at each step: [open the walkthrough](https://github.com/mwaseem75/iris-sco-monday-rush/blob/main/docs/WALKTHROUGH.md)
- Install with Docker: `docker compose up -d --build --wait`, then open http://localhost:52773/monday-rush/ and sign in as superuser / SYS.
- Source and documentation: [the repository](https://github.com/mwaseem75/iris-sco-monday-rush)
<!-- tldr:end -->

<p align="center"><img src="docs/img/monday-top.png" width="900" alt="The Monday page on 11 December 2026: can we pack the plan, the first actions and the numbers"></p>

[Online demo](https://github.com/mwaseem75/iris-sco-monday-rush#online-demo) · [Walkthrough](https://github.com/mwaseem75/iris-sco-monday-rush/blob/main/docs/WALKTHROUGH.md) · [Try it](https://github.com/mwaseem75/iris-sco-monday-rush#try-it-in-three-minutes) · [Sam's Monday](https://github.com/mwaseem75/iris-sco-monday-rush#sams-monday-morning) · [Live on WhatsApp](https://github.com/mwaseem75/iris-sco-monday-rush#verified-live-on-whatsapp) · [WhatsApp adapter](https://github.com/mwaseem75/iris-sco-monday-rush#a-whatsapp-adapter-for-intersystems-iris) · [Features](https://github.com/mwaseem75/iris-sco-monday-rush#features) · [What Sam sees](https://github.com/mwaseem75/iris-sco-monday-rush#what-sam-sees) · [The four contest tasks](https://github.com/mwaseem75/iris-sco-monday-rush#the-four-contest-tasks) · [Bonus Table](https://github.com/mwaseem75/iris-sco-monday-rush#bonus-table) · [Install](https://github.com/mwaseem75/iris-sco-monday-rush#install) · [Troubleshooting](https://github.com/mwaseem75/iris-sco-monday-rush#troubleshooting) · [Documentation](https://github.com/mwaseem75/iris-sco-monday-rush#documentation)

## Sam's Monday morning

It is a quarter to seven on Monday. Sam's phone buzzes: the morning briefing. 7,202 of 10,577 baskets can be packed, $190,716 is at risk, and the first action is to reorder 11,136 Dark Chocolate Santas.

He taps **Start**, opens the list of top actions and picks the first one. The card gives the reason, the deadline and three buttons. He taps **Approve**. The reply says SCO's issue is now "workflow action triggered", and at the warehouse the board shows the action under "Approved". Sam has not opened a laptop.

Two severity 1 actions are still waiting when he gets to the floor. The production sends him a reminder, and a little later it asks his deputy, who approves them from her own phone. All of this runs inside an InterSystems IRIS production, with a custom WhatsApp adapter. Sam never leaves the chat.

<p align="center"><img src="docs/img/sams-monday.gif" width="360" alt="Animation of Sam's phone on the stand-in: the briefing, the list of actions, an action card and a tap on Approve"></p>

<p align="center"><img src="docs/img/sams-morning-storyboard.png" width="900" alt="Five steps of Sam's morning on the stand-in phone: briefing, list of actions, action card, Approve, and the deputy approving after a reminder"></p>

These pictures come from the local stand-in that plays the phone, so you can play the same morning yourself without a Meta account (`scripts/sams-monday.sh`). The briefing and the alert have also been sent to a real phone through Meta's Cloud API; that proof is next.

The page also fits a phone screen. Here it is opened in a phone browser on the online demo, with the Monday page on the left and Sam's chat on the right:

<p align="center"><img src="docs/img/online-demo-phone.png" width="620" alt="Monday Rush on a phone: the Monday page, and Sam's phone with APPROVE 1 answered by the production"></p>

## Verified live on WhatsApp

Monday Rush has also sent real messages. On Dec 18, 2026 the production sent the morning briefing and an alert through Meta's WhatsApp Business Cloud API to a real phone. Each message is shown below with the Visual Trace of the same send.

<p align="center"><img src="docs/img/live-whatsapp-proof.png" width="900" alt="Two WhatsApp messages on a real phone, the morning briefing and the severity 1 alert, each next to the Visual Trace of its send: gate, WhatsAppCommands, WhatsApp.Operation, answer from Meta"></p>

Sending was tested live. Receiving Sam's replies from Meta was not: no message events reached the webhook during my test. Buttons, lists, decision requests with a deputy and the whole of [Sam's Monday](docs/SAMS_MONDAY.md) were tried on the local stand-in, using the message formats from Meta's documentation.

To repeat it with your own Meta account, follow the [setup guide](docs/WHATSAPP_SETUP.md). Without one, the stand-in plays the phone: `scripts/sams-monday.sh`.

## A WhatsApp adapter for InterSystems IRIS

The package `MondayRush.WhatsApp` is an outbound adapter, a business operation, a business service and a webhook class for the WhatsApp Business Cloud API. It sends text, reply buttons, lists and templates, and turns incoming messages and button taps into one request for your own process. It knows nothing about Monday Rush or SCO: a new empty namespace with only these classes and a small sample production sends and receives a message against the stand-in (`scripts/adapter-sample-check.sh`). Sending through Meta was verified live on Dec 18, 2026; receiving from Meta was not, and buttons and lists were tried on the stand-in only.

To use it in your own production:

1. Load `src/MondayRush/WhatsApp/*.cls` into your namespace.
2. Create two Credentials entries: phone number id with the access token, and verify token with the app secret.
3. Add `MondayRush.WhatsApp.Operation` and set `CredentialsName`.
4. Add `MondayRush.WhatsApp.InboundService` with your process as `TargetConfigName`, `AllowedSenders` and `WebhookCredentials`.
5. Create a web application with `MondayRush.WhatsApp.Webhook` as dispatch class and no login. Its role needs the database of the global `^MondayRush.WhatsApp` and the database with the credential passwords.
6. Give Meta the callback address (`.../webhook`) and the verify token, and subscribe to `messages`.

Details, settings, limits and code: [adapter guide](docs/WHATSAPP_ADAPTER.md). A small production: [sample production](https://github.com/mwaseem75/iris-sco-monday-rush/tree/main/samples/whatsapp-adapter). Setting up Meta: [setup guide](docs/WHATSAPP_SETUP.md).

## What it does

1. **It says what to do first.** 52 actions, ranked by severity and then by the money at stake. Each one has a reason and up to five lines of evidence that you can open.
2. **Sam can decide from his phone.** A WhatsApp adapter, operation and service (idea DPI-I-882). Type `APPROVE 1` in the chat and the action moves to "Approved" on the board. The briefing and alert were sent to a real phone through Meta's Cloud API on Dec 18 ([proof](https://github.com/mwaseem75/iris-sco-monday-rush#verified-live-on-whatsapp)); replies and buttons are tested on the local stand-in.
3. **It writes back to SCO.** Approve, snooze and dismiss change the action's SCO issue, so SCO stays the place where the decision is recorded.
4. **Every figure can be checked.** `verify` recomputes the numbers from the CSV files with separate code and compares them with the app, and the app has a 17-check self-check page. The plan is a greedy rule you can follow by hand. There is no model in the loop.
5. **It goes past the four tasks.** Every open store order gets a verdict (ships now, ships when a delivery arrives, or blocked), each supplier gets a delivery slack in days, and a lot can be put on quality hold.
6. **One command, on the real SCO image.** The data and the app are inside the image. A GitHub workflow runs the install and the checks on every push.

## Features


**The four contest tasks**

| Feature | What it does | Read more |
|---|---|---|
| Supplier on-time KPI | On-time delivery by supplier and carrier, from purchase orders and supply shipments. Overall 82.8%; Ribbon & Box Packaging is best, Prairie Crunch Snacks worst. | [the four contest tasks](https://github.com/mwaseem75/iris-sco-monday-rush#the-four-contest-tasks) |
| Next lot to pack | `GET /monday-rush/lots/next?item=PART004` returns the lot that expires next and skips empty, expired and too-soon lots, with the reason when nothing qualifies. | [task 2](https://github.com/mwaseem75/iris-sco-monday-rush#the-four-contest-tasks), [API](docs/API.md) |
| Humidity alerts | An Interoperability production reads a weather feed and keeps one SCO issue open per location while humidity is high. Replay, live and storm modes. | [task 3](https://github.com/mwaseem75/iris-sco-monday-rush#the-four-contest-tasks) |
| Warehouse dashboard | Expiring stock, late sales orders and revenue by product on the Monday page, an IRIS Analytics dashboard and a Workbench layout. | [task 4](https://github.com/mwaseem75/iris-sco-monday-rush#the-four-contest-tasks), [screens](docs/SCREENS.md) |

**What Sam gets beyond the tasks**

- **Basket readiness plan.** Can we pack the plan? Serves demand by need date from stock and open deliveries, first expiry first, and adds each supplier's usual delay. More: [planning notes](docs/PLANNING.md).
- **Ranked actions with Why.** 52 actions (reorder, expedite, call supplier, use first, sell off, write off), ranked by severity and money at stake, each with its evidence. More: [planning notes](docs/PLANNING.md).
- **Write-back to SCO.** Approve, snooze and dismiss change the action's SCO issue, so SCO stays the record of the decision. More: [more than the four tasks](https://github.com/mwaseem75/iris-sco-monday-rush#more-than-the-four-tasks).
- **Store order desk.** Every open store order gets a verdict: ships now, ships when a delivery arrives, or blocked. More: [store orders](docs/PLANNING.md#store-orders).
- **Delivery slack.** How many days each supplier can be late before baskets are lost. More: [planning notes](docs/PLANNING.md).
- **Quality holds.** Take one lot out of the plan after a failed inspection, and release it later. More: [more than the four tasks](https://github.com/mwaseem75/iris-sco-monday-rush#more-than-the-four-tasks).
- **What changed, print sheet, tour.** Compare today with the plan Sam last reviewed, print a one-page Monday sheet, or take a nine-step tour of the page. More: [more than the four tasks](https://github.com/mwaseem75/iris-sco-monday-rush#more-than-the-four-tasks).

**Channels and reports**

- **WhatsApp for Sam.** An adapter, operation and service for the WhatsApp Business Cloud API (idea DPI-I-882). Sam reads the briefing and decides by reply or by tapping reply buttons and list rows, with an optional card, reminder and deputy for each new severity 1 action: `ACTIONS`, `APPROVE 1`, `ORDERS`, `WHATIF`. A button sends a test message to your own number. A local stand-in plays the phone, and `scripts/sams-monday.sh` plays a whole morning on it. More: [WhatsApp guide](docs/WHATSAPP.md), [Sam's Monday](docs/SAMS_MONDAY.md), [live setup](docs/WHATSAPP_SETUP.md), [the production](https://github.com/mwaseem75/iris-sco-monday-rush#interoperability-production).
- **REST API and OpenAPI.** 42 routes described in `openapi.yaml`, with a Swagger UI page that works offline. More: [API guide](docs/API.md).
- **Power BI.** A Power BI Project over read-only SQL views: pick a supplier, see its late shipments, decide whom to call. More: [Power BI guide](docs/POWER_BI.md).

**Engineering**

- **Checks you can run.** `verify` recomputes the numbers from the CSV files with separate code; a self-check page runs 17 checks in about a second. More: [how to verify](https://github.com/mwaseem75/iris-sco-monday-rush#how-to-verify).
- **IPM module.** `module.xml`, module `monday-rush` 1.0.0, loaded in the running container with one script. More: [IPM guide](docs/IPM.md).
- **Embedded Python.** A supplier reliability score and a plain sentence per supplier, from its delivery history. More: [more than the four tasks](https://github.com/mwaseem75/iris-sco-monday-rush#more-than-the-four-tasks).
- **Second dataset.** Install `frost-week` to see the plan, actions and supplier table change. More: [frost-week](https://github.com/mwaseem75/iris-sco-monday-rush#a-second-dataset-frost-week).
- **One-command install.** Data and app are in the image; a GitHub workflow runs the install and the checks on every push. More: [install](https://github.com/mwaseem75/iris-sco-monday-rush#install).

## Online demo

Open https://54-208-117-133.sslip.io/ on a computer or a phone. There is no login and nothing to install. It is the same app as the Docker install, running on one small cloud server (Docker, with Caddy for HTTPS).

- **What you can use:** the Monday page, the actions and their Why, store orders, delivery slack, quality holds, the print sheet, the tour, Sam's phone (the local stand-in, with `ACTIONS`, `APPROVE 1` and the rest), **Send me a test message**, the API page and the self-check page.
- **What is not there:** the SCO management portal and the Analytics dashboard link, which stay closed to the public. WhatsApp is in mock mode, so no message leaves the server.
- **Resets:** the demo goes back to its starting data every 3 hours, so one visitor's decisions do not stay for the next.
- **Please be gentle:** it is one small server. It may be taken down after the contest.

## Try it in three minutes

1. `docker compose up -d --build --wait` (about 4 minutes the first time, plus the download of the 3.9 GB SCO image if you do not have it yet; 6 GB of disk).
2. Open http://localhost:52773/monday-rush/ and sign in as `superuser` / `SYS`.
3. Press **Open Sam's phone**, type `ACTIONS`, then `APPROVE 1`: the action moves to "Approved" on the board and SCO's issue changes status.
4. Press **Tour** for nine steps over the page, or open http://localhost:52773/monday-rush/selfcheck for 17 checks.

## What Sam sees

<p align="center"><img src="docs/img/monday-phone.png" width="900" alt="Sam's phone beside the board, after one approval tapped on a button in the chat"></p>

<p align="center"><em>Sam's phone beside the board. One <code>APPROVE 1</code> in the chat, and the action is under "Approved".</em></p>

<table>
  <tr>
    <td width="50%"><img src="docs/img/actions-why.png" alt="An action with its evidence"><br><sub><b>Why this action.</b> The reason, the money and the evidence lines.</sub></td>
    <td width="50%"><img src="docs/img/monday-orders.png" alt="Store orders with a verdict for each"><br><sub><b>Store orders.</b> A verdict for every open order, with the date and what it waits for.</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/img/delivery-slack.png" alt="Delivery slack per supplier"><br><sub><b>Delivery slack.</b> How many days each supplier can be late before a basket fails.</sub></td>
    <td width="50%"><img src="docs/img/lots-hold.png" alt="A lot on hold and the plan change"><br><sub><b>Quality hold.</b> One lot out of the plan, and the orders that moved.</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/img/humidity-alert.png" alt="The humidity alert as an SCO issue"><br><sub><b>Humidity alert.</b> The reading crosses the limit and an SCO issue opens.</sub></td>
    <td width="50%"><img src="docs/img/print-sheet.png" alt="The one-page print sheet"><br><sub><b>Print sheet.</b> One page for the warehouse wall.</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/img/powerbi-whom-to-call.png" alt="Power BI: whom do I call?"><br><sub><b>Power BI.</b> Pick a supplier, see its late shipments, decide whom to call.</sub></td>
    <td width="50%"><img src="docs/img/api-docs.png" alt="The API page"><br><sub><b>REST API.</b> Swagger page served by the app, works offline.</sub></td>
  </tr>
</table>

More pictures: [screenshots](docs/SCREENS.md).

## The four contest tasks

Numbers are for `asOf` 2026-12-11 and a 21 day minimum. All dates in the app follow `asOf`, not the clock.

| # | Task, as worded | Where it is | Try it |
|---|---|---|---|
| 1 | "a KPI for on-time delivery by supplier, using purchase orders and supply shipments" | KPI `MR_SupplierOnTimePct`, the Suppliers table | open the page, or `bash scripts/verify.sh` |
| 2 | "an API that takes an item and returns the in-stock lot that expires next, skipping expired lots or lots expiring too soon (within the next 3 weeks)" | `GET /monday-rush/lots/next` | `curl -u superuser:SYS "http://localhost:52773/monday-rush/lots/next?item=PART004"` (in PowerShell write `curl.exe`) |
| 3 | "ingest humidity data for the warehouse location from a weather source, and create an issue when humidity is high" | `MondayRush.WeatherAdapter`, issue `MR-HUMIDITY-LOC-WARE-001` | press **Start test storm** on the page, then open SCO's issue list |
| 4 | "a dashboard with the KPIs you think Sam cares about most, such as % expiring inventory, # of late sales orders, total revenue by product, and the above functionality" | the Monday page, an Analytics dashboard, a Workbench layout | open http://localhost:52773/monday-rush/ |

**1. Supplier on-time.** Three KPIs on `SupplyShipmentCube`, by supplier or carrier. On time means delivered on or before the purchase order's requested delivery date. Best are Ribbon & Box Packaging (97.4%) and North Pole Confections (94.4%), worst Prairie Crunch Snacks (59.6%) and Golden Oven Bakery (63.7%); overall 1,381 of 1,667 (82.8%). The Suppliers table also shows a reliability score ([Embedded Python](https://github.com/mwaseem75/iris-sco-monday-rush#more-than-the-four-tasks)).

**2. Next lot to pack.** `item` is a part id in any letter case, or a product name. Empty lots are ignored, expired means before `asOf`, too soon means before `asOf` plus 21 days. A lot that expires exactly on day 21 is usable (the `boundary` setting reads it the other way). An unknown item is a 404; an item with nothing usable is a 200 with `lot: null`, a reason and the skipped lots. Checked for all 16 parts; PART004 gives lot `d205327a` and skips four.

**3. Humidity alerts.** An Interoperability production inside SCO reads the readings and keeps one open issue per location while humidity is at or above 75% (critical at 85%), and closes it when it falls. It was written by hand; the Data Integration wizard is not used. Modes: `replay` (default) plays one recorded week through the `weather-feed` container, `live` reads Open-Meteo every 30 minutes, `storm` holds 96% until you end it. On the default date the warehouse reads 70%, below the warning; set the date to 2026-12-08 and it reads 92% with an issue open. The limits are demo assumptions, not a food standard.

**4. Warehouse dashboard.** The Monday page shows expired and expiring stock, late sales orders (1,035 of 3,620: 946 delivered late and 89 open and overdue) and revenue by product, from KPIs on SCO's cubes (`kpi/`). The same figures are in `GET /monday-rush/kpis/summary`, an [IRIS Analytics dashboard](http://localhost:52773/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=MondayRush/Monday%20Rush.dashboard) (sign in again) with six gauges, four charts and their tables, and a Workbench layout.

<p align="center"><img src="docs/img/analytics-dashboard.png" width="720" alt="The IRIS Analytics dashboard: six gauges, then charts and tables for expiring stock, late orders, revenue by basket and supplier deliveries"></p>

## Power BI report

A Power BI Project over read-only SQL views (`MondayRush.Bi*`), with three pages for Sam's questions. Setup and the report file are in the [Power BI guide](docs/POWER_BI.md).

**Whom do I call?** A supplier slicer, KPI cards, a supplier table sorted by revenue at risk, and the late shipments of the chosen supplier.

<p align="center"><img src="docs/img/powerbi-whom-to-call.png" width="760" alt="Power BI page: whom do I call? Supplier slicer, KPI cards, supplier table and late shipments"></p>

**What expires?** A product slicer and the lots table, coloured by days left.

<p align="center"><img src="docs/img/powerbi-what-expires.png" width="760" alt="Power BI page: what expires? A product slicer and the lots table coloured by days left"></p>

**Can we pack the plan?** Readiness by basket, with the part that runs short first.

<p align="center"><img src="docs/img/powerbi-can-we-pack.png" width="760" alt="Power BI page: can we pack the plan? Readiness by basket"></p>

## More than the four tasks

- **Basket readiness.** A greedy plan serves demand by need date from stock (first expiry first, 21 days left) and open deliveries. `riskAdjusted` (default) adds each supplier's usual delay. Result: 7,202 of 10,577 baskets (68.1%) and $190,716 of revenue at risk. Rules: [planning notes](docs/PLANNING.md).
- **Ranked actions with Why.** 52 actions (reorder, expedite, call supplier, use first, sell off, write off; 49 wait for a decision on the page), ranked by severity and then money at stake, each with a one-line reason, and up to five lines of evidence. Reorder, expedite and use-first actions also have a decide-by date. Severity 1 to 3 become SCO issues; approve, snooze and dismiss change them, and Undo (on the page or `UNDO` on the phone) takes a decision back. "Decisions today" logs who decided what, and where.
- **Store orders.** Every open store order gets a verdict: ships now, ships when a delivery arrives (with the date and the supplier), or blocked (with the part it waits for). 504 orders: 185 ship now, 319 ship later, 0 blocked, 82 already late. Orders are served by promise date, then order date. Page, `GET /monday-rush/orders`, WhatsApp `ORDERS`. Rule and limits: [the planning notes](docs/PLANNING.md#store-orders).
- **Delivery slack.** Runs the plan with one supplier's deliveries pushed back by 0 to 14 days. North Pole Confections has 0 days of slack, Harvest Hollow Nut Co. 1, Ribbon & Box Packaging 2, Cocoa Ridge Chocolatiers 4, Prairie Crunch Snacks 10, Golden Oven Bakery 14 or more. `GET /monday-rush/slack`, the panel, WhatsApp `WHATIF Ribbon 3`.
- **Quality holds.** A hold takes one lot out of the plan, the actions, the next-lot answer and the store orders, for example after a failed inspection. It is kept in `^MondayRush`, can be released, and never changes SCO's own tables. `GET` and `POST /monday-rush/holds`, `DELETE /monday-rush/holds/{lotId}`, the Hold button, WhatsApp `HOLD` and `RELEASE`. SCO's own cube KPIs read SCO's data and do not see holds.
- **What changed.** **Mark as reviewed** keeps the plan; the panel and `GET /monday-rush/changes` compare the plan with it: packable baskets, revenue at risk, new and gone actions, holds, humidity.
- **Print Monday sheet.** One page (A4 or Letter) with the top actions, suppliers to call, orders that will miss their promise, lots expiring first, holds and humidity.
- **Tour.** Nine steps over the real page, also at `?tour=1`. It changes nothing.
- **WhatsApp for Sam.** An adapter, operation and service for the WhatsApp Business Cloud API (idea DPI-I-882). Sam gets the briefing and alerts and decides by reply: `BRIEF`, `ACTIONS`, `APPROVE n`, `DISMISS n`, `SNOOZE n`, `CHANGES`, `ORDERS`, `ORDER <id>`, `WHATIF`, `HOLD`, `RELEASE`, `UNDO`, `LOG`, `HELP`. It is off after install; the page's **WhatsApp for Sam** panel switches it to `mock`, and http://localhost:8089/ is a local stand-in for the phone. Live mode needs a Meta business account. The briefing and an alert were sent to a real phone through Meta's Cloud API on Dec 18, 2026; receiving Sam's replies from Meta was not verified, and everything else was tried on the stand-in only ([more on this](https://github.com/mwaseem75/iris-sco-monday-rush#verified-live-on-whatsapp)). Setup: [setup guide](docs/WHATSAPP_SETUP.md). More: [WhatsApp guide](docs/WHATSAPP.md).
- **Power BI.** A [Power BI Project](bi/powerbi) over the read-only views `MondayRush.Bi*` (ODBC, `localhost:1973`, namespace `SC`): pick a supplier, see its late shipments, decide whom to call. Windows only. See [Power BI guide](docs/POWER_BI.md).
- **IPM.** `module.xml`, module `monday-rush` 1.0.0; `bash scripts/ipm-load.sh` loads it in the running container. See [IPM guide](docs/IPM.md).
- **Embedded Python.** `python/mondayrush/lead_times.py` (standard library only) scores each supplier's reliability from its delivery history, for example "Cocoa Ridge Chocolatiers is late 11% of the time; plan on 3 extra days, 6 in a bad week."
- **OpenAPI.** `docs/openapi.yaml` describes every endpoint ([file](docs/openapi.yaml)); the app serves it at `/monday-rush/openapi.yaml` and as a Swagger UI page at `/monday-rush/api-docs`, which works offline. A short list is in [API guide](docs/API.md).
- **Self-check.** `/monday-rush/selfcheck` (page) and `/monday-rush/selfcheck.json` run 17 quick checks of the running app in about a second.

More pictures: [screenshots](docs/SCREENS.md).

### A second dataset: frost-week

Synthetic rows in the contest CSV format, in the [frost-week folder](data/scenarios/frost-week) and written by the [dataset script](scripts/make-scenario-dataset.py): a supplier (Mistletoe Imports) with 12 purchase orders and shipments, 9 lots of PART001, PART004 and PART008, and 8 late sales orders. Install it with `-Scenario frost-week` / `--scenario frost-week`; the image is rebuilt, and an install without the option goes back. Then Mistletoe Imports tops the supplier table (70.0% late), the top reorder drops to 10,386 Chocolate Santas, and 7,490 baskets can be packed. Before and after: [the dataset notes](data/DATA.md#what-it-changes).

## Bonus Table

| Bonus Title | Proof | Added with "+" |
|---|---|---|
| Build Your Own Dataset | The `frost-week` scenario in the [frost-week folder](data/scenarios/frost-week), written by the [dataset script](scripts/make-scenario-dataset.py). Install it with `-Scenario frost-week` / `--scenario frost-week` ([how](https://github.com/mwaseem75/iris-sco-monday-rush#a-second-dataset-frost-week), [dataset notes](data/DATA.md)) | + |
| Business Intelligence Visualization | Power BI only. A [Power BI Project](bi/powerbi) over read-only SQL views, with a [guide](docs/POWER_BI.md). The report is [MondayRush.pbix](bi/MondayRush.pbix), with a [PDF copy](bi/MondayRush.pdf). Three pages: [whom to call](docs/img/powerbi-whom-to-call.png), [what expires](docs/img/powerbi-what-expires.png), [can we pack](docs/img/powerbi-can-we-pack.png) | + |
| Embedded Python | [lead-times script](python/mondayrush/lead_times.py): median, p90 and spread of days late, a 0 to 100 reliability score and a sentence per supplier. Used by `MondayRush.PlanData`, so it shows in the Suppliers table, in the "call supplier" action, in `GET /readiness` and in the SQL view `BiSupplierSummary`. 24 Python tests and 7 IRIS tests | + |
| Docker Container Usage | [Dockerfile](Dockerfile) and [compose file](docker-compose.yml): one command builds an SCO image with the data and the app inside and starts it with the weather feed and the WhatsApp stand-in ([Install](https://github.com/mwaseem75/iris-sco-monday-rush#install)) | + |
| IPM Package Deployment | [module file](module.xml) and [IPM guide](docs/IPM.md). The image has the IPM client, and the CI job loads the module with `zpm "load"` ([load script](scripts/ipm-load.sh)). The registry install, `zpm "install monday-rush"`, is untested until the listing is published | + |
| Online Demo | https://54-208-117-133.sslip.io/ ([what is there](https://github.com/mwaseem75/iris-sco-monday-rush#online-demo)): the app on a small AWS server, HTTPS, no login, data reset every 3 hours | + |
| Implement an InterSystems Community Idea | [DPI-I-882, "Introduce a whatsapp adapter for IRIS Interoperability"](https://ideas.intersystems.com/ideas/DPI-I-882): adapter, operation and service in the [WhatsApp classes](src/MondayRush/WhatsApp), used by the briefing and the alerts ([WhatsApp guide](docs/WHATSAPP.md)) | + |
| Find a Bug in Supply Chain Orchestrator | Two reports filed: [issue #111, creating a custom object removes the package-versions endpoints](https://github.com/intersystems-community/sco-bug-reports/issues/111), and [issue #112, LoadBOM returns OK after a failed load](https://github.com/intersystems-community/sco-bug-reports/issues/112) | + |
| Complete the Survey | Submitted on Dec 19, 2026 through the contest survey form. | + |
| First Article on Developer Community | [Monday Rush: what do I do first on Monday morning? An add-on for Supply Chain Orchestrator](https://community.intersystems.com/post/monday-rush-what-do-i-do-first-monday-morning-add-supply-chain-orchestrator) | + |
| Second Article on Developer Community | [Monday Rush: a WhatsApp adapter for InterSystems IRIS productions](https://community.intersystems.com/post/monday-rush-whatsapp-adapter-intersystems-iris-productions) | + |

## Three-minute tour for reviewers

A longer version, with what you should see at each step, is in the [guided walkthrough](docs/WALKTHROUGH.md).

1. Start it (see [Install](https://github.com/mwaseem75/iris-sco-monday-rush#install)), open http://localhost:52773/monday-rush/ and sign in as `superuser` / `SYS`. The page says 7,202 of 10,577 planned baskets can be packed.
2. Under "Needs your decision", open **Why** on the first action, "Reorder 11,136 Dark Chocolate Santas": the money at stake and the evidence.
3. Press **Approve**, then open http://localhost:52773/api/SC/scdata/v1/issues/MR-REORDER-PART008. SCO's issue has the status "workflow action triggered".
4. Press **Open Sam's phone** at the top. A WhatsApp test chat slides in beside the board. Type `ACTIONS`, then `APPROVE 1` (`HELP` lists the rest), and the action appears under "Approved" on the board within a few seconds.
5. In "Store orders", read the strip (185 ship now, 319 ship when a delivery arrives, 0 blocked, 82 already late) and open a row for "Why this verdict".
6. Under "Next lot to pack", enter `PART008`, press **Find lot**, then **Hold this lot** on the lot it shows (`992db0b1`): the banner says the plan changed by -20 baskets and the store orders panel says 6 orders changed verdict. **Release** puts everything back.
7. Press **Tour** for nine steps over the same page, or open http://localhost:52773/monday-rush/api-docs for the API and http://localhost:52773/monday-rush/selfcheck for 17 checks of the running app.

## Install

You need Docker with Compose v2 (4 GB of memory for Docker is enough), about 6 GB of free disk space, free ports 52773, 1973 and 8089, and internet for the first build. The build takes about 4 minutes once the 3.9 GB SCO image is on your machine; downloading that image the first time depends on your connection. Tested on Windows with Docker Desktop and in WSL2 Ubuntu. One command, in a terminal in the repository folder:

```bash
git clone https://github.com/mwaseem75/iris-sco-monday-rush.git
cd iris-sco-monday-rush
docker compose up -d --build --wait
```

> [!IMPORTANT]
> **Linux:** `docker` needs `sudo` unless your user is in the `docker` group. Either write `sudo docker compose up -d --build --wait`, or add yourself once with `sudo usermod -aG docker $USER` and log in again. On Windows and macOS no `sudo` is needed.

Then open http://localhost:52773/monday-rush/ (keep the last slash) and sign in as `superuser` / `SYS`. That login is the local development default of the SCO image; keep the stack off networks you do not trust.

The build starts from the pinned SCO image, downloads the 17 contest CSV files (commit `90f15b9`, each checked against `scripts/dataset.sha256`), loads them and sets up the app, cubes, KPIs, weather and WhatsApp. The data is inside the image and nothing is mounted. `.env.example` lists the ports you can change.

**Options.** The scripts run the same command, add what you ask for and run the checks (about 3 minutes more):

```powershell
powershell -ExecutionPolicy Bypass -File scripts\install.ps1    # Windows PowerShell
```

```bash
bash scripts/install.sh                                         # Git Bash, Linux, macOS
```

| Option (PowerShell / bash) | Adds |
|---|---|
| `-Scenario frost-week` / `--scenario frost-week` | [the second dataset](https://github.com/mwaseem75/iris-sco-monday-rush#a-second-dataset-frost-week); or `SCENARIO=frost-week docker compose up -d --build --wait` |
| `-Workbench` / `--workbench` | [SCO Workbench](https://github.com/intersystems-community/sco-workbench) at commit `552b3cc` on http://localhost:3000/workbench?view=dashboard, with `dashboards/monday-rush.json` |
| `-Ipm` / `--ipm` | loads the app as an IPM module ([IPM guide](docs/IPM.md)) |

**Stop and reset.** `docker compose stop` keeps the data; `docker compose down -v` returns to the data in the image. A second copy needs its own `COMPOSE_PROJECT_NAME`. For a single container: `docker build -t monday-rush . && docker run -d -p 52773:52773 -e EMBED_FEEDS=1 monday-rush` ([the demo notes](docs/DEMO.md#one-container)). The SCO portal is at http://localhost:52773/csp/sys/UtilHome.csp. Apple Silicon: only amd64 was tested.

## Troubleshooting

| What you see | Likely cause | What to do |
|---|---|---|
| `port is already allocated` | Another program uses 52773, 1973 or 8089 | Stop it, or copy `.env.example` to `.env` and change the ports |
| `permission denied` from `docker` on Linux | Your user is not in the `docker` group | Use `sudo`, or add yourself once (see the note under [Install](https://github.com/mwaseem75/iris-sco-monday-rush#install)) |
| A second copy of the stack replaces the first | Both use the same Compose project name and ports | Give the second copy its own `COMPOSE_PROJECT_NAME` and its own ports in `.env` |
| The phone panel is empty or says WhatsApp is off | WhatsApp is off after install | Press **Open Sam's phone**; it switches the channel to the local stand-in |
| The numbers differ from this README | The date or settings were changed | Set the date back to 11 Dec 2026 and 21 days, or run `docker compose down -v` to return to the data in the image |
| The Analytics Portal asks you to sign in again | Each portal session holds a Community Edition licence slot until sign-out | Sign out of the portal when you are done |
| Humidity alerts stop working after an SCO upgrade | The production items were replaced | Run `scripts/weather-setup` |

## How to verify

Run with `powershell -ExecutionPolicy Bypass -File scripts\<name>.ps1` or `bash scripts/<name>.sh`, with the stack up. Scripts that change settings put them back. `verify`, `test` and the browser check also pause the 10 minute sync task while they run and resume it; `scripts/sync-task` shows or sets that by hand.

| Script | Covers |
|---|---|
| `verify` | recomputes the numbers from the CSV files with separate code and compares them with the app: 17 tables, 7 cubes, the lot rule for 16 parts, and the dashboard, readiness, analytics, Power BI view, API, store order and WhatsApp checks. Ends with `VERIFY PASSED` and the counts |
| `test` | 147 ObjectScript unit tests (about 4 to 8 minutes) |
| `screen-test` | every file and API call the Monday page makes, and the fields it reads |
| `python scripts/browser-check.py` | the page in headless Edge or Chrome: evidence, store orders, tour, holds, print sheet |
| `python -m unittest discover -s python/tests` | 31 tests of `lead_times` and the slack text, no containers |
| `python -m unittest discover -s tests` | 5 tests of the frost-week files |
| `python scripts/check-links.py` | every link and image in the Markdown files |
| `bash scripts/ipm-load.sh` | the IPM load |

`python scripts/screenshots.py` rebuilds the pictures in `docs/img`. The GitHub workflow `install-test` runs the install and these checks except the browser check, with looser time limits for the slower runner (`MR_PLAN_LIMIT=15` against 5 s here, and likewise for settings changes).

## Architecture

```
 contest CSV files ──► SC_Data tables in SCO (read only)
                              │
       ┌──────────────────────┼─────────────────────────┐
       ▼                      ▼                         ▼
 SCO cubes and KPIs     MondayRush.Engine        SCO production (Interoperability)
 (IRIS Analytics)       plan, actions, store     ├─ weather feed  ◄── weather-feed container
                        orders, slack, holds     └─ WhatsApp      ◄─► whatsapp-mock container
       │                      │                         │
       └──────────────► REST API  /monday-rush ◄────────┘
                              │
     Monday page · print sheet · WhatsApp · Power BI (SQL views) · SCO issues (write-back)
```

- **Data:** SCO's own tables (`SC_Data`), loaded from the contest CSV files. The app only reads them. Its own state (settings, decisions, holds, snapshots) is in the global `^MondayRush`.
- **Plan engine:** `MondayRush.Engine`, `PlanRules`, `StoreOrders`, `Slack`, `Holds`: one plan, cached by settings, recomputed in the background after a change.
- **SCO side:** cubes and KPIs (`kpi/`), a custom object and an Interoperability production for weather and WhatsApp, issues through SCO's data API, a Task Manager job every 10 minutes (`SyncTask`).
- **Outside SCO's code:** `python/mondayrush` (Embedded Python), `tools/weather-feed` and `tools/whatsapp-mock` (small standard library Python containers).
- **Interfaces:** the Monday page (`web/`), the REST API (`MondayRush.Api`), WhatsApp, SQL views for Power BI.

### Interoperability production

The items live in SCO's own production, `SC.Core.BP.SCDefaultProduction` in namespace SC, under the category MondayRush. The weather feed is a business service with its own adapter that reads the `weather-feed` container and hands each batch to an operation that stores the readings and opens or closes the humidity issue. WhatsApp is a business service (the webhook), a business process that answers commands, and a business operation that sends through a custom outbound adapter for the WhatsApp Business Cloud API. In mock mode the adapter talks to the `whatsapp-mock` stand-in. To go live, see the [setup guide](docs/WHATSAPP_SETUP.md). Sending was tested live on Dec 18, 2026; receiving was not.

| Item | Class | What it does |
|---|---|---|
| `MondayRush.WeatherService` | `MondayRush.WeatherService` | Business service on `MondayRush.WeatherAdapter`: polls the weather feed and passes each batch on |
| `MondayRush.WeatherSaver` | `MondayRush.WeatherSaver` | Business operation: stores a batch of readings and opens or closes the humidity issue |
| `MondayRush.HumidityAnalysis` | `MondayRush.HumidityAnalysis` | Business process: fills in the analysis SCO makes for a humidity issue |
| `SC.Core.BP.Service.SingleIssueBS` | `SC.Core.BP.Service.SingleIssueBS` | SCO's single-issue service, added to the production by the setup so queued analyses can run |
| `MondayRush.WhatsApp.InboundService` | `MondayRush.WhatsApp.InboundService` | Business service: takes the webhook JSON and sends one message per allowed sender to the process |
| `MondayRush.WhatsAppCommands` | `MondayRush.WhatsAppCommands` | Business process: answers what Sam types and sends what Monday Rush pushes |
| `MondayRush.WhatsAppDecision` | `MondayRush.WhatsAppDecision` | Business process (BPL): looks after one action that waits for Sam. Sends the card, waits, reminds, then asks a deputy, and stops as soon as the action is decided (off by default, see [Decision requests](docs/WHATSAPP.md#decision-requests)) |
| `MondayRush.WhatsAppGate` | `MondayRush.WhatsAppGate` | Business service for code outside the production (REST, tasks): hands a message to the process, and waits unless it is a decision request |
| `MondayRush.WhatsApp.Operation` | `MondayRush.WhatsApp.Operation` | Business operation on `MondayRush.WhatsApp.OutboundAdapter`: sends text, button, list and template messages |

<p align="center"><img src="docs/img/production.png" width="900" alt="The Production Configuration page of SC.Core.BP.SCDefaultProduction, filtered to the MondayRush category: three services, three processes and two operations, all green"></p>

The Visual Trace of one `ACTIONS` command typed in the stand-in chat: the inbound service, the command process and the operation that sends the answer.

<p align="center"><img src="docs/img/production-trace.png" width="900" alt="The Visual Trace of one WhatsApp command: InboundMessage to WhatsAppCommands, TextRequest to the operation, SendResponse back"></p>

The Visual Trace of a decision request nobody answered: the card (`ButtonsRequest`), the alarm for the first wait, the reminder, the alarm for the second wait and the text to the deputy.

<p align="center"><img src="docs/img/production-decision.png" width="900" alt="The Visual Trace of a decision request nobody answered: the card, the first alarm, the reminder, the second alarm and the text to the deputy"></p>

The diagram of the process, `MondayRush.WhatsAppDecision`, in the Business Process Designer: the steps Send card, Wait for reminder, Reminder, Wait for escalation, Escalate to deputy, No deputy and Done, each behind a check that the action is still waiting.

<p align="center"><img src="docs/img/production-decision-bpl.png" width="420" alt="The diagram of MondayRush.WhatsAppDecision in the Business Process Designer: Send card, Wait for reminder, Reminder, Wait for escalation, Escalate to deputy, No deputy and Done, with a check of whether the action is still waiting before each step"></p>

## Repository layout

```
Dockerfile, docker-compose.yml   one image with the data and the app, plus two small stand-in containers
module.xml                       the IPM module
src/MondayRush/                  ObjectScript: plan engine, REST API, weather and WhatsApp (WhatsApp/)
python/                          Embedded Python (mondayrush/) and its tests
web/                             the Monday page, the tour and the bundled Swagger UI
kpi/, dashboards/                SCO KPI definitions and the Workbench layout
bi/                              the Power BI project (powerbi/) and the report file
data/                            the frost-week scenario and the recorded weather
tools/                           weather-feed and whatsapp-mock
samples/whatsapp-adapter/        a small production that uses only the WhatsApp adapter classes
docker/                          build and start scripts used inside the image
scripts/                         install, verify, test, screenshots, link check
tests/                           ObjectScript unit tests and the tests of the frost-week files
docs/                            the notes listed under Documentation, openapi.yaml and the pictures
```

## Documentation

| Guide | What is in it |
|---|---|
| [guided walkthrough](docs/WALKTHROUGH.md) | 17 steps to try the app, online and on your own install, with what you should see |
| [planning notes](docs/PLANNING.md) | the plan, the actions, delivery slack, store orders, the reliability formula |
| [API guide](docs/API.md), [OpenAPI file](docs/openapi.yaml) | the REST API |
| [WhatsApp guide](docs/WHATSAPP.md) | the adapter, commands, live mode, the stand-in |
| [adapter guide](docs/WHATSAPP_ADAPTER.md) | the adapter as a developer guide: parts, settings, limits, use in your own production |
| [setup guide](docs/WHATSAPP_SETUP.md) | setting up live WhatsApp step by step, with what I saw on Dec 18 |
| [Sam's Monday notes](docs/SAMS_MONDAY.md) | the scripted morning on the stand-in, with its transcript |
| [Power BI guide](docs/POWER_BI.md), [Power BI project notes](https://github.com/mwaseem75/iris-sco-monday-rush/tree/main/bi/powerbi) | the SQL views and the Power BI report |
| [IPM guide](docs/IPM.md) | the module and how it is loaded |
| [demo notes](docs/DEMO.md) | running a shared demo, the nightly reset |
| [screenshots](docs/SCREENS.md) | screenshots |
| [dataset notes](data/DATA.md), [weather data notes](https://github.com/mwaseem75/iris-sco-monday-rush/tree/main/data/weather), [KPI notes](https://github.com/mwaseem75/iris-sco-monday-rush/tree/main/kpi) | the data, the recorded weather and its credit, the KPI definitions |

## Known limits

- SCO rounds KPI percentages up. Workbench "Load sample data" fails on the contest files.
- The plan is a greedy rule you can check by hand, not an optimizer.
- The store order desk gives each open order one verdict from one flat rule. It never ships part of an order, never splits stock between warehouses, and only knows the deliveries on the purchase orders. The data does not link orders to baskets, so the desk does not add up to the basket plan; it only never promises more than the plan can pack.
- One warehouse, one shared login. Tested on Windows with Docker Desktop and in WSL2 Ubuntu, not on a separate Linux machine.
- Each Analytics Portal session holds a Community Edition licence slot until sign-out.
- WhatsApp: sending to a real phone through Meta was verified live on Dec 18, 2026; receiving Sam's replies from Meta was not (no message events reached the webhook), and buttons, lists, decision requests and Sam's Monday were tried on the stand-in only. The IPM registry install was not tested.
- In SCO, deleting an issue with a queued analysis stalls later analyses. After an SCO upgrade run `scripts/weather-setup` to restore the production items.

## Credits and licences

- Recorded weather: [Open-Meteo.com](https://open-meteo.com/) historical weather data, CC BY 4.0, 16 to 22 November 2026 in Harrisburg, Pittsburgh, Burlington, Omaha and Columbus, played as the week of 7 December. **The locations are synthetic. Only the weather is real.** Full credit and citation: [weather data notes](https://github.com/mwaseem75/iris-sco-monday-rush/tree/main/data/weather).
- API page: [Swagger UI](https://github.com/swagger-api/swagger-ui), Apache License 2.0, bundled in `web/swagger-ui` with its licence files.
- Sample data: the CrunchCo CSV files of [the organizers' repository](https://github.com/isc-chlangle/sc-developer-contest-setup) (MIT licence), downloaded when the image is built and not stored here.

## Licence

MIT, copyright (c) 2026 Muhammad Waseem, see [LICENSE](LICENSE). Built for the InterSystems Holiday Rush programming contest on Supply Chain Orchestrator.
