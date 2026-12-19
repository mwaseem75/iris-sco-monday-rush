#!/usr/bin/env bash
# compare the running stack with the contest CSV files (data/dataset or DATASET_DIR), exit 0 = all good
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"
prepare_data_dir

# the 10 minute sync task sends its own alert and warms the plan, so it sleeps while the checks run
sync_state_before=$(sync_state)
sync_pause

PYTHON=$(find_python)
# the embedded Python needs a Windows path to this shell, a plain "bash" can be the WSL one
MR_BASH=$(cygpath -m "$(command -v bash)" 2>/dev/null || command -v bash)
OPENAPI_FILE=$(cygpath -m "$ROOT/docs/openapi.yaml" 2>/dev/null || echo "$ROOT/docs/openapi.yaml")
status=0
if [ -n "$ACTIVE_SCENARIO" ]; then echo "Scenario $ACTIVE_SCENARIO: comparing with the merged files in $DATA_DIR"; fi

# relative paths work for both Windows and Unix builds of Python
MR_BASH="$MR_BASH" MR_ROOT="$ROOT" MR_BASE_URL="$BASE_URL" MR_MOCK_URL="$MOCK_URL" SCO_USER="$SCO_USER" SCO_PASSWORD="$SCO_PASSWORD" MR_TABLES="$TABLES" MR_DATA_DIR="$DATA_DIR" MR_PLAN_LIMIT="${MR_PLAN_LIMIT:-15}" MR_SETTINGS_LIMIT="${MR_SETTINGS_LIMIT:-10}" MR_REFRESH_LIMIT="${MR_REFRESH_LIMIT:-40}" MR_OPENAPI="$OPENAPI_FILE" \
"$PYTHON" -I - <<'PY' || status=1
import base64
import csv
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import date, datetime, timedelta
from decimal import Decimal

AS_OF = "2026-12-11"
MIN_DAYS = 21
# seconds allowed for the slowest planning call. A normal machine needs 2 or 3; the limits are about three
# times what a slow one has taken, so that only a real slowdown fails. A runner that is slower still sets MR_PLAN_LIMIT
PLAN_LIMIT = float(os.environ.get("MR_PLAN_LIMIT") or 15)
# a settings change must answer within SETTINGS_LIMIT seconds and the new figures must be ready
# within REFRESH_LIMIT. A first, uncached planning call (after one warm-up call) must stay under COLD_LIMIT
SETTINGS_LIMIT = float(os.environ.get("MR_SETTINGS_LIMIT") or 10)
REFRESH_LIMIT = float(os.environ.get("MR_REFRESH_LIMIT") or 40)
COLD_LIMIT = float(os.environ.get("MR_COLD_LIMIT") or 10)
# the slack call for every supplier and the self-check page
SLACK_LIMIT = float(os.environ.get("MR_SLACK_LIMIT") or 15)
SELFCHECK_LIMIT = float(os.environ.get("MR_SELFCHECK_LIMIT") or 15)
BASE = os.environ["MR_BASE_URL"]
AUTH = "Basic " + base64.b64encode(
    (os.environ["SCO_USER"] + ":" + os.environ["SCO_PASSWORD"]).encode()).decode()
failures = 0


def verdict(ok):
    global failures
    if ok:
        return "PASS"
    failures += 1
    return "FAIL"


def call(path, body=None):
    headers = {"Authorization": AUTH, "Content-Type": "application/json"}
    data = json.dumps(body).encode() if body else None
    request = urllib.request.Request(BASE + path, data=data, headers=headers)
    with urllib.request.urlopen(request, timeout=120) as reply:
        # decimals stay exact, which matters for money
        return json.loads(reply.read().decode("utf-8"), parse_float=Decimal)


def read_csv(name, folder=None):
    # the contest files are downloaded; the weather file is ours and stays in data/
    folder = folder or os.environ["MR_DATA_DIR"]
    with open(os.path.join(folder, name + ".csv"), newline="", encoding="utf-8-sig") as handle:
        return list(csv.DictReader(handle))


print("\n== Row counts (CSV vs SC_Data)")
print("%-20s %7s %7s  %s" % ("Table", "CSV", "Loaded", "Result"))
expected = {}
for pair in sorted(os.environ["MR_TABLES"].split(), key=lambda p: p.split(":")[1]):
    name, table = pair.split(":")
    expected[table] = len(read_csv(name))
    reply = call("/api/atelier/v1/SC/action/query", {"query": "SELECT COUNT(*) AS n FROM SC_Data." + table})
    actual = None if reply["status"]["errors"] else reply["result"]["content"][0]["n"]
    print("%-20s %7s %7s  %s" % (table, expected[table], actual, verdict(actual == expected[table])))

print("\n== /health")
health = call("/monday-rush/health")
print("Monday Rush %s, Supply Chain %s" % (health["versions"]["mondayRush"], health["versions"]["supplyChain"]))
print(health["versions"]["iris"])
print("Saved settings: asOf %s, minDays %s" % (health["asOf"], health["minDays"]))
counts_ok = health["status"] == "ok" and all(health["rowCounts"].get(t) == n for t, n in expected.items())
print(verdict(counts_ok) + "  status ok and row counts agree")
# each of these cubes has one fact per source row
cubes = {
    "ProductInventoryCube": "ProductInventory", "SalesOrderCube": "SalesOrder",
    "SalesOrderLineCube": "SalesOrderLine", "SalesShipmentCube": "SalesShipment",
    "SupplyShipmentCube": "SupplyShipment", "MrExpiryCube": "ProductInventory",
    "MrLateOrderCube": "SalesOrder",
}
for cube, table in cubes.items():
    facts = health["cubeFacts"].get(cube)
    print("%s  %s has %s facts, expected %s" % (verdict(facts == expected[table]), cube, facts, expected[table]))

print("\n== Next lot per part: recomputed from productInventory.csv vs API (asOf %s, minDays %s)" % (AS_OF, MIN_DAYS))
as_of = datetime.strptime(AS_OF, "%Y-%m-%d")
# 1 when the saved boundary makes a lot on day 21 too soon, so the cutoff is a day later
EDGE = 1 if call("/monday-rush/settings").get("boundary") == "tooSoon" else 0
cutoff = as_of + timedelta(days=MIN_DAYS + EDGE)
inventory = [
    {"item": r["ProductId"], "uid": r["id"], "quantity": float(r["Quantity"]),
     "expires": datetime.strptime(r["ExpirationDate"], "%Y-%m-%d %H:%M:%S")}
    for r in read_csv("productInventory")
]
parts = sorted({p for p in [r["ID"] for r in read_csv("products")] + [r["item"] for r in inventory]
                if p.startswith("PART")})
print("%-8s %-10s %-10s %7s  %s" % ("Item", "CsvExpiry", "ApiExpiry", "Skipped", "Result"))
for part in parts:
    lots = sorted((l for l in inventory if l["item"] == part and l["quantity"] > 0),
                  key=lambda l: (l["expires"], l["uid"]))
    skipped = [l for l in lots if l["expires"] < cutoff]
    usable = [l for l in lots if l["expires"] >= cutoff]
    want_pick = [(l["uid"], l["quantity"]) for l in usable[:3]]
    want_skip = [(l["uid"], "expired" if l["expires"] < as_of else "tooSoon") for l in skipped]
    want_date = usable[0]["expires"].strftime("%Y-%m-%d") if usable else "none"
    api_date, ok = "error", False
    try:
        answer = call("/monday-rush/lots/next?item=%s&asOf=%s&minDays=%d" % (part, AS_OF, MIN_DAYS))
        picked = ([answer["lot"]] if answer["lot"] else []) + answer["alternatives"]
        api_date = answer["lot"]["expirationDate"][:10] if answer["lot"] else "none"
        ok = ([(l["uid"], float(l["quantity"])) for l in picked] == want_pick
              and [(l["uid"], l["reason"]) for l in answer["skipped"]] == want_skip
              and api_date == want_date)
    except Exception as error:
        print("  %s request failed: %s" % (part, error))
    print("%-8s %-10s %-10s %7d  %s" % (part, want_date, api_date, len(skipped), verdict(ok)))

if not parts:
    print(verdict(False) + "  no parts found in the CSV files")

# dashboard figures, recomputed from the csv files using the saved asOf/minDays
summary = call("/monday-rush/kpis/summary")
performance = call("/monday-rush/suppliers/performance")
day = health["asOf"]
days = int(health["minDays"])
start_stamp = day + " 00:00:00"
cutoff_stamp = (date.fromisoformat(day) + timedelta(days=days + EDGE)).isoformat() + " 00:00:00"
checks = []


def add_check(name, from_csv, from_api, from_kpi, ok):
    checks.append((name, str(from_csv), str(from_api), str(from_kpi), verdict(ok)))


def kpi(name, dimension=None):
    path = "/api/SC/scbi/v1/kpi/values/" + name
    if dimension:
        path += "?expandDimension=" + dimension
    try:
        return {entry["label"]: entry for entry in call(path)["values"]}
    except Exception as error:
        print("  KPI %s request failed: %s" % (name, error))
        return {}


def raw(entry):
    # raw counts, since the KPI value is rounded up
    if not entry or "details" not in entry:
        return "missing"
    return "%s/%s" % (entry["details"]["rawValue"], entry["details"]["baseValue"])


def pct_ok(pct, part, base):
    if not base:
        return pct is None
    return pct is not None and abs(float(pct) - 100.0 * float(part) / float(base)) < 1e-9


def money(value):
    return "missing" if value is None else "%.2f" % Decimal(str(value))


def whole(value):
    # quantities without a trailing .0
    return int(value) if value == int(value) else value


# the lot lookup also takes the product name and any letter case. an unknown item is a 404, and an item
# with nothing usable is a 200 that says why
def lot_answer(query):
    try:
        return 200, call("/monday-rush/lots/next?" + query)
    except urllib.error.HTTPError as error:
        return error.code, json.loads(error.read().decode("utf-8"))


gingerbread = {r["ID"]: r["Name"] for r in read_csv("products")}["PART004"]
_, base_lot = lot_answer("item=PART004&asOf=%s&minDays=%d" % (AS_OF, MIN_DAYS))
for asked in ("part004", gingerbread, gingerbread.upper()):
    code, answer = lot_answer("item=%s&asOf=%s&minDays=%d" % (urllib.parse.quote(asked), AS_OF, MIN_DAYS))
    ok = (code == 200 and answer["item"] == "PART004" and answer["lot"] == base_lot["lot"]
          and answer["skipped"] == base_lot["skipped"] and answer["status"] == "ok" and answer["reason"] is None)
    add_check("lot lookup, item written as %s" % asked, "PART004", answer.get("item", "-"), "-", ok)
for asked in ("PART999", "Moon cheese"):
    code, answer = lot_answer("item=" + urllib.parse.quote(asked))
    add_check("lot lookup, unknown item %s is a 404" % asked, 404, code, "-", code == 404 and asked in answer.get("error", ""))
code, answer = lot_answer("item=PROD001")
add_check("lot lookup, item with no stock is a 200", "noStock", answer.get("reason"), "-",
          code == 200 and answer["lot"] is None and answer["status"] == "noUsableLot" and answer["reason"] == "noStock")
code, answer = lot_answer("item=PART004&asOf=%s&minDays=3650" % AS_OF)
add_check("lot lookup, nothing qualifies is a 200 with the skipped lots", "no lot", len(answer.get("skipped", [])), "-",
          code == 200 and answer["lot"] is None and answer["status"] == "noUsableLot" and len(answer["skipped"]) > 0
          and "No usable lot" in answer["why"])

# suppliers
supplier_names = {r["ID"]: r["Name"] for r in read_csv("suppliers")}
carrier_names = {r["ID"]: r["Name"] for r in read_csv("carriers")}
supply = read_csv("supplyShipments")


def new_tally():
    return {"delivered": 0, "requested": 0, "committed": 0, "requestedDays": 0, "committedDays": 0,
            "inTransit": 0, "expected": []}


by_supplier = {i: new_tally() for i in supplier_names}
by_carrier = {i: new_tally() for i in carrier_names}
overall = new_tally()
for s in supply:
    tallies = (by_supplier[s["SupplierId"]], by_carrier[s["CarrierID"]], overall)
    if s["DeliveryDate"]:
        for tally in tallies:
            tally["delivered"] += 1
        for basis, column in (("requested", "RequestedDeliveryDate"), ("committed", "CommittedDeliveryDate")):
            due = s[column]
            # fixed width timestamps, so text order is time order
            if due and s["DeliveryDate"] > due:
                late_days = (date.fromisoformat(s["DeliveryDate"][:10]) - date.fromisoformat(due[:10])).days
                for tally in tallies:
                    tally[basis] += 1
                    tally[basis + "Days"] += late_days
    else:
        for tally in tallies:
            tally["inTransit"] += 1
            if s["ETA"] > s["RequestedDeliveryDate"]:
                tally["expected"].append(s["ID"])

rows_by_id = {r["supplierId"]: r for r in performance["suppliers"]}
summary_by_id = {r["supplierId"]: r for r in summary["suppliers"]["list"]}
for basis in ("requested", "committed"):
    title = basis.capitalize()
    kpi_name, field = "MR_SupplierLateVs" + title, "lateVs" + title
    by_name = kpi(kpi_name, "supplier")
    for sid in sorted(supplier_names):
        tally, name = by_supplier[sid], supplier_names[sid]
        row, short = rows_by_id[sid], summary_by_id[sid][field]
        late, delivered = tally[basis], tally["delivered"]
        want = "%d/%d" % (late, delivered)
        api = "%s/%s" % (short["late"], short["base"])
        value = raw(by_name.get(name))
        detail = row[field]
        average = tally[basis + "Days"] / late if late else None
        ok = (api == want and value == want and pct_ok(short["pct"], late, delivered)
              and "%s/%s" % (detail["late"], detail["base"]) == want and pct_ok(detail["pct"], late, delivered)
              and row["delivered"] == delivered and row["name"] == name
              and detail["daysLateTotal"] == tally[basis + "Days"]
              and (detail["avgDaysLate"] is None if average is None
                   else abs(float(detail["avgDaysLate"]) - average) < 1e-9))
        add_check("late vs %s, %s" % (basis, name), want, api, value, ok)
    want = "%d/%d" % (overall[basis], overall["delivered"])
    value = raw(kpi(kpi_name).get("kpi"))
    add_check("late vs %s, all suppliers" % basis, want, "-", value, value == want)
    by_name = kpi(kpi_name, "carrier")
    for cid in sorted(carrier_names):
        want = "%d/%d" % (by_carrier[cid][basis], by_carrier[cid]["delivered"])
        value = raw(by_name.get(carrier_names[cid]))
        add_check("late vs %s, carrier %s" % (basis, carrier_names[cid]), want, "-", value, value == want)

# on time = delivered on or before the requested time: the rest of the delivered shipments, so 100 minus late
by_name = kpi("MR_SupplierOnTimePct", "supplier")
for sid in sorted(supplier_names):
    tally, name = by_supplier[sid], supplier_names[sid]
    on_time, delivered = tally["delivered"] - tally["requested"], tally["delivered"]
    want = "%d/%d" % (on_time, delivered)
    short, detail = summary_by_id[sid]["onTimeVsRequested"], rows_by_id[sid]["onTimeVsRequested"]
    api = "%s/%s" % (short["onTime"], short["base"])
    value = raw(by_name.get(name))
    ok = (api == want and value == want and pct_ok(short["pct"], on_time, delivered)
          and "%s/%s" % (detail["onTime"], detail["base"]) == want and pct_ok(detail["pct"], on_time, delivered))
    add_check("on time vs requested, %s" % name, want, api, value, ok)
want = "%d/%d" % (overall["delivered"] - overall["requested"], overall["delivered"])
value = raw(kpi("MR_SupplierOnTimePct").get("kpi"))
add_check("on time vs requested, all suppliers", want, "-", value, value == want)

for sid in sorted(supplier_names):
    tally, row = by_supplier[sid], rows_by_id[sid]
    add_check("in transit / expected late, " + supplier_names[sid],
              "%d / %d" % (tally["inTransit"], len(tally["expected"])),
              "%s / %s" % (row["inTransit"], row["expectedLate"]), "-",
              row["inTransit"] == tally["inTransit"] and row["expectedLate"] == len(tally["expected"])
              and sorted(x["uid"] for x in row["expectedLateShipments"]) == sorted(tally["expected"]))
count = len(overall["expected"])
add_check("shipments expected late, total", count, summary["inTransitExpectedLate"]["count"], "-",
          summary["inTransitExpectedLate"]["count"] == count and performance["expectedLateTotal"] == count)

# worst first by the share the headline setting picks
basis = performance["headline"]
share = {i: by_supplier[i][basis] / max(1, by_supplier[i]["delivered"]) for i in supplier_names}
headline_ok = ([r["supplierId"] for r in performance["suppliers"]]
               == sorted(supplier_names, key=lambda i: (-share[i], i))
               and all(pct_ok(r["headlineLatePct"], by_supplier[r["supplierId"]][basis],
                              by_supplier[r["supplierId"]]["delivered"]) for r in performance["suppliers"]))
add_check("supplier order and headline (%s)" % basis, "worst first",
          "worst first" if headline_ok else "differs", "-", headline_ok)

# the sentence about purchase orders has to be true of the files
po_due = {r["ID"]: r["RequestedDeliveryDate"] for r in read_csv("purchaseOrders")}
ship_due = {r["ID"]: r["RequestedDeliveryDate"] for r in supply}
pairs = {(r["ShipmentId"], r["OrderId"]) for r in read_csv("supplyShipmentLines")}
same = sum(1 for sid, oid in pairs if oid in po_due and ship_due[sid][:10] == po_due[oid][:10])
agrees = "{:,} of {:,} shipment and purchase order pairs".format(same, len(pairs)) in performance["note"]
add_check("shipment date = purchase order date", "%d/%d" % (same, len(pairs)),
          "note agrees" if agrees else "note differs", "-", agrees)

