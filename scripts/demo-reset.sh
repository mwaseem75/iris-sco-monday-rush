#!/usr/bin/env bash
# put a shared demo back to the default settings with no decisions. run it where the containers run
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

PYTHON=$(find_python)
iris_step "Demo reset" SC 'set sc=##class(MondayRush.Demo).Reset()' >/dev/null

# trust nothing: read the state back the way the page does
MR_BASE_URL="$BASE_URL" SCO_USER="$SCO_USER" SCO_PASSWORD="$SCO_PASSWORD" "$PYTHON" -I - <<'PY'
import base64
import json
import os
import sys
import urllib.request

auth = base64.b64encode((os.environ["SCO_USER"] + ":" + os.environ["SCO_PASSWORD"]).encode()).decode()


def get(path):
    request = urllib.request.Request(os.environ["MR_BASE_URL"] + "/monday-rush/" + path,
                                     headers={"Authorization": "Basic " + auth})
    with urllib.request.urlopen(request, timeout=120) as reply:
        return json.loads(reply.read().decode("utf-8"))


settings, actions, weather, holds = get("settings"), get("actions"), get("weather/latest"), get("holds")
changes = get("changes")
decided = sum(1 for a in actions["actions"] if a["decision"]["state"] != "undecided") + len(actions["hidden"])
problems = []
if (settings["asOf"], settings["minDays"], settings["mode"]) != ("2026-12-11", 21, "riskAdjusted"):
    problems.append("settings are %(asOf)s, %(minDays)s, %(mode)s" % settings)
if decided:
    problems.append("%d decisions are left" % decided)
if weather["mode"] != "replay" or weather["stormLocation"]:
    problems.append("weather mode is " + weather["mode"])
if holds["count"]:
    problems.append("%d lots are still on hold" % holds["count"])
if changes["hasSnapshot"]:
    problems.append("a reviewed snapshot is left")
if weather.get("replaySource") != "recorded":
    problems.append("replay plays the %s weather, not the recorded week" % weather.get("replaySource"))
if problems:
    sys.exit("DEMO RESET FAILED: " + "; ".join(problems))
print("Demo reset done: asOf %s, minDays %s, %s, recorded replay weather, %d actions, no decisions, no holds, no snapshots"
      % (settings["asOf"], settings["minDays"], settings["mode"], len(actions["actions"])))
PY
