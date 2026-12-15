# Power BI report

The report is for Sam's question "whom do I call, what expires, can we pack the plan". It reads
the read-only SQL views `MondayRush.Bi*`, which are built over SCO's own `SC_Data` tables and the
same plan code the Monday page uses. Three pages:

- **Whom to call:** a supplier slicer, KPI cards, a supplier table sorted by revenue at risk, the
  late shipments of the chosen supplier, and a bar of days late.
- **What expires:** a product slicer and the lots table, coloured by days left.
- **Can we pack:** readiness by basket, with the part that runs short first.

Power BI Desktop runs on Windows only.

![Whom do I call?](img/powerbi-whom-to-call.png)
![What expires soon?](img/powerbi-what-expires.png)
![Can we pack the plan?](img/powerbi-can-we-pack.png)

The pictures show the report on the default date, 11 December 2026. In the first one the supplier Cocoa Ridge Chocolatiers is picked in the slicer.

## Open the report

1. Start the stack: `docker compose up -d --build --wait`.
2. Install the InterSystems IRIS ODBC driver on the PC if it is not there (64-bit, the entry
   "InterSystems IRIS ODBC35" in the ODBC Data Sources app).
3. The report file is `bi\MondayRush.pbix` (a PDF copy is `bi\MondayRush.pdf`). Open it in Power BI Desktop. It is built in Import
   mode, so it keeps a snapshot of the data and opens without the stack. **Refresh** on the Home
   tab reads the stack again.

The project files live in `bi/powerbi`. Open `bi\powerbi\MondayRush.pbip` in Power BI Desktop, choose
**Refresh**, and enter the database login when asked; `bi/powerbi/README.md` has the steps.

## Connection settings

| Setting | Value |
|---|---|
| Server | `localhost` |
| Port | `1973` (the IRIS superserver; `SCO_SUPERSERVER_PORT` in `.env` changes it) |
| Namespace | `SC` |
| Schema | `MondayRush` |
| User, password | `superuser`, `SYS` (local development only) |

ODBC connection string: `Driver={InterSystems IRIS ODBC35};Server=localhost;Port=1973;Database=SC;UID=superuser;PWD=SYS`

## Tables

All are views with plain column types. Key columns are first.

| View | Key | One row per | Main columns |
|---|---|---|---|
| `BiSupplierSummary` | `supplierId` | supplier | `supplierName`, `delivered`, `deliveredLate`, `lateSharePct`, `onTimePct`, `avgDaysLate`, `medianLeadDays`, `expectedDelayDays`, `revenueAtRisk`, `pastEta`, `dueLate` |
| `BiLateShipments` | `shipmentId` | late shipment | `supplierId`, `poId`, `requestedDate`, `committedDate`, `arrivalDate`, `arrivalIs`, `state`, `daysLate`, `shipmentValue` |
| `BiLots` | `lotId` | lot with stock | `productId`, `productName`, `locationId`, `quantity`, `expirationDate`, `daysToExpiry`, `status` (expired, soon, ok) |
| `BiBasketReadiness` | `productId` | basket | `basketName`, `planned`, `buildable`, `shortfall`, `buildablePct`, `revenueAtRisk`, `limitingParts`, `firstShortfallPart` |
| `BiOpenActions` | `issueId` | open action | `actionRank`, `severity` (1 worst), `action`, `actionType`, `revenueAtStake`, `decision`, `status`, `objectType`, `objectId` |

`BiExpiringLots` holds only the lots at risk and feeds the [Superset report](../README.md#more-than-the-four-tasks).
Relationships: `BiSupplierSummary.supplierId` to `BiLateShipments.supplierId`, one to many.

## Dates and checks

The views follow the app's `asOf` date (2026-12-11), not the clock. `scripts/verify` compares every
view with the app's API and the CSV files.
