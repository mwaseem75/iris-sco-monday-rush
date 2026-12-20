# Try Monday Rush yourself: a guided walkthrough

This page takes you through the app one step at a time. Each step says what to do and what you should see, so you can tell right away if something is off.

- **Part 1** uses the online demo. No install, no login, about 7 minutes.
- **Part 2** needs the Docker install and shows what the public demo does not: SCO's own issues, the Analytics dashboard, the production and Power BI. About 10 more minutes.

The story behind it: it is a quarter to seven on Monday. Sam packs holiday gift baskets, and he has one question. Can we pack the plan, and what do I do first? Every step below is one thing Sam checks or decides.

## Part 1: the online demo

Open https://54-208-117-133.sslip.io/ on a computer or a phone. The data goes back to its starting state every 3 hours. If you see other numbers than the ones below, someone else has already made a decision. Wait for the next reset, or press ahead anyway.

### 1. The question and the answer

**Do:** look at the top of the page.

**You should see:** that 7,202 of 10,577 planned baskets can be packed, that $190,716 of revenue is at risk, and a list of actions ranked by how much they matter.

![The Monday page](img/monday-top.png)

### 2. The first action, and why

**Do:** under "Needs your decision", find the first action, "Reorder 11,136 Dark Chocolate Santas (PART008)". Open **Why this action? Show the evidence**.

**You should see:** the money at stake and the evidence lines behind it: how many units are short, from which date, and how much revenue the baskets held back by this part put at risk. Nothing on this page is a black box.

![An action with its evidence](img/actions-why.png)

### 3. Decide from the phone

**Do:** press **Open Sam's phone** at the top. A chat opens beside the board. Type `ACTIONS` and press Enter. Then type `APPROVE 1`.

**You should see:** a list of the top actions first, and then a confirmation that says SCO's issue is now "workflow action triggered". Within a few seconds the same action moves to **Approved, waiting for delivery** on the board.

This chat is the local WhatsApp stand-in, so nothing leaves the server. It speaks the same messages the real WhatsApp adapter does.

