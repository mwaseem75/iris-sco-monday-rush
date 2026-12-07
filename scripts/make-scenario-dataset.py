#!/usr/bin/env python3
"""Writes the made-up "frost-week" scenario in the contest CSV format.

The files hold extra rows only. The installer appends them to the contest tables.
Everything is synthetic. Run again and you get the same bytes.

    python scripts/make-scenario-dataset.py            # data/scenarios/frost-week
    python scripts/make-scenario-dataset.py some/dir   # somewhere else, to compare
"""
import random
import sys
import uuid
from datetime import date, timedelta
from pathlib import Path

SEED = 20261224
SUPPLIER = "SUP-0007"
WAREHOUSE = "LOC-WARE-001"
# the new supplier ships from a location the contest data already has
ORIGIN = "SUP-0004"

HEADERS = {
    "suppliers": "ID,Name,Type,Status,PrimaryLocation",
    "purchaseOrders": "ID,SupplierId,Status,PlacedDate,ShipTo,OrderValue,ValueCurrency,RequestShipDate,RequestedDeliveryDate",
    "purchaseOrderLines": "ID,OrderId,lineNumber,ProductId,Quantity,UoM,Status,Value,Currency",
    "supplyShipments": "ID,SupplierId,Status,CarrierID,OriginId,DestinationId,ShipDate,ETA,DeliveryDate,"
                       "RequestedDeliveryDate,CommittedDeliveryDate,TransportMode,LatestCoordinate",
    "supplyShipmentLines": "ID,ShipmentId,lineNumber,OrderLineId,OrderId,OrderLineNumber,ProductId,Quantity,UoM",
    "productInventory": "id,LocationId,ProductId,Quantity,UoM,ExpirationDate",
    "salesOrders": "ID,CustomerId,Status,Type,PlacedDate,ShipTo,OrderValue,ValueCurrency,RequestShipDate,"
                   "RequestedDeliveryDate,CommittedShipDate,CommittedDeliveryDate",
    "salesOrderLines": "ID,OrderId,lineNumber,ProductId,Quantity,UoM,Status,Value,Currency",
    "salesShipments": "ID,CustomerId,Status,CarrierID,OriginId,DestinationId,ShipDate,ETA,DeliveryDate,"
                      "RequestedDeliveryDate,CommittedDeliveryDate,TransportMode,LatestCoordinate",
    "salesShipmentLines": "ID,ShipmentId,lineNumber,OrderLineId,OrderId,OrderLineNumber,ProductId,Quantity,UoM",
}

# unit prices as they appear in the contest order lines, so averages stay put
PART_COST = {"PART001": 2.5, "PART002": 6.0, "PART004": 4.5, "PART006": 7.75, "PART008": 3.25}
BASKET_PRICE = {"PROD001": 39.99, "PROD002": 34.99, "PROD003": 59.99, "PROD004": 44.99,
                "PROD005": 49.99, "PROD006": 29.99, "PROD007": 89.99, "PROD008": 54.99}

# placed, requested, committed, shipped, ETA, delivered ("" = still on the road), parts
# Seven of the ten delivered ones miss the requested date, three make it.
PURCHASES = [
    ("2026-10-05", "2026-10-14", "2026-10-15", "2026-10-08", "2026-10-14", "2026-10-19", [("PART001", 240), ("PART004", 120)]),
    ("2026-10-12", "2026-10-22", "2026-10-22", "2026-10-16", "2026-10-22", "2026-10-22", [("PART002", 150)]),
    ("2026-10-19", "2026-10-29", "2026-10-31", "2026-10-24", "2026-10-30", "2026-11-04", [("PART008", 300)]),
    ("2026-10-26", "2026-11-05", "2026-11-06", "2026-10-30", "2026-11-05", "2026-11-09", [("PART006", 180), ("PART001", 100)]),
    ("2026-11-02", "2026-11-12", "2026-11-12", "2026-11-05", "2026-11-11", "2026-11-11", [("PART004", 200)]),
    ("2026-11-06", "2026-11-17", "2026-11-19", "2026-11-12", "2026-11-18", "2026-11-23", [("PART008", 420), ("PART002", 90)]),
    ("2026-11-11", "2026-11-23", "2026-11-23", "2026-11-18", "2026-11-23", "2026-11-27", [("PART001", 320)]),
    ("2026-11-16", "2026-11-27", "2026-11-30", "2026-11-22", "2026-11-28", "2026-12-03", [("PART004", 160), ("PART006", 80)]),
    ("2026-11-20", "2026-12-01", "2026-12-02", "2026-11-25", "2026-11-30", "2026-11-30", [("PART006", 140)]),
    ("2026-11-23", "2026-12-03", "2026-12-04", "2026-11-29", "2026-12-04", "2026-12-09", [("PART008", 260)]),
    # past its ETA and still not here: this is the one Sam should chase
    ("2026-11-25", "2026-12-05", "2026-12-07", "2026-12-01", "2026-12-08", "", [("PART008", 600), ("PART004", 250)]),
    ("2026-12-04", "2026-12-18", "2026-12-18", "2026-12-09", "2026-12-17", "", [("PART001", 200)]),
]