# expiry
product_names = {r["ID"]: r["Name"] for r in read_csv("products")}
stock = {}
grand = {"total": 0, "expired": 0, "expiring": 0}
for lot in read_csv("productInventory"):
    mine = stock.setdefault(lot["ProductId"], {"total": 0, "expired": 0, "expiring": 0})
    quantity = Decimal(lot["Quantity"])
    expires = lot["ExpirationDate"]
    bucket = "" if not expires else "expired" if expires < start_stamp else "expiring" if expires < cutoff_stamp else ""
    for tally in (mine, grand):
        tally["total"] += quantity
        if bucket:
            tally[bucket] += quantity

kpi_expired = kpi("MR_ExpiredInventoryPct", "product")
kpi_expiring = kpi("MR_ExpiringInventoryPct", "product")
expiry_rows = {r["productId"]: r for r in summary["expiry"]["byProduct"]}
for product in sorted(stock):
    tally, row = stock[product], expiry_rows[product]
    a = kpi_expired.get(product, {}).get("details", {})
    b = kpi_expiring.get(product, {}).get("details", {})
    want = "%s %s of %s" % tuple(whole(tally[k]) for k in ("expired", "expiring", "total"))
    api = "%s %s of %s" % (row["expiredQuantity"], row["expiringQuantity"], row["totalQuantity"])
    value = "%s %s of %s" % (a.get("rawValue"), b.get("rawValue"), a.get("baseValue"))
    add_check("expired, expiring: " + product, want, api, value,
              api == want and value == want and b.get("baseValue") == tally["total"]
              and row["name"] == product_names[product])
add_check("products in the expiry breakdown", len(stock), len(expiry_rows), len(kpi_expired),
          len(expiry_rows) == len(stock) == len(kpi_expired) == len(kpi_expiring))
for bucket, kpi_name in (("expired", "MR_ExpiredInventoryPct"), ("expiring", "MR_ExpiringInventoryPct")):
    part = summary["expiry"][bucket]
    want = "%s/%s" % (whole(grand[bucket]), whole(grand["total"]))
    api = "%s/%s" % (part["quantity"], part["base"])
    value = raw(kpi(kpi_name).get("kpi"))
    add_check(bucket + " quantity, total", want, api, value,
              api == want and value == want and pct_ok(part["pct"], grand[bucket], grand["total"])
              and summary["expiry"]["totalQuantity"] == grand["total"])

# late sales orders
orders = read_csv("salesOrders")
sales_shipments = {r["ID"]: r for r in read_csv("salesShipments")}
sales_shipment_lines = read_csv("salesShipmentLines")
last_delivery = {}
for line in sales_shipment_lines:
    arrived = sales_shipments[line["ShipmentId"]]["DeliveryDate"]
    # arrivals after the asOf day are not known yet
    if arrived and arrived[:10] <= day and arrived > last_delivery.get(line["OrderId"], ""):
        last_delivery[line["OrderId"]] = arrived
delivered_late = open_overdue = promised_after_request = 0
late_by_customer = {}
for order in orders:
    committed = order["CommittedDeliveryDate"][:10]
    if committed > order["RequestedDeliveryDate"][:10]:
        promised_after_request += 1
    arrived = last_delivery.get(order["ID"], "")
    if arrived and arrived[:10] > committed:
        delivered_late += 1
    elif order["Status"] != "Closed" and committed < day:
        open_overdue += 1
    else:
        continue
    late_by_customer[order["CustomerId"]] = late_by_customer.get(order["CustomerId"], 0) + 1
late_count = delivered_late + open_overdue
part = summary["lateSalesOrders"]
kpi_count = kpi("MR_LateSalesOrders").get("kpi", {}).get("value")
kpi_share = raw(kpi("MR_LateSalesOrdersPct").get("kpi"))
want = "%d/%d" % (late_count, len(orders))
api = "%s/%s" % (part["count"], part["base"])
add_check("late orders: delivered late", delivered_late, part["deliveredLate"], "-", part["deliveredLate"] == delivered_late)
add_check("late orders: open and overdue", open_overdue, part["openOverdue"], "-", part["openOverdue"] == open_overdue)
add_check("late orders: count", late_count, part["count"], kpi_count, part["count"] == late_count == kpi_count)
add_check("late orders: share of all orders", want, api, kpi_share,
          api == want and kpi_share == want and pct_ok(part["pct"], late_count, len(orders)))
by_customer = kpi("MR_LateSalesOrders", "customer")
customers = sorted({o["CustomerId"] for o in orders})
agree = sum(1 for c in customers if by_customer.get(c, {}).get("value", 0) == late_by_customer.get(c, 0))
add_check("late orders: KPI by customer", "%d customers" % len(customers), "-", "%d agree" % agree, agree == len(customers))

# revenue
revenue = {}
for line in read_csv("salesOrderLines"):
    revenue[line["ProductId"]] = revenue.get(line["ProductId"], 0) + Decimal(line["Value"])
kpi_revenue = kpi("MR_RevenueByProduct", "product")
revenue_rows = {r["productId"]: r for r in summary["revenue"]["byProduct"]}
for product in sorted(revenue):
    name, row = product_names[product], revenue_rows[product]
    want, api = money(revenue[product]), money(row["revenue"])
    value = money(kpi_revenue.get(name, {}).get("value"))
    add_check("revenue: " + name, want, api, value, api == want and value == want and row["name"] == name)
want = money(sum(revenue.values()))
api = money(summary["revenue"]["total"])
value = money(kpi("MR_RevenueByProduct").get("kpi", {}).get("value"))
add_check("revenue: total", want, api, value,
          api == want and value == want and len(revenue_rows) == len(revenue) == len(kpi_revenue))
add_check("summary settings match /health", "%s, %s" % (day, days),
          "%s, %s" % (summary["asOf"], summary["minDays"]), "-",
          summary["asOf"] == day and summary["minDays"] == days)

print("\n== Dashboard numbers: raw CSV vs API vs KPI service (asOf %s, minDays %s)" % (day, days))
layout = "%-52s %-18s %-18s %-18s %s"
print(layout % ("Check", "CSV", "API", "KPI", "Result"))
for check in checks:
    print(layout % check)

# just context for the late-order number, not checked
late_ids = {i for i, s in sales_shipments.items()
            if s["DeliveryDate"] and s["DeliveryDate"] > s["CommittedDeliveryDate"]}
orders_with_late = len({line["OrderId"] for line in sales_shipment_lines if line["ShipmentId"] in late_ids})
print("For context: %d delivered sales shipments arrived after their committed time, covering %d orders."
      % (len(late_ids), orders_with_late))
print("%d of %d orders were committed for a later date than requested; that alone does not make an order late."
      % (promised_after_request, len(orders)))

# basket readiness: own copy of the rules from the csvs, then check every allocation
plan_checks = []
slowest = 0.0


def add_plan_check(name, detail, ok):
    plan_checks.append((name, detail, verdict(ok)))


def get_plan(path):
    global slowest
    began = datetime.now()
    reply = call("/monday-rush/" + path)
    slowest = max(slowest, (datetime.now() - began).total_seconds())
    return reply


REFERENCE_NEED = dict(zip(
    ["PART%03d" % i for i in range(1, 17)],
    [5130, 3960, 13590, 12020, 1460, 1850, 5430, 19660, 3530, 460, 460, 1050, 730, 280, 8760, 10970]))
bom = {}
for line in read_csv("BOM"):
    if line["Is Alternate"] == "NO":
        mine = bom.setdefault(line["ProductId"], {})
        mine[line["ItemId"]] = mine.get(line["ItemId"], 0) + int(line["Quantity"])
demand_rows = read_csv("demandPlan")
need = {}
for row in demand_rows:
    for part, each in bom[row["Product"]].items():
        need[part] = need.get(part, 0) + int(Decimal(row["Quantity"])) * each


