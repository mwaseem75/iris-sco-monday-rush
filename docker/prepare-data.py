"""Build step 1: fetch the 17 contest CSV files, check them, shape them for the SCO loader.

Standard library only. Reads the pinned commit from scripts/common.sh and the checksums from
scripts/dataset.sha256, so the shell installer and this build can not drift apart.
Writes to the folder given as the first argument:
  the 16 plain files, bom.csv (the loader wants that name, a header without spaces, 0/1),
  and counts.txt ("Table rows" lines) for the load check.
SCENARIO (environment) names a folder of data/scenarios whose rows are appended first.
"""
import hashlib
import os
import re
import sys
import urllib.request

OUT = sys.argv[1]
SCENARIO = os.environ.get("SCENARIO", "").strip()
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)

common = open(os.path.join(ROOT, "scripts", "common.sh"), encoding="utf-8").read()
commit = re.search(r"^DATASET_COMMIT=([0-9a-f]{40})$", common, re.M).group(1)
tables_block = re.search(r'^TABLES="(.*?)"', common, re.M | re.S).group(1)
tables = [pair.split(":") for pair in tables_block.split()]  # [csv name, SQL table]
base = "https://raw.githubusercontent.com/isc-chlangle/sc-developer-contest-setup/%s/dataset/" % commit

sums = {}
for line in open(os.path.join(ROOT, "scripts", "dataset.sha256"), encoding="utf-8"):
    parts = line.split()
    if len(parts) == 2:
        sums[parts[1]] = parts[0]

os.makedirs(OUT, exist_ok=True)
files = {}
for name, want in sorted(sums.items()):
    for attempt in range(3):
        try:
            with urllib.request.urlopen(base + name, timeout=120) as reply:
                body = reply.read()
            break
        except OSError as problem:
            if attempt == 2:
                sys.exit("Could not download %s: %s" % (base + name, problem))
    got = hashlib.sha256(body).hexdigest()
    if got != want:
        sys.exit("Checksum failed for %s: expected %s, got %s" % (name, want, got))
    files[name] = body

if SCENARIO:
    if not re.fullmatch(r"[A-Za-z0-9_-]+", SCENARIO):
        sys.exit("Bad scenario name " + SCENARIO)
    folder = os.path.join(ROOT, "data", "scenarios", SCENARIO)
    if not os.path.isdir(folder):
        sys.exit("No scenario folder data/scenarios/" + SCENARIO)
    for extra in sorted(os.listdir(folder)):
        if not extra.endswith(".csv"):
            continue
        if extra not in files:
            sys.exit(extra + " matches no contest table")
        add = open(os.path.join(folder, extra), "rb").read()
        first = lambda data: data.split(b"\n", 1)[0].strip(b"\r")
        if first(files[extra]) != first(add):
            sys.exit(extra + " has a different header than the contest file")
        body = files[extra]
        if not body.endswith(b"\n"):
            body += b"\n"
        files[extra] = body + add.split(b"\n", 1)[1]


def data_rows(body):
    return sum(1 for line in body.decode("utf-8").splitlines()[1:] if line.strip())


counts = []
for name, table in tables:
    body = files[name + ".csv"]
    counts.append("%s %d" % (table, data_rows(body)))
    if name == "BOM":
        # same edit as the shell installer: header without spaces, 0/1 for NO/YES, lower case name
        lines = body.decode("utf-8").split("\n")
        lines[0] = lines[0].replace(" ", "")
        for i in range(1, len(lines)):
            cells = lines[i].split(",")
            if len(cells) > 6 and cells[6] in ("NO", "YES"):
                cells[6] = "0" if cells[6] == "NO" else "1"
                lines[i] = ",".join(cells)
        open(os.path.join(OUT, "bom.csv"), "w", encoding="utf-8", newline="").write("\n".join(lines))
    else:
        open(os.path.join(OUT, name + ".csv"), "wb").write(body)
open(os.path.join(OUT, "counts.txt"), "w", encoding="utf-8").write("\n".join(counts) + "\n")
print("%d files checked%s" % (len(files), ", scenario " + SCENARIO if SCENARIO else ""))
