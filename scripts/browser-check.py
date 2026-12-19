#!/usr/bin/env python3
"""Walks the real Monday page in a headless Edge or Chrome and checks what a person would see:
the hero sentence, Sam's phone beside the board,
the evidence under an action, the guided tour (every step, keys, the ?tour=1 address), the
"What changed" panel with a hold, holds and slack, and the one-page print sheet.

No pip packages: the browser is driven over the DevTools protocol with a small WebSocket client
written here. Needs a running stack (docker compose up -d --wait) and Edge, Chrome or Chromium.

    python scripts/browser-check.py

MR_BASE_URL (default http://localhost:52773), SCO_USER and SCO_PASSWORD (superuser / SYS, the
local development login), WHATSAPP_MOCK_PORT (8089) and MR_BROWSER (path of the browser) can be set. Exit code 0 = all passed.
The check leaves holds and snapshots as it found them: it releases its holds and clears nothing it
did not make, except that "Mark as reviewed" adds one snapshot (the last ten are kept). The action
approved from the phone is reset, the stand-in chat is emptied and the WhatsApp mode put back.
"""
import base64
import json
import os
import re
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time
import urllib.request
from urllib.parse import urlparse

BASE = os.environ.get("MR_BASE_URL", "http://localhost:52773").rstrip("/")
USER = os.environ.get("SCO_USER", "superuser")
PASSWORD = os.environ.get("SCO_PASSWORD", "SYS")
AUTH = "Basic " + base64.b64encode((USER + ":" + PASSWORD).encode()).decode()
MOCK = "http://localhost:%s" % (os.environ.get("WHATSAPP_MOCK_PORT") or "8089")

CANDIDATES = [
    os.environ.get("MR_BROWSER", ""),
    r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
    r"C:\Program Files\Microsoft\Edge\Application\msedge.exe",
    r"C:\Program Files\Google\Chrome\Application\chrome.exe",
    r"C:\Program Files (x86)\Google\Chrome\Application\chrome.exe",
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
]
NAMES = ["microsoft-edge", "microsoft-edge-stable", "google-chrome", "google-chrome-stable", "chromium", "chromium-browser", "chrome"]


def find_browser():
    for path in CANDIDATES:
        if path and os.path.exists(path):
            return path
    for name in NAMES:
        found = shutil.which(name)
        if found:
            return found
    sys.exit("No Edge, Chrome or Chromium found. Set MR_BROWSER to the browser's path.")


