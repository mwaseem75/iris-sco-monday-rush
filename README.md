# Monday Rush

<!-- tldr:start -->
**TL;DR**
- An add-on for InterSystems Supply Chain Orchestrator (SCO) CE: a Monday morning decision list for Sam, who packs holiday gift baskets.
- Suppliers: on-time KPI `MR_SupplierOnTimePct`, lateness KPIs, and a supplier table with a reliability score (Embedded Python, `python/mondayrush/lead_times.py`).
- Store orders: every open store order gets a verdict, ships now, ships when a delivery arrives, or blocked (with the part it waits for), on the page, at `GET /monday-rush/orders` and by WhatsApp `ORDERS`.
- Expiring stock: the next lot to pack (`GET /monday-rush/lots/next?item=PART004`), expiry KPIs, and "use first" and write-off actions.
- Humidity: an adapter reads a weather feed and keeps one SCO issue open per location while it is damp.
- Dashboard: `http://localhost:52773/monday-rush/`, an IRIS Analytics dashboard and an optional Workbench layout; the REST API is described in `docs/openapi.yaml` with an interactive page at `/monday-rush/api-docs`, and `/monday-rush/selfcheck` runs 17 quick checks.
- WhatsApp: Sam gets the briefing and alerts and decides by reply, implementing the idea [DPI-I-882](https://ideas.intersystems.com/ideas/DPI-I-882) ([try it](#whatsapp-for-sam)).
- Extras: the `frost-week` dataset, a Power BI project in `bi/powerbi`, an IPM module (`monday-rush`) and an optional Superset report.
- Run it with Docker: `docker compose up -d --build --wait`, then open `http://localhost:52773/monday-rush/` (sign in `superuser` / `SYS`).
<!-- tldr:end -->

## Bonus table

| Bonus Title | Proof | Added with "+" |
|---|---|---|
| Build Your Own Dataset | The `frost-week` scenario in [data/scenarios/frost-week](data/scenarios/frost-week), written by [scripts/make-scenario-dataset.py](scripts/make-scenario-dataset.py); install it with `-Scenario frost-week` / `--scenario frost-week` or `SCENARIO=frost-week docker compose up -d --build --wait` ([try it](#try-the-frost-week-dataset), [data/DATA.md](data/DATA.md)) | + |
| Business Intelligence Visualization | Power BI only. The report is a Power BI Project in [bi/powerbi](bi/powerbi) over read-only SQL views, with [docs/POWER_BI.md](docs/POWER_BI.md); report built, file being added (`bi/MondayRush.pbix` is not in the repository yet, and there are no Power BI screenshots yet) |  |
| Embedded Python | The module [python/mondayrush/lead_times.py](python/mondayrush/lead_times.py): median, p90 and spread of days late, a 0 to 100 reliability score and a sentence per supplier. Used by `MondayRush.PlanData`, so it shows in the Suppliers table of the page, in the text of the "call supplier" action, in `GET /readiness` and in the SQL view `BiSupplierSummary` ([docs/PLANNING.md](docs/PLANNING.md#how-late-is-a-supplier-lead_times)); 24 Python tests and 7 IRIS tests | + |
| Docker Container Usage | [Dockerfile](Dockerfile) and [docker-compose.yml](docker-compose.yml): one command, `docker compose up -d --build --wait`, builds an SCO image with the data and the app inside and starts it with the weather feed and the WhatsApp stand-in ([Install](#install)) | + |
| IPM Package Deployment | [module.xml](module.xml) and [docs/IPM.md](docs/IPM.md); the image has the IPM client, and the CI job loads the module with `zpm "load"` from a copy inside the container (`scripts/ipm-load.sh`). A registry install, `zpm "install monday-rush"`, works only after the listing is published; it has not been run | + |
| Online Demo | in progress |  |
| Implement an InterSystems Community Idea | [DPI-I-882, "Introduce a whatsapp adapter for IRIS Interoperability"](https://ideas.intersystems.com/ideas/DPI-I-882): adapter, operation and service in [src/MondayRush/WhatsApp](src/MondayRush/WhatsApp), used by the briefing and the alerts; see [docs/WHATSAPP.md](docs/WHATSAPP.md) | + |
| Find a Bug in Supply Chain Orchestrator | in progress |  |
| Complete the Survey | in progress |  |
| First Article on Developer Community | in progress |  |
| Second Article on Developer Community | in progress |  |
| Video | in progress |  |

## Three-minute tour for reviewers

1. Start it with `docker compose up -d --build --wait`, open `http://localhost:52773/monday-rush/` and sign in as `superuser` / `SYS`: the page says 7,202 of 10,577 planned baskets can be packed.
2. In "What to do first" read the first action, "Reorder 11,136 Dark Chocolate Santas", with the money at stake and the reason.
3. Press **Approve** on that action.
4. Open `http://localhost:52773/api/SC/scdata/v1/issues/MR-REORDER-PART008` to see the SCO issue with the status "workflow action triggered".
5. Open `http://localhost:52773/monday-rush/api-docs` for the interactive API page, or `http://localhost:52773/monday-rush/selfcheck` for the seventeen checks of the running app.
6. In "Delivery slack" read how many days each supplier can run late before a basket fails (Ribbon & Box Packaging: 2), then move the slider for Harvest Hollow Nut Co. to 2 days: 127 baskets are lost.
7. In "Lots expiring first" press **Hold** on a lot (try `df50ef52`, 130 Dark Chocolate Santas): the banner says the plan changed by -43 baskets; **Release** puts the numbers back. Or send `HOLD df50ef52` in the WhatsApp stand-in.
8. In "Store orders" read the strip (185 ship now, 319 ship when a delivery arrives, 0 blocked, 82 already late), open any row for "Why this verdict", then put the lot from step 7 on hold again: the panel says "18 orders changed verdict" and links to them. `ORDERS` and `ORDER 59b1ba45` answer the same in the WhatsApp stand-in.
9. Press **Tour** (or open `http://localhost:52773/monday-rush/?tour=1`): nine steps, about three minutes, walk over the question, the top action and its "Why this action?" evidence, the store orders and which of them can still ship, the supplier to call, a hold, the delivery slack, the humidity alert, WhatsApp and the API and self-check pages. Arrow keys move, Esc closes, nothing is changed. Then press **Mark as reviewed**, put a lot on hold, and read "What changed since I last looked". **Print Monday sheet** gives one page for the printer.
10. The Humidity panel plays a real recorded week by default: set the date to 2026-12-08 on the page and the warehouse is at 92 %, with an SCO issue open ([data/weather](data/weather/README.md)).

## Sam's Monday

Sam runs the warehouse at CrunchCo, which packs holiday gift baskets. The Monday question: can we
pack the demand plan, and what do I do today? On the snapshot date, 11 December 2026, the screen
says 7,202 of 10,577 planned baskets can be packed (68.1%), $190,716 of revenue is at risk, and the
first job is to reorder Dark Chocolate Santas. All dates follow that date (`asOf`), not the clock.

<img src="docs/img/monday-screen.png" width="900" alt="The Monday page at 11 December 2026">

Also: [storm](docs/img/monday-screen-storm.png), [phone](docs/img/monday-screen-phone.png), [Workbench](docs/img/workbench-dashboard.png).

## Install

You need Docker with Compose v2 (4 GB of memory for Docker is enough), free ports 52773, 1973 and
8089, and internet for the first build. Windows, Linux and macOS work the same; on Linux your user
must be in the `docker` group.

```bash
git clone https://github.com/mwaseem75/iris-sco-monday-rush.git
cd iris-sco-monday-rush
docker compose up -d --build --wait
```

Then open `http://localhost:52773/monday-rush/` (keep the last slash) and sign in as `superuser` / `SYS`.

The build starts from the pinned SCO image, downloads the 17 contest CSV files (commit `90f15b9`, each
checked against `scripts/dataset.sha256`), loads them and sets up the app, cubes, KPIs, weather and
WhatsApp, so the data is inside the image and nothing is mounted. Measured with Docker at 4.8 GB:
2.5 to 3.5 minutes from nothing, 2.5 after a source change, 18 seconds for `down -v` then
`up -d --wait` (same data back). The image is 5.0 GB; at rest SCO uses 0.4 to 1 GB. To change ports,
copy `.env.example` to `.env`.

**Options.** The scripts run the same command, add what you ask for and run the checks:

```bash
powershell -ExecutionPolicy Bypass -File scripts\install.ps1    # Windows
bash scripts/install.sh                                         # Linux or macOS
```

| Option (PowerShell / bash) | Adds |
|---|---|
| `-Scenario frost-week` / `--scenario frost-week` | [the second dataset](#try-the-frost-week-dataset); or `SCENARIO=frost-week docker compose up -d --build --wait` |
| `-Bi` / `--bi` | [the optional Superset report](#optional-extra-superset-report) |
| `-Workbench` / `--workbench` | [SCO Workbench](https://github.com/intersystems-community/sco-workbench) at commit `552b3cc` on `http://localhost:3000/workbench?view=dashboard`, with `dashboards/monday-rush.json` |
| `-Ipm` / `--ipm` | [loading as an IPM module](#ipm) |

The checks keep a copy of the CSV files in `data/dataset/`. A script run takes 3 to 4 minutes and
ends with `VERIFY PASSED` and the counts of the checks.

The SCO portal is at `http://localhost:52773/csp/sys/UtilHome.csp`. The login is for local development
only. Keep this stack off networks you do not trust. No `sudo` needed.
**Apple Silicon:** only amd64 tested.

**Stop and reset.** `docker compose --profile workbench --profile bi stop` keeps the data;
`docker compose down -v` returns to the data in the image. For a second copy set
`COMPOSE_PROJECT_NAME`. `docker build -t monday-rush . && docker run -d -p 52773:52773 -e EMBED_FEEDS=1 monday-rush`
needs only one container ([DEMO.md](docs/DEMO.md#one-container)).

## The four tasks

Numbers are at `asOf` 2026-12-11 with a 21 day minimum. `scripts/verify` recomputes them from
`data/dataset/` with separate code and compares them with the app's API and, for KPIs, SCO's service.

| # | The task, as worded | Where it is | Check it |
|---|---|---|---|
| 1 | "a KPI for on-time delivery by supplier, using purchase orders and supply shipments" | KPI `MR_SupplierOnTimePct`, Suppliers table | the Suppliers table on the Monday page, or `bash scripts/verify.sh` (on time per supplier against the CSV files) |
| 2 | "an API that takes an item and returns the in-stock lot that expires next, skipping expired lots or lots expiring too soon (within the next 3 weeks)" | `GET /monday-rush/lots/next` | `curl -u superuser:SYS "localhost:52773/monday-rush/lots/next?item=PART004"` |
| 3 | "ingest humidity data for the warehouse location from a weather source, and create an issue when humidity is high" | `WeatherAdapter`, issue `MR-HUMIDITY-LOC-WARE-001` | press Test storm on the Monday page, then open SCO's issue list |
| 4 | "a dashboard with the KPIs you think Sam cares about most, such as % expiring inventory, # of late sales orders, total revenue by product, and the above functionality" | the Monday page, an Analytics dashboard, a Workbench layout | open `http://localhost:52773/monday-rush/` |

### 1. Supplier performance

- **In SCO:** three KPIs on `SupplyShipmentCube`, by supplier or carrier. A shipment's requested time is
  its purchase order's requested delivery date (the same in all 1,777 pairs). The Suppliers table and
  `GET /suppliers/performance` show them too.
- **On time** is delivered on or before the requested time: 100 minus late against requested.
- **Result:** best on time are Ribbon & Box Packaging (97.4%) and North Pole Confections (94.4%), worst
  Prairie Crunch Snacks (59.6%) and Golden Oven Bakery (63.7%). Overall 1,381 of 1,667 (82.8%);
  286 are late against requested, 673 against committed.

### 2. Next lot to pack

- **In SCO:** `MondayRush.Lots` reads SCO's product inventory behind an IRIS REST class.
- **Item:** the part id in any letter case, or the product name. An unknown item is a 404 with a
  message; an item with nothing usable is a 200 with `lot: null`, a `reason` and the skipped lots.
- **Rule:** empty lots are ignored. Expired means before `asOf` 00:00; too soon means
  before `asOf` plus `minDays`, so a lot expiring on day 21 is usable (`boundary` = `tooSoon`
  reads "within 3 weeks" the other way).
- **Checked:** all 16 parts. PART004 gives lot `d205327a` and skips four.

### 3. Humidity alerts

- **In SCO:** the readings come in through an Interoperability production inside SCO, built like the
  pipelines Data Integration generates (`MondayRush.WeatherAdapter` in a business service, a business
  process, a `WeatherReading` custom object), with cube `MrWeatherCube`, KPI `MR_HighHumidity` and issue
  `MR-HUMIDITY-LOC-WARE-001`. I wrote it by hand; the Data Integration wizard is not used.
- **See it:** the Humidity panel, `GET /weather/latest`, the Workbench tile, SCO's issue list.
- **Checked:** `asOf` 2026-12-11 reads 61% in the file and the app (no alert); 2026-12-17 reads 94%
  (alert). `verify` runs a short storm and checks that the issue opens and closes.

### 4. Warehouse dashboard

- **In SCO:** `MR_ExpiredInventoryPct` and `MR_ExpiringInventoryPct` (`MrExpiryCube`),
  `MR_LateSalesOrders` and `MR_LateSalesOrdersPct` (`MrLateOrderCube`), `MR_RevenueByProduct`
  (`SalesOrderLineCube`). Definitions are in `kpi/`.
- **See it:** the Monday page, `GET /kpis/summary`, the Workbench dashboard (late orders as a number and as
  a percentage), or the
  [IRIS Analytics dashboard](http://localhost:52773/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=MondayRush/Monday%20Rush.dashboard)
  (sign in again): the number of late orders, expiring stock, late orders by basket and supplier
  lateness. The Product filter covers the two stock and basket pivots; an order counts under each basket.

## Basket readiness

A greedy plan serves demand by need date from stock (first expiry
first, 21 days left) and open deliveries; `riskAdjusted` (default) adds each supplier's usual delay.
It yields 52 actions: reorder, expedite, call supplier, use first, sell off or write off. Severity 1
to 3 become SCO issues; approve, snooze and dismiss change them. Rules: [docs/PLANNING.md](docs/PLANNING.md).

### Delivery slack

Run the same plan again with one supplier's open deliveries pushed back by d days (0 to 14) and
see what breaks: how many baskets can still be packed, the revenue at risk, the first basket that
fails and the part that limits it. A supplier's slack is the most days it can be late with no drop
in packable baskets. On the contest data North Pole Confections has 0 days (105 baskets are lost
as soon as it slips), Harvest Hollow Nut Co. 1, Ribbon & Box Packaging 2, Cocoa Ridge Chocolatiers
4, Prairie Crunch Snacks 10, and Golden Oven Bakery 14 or more. All suppliers take about 3 s the
first time and are then cached. `GET /monday-rush/slack` (or `?supplier=SUP-0004&days=2`), the
"Delivery slack" panel, WhatsApp `WHATIF Ribbon 3`, and `bridge.slack_summary` in Python. Method
and limits: [docs/PLANNING.md](docs/PLANNING.md#delivery-slack).

### Quality holds

A hold takes one lot out of this plan, for example after a failed inspection. It is stored in
`^MondayRush`, survives restarts, shows who and when (always `demo`: there is one shared login) and
is reversible. It never changes SCO's own stock tables. The plan, the action list, the briefing,
the next-lot answer (which says it skipped held lots) and the expiry figures of the page all honour
it. `GET/POST /monday-rush/holds`, `DELETE /monday-rush/holds/{lotId}`, a **Hold** button and a
banner with **Release** and **Release all** on the page, and WhatsApp `HOLD 7af6f84a` and `RELEASE
7af6f84a`. `scripts/demo-reset` clears holds. Holds change the plan on our page, in REST and in
WhatsApp, but SCO's own cube KPIs read SCO's data and do not see them.

## Humidity

While a location is at or above the warning level it has exactly one open issue; a lower reading
closes it. When it opens or changes level, the business process `MondayRush.HumidityAnalysis` lists
the damp-sensitive lots there and the baskets they feed.

| Mode | Source |
|---|---|
| `replay` (default) | the `weather-feed` container, 08:00 on `asOf` plus 7 days. It plays one **recorded week** of hourly humidity from Open-Meteo's historical archive (`recorded`, the default, [data/weather](data/weather/README.md)), or the made-up series (`synthetic`, [data/DATA.md](data/DATA.md)) |
| `live` | [Open-Meteo](https://open-meteo.com/), no key, every 30 minutes, today's weather whatever `asOf` says |
| `storm` | 96% until you end it |

Recorded weather: [Open-Meteo.com](https://open-meteo.com/) historical weather data, CC BY 4.0, 16 to
22 November 2026 in Harrisburg, Pittsburgh, Burlington, Omaha and Columbus, played as the week of
7 December. **The locations are synthetic. Only the weather is real.** Full credit and the
citation are in [data/weather/README.md](data/weather/README.md). On the default date (Friday) the
warehouse reads 70 %, below the warning; on Tuesday 8 December it reads 92 % and an issue opens.

**Try it:** press "Start test storm", wait about 25 s for the analysis, then "End storm".

**Demo assumptions:** the data says nothing about storage, so the limits (warning 75%, critical
85%) are not a food standard. Candy, Cookies, Beverage and Snacks count as damp-sensitive
(`DAMPCATEGORIES` in `MondayRush.Config`).

## Try the frost-week dataset

Synthetic rows in the contest CSV format, in [data/scenarios/frost-week](data/scenarios/frost-week),
written by [scripts/make-scenario-dataset.py](scripts/make-scenario-dataset.py): a supplier
(Mistletoe Imports) with 12 purchase orders and shipments, 9 lots of PART001, PART004 and PART008,
and 8 sales orders, all late. Details in [data/DATA.md](data/DATA.md).

Install with `-Scenario frost-week` or `--scenario frost-week` (the image is rebuilt;
run without it to go back). `verify` then compares against the merged files in
`external/scenario_data`. At `asOf` 2026-12-11 Mistletoe Imports tops the supplier table (70.0% late), PART004 gets another
next lot (`8ba2e63d`), the top reorder drops to 10,386 Chocolate Santas, Harvest Hollow becomes the
first supplier call, and 7,490 baskets can be packed. Before and after:
[data/DATA.md](data/DATA.md#what-it-changes).

## BI report in Power BI

The report for the Business Intelligence Visualization bonus is a Power BI Project in
[bi/powerbi](bi/powerbi), over the read-only SQL views `MondayRush.Bi*` (ODBC, `localhost:1973`,
namespace `SC`). Pick a supplier to see its late shipments and decide whom to call; two more pages
show what expires and whether the plan can be packed. Open `bi/powerbi/MondayRush.pbip` in Power BI
Desktop (Windows only), refresh, and sign in with the database login. Steps and the table list:
[docs/POWER_BI.md](docs/POWER_BI.md). The project has been opened in Power BI Desktop; the
exported `.pbix` file is not in the repository yet.

## Optional extra: Superset report

This is an extra; the Business Intelligence bonus is the Power BI report above. Install with `-Bi` or `--bi`, open `http://localhost:8088/superset/dashboard/monday-rush/` (this
machine only; port `BI_PORT`) and sign in as `superuser` / `SYS`. Pick a **Supplier** to see its
lateness share, the revenue its overdue shipments put at risk, and each late shipment. A
**Product** filter narrows the expiring lots; basket readiness and open actions follow.

<img src="docs/img/bi-report.png" width="700" alt="The Superset report with one supplier selected">

- Apache Superset 6.1.0 with `sqlalchemy-iris` 0.18.1, compose profile `bi`; internet once. The export in
  [dashboards/bi](dashboards/bi) is imported by the installer. It reads the read-only views
  `MondayRush.Bi*` over `SC_Data` tables; its supplier figures match `/readiness` and `/suppliers/performance`.

## IPM

The image installs the IPM client (0.10.11), so `zpm` works in the container. `bash scripts/ipm-load.sh`
(or `scripts\ipm-load.ps1`) copies the module into the container, runs `zpm "load /external/ipm"` on
`module.xml`, then `MondayRush.Package.Install`, and checks that `zpm "list"` shows `monday-rush 1.0.0`
and that the page answers; CI runs it before `verify`. Registry install works after the listing is
published; local load is tested in CI. Details: [docs/IPM.md](docs/IPM.md).

## Supplier reliability (Embedded Python)

`python/mondayrush/lead_times.py` (standard library only) turns each supplier's delivery history into
median, p90 and spread of the days late, a reliability score from 0 to 100 and one sentence, for
example "Cocoa Ridge Chocolatiers is late 11% of the time; plan on 3 extra days, 6 in a bad week."
The Suppliers table shows the score and the bad-week days, the "call supplier" action ends with the
sentence, and `BiSupplierSummary` has the columns `reliabilityScore`, `p90DaysLate`, `spreadDaysLate`
and `explanation`. The formula is in the module and in [docs/PLANNING.md](docs/PLANNING.md).

## WhatsApp for Sam

Implements the InterSystems idea
[DPI-I-882, "Introduce a whatsapp adapter for IRIS Interoperability"](https://ideas.intersystems.com/ideas/DPI-I-882):
an adapter, operation and service for the WhatsApp Business Cloud API in SCO's production. Sam gets
the Monday briefing and alerts about severity 1 actions and humidity on the phone, and decides by
reply; the SCO issue changes as it would from the page.

**Try it (30 seconds):** on the Monday page set **WhatsApp for Sam** to `mock`, press **Send
briefing**, open `http://localhost:8089/` (a local stand-in for Sam's phone) and type `APPROVE 1`.

<img src="docs/img/whatsapp-mock.png" width="520" alt="The stand-in chat: briefing, APPROVE 1 and the answer">

Commands: `BRIEF`, `ACTIONS`, `APPROVE n`, `SNOOZE n`, `DISMISS n`, `HELP`; numbers refer to the
list last sent, and `APPROVE 2 L7` acts only if that is still `List 7`. The channel is off after
install and obeys only Sam. `live` mode needs a Meta business account, a phone number id, a token,
the app secret and a public HTTPS webhook; I could not test it. `MondayRush.WhatsApp` works in any
production. Details: [docs/WHATSAPP.md](docs/WHATSAPP.md). Not made or endorsed by Meta or WhatsApp.

## Endpoints

All under `/monday-rush`, with basic auth. [docs/openapi.yaml](docs/openapi.yaml) describes every endpoint (OpenAPI 3.0, with examples); the running app serves it as `/monday-rush/openapi.yaml` and as an interactive page at `/monday-rush/api-docs` (Swagger UI, bundled, works offline). `/monday-rush/selfcheck` (page) and `/monday-rush/selfcheck.json` run 17 quick checks of the running app. A short list is in [docs/API.md](docs/API.md). POSTs
need a JSON object with `Content-Type: application/json`, or they answer 400. Settings are shared
by all users; changing the date or day limit rebuilds cubes (up to about 30 s).

## Checks

Run with `powershell -ExecutionPolicy Bypass -File scripts\<name>.ps1` or `bash scripts/<name>.sh`.

| Script | Covers |
|---|---|
| `verify` | 17 tables, 7 cubes, lot rule for 16 parts, 77 dashboard, 100 readiness (including delivery slack, quality holds and the recorded weather), 6 analytics, 8 Power BI view, 8 API description and self-check, 7 WhatsApp checks |
| `test` | 111 unit tests (and 31 Python tests of `lead_times` and the slack sentences, run with `python -m unittest discover -s python/tests`): lot rule, lead times, expiry, late orders, planning, decisions, slack, holds, weather, WhatsApp (a few minutes) |
| `python -m unittest discover -s tests` | 5 tests of the frost-week files and their loader (no containers) |
| `screen-test` | 44 checks on the page, its files, its API calls and the fields it reads |

`verify` changes the planning mode and runs a short storm, then restores both. `screen-test` does
not click; the buttons (Hold, Release, Release all, the what-if slider), the Superset report and the stand-in chat were checked in headless Chromium and Edge with scripts kept
outside this repository. `python -m unittest` in `tools/weather-feed` runs 11 feed tests. Shared demo:
[docs/DEMO.md](docs/DEMO.md). The GitHub workflow sets `MR_PLAN_LIMIT=15` for the 5 s planning limit.

## Known limits and assumptions

- SCO rounds KPI percentages up. Workbench "Load sample data" fails on the contest files.
- Planning is a greedy rule you can check by hand, not an optimizer.
- The store order desk gives each open order one verdict from one flat rule (promise date, then order date, then order id). It never ships part of an order, never splits stock between warehouses, and it only knows the deliveries on the purchase orders; [docs/PLANNING.md](docs/PLANNING.md) has the rule and its limits.
- One warehouse, one shared login. Tested on Windows with Docker Desktop only.
- Each Analytics Portal session holds a Community Edition licence slot until sign-out.
- After an SCO upgrade, run `scripts/weather-setup` to restore the production items.
- In SCO, deleting an issue with a queued analysis stalls later analyses, and creating a custom
  object removes the data API's `package-versions` calls.

## Where the pieces are

| Technology or feature | Where |
|---|---|
| Inbound adapter, business process | `MondayRush.WeatherAdapter`, `MondayRush.HumidityAnalysis` (BPL) |
| REST API, custom object | `MondayRush.Api`; `WeatherReading` (`scripts/weather-object.json`) |
| Analytics cube, business KPI | `MrExpiryCube`, `MrLateOrderCube`, `MrWeatherCube`; 9 definitions in `kpi/` |
| Issue management, workflow, task | `MondayRush.Workflow`, `MondayRush.SyncTask` |
| Unit tests, Windows and Linux scripts | `tests/`, `scripts/*.ps1`, `scripts/*.sh` |

MIT licence, copyright (c) 2026 Muhammad Waseem.
Built for the InterSystems Holiday Rush programming contest on Supply Chain Orchestrator.
