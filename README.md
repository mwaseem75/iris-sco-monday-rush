# Monday Rush

<!-- tldr:start -->
**TL;DR**
Monday Rush is an add-on for InterSystems Supply Chain Orchestrator (SCO) Community Edition. It answers one question for Sam, who packs holiday gift baskets: can we pack the plan, and what do I do first today? On the sample data it says that 7,202 of 10,577 planned baskets can be packed and lists 52 actions in order, each with its reason and the numbers behind it. It does the four contest tasks (a supplier on-time KPI, the next lot to pack that skips expired and soon-to-expire lots, humidity alerts that open SCO issues, and a warehouse dashboard) and adds a verdict for every open store order (ships now, ships when a delivery arrives, or blocked), delivery slack per supplier, quality holds on lots, a "what changed" view, a one-page print sheet, a guided tour, WhatsApp for Sam, a REST API with an OpenAPI page, a Power BI project and an IPM module. Install with Docker: `docker compose up -d --build --wait`, then open http://localhost:52773/monday-rush/ and sign in as superuser / SYS. Source and documentation: https://github.com/mwaseem75/iris-sco-monday-rush
<!-- tldr:end -->

<img src="docs/img/monday-top.png" width="900" alt="The Monday page on 11 December 2026: can we pack the plan, the first actions and the numbers">

## Try it in three minutes

1. `docker compose up -d --build --wait` (about 3 to 6 minutes the first time, 6 GB of disk).
2. Open http://localhost:52773/monday-rush/ and sign in as `superuser` / `SYS`.
3. Press **Open Sam's phone**, type `ACTIONS`, then `APPROVE 1`: the action moves to "Approved" on the board and SCO's issue changes status.
4. Press **Tour** for nine steps over the page, or open http://localhost:52773/monday-rush/selfcheck for 17 checks.

## Bonus Table