![Sam's phone beside the board](img/monday-phone.png)

### 4. Change your mind

**Do:** in the chat, type `UNDO`.

**You should see:** the action waiting again on the board. A decision on the phone can be taken back.

### 5. Ask a what-if

**Do:** type `WHATIF Cocoa Ridge 3` in the chat.

**You should see:** one sentence on what a 3-day delay does to the plan. On the starting data it says 7,202 of 10,577 baskets can still be packed and that no basket gets worse.

`HELP` lists every command.

### 6. Store orders

**Do:** scroll to "Store orders". Read the strip, then open one row and read "Why this verdict".

**You should see:** 504 open orders with a verdict each: 185 can ship now, 319 ship when a delivery arrives, 0 are blocked, and 82 are already late. The row says which date the verdict depends on and what the order waits for.

### 7. A lot fails inspection

**Do:** under "Next lot to pack", enter `PART008` and press **Find lot**. Press **Hold this lot** on the lot it shows (`992db0b1`). Read the banner. Then press **Release**.

**You should see:** a banner saying the plan changed by -20 baskets, and the store orders panel saying that 6 orders changed verdict. After **Release**, everything is back as it was.

### 8. What changed, and the print sheet

**Do:** in the panel "What changed since I last looked", press **Mark as reviewed** (this keeps the plan as you saw it). Then make a decision or a hold and read the same panel again. Then press **Print Monday sheet** at the top.

**You should see:** the difference between your last reviewed plan and now: packable baskets, revenue at risk, new and gone actions. **Print Monday sheet** opens the browser's print window. The sheet is one page for the warehouse wall, and it shows only in the print preview.

### 9. The tour

**Do:** press **Tour**.

**You should see:** nine short steps over the real page. The tour changes nothing.

### 10. The API and the self-check

**Do:** open `/monday-rush/api-docs` and `/monday-rush/selfcheck` on the same address.

**You should see:** the API page with 42 routes, which works offline, and a self-check page with 17 checks that pass.

## Part 2: on your own install

Install it first. One command in the repository folder, about 4 minutes the first time (the [install section](https://github.com/mwaseem75/iris-sco-monday-rush#install) has the details):

```bash
docker compose up -d --build --wait
```

Open http://localhost:52773/monday-rush/ and sign in as `superuser` / `SYS`. Part 1 works the same way here. The steps below are the ones the public demo cannot show.

### 11. SCO keeps the record

**Do:** approve the first action (step 3, or press **Approve** on the page). Then open http://localhost:52773/api/SC/scdata/v1/issues/MR-REORDER-PART008 .

**You should see:** SCO's own issue with the status "workflow action triggered". Monday Rush decides, SCO records it.

### 12. A humidity alert becomes an SCO issue

**Do:** press **Start test storm** on the page. Then open http://localhost:52773/api/SC/scdata/v1/issues/MR-HUMIDITY-LOC-WARE-001 .

**You should see:** an open humidity issue for the warehouse location. It opens when humidity reaches 75% and closes when it falls.

### 13. The Analytics dashboard

**Do:** open http://localhost:52773/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=MondayRush/Monday%20Rush.dashboard and sign in again.

**You should see:** six gauges and four charts on SCO's own cubes: expiring stock, late orders (1,035 of 3,620 sales orders), revenue by basket and supplier deliveries. The numbers match the Monday page.

![The IRIS Analytics dashboard](img/analytics-dashboard.png)

### 14. The production

**Do:** open http://localhost:52773/csp/sc/EnsPortal.ProductionConfig.zen?$NAMESPACE=SC&PRODUCTION=SC.Core.BP.SCDefaultProduction . Look for the items of the category MondayRush.

**You should see:** the weather service and its operation, and the WhatsApp items: the inbound service, the commands process, the decision process and the operation that sends the messages. Open the **Messages** tab of `MondayRush.WhatsAppCommands` and click a message to see its Visual Trace.

![The production](img/production.png)

### 15. Sam's whole morning on two phones

**Do:** open http://localhost:8089/?view=both . In a terminal in the repository folder, run:

```bash
bash scripts/sams-monday.sh --fast
```

(On Windows: `powershell -ExecutionPolicy Bypass -File scripts\sams-monday.ps1 -Fast`.)

**You should see:** about 80 seconds of a Monday morning on two stand-in phones. The briefing arrives with a Start button, Sam opens the first action and approves it, a reminder comes, and then his deputy gets a text and approves from her own phone. The script resets the data at the start and puts everything back at the end. [Sam's Monday notes](SAMS_MONDAY.md) has the whole transcript.

### 16. Power BI

**Do:** open `bi\MondayRush.pbix` in Power BI Desktop (Windows). It keeps its own snapshot, so it opens without the stack.

**You should see:** three pages, "Whom to call", "What expires" and "Can we pack". Pick a supplier in the slicer on the first page and read its late shipments. The [Power BI guide](POWER_BI.md) has the connection settings if you want to refresh.

### 17. The checks

**Do:** run:

```bash
bash scripts/verify.sh
```

(On Windows: `powershell -ExecutionPolicy Bypass -File scripts\verify.ps1`.)

**You should see:** `VERIFY PASSED`. The script recomputes the numbers from the raw CSV files with separate code and compares them with the app.

## If something looks different

- **Other numbers on the online demo:** someone decided before you. The demo resets every 3 hours.
- **The phone does not answer:** wait a few seconds and type `HELP`. On your own install, `docker compose ps` should show every container healthy.
- **A page asks you to sign in again:** the Analytics dashboard and the production page do. Use `superuser` / `SYS` on a local install.

What was tested on a real phone and what was not is in the [README](https://github.com/mwaseem75/iris-sco-monday-rush#verified-live-on-whatsapp).
