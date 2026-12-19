#!/usr/bin/env python3
"""Keeps the code snippets of docs/WHATSAPP_ADAPTER.md honest. Two modes:
  make <doc> <class file>   writes a class with one method for each snippet of "Sending from ObjectScript",
                            the text of the snippet as it stands in the guide
  check <stand-in address>  looks at what the stand-in received from running them"""
import json
import re
import sys
import urllib.request

NAMES = ["Text", "Buttons", "List", "Template"]


def make(doc, target):
    text = open(doc, encoding="utf-8").read()
    section = text.split("## Sending from ObjectScript", 1)[1].split("\n## ", 1)[0]
    blocks = re.findall(r"```objectscript\n(.*?)```", section, re.S)
    if len(blocks) != len(NAMES):
        sys.exit("expected %d snippets in the guide, found %d" % (len(NAMES), len(blocks)))
    lines = [
        "/// Written by scripts/adapter-snippets.py from docs/WHATSAPP_ADAPTER.md, only for the check",
        "Class Sample.WhatsApp.Snippets Extends Sample.WhatsApp.Sender",
        "{",
        "",
    ]
    for name, block in zip(NAMES, blocks):
        lines.append("Method %s() As %%Status" % name)
        lines.append("{")
        lines += ["    " + line if line.strip() else "" for line in block.rstrip().split("\n")]
        lines.append("    return sc")
        lines.append("}")
        lines.append("")
    lines += [
        "/// adds this class to the running production as an item, then runs the four methods from it",
        "ClassMethod Run() As %Status",
        "{",
        '    set production = ##class(Ens.Config.Production).%OpenId("Sample.WhatsApp.Production")',
        "    set item = ##class(Ens.Config.Item).%New()",
        '    set item.Name = "Sample.WhatsApp.Snippets", item.ClassName = "Sample.WhatsApp.Snippets"',
        "    set item.PoolSize = 0, item.Enabled = 1",
        "    do production.Items.Insert(item)",
        "    set sc = production.%Save()",
        "    if sc set sc = ##class(Ens.Director).UpdateProduction()",
        '    if sc set sc = ##class(Ens.Director).CreateBusinessService("Sample.WhatsApp.Snippets", .host)',
        "    if sc set sc = host.Text()",
        "    if sc set sc = host.Buttons()",
        "    if sc set sc = host.List()",
        "    if sc set sc = host.Template()",
        "    return sc",
        "}",
        "",
        "}",
    ]
    open(target, "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")


def check(mock):
    with urllib.request.urlopen(mock + "/api/messages?number=4915112345678", timeout=30) as reply:
        sent = [m for m in json.load(reply) if m["direction"] == "toSam"]
    problems = []

    def find(test):
        return next((m for m in sent if test(m)), None)

    plain = find(lambda m: m["text"] == "Hello" and not m.get("interactive"))
    print("  text: " + ("arrived" if plain else "MISSING"))
    if not plain:
        problems.append("text")

    card = find(lambda m: (m.get("interactive") or {}).get("type") == "button")
    buttons = [b["id"] for b in card["interactive"]["buttons"]] if card else []
    print("  buttons: " + (", ".join(buttons) if card else "MISSING"))
    if buttons != ["APPROVE:ORD-1", "DISMISS:ORD-1"]:
        problems.append("buttons")

    menu = find(lambda m: (m.get("interactive") or {}).get("type") == "list")
    rows = [r["id"] for s in menu["interactive"]["sections"] for r in s["rows"]] if menu else []
    print("  list: " + (", ".join(rows) if menu else "MISSING"))
    if rows != ["ORDER:1"]:
        problems.append("list")

    template = find(lambda m: m.get("template") == "daily_briefing")
    payload = template["interactive"]["payload"] if template and template.get("interactive") else None
    print("  template: " + ("daily_briefing, button payload %s" % payload if template else "MISSING"))
    if payload != "START":
        problems.append("template")

    if problems:
        sys.exit("the guide's snippets did not give the expected messages: " + ", ".join(problems))


if sys.argv[1] == "make":
    make(sys.argv[2], sys.argv[3])
else:
    check(sys.argv[2])
