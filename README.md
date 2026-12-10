# Monday Rush

**TL;DR**
- An add-on for InterSystems Supply Chain Orchestrator (SCO) CE: a Monday morning decision list.
- Suppliers: on-time KPI `MR_SupplierOnTimePct`, two lateness KPIs, and a supplier table.
- Expiring stock: the next lot to pack (`GET /monday-rush/lots/next?item=PART004`), expiry KPIs, and "use first" and write-off actions.
- Humidity: an adapter reads a weather feed and keeps one SCO issue open per location while it is damp.
- Dashboard: `http://localhost:52773/monday-rush/`, an IRIS Analytics dashboard and an optional Workbench layout.
- Extras: the `frost-week` dataset and a Superset report.
- WhatsApp: Sam gets the briefing and alerts and decides by reply ([try it](#whatsapp-for-sam)).
- Run it with Docker: `powershell -ExecutionPolicy Bypass -File scripts\install.ps1` or `bash scripts/install.sh`

## Sam's Monday

Sam runs the warehouse at CrunchCo, which packs holiday gift baskets. The Monday question: can we
pack the demand plan, and what do I do today? On the snapshot date, 11 December 2026, the screen
says 7,202 of 10,577 planned baskets can be packed (68.1%), $190,716 of revenue is at risk, and the
first job is to reorder Dark Chocolate Santas. All dates follow that date (`asOf`), not the clock.

<img src="docs/img/monday-screen.png" width="900" alt="The Monday page at 11 December 2026">

Also: [storm](docs/img/monday-screen-storm.png), [phone](docs/img/monday-screen-phone.png),
[Workbench](docs/img/workbench-dashboard.png).

## Install

You need Docker with Compose v2, 8 GB of free memory, free ports 52773, 1973 and 8089, and internet for
the first run. To change ports, copy `.env.example` to `.env`.

Windows 10 or 11 needs PowerShell 5.1 or later and Docker Desktop. Linux needs `bash`, `curl`,
Python 3 and Docker Engine with Compose, your user in the `docker` group. macOS needs `bash`,
`curl`, Python 3 and Docker Desktop.

In the project folder run:

```powershell
powershell -ExecutionPolicy Bypass -File scripts\install.ps1    # Windows
```

```bash
bash scripts/install.sh                                         # Linux or macOS
```

| Option (PowerShell / bash) | Adds |
|---|---|
| `-Scenario frost-week` / `--scenario frost-week` | [the second dataset](#try-the-frost-week-dataset) |
| `-Bi` / `--bi` | [the Superset report](#bi-report-in-apache-superset) |
| `-Workbench` / `--workbench` | [SCO Workbench](https://github.com/intersystems-community/sco-workbench) at commit `552b3cc` on `http://localhost:3000/workbench?view=dashboard`, with `dashboards/monday-rush.json` |
| `-Ipm` / `--ipm` | [loading as an IPM module](#ipm) (needs internet) |

The installer first downloads the 17 contest CSV files (contest setup repository, commit
`90f15b9`) into `data/dataset/` and checks each against `scripts/dataset.sha256`. Offline: put them
in a folder and set `DATASET_DIR` to it. Allow 8 minutes; the first run also pulls the images.
It ends like this:

```
VERIFY PASSED: 17 tables, health, 7 cubes, 16 parts, 77 dashboard checks, 74 readiness checks, 6 analytics checks, 7 WhatsApp checks
[ 330s] Install finished in 330 s; checks passed
       The Monday page: http://localhost:52773/monday-rush/
```

Open the page (keep the last slash) and sign in as `superuser` / `SYS`. The SCO portal is at
`http://localhost:52773/csp/sys/UtilHome.csp`. The login is for local development only, and
`webgateway/CSP.ini` carries the default gateway password from InterSystems' setup example. Keep
this stack off networks you do not trust.

**sudo.** Not needed. On Linux the installer runs `chmod` on `external` and `webgateway` for the
database user (uid 51773). If they were created as root, it prints the `sudo chown` to run.
**Apple Silicon:** only amd64 tested.

**Stop and reset.** `docker compose --profile workbench --profile bi stop` keeps the data; `down -v`
removes containers and volumes. For a full reset also delete `external` and `webgateway/durable` (on Linux:
`docker run --rm -v "$PWD:/w" python:3.12-alpine rm -rf /w/external /w/webgateway/durable`). For a
second copy set `COMPOSE_PROJECT_NAME` first.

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

## Humidity

While a location is at or above the warning level it has exactly one open issue; a lower reading
closes it. When it opens or changes level, the business process `MondayRush.HumidityAnalysis` lists
the damp-sensitive lots there and the baskets they feed.

| Mode | Source |
|---|---|
| `replay` (default) | the `weather-feed` container: synthetic hourly series ([data/DATA.md](data/DATA.md)), 08:00 on `asOf` plus 7 days |
| `live` | [Open-Meteo](https://open-meteo.com/), no key, every 30 minutes, today's weather whatever `asOf` says |
| `storm` | 96% until you end it |

**Try it:** press "Start test storm", wait about 25 s for the analysis, then "End storm".

**Demo assumptions:** the data says nothing about storage, so the limits (warning 75%, critical
85%) are not a food standard. Candy, Cookies, Beverage and Snacks count as damp-sensitive
(`DAMPCATEGORIES` in `MondayRush.Config`).

## Try the frost-week dataset

Synthetic rows in the contest CSV format, in [data/scenarios/frost-week](data/scenarios/frost-week),
written by [scripts/make-scenario-dataset.py](scripts/make-scenario-dataset.py): a supplier
(Mistletoe Imports) with 12 purchase orders and shipments, 9 lots of PART001, PART004 and PART008,
and 8 sales orders, all late. Details in [data/DATA.md](data/DATA.md).

Install with `-Scenario frost-week` or `--scenario frost-week` (an existing install is reloaded;
run without the option to go back). `verify` then compares against the merged files in
`external/scenario_data`. At `asOf` 2026-12-11 Mistletoe Imports tops the supplier table (70.0% late), PART004 gets another
next lot (`8ba2e63d`), the top reorder drops to 10,386 Chocolate Santas, Harvest Hollow becomes the
first supplier call, and 7,490 baskets can be packed. Before and after:
[data/DATA.md](data/DATA.md#what-it-changes).

## BI report in Apache Superset

Install with `-Bi` or `--bi`, open `http://localhost:8088/superset/dashboard/monday-rush/` (this
machine only; port `BI_PORT`) and sign in as `superuser` / `SYS`. Pick a **Supplier** to see its
lateness share, the revenue its overdue shipments put at risk, and each late shipment. A
**Product** filter narrows the expiring lots; basket readiness and open actions follow.

<img src="docs/img/bi-report.png" width="700" alt="The Superset report with one supplier selected">

- Apache Superset 6.1.0 with `sqlalchemy-iris` 0.18.1, compose profile `bi`; internet once. The export in
  [dashboards/bi](dashboards/bi) is imported by the installer. It reads the read-only views
  `MondayRush.Bi*` over `SC_Data` tables; its supplier figures match `/readiness` and `/suppliers/performance`.

## IPM

`-Ipm` / `--ipm` installs the IPM client 0.10.11, runs `zpm "load /external/ipm"` (`module.xml`),
then `MondayRush.Package.Install` and the checks. In `iris session iris -U SC`,
`zpm "list"` then shows `monday-rush 1.0.0`. Not in a registry.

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

All under `/monday-rush`, with basic auth; the full list is in [docs/API.md](docs/API.md). POSTs
need a JSON object with `Content-Type: application/json`, or they answer 400. Settings are shared
by all users; changing the date or day limit rebuilds cubes (up to about 30 s).

## Checks

Run with `powershell -ExecutionPolicy Bypass -File scripts\<name>.ps1` or `bash scripts/<name>.sh`.

| Script | Covers |
|---|---|
| `verify` | 17 tables, 7 cubes, lot rule for 16 parts, 77 dashboard, 74 readiness, 6 analytics, 7 WhatsApp checks |
| `test` | 93 unit tests: lot rule, expiry, late orders, planning, decisions, weather, WhatsApp (a few minutes) |
| `python -m unittest discover -s tests` | 5 tests of the frost-week files and their loader (no containers) |
| `screen-test` | 17 checks on the page, its files, its API calls and the fields it reads |

`verify` changes the planning mode and runs a short storm, then restores both. `screen-test` does
not click; the buttons, the Superset report and the stand-in chat were checked in headless Chromium with scripts kept
outside this repository. `python -m unittest` in `tools/weather-feed` runs 5 feed tests. Shared demo:
[docs/DEMO.md](docs/DEMO.md). The GitHub workflow sets `MR_PLAN_LIMIT=15` for the 5 s planning limit.

## Known limits and assumptions

- SCO rounds KPI percentages up. Workbench "Load sample data" fails on the contest files.
- Planning is a greedy rule you can check by hand, not an optimizer.
- One warehouse, one shared login. Tested on Windows with Docker Desktop only.
- Each Analytics Portal session holds a Community Edition licence slot until sign-out.
- After an SCO upgrade, run `scripts/weather-setup` to restore the production items.
- In SCO, deleting an issue with a queued analysis stalls later analyses, and creating a custom
  object removes the data API's `package-versions` calls.

## Bonus table

| Technology or feature | Where |
|---|---|
| Implement an InterSystems Community Idea | [DPI-I-882](https://ideas.intersystems.com/ideas/DPI-I-882): `src/MondayRush/WhatsApp`, used by `MondayRush.WhatsApp*` |
| IPM Package Deployment | `module.xml`; `scripts\install.ps1 -Ipm` or `bash scripts/install.sh --ipm`; `zpm "list"` ([IPM](#ipm)) |
| Docker Container Usage | `docker-compose.yml`: SCO, web gateway, `weather-feed`, `whatsapp-mock`, optional Superset |
| Business Intelligence Visualization | Superset report in `dashboards/bi` over `MondayRush.BiViews` ([screenshot](docs/img/bi-report.png)) |
| Embedded Python | `MedianDays` in `MondayRush.PlanData`, used by `/readiness` and `/actions` |
| Build Your Own Dataset | `data/scenarios/frost-week` from `scripts/make-scenario-dataset.py`; also synthetic weather |
| Inbound adapter, business process | `MondayRush.WeatherAdapter`, `MondayRush.HumidityAnalysis` (BPL) |
| REST API, custom object | `MondayRush.Api`; `WeatherReading` (`scripts/weather-object.json`) |
| Analytics cube, business KPI | `MrExpiryCube`, `MrLateOrderCube`, `MrWeatherCube`; 9 definitions in `kpi/` |
| Issue management, workflow, task | `MondayRush.Workflow`, `MondayRush.SyncTask` |
| Unit tests, Windows and Linux scripts | `tests/`, `scripts/*.ps1`, `scripts/*.sh` |

MIT licence, copyright (c) 2026 Muhammad Waseem.
Built for the InterSystems Holiday Rush programming contest on Supply Chain Orchestrator.
