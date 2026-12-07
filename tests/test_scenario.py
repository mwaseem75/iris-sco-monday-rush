"""The scenario loader: row counts of every table, no id used twice, nothing pointing at thin air.

    python -m unittest discover -s tests

Needs the contest files (data/dataset or DATASET_DIR). Uses PowerShell on Windows, bash elsewhere,
which is the loader the installer on that system runs. No containers needed.
"""
import csv
import filecmp
import importlib.util
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCENARIO = ROOT / "data" / "scenarios" / "frost-week"
CONTEST = Path(os.environ.get("DATASET_DIR") or ROOT / "data" / "dataset")
ADDED = {
    "suppliers": 1, "purchaseOrders": 12, "purchaseOrderLines": 17, "supplyShipments": 12,
    "supplyShipmentLines": 17, "productInventory": 9, "salesOrders": 8, "salesOrderLines": 13,
    "salesShipments": 6, "salesShipmentLines": 10,
}
TABLES = [
    "BOM", "carriers", "customers", "demandPlan", "inventoryThresholds", "locations", "productInventory",
    "products", "purchaseOrderLines", "purchaseOrders", "salesOrderLines", "salesOrders",
    "salesShipmentLines", "salesShipments", "suppliers", "supplyShipmentLines", "supplyShipments",
]


def rows(folder, name):
    with open(Path(folder) / (name + ".csv"), newline="", encoding="utf-8-sig") as handle:
        return list(csv.DictReader(handle))


def merge(target):
    if os.name == "nt":
        script = ". '%s'; Merge-Scenario 'frost-week' '%s' '%s'" % (ROOT / "scripts" / "common.ps1", CONTEST, target)
        command = ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", script]
    else:
        command = ["bash", "-c", '. scripts/common.sh; merge_scenario frost-week "$1" "$2"', "merge", str(CONTEST), str(target)]
    subprocess.run(command, cwd=ROOT, check=True)


class Generator(unittest.TestCase):
    def test_committed_files_are_what_the_generator_writes(self):
        spec = importlib.util.spec_from_file_location("generator", ROOT / "scripts" / "make-scenario-dataset.py")
        generator = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(generator)
        with tempfile.TemporaryDirectory() as folder:
            generator.write(folder)
            for name in ADDED:
                self.assertTrue(filecmp.cmp(Path(folder) / (name + ".csv"), SCENARIO / (name + ".csv"), shallow=False), name)
        self.assertEqual(sorted(p.stem for p in SCENARIO.glob("*.csv")), sorted(ADDED))


@unittest.skipUnless((CONTEST / "suppliers.csv").exists(), "contest files not downloaded")
class Merged(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        cls.folder = Path(cls.temp.name) / "merged"
        merge(cls.folder)

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def test_row_count_of_every_table(self):
        for name in TABLES:
            self.assertEqual(len(rows(self.folder, name)), len(rows(CONTEST, name)) + ADDED.get(name, 0), name)

    def test_contest_rows_come_first_and_unchanged(self):
        for name in TABLES:
            before = (CONTEST / (name + ".csv")).read_bytes()
            self.assertTrue((self.folder / (name + ".csv")).read_bytes().startswith(before), name)

    def test_no_id_is_used_twice(self):
        for name in TABLES:
            all_rows = rows(self.folder, name)
            key = next(k for k in all_rows[0] if k.lower() in ("id", "bomid"))
            new = [r[key] for r in all_rows[len(rows(CONTEST, name)):]]
            old = {r[key] for r in rows(CONTEST, name)}
            self.assertEqual(len(new), len(set(new)), name)
            self.assertFalse(old & set(new), name)

    def test_references_resolve(self):
        def ids(name, column="ID"):
            return {r[column] for r in rows(self.folder, name)}

        links = [
            ("purchaseOrders", "SupplierId", ids("suppliers")), ("supplyShipments", "SupplierId", ids("suppliers")),
            ("suppliers", "PrimaryLocation", ids("locations")),
            ("purchaseOrderLines", "OrderId", ids("purchaseOrders")), ("purchaseOrderLines", "ProductId", ids("products")),
            ("supplyShipmentLines", "ShipmentId", ids("supplyShipments")),
            ("supplyShipmentLines", "OrderLineId", ids("purchaseOrderLines")),
            ("productInventory", "ProductId", ids("products")), ("productInventory", "LocationId", ids("locations")),
            ("salesOrders", "CustomerId", ids("customers")), ("salesOrders", "ShipTo", ids("locations")),
            ("salesOrderLines", "OrderId", ids("salesOrders")), ("salesOrderLines", "ProductId", ids("products")),
            ("salesShipmentLines", "ShipmentId", ids("salesShipments")),
            ("salesShipmentLines", "OrderLineId", ids("salesOrderLines")),
        ]
        for name, column, known in links:
            added = rows(SCENARIO, name)
            self.assertFalse({r[column] for r in added} - known, "%s.%s" % (name, column))


if __name__ == "__main__":
    unittest.main()
