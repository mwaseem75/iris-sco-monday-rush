#!/usr/bin/env python3
"""Rebuilds the screenshots in docs/img from the running app, in a headless Edge or Chrome.

    python scripts/screenshots.py            # all of them
    python scripts/screenshots.py orders tour # only these

It needs a running stack on the default data, the same browser as scripts/browser-check.py and
nothing else. Pillow is optional: with it the PNG files are reduced to a palette so each one stays
under 300 KB; without it the files are written as the browser made them and a long list is printed
if some are too big.

The script starts with scripts/demo-reset (default date, no holds, no decisions, no snapshots),
pauses the 10 minute sync task while it works, and ends with another demo-reset, so the stack is
left on the default data. Do not run it on a stack someone is using: it changes settings, holds
and the WhatsApp mode for a few minutes.

MR_BASE_URL, SCO_USER, SCO_PASSWORD, MR_BROWSER and WHATSAPP_MOCK_PORT work as in the other scripts.
"""
import base64
import importlib.util
import os
import subprocess
import sys
import time
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
OUT = os.path.join(ROOT, "docs", "img")
MOCK = "http://localhost:%s" % (os.environ.get("WHATSAPP_MOCK_PORT") or "8089")
MAX_BYTES = 300 * 1024

# the browser driver is the one scripts/browser-check.py uses
spec = importlib.util.spec_from_file_location("browser_check", os.path.join(HERE, "browser-check.py"))
bc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bc)
api = bc.api

try:
    from PIL import Image
except ImportError:
    Image = None


def demo_reset():
    script = os.path.join(HERE, "demo-reset")
    # on Windows a plain "bash" can be the WSL one, so use PowerShell there
    if os.name == "nt":
        command = ["powershell", "-ExecutionPolicy", "Bypass", "-File", script + ".ps1"]
    else:
        command = ["bash", script + ".sh"]
    done = subprocess.run(command, cwd=ROOT, capture_output=True, text=True)
    if done.returncode != 0:
        raise SystemExit("demo-reset failed:\n" + done.stdout + done.stderr)


def mock(path, body=None):
    import json
    data = json.dumps(body).encode() if body is not None else None
    request = urllib.request.Request(MOCK + path, data=data, headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=60) as reply:
        return json.loads(reply.read().decode())