def schedule(as_of, spread, include_past):
    """The tranche split, written again here: 7 day pieces, shares by days, largest remainders first."""
    today = date.fromisoformat(as_of)
    live, elapsed = {}, {}
    for row in demand_rows:
        start = date.fromisoformat(row["StartDate"][:10])
        period, quantity = int(row["PeriodLength"]), int(Decimal(row["Quantity"]))
        lengths = [period] if spread == "none" else [min(7, period - i) for i in range(0, period, 7)]
        shares = [quantity * n // period for n in lengths]
        order = sorted(range(len(lengths)), key=lambda i: (-(quantity * lengths[i] % period), i))
        for i in order[:quantity - sum(shares)]:
            shares[i] += 1
        offset = 0
        for number, (length, share) in enumerate(zip(lengths, shares), 1):
            first = start + timedelta(days=offset)
            offset += length
            last = first + timedelta(days=length - 1)
            key, product = (row["ID"], number), row["Product"]
            if include_past:
                live[key] = (product, first.isoformat(), share)
            if last < today:
                elapsed[key] = (product, first.isoformat(), share)
            elif first < today:
                gone_days = (today - first).days
                left_days = length - gone_days
                gone, left = share * gone_days // length, share * left_days // length
                if gone + left < share:
                    if share * left_days % length > share * gone_days % length:
                        left += 1
                    else:
                        gone += 1
                elapsed[key] = (product, first.isoformat(), gone)
                if not include_past:
                    live[key] = (product, today.isoformat(), left)
            elif not include_past:
                live[key] = (product, first.isoformat(), share)
    return live, elapsed


def elapsed_check(report):
    past = schedule(report["asOf"], "weekly", 0)[1]
    baskets, money_past, part_need = 0, Decimal(0), {}
    for product, _, quantity in past.values():
        baskets += quantity
        money_past += quantity * unit_price[product]
        for part, each in bom[product].items():
            part_need[part] = part_need.get(part, 0) + quantity * each
    wrong = sum(1 for p in report["parts"]
                if p["elapsedNeed"] != part_need.get(p["part"], 0) or p["totalNeed"] + p["elapsedNeed"] != REFERENCE_NEED[p["part"]])
    section = report["elapsed"]
    ok = (section["tranches"] == len(past) and section["plannedBaskets"] == baskets
          and abs(section["plannedRevenue"] - money_past) <= Decimal("0.01") and wrong == 0 and bool(section["note"]))
    return ok, "%d tranches, %d baskets, %d parts wrong" % (len(past), baskets, wrong)
units = {}
for line in read_csv("salesOrderLines"):
    units[line["ProductId"]] = units.get(line["ProductId"], 0) + Decimal(line["Quantity"])
unit_price = {product: revenue[product] / units[product] for product in units}
lot_by_id = {lot["id"]: lot for lot in read_csv("productInventory")}

# what each open purchase order line still has to deliver, one entry per shipment or unshipped rest
open_orders = {r["ID"] for r in read_csv("purchaseOrders") if r["Status"] in ("Open", "PartialShip", "FullShip")}
shipped_on = {}
for line in read_csv("supplyShipmentLines"):
    shipped_on.setdefault(line["OrderLineId"], []).append(line)
shipment_by_id = {s["ID"]: s for s in supply}
inbound, inbound_by_part = {}, {}
for line in read_csv("purchaseOrderLines"):
    if line["OrderId"] not in open_orders:
        continue
    delivered = moving = Decimal(0)
    for piece in shipped_on.get(line["ID"], []):
        quantity = Decimal(piece["Quantity"])
        if shipment_by_id[piece["ShipmentId"]]["DeliveryDate"]:
            delivered += quantity
        elif quantity > 0:
            moving += quantity
            key = line["ID"] + "|" + piece["ShipmentId"]
            inbound[key] = inbound.get(key, 0) + quantity
    rest = max(Decimal(0), Decimal(line["Quantity"]) - delivered - moving)
    if rest > 0:
        inbound[line["ID"] + "|unshipped"] = rest
    inbound_by_part[line["ProductId"]] = inbound_by_part.get(line["ProductId"], 0) + moving + rest


def inbound_key(source):
    return source["poLineId"] + "|" + (source["shipmentId"] or "unshipped")


def broken_rules(report):
    """Counts each kind of broken rule in one /readiness reply."""
    bad = dict.fromkeys(["rows", "usage", "supply", "eligible", "arrival", "totals"], 0)
    as_of_day = date.fromisoformat(report["asOf"])
    demand = schedule(report["asOf"], report.get("spread", "weekly"), int(report.get("includePast", 0)))[0]
    start = report["asOf"] + " 00:00:00"
    used, used_by_part, seen = {}, {}, set()
    planned = built = 0
    risk = Decimal(0)
    for row in report["timeline"]:
        row_key = (row["demandId"], row["tranche"])
        want = demand.get(row_key)
        seen.add(row_key)
        if (want != (row["productId"], row["date"], row["planned"])
                or row["built"] + row["shortfall"] != row["planned"] or row["built"] < 0 or row["shortfall"] < 0):
            bad["rows"] += 1
        planned += row["planned"]
        built += row["built"]
        risk += row["shortfall"] * unit_price[row["productId"]]
        need_day = date.fromisoformat(row["date"])
        keep_until = (need_day + timedelta(days=int(report["minDays"]) + EDGE)).isoformat() + " 00:00:00"
        if len(row["parts"]) != len(bom[row["productId"]]):
            bad["usage"] += 1
        for part in row["parts"]:
            taken = 0
            for source in part["from"]:
                taken += source["quantity"]
                if source["type"] == "lot":
                    key = source["lotUid"]
                    lot = lot_by_id.get(key)
                    if (lot is None or lot["ProductId"] != part["part"]
                            or lot["ExpirationDate"] < keep_until or lot["ExpirationDate"] < start):
                        bad["eligible"] += 1
                else:
                    key = inbound_key(source)
                    arrives = date.fromisoformat(source["plannedArrival"])
                    if arrives > need_day or arrives < as_of_day:
                        bad["arrival"] += 1
                used[key] = used.get(key, 0) + source["quantity"]
            if part["used"] != row["built"] * bom[row["productId"]][part["part"]] or taken != part["used"]:
                bad["usage"] += 1
            used_by_part[part["part"]] = used_by_part.get(part["part"], 0) + taken
    for key, quantity in used.items():
        limit = Decimal(lot_by_id[key]["Quantity"]) if key in lot_by_id else inbound.get(key, 0)
        if quantity > limit:
            bad["supply"] += 1
    for item in report["parts"]:
        unexpired = sum(Decimal(l["Quantity"]) for l in lot_by_id.values()
                        if l["ProductId"] == item["part"] and l["ExpirationDate"] >= start)
        consumed = item["consumedByPlan"]
        if (item["onHandNotExpired"] != unexpired or consumed != used_by_part.get(item["part"], 0)
                or consumed > unexpired + inbound_by_part.get(item["part"], 0)):
            bad["supply"] += 1
    totals = report["totals"]
    if (len(seen) != len(demand) or len(report["timeline"]) != len(demand)
            or totals["plannedBaskets"] != planned or totals["buildableBaskets"] != built
            or totals["shortfallBaskets"] != planned - built or abs(totals["revenueAtRisk"] - risk) > Decimal("0.01")):
        bad["totals"] += 1
    for column, total in (("planned", planned), ("buildable", built), ("shortfall", planned - built)):
        if sum(b[column] for b in report["baskets"]) != total:
            bad["totals"] += 1
    return bad


base = "asOf=%s&minDays=%d&spread=weekly&includePast=0" % (day, days)
reports = {}
for mode in ("riskAdjusted", "promised"):
    report = reports[mode] = get_plan("readiness?mode=%s&%s" % (mode, base))
    rows = {r["part"]: r for r in report["parts"]}
    wrong = [p for p, n in REFERENCE_NEED.items()
             if need.get(p) != n or rows[p]["totalNeed"] + rows[p]["elapsedNeed"] != n]
    add_plan_check(mode + ": live + elapsed part need = reference",
                   "%d of %d parts agree" % (len(REFERENCE_NEED) - len(wrong), len(REFERENCE_NEED)),
                   not wrong and len(rows) == len(REFERENCE_NEED))

    wrong_inbound = listed = 0
    for item in report["parts"]:
        total = 0
        for line in item["openPoLines"]:
            listed += 1
            total += line["quantity"]
            if inbound.get(inbound_key(line)) != line["quantity"]:
                wrong_inbound += 1
        if total != inbound_by_part.get(item["part"], 0) or item["inboundOpenTotal"] != total:
            wrong_inbound += 1
    add_plan_check(mode + ": inbound split matches the CSV files",
                   "%d deliveries listed, %d expected" % (listed, len(inbound)),
                   wrong_inbound == 0 and listed == len(inbound))

    bad = broken_rules(report)
    add_plan_check(mode + ": buildable + shortfall = planned, every row",
                   "%d rows, %d wrong" % (len(report["timeline"]), bad["rows"]), bad["rows"] == 0)
    add_plan_check(mode + ": totals, baskets and revenue at risk add up",
                   "revenue at risk %s" % report["totals"]["revenueAtRisk"], bad["totals"] == 0)
    add_plan_check(mode + ": parts used = baskets built x BOM", "%d wrong" % bad["usage"], bad["usage"] == 0)
    add_plan_check(mode + ": no part, lot or delivery used above supply", "%d over" % bad["supply"], bad["supply"] == 0)
    add_plan_check(mode + ": no lot used by a need it cannot serve", "%d ineligible" % bad["eligible"], bad["eligible"] == 0)
    add_plan_check(mode + ": no delivery used before it arrives", "%d early" % bad["arrival"], bad["arrival"] == 0)

    short = report["totals"]["shortfallBaskets"]
    ok, detail = elapsed_check(report)
    add_plan_check(mode + ": elapsed demand at asOf", detail, ok)

    no_margin = get_plan("readiness?mode=%s&asOf=%s&minDays=0" % (mode, day))
    add_plan_check(mode + ": minDays 0 does not increase shortfall",
                   "%s with 0, %s with %d" % (no_margin["totals"]["shortfallBaskets"], short, days),
                   no_margin["totals"]["shortfallBaskets"] <= short and not any(broken_rules(no_margin).values()))

    other_day = (date.fromisoformat(day) + timedelta(days=7)).isoformat()
    moved = get_plan("readiness?mode=%s&asOf=%s&minDays=%d" % (mode, other_day, days + 9))
    ok, detail = elapsed_check(moved)
    add_plan_check(mode + ": elapsed demand a week later", detail, ok and moved["elapsed"]["tranches"] > 0)
    old = get_plan("readiness?mode=%s&asOf=%s&minDays=%d&spread=none&includePast=1" % (mode, day, days))
    add_plan_check(mode + ": spread none with includePast 1 holds the same rules", "%d rows" % len(old["timeline"]),
                   len(old["timeline"]) == len(demand_rows) and not any(broken_rules(old).values()))
    add_plan_check(mode + ": new asOf and minDays change the numbers",
                   "%s buildable and %s at risk, against %s and %s" % (
                       moved["totals"]["buildableBaskets"], moved["totals"]["revenueAtRisk"],
                       report["totals"]["buildableBaskets"], report["totals"]["revenueAtRisk"]),
                   moved["totals"]["revenueAtRisk"] != report["totals"]["revenueAtRisk"]
                   and moved["totals"]["buildableBaskets"] != report["totals"]["buildableBaskets"]
                   and not any(broken_rules(moved).values()))

promised_risk = reports["promised"]["totals"]["revenueAtRisk"]
adjusted_risk = reports["riskAdjusted"]["totals"]["revenueAtRisk"]
add_plan_check("promised revenue at risk <= riskAdjusted", "%s against %s" % (promised_risk, adjusted_risk),
               promised_risk <= adjusted_risk)
difference = reports["riskAdjusted"]["supplierLatenessEffect"]["difference"]
add_plan_check("supplier lateness effect is the difference", str(difference),
               abs(difference - (adjusted_risk - promised_risk)) < Decimal("0.005"))

# in-transit shipments past their requested date, straight from the file
late_in_transit = sorted(s["ID"] for s in supply if not s["DeliveryDate"] and s["ETA"] > s["RequestedDeliveryDate"])

# suppliers: expected delay, time from order to delivery, and shipments gone past their ETA
placed = {r["ID"]: r["PlacedDate"][:10] for r in read_csv("purchaseOrders")}
order_of = {r["ShipmentId"]: r["OrderId"] for r in read_csv("supplyShipmentLines")}
history, quiet = {}, {}
for s in supply:
    record = history.setdefault(s["SupplierId"], {"delivered": 0, "daysLate": 0, "lead": []})
    if s["DeliveryDate"] and s["DeliveryDate"][:10] <= day:
        record["delivered"] += 1
        arrived_on = date.fromisoformat(s["DeliveryDate"][:10])
        if s["DeliveryDate"] > s["RequestedDeliveryDate"]:
            record["daysLate"] += (arrived_on - date.fromisoformat(s["RequestedDeliveryDate"][:10])).days
        record["lead"].append((arrived_on - date.fromisoformat(placed[order_of[s["ID"]]])).days)
    elif not s["DeliveryDate"] and s["ETA"][:10] < day:
        quiet[s["SupplierId"]] = quiet.get(s["SupplierId"], 0) + 1
shown = {r["supplierId"]: r for r in reports["riskAdjusted"]["suppliers"]}
medians, wrong_delay = [], 0
for sid, record in history.items():
    ordered = sorted(record["lead"])
    total = ordered[(len(ordered) - 1) // 2] + ordered[len(ordered) // 2]
    median = (total + 1) // 2
    medians.append(median)
    # nearest whole day with halves up
    delay = (2 * record["daysLate"] + record["delivered"]) // (2 * record["delivered"])
    if shown[sid]["expectedDelayDays"] != delay or shown[sid]["medianOrderToDeliveryDays"] != median:
        wrong_delay += 1
add_plan_check("expected delay and order-to-delivery days per supplier", "%d suppliers, %d wrong" % (len(history), wrong_delay),
               wrong_delay == 0 and len(shown) == len(history))
arrival = (date.fromisoformat(day) + timedelta(days=min(medians))).isoformat()
want_quiet = {sid: n for sid, n in quiet.items() if n >= 5}

for mode in ("riskAdjusted", "promised"):
    reply = get_plan("actions?mode=%s&%s" % (mode, base))
    actions = reply["actions"]
    # decisions move actions to "hidden"; the plan checks look at both
    everything = actions + reply["hidden"]
    again = [a["id"] for a in get_plan("actions?mode=%s&%s" % (mode, base))["actions"]]
    ids = [a["id"] for a in actions]
    # severity then money, with write-offs held back until the last shortage is listed
    unordered = 0
    for write_offs in (False, True):
        group = [a for a in actions if (a["type"] == "WRITE_OFF_OR_SELL") == write_offs]
        unordered += sum(1 for a, b in zip(group, group[1:])
                         if b["severity"] < a["severity"]
                         or (b["severity"] == a["severity"] and b["moneyAtStake"] > a["moneyAtStake"]))
    first_write_off = next((i for i, a in enumerate(actions) if a["type"] == "WRITE_OFF_OR_SELL"), len(actions))
    outranked = sum(1 for a in actions[first_write_off:] if a["type"] in ("REORDER", "EXPEDITE"))
    needed = ("id", "title", "why", "evidence", "suggestedOwner", "dueDate", "links", "decision")
    incomplete = sum(1 for a in actions
                     if not all(a.get(k) for k in needed) or not a["id"].startswith(a["type"] + "-")
                     or not 1 <= a["severity"] <= 5
                     or (a["type"] == "EXPEDITE" and len(a["evidence"]["lines"]) > 3))
    add_plan_check(mode + ": actions complete, ranked, ids stable",
                   "%d actions, %d out of order, %d incomplete" % (len(actions), unordered, incomplete),
                   unordered == 0 and incomplete == 0 and len(set(ids)) == len(ids) and ids == again)
    add_plan_check(mode + ": no write-off above a shortage", "%d shortages below a write-off" % outranked, outranked == 0)

    lines = [line for a in everything if a["type"] == "EXPEDITE" for line in a["evidence"]["lines"]]
    empty = sum(1 for line in lines
                if not line["savedRevenue"] > 0 or not line.get("savedBaskets", 1) > 0
                or not (line["ask"] == "pull in" or "ask the supplier to ship" in line["ask"]))
    add_plan_check(mode + ": every EXPEDITE line saves money", "%d lines, %d without a saving" % (len(lines), empty), empty == 0)

    reorders = [a for a in everything if a["type"] == "REORDER"]
    wrong_arrival = sum(1 for a in reorders if a["evidence"]["earliestRealisticArrival"] != arrival)
    add_plan_check(mode + ": reorder arrival = asOf + shortest median lead",
                   "%s, %d of %d differ" % (arrival, wrong_arrival, len(reorders)), wrong_arrival == 0)

    # decide-by dates, worked out again from the csv files. A call to a supplier has none, and none is made up
    dated = undated = wrong_date = 0
    as_of_date = date.fromisoformat(day)
    for a in everything:
        want = None
        if a["type"] == "REORDER":
            want = date.fromisoformat(a["evidence"]["firstShortDate"]) - timedelta(days=min(medians))
        elif a["type"] == "EXPEDITE":
            want = date.fromisoformat(a["evidence"]["firstFixableShortDate"])
        elif a["type"] == "USE_FIRST":
            want = date.fromisoformat(lot_by_id[a["links"]["lotUids"][0]]["ExpirationDate"][:10]) - timedelta(days=days + EDGE)
        if want is None:
            undated += 1
            if a.get("decideBy") or a.get("decideByText"):
                wrong_date += 1
            continue
        dated += 1
        want = max(want, as_of_date)
        if a.get("decideBy") != want.isoformat() or not a.get("decideByText") or a["decideByText"] in a["explain"]["lines"]:
            wrong_date += 1
    add_plan_check(mode + ": decide-by dates match the csv files, none for sell off, write off or a call",
                   "%d dated, %d without, %d wrong" % (dated, undated, wrong_date), dated > 0 and wrong_date == 0)

    calls_list = [a for a in everything if a["type"] == "LATE_SHIPMENT"]
    calls = {a["links"]["supplierIds"][0]: a["evidence"]["shipmentsPastEta"] for a in calls_list}
    add_plan_check(mode + ": one supplier call per supplier with 5 or more past ETA", "%d suppliers" % len(calls),
                   calls == want_quiet)
    bad_call = 0
    for a in calls_list:
        supplier, evidence = a["links"]["supplierIds"][0], a["evidence"]
        want_shipments = sorted(s["ID"] for s in supply
                                if s["SupplierId"] == supplier and not s["DeliveryDate"] and s["ETA"][:10] < day)
        lost = evidence["revenueLostIfNeverArrive"]
        if (a["id"] != "LATE_SHIPMENT-" + supplier
                or sorted(x["shipmentId"] for x in evidence["shipments"]) != want_shipments
                or evidence["oldestDaysOverdue"] != max(x["daysOverdue"] for x in evidence["shipments"])
                or lost < 0 or a["moneyAtStake"] != lost or (lost == 0 and a["severity"] != 5)):
            bad_call += 1
    add_plan_check(mode + ": calls list the overdue shipments, stake = revenue lost", "%d wrong" % bad_call, bad_call == 0)

    by_id = {a["id"]: a for a in everything}
    mismatch = 0
    for item in reports[mode]["parts"]:
        reorder = by_id.get("REORDER-" + item["part"])
        surplus = by_id.get("WRITE_OFF_OR_SELL-" + item["part"])
        ordered_quantity = reorder["evidence"]["orderQuantity"] if reorder else 0
        unused = surplus["evidence"]["unusedQuantity"] if surplus else 0
        if ordered_quantity != item["gapIfPromised"] or unused != item["expireUnused"]:
            mismatch += 1
    add_plan_check(mode + ": REORDER and write-off match the part table", "%d parts differ" % mismatch, mismatch == 0)

    briefing = get_plan("briefing?mode=%s&%s" % (mode, base))
    group = {"REORDER": 1, "EXPEDITE": 1, "LATE_SHIPMENT": 2, "USE_FIRST": 3, "WRITE_OFF_OR_SELL": 4}
    ordered = sorted((a for a in actions if a["decision"]["state"] == "undecided"
                      and not (a["type"] == "LATE_SHIPMENT" and a["moneyAtStake"] <= 0)),
                     key=lambda a: (group[a["type"]], a["severity"], -a["moneyAtStake"], a["id"]))
    top = [a["id"] for a in ordered][:5]
    approved = sum(1 for a in actions if a["decision"]["state"] == "approved")
    figure = "{:,.2f}".format(reports[mode]["totals"]["revenueAtRisk"])
    add_plan_check(mode + ": briefing headlines, decisions and approved", "%d to decide, %d approved" % (len(top), approved),
                   len(briefing["headlines"]) == 3 and [a["id"] for a in briefing["needsDecision"]] == top
                   and briefing["approvedCount"] == approved and figure in briefing["text"]
                   and "Needs your decision" in briefing["text"] and "Approved, waiting for delivery" in briefing["text"])


def try_call(method, path, body=None):
    """the HTTP status and the answer of a call, whatever it answers"""
    request = urllib.request.Request(BASE + "/monday-rush/" + path, method=method, data=json.dumps(body).encode() if body is not None else None,
                                     headers={"Authorization": AUTH, "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=120) as answer:
            return answer.status, json.loads(answer.read().decode("utf-8"))
    except urllib.error.HTTPError as error:
        return error.code, json.loads(error.read().decode("utf-8"))


# issues, read back through SCO's own API (saved settings)
def wait_ready():
    """a settings change is worked in by a background job; the checks that follow need it done"""
    began = time.time()
    while call("/monday-rush/settings").get("state") == "recalculating" and time.time() - began < 600:
        time.sleep(0.25)


def post(path, body=None):
    request = urllib.request.Request(BASE + "/monday-rush/" + path, method="POST",
                                     data=json.dumps(body).encode() if body is not None else b"",
                                     headers={"Authorization": AUTH, "Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=60) as answer:
        reply = json.loads(answer.read().decode("utf-8"))
    if path == "settings":
        wait_ready()
    return reply


def open_issues():
    found, page = [], 0
    while True:
        batch = call("/api/SC/scdata/v1/issues?source=MondayRush&pageSize=1000&pageIndex=%d" % page)
        found += batch
        page += 1
        if len(batch) < 1000:
            return [i for i in found if i["status"] != "closed"]


def issue_of(action_id):
    return call("/api/SC/scdata/v1/issues/MR-" + action_id)


def open_key():
    return sorted((i["uid"], int(i["severity"]), i["status"]) for i in open_issues())


def listed(path, action_id, part="actions"):
    return [a for a in get_plan(path)[part] if a["id"] == action_id]


post("actions/sync")
second = post("actions/sync")
add_plan_check("a second sync changes nothing",
               "created %s, updated %s, closed %s" % (second["created"], second["updated"], second["closed"]),
               second["created"] == second["updated"] == second["closed"] == 0)

reply = get_plan("actions")
current = reply["actions"]
eligible = [a for state in ("approved", "undecided") for a in current
            if a["severity"] <= 3 and a["decision"]["state"] == state]
# at most 5 write-offs, approved then largest; the other types fill what is left of 25
write_offs = sorted((a for a in eligible if a["type"] == "WRITE_OFF_OR_SELL"),
                    key=lambda a: (a["decision"]["state"] != "approved", -a["moneyAtStake"], a["id"]))[:5]
wanted = write_offs + [a for a in eligible if a["type"] != "WRITE_OFF_OR_SELL"][:25 - len(write_offs)]
opened = open_issues()
add_plan_check("SCO issues = severity 1 to 3, at most 25",
               "%d open, %d expected (%d eligible)" % (len(opened), len(wanted), len(eligible)), len(opened) == len(wanted))
open_write_offs = sum(1 for i in opened if i.get("issueCategory") == "WRITE_OFF_OR_SELL")
add_plan_check("at most 5 write-off issues", "%d open" % open_write_offs, open_write_offs <= 5 and open_write_offs == len(write_offs))
total = len(current) + len(reply["hidden"])
add_plan_check("sync says what it left out and why", "%d left out of %d" % (len(second["leftOut"]), total),
               len(second["leftOut"]) == total - len(wanted) and all(x["reason"] for x in second["leftOut"]))
by_uid = {i["uid"]: i for i in opened}
wrong_issue = 0
for action in wanted:
    issue = by_uid.get("MR-" + action["id"])
    owner = "Owner: %s | Due: %s" % (action["suggestedOwner"], action["dueDate"])
    if (issue is None or issue["severity"] != 4 - action["severity"]
            or not action["title"].startswith(issue["description"].rstrip("."))
            or owner not in issue["issueData"] or "Links: " not in issue["issueData"]):
        wrong_issue += 1
add_plan_check("one issue per action id, with text and severity", "%d wrong (SCO severity = 4 - ours)" % wrong_issue, wrong_issue == 0)

# pick an undecided one and reset after, so real decisions are left alone
candidates = [a for a in wanted if a["decision"]["state"] == "undecided" and "snoozeEnded" not in a["decision"]
              and a["type"] != "WRITE_OFF_OR_SELL"]
if candidates:
    subject = sorted(candidates, key=lambda a: (a["type"] != "REORDER", a["rank"]))[0]
    sid = subject["id"]
    before = open_key()
    path = "actions/%s/decision" % sid
    try:
        post(path, {"decision": "approve", "note": "verify check"})
        brief = get_plan("briefing")
        add_plan_check("approve: issue in progress, listed as approved", sid,
                       issue_of(sid)["status"] == "workflow action triggered"
                       and sid in [a["id"] for a in brief["approved"]] and sid not in [a["id"] for a in brief["needsDecision"]])

        post(path, {"decision": "dismiss", "note": "verify dismiss note"})
        brief, issue = get_plan("briefing"), issue_of(sid)
        add_plan_check("dismiss: gone from list and briefing, issue closed", sid,
                       not listed("actions", sid) and len(listed("actions", sid, "hidden")) == 1
                       and subject["title"] not in brief["text"] and issue["status"] == "closed"
                       and "verify dismiss note" in issue["resolutionNote"])

        post(path, {"decision": "snooze", "note": "verify snooze", "days": 3})
        later = [(date.fromisoformat(day) + timedelta(days=n)).isoformat() for n in (2, 3)]
        on_date = listed("actions?asOf=" + later[1], sid)
        add_plan_check("snooze: hidden until its date, then undecided", "3 days from " + day,
                       not listed("actions", sid) and not listed("actions?asOf=" + later[0], sid)
                       and len(on_date) == 1 and on_date[0]["decision"]["state"] == "undecided")
    finally:
        post(path, {"decision": "reset"})
    add_plan_check("reset puts the issues back as they were", "open issues compared", open_key() == before)

    codes = []
    for where, choice in (("actions/REORDER-NOPE/decision", "approve"), (path, "maybe")):
        try:
            post(where, {"decision": choice})
            codes.append(200)
        except urllib.error.HTTPError as error:
            codes.append(error.code)
    add_plan_check("unknown action 404, unknown decision 400", "%s and %s" % tuple(codes), codes == [404, 400])

    # undo: the action waits again and its issue is back where it was
    status_first = issue_of(sid)["status"]
    newest = call("/monday-rush/decisions?limit=1")["decisions"]
    mark = newest[0]["entry"] if newest else 0
    try:
        post(path, {"decision": "approve", "note": "verify undo"})
        undone = post("decisions/undo", {"id": sid})
        brief = get_plan("briefing")
        add_plan_check("undo: approve then undo gives back the issue status and the waiting list", sid,
                       undone["undone"] and undone["message"].startswith("Undone: Approved") and issue_of(sid)["status"] == status_first
                       and sid in [a["id"] for a in brief["needsDecision"]] and sid not in [a["id"] for a in brief["approved"]]
                       and open_key() == before)

        post(path, {"decision": "dismiss", "note": "verify undo"})
        undone = post("decisions/undo", {"id": sid})
        add_plan_check("undo: dismiss then undo", sid,
                       undone["undone"] and undone["message"].startswith("Undone: Dismissed") and issue_of(sid)["status"] == status_first
                       and len(listed("actions", sid)) == 1 and not listed("actions", sid, "hidden") and open_key() == before)

        post(path, {"decision": "snooze", "note": "verify undo", "days": 3})
        hidden_now = len(listed("actions", sid, "hidden")) == 1
        undone = post("decisions/undo", {"id": sid})
        back = listed("actions", sid)
        add_plan_check("undo: snooze then undo clears the snooze date", sid,
                       hidden_now and undone["undone"] and undone["message"].startswith("Undone: Snoozed") and len(back) == 1
                       and back[0]["decision"]["state"] == "undecided" and "until" not in back[0]["decision"] and "snoozeEnded" not in back[0]["decision"]
                       and issue_of(sid)["status"] == status_first and open_key() == before)

        nothing = post("decisions/undo", {"id": sid})
        add_plan_check("undo twice: the second says there is nothing to undo", nothing["message"],
                       nothing["undone"] is False and nothing["message"] == "There is nothing to undo." and open_key() == before)

        # the log holds the three decisions above, newest first, all from the page and all undone
        entries = [e for e in call("/monday-rush/decisions")["decisions"] if e["entry"] > mark]
        times = [e["time"] for e in entries]
        add_plan_check("decision log: newest first, with channel and undone", " ".join(e["decision"] for e in entries),
                       [e["decision"] for e in entries] == ["snoozed", "dismissed", "approved"]
                       and all(e["channel"] == "page" and e["undone"] is True and e["actionId"] == sid and e["action"] == subject["title"] for e in entries)
                       and times == sorted(times, reverse=True))
        one = call("/monday-rush/decisions?limit=1")["decisions"]
        two = call("/monday-rush/decisions?limit=2")["decisions"]
        bad_limits = [try_call("GET", "decisions?limit=" + limit)[0] for limit in ("0", "201", "abc")]
        add_plan_check("decision log: the limit works and a bad one is refused", "1, 2, %s" % " ".join(map(str, bad_limits)),
                       len(one) == 1 and one[0]["entry"] == entries[0]["entry"] and len(two) == 2 and two[1]["entry"] == entries[1]["entry"]
                       and bad_limits == [400, 400, 400])
    finally:
        post(path, {"decision": "reset"})

    # an action that has left the plan cannot be undone, and nothing changes. A held lot takes its use-first action out of the plan
    leaving = next((a for a in current if a["type"] == "USE_FIRST" and a["decision"]["state"] == "undecided"), None)
    if leaving:
        leaving_lot = leaving["links"]["lotUids"][0]
        try:
            post("actions/%s/decision" % leaving["id"], {"decision": "approve", "note": "verify undo"})
            try_call("POST", "holds", {"lotId": leaving_lot, "reason": "verify undo"})
            gone = not listed("actions", leaving["id"]) and not listed("actions", leaving["id"], "hidden")
            key_held = open_key()
            code, refused = try_call("POST", "decisions/undo", {"id": leaving["id"]})
            newest = call("/monday-rush/decisions?limit=1")["decisions"][0]
            add_plan_check("undo: an action that left the plan is refused and nothing changes", "HTTP %d" % code,
                           gone and code == 404 and open_key() == key_held and newest["actionId"] == leaving["id"] and newest["undone"] is False)
        finally:
            try_call("DELETE", "holds/" + leaving_lot)
            post("actions/%s/decision" % leaving["id"], {"decision": "reset"})

# ---------------------------------------------------------------------------------------------
# timed sync, and a settings change reaching the issues on its own
def sql_rows(query):
    return call("/api/atelier/v1/SC/action/query", {"query": query})["result"]["content"]


tasks = sql_rows("SELECT COUNT(*) AS n FROM %SYS.Task WHERE Name = 'MondayRush action sync' AND StartDate <= CURRENT_DATE")[0]["n"]
add_plan_check("one sync task, already started", "%s found" % tasks, tasks == 1)
# decisions outlive a mode change, so this is safe with stored ones
had = call("/monday-rush/settings")["mode"]
other = "riskAdjusted" if had == "promised" else "promised"
before = open_key()
try:
    post("settings", {"mode": other})
    again = post("actions/sync")
    changed = again["created"] + again["updated"] + again["closed"]
    add_plan_check("a settings change syncs by itself", "mode to %s, then sync changed %d" % (other, changed), changed == 0)
finally:
    post("settings", {"mode": had})
add_plan_check("and the issues come back with the old setting", "open issues compared", open_key() == before)

# weather. runs in replay with a short storm, then puts the old mode back
series = read_csv("weather-replay", "data")


def expected_point(location, at):
    """The series point at or before a time, read straight from the file."""
    found = [p for p in series if p["locationId"] == location and p["time"] <= at]
    return found[-1] if found else None


def weather_issues(location):
    batch = call("/api/SC/scdata/v1/issues?source=MondayRush-weather&pageSize=1000")
    return [i for i in batch if i["status"] != "closed" and i["impactedObjectId"] == location]


def reading_count():
    return sql_rows("SELECT COUNT(*) AS n FROM SC_Data.WeatherReading")[0]["n"]


def shown(reply_):
    return [(r["locationId"], r["readingTime"], r["relativeHumidity"], r.get("temperature")) for r in reply_["readings"]]


was = call("/monday-rush/weather/latest")
items = len(sql_rows("SELECT Name FROM Ens_Config.Item WHERE Name IN ('MondayRush.WeatherService', "
                     "'MondayRush.WeatherSaver', 'MondayRush.HumidityAnalysis', 'SC.Core.BP.Service.SingleIssueBS') "
                     "AND Enabled = 1"))
add_plan_check("weather production items in place", "%d of 4 enabled" % items, items == 4)
try:
    # the checks below read the made-up series from the file, so replay plays that one here.
    # the recorded week has its own checks right after
    first = post("weather/mode", {"mode": "replay", "source": "synthetic"})
    add_plan_check("weather source can be switched to the made-up series", first.get("replaySource"), first.get("replaySource") == "synthetic")
    rows_before = reading_count()
    repeat = post("weather/poll")
    location = first["readings"][0]["locationId"]
    point = expected_point(location, first["replayTime"])
    add_plan_check("replay readings equal the file, same on a second poll",
                   "%s %s%% at %s" % (location, point["relativeHumidity"], point["time"]),
                   shown(first) == shown(repeat) and first["readings"][0]["relativeHumidity"] == int(point["relativeHumidity"])
                   and first["readings"][0]["readingTime"].replace("T", " ")[:19] == point["time"])
    add_plan_check("a repeat poll adds no rows", "%s rows" % rows_before, reading_count() == rows_before)

    as_of_text = call("/monday-rush/settings")["asOf"]
    replay_at = first["replayTime"]
    add_plan_check("replay time is 08:00 on asOf", replay_at, replay_at == as_of_text + " 08:00:00")
    week_start = (date.fromisoformat(as_of_text) - timedelta(days=7)).isoformat() + " 08:00:00"
    in_week = sum(1 for p in series if week_start <= p["time"] <= as_of_text + " 08:00:00")
    held = sql_rows("SELECT COUNT(*) AS n FROM SC_Data.WeatherReading WHERE source = 'replay-feed'")[0]["n"]
    add_plan_check("replay holds the week up to asOf and nothing else", "%d rows, %d in the file" % (held, in_week), held == in_week)

    facts = call("/monday-rush/health")["cubeFacts"]["MrWeatherCube"]
    add_plan_check("MrWeatherCube holds every reading", "%s facts, %s rows" % (facts, rows_before), facts == rows_before)
    latest_value = kpi("MR_HighHumidity", "location").get(location, {}).get("value")
    add_plan_check("MR_HighHumidity shows the latest reading", latest_value, latest_value == int(point["relativeHumidity"]))

    storm = post("weather/storm", {"locationId": location})
    one = weather_issues(location)
    add_plan_check("storm opens one issue for the location", "%d open" % len(one),
                   len(one) == 1 and one[0]["severity"] == 3 and storm["readings"][0]["issueOpen"])
    post("weather/poll")
    post("weather/poll")
    still = weather_issues(location)
    add_plan_check("two more polls, still the same single issue", "%d open" % len(still),
                   len(still) == 1 and still[0]["uid"] == one[0]["uid"])

    # the demo list again, worked out from the products file
    damp = {p["ID"] for p in read_csv("products") if p["Category"] in ("Candy", "Cookies", "Beverage", "Snacks")}
    during = get_plan("readiness")
    flagged = sum(1 for p in during["parts"] if p["humidityRisk"])
    today_stamp = during["asOf"] + " 00:00:00"
    stocked = len({l["ProductId"] for l in lot_by_id.values()
                   if l["LocationId"] == location and Decimal(l["Quantity"]) > 0 and l["ExpirationDate"] >= today_stamp
                   and l["ProductId"] in REFERENCE_NEED and l["ProductId"] in damp})
    add_plan_check("readiness flags the parts stored there", "%d flagged, %d expected" % (flagged, stocked), flagged == stocked)
    add_plan_check("briefing carries a humidity line", location, location in get_plan("briefing")["humidityLine"])

    # SCO picks the request up on its next pass; reset only after it has run
    analysis = {}
    for _ in range(30):
        analysis = call("/api/SC/scdata/v1/issues/" + one[0]["uid"]).get("latestAnalysis") or {}
        if analysis.get("status") in ("completed", "failed"):
            break
        time.sleep(5)
    add_plan_check("issue analysis completes with lots, baskets and owner", analysis.get("status"),
                   analysis.get("status") == "completed" and "unexpired damp-sensitive lots there" in analysis.get("impactAnalysis", "")
                   and "soonest expiry" in analysis.get("impactAnalysis", "") and "baskets" in analysis.get("impactAnalysis", "")
                   and analysis.get("recommendation", "").startswith("Warehouse lead") and analysis.get("severity") == 3)

    reset = post("weather/storm", {"reset": True})
    point = expected_point(location, reset["replayTime"])
    expected_open = 1 if int(point["relativeHumidity"]) >= 75 else 0
    left_open = len(weather_issues(location))
    add_plan_check("reset closes the issue when the reading is below 75",
                   "%s%%, %d open" % (point["relativeHumidity"], left_open), left_open == expected_open)
    after_flags = sum(1 for p in get_plan("readiness")["parts"] if p["humidityRisk"])
    add_plan_check("and the part flags follow", "%d flagged" % after_flags, (after_flags > 0) == (expected_open == 1))
finally:
    if was["baseMode"] == "live":
        post("weather/mode", {"mode": "live"})
    if was["stormLocation"]:
        post("weather/storm", {"locationId": was["stormLocation"]})

# the recorded week: one real week of hourly humidity (Open-Meteo archive), played as the week of
# Monday 2026-12-07 and repeated every week. Values to compare are read from the file with the same rule
recorded_rows = read_csv("recorded-week", "data/weather")
RECORDED_ANCHOR = datetime(2026, 12, 7)


def recorded_point(location, at):
    mine = sorted((r for r in recorded_rows if r["locationId"] == location), key=lambda r: r["time"])
    hours = int((datetime.strptime(at, "%Y-%m-%d %H:%M:%S") - RECORDED_ANCHOR).total_seconds() // 3600)
    return mine[hours % len(mine)]


last_change = {}


def post_slow(path, body):
    """A settings change answers at once and the cubes, issues and plan are redone in the background.
    This waits for that to finish, the way the page does, and keeps both times in last_change"""
    request = urllib.request.Request(BASE + "/monday-rush/" + path, method="POST", data=json.dumps(body).encode(),
                                     headers={"Authorization": AUTH, "Content-Type": "application/json"})
    began = time.time()
    with urllib.request.urlopen(request, timeout=600) as answer:
        reply = json.loads(answer.read().decode("utf-8"))
    last_change["answered"] = time.time() - began
    if path == "settings":
        while call("/monday-rush/settings").get("state") != "ready" and time.time() - began < 600:
            time.sleep(0.25)
    last_change["ready"] = time.time() - began
    return reply


saved_asof = call("/monday-rush/settings")["asOf"]
try:
    current = post("weather/mode", {"source": "recorded"})
    location = current["readings"][0]["locationId"]
    morning = recorded_point(location, current["replayTime"])
    print("  weather source in use: %s (%s)" % (current.get("replaySource"), current.get("attribution", "no credit line")))
    add_plan_check("replay plays the recorded week and says so", "%s, %s" % (current.get("replaySource"), "credit line shown" if current.get("attribution") else "no credit"),
                   current.get("replaySource") == "recorded" and "Open-Meteo.com" in current.get("attribution", "") and "CC BY 4.0" in current.get("attribution", ""))
    add_plan_check("recorded readings equal the file, shifted to asOf", "%s %s%% at %s" % (location, morning["relativeHumidity"], current["replayTime"]),
                   current["readings"][0]["relativeHumidity"] == int(morning["relativeHumidity"])
                   and current["readings"][0]["readingTime"].replace("T", " ")[:19] == current["replayTime"])
    window_start = (datetime.strptime(current["replayTime"], "%Y-%m-%d %H:%M:%S") - timedelta(days=7))
    wanted = [r for r in (recorded_point(location, (window_start + timedelta(hours=i)).strftime("%Y-%m-%d %H:%M:%S")) for i in range(7 * 24 + 1))]
    held_now = sql_rows("SELECT COUNT(*) AS n FROM SC_Data.WeatherReading WHERE source = 'replay-feed'")[0]["n"]
    add_plan_check("recorded replay holds the week up to asOf and nothing else", "%d rows, %d expected" % (held_now, len(wanted)), held_now == len(wanted))
    add_plan_check("the default asOf morning is calm in the recorded week", "%s%%" % morning["relativeHumidity"], int(morning["relativeHumidity"]) < 75 and not current["readings"][0]["issueOpen"])

    # a Tuesday at 08:00 is the recorded spike, through the whole path: adapter, cube, KPI, SCO issue
    post_slow("settings", {"asOf": "2026-12-08"})
    add_plan_check("a date change answers within %gs" % SETTINGS_LIMIT, "%.2fs" % last_change["answered"], last_change["answered"] < SETTINGS_LIMIT)
    add_plan_check("and the new figures are ready within %gs" % REFRESH_LIMIT, "%.1fs" % last_change["ready"], last_change["ready"] < REFRESH_LIMIT)
    # asked at once, with no waiting of our own, every figure is for the new date and equals a what-if for that date
    straight = call("/monday-rush/readiness")
    what_if = call("/monday-rush/readiness?asOf=2026-12-08")
    add_plan_check("a read right after the change is not stale", "%s, packable %s" % (straight["asOf"], straight["totals"]["buildableBaskets"]),
                   straight["asOf"] == "2026-12-08" and straight["totals"] == what_if["totals"]
                   and call("/monday-rush/kpis/summary")["asOf"] == "2026-12-08")
    spike = post("weather/poll")
    peak = recorded_point(location, spike["replayTime"])
    reading = spike["readings"][0]
    opened = weather_issues(location)
    add_plan_check("the recorded spike is read on Tuesday 2026-12-08", "%s%% (file %s%%), %s" % (reading["relativeHumidity"], peak["relativeHumidity"], reading["level"]),
                   reading["relativeHumidity"] == int(peak["relativeHumidity"]) and reading["level"] == "critical" and reading["source"] == "replay-feed")
    add_plan_check("and it opens one SCO issue for the warehouse", "%d open" % len(opened), len(opened) == 1 and reading["issueOpen"])
    peak_kpi = kpi("MR_HighHumidity", "location").get(location, {}).get("value")
    add_plan_check("MR_HighHumidity shows the recorded spike", peak_kpi, peak_kpi == int(peak["relativeHumidity"]))
finally:
    post_slow("settings", {"asOf": saved_asof})
    back = post("weather/poll")
    left = len(weather_issues(back["readings"][0]["locationId"]))
add_plan_check("back on the saved date the recorded morning closes the issue", "%d open" % left, left == 0)
# leave the source the way it was found
if was.get("replaySource") and was["replaySource"] != "recorded":
    post("weather/mode", {"source": was["replaySource"]})

# a planning call that is not in any cache (a day limit nobody asked for yet), the way the first call after a start would be
# the background warm-up that follows a settings change shares the slack lock: reading it waits until that is done,
# so it does not compete with the call timed below
call("/monday-rush/slack")
# one warm-up call for another day limit, so that only the cache is missing in the timed ones
for path in ("readiness?minDays=22", "actions?minDays=22"):
    call("/monday-rush/" + path)
cold_times = []
for path in ("readiness?minDays=23", "actions?minDays=23"):
    began = time.time()
    call("/monday-rush/" + path)
    cold_times.append(time.time() - began)
add_plan_check("a first planning call, in no cache, answers within %gs" % COLD_LIMIT, "readiness %.1fs, actions %.1fs" % tuple(cold_times), max(cold_times) < COLD_LIMIT)

# delivery slack: the plan run again with one supplier's open deliveries pushed back
def slack_of(supplier, days_late):
    return call("/monday-rush/slack?supplier=%s&days=%d" % (supplier, days_late))


def totals_now():
    reply = get_plan("readiness")["totals"]
    return (reply["plannedBaskets"], reply["buildableBaskets"], reply["revenueAtRisk"])


plan_now = totals_now()
began = datetime.now()
everyone = call("/monday-rush/slack")
took = (datetime.now() - began).total_seconds()
again = call("/monday-rush/slack")
ids = [s["supplierId"] for s in everyone["suppliers"]]
add_plan_check("slack answers every supplier in time, then from the cache", "%d suppliers, %.1f s, then cached %s" % (len(ids), took, again.get("cached")),
               len(ids) == len(read_csv("suppliers")) and took < SLACK_LIMIT and again.get("cached") is True)
add_plan_check("slack starts from the plan on the page", "%s of %s" % (everyone["today"]["packable"], everyone["today"]["planned"]),
               (everyone["today"]["planned"], everyone["today"]["packable"]) == plan_now[:2] and Decimal(str(everyone["today"]["revenueAtRisk"])) == plan_now[2])
zero = [slack_of(s, 0) for s in ids]
add_plan_check("no extra delay changes nothing, for every supplier", "%d suppliers, change %s" % (len(zero), sorted({z["change"] for z in zero})),
               all(z["change"] == 0 and z["packable"] == plan_now[1] for z in zero))
curves = {s: [slack_of(s, d)["packable"] for d in (0, 1, 2, 3, 5, 7, 10, 14)] for s in ids}
add_plan_check("more delay never packs more baskets", "%d suppliers, 8 delays each" % len(curves),
               all(all(b <= a for a, b in zip(c, c[1:])) for c in curves.values()))
by_id = {s["supplierId"]: s for s in everyone["suppliers"]}
consistent = True
for s in ids:
    item = by_id[s]
    stays = slack_of(s, item["slackDays"])["change"] == 0
    breaks = item["slackAtLeast"] or slack_of(s, item["slackDays"] + 1)["change"] < 0
    consistent = consistent and stays and breaks and (item["zeroSlack"] == (item["slackDays"] == 0 and not item["slackAtLeast"]))
add_plan_check("each supplier's slack is the last day with no loss", "checked at slack and slack + 1", consistent)
add_plan_check("the weakest supplier has the least slack", "%s with %s days" % (everyone["weakest"], by_id[everyone["weakest"]]["slackDays"]),
               by_id[everyone["weakest"]]["slackDays"] == min(s["slackDays"] for s in everyone["suppliers"]))

# one case worked out by hand from the files: on the contest data at the default settings Harvest Hollow Nut Co.
# (SUP-0004) has 1 day of slack, 2 days late loses 127 baskets, and the first basket to fail is the
# Chocolate Deluxe Basket, which needs PART008. The files show SUP-0004 has open order lines for PART008
default_settings = (day, days, call("/monday-rush/settings")["mode"]) == ("2026-12-11", 21, "riskAdjusted")
if default_settings:
    case = slack_of("SUP-0004", 2)
    first = case["firstFailingBasket"]
    orders_of = {r["ID"]: r for r in read_csv("purchaseOrders")}
    supplies_008 = any(orders_of[l["OrderId"]]["SupplierId"] == "SUP-0004" and orders_of[l["OrderId"]]["Status"] in ("Open", "PartialShip", "FullShip")
                       for l in read_csv("purchaseOrderLines") if l["ProductId"] == "PART008")
    add_plan_check("hand-checked case: SUP-0004 is 2 days late", "%d baskets lost, slack %d, first to fail %s on %s" % (-case["change"], by_id["SUP-0004"]["slackDays"], first["limitingPart"], first["needDate"]),
                   case["change"] == -127 and case["packable"] == 7075 and by_id["SUP-0004"]["slackDays"] == 1
                   and first["limitingPart"] == "PART008" and supplies_008 and first["basket"] == "Chocolate Deluxe Basket")
else:
    print("  slack case worked out for the default settings, not run at %s, %s days, %s" % (day, days, default_settings))
bad_supplier = 0
try:
    call("/monday-rush/slack?supplier=SUP-9999&days=1")
except urllib.error.HTTPError as error:
    bad_supplier = error.code
bad_days = 0
try:
    call("/monday-rush/slack?supplier=SUP-0004&days=15")
except urllib.error.HTTPError as error:
    bad_days = error.code
add_plan_check("slack refuses an unknown supplier and too many days", "HTTP %d and %d" % (bad_supplier, bad_days), (bad_supplier, bad_days) == (404, 400))


# quality holds. A hold takes a lot out of the plan only; the checks put holds on, compare, and
# take every hold off again in the finally
def hold_call(method, path, body=None):
    request = urllib.request.Request(BASE + "/monday-rush/" + path, method=method, data=json.dumps(body).encode() if body is not None else None,
                                     headers={"Authorization": AUTH, "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=120) as answer:
            return answer.status, json.loads(answer.read().decode("utf-8"), parse_float=Decimal)
    except urllib.error.HTTPError as error:
        return error.code, json.loads(error.read().decode("utf-8"))


def plan_numbers():
    reply = get_plan("readiness")
    return (reply["totals"], [(b["productId"], b["planned"], b["buildable"]) for b in reply["baskets"]], len(get_plan("actions")["actions"]))


start_holds = call("/monday-rush/holds")["count"]
add_plan_check("no quality holds before the checks start", "%d on hold" % start_holds, start_holds == 0)
before_plan = plan_numbers()
before_next = call("/monday-rush/lots/next?item=PART008")
stock_008 = [l["id"] for l in lot_by_id.values() if l["ProductId"] == "PART008" and Decimal(l["Quantity"]) > 0 and l["ExpirationDate"] >= day + " 00:00:00"]
try:
    # holding the lot that comes next skips it
    first_lot = before_next["lot"]["uid"]
    code, placed = hold_call("POST", "holds", {"lotId": first_lot, "reason": "verify"})
    skipped_now = call("/monday-rush/lots/next?item=PART008")
    add_plan_check("next-lot skips the held lot and says so", "held %s, now %s" % (first_lot[:8], (skipped_now["lot"] or {}).get("uid", "none")[:8]),
                   code == 200 and skipped_now["lot"]["uid"] != first_lot and any(s["uid"] == first_lot and s["reason"] == "held" for s in skipped_now["skipped"])
                   and "on quality hold" in skipped_now["why"])
    code, same = hold_call("POST", "holds", {"lotId": first_lot, "reason": "again"})
    add_plan_check("holding twice is the same hold", "alreadyHeld %s, count %d" % (same.get("alreadyHeld"), call("/monday-rush/holds")["count"]),
                   code == 200 and same["alreadyHeld"] is True and call("/monday-rush/holds")["count"] == 1 and same["reason"] == "verify")
    code, released = hold_call("DELETE", "holds/" + first_lot)
    back_next = call("/monday-rush/lots/next?item=PART008")
    add_plan_check("release gives the same next lot back", "%s then %s" % (first_lot[:8], back_next["lot"]["uid"][:8]), code == 200 and back_next["lot"]["uid"] == first_lot)

    # every PART008 lot in stock: the plan has to change
    for uid in stock_008:
        hold_call("POST", "holds", {"lotId": uid, "reason": "verify"})
    held_plan = plan_numbers()
    report = call("/monday-rush/holds")
    add_plan_check("holding the PART008 lots changes the plan", "%d lots, buildable %s to %s" % (len(stock_008), before_plan[0]["buildableBaskets"], held_plan[0]["buildableBaskets"]),
                   held_plan[0]["buildableBaskets"] < before_plan[0]["buildableBaskets"] and report["count"] == len(stock_008)
                   and report["impact"]["basketsChange"] == held_plan[0]["buildableBaskets"] - before_plan[0]["buildableBaskets"])
    nothing = call("/monday-rush/lots/next?item=PART008")
    add_plan_check("with all of them held next-lot has none and says why", "%s" % nothing.get("reason"), nothing["status"] == "noUsableLot" and nothing["reason"] in ("allOnHold", "expiredTooSoonOrOnHold"))
    code, gone = hold_call("DELETE", "holds")
    after_plan = plan_numbers()
    add_plan_check("release all restores the exact original numbers", "buildable %s, risk %s, %d actions" % (after_plan[0]["buildableBaskets"], after_plan[0]["revenueAtRisk"], after_plan[2]),
                   code == 200 and after_plan == before_plan and gone["count"] == len(stock_008))
    code_unknown, _ = hold_call("POST", "holds", {"lotId": "no-such-lot"})
    code_free, _ = hold_call("DELETE", "holds/" + first_lot)
    add_plan_check("an unknown lot is 404 and releasing a free lot is 404", "HTTP %d and %d" % (code_unknown, code_free), (code_unknown, code_free) == (404, 404))
finally:
    hold_call("DELETE", "holds")
left_holds = call("/monday-rush/holds")["count"]
add_plan_check("every hold is off again", "%d left" % left_holds, left_holds == 0)

# the why of every action, and "what changed". Mark as reviewed keeps one snapshot (the last ten stay)
actions_now = get_plan("actions")["actions"]
bad_why = [a["id"] for a in actions_now if not (a.get("explain") and a["explain"]["why"] and 1 <= len(a["explain"]["lines"]) <= 5
           and Decimal(str(a["explain"]["facts"]["moneyAtStake"])) == Decimal(str(a["moneyAtStake"])) and a["explain"]["facts"]["daysUntil"] == a["daysUntil"])]
add_plan_check("every action has a why with at most five lines whose numbers equal the action's", "%d actions, %d wrong %s" % (len(actions_now), len(bad_why), bad_why[:2]), actions_now and not bad_why)
totals_now = get_plan("readiness")["totals"]
code, marked = hold_call("POST", "reviewed", {})
add_plan_check("Mark as reviewed keeps the plan as it is", "packable %s, %s actions" % (marked.get("packable"), marked.get("actions")),
               code == 200 and marked["packable"] == totals_now["buildableBaskets"] and marked["actions"] == len(actions_now))
quiet = call("/monday-rush/changes")
add_plan_check("straight after, nothing has changed", "changed %s" % quiet.get("changed"), quiet["hasSnapshot"] and quiet["changed"] is False and quiet["packable"]["change"] == 0)
try:
    for uid in stock_008:
        code, placed = hold_call("POST", "holds", {"lotId": uid, "reason": "verify"})
    moved = call("/monday-rush/changes")
    now_plan = get_plan("readiness")["totals"]["buildableBaskets"]
    add_plan_check("a hold shows in what changed, with the baskets it cost", "%d hold added, packable %+d" % (len(moved["holdsAdded"]), moved["packable"]["change"]),
                   code == 200 and len(moved["holdsAdded"]) == len(stock_008) and moved["packable"]["change"] == now_plan - marked["packable"] and moved["packable"]["change"] < 0)
finally:
    hold_call("DELETE", "holds")
back = call("/monday-rush/changes")
add_plan_check("releasing it brings what changed back to nothing", "changed %s" % back.get("changed"), back["changed"] is False)

status = 0
try:
    call("/monday-rush/readiness?mode=guess")
except urllib.error.HTTPError as error:
    status = error.code
add_plan_check("an unknown mode is refused", "HTTP %d" % status, status == 400)
add_plan_check("every planning call under %g seconds" % PLAN_LIMIT, "slowest %.1f s" % slowest, slowest < PLAN_LIMIT)

print("\n== Basket readiness checks (asOf %s, minDays %d)" % (day, days))
print("%-58s %-62s %s" % ("Check", "Detail", "Result"))
for check in plan_checks:
    print("%-58s %-62s %s" % check)

print("\n== IRIS Analytics pivots and dashboard (asOf %s, minDays %d)" % (day, days))
bi_checks = []


def add_bi_check(name, detail, ok):
    bi_checks.append((name, detail, verdict(ok)))


def pivot_cells(name, product=""):
    query = "SELECT MondayRush.PivotCells('%s','%s') AS cells" % (name, product.replace("'", "''"))
    reply = call("/api/atelier/v1/SC/action/query", {"query": query})
    found = reply["result"]["content"][0]["cells"]
    return json.loads(found) if isinstance(found, str) else found


def pivot_rows(found):
    """Rows that hold anything, as name -> list of numbers."""
    return {r["label"]: [int(v) for v in r["values"]] for r in found.get("rows", []) if sum(r["values"])}


bi_names = {r["ID"]: r["Name"] for r in read_csv("products")}
bi_bom = {}
for line in read_csv("BOM"):
    if line["Is Alternate"] == "NO":
        bi_bom.setdefault(line["ProductId"], set()).add(line["ItemId"])
order_baskets = {}
for line in read_csv("salesOrderLines"):
    order_baskets.setdefault(line["OrderId"], set()).add(line["ProductId"])
bi_shipments = {s["ID"]: s for s in read_csv("salesShipments")}
bi_arrived = {}
for line in read_csv("salesShipmentLines"):
    when = bi_shipments[line["ShipmentId"]]["DeliveryDate"][:10]
    if when and when <= day:
        bi_arrived[line["OrderId"]] = max(when, bi_arrived.get(line["OrderId"], ""))


def late_by_basket(part=None):
    tally = {}
    for order in read_csv("salesOrders"):
        committed = order["CommittedDeliveryDate"][:10]
        if bi_arrived.get(order["ID"], "") > committed:
            slot = 0
        elif order["Status"] != "Closed" and committed < day:
            slot = 1
        else:
            continue
        baskets = order_baskets.get(order["ID"], set())
        if part and not any(part in bi_bom[b] for b in baskets):
            continue
        for basket in baskets:
            tally.setdefault(bi_names[basket], [0, 0])[slot] += 1
    return tally


bi_cutoff = (date.fromisoformat(day) + timedelta(days=days + EDGE)).isoformat() + " 00:00:00"
bi_expiring = {}
for lot in read_csv("productInventory"):
    if day + " 00:00:00" <= lot["ExpirationDate"] < bi_cutoff:
        bi_expiring[lot["ProductId"]] = bi_expiring.get(lot["ProductId"], 0) + int(Decimal(lot["Quantity"]))
bi_expiring = {product: held for product, held in bi_expiring.items() if held}

found = pivot_cells("Expiring stock by product and location")
add_bi_check("expiring stock pivot = CSV, product by location", "%d products with expiring stock" % len(bi_expiring),
             pivot_rows(found) == {bi_names[p]: [q] for p, q in bi_expiring.items()}
             and found["columns"] == ["totalQuantity/LOC-WARE-001"])

found = pivot_cells("Late orders by basket")
add_bi_check("late orders pivot = CSV, by basket and reason", "%d baskets" % len(pivot_rows(found)),
             pivot_rows(found) == late_by_basket() and found["columns"] == ["Count/DeliveredLate", "Count/OpenOverdue"])

# each late order once, by reason: the figure the Monday page and the KPI MR_LateSalesOrders show
late_total = {"DeliveredLate": 0, "OpenOverdue": 0}
for order in read_csv("salesOrders"):
    committed = order["CommittedDeliveryDate"][:10]
    if bi_arrived.get(order["ID"], "") > committed:
        late_total["DeliveredLate"] += 1
    elif order["Status"] != "Closed" and committed < day:
        late_total["OpenOverdue"] += 1
found = pivot_cells("Late sales orders")
add_bi_check("late sales orders pivot = CSV, each order once", "%d late orders" % sum(late_total.values()),
             pivot_rows(found) == {k: [v] for k, v in late_total.items() if v}
             and found["columns"] == ["Count"])

# SCO's columns are Early, OnTime, Late. late = arrived after the requested time
bi_suppliers = {r["ID"]: r["Name"] for r in read_csv("suppliers")}
bi_tally = {name: [0, 0] for name in bi_suppliers.values()}
for shipment in read_csv("supplyShipments"):
    if shipment["DeliveryDate"]:
        pair = bi_tally[bi_suppliers[shipment["SupplierId"]]]
        pair[1] += 1
        if shipment["RequestedDeliveryDate"] and shipment["DeliveryDate"] > shipment["RequestedDeliveryDate"]:
            pair[0] += 1
found = pivot_cells("Supplier lateness by supplier")
by_name = pivot_rows(found)
agree_count = sum(1 for name, (late_count, total) in bi_tally.items()
                  if name in by_name and by_name[name][2] == late_count and sum(by_name[name]) == total)
add_bi_check("supplier pivot: late and delivered = CSV", "%d of %d suppliers agree" % (agree_count, len(bi_tally)),
             agree_count == len(bi_tally) and found["columns"] == ["Count/Early", "Count/OnTime", "Count/Late"])

santas = bi_names["PART008"]
add_bi_check("product filter reaches both product pivots", santas,
             pivot_rows(pivot_cells("Expiring stock by product and location", santas)) == {santas: [bi_expiring["PART008"]]}
             and pivot_rows(pivot_cells("Late orders by basket", santas)) == late_by_basket("PART008"))

# the pivots behind the dashboard's charts and tiles, against the CSV files
found = pivot_cells("Expiring stock by product")
add_bi_check("expiring stock by product pivot = CSV", "%d products" % len(bi_expiring),
             pivot_rows(found) == {bi_names[p]: [q] for p, q in bi_expiring.items()} and found["columns"] == ["totalQuantity"])

bi_revenue = {}
for line in read_csv("salesOrderLines"):
    bi_revenue[bi_names[line["ProductId"]]] = bi_revenue.get(bi_names[line["ProductId"]], Decimal(0)) + Decimal(line["Value"])
found = pivot_cells("Revenue by basket")
got_revenue = {r["label"]: Decimal(str(r["values"][0])).quantize(Decimal("0.01")) for r in found.get("rows", [])}
add_bi_check("revenue by basket pivot = CSV, sum of order lines", "%d baskets, $%s" % (len(bi_revenue), format(sum(bi_revenue.values()), ",.2f")),
             got_revenue == {name: value.quantize(Decimal("0.01")) for name, value in bi_revenue.items()})

found = pivot_cells("Late sales orders total")
add_bi_check("late sales orders total pivot = CSV", "%d late orders" % sum(late_total.values()),
             [int(r["values"][0]) for r in found.get("rows", [])] == [sum(late_total.values())])


def tile(name):
    found = pivot_cells(name)
    return float(found["rows"][0]["values"][0]) if found.get("rows") else None


def near(value, want):
    return value is not None and abs(value - want) < 0.001


stock_total = stock_expired = stock_expiring = Decimal(0)
for lot in read_csv("productInventory"):
    held = Decimal(lot["Quantity"])
    stock_total += held
    if lot["ExpirationDate"] and lot["ExpirationDate"] < day + " 00:00:00":
        stock_expired += held
    elif lot["ExpirationDate"] and lot["ExpirationDate"] < bi_cutoff:
        stock_expiring += held
want_tiles = {"Expired stock share": float(100 * stock_expired / stock_total),
              "Expiring stock share": float(100 * stock_expiring / stock_total),
              "Late sales orders share": 100.0 * sum(late_total.values()) / len(read_csv("salesOrders")),
              "Supplier on time share": 100.0 * (1 - sum(p[0] for p in bi_tally.values()) / sum(p[1] for p in bi_tally.values()))}
add_bi_check("KPI tile pivots = CSV: expired, expiring, late orders, on time",
             ", ".join("%.1f" % want_tiles[k] for k in want_tiles),
             all(near(tile(name), want) for name, want in want_tiles.items()))

# the recorded week is the default source: the tile shows the highest of the readings the file holds for the replay time
weather = post("weather/mode", {"source": "recorded"})
highest = max(float(recorded_point(r["locationId"], weather["replayTime"])["relativeHumidity"]) for r in weather["readings"])
add_bi_check("humidity tile pivot = recorded humidity at the replay time", "%s%% at %s" % (highest, weather["replayTime"]),
             near(tile("Highest humidity now"), highest))

widgets_found = sql_rows("SELECT MondayRush.DashboardWidgets() AS w")[0]["w"]
if isinstance(widgets_found, str):
    widgets_found = json.loads(widgets_found)
widgets = widgets_found.get("widgets", [])
want_widgets = ["TileExpired", "TileExpiring", "TileLate", "TileLateCount", "TileOnTime", "TileHumidity", "ExpiringChart", "ExpiringTable",
                "LateChart", "LateTable", "RevenueChart", "RevenueTable", "SupplierChart", "SupplierTable"]
want_kinds = {"ExpiringChart": "barChart", "LateChart": "columnChartStacked", "RevenueChart": "pieChart", "SupplierChart": "barChartStacked", "TileExpired": "speedometer"}
sources_answer = all("rows" in pivot_cells(w["dataSource"][len("MondayRush/"):-len(".pivot")]) for w in widgets)
add_bi_check("dashboard has its 6 tiles, 4 charts and 4 tables, each on a pivot that answers", "%d widgets" % len(widgets),
             [w["name"] for w in widgets] == want_widgets and all(w["title"] for w in widgets) and sources_answer
             and all({w["name"]: w["subtype"] for w in widgets}[k] == v for k, v in want_kinds.items()))


def fetch(path):
    request = urllib.request.Request(BASE + path, headers={"Authorization": AUTH})
    with urllib.request.urlopen(request, timeout=60) as reply:
        return reply.status, reply.read().decode("utf-8", "replace")


saved = call("/api/atelier/v1/SC/action/query",
             {"query": "SELECT fullName FROM %DeepSee_Dashboard.Definition WHERE fullName = 'MondayRush/Monday Rush.dashboard'"})
portal = fetch("/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=MondayRush/Monday%20Rush.dashboard")[0]
add_bi_check("dashboard saved, portal answers, page links to it", "HTTP %d" % portal,
             len(saved["result"]["content"]) == 1 and portal == 200
             and "DASHBOARD=MondayRush/Monday%20Rush.dashboard" in fetch("/monday-rush/")[1])

print("%-58s %-40s %s" % ("Check", "Detail", "Result"))
for check in bi_checks:
    print("%-58s %-40s %s" % check)

# The SQL views that Power BI reads (MondayRush.Bi*), against the app's own API and the CSV files
print("\n== SQL views for Power BI (asOf %s, minDays %d)" % (day, days))
view_checks = []


def add_view_check(name, detail, ok):
    view_checks.append((name, detail, verdict(ok)))


def number(value):
    return Decimal(str(value)) if value not in (None, "") else Decimal(0)


def near(left, right, tolerance):
    return abs(number(left) - number(right)) <= Decimal(tolerance)


VIEW_KEYS = {"BiSupplierSummary": "supplierId", "BiLateShipments": "shipmentId", "BiExpiringLots": "lotId",
             "BiLots": "lotId", "BiBasketReadiness": "productId", "BiOpenActions": "issueId"}
try:
    views = {name: sql_rows("SELECT * FROM MondayRush." + name) for name in VIEW_KEYS}
    add_view_check("six views answer SELECT over SQL", ", ".join("%d" % len(rows) for rows in views.values()) + " rows",
                   all(rows for name, rows in views.items() if name != "BiOpenActions"))
    add_view_check("each view has one row per key", "unique keys",
                   all(len({r[key] for r in views[name]}) == len(views[name]) for name, key in VIEW_KEYS.items()))

    performance = {s["supplierId"]: s for s in call("/monday-rush/suppliers/performance")["suppliers"]}
    readiness = call("/monday-rush/readiness")
    plan_suppliers = {s["supplierId"]: s for s in readiness["suppliers"]}
    by_supplier = {r["supplierId"]: r for r in views["BiSupplierSummary"]}
    same = set(by_supplier) == set(performance)
    for sid, api in performance.items():
        row = by_supplier.get(sid)
        if not row:
            same = False
            continue
        late = api["lateVsRequested"]
        same = same and row["delivered"] == api["delivered"] and row["deliveredLate"] == late["late"]             and near(row["lateSharePct"], late["pct"], "0.06") and near(row["onTimePct"], api["onTimeVsRequested"]["pct"], "0.06")             and near(row["avgDaysLate"], late["avgDaysLate"], "0.006")
    add_view_check("supplier view = /suppliers/performance", "%d suppliers: deliveries, late, late and on-time %%" % len(by_supplier), same)

    same = True
    for sid, plan in plan_suppliers.items():
        row = by_supplier.get(sid)
        same = same and row is not None and near(row["revenueAtRisk"], plan["revenueLostIfNeverArrive"], "0.01")             and near(row["medianLeadDays"], plan["medianOrderToDeliveryDays"], "0.01")             and near(row["expectedDelayDays"], plan["expectedDelayDays"], "0.01")
    add_view_check("supplier view = plan: revenue at risk, lead, delay", "%d suppliers" % len(plan_suppliers), same)

    late_rows = {}
    for r in views["BiLateShipments"]:
        if r["state"] == "delivered late":
            late_rows[r["supplierId"]] = late_rows.get(r["supplierId"], 0) + 1
    add_view_check("late shipments view lists each late delivery", "%d delivered late" % sum(late_rows.values()),
                   all(late_rows.get(sid, 0) == api["lateVsRequested"]["late"] for sid, api in performance.items())
                   and all(r["shipmentValue"] is not None and r["supplierId"] in performance for r in views["BiLateShipments"]))

    csv_lots = [lot for lot in read_csv("productInventory") if Decimal(lot["Quantity"]) > 0]
    states = {}
    for r in views["BiLots"]:
        states[r["status"]] = states.get(r["status"], 0) + 1
    expired = sum(1 for lot in csv_lots if lot["ExpirationDate"] < day + " 00:00:00")
    add_view_check("lots view = CSV: lots with stock, expired", "%d lots, %d expired" % (len(views["BiLots"]), states.get("expired", 0)),
                   len(views["BiLots"]) == len(csv_lots) and states.get("expired", 0) == expired
                   and states.get("expired", 0) + states.get("soon", 0) == len(views["BiExpiringLots"]))

    baskets = {b["productId"]: b for b in readiness["baskets"] if b["planned"]}
    rows = {r["productId"]: r for r in views["BiBasketReadiness"]}
    same = set(rows) == set(baskets)
    for pid, api in baskets.items():
        row = rows.get(pid)
        first = api["limitingParts"][0]["name"] if api["limitingParts"] else ""
        same = same and row is not None and near(row["planned"], api["planned"], "0.01") and near(row["buildable"], api["buildable"], "0.01")             and near(row["revenueAtRisk"], api["revenueAtRisk"], "0.01") and (row["firstShortfallPart"] or "") == first
    add_view_check("basket view = plan: planned, buildable, revenue, part", "%d baskets" % len(rows), same)

    listed = call("/monday-rush/actions")["actions"]
    position = {"MR-" + a["id"]: (n, a) for n, a in enumerate(listed, 1)}
    same = True
    for r in views["BiOpenActions"]:
        found = position.get(r["issueId"])
        same = same and found is not None and found[0] == int(r["actionRank"])             and near(r["revenueAtStake"], found[1]["moneyAtStake"], "0.01") and r["decision"] == found[1]["decision"]["state"]
    add_view_check("actions view = /actions: rank, revenue, decision", "%d open actions" % len(views["BiOpenActions"]), same)
except Exception as problem:
    add_view_check("SQL views for Power BI", str(problem)[:60], False)

print("%-58s %-52s %s" % ("Check", "Detail", "Result"))
for check in view_checks:
    print("%-58s %-52s %s" % check)

# The API description and the self-check page: the OpenAPI file must match what the app serves
print("\n== API description, API page and self-check")
api_checks = []


def add_api_check(name, detail, ok):
    api_checks.append((name, detail, verdict(ok)))


def fetch(path, auth=True):
    """(status, bytes) of a GET, without raising on 4xx"""
    headers = {"Authorization": AUTH} if auth else {}
    try:
        with urllib.request.urlopen(urllib.request.Request(BASE + path, headers=headers), timeout=60) as reply:
            return reply.status, reply.read()
    except urllib.error.HTTPError as problem:
        return problem.code, problem.read()


try:
    spec_text = open(os.environ["MR_OPENAPI"], encoding="utf-8").read()
    # the paths and methods of the file, with the prefix each one is served under
    from_file = set()
    path = prefix = None
    in_paths = False
    for line in spec_text.splitlines():
        if re.match(r"^\S", line):
            in_paths = line.startswith("paths:")
            continue
        found = re.match(r"^  (/\S*):$", line)
        if in_paths and found:
            path, prefix = found.group(1), "/monday-rush"
            continue
        if in_paths and path:
            server = re.match(r"^    - url: (\S+)$", line)
            if server:
                prefix = server.group(1)
            method = re.match(r"^    (get|post|put|delete|patch):$", line)
            if method:
                from_file.add("%s %s%s" % (method.group(1).upper(), prefix, path))
    routes = sql_rows("SELECT MondayRush.ApiRoutes() AS routes")[0]["routes"]
    # the query service already turns a JSON text into a list
    if isinstance(routes, str):
        routes = json.loads(routes)
    in_app = {re.sub(r":(\w+)", r"{\1}", r) for r in routes}
    missing = sorted(in_app - from_file)
    extra = sorted(from_file - in_app)
    add_api_check("openapi.yaml lists every route of the app, and no other", "%d in the file, %d in the app%s%s" % (
        len(from_file), len(in_app), (", missing " + ", ".join(missing)) if missing else "", (", not in the app " + ", ".join(extra)) if extra else ""),
        bool(in_app) and not missing and not extra)

    code, served = fetch("/monday-rush/openapi.yaml")
    add_api_check("the app serves the same openapi.yaml", "HTTP %d, %d bytes" % (code, len(served)),
                  code == 200 and served.replace(b"\r\n", b"\n") == spec_text.encode("utf-8").replace(b"\r\n", b"\n"))

    code, page = fetch("/monday-rush/api-docs")
    text = page.decode("utf-8", "replace")
    asset_replies = [fetch("/monday-rush/web/swagger-ui/swagger-ui-bundle.js"), fetch("/monday-rush/web/swagger-ui/swagger-ui.css"), fetch("/monday-rush/web/api-docs.js")]
    add_api_check("API page loads Swagger UI from the app, no outside address", "HTTP %d; bundle %d bytes" % (code, len(asset_replies[0][1])),
                  code == 200 and "swagger-ui-bundle.js" in text and not re.search(r"(src|href)=\"https?://", text)
                  and all(p[0] == 200 for p in asset_replies) and len(asset_replies[0][1]) > 1000000 and b"openapi.yaml" in asset_replies[2][1])

    # the examples in the file are real answers: the first supplier's sentence must have the app's shape
    call("/monday-rush/selfcheck.json")  # warm-up, the second call is the one timed
    report = call("/monday-rush/selfcheck.json")
    self_checks = report["checks"]
    add_api_check("selfcheck.json: 17 checks, all pass, in time", "%d checks, %s s" % (len(self_checks), report["seconds"]),
                  len(self_checks) == 17 and report["status"] == "pass" and report["failed"] == 0 and report["seconds"] < SELFCHECK_LIMIT
                  and all(c["detail"] for c in self_checks))
    code, selfpage = fetch("/monday-rush/selfcheck")
    add_api_check("selfcheck page is served and reads selfcheck.json", "HTTP %d" % code, code == 200 and b"selfcheck.js" in selfpage)
    code, home = fetch("/monday-rush/")
    add_api_check("main page footer links to API docs and self-check", "HTTP %d" % code,
                  code == 200 and b'href="api-docs"' in home and b'href="selfcheck"' in home and b'href="openapi.yaml"' in home)

    # lead_times: every supplier has a score from 0 to 100, and the late count agrees with the SQL view
    plan_now = call("/monday-rush/readiness")["suppliers"]
    by_id = {r["supplierId"]: r for r in sql_rows("SELECT supplierId, deliveredLate, reliabilityScore, p90DaysLate, explanation FROM MondayRush.BiSupplierSummary")}
    good = bool(plan_now)
    for sup in plan_now:
        row = by_id.get(sup["supplierId"])
        good = good and row is not None and sup["lateDeliveries"] == row["deliveredLate"] and sup["explanation"] == row["explanation"] \
            and (sup["reliability"] is None or 0 <= sup["reliability"] <= 100) and int(row["reliabilityScore"]) == int(sup["reliability"] or 0)
    add_api_check("lead_times: score 0 to 100 and sentence per supplier, same as the SQL view", "%d suppliers" % len(plan_now), good)
    call_actions = [a for a in call("/monday-rush/actions")["actions"] if a["type"] == "LATE_SHIPMENT"]
    add_api_check("call-supplier actions carry the lead_times sentence", "%d actions" % len(call_actions),
                  all("plan on" in a["why"] or "was on time" in a["why"] for a in call_actions))
except Exception as problem:
    add_api_check("API description and self-check", str(problem)[:60], False)

print("%-70s %-44s %s" % ("Check", "Detail", "Result"))
for check in api_checks:
    print("%-70s %-44s %s" % check)

# store orders: which open orders can still ship. The open lines are worked out again here from the csv files
order_checks = []


def add_order_check(name, detail, ok):
    order_checks.append((name, detail, verdict(ok)))


try:
    def whole_desk():
        """every row, a page of 500 at a time"""
        first_page = call("/monday-rush/orders?limit=500")
        for offset in range(500, first_page["matching"], 500):
            first_page["rows"] += call("/monday-rush/orders?limit=500&offset=%d" % offset)["rows"]
        return first_page

    desk = whole_desk()
    summary = desk["summary"]
    edge = 1 if summary["boundary"] == "tooSoon" else 0
    cutoff = (date.fromisoformat(day) + timedelta(days=int(days) + edge)).isoformat() + " 00:00:00"
    next_day = (date.fromisoformat(day) + timedelta(days=1)).isoformat() + " 00:00:00"
    order_by_id = {r["ID"]: r for r in read_csv("salesOrders")}
    shipped = {}
    for line in sales_shipment_lines:
        shipment = sales_shipments[line["ShipmentId"]]
        if shipment["ShipDate"] and shipment["ShipDate"] < next_day:
            shipped[line["OrderLineId"]] = shipped.get(line["OrderLineId"], 0) + int(Decimal(line["Quantity"]))
    open_lines = {}
    for line in read_csv("salesOrderLines"):
        left = int(Decimal(line["Quantity"])) - shipped.get(line["ID"], 0)
        placed = order_by_id[line["OrderId"]]["PlacedDate"]
        if left > 0 and placed < next_day:
            open_lines.setdefault(line["OrderId"], []).append((line["ProductId"], left, Decimal(line["Value"]) * left / Decimal(line["Quantity"])))
    want_baskets = sum(q for lines in open_lines.values() for _, q, _ in lines)
    verdicts = summary["verdicts"]
    total = sum(v["orders"] for v in verdicts.values())
    add_order_check("open orders: count and baskets, from the csv files", "%d orders, %d baskets" % (len(open_lines), want_baskets),
                    summary["orders"] == len(open_lines) == total == desk["matching"] and summary["baskets"] == want_baskets
                    and sum(v["baskets"] for v in verdicts.values()) == want_baskets)
    add_order_check("revenue per verdict adds up to the open revenue", "$%s" % summary["revenue"],
                    abs(sum(Decimal(str(v["revenue"])) for v in verdicts.values()) - Decimal(str(summary["revenue"]))) < Decimal("0.05")
                    and abs(Decimal(str(summary["revenue"])) - sum(v for lines in open_lines.values() for _, _, v in lines)) < Decimal("0.5"))
    rows = desk["rows"]
    ids = [r["orderId"] for r in rows]
    add_order_check("every row is one open order, once, with one verdict", "%d rows" % len(rows),
                    len(rows) == len(open_lines) and len(set(ids)) == len(ids) and set(ids) == set(open_lines)
                    and all(r["verdict"] in ("SHIPS_NOW", "SHIPS_WHEN", "BLOCKED") for r in rows))
    add_order_check("ship dates are never before the plan day", day,
                    all(r["shipDate"] is None or r["shipDate"] >= day for r in rows) and all((r["shipDate"] is None) == (r["verdict"] == "BLOCKED") for r in rows))
    add_order_check("SHIPS NOW never has a shortfall, BLOCKED always names a part", "%d now, %d blocked" % (verdicts["SHIPS_NOW"]["orders"], verdicts["BLOCKED"]["orders"]),
                    all(r["shortfall"] is None and r["limitingPart"] is None for r in rows if r["verdict"] == "SHIPS_NOW")
                    and all(r["limitingPart"] and r["shortfall"] and r["shortfall"] > 0 for r in rows if r["verdict"] == "BLOCKED")
                    and all(r["supplier"] for r in rows if r["verdict"] == "SHIPS_WHEN"))
    order = sorted(rows, key=lambda r: (r["promiseDate"], r["placedDate"], r["orderId"]))
    add_order_check("rows are in serving order: promise date, order date, id", "%s first" % rows[0]["promiseDate"], [r["orderId"] for r in order] == ids)
    csv_order = sorted(open_lines, key=lambda i: (order_by_id[i]["CommittedShipDate"][:10], order_by_id[i]["PlacedDate"][:10], i))
    add_order_check("the csv files give the same serving order", csv_order[0][:8], csv_order == ids)

    # one order by hand: the first one served meets all the stock, so it ships now when each part's usable stock covers it
    first = rows[0]
    usable = {}
    for lot in lot_by_id.values():
        if Decimal(lot["Quantity"]) > 0 and lot["ExpirationDate"] >= cutoff:
            usable[lot["ProductId"]] = usable.get(lot["ProductId"], 0) + int(Decimal(lot["Quantity"]))
    need = {}
    for product, left, _ in open_lines[csv_order[0]]:
        for part_id, each in bom[product].items():
            need[part_id] = need.get(part_id, 0) + left * each
    covered = all(usable.get(part_id, 0) >= amount for part_id, amount in need.items())
    one = call("/monday-rush/orders/" + csv_order[0])
    add_order_check("one order by hand: first in line, %s" % csv_order[0][:8], "%s, %d parts need %s" % (one["verdict"], len(need), "stock"),
                    one["orderId"] == csv_order[0] and first["orderId"] == csv_order[0] and (one["verdict"] == "SHIPS_NOW") == covered
                    and one["promiseDate"] == order_by_id[csv_order[0]]["CommittedShipDate"][:10] and one["customerId"] == order_by_id[csv_order[0]]["CustomerId"]
                    and one["quantity"] == sum(q for _, q, _ in open_lines[csv_order[0]]) and 1 <= len(one["evidence"]) <= 5)
    code, _ = fetch("/monday-rush/orders/no-such-order")
    add_order_check("an unknown order id is a clean 404", "HTTP %d" % code, code == 404)

    # the baskets that ship now are a part of what the plan can pack
    plan_report = call("/monday-rush/readiness")
    buildable = {b["productId"]: b["buildable"] for b in plan_report["baskets"]}
    by_product = summary["shipsNowByProduct"]
    add_order_check("reconciliation: ships now is within the packable baskets", "%d of %d" % (verdicts["SHIPS_NOW"]["baskets"], plan_report["totals"]["buildableBaskets"]),
                    verdicts["SHIPS_NOW"]["baskets"] <= plan_report["totals"]["buildableBaskets"]
                    and all(units <= buildable.get(product, 0) for product, units in by_product.items()) and sum(by_product.values()) == verdicts["SHIPS_NOW"]["baskets"])

    # a hold changes the desk, and releasing it gives back the exact summary
    before_verdicts = call("/monday-rush/orders?view=verdicts")["verdicts"]
    held_ids = [l["id"] for l in lot_by_id.values() if l["ProductId"] == "PART008" and Decimal(l["Quantity"]) > 0 and l["ExpirationDate"] >= day + " 00:00:00"]
    last_hold = {}
    try:
        for lot_id in held_ids:
            _, last_hold = hold_call("POST", "holds", {"lotId": lot_id, "reason": "verify orders"})
        held_desk = call("/monday-rush/orders?limit=1")["summary"]
        after_verdicts = call("/monday-rush/orders?view=verdicts")["verdicts"]
        moved = [i for i in after_verdicts if before_verdicts.get(i) != after_verdicts[i]]
        add_order_check("a hold changes the orders, and the answer says so", "%d orders moved" % len(moved),
                        len(moved) > 0 and held_desk != summary and "ordersChanged" in last_hold.get("impact", {}))
    finally:
        hold_call("DELETE", "holds")
    again = whole_desk()
    add_order_check("releasing the holds restores the exact summary and rows", "%d orders" % again["summary"]["orders"],
                    again["summary"] == summary and [(r["orderId"], r["verdict"], r["shipDate"]) for r in again["rows"]] == [(r["orderId"], r["verdict"], r["shipDate"]) for r in rows])
    page = call("/monday-rush/orders?verdict=SHIPS_NOW&limit=5&sort=-revenue")
    add_order_check("filter, sort and paging work", "%d of %d" % (len(page["rows"]), page["matching"]),
                    len(page["rows"]) == 5 and page["matching"] == verdicts["SHIPS_NOW"]["orders"]
                    and all(r["verdict"] == "SHIPS_NOW" for r in page["rows"]) and [r["revenue"] for r in page["rows"]] == sorted([r["revenue"] for r in page["rows"]], reverse=True))
except Exception as problem:
    add_order_check("store order desk", str(problem)[:60], False)

print("\n== Store orders: open orders from the csv files vs the order desk")
print("%-70s %-44s %s" % ("Check", "Detail", "Result"))
for check in order_checks:
    print("%-70s %-44s %s" % check)

# WhatsApp, through the stand-in: Sam types, the webhook answers, the issue changes
MOCK = os.environ["MR_MOCK_URL"]
wa_checks = []


def add_wa_check(name, detail, ok):
    wa_checks.append((name, detail, verdict(ok)))


def mock(path, body=None):
    data = json.dumps(body).encode() if body is not None else None
    request = urllib.request.Request(MOCK + path, data=data, headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=90) as answer:
        return json.loads(answer.read().decode("utf-8"))


def send_as_sam(text, sender=None, secret=None):
    body = {"text": text}
    if sender:
        body["from"] = sender
    if secret:
        body["secret"] = secret
    return mock("/api/reply", body)["webhook"]


def to_sam():
    return [m for m in mock("/api/messages") if m["direction"] == "toSam"]


# the answer comes from the production, a moment after the webhook has said 200
def wait_to_sam(count):
    for _ in range(40):
        got = to_sam()
        if len(got) >= count:
            break
        time.sleep(1)
    return got


def handshake(token):
    url = BASE + "/monday-rush-whatsapp/webhook?hub.mode=subscribe&hub.verify_token=%s&hub.challenge=4711" % token
    try:
        with urllib.request.urlopen(url, timeout=60) as answer:
            return "%d %s" % (answer.status, answer.read().decode())
    except urllib.error.HTTPError as error:
        return str(error.code)


def run_iris(commands):
    """runs ObjectScript lines in namespace SC in the container; the lines must set sc"""
    script = "kill sc\n" + commands + '\nwrite !,$select($data(sc):$select($system.Status.IsOK(sc):"MR-OK",1:"MR-FAIL"),1:"MR-FAIL"),!\nhalt\n'
    done = subprocess.run(["docker", "compose", "exec", "-T", "sco", "sh", "-c", "tr -d '\\r' | iris session iris -U SC"],
                          cwd=os.environ["MR_ROOT"], capture_output=True, timeout=300, input=script.encode())
    if b"MR-OK" not in done.stdout:
        raise SystemExit("an IRIS step failed: " + done.stdout.decode(errors="replace"))


wa_was = call("/monday-rush/whatsapp/status")["mode"]
wa_id = None
try:
    post("whatsapp/settings", {"mode": "mock"})
    mock("/api/clear", {})
    good, bad = handshake("mock-verify-token"), handshake("guess")
    add_wa_check("webhook handshake: challenge echoed, wrong token refused", "%s / %s" % (good, bad),
                 good == "200 4711" and bad == "403")

    code = send_as_sam("ACTIONS")
    answers = wait_to_sam(1)
    add_wa_check("ACTIONS gets a numbered list", "webhook %s" % code,
                 code == 200 and len(answers) == 1 and "\n1. " in answers[0]["text"])

    code = send_as_sam("APPROVE 1")
    answers = wait_to_sam(2)
    confirm = answers[1]["text"] if len(answers) >= 2 else ""
    found_id = re.search(r"SCO issue MR-(\S+) is now", confirm)
    wa_id = found_id.group(1) if found_id else None
    add_wa_check("APPROVE 1 is confirmed in the chat", str(wa_id),
                 code == 200 and confirm.startswith("Approved (1)") and wa_id is not None)
    state = issue_of(wa_id)["status"] if wa_id else "none"
    on_page = [a for a in get_plan("actions")["actions"] if a["id"] == wa_id and a["decision"]["state"] == "approved"]
    add_wa_check("and the decision is in SCO and on the page", state,
                 state == "workflow action triggered" and len(on_page) == 1)

    before = open_key()
    stranger = send_as_sam("DISMISS 2", sender="000000000002")
    forger = send_as_sam("DISMISS 2", secret="not-the-secret")
    time.sleep(3)
    add_wa_check("another number gets 200, a bad signature 403, nothing changes", "%s and %s" % (stranger, forger),
                 stranger == 200 and forger == 403 and open_key() == before and len(to_sam()) == 2)

    # a number read from an older list must not act on the newer one
    def last_tag(count):
        found = re.search(r"List (\d+)$", wait_to_sam(count)[-1]["text"])
        return found.group(1) if found else ""

    send_as_sam("ACTIONS")
    older = last_tag(3)
    send_as_sam("ACTIONS")
    newer = last_tag(4)
    send_as_sam("DISMISS 2 L" + older)
    answer = wait_to_sam(5)[-1]["text"]
    add_wa_check("an old list tag does nothing and brings the current list", "L%s against List %s" % (older, newer),
                 older != "" and newer != "" and older != newer and answer.startswith("The list changed")
                 and answer.endswith("List " + newer) and open_key() == before)

    # undo and the log from the phone. Start with an empty log, so nothing older can be taken back
    run_iris("do ##class(MondayRush.DecisionLog).Clear()\nset sc=1")

    def ask(text):
        seen = len(to_sam())
        send_as_sam(text)
        return wait_to_sam(seen + 1)[-1]["text"]

    help_text = ask("HELP")
    add_wa_check("HELP lists UNDO and LOG", "%d characters" % len(help_text), "UNDO:" in help_text and "LOG:" in help_text)
    key_before = open_key()
    ask("ACTIONS")
    approved_text = ask("APPROVE 1")
    found_id = re.search(r"SCO issue MR-(\S+) is now", approved_text)
    phone_id = found_id.group(1) if found_id else ""
    reverted = ask("UNDO")
    waiting = [a["id"] for a in get_plan("briefing")["needsDecision"]]
    add_wa_check("UNDO takes back a phone decision, in one line", reverted[:60],
                 phone_id != "" and approved_text.startswith("Approved (1)") and re.fullmatch(r"Undone: Approved \(1\) [^\n]+ is waiting again\.", reverted) is not None
                 and phone_id in waiting and open_key() == key_before)
    nothing = ask("UNDO")
    add_wa_check("UNDO with nothing to undo says so in one line", nothing, nothing == "There is nothing to undo.")
    page_pick = next(a for a in get_plan("actions")["actions"]
                     if a["decision"]["state"] == "undecided" and a["severity"] <= 3 and a["type"] != "WRITE_OFF_OR_SELL")
    key_page = open_key()
    post("actions/%s/decision" % page_pick["id"], {"decision": "approve", "note": "verify phone undo"})
    from_phone = ask("UNDO")
    add_wa_check("UNDO from the phone takes back a decision made on the page", from_phone[:60],
                 from_phone == "Undone: Approved %s is waiting again." % page_pick["title"] and open_key() == key_page)
    log_lines = ask("LOG").splitlines()
    logged = call("/monday-rush/decisions?limit=2")["decisions"]
    add_wa_check("LOG shows the last decisions, newest first, in a few lines", "%d lines" % len(log_lines),
                 log_lines[0].startswith("Last decisions") and len(log_lines) == 3 and page_pick["title"][:40] in log_lines[1]
                 and "(page)" in log_lines[1] and log_lines[1].endswith("undone") and "(phone)" in log_lines[2] and log_lines[2].endswith("undone"))
    add_wa_check("decision log: page and phone decisions in order, with their channel", " then ".join(e["channel"] for e in logged),
                 len(logged) == 2 and logged[0]["channel"] == "page" and logged[1]["channel"] == "phone" and logged[1].get("number") == 1
                 and all(e["undone"] is True for e in logged))
    leaving = next(a for a in get_plan("actions")["actions"] if a["type"] == "USE_FIRST" and a["decision"]["state"] == "undecided")
    leaving_lot = leaving["links"]["lotUids"][0]
    try:
        post("actions/%s/decision" % leaving["id"], {"decision": "approve", "note": "verify phone undo"})
        try_call("POST", "holds", {"lotId": leaving_lot, "reason": "verify phone undo"})
        key_held = open_key()
        gone = ask("UNDO")
        add_wa_check("UNDO of an action that left the plan says so and changes nothing", gone,
                     gone == "That action is no longer on the list." and open_key() == key_held)
    finally:
        try_call("DELETE", "holds/" + leaving_lot)
        post("actions/%s/decision" % leaving["id"], {"decision": "reset"})

    # buttons and lists. The stand-in shows them and sends the tap back as the API does
    run_iris("do ##class(MondayRush.DecisionLog).Clear()\nset sc=1")
    mock("/api/clear", {})

    def ask_message(text):
        seen = len(to_sam())
        send_as_sam(text)
        return wait_to_sam(seen + 1)[-1]

    def tap(message, choice):
        seen = len(to_sam())
        mock("/api/tap", {"id": message["id"], "choice": choice})
        return wait_to_sam(seen + 1)[-1]

    def send_raw(body):
        request = urllib.request.Request(MOCK + "/v23.0/000000000000000/messages", data=json.dumps(body).encode(),
                                         headers={"Content-Type": "application/json", "Authorization": "Bearer mock-access-token"})
        try:
            with urllib.request.urlopen(request, timeout=30) as answer:
                return answer.status, json.loads(answer.read().decode())
        except urllib.error.HTTPError as refused:
            return refused.code, json.loads(refused.read().decode())

    key_buttons = open_key()
    waiting_ids = [a["id"] for a in get_plan("briefing")["needsDecision"]]
    menu = ask_message("MENU")
    shown = menu.get("interactive") or {}
    rows = shown["sections"][0]["rows"] if shown.get("type") == "list" else []
    add_wa_check("MENU gives a list message with at most 5 rows, the top actions", "%d rows" % len(rows),
                 1 <= len(rows) <= 5 and [r["id"] for r in rows] == ["ACTION:" + i for i in waiting_ids[:len(rows)]]
                 and all(len(r["title"]) <= 24 and len(r["description"]) <= 72 for r in rows))
    pick_id = rows[0]["id"][len("ACTION:"):] if rows else ""
    card = tap(menu, rows[0]["id"]) if rows else {}
    card_buttons = (card.get("interactive") or {}).get("buttons", [])
    add_wa_check("choosing a row gives an action card with 3 buttons", " ".join(b["title"] for b in card_buttons),
                 [b["id"] for b in card_buttons] == ["APPROVE:" + pick_id, "SNOOZE:%s:1" % pick_id, "DISMISS:" + pick_id]
                 and "Why: " in card.get("text", "") and card.get("text", "").startswith(next((a["title"] for a in get_plan("actions")["actions"] if a["id"] == pick_id), "?")))
    try:
        mock("/api/tap", {"id": menu["id"], "choice": rows[1]["id"]})
        second = "accepted"
    except urllib.error.HTTPError as refused:
        second = str(refused.code)
    add_wa_check("a message with buttons takes one tap", second, second == "400")
    confirm = tap(card, "APPROVE:" + pick_id)
    found_id = re.search(r"SCO issue MR-(\S+) is now '([^']+)'", confirm.get("text", ""))
    on_page = [a for a in get_plan("actions")["actions"] if a["id"] == pick_id and a["decision"]["state"] == "approved"]
    entries = call("/monday-rush/decisions?limit=1")["decisions"]
    add_wa_check("APPROVE:<id> from a button is a phone decision, on the page and in the log", pick_id,
                 confirm.get("text", "").startswith("Approved: ") and found_id is not None and found_id.group(1) == pick_id
                 and found_id.group(2) == "workflow action triggered" and issue_of(pick_id)["status"] == "workflow action triggered"
                 and len(on_page) == 1 and entries[0]["actionId"] == pick_id and entries[0]["channel"] == "phone" and entries[0]["decision"] == "approved")
    after_buttons = (confirm.get("interactive") or {}).get("buttons", [])
    add_wa_check("the confirmation carries Undo and Next action buttons", " and ".join(b["title"] for b in after_buttons),
                 [(b["id"], b["title"]) for b in after_buttons] == [("UNDO", "Undo"), ("NEXT", "Next action")])
    undone = tap(confirm, "UNDO")
    back = [a for a in get_plan("actions")["actions"] if a["id"] == pick_id and a["decision"]["state"] == "undecided"]
    add_wa_check("UNDO from the button takes the decision back", undone.get("text", "")[:60],
                 re.fullmatch(r"Undone: Approved [^\n]+ is waiting again\.", undone.get("text", "")) is not None and len(back) == 1 and open_key() == key_buttons)
    typed = ask_message("approve " + pick_id)
    following = tap(typed, "NEXT")
    next_rows = ((following.get("interactive") or {}).get("sections") or [{"rows": []}])[0]["rows"]
    add_wa_check("NEXT sends the list again without the action just decided", "%d rows" % len(next_rows),
                 typed.get("text", "").startswith("Approved: ") and 1 <= len(next_rows) <= 5 and ("ACTION:" + pick_id) not in [r["id"] for r in next_rows])
    ask("UNDO")
    key_stale = open_key()
    stale = ask_message("APPROVE:NO-SUCH-ACTION")
    add_wa_check("an action id that is not on the list answers 'no longer on the list'", stale.get("text", ""),
                 stale.get("text") == "That action is no longer on the list." and open_key() == key_stale and "interactive" not in stale)
    mock("/api/clear", {})
    # a tapped list row and a tapped template button, as the API sends them
    menu_again = ask_message("MENU")
    listed = tap(menu_again, menu_again["interactive"]["sections"][0]["rows"][1]["id"])
    add_wa_check("a list_reply is understood: the chosen row opens its card", listed.get("text", "")[:40],
                 (listed.get("interactive") or {}).get("type") == "button" and len((listed["interactive"])["buttons"]) == 3)
    post("whatsapp/settings", {"template": "monday_briefing"})
    try:
        post("whatsapp/briefing", {})
        plain = [m for m in wait_to_sam(1) if m.get("template") == "monday_briefing"]
        add_wa_check("a pushed template has no button while the setting is empty", "%d template message(s)" % len(plain),
                     len(plain) == 1 and "interactive" not in plain[0])
        post("whatsapp/settings", {"templateButton": "Start"})
        post("whatsapp/briefing", {})
        templates = [m for m in wait_to_sam(2) if m.get("template") == "monday_briefing" and m.get("interactive")]
        started = tap(templates[0], "START") if templates else {}
        add_wa_check("a template quick reply START opens the list", "%d with a button" % len(templates),
                     len(templates) == 1 and templates[0]["interactive"]["payload"] == "START"
                     and (started.get("interactive") or {}).get("type") == "list" and started.get("text", "").startswith("Top actions at "))
    finally:
        post("whatsapp/settings", {"template": "", "templateButton": ""})
    limit_body = {"messaging_product": "whatsapp", "to": "000000000001", "type": "interactive",
                  "interactive": {"type": "button", "body": {"text": "four"}, "action": {"buttons": [
                      {"type": "reply", "reply": {"id": "B%d" % n, "title": "Button %d" % n}} for n in range(4)]}}}
    code, refused = send_raw(limit_body)
    add_wa_check("the stand-in refuses a message with 4 buttons, as the API does", "%s %s" % (code, (refused.get("error") or {}).get("code")),
                 code == 400 and (refused.get("error") or {}).get("code") == 131009 and "message" in refused["error"])
    other = []
    for change in ("title", "rows", "body"):
        body = json.loads(json.dumps(limit_body))
        if change == "title":
            body["interactive"]["action"]["buttons"] = [{"type": "reply", "reply": {"id": "A", "title": "x" * 21}}]
        elif change == "rows":
            body["interactive"] = {"type": "list", "body": {"text": "rows"}, "action": {"button": "Choose", "sections": [
                {"title": "all", "rows": [{"id": "R%d" % n, "title": "Row %d" % n} for n in range(11)]}]}}
        else:
            body["interactive"]["body"] = {"text": ""}
            body["interactive"]["action"]["buttons"] = body["interactive"]["action"]["buttons"][:1]
        other.append(send_raw(body)[0])
    ok_code, _ = send_raw({"messaging_product": "whatsapp", "to": "000000000001", "type": "interactive", "interactive": {
        "type": "button", "body": {"text": "three"}, "action": {"buttons": [
            {"type": "reply", "reply": {"id": "B%d" % n, "title": "x" * 20}} for n in range(3)]}}})
    add_wa_check("the stand-in refuses a long title, 11 rows and an empty body, and takes the limits", " ".join(str(c) for c in other) + " then %d" % ok_code,
                 other == [400, 400, 400] and ok_code == 200)

    # the test message of the page: the number is checked, a text and a card arrive, Meta's refusals come back in plain words
    def test_call(number):
        request = urllib.request.Request(BASE + "/monday-rush/whatsapp/test", method="POST", data=json.dumps({"number": number}).encode(),
                                         headers={"Authorization": AUTH, "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(request, timeout=60) as answer:
                return answer.status, json.loads(answer.read().decode("utf-8"))
        except urllib.error.HTTPError as refused:
            return refused.code, json.loads(refused.read().decode("utf-8"))
    sam_before = call("/monday-rush/whatsapp/status")["samNumber"]
    bad = [test_call(n) for n in ("+4915112345678", "004915112345678", "49 151", "1234567")]
    add_wa_check("the test message refuses a + or 00 start, spaces and a short number, each with a plain sentence", " ".join(str(code) for code, _ in bad),
                 [code for code, _ in bad] == [400] * 4 and "Remove the +" in bad[0][1]["error"] and "Remove the 00" in bad[1][1]["error"]
                 and "digits only" in bad[2][1]["error"] and "8 to 15" in bad[3][1]["error"])
    mock("/api/clear", {})
    code, sent = test_call("4915112345678")
    there = mock("/api/messages?number=4915112345678")
    card = [m for m in there if (m.get("interactive") or {}).get("type") == "button"]
    add_wa_check("the test message sends a text and a three-button card to that number and says so", "%s, %d messages" % (sent.get("standInUrl"), len(there)),
                 code == 200 and sent.get("sent") is True and sent.get("mode") == "mock" and sent.get("to") == "...5678"
                 and sent.get("standInUrl", "").endswith("/?number=4915112345678") and len(there) == 2
                 and [b["title"] for b in card[0]["interactive"]["buttons"]] == ["Approve", "Snooze 1 day", "Dismiss"]
                 and call("/monday-rush/whatsapp/status")["samNumber"] == sam_before)
    words = {131030: "not on the list", 131047: "24 hours", 131026: "could not deliver", 190: "expired", 131009: "parameter"}
    refused = {c: test_call("999000%d" % c)[1] for c in words}
    unknown = test_call("999000132000")[1]
    add_wa_check("the test message turns Meta's error codes into a reason and a fix", " ".join(str(c) for c in words),
                 all(refused[c].get("sent") is False and words[c] in refused[c].get("reason", "") and refused[c].get("fix") for c in words)
                 and "132000" in unknown.get("reason", "") and not any("999000" in r.get("reason", "") for r in refused.values()))
    mock("/api/clear", {})

    # the address of the stand-in phone can be set for a proxy: a path or an address, nothing else, and it is given back
    def stand_in_setting(value):
        request = urllib.request.Request(BASE + "/monday-rush/whatsapp/settings", method="POST", data=json.dumps({"standInUrl": value}).encode(),
                                         headers={"Authorization": AUTH, "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(request, timeout=60) as answer:
                return answer.status, json.loads(answer.read().decode("utf-8")).get("standInUrl")
        except urllib.error.HTTPError as refused:
            return refused.code, None
    path_set = stand_in_setting("/standin")
    refused_values = [stand_in_setting(v)[0] for v in ("javascript:alert(1)", "/a b", "//other.example.org/")]
    kept = call("/monday-rush/whatsapp/status")["standInUrl"]
    cleared = stand_in_setting("")
    add_wa_check("the stand-in address setting takes a path, refuses anything else and goes back to empty", "%s, refused %s, then %r" % (path_set[1], refused_values, cleared[1]),
                 path_set == (200, "/standin/") and refused_values == [400, 400, 400] and kept == "/standin/" and cleared == (200, ""))

    # decision requests, with short timers: a card for each new severity 1 action, a reminder after the first
    # wait, the deputy after the second. Sam decides one on the phone and one on the page before the reminder
    deputy = "000000000003"
    # an earlier check may have left a severity 1 action decided: start with all of them waiting
    for earlier in get_plan("actions")["actions"]:
        if earlier["severity"] == 1 and earlier["decision"]["state"] != "undecided":
            post("actions/%s/decision" % earlier["id"], {"decision": "reset"})
    one = [a["id"] for a in get_plan("actions")["actions"] if a["severity"] == 1 and a["decision"]["state"] == "undecided"]
    quick, on_page, silent = (one + ["", "", ""])[:3]
    mock("/api/clear", {})
    run_iris("set sc=##class(MondayRush.WhatsAppAlerts).ForgetSent()")
    post("whatsapp/settings", {"decisionRequests": True, "reminderSeconds": 12, "escalateSeconds": 24, "deputyNumber": deputy})
    try:
        started = post("whatsapp/alerts", {})
        cards = {}
        for _ in range(40):
            for m in to_sam():
                buttons = (m.get("interactive") or {}).get("buttons") or []
                if buttons and buttons[0]["id"].startswith("APPROVE:"):
                    cards[buttons[0]["id"][len("APPROVE:"):]] = m
            if all(i in cards for i in one) and one:
                break
            time.sleep(1)
        add_wa_check("a decision request sends the card to Sam for each new severity 1 action", "%d cards for %d actions" % (len(cards), len(one)),
                     len(one) >= 3 and set(cards) == set(one) and started.get("decisionRequests") == len(one))
        if len(one) >= 3 and quick in cards:
            tap(cards[quick], "APPROVE:" + quick)
            post("actions/%s/decision" % on_page, {"decision": "approve", "note": "verify decision request"})
        about_deputy = []
        for _ in range(70):
            about_deputy = [m for m in mock("/api/messages?number=" + deputy) if m["direction"] == "toSam"]
            if about_deputy:
                break
            time.sleep(1)
        # a late message for the other two would arrive at about the same time
        time.sleep(4)
        sam_texts = [m["text"] for m in to_sam() if not (m.get("interactive") or {}).get("buttons")]
        deputy_texts = [m["text"] for m in mock("/api/messages?number=" + deputy) if m["direction"] == "toSam"]

        def mentions(texts, action_id):
            return [t for t in texts if "APPROVE:" + action_id in t]

        add_wa_check("an action decided on the phone before the reminder gets no reminder and no deputy message", quick,
                     quick != "" and not mentions(sam_texts, quick) and not mentions(deputy_texts, quick) and issue_of(quick)["status"] == "workflow action triggered")
        add_wa_check("an action decided on the page while the request waits sends nothing more", on_page,
                     on_page != "" and not mentions(sam_texts, on_page) and not mentions(deputy_texts, on_page))
        reminders = [t for t in mentions(sam_texts, silent) if t.startswith("Reminder: ")]
        add_wa_check("an action nobody decides gets a reminder, then the deputy is asked on the second phone", "%d reminder, %d to the deputy" % (len(reminders), len(deputy_texts)),
                     silent != "" and len(reminders) == 1 and len(deputy_texts) == 1 and deputy_texts[0].startswith("Sam has not decided yet: ")
                     and "Reply APPROVE:%s, SNOOZE:%s:1 or DISMISS:%s." % (silent, silent, silent) in deputy_texts[0])
        send_as_sam("APPROVE:" + silent, sender=deputy)
        answered = []
        for _ in range(40):
            answered = [m for m in mock("/api/messages?number=" + deputy) if m["direction"] == "toSam"]
            if len(answered) >= 2:
                break
            time.sleep(1)
        by_deputy = [a for a in get_plan("actions")["actions"] if a["id"] == silent and a["decision"]["state"] == "approved"]
        add_wa_check("the deputy can decide from the second phone", "%d answers" % len(answered),
                     len(answered) >= 2 and answered[-1]["text"].startswith("Approved: ") and len(by_deputy) == 1)
    finally:
        post("whatsapp/settings", {"decisionRequests": False, "reminderSeconds": 0, "escalateSeconds": 0, "deputyNumber": ""})
        for action_id in one:
            post("actions/%s/decision" % action_id, {"decision": "reset"})

    # everything new goes out in rounds of five, then nothing. Start from an empty record and an empty chat,
    # so an earlier sync or an opened phone page cannot have sent these already
    run_iris("set sc=##class(MondayRush.WhatsAppAlerts).ForgetSent()")
    mock("/api/clear", {})
    rounds = 0
    while rounds < 10:
        sent = post("whatsapp/alerts", {})["sent"]
        rounds += 1
        if not sent:
            break
    again = post("whatsapp/alerts", {})["sent"]
    alerts = len([m for m in to_sam() if m["text"].startswith("Monday Rush alert")])
    add_wa_check("new severity 1 actions are alerted once", "%d messages, then %s" % (alerts, again),
                 alerts >= 1 and alerts == rounds - 1 and again == 0)

    # the order desk by chat: counts that match the page, one order explained, an unknown id answered kindly
    desk_now = call("/monday-rush/orders?limit=1")
    first_order = desk_now["summary"]
    base = len(to_sam())
    send_as_sam("ORDERS")
    counts = wait_to_sam(base + 1)[-1]["text"]
    want = "Ships now %d, ships later %d, blocked %d." % (first_order["verdicts"]["SHIPS_NOW"]["orders"], first_order["verdicts"]["SHIPS_WHEN"]["orders"], first_order["verdicts"]["BLOCKED"]["orders"])
    add_wa_check("ORDERS gives the counts of the page, in a few lines", "%d characters" % len(counts),
                 want in counts and len(counts) < 1000 and len(counts.splitlines()) <= 5)
    pick = call("/monday-rush/orders?verdict=SHIPS_WHEN&limit=1")["rows"][0]
    send_as_sam("ORDER " + pick["orderId"][:8])
    one_order = wait_to_sam(base + 2)[-1]["text"]
    add_wa_check("ORDER <id> says the verdict and the ship date", pick["orderId"][:8],
                 pick["orderId"][:8] in one_order and len(one_order) < 1000 and len(one_order.splitlines()) <= 3 and pick["supplier"] in one_order)
    send_as_sam("ORDER zzzzzz")
    unknown = wait_to_sam(base + 3)[-1]["text"]
    add_wa_check("ORDER with an unknown id is answered in one line", "%d characters" % len(unknown),
                 len(unknown.splitlines()) == 1 and "zzzzzz" in unknown and len(unknown) < 1000)

    # the demo reset empties the log. Last, because it puts the settings back to the defaults too
    logged_before = call("/monday-rush/decisions")["count"]
    run_iris("set sc=##class(MondayRush.Demo).Reset()")
    logged_after = call("/monday-rush/decisions")["count"]
    add_wa_check("the demo reset empties the decision log", "%d entries, then %d" % (logged_before, logged_after), logged_before > 0 and logged_after == 0)

    # Sam's Monday, the short fast version of scripts/sams-monday.sh: it has just been reset, plays on the
    # stand-in and puts everything back. The reset at its end is done here, the way the check above does it
    played = subprocess.run([sys.executable, "-I", os.path.join(os.environ["MR_ROOT"], "scripts", "sams-monday.py"), "--fast", "--check", "--no-reset"],
                            capture_output=True, timeout=300, env=dict(os.environ, MR_RESET=""))
    run_iris("set sc=##class(MondayRush.Demo).Reset()")
    verdict_line = (played.stdout.decode(errors="replace").strip().splitlines() or ["no output"])[-1]
    status_after = call("/monday-rush/whatsapp/status")
    add_wa_check("Sam's Monday plays through on the stand-in and leaves the stack as it was", verdict_line[:60],
                 played.returncode == 0 and verdict_line.startswith("SAMS MONDAY OK") and status_after["mode"] == "off"
                 and status_after["decisionRequests"] is False and status_after["reminderSeconds"] == 0 and status_after["escalateSeconds"] == 0
                 and status_after["deputyNumber"] == "" and status_after["template"] == "" and call("/monday-rush/decisions")["count"] == 0)

    # the adapter package on its own: a new namespace with only the adapter classes and the sample
    # production, one text out through its operation, one message in through its webhook, then removed
    started = time.time()
    sample = subprocess.run([os.environ["MR_BASH"], os.path.join(os.environ["MR_ROOT"], "scripts", "adapter-sample-check.sh")], capture_output=True, timeout=300)
    sample_line = (sample.stdout.decode(errors="replace").strip().splitlines() or ["no output"])[-1]
    add_wa_check("the adapter works alone in a new namespace, with the sample production", "%s, %d s" % (sample_line[:24], time.time() - started),
                 sample.returncode == 0 and sample_line == "ADAPTER SAMPLE OK")
except Exception as problem:
    add_wa_check("WhatsApp loop", str(problem), False)
finally:
    if wa_id:
        post("actions/%s/decision" % wa_id, {"decision": "reset"})
    post("whatsapp/settings", {"mode": wa_was})

print("\n== WhatsApp through the stand-in")
print("%-62s %-30s %s" % ("Check", "Detail", "Result"))
for check in wa_checks:
    print("%-62s %-30s %s" % check)

if failures:
    print("\nVERIFY FAILED: %d check(s)" % failures)
    sys.exit(1)
print("\nVERIFY PASSED: %d tables, health, %d cubes, %d parts, %d dashboard checks, %d readiness checks, %d analytics checks, %d Power BI view checks, %d API and self-check checks, %d store order checks, %d WhatsApp checks"
      % (len(expected), len(cubes), len(parts), len(checks), len(plan_checks), len(bi_checks), len(view_checks), len(api_checks), len(order_checks), len(wa_checks)))
PY

# the task must be back as it was found: active, with a next run time
sync_resume
sync_state_after=$(sync_state)
echo
echo "== Sync task after the checks"
echo "before: $sync_state_before"
echo "after:  $sync_state_after"
if grep -q 'found=1 suspended=0 paused=0 next=[0-9]' <<<"$sync_state_after" || { grep -q 'suspended=1' <<<"$sync_state_before" && grep -q 'suspended=1 paused=0' <<<"$sync_state_after"; }; then
    echo "The sync task is active again and has a next run time: PASS"
else
    echo "The sync task is not back as it was found: FAIL"
    echo "VERIFY FAILED: the sync task"
    status=1
fi

exit "$status"
