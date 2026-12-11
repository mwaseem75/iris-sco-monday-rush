# Data

The 17 CSV files are the CrunchCo sample data for the Holiday Rush programming challenge. They are
not kept in this repository. The image build (`docker/prepare-data.py`) downloads them from
<https://github.com/isc-chlangle/sc-developer-contest-setup> at commit `90f15b9` (the `dataset/`
folder, as raw files). Each file is checked against the SHA-256 list in `scripts/dataset.sha256`;
a failed download or a wrong checksum stops the build. The scripts (`install`, `verify`) fetch the
same files into `data/dataset/`, which git ignores, to compare the running stack with them. The
snapshot date is 2026-12-11.

To run the scripts' checks offline, put the 17 files in any folder and set `DATASET_DIR` to it. The
checksums are still checked. The image build itself needs the network for this download.

The image build (`docker/prepare-data.py`) loads staged copies. In the staged BOM file only (`bom.csv`,
the name the loader asks for),
it removes the spaces from the header and turns `NO` / `YES` in "Is Alternate" into `0` / `1`.
Without those two changes the BOM table loads no rows. The downloaded files stay as published.

That repository is released under the MIT License:

> MIT License
>
> Copyright (c) 2026 InterSystems Corporation
>
> Permission is hereby granted, free of charge, to any person obtaining a copy of this software and
> associated documentation files (the "Software"), to deal in the Software without restriction,
> including without limitation the rights to use, copy, modify, merge, publish, distribute,
> sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is
> furnished to do so, subject to the following conditions:
>
> The above copyright notice and this permission notice shall be included in all copies or
> substantial portions of the Software.
>
> THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT
> NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND
> NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM,
> DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
> OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

## Extra dataset: recorded weather (data/weather)

Real hourly humidity and temperature for one week in five US cities, from Open-Meteo's historical
archive, CC BY 4.0. It is the default source of replay mode. The locations in this project are
synthetic and only the weather is real; the credit and details are in
[weather/README.md](weather/README.md).

## Extra dataset: weather-replay.csv

This file is not part of the contest data, and it is synthetic. No sensor or weather service
produced it, and it is not a weather record for any place. It exists so that replay mode works
without internet and everyone who installs the project sees the same humidity alerts on the same dates.

The `weather-feed` container (`tools/weather-feed/feed.py`, see `docker-compose.yml`) reads this
file and answers like the Open-Meteo forecast API, so the app asks the same kind of URL in live and
replay mode. Hourly values come from `hourly=` with `start_date` and `end_date`. The current value
comes from `current=` with `asof=YYYY-MM-DDTHH:MM`, an extra parameter that says what "now" is.
The file is mounted read only into the container, so there is no image to rebuild; after a change,
run `docker compose restart weather-feed`.

It holds one reading per hour for the one warehouse, 4 December 2026 00:00 to 31 January 2027
23:00 (1,416 rows, UTF-8, LF line ends).

| Column | Meaning |
|---|---|
| `locationId` | SCO location, always `LOC-WARE-001` |
| `time` | `YYYY-MM-DD HH:MM:SS`, on the hour |
| `relativeHumidity` | whole percent |
| `temperatureC` | degrees Celsius, one decimal |

**How the series is built:**

- Daily pattern: both values follow a 24 hour cosine curve. Humidity is 53% plus or minus 11,
  highest at 05:00. Temperature is 1.2 C plus or minus 4.0, coldest at 03:00.
- Day to day: each day moves the whole curve by a random amount, -1 to +7 points of humidity and
  -2.2 to +1.6 degrees. The seed is 20261211. 11 December keeps the unshifted humidity curve, so
  the snapshot reads 61% at 08:00. Outside the wet spell humidity never goes above 71%, which is
  under the 75% warning level.
- One wet spell: from 06:00 on 16 December the series climbs over 6 hours to a curve of 92% plus
  or minus 3. It holds until 12:00 on 18 December and dries out over the next 6 hours. It is at or
  above 75% from 16 December 08:00 to 18 December 14:00, and reads 94% on 17 December at 08:00.

**Regenerate it** (Python 3, standard library only):

```bash
python scripts/make-weather-dataset.py
```

The same seed writes the same file byte for byte; this was checked with Python on Windows and on
Linux. Pass a file name to write somewhere else and compare. After changing the generator, restart
the feed so it reads the new file.

## Scenario: frost-week

Made up and synthetic: Mistletoe Imports, its orders and every lot below exist nowhere. The files in
`data/scenarios/frost-week/` use the contest file names and headers and hold only extra rows. With
`-Scenario frost-week` the installer copies the contest files to `external/scenario_data/`, appends
these rows (checking that the headers match), then stages and loads that copy.

| File | Rows | Filled columns |
|---|---|---|
| suppliers | 1 | all: `SUP-0007`, commodity, Active, ships from the existing location `SUP-0004` |
| purchaseOrders | 12 | all |
| purchaseOrderLines | 17 | all |
| supplyShipments | 12 | all but `TransportMode` and `LatestCoordinate`; `DeliveryDate` empty for 2 in transit |
| supplyShipmentLines | 17 | all |
| productInventory | 9 | all |
| salesOrders | 8 | all |
| salesOrderLines | 13 | all |
| salesShipments | 6 | all but `TransportMode` and `LatestCoordinate` |
| salesShipmentLines | 10 | all |

How the rows were chosen (written out by hand as tables in the script):

- Supply: 10 delivered orders, 7 after the requested date and 3 on or before it; one shipment past
  both its requested date and its ETA (8 December); one on schedule. Shipment and purchase order
  requested dates are equal, as in the contest data.
- Stock: for each of PART001, PART004 and PART008 one expired lot, one expiring within 21 days of
  11 December and one good lot. The good PART004 lot expires on 1 January 07:30, just ahead of the
  contest lot the app would otherwise pick.
- Sales: 6 orders delivered after the committed date and 2 open orders past it.
- Products, parts, customers, carriers and locations all exist in the contest data. Unit prices and
  part costs are the ones in the contest order lines.
- Ids are new random UUIDs from a fixed seed (20261224). `tests/test_scenario.py` checks that none
  clashes with a contest id, along with row counts and references.

Regenerate with `python scripts/make-scenario-dataset.py` (standard library only); the same seed
writes the same bytes.

### What it changes

At `asOf` 2026-12-11 with a 21 day minimum:

| Look at | Contest data | With frost-week |
|---|---|---|
| Supplier table, top row | Prairie Crunch 40.4% late | Mistletoe Imports 70.0% (7 of 10), one shipment past ETA |
| Next lot of PART004 | `d205327a`, 1 Jan 2027, 4 lots skipped | `8ba2e63d` (40 units, a few hours earlier), 6 skipped |
| Top action | Reorder 11,136 Chocolate Santas, $121,954 | Reorder 10,386, $110,106 |
| First supplier call | Cocoa Ridge, $7,699 | Harvest Hollow, $11,797 (Cocoa Ridge $8,999) |
| Actions | 52 | 54 |
| Baskets that can be packed | 7,202 of 10,577, $190,716 at risk | 7,490, $174,309, same in both plan modes |
| Late sales orders | 1,035 of 3,620 | 1,043 of 3,628 |

More baskets can be packed: new lots add stock and the overdue Mistletoe shipment (600 Santas, 250
gingerbread) is planned for 12 December. Losing it would cost $9,808.