class Shooter:
    def __init__(self):
        self.b = bc.Browser()
        self.size(1440, 900)

    def size(self, width, height, mobile=False):
        self.b.send("Emulation.setDeviceMetricsOverride", width=width, height=height, deviceScaleFactor=1, mobile=mobile)

    def scheme(self, name):
        self.b.send("Emulation.setEmulatedMedia", media="", features=[{"name": "prefers-color-scheme", "value": name}])

    def open_ready(self, path="/monday-rush/"):
        self.b.open(path)
        self.b.wait("/refreshed/.test((document.querySelector('#refreshed') || {textContent: ''}).textContent)", 120)
        # the tables fill after the headline numbers
        self.b.wait("document.querySelectorAll('#orders tbody .order-row').length > 0", 60)
        self.b.wait("document.querySelectorAll('#todo > li').length > 0", 60)
        time.sleep(0.6)

    def save(self, name, clip=None, limit=MAX_BYTES):
        args = {"format": "png", "fromSurface": True}
        if clip:
            args["clip"] = dict(clip, scale=1)
            args["captureBeyondViewport"] = True
        data = base64.b64decode(self.b.send("Page.captureScreenshot", **args)["data"])
        path = os.path.join(OUT, name + ".png")
        with open(path, "wb") as handle:
            handle.write(data)
        shrink(path, limit)
        print("wrote docs/img/%s.png (%d KB)" % (name, os.path.getsize(path) // 1024))

    def region(self, name, selector, pad=5, height=None, top=0):
        """the box of one element, from its top edge, at most `height` pixels tall"""
        box = self.b.js("""(function (selector) {
            var el = document.querySelector(selector);
            if (!el) return null;
            el.scrollIntoView({block: 'start'});
            var r = el.getBoundingClientRect();
            return {x: Math.max(0, r.left + scrollX), y: r.top + scrollY, width: r.width, height: r.height};
        })(%s)""" % bc.json.dumps(selector))
        if not box:
            raise RuntimeError("no element for " + selector)
        time.sleep(0.3)
        x = max(0, box["x"] - pad)
        y = max(0, box["y"] - pad + top)
        h = min(box["height"] + 2 * pad - top, height) if height else box["height"] + 2 * pad - top
        self.save(name, {"x": x, "y": y, "width": min(1440 - x, box["width"] + 2 * pad), "height": h})

    def close(self):
        self.b.close()


def shrink(path, limit=MAX_BYTES):
    """a palette PNG is a third of the size and looks the same for a flat interface"""
    if Image is None or os.path.getsize(path) <= limit:
        return
    picture = Image.open(path).convert("RGB")
    picture.quantize(colors=128, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE).save(path, optimize=True)


# ---- one function per picture ------------------------------------------------------------------

def top(s):
    s.open_ready()
    s.b.js("window.scrollTo(0, 0)")
    time.sleep(0.3)
    s.save("monday-top", {"x": 0, "y": 0, "width": 1440, "height": 900})


def dark(s):
    s.scheme("dark")
    s.open_ready()
    s.b.js("window.scrollTo(0, 0)")
    time.sleep(0.3)
    s.save("monday-dark", {"x": 0, "y": 0, "width": 1440, "height": 900})
    s.scheme("light")


def mobile(s):
    s.size(390, 844, mobile=True)
    s.open_ready()
    s.b.js("window.scrollTo(0, 0)")
    time.sleep(0.3)
    s.save("monday-mobile", {"x": 0, "y": 0, "width": 390, "height": 844})
    s.size(1440, 900)


def actions(s):
    s.open_ready()
    s.b.wait("document.querySelector('#todo details.evidence').open", 30)
    s.region("actions-why", "#decisions", height=860)


def decisions(s):
    """the decisions panel: one approval typed on the phone, a dismissal taken back and a snooze from the page. Reset at the end."""
    api("whatsapp/settings", {"mode": "mock"})
    mock("/api/clear", {})
    s.open_ready()
    mock("/api/reply", {"text": "ACTIONS"})
    time.sleep(3)
    mock("/api/reply", {"text": "APPROVE 1"})
    s.b.wait("document.querySelector('#approved-count').textContent === '(1)'", 30)
    order = api("actions")["decisionOrder"]
    api("actions/%s/decision" % order[1], {"decision": "dismiss"})
    api("actions/%s/decision" % order[2], {"decision": "snooze", "days": 3})
    api("decisions/undo", {"id": order[1]})
    s.open_ready()
    s.b.wait("document.querySelectorAll('#log li').length >= 4", 30)
    s.region("decisions-today", "#decisions", height=860)
    mock("/api/clear", {})
    api("whatsapp/settings", {"mode": "off"})
    demo_reset()


def suppliers(s):
    s.open_ready()
    s.region("suppliers", "#suppliers", height=860)


def slack(s):
    s.open_ready()
    s.b.wait("document.querySelectorAll('#slack tbody tr').length > 0", 90)
    s.region("delivery-slack", "#slack", height=860)


def orders(s):
    s.open_ready()
    s.region("monday-orders", "#orders", height=860)


def holds(s):
    """a lot on hold: the banner, the plan and the store orders it moved. Released again at the end."""
    api("holds", {"lotId": hold_lot(), "reason": "Failed inspection"})
    s.open_ready()
    s.b.wait("!document.querySelector('#hold-banner').hidden", 30)
    s.b.js("window.scrollTo(0, 0)")
    top_of_banner = s.b.js("document.querySelector('#hold-banner').getBoundingClientRect().top + scrollY")
    s.b.wait("/changed verdict/.test(document.querySelector('#orders-note').textContent)", 60)
    s.save("lots-hold", {"x": 0, "y": max(0, top_of_banner - 10), "width": 1440, "height": 900})
    api("holds", method="DELETE")


def hold_lot():
    """the lot the README tour holds: taking it out costs baskets and moves store orders"""
    answer = api("lots/next?item=PART008")
    for lot in [answer["lot"]] + answer["alternatives"]:
        if lot["uid"].startswith("df50ef52"):
            return lot["uid"]
    raise RuntimeError("lot df50ef52 is not offered for PART008; is the stack on the default data?")


def changes(s):
    api("reviewed", {})
    api("holds", {"lotId": hold_lot(), "reason": "Failed inspection"})
    s.open_ready()
    s.b.wait("document.querySelector('#changes') && document.querySelector('#changes').textContent.length > 40", 30)
    s.region("what-changed", "#changes", height=700)
    api("holds", method="DELETE")


def tour(s):
    s.open_ready()
    s.b.js("document.querySelector('#tour-start').click()")
    s.b.wait("document.querySelector('.tour-card')", 20)
    for _ in range(3):
        s.b.key("ArrowRight")
        time.sleep(0.5)
    time.sleep(0.8)
    # the window itself: a clip would lay the page out again and move the card out of sight
    s.save("tour-step")
    s.b.key("Escape")


def sheet(s):
    s.size(794, 1123)
    s.open_ready()
    s.b.js("window.print = function () {}")
    s.b.js("document.querySelector('#print-sheet-button').click()")
    s.b.send("Emulation.setEmulatedMedia", media="print")
    time.sleep(0.8)
    s.save("print-sheet", {"x": 0, "y": 0, "width": 794, "height": 1123})
    s.b.send("Emulation.setEmulatedMedia", media="")
    s.size(1440, 900)


def selfcheck(s):
    s.b.open("/monday-rush/selfcheck")
    s.b.wait("document.querySelectorAll('table tr, li').length > 10 && /passed/i.test(document.body.textContent)", 60)
    time.sleep(0.6)
    # the table is narrow, so take only its width and the whole of its height
    width, height = s.b.js("""(function () {
        var r = document.querySelector('table').getBoundingClientRect();
        return [r.right + 14, r.bottom + scrollY + 14];
    })()""")
    s.save("selfcheck", {"x": 0, "y": 0, "width": width, "height": height})


def swagger(s):
    s.b.open("/monday-rush/api-docs")
    s.b.wait("document.querySelectorAll('.opblock').length > 5", 60)
    s.b.js("""(function () {
        var path = document.querySelector('.opblock-summary-path[data-path="/orders"]');
        path.closest('.opblock-summary').querySelector('button').click();
        path.closest('.opblock').scrollIntoView({block: 'start'});
    })()""")
    time.sleep(1.5)
    s.save("api-docs")


def tap_newest(choice, wait=3):
    """taps a button or a row of the newest message that has any, as Sam would"""
    for _ in range(30):
        shown = [m for m in mock("/api/messages") if m["direction"] == "toSam" and m.get("interactive") and not m.get("used")]
        if shown:
            break
        time.sleep(0.5)
    mock("/api/tap", {"id": shown[-1]["id"], "choice": choice})
    time.sleep(wait)


def first_row():
    for message in reversed(mock("/api/messages")):
        if message["direction"] == "toSam" and (message.get("interactive") or {}).get("type") == "list":
            return message["interactive"]["sections"][0]["rows"][0]["id"]


def chat(s):
    """the stand-in phone: the briefing, then MENU, a row chosen and the action card with its buttons"""
    api("whatsapp/settings", {"mode": "mock"})
    mock("/api/clear", {})
    api("whatsapp/briefing", {})
    time.sleep(1.5)
    mock("/api/reply", {"text": "MENU"})
    time.sleep(3)
    tap_newest(first_row())
    s.size(640, 900)
    s.b.send("Page.navigate", url=MOCK + "/")
    s.b.wait("document.readyState === 'complete'", 30)
    time.sleep(1.5)
    s.save("whatsapp-chat", {"x": 0, "y": 0, "width": 640, "height": 900})
    api("whatsapp/settings", {"mode": "off"})
    s.size(1440, 900)


def sams_monday(s):
    """both stand-in phones side by side after the scripted morning (scripts/sams-monday.py, fast timers).
    Everything is put back at the end"""
    import subprocess
    import sys
    reset = ("powershell -ExecutionPolicy Bypass -File \"%s.ps1\"" if os.name == "nt" else "bash \"%s.sh\"") % os.path.join(HERE, "demo-reset")
    environment = dict(os.environ, MR_RESET=reset, MR_BASE_URL=bc.BASE, MR_MOCK_URL=MOCK)
    done = subprocess.run([sys.executable, "-I", os.path.join(HERE, "sams-monday.py"), "--fast", "--keep"], env=environment, capture_output=True, cwd=bc.ROOT, timeout=600)
    if done.returncode != 0:
        raise SystemExit("the scenario failed:\n" + done.stdout.decode(errors="replace")[-1500:])
    s.size(1440, 1000)
    s.b.send("Page.navigate", url=MOCK + "/?view=both")
    s.b.wait("document.readyState === 'complete'", 30)
    time.sleep(2.5)
    s.save("sams-monday", {"x": 0, "y": 0, "width": 1440, "height": 1000})
    api("whatsapp/settings", {"mode": "off", "decisionRequests": False, "reminderSeconds": 0, "escalateSeconds": 0, "deputyNumber": "", "template": "", "templateButton": ""})
    mock("/api/clear", {})
    demo_reset()
    s.size(1440, 900)


def phone(s):
    """Sam's phone beside the board, after one approval typed in the chat. Reset at the end."""
    api("whatsapp/settings", {"mode": "mock"})
    mock("/api/clear", {})
    s.open_ready()
    s.b.js("document.querySelector('#hero-phone').click()")
    s.b.wait("!document.querySelector('#phone').hidden", 30)
    mock("/api/reply", {"text": "MENU"})
    time.sleep(3)
    tap_newest(first_row())
    card = [m for m in mock("/api/messages") if (m.get("interactive") or {}).get("type") == "button"][-1]
    tap_newest(card["interactive"]["buttons"][0]["id"], 1)
    s.b.wait("document.querySelector('#approved-count').textContent === '(1)'", 30)
    # open the approved list, so the picture shows where the answer went
    s.b.js("(document.querySelector('#approved').closest('details') || {}).open = true")
    time.sleep(2)
    # the window itself: the phone is fixed to it
    s.save("monday-phone")
    for action in api("actions")["actions"]:
        if action["decision"]["state"] == "approved":
            api("actions/%s/decision" % action["id"], {"decision": "reset"})
    mock("/api/clear", {})
    api("whatsapp/settings", {"mode": "off"})


def humidity(s):
    """the recorded wet day: the page on 8 December, with the alert and its SCO issue open"""
    api("settings", {"asOf": "2026-12-08"})
    for _ in range(240):
        if api("settings").get("state") != "recalculating":
            break
        time.sleep(0.5)
    api("weather/poll", {})
    time.sleep(8)
    s.open_ready()
    s.region("humidity-alert", "#humidity", pad=0, height=700)


def analytics(s):
    """the IRIS Analytics dashboard and one pivot in the Analytics Portal, then sign out of the portal"""
    # the dashboard grid is scaled to the window, so the window is as tall as the whole dashboard
    s.size(1440, 1600)
    s.b.open("/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=MondayRush/Monday%20Rush.dashboard")
    s.b.wait("/Ribbon & Box Packaging/.test(document.body.innerText) && /LOC-WARE-001/.test(document.body.innerText)"
             " && /DeliveredLate/.test(document.body.innerText) && /Order Line Value/.test(document.body.innerText)"
             " && !/ERROR|Error/.test(document.body.innerText)", 120)
    time.sleep(6)
    s.save("analytics-dashboard", {"x": 0, "y": 0, "width": 1440, "height": 1600}, limit=240 * 1024)
    s.size(1440, 900)
    s.b.open("/csp/sc/_DeepSee.UI.Analyzer.zen?PIVOT=MondayRush/Supplier%20lateness%20by%20supplier.pivot")
    s.b.wait("/Ribbon & Box Packaging/.test(document.body.innerText) && /Cells:\\s*18/.test(document.body.innerText)", 120)
    time.sleep(2)
    s.save("analytics-pivot", {"x": 0, "y": 0, "width": 1440, "height": 600})
    # each portal session holds a licence slot
    s.b.open("/csp/sc/_DeepSee.UI.Analyzer.zen?IRISLogout=end")
    time.sleep(2)
    s.size(1440, 900)


def portal_logout(s):
    # each portal session holds a licence slot
    s.b.open("/csp/sc/EnsPortal.ProductionConfig.zen?IRISLogout=end")
    time.sleep(2)


def production(s):
    """the Interoperability production in namespace SC, only the items of this app (category MondayRush)"""
    s.size(1440, 900)
    s.b.open("/csp/sc/EnsPortal.ProductionConfig.zen?$NAMESPACE=SC&PRODUCTION=SC.Core.BP.SCDefaultProduction")
    s.b.wait("/Production Running/.test(document.body.innerText) && /MondayRush.WhatsAppCommands/.test(document.body.innerText)", 120)
    s.b.js("""(function () {
        var box = [...document.querySelectorAll('select')].filter(function (e) { return [...e.options].some(function (o) { return o.text === 'MondayRush'; }); })[0];
        box.value = 'MondayRush';
        box.dispatchEvent(new Event('change', {bubbles: true}));
    })()""")
    s.b.wait("!/Bulk Upload/.test(document.body.innerText)", 30)
    time.sleep(2)
    s.save("production", {"x": 0, "y": 0, "width": 1095, "height": 320}, limit=240 * 1024)
    portal_logout(s)


def production_bpl(s):
    """the diagram of MondayRush.WhatsAppDecision in the Business Process Designer. Only looked at, never changed or saved"""
    s.size(1600, 2400)
    s.b.open("/csp/sc/EnsPortal.BPLEditor.zen?BP=MondayRush.WhatsAppDecision.bpl&$NAMESPACE=SC")
    s.b.wait("/Escalate to deputy/.test(document.body.innerHTML) && /Wait for reminder/.test(document.body.innerHTML)", 120)
    time.sleep(3)
    if os.environ.get("MR_BPL_PROBE"):
        s.save("bpl-probe", {"x": 0, "y": 0, "width": 1600, "height": 2400}, limit=10**7)
    else:
        s.save("production-decision-bpl", BPL_CLIP, limit=150 * 1024)
    portal_logout(s)


BPL_CLIP = {"x": 0, "y": 172, "width": 770, "height": 2040}


def sql(query):
    import json
    request = urllib.request.Request(bc.BASE + "/api/atelier/v1/SC/action/query", data=json.dumps({"query": query}).encode(),
                                     headers={"Authorization": bc.AUTH, "Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=60) as reply:
        return json.loads(reply.read().decode())["result"]["content"]


def production_trace(s):
    """the Visual Trace of one ACTIONS command typed in the stand-in chat: service, process, operation"""
    api("whatsapp/settings", {"mode": "mock"})
    mock("/api/clear", {})
    before = sql("SELECT MAX(SessionId) AS n FROM Ens.MessageHeader")[0]["n"] or 0
    mock("/api/reply", {"text": "ACTIONS"})
    session = None
    for _ in range(60):
        found = sql("SELECT MAX(SessionId) AS n FROM Ens.MessageHeader WHERE SourceConfigName = 'MondayRush.WhatsApp.InboundService' AND SessionId > %s" % before)[0]["n"]
        sent = sql("SELECT COUNT(*) AS n FROM Ens.MessageHeader WHERE SourceConfigName = 'MondayRush.WhatsApp.Operation' AND SessionId = %s" % (found or 0))[0]["n"]
        if found and sent:
            session = found
            break
        time.sleep(0.5)
    if not session:
        raise RuntimeError("the ACTIONS command did not reach the production")
    s.size(1440, 900)
    s.b.open("/csp/sc/EnsPortal.VisualTrace.zen?SESSIONID=%s" % session)
    s.b.wait("/MondayRush.WhatsAppCommands/.test(document.body.innerText) && /SendResponse/.test(document.body.innerText)", 60)
    time.sleep(3)
    s.save("production-trace", {"x": 0, "y": 0, "width": 1030, "height": 560}, limit=240 * 1024)
    portal_logout(s)
    mock("/api/clear", {})
    api("whatsapp/settings", {"mode": "off"})


def production_decision(s):
    """the Visual Trace of a decision request nobody answered: the card, the reminder and the deputy.
    Short timers, then everything is put back"""
    import subprocess
    api("whatsapp/settings", {"mode": "mock", "decisionRequests": True, "reminderSeconds": 6, "escalateSeconds": 12, "deputyNumber": "000000000003"})
    mock("/api/clear", {})
    command = "set sc=##class(MondayRush.WhatsAppAlerts).ForgetSent()\nwrite !,$select($system.Status.IsOK(sc):\"MR-OK\",1:\"MR-FAIL\"),!\nhalt\n"
    subprocess.run(["docker", "compose", "exec", "-T", "sco", "sh", "-c", "tr -d '\\r' | iris session iris -U SC"],
                   input=command.encode(), capture_output=True, cwd=bc.ROOT, timeout=300)
    before = sql("SELECT MAX(SessionId) AS n FROM Ens.MessageHeader")[0]["n"] or 0
    api("whatsapp/alerts", {})
    session = None
    for _ in range(90):
        found = sql("SELECT MIN(SessionId) AS n FROM Ens.MessageHeader WHERE TargetConfigName = 'MondayRush.WhatsAppDecision' AND SessionId > %s" % before)[0]["n"]
        sent = sql("SELECT COUNT(*) AS n FROM Ens.MessageHeader WHERE TargetConfigName = 'MondayRush.WhatsApp.Operation' AND SessionId = %s" % (found or 0))[0]["n"]
        if found and sent >= 3:
            session = found
            break
        time.sleep(1)
    if not session:
        raise RuntimeError("the decision request did not run to the deputy")
    time.sleep(2)
    s.size(1440, 900)
    s.b.open("/csp/sc/EnsPortal.VisualTrace.zen?SESSIONID=%s" % session)
    s.b.wait("/Escalate to deputy/.test(document.body.innerText) && /Reminder/.test(document.body.innerText)", 60)
    time.sleep(3)
    s.save("production-decision", {"x": 0, "y": 0, "width": 1100, "height": 900}, limit=240 * 1024)
    portal_logout(s)
    mock("/api/clear", {})
    api("whatsapp/settings", {"mode": "off", "decisionRequests": False, "reminderSeconds": 0, "escalateSeconds": 0, "deputyNumber": ""})
    demo_reset()


ALL = [("top", top), ("dark", dark), ("mobile", mobile), ("phone", phone), ("actions", actions), ("decisions", decisions), ("suppliers", suppliers),
       ("slack", slack), ("orders", orders), ("holds", holds), ("changes", changes), ("tour", tour),
       ("sheet", sheet), ("selfcheck", selfcheck), ("swagger", swagger), ("chat", chat),
       ("humidity", humidity), ("analytics", analytics),
       ("production", production), ("trace", production_trace), ("decision", production_decision), ("sams", sams_monday), ("bpl", production_bpl)]


def main():
    wanted = sys.argv[1:]
    known = [name for name, _ in ALL]
    for name in wanted:
        if name not in known:
            sys.exit("unknown picture %s; choose from: %s" % (name, " ".join(known)))
    os.makedirs(OUT, exist_ok=True)
    own = not os.environ.get("MR_SYNC_PAUSED")
    if own and not bc.sync_task("Pause"):
        print("note: could not pause the sync task")
        own = False
    shooter = None
    try:
        demo_reset()
        shooter = Shooter()
        for name, function in ALL:
            if wanted and name not in wanted:
                continue
            function(shooter)
    finally:
        if shooter:
            shooter.close()
        demo_reset()
        if own and not bc.sync_task("Resume"):
            print("The sync task could not be resumed. Run scripts/sync-task.sh resume.")
    big = [n for n in sorted(os.listdir(OUT)) if n.endswith(".png") and os.path.getsize(os.path.join(OUT, n)) > MAX_BYTES]
    if big:
        print("over 300 KB: " + ", ".join(big))
    print("done")
    return 1 if big else 0


if __name__ == "__main__":
    sys.exit(main())