# lots with a purpose: (part, quantity, expiry). asOf is 11 Dec, 21 days later is 1 Jan.
LOTS = [
    ("PART001", 60, "2026-12-01 08:00:00"),   # expired
    ("PART001", 40, "2026-12-23 10:30:00"),   # inside 21 days
    ("PART001", 200, "2027-03-15 09:00:00"),  # good
    ("PART004", 45, "2026-12-04 07:15:00"),
    ("PART004", 25, "2026-12-18 14:00:00"),
    ("PART004", 40, "2027-01-01 07:30:00"),   # good, and a few hours ahead of the contest lot
    ("PART008", 90, "2026-12-08 11:45:00"),
    ("PART008", 60, "2026-12-28 16:20:00"),
    ("PART008", 150, "2027-02-12 12:00:00"),
]

# customer, placed, committed, delivered ("" = nothing shipped, so open and overdue), baskets
SALES = [
    ("CUST003", "2026-11-18", "2026-11-26", "2026-11-30", [("PROD001", 4), ("PROD004", 2)]),
    ("CUST007", "2026-11-20", "2026-11-28", "2026-12-02", [("PROD007", 3)]),
    ("CUST002", "2026-11-23", "2026-12-01", "2026-12-04", [("PROD002", 6), ("PROD006", 4)]),
    ("CUST009", "2026-11-25", "2026-12-02", "2026-12-07", [("PROD003", 2), ("PROD008", 2)]),
    ("CUST001", "2026-11-27", "2026-12-04", "2026-12-08", [("PROD005", 5)]),
    ("CUST006", "2026-11-28", "2026-12-06", "2026-12-10", [("PROD004", 3), ("PROD007", 1)]),
    ("CUST004", "2026-11-30", "2026-12-07", "", [("PROD001", 8)]),
    ("CUST008", "2026-12-01", "2026-12-09", "", [("PROD008", 4), ("PROD006", 6)]),
]


def plus(day, days):
    return (date.fromisoformat(day) + timedelta(days=days)).isoformat()


def nine(day):
    return day + " 09:00:00" if day else ""


def build(seed=SEED):
    """Returns {table name: [rows]}, every row a list of strings."""
    rng = random.Random(seed)

    def new_id():
        return str(uuid.UUID(int=rng.getrandbits(128), version=4))

    rows = {name: [] for name in HEADERS}
    rows["suppliers"].append([SUPPLIER, "Mistletoe Imports", "commodity", "Active", ORIGIN])

    for placed, requested, committed, shipped, eta, delivered, parts in PURCHASES:
        order, shipment = new_id(), new_id()
        carrier = rng.choice(["CAR001", "CAR002", "CAR003"])
        total = sum(PART_COST[part] * quantity for part, quantity in parts)
        # delivered orders are closed, the rest left the supplier and are on the way
        rows["purchaseOrders"].append([order, SUPPLIER, "Closed" if delivered else "FullShip", placed, WAREHOUSE,
                                       str(total), "USD", shipped, requested])
        rows["supplyShipments"].append([shipment, SUPPLIER, "Delivered" if delivered else "Shipped", carrier, ORIGIN,
                                        WAREHOUSE, nine(shipped), nine(eta), nine(delivered), nine(requested),
                                        nine(committed), "", ""])
        for index, (part, quantity) in enumerate(parts, 1):
            number = str(index * 10)
            line = order + "-" + number
            rows["purchaseOrderLines"].append([line, order, number, part, str(quantity), "Each", "Active",
                                               str(PART_COST[part] * quantity), "USD"])
            rows["supplyShipmentLines"].append([shipment + "-" + number, shipment, number, line, order, number, part,
                                                str(quantity), "Each"])

    for part, quantity, expires in LOTS:
        rows["productInventory"].append([new_id(), WAREHOUSE, part, str(quantity), "Each", expires])

    for customer, placed, committed, delivered, baskets in SALES:
        order = new_id()
        place = "LOC-CUST-%d" % int(customer[4:])
        ship_by = plus(committed, -2)
        requested = plus(committed, -1)
        value = sum(round(BASKET_PRICE[p] * q, 2) for p, q in baskets)
        rows["salesOrders"].append([order, customer, "Closed" if delivered else "Open", "Sales", placed, place,
                                    "%.2f" % value, "USD", ship_by, requested, ship_by, committed])
        shipment = new_id() if delivered else None
        if shipment:
            rows["salesShipments"].append([shipment, customer, "Delivered", rng.choice(["CAR001", "CAR002", "CAR003"]),
                                           WAREHOUSE, place, nine(ship_by), nine(committed), nine(delivered),
                                           nine(requested), nine(committed), "", ""])
        for index, (basket, quantity) in enumerate(baskets, 1):
            number = str(index * 10)
            line = order + "-" + number
            rows["salesOrderLines"].append([line, order, number, basket, str(quantity), "Each", "Active",
                                            "%.2f" % (BASKET_PRICE[basket] * quantity), "USD"])
            if shipment:
                rows["salesShipmentLines"].append([shipment + "-" + number, shipment, number, line, order, number,
                                                   basket, str(quantity), "Each"])
    return rows


def write(folder):
    folder = Path(folder)
    folder.mkdir(parents=True, exist_ok=True)
    counts = {}
    for name, rows in build().items():
        # CRLF like the contest files; none of our values holds a comma
        text = "".join(line + "\r\n" for line in [HEADERS[name]] + [",".join(row) for row in rows])
        (folder / (name + ".csv")).write_bytes(text.encode("ascii"))
        counts[name] = len(rows)
    return counts


if __name__ == "__main__":
    target = sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent / "data" / "scenarios" / "frost-week"
    for name, count in write(target).items():
        print("%-20s %3d rows" % (name, count))
    print("written to", target)