| Bonus Title | Proof | Added with "+" |
|---|---|---|
| Build Your Own Dataset | The `frost-week` scenario in [data/scenarios/frost-week](data/scenarios/frost-week), written by [scripts/make-scenario-dataset.py](scripts/make-scenario-dataset.py). Install it with `-Scenario frost-week` / `--scenario frost-week` ([how](#a-second-dataset-frost-week), [data/DATA.md](data/DATA.md)) | + |
| Business Intelligence Visualization | Power BI only. A Power BI Project in [bi/powerbi](bi/powerbi) over read-only SQL views, with [docs/POWER_BI.md](docs/POWER_BI.md). The report file is [bi/MondayRush.pbix](bi/MondayRush.pbix) (a PDF copy is [bi/MondayRush.pdf](bi/MondayRush.pdf)), three pages: [whom to call](docs/img/powerbi-whom-to-call.png), [what expires](docs/img/powerbi-what-expires.png), [can we pack](docs/img/powerbi-can-we-pack.png) | + |
| Embedded Python | [python/mondayrush/lead_times.py](python/mondayrush/lead_times.py): median, p90 and spread of days late, a 0 to 100 reliability score and a sentence per supplier. Used by `MondayRush.PlanData`, so it shows in the Suppliers table, in the "call supplier" action, in `GET /readiness` and in the SQL view `BiSupplierSummary`. 24 Python tests and 7 IRIS tests | + |
| Docker Container Usage | [Dockerfile](Dockerfile) and [docker-compose.yml](docker-compose.yml): one command builds an SCO image with the data and the app inside and starts it with the weather feed and the WhatsApp stand-in ([Install](#install)) | + |
| IPM Package Deployment | [module.xml](module.xml) and [docs/IPM.md](docs/IPM.md). The image has the IPM client, and the CI job loads the module with `zpm "load"` ([scripts/ipm-load.sh](scripts/ipm-load.sh)). The registry install, `zpm "install monday-rush"`, is untested until the listing is published | + |
| Online Demo | in progress |  |
| Implement an InterSystems Community Idea | [DPI-I-882, "Introduce a whatsapp adapter for IRIS Interoperability"](https://ideas.intersystems.com/ideas/DPI-I-882): adapter, operation and service in [src/MondayRush/WhatsApp](src/MondayRush/WhatsApp), used by the briefing and the alerts ([docs/WHATSAPP.md](docs/WHATSAPP.md)) | + |
| Find a Bug in Supply Chain Orchestrator | in progress |  |
| Complete the Survey | in progress |  |
| First Article on Developer Community | in progress |  |
| Second Article on Developer Community | in progress |  |
| Video | in progress |  |

## Three-minute tour for reviewers

1. Start it (see [Install](#install)), open http://localhost:52773/monday-rush/ and sign in as `superuser` / `SYS`. The page says 7,202 of 10,577 planned baskets can be packed.
2. Under "Needs your decision", open **Why** on the first action, "Reorder 11,136 Dark Chocolate Santas": the money at stake and the evidence.
3. Press **Approve**, then open http://localhost:52773/api/SC/scdata/v1/issues/MR-REORDER-PART008. SCO's issue has the status "workflow action triggered".
4. Press **Open Sam's phone** at the top. A WhatsApp test chat slides in beside the board. Type `ACTIONS`, then `APPROVE 1` (`HELP` lists the rest), and the action appears under "Approved" on the board within a few seconds.
5. In "Store orders", read the strip (185 ship now, 319 ship when a delivery arrives, 0 blocked, 82 already late) and open a row for "Why this verdict".
6. Under "Next lot to pack", enter `PART008` and press **Hold** on lot `df50ef52`: the banner says the plan lost 43 baskets and the store orders panel says 18 orders changed verdict. **Release** puts everything back.
7. Press **Tour** for nine steps over the same page, or open http://localhost:52773/monday-rush/api-docs for the API and http://localhost:52773/monday-rush/selfcheck for 17 checks of the running app.

## Install

You need Docker with Compose v2 (4 GB of memory for Docker is enough), about 6 GB of free disk space, free ports 52773, 1973 and 8089, and internet for the first build, which takes about 3 to 6 minutes. Windows, Linux and macOS work the same. One command, in a terminal in the repository folder:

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
| `-Scenario frost-week` / `--scenario frost-week` | [the second dataset](#a-second-dataset-frost-week); or `SCENARIO=frost-week docker compose up -d --build --wait` |
| `-Workbench` / `--workbench` | [SCO Workbench](https://github.com/intersystems-community/sco-workbench) at commit `552b3cc` on http://localhost:3000/workbench?view=dashboard, with `dashboards/monday-rush.json` |
| `-Bi` / `--bi` | the optional Superset report (below) |
| `-Ipm` / `--ipm` | loads the app as an IPM module ([docs/IPM.md](docs/IPM.md)) |

**Stop and reset.** `docker compose stop` keeps the data; `docker compose down -v` returns to the data in the image. A second copy needs its own `COMPOSE_PROJECT_NAME`. For a single container: `docker build -t monday-rush . && docker run -d -p 52773:52773 -e EMBED_FEEDS=1 monday-rush` ([docs/DEMO.md](docs/DEMO.md#one-container)). The SCO portal is at http://localhost:52773/csp/sys/UtilHome.csp. Apple Silicon: only amd64 was tested.

## The four contest tasks

Numbers are for `asOf` 2026-12-11 and a 21 day minimum. All dates in the app follow `asOf`, not the clock.

| # | Task, as worded | Where it is | Try it |
|---|---|---|---|
| 1 | "a KPI for on-time delivery by supplier, using purchase orders and supply shipments" | KPI `MR_SupplierOnTimePct`, the Suppliers table | open the page, or `bash scripts/verify.sh` |
| 2 | "an API that takes an item and returns the in-stock lot that expires next, skipping expired lots or lots expiring too soon (within the next 3 weeks)" | `GET /monday-rush/lots/next` | `curl -u superuser:SYS "http://localhost:52773/monday-rush/lots/next?item=PART004"` (in PowerShell write `curl.exe`) |
| 3 | "ingest humidity data for the warehouse location from a weather source, and create an issue when humidity is high" | `MondayRush.WeatherAdapter`, issue `MR-HUMIDITY-LOC-WARE-001` | press **Start test storm** on the page, then open SCO's issue list |
| 4 | "a dashboard with the KPIs you think Sam cares about most, such as % expiring inventory, # of late sales orders, total revenue by product, and the above functionality" | the Monday page, an Analytics dashboard, a Workbench layout | open http://localhost:52773/monday-rush/ |

**1. Supplier on-time.** Three KPIs on `SupplyShipmentCube`, by supplier or carrier. On time means delivered on or before the purchase order's requested delivery date. Best are Ribbon & Box Packaging (97.4%) and North Pole Confections (94.4%), worst Prairie Crunch Snacks (59.6%) and Golden Oven Bakery (63.7%); overall 1,381 of 1,667 (82.8%). The Suppliers table also shows a reliability score ([Embedded Python](#more-than-the-four-tasks)).

**2. Next lot to pack.** `item` is a part id in any letter case, or a product name. Empty lots are ignored, expired means before `asOf`, too soon means before `asOf` plus 21 days. A lot that expires exactly on day 21 is usable (the `boundary` setting reads it the other way). An unknown item is a 404; an item with nothing usable is a 200 with `lot: null`, a reason and the skipped lots. Checked for all 16 parts; PART004 gives lot `d205327a` and skips four.

**3. Humidity alerts.** An Interoperability production inside SCO reads the readings and keeps one open issue per location while humidity is at or above 75% (critical at 85%), and closes it when it falls. It was written by hand; the Data Integration wizard is not used. Modes: `replay` (default) plays one recorded week through the `weather-feed` container, `live` reads Open-Meteo every 30 minutes, `storm` holds 96% until you end it. On the default date the warehouse reads 70%, below the warning; set the date to 2026-12-08 and it reads 92% with an issue open. The limits are demo assumptions, not a food standard.

**4. Warehouse dashboard.** The Monday page shows expired and expiring stock, late sales orders (1,035 of 3,620: 946 delivered late and 89 open and overdue) and revenue by product, from KPIs on SCO's cubes (`kpi/`). The same figures are in `GET /monday-rush/kpis/summary`, an [IRIS Analytics dashboard](http://localhost:52773/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=MondayRush/Monday%20Rush.dashboard) (sign in again) and a Workbench layout.

## More than the four tasks

- **Basket readiness.** A greedy plan serves demand by need date from stock (first expiry first, 21 days left) and open deliveries. `riskAdjusted` (default) adds each supplier's usual delay. Result: 7,202 of 10,577 baskets (68.1%) and $190,716 of revenue at risk. Rules: [docs/PLANNING.md](docs/PLANNING.md).
- **Ranked actions with Why.** 52 actions (reorder, expedite, call supplier, use first, sell off, write off; 49 wait for a decision on the page), ranked by severity and then money at stake, each with a one-line reason and up to five lines of evidence. Severity 1 to 3 become SCO issues; approve, snooze and dismiss change them.
- **Store orders.** Every open store order gets a verdict: ships now, ships when a delivery arrives (with the date and the supplier), or blocked (with the part it waits for). 504 orders: 185 ship now, 319 ship later, 0 blocked, 82 already late. Orders are served by promise date, then order date. Page, `GET /monday-rush/orders`, WhatsApp `ORDERS`. Rule and limits: [docs/PLANNING.md](docs/PLANNING.md#store-orders).
- **Delivery slack.** Runs the plan with one supplier's deliveries pushed back by 0 to 14 days. North Pole Confections has 0 days of slack, Harvest Hollow Nut Co. 1, Ribbon & Box Packaging 2, Cocoa Ridge Chocolatiers 4, Prairie Crunch Snacks 10, Golden Oven Bakery 14 or more. `GET /monday-rush/slack`, the panel, WhatsApp `WHATIF Ribbon 3`.
- **Quality holds.** A hold takes one lot out of the plan, the actions, the next-lot answer and the store orders, for example after a failed inspection. It is kept in `^MondayRush`, can be released, and never changes SCO's own tables. `GET` and `POST /monday-rush/holds`, `DELETE /monday-rush/holds/{lotId}`, the Hold button, WhatsApp `HOLD` and `RELEASE`. SCO's own cube KPIs read SCO's data and do not see holds.
- **What changed.** **Mark as reviewed** keeps the plan; the panel and `GET /monday-rush/changes` compare the plan with it: packable baskets, revenue at risk, new and gone actions, holds, humidity.
- **Print Monday sheet.** One page (A4 or Letter) with the top actions, suppliers to call, orders that will miss their promise, lots expiring first, holds and humidity.
- **Tour.** Nine steps over the real page, also at `?tour=1`. It changes nothing.
- **WhatsApp for Sam.** An adapter, operation and service for the WhatsApp Business Cloud API (idea DPI-I-882). Sam gets the briefing and alerts and decides by reply: `BRIEF`, `ACTIONS`, `APPROVE n`, `DISMISS n`, `SNOOZE n`, `CHANGES`, `ORDERS`, `ORDER <id>`, `WHATIF`, `HOLD`, `RELEASE`, `HELP`. It is off after install; the page's **WhatsApp for Sam** panel switches it to `mock`, and http://localhost:8089/ is a local stand-in for the phone. Live mode needs a Meta business account and was not tested. See [docs/WHATSAPP.md](docs/WHATSAPP.md). Not made or endorsed by Meta or WhatsApp.
- **Power BI.** A Power BI Project in [bi/powerbi](bi/powerbi) over the read-only views `MondayRush.Bi*` (ODBC, `localhost:1973`, namespace `SC`): pick a supplier, see its late shipments, decide whom to call. Windows only. See [docs/POWER_BI.md](docs/POWER_BI.md).
- **IPM.** `module.xml`, module `monday-rush` 1.0.0; `bash scripts/ipm-load.sh` loads it in the running container. See [docs/IPM.md](docs/IPM.md).
- **Embedded Python.** `python/mondayrush/lead_times.py` (standard library only) scores each supplier's reliability from its delivery history, for example "Cocoa Ridge Chocolatiers is late 11% of the time; plan on 3 extra days, 6 in a bad week."
- **OpenAPI.** [docs/openapi.yaml](docs/openapi.yaml) describes every endpoint; the app serves it at `/monday-rush/openapi.yaml` and as a Swagger UI page at `/monday-rush/api-docs`, which works offline. A short list is in [docs/API.md](docs/API.md).
- **Self-check.** `/monday-rush/selfcheck` (page) and `/monday-rush/selfcheck.json` run 17 quick checks of the running app in about a second.
- **Optional Superset report.** `-Bi` / `--bi` adds an Apache Superset dashboard over the same views at http://localhost:8088/superset/dashboard/monday-rush/ (Superset 6.1.0, this machine only). It is an extra, not the Business Intelligence bonus.

More pictures: [docs/SCREENS.md](docs/SCREENS.md).

### A second dataset: frost-week

Synthetic rows in the contest CSV format in [data/scenarios/frost-week](data/scenarios/frost-week), written by [scripts/make-scenario-dataset.py](scripts/make-scenario-dataset.py): a supplier (Mistletoe Imports) with 12 purchase orders and shipments, 9 lots of PART001, PART004 and PART008, and 8 late sales orders. Install it with `-Scenario frost-week` / `--scenario frost-week`; the image is rebuilt, and an install without the option goes back. Then Mistletoe Imports tops the supplier table (70.0% late), the top reorder drops to 10,386 Chocolate Santas, and 7,490 baskets can be packed. Before and after: [data/DATA.md](data/DATA.md#what-it-changes).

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

- **Data:** SCO's own tables (`SC_Data`), loaded from the contest CSV files. The app only reads them. Its own state (settings, decisions, holds, snapshots) is in the global `^MondayRush`.
- **Plan engine:** `MondayRush.Engine`, `PlanRules`, `StoreOrders`, `Slack`, `Holds`: one plan, cached by settings, recomputed in the background after a change.
- **SCO side:** cubes and KPIs (`kpi/`), a custom object and an Interoperability production for weather and WhatsApp, issues through SCO's data API, a Task Manager job every 10 minutes (`SyncTask`).
- **Outside SCO's code:** `python/mondayrush` (Embedded Python), `tools/weather-feed` and `tools/whatsapp-mock` (small standard library Python containers).
- **Interfaces:** the Monday page (`web/`), the REST API (`MondayRush.Api`), WhatsApp, SQL views for Power BI and Superset.

## Documentation

| File | What is in it |
|---|---|
| [docs/PLANNING.md](docs/PLANNING.md) | the plan, the actions, delivery slack, store orders, the reliability formula |
| [docs/API.md](docs/API.md), [docs/openapi.yaml](docs/openapi.yaml) | the REST API |
| [docs/WHATSAPP.md](docs/WHATSAPP.md) | the adapter, commands, live mode, the stand-in |
| [docs/POWER_BI.md](docs/POWER_BI.md), [bi/powerbi/README.md](bi/powerbi/README.md) | the SQL views and the Power BI report |
| [docs/IPM.md](docs/IPM.md) | the module and how it is loaded |
| [docs/DEMO.md](docs/DEMO.md) | running a shared demo, the nightly reset |
| [docs/SCREENS.md](docs/SCREENS.md) | screenshots |
| [data/DATA.md](data/DATA.md), [data/weather/README.md](data/weather/README.md), [kpi/README.md](kpi/README.md) | the data, the recorded weather and its credit, the KPI definitions |

## Known limits

- SCO rounds KPI percentages up. Workbench "Load sample data" fails on the contest files.
- The plan is a greedy rule you can check by hand, not an optimizer.
- The store order desk gives each open order one verdict from one flat rule. It never ships part of an order, never splits stock between warehouses, and only knows the deliveries on the purchase orders. The data does not link orders to baskets, so the desk does not add up to the basket plan; it only never promises more than the plan can pack.
- One warehouse, one shared login. Tested on Windows with Docker Desktop and in WSL2 Ubuntu, not on a separate Linux machine.
- Each Analytics Portal session holds a Community Edition licence slot until sign-out.
- WhatsApp live mode and the IPM registry install were not tested.
- In SCO, deleting an issue with a queued analysis stalls later analyses. After an SCO upgrade run `scripts/weather-setup` to restore the production items.

## Credits and licences

- Recorded weather: [Open-Meteo.com](https://open-meteo.com/) historical weather data, CC BY 4.0, 16 to 22 November 2026 in Harrisburg, Pittsburgh, Burlington, Omaha and Columbus, played as the week of 7 December. **The locations are synthetic. Only the weather is real.** Full credit and citation: [data/weather/README.md](data/weather/README.md).
- API page: [Swagger UI](https://github.com/swagger-api/swagger-ui), Apache License 2.0, bundled in `web/swagger-ui` with its licence files.
- Sample data: the CrunchCo CSV files of [the organizers' repository](https://github.com/isc-chlangle/sc-developer-contest-setup) (MIT licence), downloaded when the image is built and not stored here.
- Superset report: Apache Superset (Apache License 2.0), pulled only with `-Bi`.

## Licence

MIT, copyright (c) 2026 Muhammad Waseem, see [LICENSE](LICENSE). Built for the InterSystems Holiday Rush programming contest on Supply Chain Orchestrator.