class Socket:
    """A WebSocket client with only what the DevTools protocol needs: text frames, no TLS."""

    def __init__(self, url):
        parts = urlparse(url)
        self.sock = socket.create_connection((parts.hostname, parts.port), timeout=120)
        key = base64.b64encode(os.urandom(16)).decode()
        self.sock.sendall(("GET %s HTTP/1.1\r\nHost: %s:%d\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                           "Sec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n\r\n" % (parts.path, parts.hostname, parts.port, key)).encode())
        head = b""
        while b"\r\n\r\n" not in head:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise RuntimeError("the browser closed the connection")
            head += chunk
        if b" 101 " not in head.split(b"\r\n", 1)[0]:
            raise RuntimeError("the browser refused the WebSocket: " + head.decode(errors="replace")[:200])
        self.buffer = head.split(b"\r\n\r\n", 1)[1]

    def _read(self, count):
        while len(self.buffer) < count:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise RuntimeError("the browser closed the connection")
            self.buffer += chunk
        data, self.buffer = self.buffer[:count], self.buffer[count:]
        return data

    def send(self, text):
        payload = text.encode()
        header = bytearray([0x81])
        if len(payload) < 126:
            header.append(0x80 | len(payload))
        elif len(payload) < 65536:
            header.append(0x80 | 126)
            header += struct.pack(">H", len(payload))
        else:
            header.append(0x80 | 127)
            header += struct.pack(">Q", len(payload))
        mask = os.urandom(4)
        header += mask
        self.sock.sendall(bytes(header) + bytes(b ^ mask[i % 4] for i, b in enumerate(payload)))

    def receive(self):
        message = b""
        while True:
            first, second = self._read(2)
            length = second & 0x7F
            if length == 126:
                length = struct.unpack(">H", self._read(2))[0]
            elif length == 127:
                length = struct.unpack(">Q", self._read(8))[0]
            data = self._read(length)
            opcode = first & 0x0F
            if opcode == 8:
                raise RuntimeError("the browser closed the page")
            if opcode == 9:
                continue
            message += data
            if first & 0x80:
                return message.decode()


class Browser:
    def __init__(self):
        self.profile = tempfile.mkdtemp(prefix="mr-browser-")
        self.process = subprocess.Popen(
            [find_browser(), "--headless=new", "--disable-gpu", "--no-first-run", "--no-default-browser-check", "--remote-debugging-port=0",
             "--user-data-dir=" + self.profile, "--window-size=1366,900", "about:blank"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        port_file = os.path.join(self.profile, "DevToolsActivePort")
        for _ in range(120):
            if os.path.exists(port_file):
                break
            time.sleep(0.25)
        else:
            raise RuntimeError("the browser did not start")
        port = int(open(port_file).read().split()[0])
        tabs = []
        for _ in range(60):
            try:
                tabs = json.load(urllib.request.urlopen("http://127.0.0.1:%d/json" % port))
                if any(tab["type"] == "page" for tab in tabs):
                    break
            except OSError:
                pass
            time.sleep(0.25)
        self.ws = Socket([tab for tab in tabs if tab["type"] == "page"][0]["webSocketDebuggerUrl"])
        self.counter = 0
        self.send("Runtime.enable")
        self.send("Page.enable")
        self.send("Network.enable")
        # the page's own requests carry the login, so no proxy is needed
        self.send("Network.setExtraHTTPHeaders", headers={"Authorization": AUTH})

    def send(self, method, **params):
        self.counter += 1
        self.ws.send(json.dumps({"id": self.counter, "method": method, "params": params}))
        while True:
            message = json.loads(self.ws.receive())
            if message.get("id") == self.counter:
                if "error" in message:
                    raise RuntimeError("%s: %s" % (method, message["error"]))
                return message.get("result", {})

    def js(self, expression):
        result = self.send("Runtime.evaluate", expression=expression, returnByValue=True, awaitPromise=True)
        if "exceptionDetails" in result:
            raise RuntimeError("page script failed: " + json.dumps(result["exceptionDetails"])[:300])
        return result.get("result", {}).get("value")

    def frame_js(self, prefix, expression):
        """Runs a script in the child frame whose address starts with prefix, e.g. the chat in the phone drawer."""
        tree = self.send("Page.getFrameTree")["frameTree"]
        for child in tree.get("childFrames", []):
            if child["frame"]["url"].startswith(prefix):
                world = self.send("Page.createIsolatedWorld", frameId=child["frame"]["id"], worldName="check")
                result = self.send("Runtime.evaluate", expression=expression, contextId=world["executionContextId"], returnByValue=True, awaitPromise=True)
                if "exceptionDetails" in result:
                    raise RuntimeError("frame script failed: " + json.dumps(result["exceptionDetails"])[:300])
                return result.get("result", {}).get("value")
        return None

    def frame_wait(self, prefix, expression, seconds=30):
        end = time.time() + seconds
        while time.time() < end:
            if self.frame_js(prefix, "!!(%s)" % expression):
                return True
            time.sleep(0.3)
        return False

    def wait(self, expression, seconds=60):
        end = time.time() + seconds
        while time.time() < end:
            if self.js("!!(%s)" % expression):
                return True
            time.sleep(0.3)
        return False

    def open(self, path):
        self.send("Page.navigate", url=BASE + path)
        self.wait("document.readyState === 'complete'", 30)

    def key(self, name, code=None):
        codes = {"ArrowRight": 39, "ArrowLeft": 37, "ArrowDown": 40, "ArrowUp": 38, "Escape": 27}
        for kind in ("keyDown", "keyUp"):
            self.send("Input.dispatchKeyEvent", type=kind, key=name, code=name, windowsVirtualKeyCode=codes[name])

    def close(self):
        try:
            self.process.terminate()
            self.process.wait(timeout=10)
        except Exception:
            self.process.kill()
        shutil.rmtree(self.profile, ignore_errors=True)


def api(path, body=None, method=None):
    request = urllib.request.Request(BASE + "/monday-rush/" + path, method=method or ("POST" if body is not None else "GET"),
                                     data=json.dumps(body).encode() if body is not None else None,
                                     headers={"Authorization": AUTH, "Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=300) as reply:
        return json.loads(reply.read().decode())


def mock(path, body=None):
    """the WhatsApp stand-in: /api/reply types as Sam, which posts to the webhook"""
    request = urllib.request.Request(MOCK + path, data=None if body is None else json.dumps(body).encode(),
                                     headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=60) as reply:
        return json.loads(reply.read().decode())


results = []


def check(name, ok, detail=""):
    results.append(bool(ok))
    line = ("ok    " if ok else "FAIL  ") + name + ("  (%s)" % detail if detail != "" else "")
    # the page uses symbols the Windows console cannot print
    print(line.encode(sys.stdout.encoding or "ascii", "replace").decode(sys.stdout.encoding or "ascii"))


def settled():
    """no settings change pending, so what the page shows is the plan"""
    for _ in range(240):
        if api("settings").get("state") != "recalculating":
            return
        time.sleep(0.5)


ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def sync_task(action):
    """Pauses or resumes the 10 minute sync task through the container. It sends its own alert and
    rebuilds the issues, which must not happen between a hold and the line that checks it.
    Returns False when the container cannot be reached, so the check can say so."""
    lines = ["set sc=##class(MondayRush.SyncTask).%s()" % action,
             'write !,$select($system.Status.IsOK(sc):"MR-OK",1:"MR-FAIL"),!', "halt"]
    command = "\n".join(lines) + "\n"
    try:
        done = subprocess.run(["docker", "compose", "exec", "-T", "sco", "sh", "-c", "tr -d '\\r' | iris session iris -U SC"],
                              input=command.encode(), capture_output=True, cwd=ROOT, timeout=300)
    except (OSError, subprocess.SubprocessError):
        return False
    return b"MR-OK" in done.stdout


def main():
    # a script that runs this one (verify, install) has paused the task already
    own = not os.environ.get("MR_SYNC_PAUSED")
    if own and not sync_task("Pause"):
        print("note: could not pause the sync task (no docker here?), a run of it in the middle can disturb the check")
        own = False
    try:
        return run_checks()
    finally:
        if own and not sync_task("Resume"):
            print("The sync task could not be resumed. Run scripts/sync-task.sh resume.")


OPEN_STATES = "[...document.querySelectorAll('#todo details.evidence')].map(d => d.open)"


def check_phone(browser):
    """Sam's phone beside the board: an APPROVE typed in the stand-in chat reaches the list without a
    reload. Puts the decision, the chat and the channel back."""
    mode_before = api("whatsapp/status")["mode"]
    approved = []
    try:
        browser.open("/monday-rush/")
        browser.wait("/refreshed/.test(document.querySelector('#refreshed').textContent)", 120)
        browser.js("window.__sameLoad = true; document.querySelector('#hero-phone').click()")
        shown = browser.wait("!document.querySelector('#phone').hidden && document.body.classList.contains('phone-open')", 60)
        src = browser.js("document.querySelector('#phone-frame').getAttribute('src')") or ""
        loaded = False
        for _ in range(40):
            # the chat is another origin: the browser shows it as a frame of the page or as its own target.
            # its title tells a loaded chat from an error page
            targets = browser.send("Target.getTargets")["targetInfos"]
            loaded = any(t["type"] == "iframe" and t["url"].startswith(MOCK) and "phone" in t["title"] for t in targets)
            tree = browser.send("Page.getFrameTree")["frameTree"]
            loaded = loaded or any(c["frame"]["url"].startswith(MOCK) for c in tree.get("childFrames", []))
            if loaded:
                break
            time.sleep(0.25)
        check("Open Sam's phone shows the phone and loads the chat", shown and src.endswith(":8089/") and loaded, src)

        mock("/api/clear", {})
        before = [a["id"] for a in api("actions")["actions"] if a["decision"]["state"] == "approved"]
        # the numbers of a reply refer to the last list sent
        mock("/api/reply", {"text": "ACTIONS"})
        for _ in range(60):
            if any(m["direction"] == "toSam" for m in mock("/api/messages")):
                break
            time.sleep(0.5)
        count_before = browser.js("document.querySelector('#approved-count').textContent")
        start = time.time()
        mock("/api/reply", {"text": "APPROVE 1"})
        moved = browser.wait("document.querySelector('#approved-count').textContent === '(%d)'" % (len(before) + 1), 20)
        took = time.time() - start
        approved = [a for a in api("actions")["actions"] if a["decision"]["state"] == "approved" and a["id"] not in before]
        listed = len(approved) == 1 and approved[0]["title"] in browser.js("document.querySelector('#approved').textContent")
        check("APPROVE from the chat shows under Approved within 20 s, without a reload",
              moved and listed and browser.js("window.__sameLoad === true"),
              "%s to %s in %.1f s" % (count_before, browser.js("document.querySelector('#approved-count').textContent"), took))

        check("after the approval the new top three are open", browser.js(OPEN_STATES)[:3] == [True] * 3, browser.js(OPEN_STATES))

        # with the phone open the board makes room: no table runs under the drawer
        under = browser.js("(function () { var left = document.querySelector('#phone').getBoundingClientRect().left; return ['#suppliers', '#baskets', '#orders', '#headlines', '#decisions'].filter(function (s) { return document.querySelector(s).getBoundingClientRect().right > left + 1; }); })()")
        check("with the phone open no panel runs under it", under == [], under)

        # the decision log under the list: the phone approval, then Undo from there
        title = approved[0]["title"] if approved else ""
        in_log = browser.wait("(document.querySelector('#log').textContent || '').indexOf(%s) >= 0 && document.querySelector('#log').textContent.indexOf('(phone)') >= 0" % json.dumps(title), 20)
        log_text = browser.js("document.querySelector('#log').textContent")
        check("Decisions today shows the phone approval with its word and channel", in_log and "Approved" in log_text, log_text[:100])
        newest = api("decisions?limit=1")["decisions"][0]
        shape = browser.js("(function () { var l = document.querySelector('#log'); return [document.querySelector('#decision-log h3').textContent, getComputedStyle(l).overflowY, l.scrollHeight <= l.clientHeight + 1]; })()")
        check("the log says its times are UTC, shows the stored time and has no scroll of its own",
              "times in UTC" in shape[0] and shape[1] == "visible" and shape[2] and log_text.startswith(newest["time"][11:16]), "%s, %s" % (log_text[:30], shape))
        browser.js("[...document.querySelectorAll('#log li button')][0].click()")
        reverted = browser.wait("document.querySelector('#approved-count').textContent === '(%d)'" % len(before), 20)
        marked = browser.wait("/undone/.test(document.querySelector('#log').textContent)", 20)
        waiting_again = title in browser.js("document.querySelector('#todo').textContent") or browser.wait("document.querySelector('#todo').textContent.indexOf(%s) >= 0" % json.dumps(title), 30)
        check("Undo in the log puts the action back to waiting and marks the entry undone",
              reverted and marked and waiting_again and "Undone:" in browser.js("document.querySelector('#notice').textContent"),
              browser.js("document.querySelector('#notice').textContent")[:80])
        # buttons in the drawer: a list message, the action card from a row, then Approve in the card
        mock("/api/clear", {})
        taken = [a["id"] for a in api("actions")["actions"] if a["decision"]["state"] == "approved"]
        mock("/api/reply", {"text": "MENU"})
        has_list = browser.frame_wait(MOCK, "[...document.querySelectorAll('.opts button')].some(b => b.textContent === 'Choose' && !b.disabled)")
        browser.frame_js(MOCK, "[...document.querySelectorAll('.opts button')].filter(b => b.textContent === 'Choose')[0].click()")
        sheet_rows = browser.frame_js(MOCK, "document.querySelectorAll('#sheet.open .row').length") or 0
        heads = browser.frame_js(MOCK, "[...document.querySelectorAll('#sheet h2')].map(h => h.textContent)") or []
        browser.frame_js(MOCK, "document.querySelector('#sheet .row').click()")
        has_card = browser.frame_wait(MOCK, "[...document.querySelectorAll('.opts button:not(:disabled)')].map(b => b.textContent).join() === 'Approve,Snooze 1 day,Dismiss'")
        start = time.time()
        browser.frame_js(MOCK, "[...document.querySelectorAll('.opts button')].filter(b => b.textContent === 'Approve')[0].click()")
        moved = browser.wait("document.querySelector('#approved-count').textContent === '(%d)'" % (len(taken) + 1), 15)
        newly = [a for a in api("actions")["actions"] if a["decision"]["state"] == "approved" and a["id"] not in taken]
        approved.extend(newly)
        check("the phone shows a list and an action card as buttons, and Approve moves the action on the board",
              has_list and 1 <= sheet_rows <= 5 and has_card and moved and len(newly) == 1,
              "%d rows, approved in %.1f s" % (sheet_rows, time.time() - start))
        # the test message: a wrong number is explained, a good one reaches the stand-in, a refusal is put in words
        def send_test(number):
            browser.js("document.querySelector('#wa-number').value = %s; document.querySelector('#wa-test-send').click()" % json.dumps(number))
            browser.wait("/Sent to|Not sent/.test(document.querySelector('#wa-test-result').textContent)", 20)
            return browser.js("document.querySelector('#wa-test-result').textContent")
        mock("/api/clear", {})
        wrong = send_test("+4915112345678")
        shown = send_test("4915112345678")
        link = browser.js("(document.querySelector('#wa-test-result a') || {}).href || ''")
        got = mock("/api/messages?number=4915112345678")
        refused = send_test("999000131030")
        check("Send me a test message explains a wrong number, reaches the phone and puts a refusal in words",
              "Remove the +" in wrong and shown.startswith("Sent to ...5678 (mock).") and link.endswith(":8089/?number=4915112345678")
              and len(got) == 2 and refused.startswith("Not sent.") and "not on the list" in refused and "Add this number" in refused,
              "%s | %s | %s" % (wrong[:40], shown[:40], refused[:40]))
        check("the list sheet shows its heading once", len(heads) == 1, heads)
        browser.js("document.querySelector('#phone-close').click()")
        # the stand-in's address comes from the page's host, or from the setting
        default_link = browser.js("document.querySelector('#wa-mock').href")
        api("whatsapp/settings", {"standInUrl": "/standin"})
        browser.open("/monday-rush/")
        browser.wait("/refreshed/.test(document.querySelector('#refreshed').textContent)", 120)
        browser.wait("document.querySelector('#wa-mock').href.indexOf('/standin/') > 0", 30)
        set_link = browser.js("document.querySelector('#wa-mock').href")
        api("whatsapp/settings", {"standInUrl": ""})
        check("the stand-in link is this host's port 8089 by default and follows the standInUrl setting",
              default_link == "http://localhost:8089/" and set_link.endswith("/standin/") and set_link.startswith(browser.js("location.origin")),
              "%s, %s" % (default_link, set_link))
        check("Close hides the phone and gives the board its width back",
              browser.js("document.querySelector('#phone').hidden && !document.body.classList.contains('phone-open')"))
        # the chat of another number says whose phone it types for
        browser.send("Page.navigate", url=MOCK + "/?number=000000000003")
        browser.wait("document.readyState === 'complete' && document.querySelector('#text').placeholder !== 'Reply as Sam'", 20)
        other_hint = browser.js("document.querySelector('#text').placeholder")
        browser.open("/monday-rush/")
        check("the phone of another number does not say Reply as Sam", other_hint == "Reply as this phone", other_hint)
    finally:
        for action in approved:
            api("actions/%s/decision" % action["id"], {"decision": "reset"})
        mock("/api/clear", {})
        api("whatsapp/settings", {"mode": mode_before})


def run_checks():
    settled()
    held_before = api("holds")["count"]
    browser = Browser()
    try:
        browser.open("/monday-rush/")
        loaded = browser.wait("/[0-9]/.test((document.querySelector('#card-baskets .big') || {}).textContent || '') && /refreshed/.test(document.querySelector('#refreshed').textContent)", 120)
        check("the page loads its figures", loaded, browser.js("document.querySelector('#card-baskets .big').textContent"))
        base_numbers = browser.js("[...document.querySelectorAll('#headlines .big')].map(n => n.textContent).join(' | ')")
        base_sub = browser.js("document.querySelector('#card-baskets .sub').textContent")

        # ---- the one-sentence start of the page, on the default date
        browser.wait("/actions/.test(document.querySelector('#hero-line').textContent)", 60)
        hero = browser.js("document.querySelector('#hero-line').textContent")
        check("the hero sentence has the baskets and the actions", "7,202" in hero and "52 actions" in hero, hero)
        browser.wait("document.querySelectorAll('#todo details.evidence').length > 3", 30)
        opened_first = browser.js(OPEN_STATES)
        check("top three evidence blocks are open on load", opened_first[:3] == [True] * 3 and not any(opened_first[3:]), opened_first)
        if not api("changes")["hasSnapshot"]:
            wording = "Nothing to compare with yet. Press Mark as reviewed to keep today's plan"
            check("with no review yet, What changed says so in plain words",
                  browser.wait("document.querySelector('#changes-body').textContent.indexOf(%s) === 0" % json.dumps(wording), 30),
                  browser.js("document.querySelector('#changes-body').textContent"))

        # ---- the evidence under an action
        evidence = browser.js("document.querySelectorAll('#todo details.evidence').length")
        check("every action in the list has a Why with evidence", evidence == browser.js("document.querySelectorAll('#todo > li:not(.empty)').length") and evidence > 0, evidence)
        top = api("actions")
        first_id = top["decisionOrder"][0]
        first = [a for a in top["actions"] if a["id"] == first_id][0]
        shown_why = browser.js("document.querySelector('#todo li .why').textContent")
        check("the top action shows its one-line reason from the API", first["explain"]["why"][:25] in shown_why, shown_why[:80])
        lines = browser.js("document.querySelectorAll('#todo > li:first-child details.evidence li').length")
        check("the open one lists the evidence, at most five lines", 1 <= lines <= 5 and lines == len(first["explain"]["lines"]), lines)
        text = browser.js("document.querySelector('#todo > li:first-child details.evidence').textContent")
        check("the lines carry the numbers of the action", ("{:,.0f}".format(first["moneyAtStake"]) in text) or ("{:,}".format(int(first["moneyAtStake"])) in text), "money at stake %s" % first["moneyAtStake"])
        meta = browser.js("document.querySelector('#todo > li:first-child .row .meta').textContent")
        meta_title = browser.js("document.querySelector('#todo > li:first-child .row .meta').title")
        want_when = "today" if first["decideBy"] == top["asOf"] else None
        check("the first action row says when to decide, in words, and the title says what it means",
              ", decide by " in meta and (want_when is None or ("decide by " + want_when) in meta) and meta_title == first["decideByText"] and first["decideByText"][:20] in text,
              meta)
        calls = browser.js("[...document.querySelectorAll('#todo > li')].filter(li => /past their ETA/.test(li.textContent)).map(li => li.querySelector('.meta').textContent)")
        sells = browser.js("[...document.querySelectorAll('#todo > li')].filter(li => /Sell off or write off/.test(li.textContent)).map(li => li.querySelector('.meta').textContent)")
        check("a call, a sell off and a write off show no decide-by", not any("decide by" in c for c in calls + sells), "%d calls, %d surplus on the page" % (len(calls), len(sells)))
        own = browser.js("(function () { var d = document.querySelector('#todo > li:first-child details.evidence'); var p = d.querySelector('.decide-by'); return [!!p, p ? p.parentNode === d : false, d.querySelectorAll('li').length]; })()")
        check("the decide-by line sits under the evidence, outside its lines", own[0] and own[1] and own[2] == len(first["explain"]["lines"]) and not any(first["decideByText"][:20] in l for l in first["explain"]["lines"]), own)
        browser.js("document.querySelector('#todo details.evidence summary').click()")

        # ---- store orders: the panel, the filter, the search, the evidence
        desk = api("orders?limit=500")
        want_summary = desk["summary"]["verdicts"]
        check("the Store orders panel shows the counts of the API",
              browser.wait("document.querySelectorAll('#orders tbody .order-row').length > 0", 60)
              and all(("%d" % want_summary[k]["orders"]) in browser.js("document.querySelector('#orders-strip').textContent") for k in want_summary),
              browser.js("document.querySelector('#orders-strip').textContent")[:120])
        check("the table starts with the earliest promise and shows a plain verdict word",
              browser.js("document.querySelector('#orders tbody .order-row td:nth-child(4)').textContent") != "" and
              re.search(r"Ships now|Ships when|Blocked", browser.js("document.querySelector('#orders tbody .order-row .verdict').textContent")) is not None,
              browser.js("document.querySelector('#orders tbody .order-row').textContent")[:100])
        check("every row has a verdict symbol next to the word", browser.js("[...document.querySelectorAll('#orders tbody .order-row .verdict .mark')].every(m => m.textContent.trim().length === 1)"))
        browser.js("document.querySelector('#orders-filters [data-filter=SHIPS_WHEN]').click()")
        filtered = browser.wait("(() => { const v = [...document.querySelectorAll('#orders tbody .order-row .verdict')]; return v.length > 0 && v.every(n => /Ships when/.test(n.textContent)); })()", 60)
        check("the Ships when button keeps only those orders", filtered and browser.js("document.querySelector('#orders-more').textContent").find("%d" % want_summary["SHIPS_WHEN"]["orders"]) >= 0,
              browser.js("document.querySelector('#orders-more').textContent"))
        browser.js("document.querySelector('#orders-filters [data-filter=all]').click()")
        pick = desk["rows"][len(desk["rows"]) // 2]["orderId"][:8]
        browser.js("(function(){var f=document.querySelector('#orders-controls');var i=f.elements.q;i.value=%s;i.dispatchEvent(new Event('input',{bubbles:true}));})()" % json.dumps(pick))
        found = browser.wait("document.querySelectorAll('#orders tbody .order-row').length === 1", 60)
        check("the search box finds one order by the start of its id", found and pick in browser.js("document.querySelector('#orders tbody .order-row').textContent"), pick)
        browser.js("document.querySelector('#orders tbody .order-row button').click()")
        opened = browser.wait("document.querySelectorAll('#orders .evidence-row li').length >= 1", 60)
        count_lines = browser.js("document.querySelectorAll('#orders .evidence-row li').length")
        check("a row opens Why this verdict, at most five lines plus the rule", opened and 1 <= count_lines <= 5 and "Why this verdict" in browser.js("document.querySelector('#orders .evidence-row').textContent"), count_lines)
        browser.js("(function(){var f=document.querySelector('#orders-controls');var i=f.elements.q;i.value='';i.dispatchEvent(new Event('input',{bubbles:true}));})()")
        browser.wait("document.querySelectorAll('#orders tbody .order-row').length > 1", 60)
        orders_before = browser.js("document.querySelector('#orders-strip').textContent")
        cells = browser.js("""[...document.querySelectorAll('#orders tbody .order-row td:last-child')]
            .map(td => [td.textContent, td.getAttribute('title')])""")
        dashes = [c for c in cells if c[1] == "nothing"]
        check("an order held up by nothing shows a dash, the word in the title",
              dashes and all(c[0] == "\u2013" for c in dashes) and not any(c[0] == "nothing" for c in cells), "%d of %d" % (len(dashes), len(cells)))
        # docs/DEMO.md says so under "Why no order is blocked"
        check("no store order is blocked on the default data", want_summary["BLOCKED"]["orders"] == 0, want_summary["BLOCKED"]["orders"])

        # ---- what changed
        browser.js("document.querySelector('#mark-reviewed').click()")
        marked = browser.wait("/Nothing else has changed/.test(document.querySelector('#changes-body').textContent)", 60)
        check("Mark as reviewed, then the panel says nothing else has changed", marked, (browser.js("document.querySelector('#changes-body').textContent") or "")[:120])
        browser.js("(function(){var f=document.querySelector('#lot-form');f.querySelector('input').value='PART008';f.dispatchEvent(new Event('submit',{cancelable:true,bubbles:true}));})()")
        browser.wait("[...document.querySelectorAll('#lot button')].some(b => /^Hold/.test(b.textContent))", 60)
        browser.js("[...document.querySelectorAll('#lot button')].filter(b => /^Hold/.test(b.textContent))[0].click()")
        held = browser.wait("/1 lot on hold/.test(document.querySelector('#hold-text').textContent)", 120)
        check("a hold from the page shows the banner", held, browser.js("document.querySelector('#hold-text').textContent"))
        noted = browser.wait("/orders? changed verdict/.test(document.querySelector('#orders-note').textContent) && !document.querySelector('#orders-note').hidden", 60)
        note_text = browser.js("document.querySelector('#orders-note').textContent")
        check("after a hold the Store orders panel says how many orders changed verdict", noted and re.search(r"\d+ orders? changed verdict", note_text), note_text[:80])
        how_many = int(re.search(r"(\d+) orders? changed", note_text).group(1)) if noted else -1
        browser.js("[...document.querySelectorAll('#orders-note button')].filter(b => /Show them/.test(b.textContent))[0].click()")
        linked = browser.wait("document.querySelectorAll('#orders tbody .order-row').length === %d" % min(how_many, 25), 60)
        check("the link shows just those orders", linked, "%d rows" % browser.js("document.querySelectorAll('#orders tbody .order-row').length"))
        browser.js("[...document.querySelectorAll('#orders-note button')].filter(b => /Show all/.test(b.textContent))[0].click()")
        browser.wait("document.querySelectorAll('#orders tbody .order-row').length === 25", 60)
        changed = browser.wait("/1 hold added/.test(document.querySelector('#changes-body').textContent)", 60)
        body = browser.js("document.querySelector('#changes-body').textContent")
        check("What changed lists the hold and the baskets lost", changed and re.search(r"Packable baskets: [\d,]+ \(-\d+\)", body), body[:160])
        browser.js("document.querySelector('#hold-list li button').click()")
        browser.wait("document.querySelector('#hold-banner').hidden", 120)
        back = browser.wait("/Nothing else has changed/.test(document.querySelector('#changes-body').textContent)", 60)
        check("releasing it brings the panel and the numbers back", back and browser.js("document.querySelector('#card-baskets .sub').textContent") == base_sub)
        check("and the Store orders strip returns to its counts",
              browser.wait("document.querySelector('#orders-strip').textContent === %s" % json.dumps(orders_before), 60), orders_before[:80])

        # ---- slack
        check("the slack panel lists the suppliers", browser.wait("document.querySelectorAll('#slack tbody tr').length >= 6", 60))
        browser.js("(function(){var f=document.querySelector('#whatif');f.elements.supplier.selectedIndex=Math.max(1,f.elements.supplier.selectedIndex);f.elements.days.value=3;f.elements.days.dispatchEvent(new Event('input',{bubbles:true}));f.dispatchEvent(new Event('input',{bubbles:true}));})()")
        what_if = browser.wait("/orders? change verdict/.test(document.querySelector('#orders-note').textContent) && /Nothing is saved/.test(document.querySelector('#orders-note').textContent)", 60)
        check("a delivery what-if adds its effect on the orders to the Store orders panel", what_if, (browser.js("document.querySelector('#orders-note').textContent") or "")[:120])
        browser.js("[...document.querySelectorAll('#orders-note button')].filter(b => /Dismiss/.test(b.textContent)).forEach(b => b.click())")

        # ---- the tour: every step, the keys, closing, and no data changed
        decisions_before = json.dumps([(a["id"], a["decision"]["state"]) for a in api("actions")["actions"]])
        check("the header has a Tour button", browser.js("!!document.querySelector('header #tour-start')"))
        browser.js("document.querySelector('#tour-start').click()")
        opened = browser.wait("document.querySelector('#tour-card')", 30)
        check("Tour opens a card on step 1", opened and "Step 1 of" in browser.js("document.querySelector('#tour-card .step').textContent"))
        steps = int(re.search(r"of (\d+)", browser.js("document.querySelector('#tour-card .step').textContent")).group(1))
        check("the tour has nine steps, one of them the store orders", steps == 9, steps)
        seen, problems, texts = [], [], {}
        for number in range(1, steps + 1):
            info = browser.js("""(function(){
                var card = document.querySelector('#tour-card'), target = document.querySelector('.tour-target');
                if (!card || !target) return null;
                var c = card.getBoundingClientRect(), t = target.getBoundingClientRect();
                return {title: card.querySelector('h2').textContent, text: card.querySelector('.text').textContent,
                        inView: t.bottom > 0 && t.top < window.innerHeight, cardInside: c.left >= 0 && c.right <= window.innerWidth && c.top >= 0 && c.bottom <= window.innerHeight,
                        overlap: !(c.bottom <= t.top || c.top >= t.bottom || c.right <= t.left || c.left >= t.right), id: target.id || target.tagName};
            })()""")
            if not info:
                problems.append("step %d has no highlighted panel" % number)
            else:
                seen.append(info["title"])
                texts[number] = info["text"]
                if not info["inView"]:
                    problems.append("step %d: panel not on screen" % number)
                if not info["cardInside"]:
                    problems.append("step %d: card outside the window" % number)
                if info["overlap"]:
                    problems.append("step %d: the card covers the panel" % number)
                if len(info["text"]) < 40:
                    problems.append("step %d: no caption" % number)
            if number < steps:
                browser.js("document.querySelector('#tour-card .next').click()")
                browser.wait("/Step %d of/.test(document.querySelector('#tour-card .step').textContent)" % (number + 1), 30)
        check("every step highlights a panel on screen with a caption and the card clear of it", not problems and len(seen) == steps, "; ".join(problems) or ", ".join(seen))
        check("the tour mentions decide by and undo on step 2, UNDO and LOG on step 8",
              "decide by" in texts.get(2, "") and "Undo" in texts.get(2, "") and "UNDO" in texts.get(8, "") and "LOG" in texts.get(8, ""), "%s | %s" % (texts.get(2, "")[:60], texts.get(8, "")[:60]))
        check("the tour leaves the top three evidence blocks open", browser.js(OPEN_STATES)[:3] == [True] * 3, browser.js(OPEN_STATES))
        check("the last step says Finish", browser.js("document.querySelector('#tour-card .next').textContent") == "Finish")
        browser.js("document.querySelector('#tour-card .back').click()")
        check("Back goes to the step before", "Step %d of" % (steps - 1) in browser.js("document.querySelector('#tour-card .step').textContent"))
        browser.key("ArrowRight")
        check("the right arrow key goes on", "Step %d of" % steps in browser.js("document.querySelector('#tour-card .step').textContent"))
        browser.key("ArrowLeft")
        check("the left arrow key goes back", "Step %d of" % (steps - 1) in browser.js("document.querySelector('#tour-card .step').textContent"))
        browser.key("Escape")
        check("Escape closes the tour and clears the highlight", browser.js("!document.querySelector('#tour-card') && !document.querySelector('.tour-target')"))
        check("the tour left every figure as it was", browser.js("[...document.querySelectorAll('#headlines .big')].map(n => n.textContent).join(' | ')") == base_numbers)
        check("and decided nothing, held nothing", json.dumps([(a["id"], a["decision"]["state"]) for a in api("actions")["actions"]]) == decisions_before and api("holds")["count"] == held_before)
        check("the page does not scroll sideways", browser.js("document.documentElement.scrollWidth <= document.documentElement.clientWidth + 1"), browser.js("document.documentElement.scrollWidth + ' of ' + document.documentElement.clientWidth"))
        browser.js("document.querySelector('#tour-start').click()")
        browser.wait("document.querySelector('#tour-card')", 30)
        for _ in range(steps):
            browser.js("document.querySelector('#tour-card .next').click()")
        check("Finish on the last step closes it", browser.js("!document.querySelector('#tour-card')"))

        browser.open("/monday-rush/?tour=1")
        auto = browser.wait("document.querySelector('#tour-card') && /Step 1 of/.test(document.querySelector('#tour-card .step').textContent)", 120)
        check("?tour=1 starts the tour by itself", auto)
        browser.key("Escape")
        check("and a plain address is left behind, so a reload does not start it again", "tour=1" not in browser.js("location.search"))

        # ---- the print sheet
        browser.open("/monday-rush/")
        browser.wait("/refreshed/.test(document.querySelector('#refreshed').textContent)", 120)
        browser.js("window.__printed = 0; window.print = function () { window.__printed++; }")
        browser.js("document.querySelector('#print-sheet-button').click()")
        check("Print Monday sheet writes the sheet and asks the browser to print", browser.js("window.__printed") == 1 and browser.js("document.querySelectorAll('#print-sheet li.action').length") > 0)
        browser.send("Emulation.setEmulatedMedia", media="print")
        view = browser.js("""(function(){
            var sheet = document.querySelector('#print-sheet'), style = getComputedStyle(sheet);
            var hidden = ['header', 'main', 'footer'].every(function (s) { return getComputedStyle(document.querySelector(s)).display === 'none'; });
            return {shown: style.display !== 'none', hidden: hidden, ink: style.color, paper: getComputedStyle(document.body).backgroundColor,
                    actions: sheet.querySelectorAll('li.action').length, withWhy: sheet.querySelectorAll('li.action .why').length, text: sheet.textContent};
        })()""")
        check("in print the page shows only the sheet", view["shown"] and view["hidden"])
        check("black on white", view["ink"] == "rgb(0, 0, 0)" and view["paper"] in ("rgb(255, 255, 255)", "rgba(0, 0, 0, 0)"), "%s on %s" % (view["ink"], view["paper"]))
        sheet_text = view["text"]
        wanted = ["Monday sheet,", "Can we pack the plan?", "Revenue at risk", "Top 10 actions", "Orders that will miss their promise", "Suppliers to call", "Lots expiring first", "Lots on hold", "Humidity"]
        missing = [w for w in wanted if w not in sheet_text]
        check("the sheet has the title, the question, the actions, suppliers, lots, holds and humidity", not missing, "missing: %s" % missing if missing else "")
        check("ten actions, each with its Why line", view["actions"] == 10 and view["withWhy"] == 10, "%d actions, %d reasons" % (view["actions"], view["withWhy"]))
        for name, width, height in (("A4", 8.27, 11.69), ("Letter", 8.5, 11)):
            pdf = base64.b64decode(browser.send("Page.printToPDF", paperWidth=width, paperHeight=height, printBackground=True)["data"])
            pages = len(re.findall(rb"/Type\s*/Page(?![A-Za-z])", pdf))
            check("the sheet fits one %s page" % name, pages == 1, "%d page(s)" % pages)
        browser.send("Emulation.setEmulatedMedia", media="")

        check_phone(browser)
    finally:
        browser.close()
        # leave the stack as it was found
        for hold in api("holds")["holds"][held_before:]:
            api("holds/" + hold["lotId"], method="DELETE")
    ok = all(results)
    print("BROWSER CHECK %s: %d of %d" % ("PASSED" if ok else "FAILED", sum(results), len(results)))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
