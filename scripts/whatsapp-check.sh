#!/usr/bin/env bash
# the WhatsApp setup check as a readable list. Needs the stack running. It never shows a secret
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

PYTHON=$(find_python)
curl -sS -f -m 60 -u "$SCO_USER:$SCO_PASSWORD" "$BASE_URL/monday-rush/whatsapp/check" | "$PYTHON" -I -c '
import json
import sys

check = json.load(sys.stdin)
print("WhatsApp setup check, mode: %s" % check["mode"])
print(check["modeNote"])
print()
for item in check["checks"]:
    mark = "ok  " if item["ok"] else "TODO"
    only = " (live only)" if item["liveOnly"] else ""
    print("%s  %s%s" % (mark, item["name"], only))
    if item.get("detail"):
        print("      %s" % item["detail"])
    if item["fix"]:
        print("      fix: %s" % item["fix"])
print()
print(check["summary"])
'
