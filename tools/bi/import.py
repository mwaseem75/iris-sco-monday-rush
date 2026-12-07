"""Imports the committed report (dashboards/bi) into the running Superset, then asks for it back."""
import json
import os
import subprocess
import sys
import urllib.request
import zipfile
from pathlib import Path

EXPORT = Path("/app/monday/export")
BUNDLE = "/tmp/monday-rush-report.zip"
BASE = "http://localhost:8088"
USER, PASSWORD = os.environ["SCO_USER"], os.environ["SCO_PASSWORD"]


def call(path, body=None, token=None):
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    data = json.dumps(body).encode() if body else None
    with urllib.request.urlopen(urllib.request.Request(BASE + path, data=data, headers=headers), timeout=120) as reply:
        return json.load(reply)


with zipfile.ZipFile(BUNDLE, "w") as bundle:
    for path in sorted(EXPORT.rglob("*.yaml")):
        # the importer wants everything under one top folder
        bundle.write(path, "report/" + path.relative_to(EXPORT).as_posix())

done = subprocess.run(["superset", "import-dashboards", "-p", BUNDLE, "-u", USER])
if done.returncode:
    sys.exit("Import failed")

token = call("/api/v1/security/login", {"username": USER, "password": PASSWORD, "provider": "db"})["access_token"]
board = call("/api/v1/dashboard/monday-rush", token=token)["result"]
charts = call("/api/v1/dashboard/monday-rush/charts", token=token)["result"]
print("Imported '%s' with %d charts" % (board["dashboard_title"], len(charts)))
