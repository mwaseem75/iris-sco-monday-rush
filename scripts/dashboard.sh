#!/usr/bin/env bash
# loads dashboards/monday-rush.json into this stack's Workbench.
#   --force replaces tiles you added yourself
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

PYTHON=$(find_python)
force=0
if [ "${1:-}" = "--force" ]; then force=1; fi

# only our own container: another Workbench on the same port may point at a different SCO
id=$(compose --profile workbench ps -q --status running workbench 2>/dev/null | head -n 1)
port=""
if [ -n "$id" ]; then port=$(docker port "$id" 3000 | head -n 1 | sed 's/.*://' | tr -d '\r'); fi

"$PYTHON" -I - "$port" "$force" dashboards/monday-rush.json <<'PY'
import json
import sys
import time
import urllib.request

port, force, layout_file = sys.argv[1], sys.argv[2] == "1", sys.argv[3]


def skip(why):
    print("       Workbench dashboard SKIPPED: " + why)
    print("       The Monday page at /monday-rush/ shows the same numbers.")
    sys.exit(0)


if not port:
    skip("this stack has no running Workbench (install with --workbench to add it)")
base = "http://localhost:" + port
token = None


def call(path, body=None, method=None):
    request = urllib.request.Request(base + path, data=body, method=method)
    if token:
        request.add_header("Authorization", "Bearer " + token)
    if body is not None:
        request.add_header("Content-Type", "application/json")
    with urllib.request.urlopen(request, timeout=120) as answer:
        return json.loads(answer.read())


for _ in range(30):
    try:
        token = call("/config.json")["apiToken"]
        break
    except Exception:
        time.sleep(3)
if not token:
    skip("no answer from " + base)

try:
    others = [t for t in call("/api/dashboard/layout")["config"]["tiles"] if not t["id"].startswith("mr-")]
    if others and not force:
        skip("it already has %d tile(s) of your own; use scripts/dashboard.sh --force to replace them" % len(others))
    with open(layout_file, "rb") as source:
        call("/api/dashboard/layout", source.read(), "PUT")

    # a tile that saves can still have no data, so ask for each one
    tiles = call("/api/dashboard/layout")["config"]["tiles"]
    empty = []
    for tile in tiles:
        # a table tile reads rows from SCO's data API, not a KPI
        if tile.get("kind") == "table":
            print("       %s: table of %s" % (tile["title"], tile["selection"]["table"]))
            continue
        ask = {"source": "kpi", "kpi": tile["selection"]["kpi"]}
        if tile["selection"].get("expandDimension"):
            ask["expandDimension"] = tile["selection"]["expandDimension"]
        try:
            data = call("/api/dashboard/chart-data", json.dumps(ask).encode(), "POST")
            values = [v for s in data["series"] for v in s["data"]]
            print("       %s: %d value(s), first %s" % (tile["title"], len(values), values[0] if values else "-"))
            if not values:
                empty.append(tile["title"])
        except Exception:
            empty.append(tile["title"])
except SystemExit:
    raise
except Exception as error:
    skip("the Workbench refused a request: %s" % error)

if empty:
    print("       WARNING: no data for " + ", ".join(empty))
print("       Workbench dashboard loaded (%d tiles): %s/workbench?view=dashboard" % (len(tiles), base))
PY
