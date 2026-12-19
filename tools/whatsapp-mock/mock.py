#!/usr/bin/env python3
"""A stand-in for the WhatsApp Business Cloud API, for demos and tests. Standard library only.

  POST /v23.0/<phone number id>/messages   the send endpoint, answers like the real one
  GET  /                                    a chat page that plays Sam's phone. /?number=<digits> plays
                                            the phone of another number, /?view=both shows Sam's
                                            phone and the deputy's side by side
  GET  /api/messages?number=...             what was sent to and by a number
  POST /api/reply  {"text": "..."}          types a reply: posted to the webhook in the Cloud API
                                            payload format, signed with the app secret
  POST /api/tap {"id": "<message id>", "choice": "<button id or row id>"}
                                            taps a reply button, a list row or the button of a template:
                                            posted to the webhook as the Cloud API sends it, with the id
                                            of the message in context. A message takes one tap
  POST /api/clear                           empties the chat
A message to a number that starts with 999000 and ends in an error code (999000131030, 999000190) is
refused with that Cloud API error.

Messages live in memory only. A text starting with "mock:busy-once" gets one HTTP 503 first, so
the retry of the sender can be tried.
"""
import hashlib
import hmac
import itertools
import json
import os
import sys
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

PORT = int(os.environ.get("PORT", "8080"))
SAM = os.environ.get("SAM_NUMBER", "000000000001")
PHONE_ID = os.environ.get("PHONE_NUMBER_ID", "000000000000000")
TOKEN = os.environ.get("ACCESS_TOKEN", "mock-access-token")
SECRET = os.environ.get("APP_SECRET", "mock-app-secret")
DEPUTY = os.environ.get("DEPUTY_NUMBER", "000000000003")
WEBHOOK = os.environ.get("WEBHOOK_URL", "http://sco:52773/monday-rush-whatsapp/webhook")
# a proxy may serve the stand-in under a path such as /standin/ and pass it on as it is: this is taken off the front
PREFIX = "/" + os.environ.get("PATH_PREFIX", "").strip("/") if os.environ.get("PATH_PREFIX", "").strip("/") else ""


class Chat:
    def __init__(self):
        self.lock = threading.Lock()
        self.messages = []
        self.refused = set()
        # ids must not repeat after a restart, the receiver remembers them
        self.numbers = itertools.count(int(time.time() * 1000))

    def new_id(self):
        return "wamid.mock.%d" % next(self.numbers)

    def add(self, **message):
        with self.lock:
            message["at"] = time.strftime("%H:%M:%S", time.gmtime())
            self.messages.append(message)
            del self.messages[:-200]
        return message

    def of(self, number):
        with self.lock:
            return [m for m in self.messages if m["number"] == number]


# the texts of a few Cloud API errors, as Meta words them
ERRORS = {
    131030: "(#131030) Recipient phone number not in allowed list",
    131047: "Re-engagement message: more than 24 hours have passed since the customer last replied",
    131026: "Message undeliverable",
    131009: "(#131009) Parameter value is not valid",
    190: "Error validating access token: Session has expired",
}


def error(status, message, kind="OAuthException", code=190, details=None):
    body = {"message": message, "type": kind, "code": code}
    if details:
        body["error_data"] = {"messaging_product": "whatsapp", "details": details}
    return status, {"error": body}


def invalid(details):
    """What the API answers for a message it cannot take."""
    return error(400, "(#131009) Parameter value is not valid", "OAuthException", 131009, details)


# the limits of the Cloud API for interactive messages
MAX_BODY, MAX_HEADER, MAX_FOOTER = 1024, 60, 60
MAX_BUTTONS, MAX_BUTTON_TITLE, MAX_ID = 3, 20, 256
MAX_ROWS, MAX_ROW_TITLE, MAX_ROW_DESCRIPTION, MAX_SECTION_TITLE, MAX_LIST_BUTTON = 10, 24, 72, 24, 20


def text_of(value, limit, name, required=False):
    """The text of a header, body or footer object, or an error text."""
    if value is None and not required:
        return "", None
    if not isinstance(value, dict) or not isinstance(value.get("text"), str) or (required and not value["text"].strip()):
        return "", "%s.text is required" % name
    if len(value["text"]) > limit:
        return "", "%s.text is longer than %d characters" % (name, limit)
    return value["text"], None


def interactive(body):
    """Checks an interactive message. Returns (error or None, the shown text, what to show)."""
    content = body.get("interactive")
    if not isinstance(content, dict) or content.get("type") not in ("button", "list"):
        return "interactive.type must be button or list", "", None
    text, problem = text_of(content.get("body"), MAX_BODY, "interactive.body", True)
    if problem:
        return problem, "", None
    header, problem = text_of(content.get("header"), MAX_HEADER, "interactive.header")
    if not problem:
        footer, problem = text_of(content.get("footer"), MAX_FOOTER, "interactive.footer")
    if problem:
        return problem, "", None
    action = content.get("action")
    if not isinstance(action, dict):
        return "interactive.action is required", "", None
    shown = {"type": content["type"], "header": header, "footer": footer}
    if content["type"] == "button":
        buttons = action.get("buttons")
        if not isinstance(buttons, list) or not buttons:
            return "interactive.action.buttons is required", "", None
        if len(buttons) > MAX_BUTTONS:
            return "interactive.action.buttons takes at most %d buttons, got %d" % (MAX_BUTTONS, len(buttons)), "", None
        seen, shown["buttons"] = set(), []
        for button in buttons:
            reply = button.get("reply") if isinstance(button, dict) else None
            if not isinstance(reply, dict) or button.get("type") != "reply" or not isinstance(reply.get("id"), str) or not reply["id"]:
                return "each button needs type reply and a reply with an id and a title", "", None
            title = reply.get("title")
            if not isinstance(title, str) or not title.strip():
                return "a button title is required", "", None
            if len(title) > MAX_BUTTON_TITLE:
                return "a button title is longer than %d characters: %s" % (MAX_BUTTON_TITLE, title), "", None
            if len(reply["id"]) > MAX_ID or reply["id"] in seen:
                return "a button id is longer than %d characters or used twice" % MAX_ID, "", None
            seen.add(reply["id"])
            shown["buttons"].append({"id": reply["id"], "title": title})
        return None, text, shown
    label = action.get("button")
    if not isinstance(label, str) or not label.strip() or len(label) > MAX_LIST_BUTTON:
        return "interactive.action.button is required, at most %d characters" % MAX_LIST_BUTTON, "", None
    sections = action.get("sections")
    if not isinstance(sections, list) or not sections:
        return "interactive.action.sections is required", "", None
    seen, total, shown["label"], shown["sections"] = set(), 0, label, []
    for section in sections:
        rows = section.get("rows") if isinstance(section, dict) else None
        if not isinstance(rows, list):
            return "each section needs rows", "", None
        title = section.get("title", "")
        if (len(sections) > 1 and not title) or not isinstance(title, str) or len(title) > MAX_SECTION_TITLE:
            return "a section title is required with more than one section, at most %d characters" % MAX_SECTION_TITLE, "", None
        shown_rows = []
        for row in rows:
            total += 1
            if total > MAX_ROWS:
                return "a list takes at most %d rows" % MAX_ROWS, "", None
            if not isinstance(row, dict) or not isinstance(row.get("id"), str) or not row["id"] or len(row["id"]) > 200 or row["id"] in seen:
                return "each row needs an id of at most 200 characters, used once", "", None
            seen.add(row["id"])
            if not isinstance(row.get("title"), str) or not row["title"].strip() or len(row["title"]) > MAX_ROW_TITLE:
                return "a row title is required, at most %d characters" % MAX_ROW_TITLE, "", None
            description = row.get("description", "")
            if not isinstance(description, str) or len(description) > MAX_ROW_DESCRIPTION:
                return "a row description is at most %d characters" % MAX_ROW_DESCRIPTION, "", None
            shown_rows.append({"id": row["id"], "title": row["title"], "description": description})
        shown["sections"].append({"title": title, "rows": shown_rows})
    if total < 1:
        return "a list needs at least one row", "", None
    return None, text, shown


def send(chat, phone_id, authorization, body):
    """The send endpoint. Returns (status, body)."""
    if authorization != "Bearer " + TOKEN:
        return error(401, "Invalid OAuth access token")
    if phone_id != PHONE_ID:
        return error(400, "Unknown phone number id", "GraphMethodException", 100)
    to = body.get("to") if isinstance(body, dict) else None
    if not isinstance(to, str) or body.get("messaging_product") != "whatsapp":
        return error(400, "to and messaging_product are required", "GraphMethodException", 100)
    # a number that starts with 999000 and ends in an error code answers with that error, to try the page's
    # plain words: 999000131030 is refused like a number that is not on Meta's test list
    if to.startswith("999000") and to[6:].isdigit():
        code = int(to[6:])
        return error(401 if code == 190 else 400, ERRORS.get(code, "Error code %d from the stand-in" % code),
                     "OAuthException" if code == 190 else "GraphMethodException", code)
    kind = body.get("type")
    if kind == "text" and isinstance(body.get("text"), dict) and body["text"].get("body"):
        text, template = body["text"]["body"], None
        if len(text) > 4096:
            return error(400, "text.body is longer than 4096 characters", "GraphMethodException", 100)
    elif kind == "interactive":
        problem, text, shown = interactive(body)
        if problem:
            return invalid(problem)
        message = chat.add(number=to, direction="toSam", text=text, template=None, id=chat.new_id(), interactive=shown, used=False)
        return 200, {"messaging_product": "whatsapp", "contacts": [{"input": to, "wa_id": to}],
                     "messages": [{"id": message["id"]}]}
    elif kind == "template" and isinstance(body.get("template"), dict) and body["template"].get("name"):
        template = body["template"]["name"]
        parts = body["template"].get("components", [])
        values = [p.get("text", "") for part in parts if part.get("type") == "body" for p in part.get("parameters", [])]
        text = " ".join(values)
        quick = None
        for part in parts:
            if part.get("type") != "button":
                continue
            payloads = [p.get("payload") for p in part.get("parameters", []) if p.get("type") == "payload"]
            if part.get("sub_type") != "quick_reply" or len(payloads) != 1 or not isinstance(payloads[0], str) \
                    or not payloads[0] or len(payloads[0]) > MAX_ID:
                return invalid("a template button needs sub_type quick_reply and one payload of at most %d characters" % MAX_ID)
            quick = payloads[0]
        if quick is not None:
            message = chat.add(number=to, direction="toSam", text=text, template=template, id=chat.new_id(),
                               interactive={"type": "template", "payload": quick, "title": quick.capitalize()}, used=False)
            return 200, {"messaging_product": "whatsapp", "contacts": [{"input": to, "wa_id": to}],
                         "messages": [{"id": message["id"]}]}
    else:
        return error(400, "unsupported message", "GraphMethodException", 100)
    if text.startswith("mock:busy-once") and text not in chat.refused:
        chat.refused.add(text)
        return error(503, "Service temporarily unavailable", "OAuthException", 2)
    message = chat.add(number=to, direction="toSam", text=text, template=template, id=chat.new_id())
    return 200, {"messaging_product": "whatsapp", "contacts": [{"input": to, "wa_id": to}],
                 "messages": [{"id": message["id"]}]}


def webhook_payload(number, text, message_id, fields=None):
    """One incoming message, shaped like a Cloud API webhook call. Text unless fields say what it is."""
    message = {"from": number, "id": message_id, "timestamp": str(int(time.time())), "type": "text", "text": {"body": text}}
    message.update(fields or {})
    return {"object": "whatsapp_business_account", "entry": [{"id": "0", "changes": [{"field": "messages", "value": {
        "messaging_product": "whatsapp",
        "metadata": {"display_phone_number": "0", "phone_number_id": PHONE_ID},
        "contacts": [{"profile": {"name": "Sam"}, "wa_id": number}],
        "messages": [message]}}]}]}


def signature(raw, secret=SECRET):
    return "sha256=" + hmac.new(secret.encode(), raw, hashlib.sha256).hexdigest()


def reply(chat, text, number=SAM, secret=SECRET, fields=None, url=None):
    """Sam types something, or taps something (fields). Returns the status the webhook answered with.
    url is another webhook on the same host and port, for a second production (samples/whatsapp-adapter)."""
    message = chat.add(number=number, direction="fromSam", text=text, template=None, id=chat.new_id())
    raw = json.dumps(webhook_payload(number, text, message["id"], fields)).encode("utf-8")
    request = urllib.request.Request(url or WEBHOOK, data=raw, method="POST", headers={
        "Content-Type": "application/json", "X-Hub-Signature-256": signature(raw, secret)})
    try:
        with urllib.request.urlopen(request, timeout=60) as answer:
            message["webhook"] = answer.status
    except urllib.error.HTTPError as failed:
        message["webhook"] = failed.code
    except OSError:
        message["webhook"] = 0
    return message["webhook"]


def tap(chat, message_id, choice, number=SAM):
    """Sam taps a button or a row of a message. Returns (status of the webhook or None, error text)."""
    with chat.lock:
        found = [m for m in chat.messages if m["id"] == message_id and m["direction"] == "toSam" and m.get("interactive")]
        if not found:
            return None, "no such message with buttons"
        target = found[0]
        if target.get("used"):
            return None, "this message has been answered already"
        shown, picked = target["interactive"], None
        if shown["type"] == "button":
            picked = next((b for b in shown["buttons"] if b["id"] == choice), None)
            fields = lambda p: {"type": "interactive", "interactive": {"type": "button_reply", "button_reply": {"id": p["id"], "title": p["title"]}}}
        elif shown["type"] == "list":
            picked = next((r for s in shown["sections"] for r in s["rows"] if r["id"] == choice), None)
            fields = lambda p: {"type": "interactive", "interactive": {"type": "list_reply", "list_reply": {"id": p["id"], "title": p["title"], "description": p["description"]}}}
        else:
            picked = {"id": shown["payload"], "title": shown["title"]} if choice == shown["payload"] else None
            fields = lambda p: {"type": "button", "button": {"payload": p["id"], "text": p["title"]}}
        if picked is None:
            return None, "that choice is not on the message"
        target["used"] = True
    extra = fields(picked)
    # the id of the message that was tapped, as the app sends it
    extra["context"] = {"from": PHONE_ID, "id": message_id}
    return reply(chat, picked["title"], number, SECRET, extra), None


PAGE = """<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Sam's phone (stand-in)</title><link rel="icon" href="data:,">
<style>
body{font-family:system-ui,sans-serif;margin:0;background:#e9e4dc;color:#111;display:flex;flex-direction:column;height:100vh}
header{background:#1f4e5f;color:#fff;padding:10px 16px}header h1{font-size:17px;margin:0}header p{margin:2px 0 0;font-size:12px;opacity:.85}
#chat{flex:1;overflow:auto;padding:12px 16px;display:flex;flex-direction:column;gap:8px}
.m{max-width:min(640px,88%);padding:8px 10px;border-radius:8px;white-space:pre-wrap;font-size:14px;line-height:1.35;background:#fff;align-self:flex-start}
.fromSam{align-self:flex-end;background:#cfe9d9}.m small{display:block;color:#667;font-size:11px;margin-top:4px}
form{display:flex;gap:8px;padding:10px 16px;background:#f6f4f0}input{flex:1;padding:9px;font-size:15px}button{padding:9px 14px;font-size:14px}
.quick{display:flex;gap:6px;padding:8px 16px 0;background:#f6f4f0;flex-wrap:wrap}
.opts{display:flex;flex-direction:column;gap:4px;margin-top:6px}.opts button{background:#fff;color:#0b6e8a;border:1px solid #c6d4d9;border-radius:6px;font-size:14px;padding:8px}
.opts button:disabled{color:#8a9499;background:#f0f0f0}
#sheet{position:fixed;inset:0;background:rgba(0,0,0,.4);display:none;align-items:flex-end;justify-content:center}#sheet.open{display:flex}
#sheet div.panel{background:#fff;width:min(560px,100%);max-height:80vh;overflow:auto;border-radius:12px 12px 0 0;padding:8px 12px 12px}
#sheet h2{font-size:15px;margin:6px 0}#sheet .row{display:block;width:100%;text-align:left;margin:4px 0;background:#fff;border:1px solid #c6d4d9;border-radius:6px}
#sheet .row small{display:block;color:#556;font-size:12px}
</style></head><body>
<header><h1>Sam's phone (stand-in)</h1><p>Not WhatsApp. A local test page for the WhatsApp Business Cloud API calls of Monday Rush.</p></header>
<div id="chat" aria-live="polite"></div>
<div class="quick"><button type="button">BRIEF</button><button type="button">ACTIONS</button><button type="button">APPROVE 1</button><button type="button">UNDO</button><button type="button">LOG</button><button type="button">HELP</button></div>
<div id="sheet" role="dialog" aria-label="Choose"><div class="panel"></div></div>
<form id="say"><input id="text" autocomplete="off" aria-label="Reply as Sam" placeholder="Reply as Sam"><button>Send</button></form>
<script src="chat.js"></script>
</body></html>
"""

# both phones side by side, for pictures and for showing the deputy flow: /?view=both
BOTH = """<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Both phones (stand-in)</title><link rel="icon" href="data:,">
<style>
body{font-family:system-ui,sans-serif;margin:0;background:#d9d3c8;height:100vh;display:flex;flex-direction:column}
h1{font-size:15px;margin:0;padding:8px 16px;background:#13303b;color:#fff;font-weight:600}
.phones{flex:1;display:flex;gap:12px;padding:12px;min-height:0}
.phones section{flex:1;display:flex;flex-direction:column;min-width:0}
.phones h2{font-size:13px;margin:0 0 6px}
iframe{flex:1;border:0;border-radius:10px;background:#fff;box-shadow:0 1px 4px rgba(0,0,0,.3)}
@media (max-width:700px){.phones{flex-direction:column}}
</style></head><body>
<h1>Sam's phone and the deputy's phone (stand-in, not WhatsApp)</h1>
<div class="phones">
<section><h2>Sam</h2><iframe src="./" title="Sam's phone"></iframe></section>
<section><h2>Deputy</h2><iframe src="./?number=%s" title="Deputy's phone"></iframe></section>
</div></body></html>
"""

SCRIPT = """'use strict';
var chat = document.querySelector('#chat'), shown = '';
// /?number=<digits> plays the phone of another number, for instance a deputy
var other = new URLSearchParams(location.search).get('number');
if (other) {
  document.querySelector('h1').textContent = 'Phone of ...' + other.slice(-4) + ' (stand-in)';
  document.querySelector('#text').placeholder = 'Reply as this phone';
  document.querySelector('#text').setAttribute('aria-label', 'Reply as this phone');
}
function draw(list) {
  var key = JSON.stringify(list);
  if (key === shown) return;
  shown = key;
  chat.textContent = '';
  if (!list.length) chat.textContent = 'Nothing yet. Switch WhatsApp to mock on the Monday page, then type BRIEF.';
  list.forEach(function (m) {
    var box = document.createElement('div'), note = document.createElement('small');
    box.className = 'm ' + m.direction;
    box.textContent = m.text;
    note.textContent = m.at + ' UTC' + (m.template ? ', template ' + m.template : '') +
      (m.direction === 'fromSam' && m.webhook !== undefined && m.webhook !== 200 ? ', not accepted (' + m.webhook + '). Is the mode mock?' : '');
    box.appendChild(note);
    options(box, m);
    chat.appendChild(box);
  });
  chat.scrollTop = chat.scrollHeight;
}
function tapped(m, choice) {
  document.querySelector('#sheet').className = '';
  return fetch('api/tap', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ id: m.id, choice: choice, from: other || undefined }) }).then(poll);
}
function option(box, m, label, choice, action) {
  var b = document.createElement('button');
  b.type = 'button';
  b.textContent = label;
  b.disabled = !!m.used;
  b.addEventListener('click', action || function () { tapped(m, choice); });
  box.appendChild(b);
}
function sheet(m) {
  var panel = document.querySelector('#sheet .panel'), title = document.createElement('h2');
  panel.textContent = '';
  title.textContent = m.interactive.header || m.interactive.label;
  var heading = title.textContent;
  panel.appendChild(title);
  m.interactive.sections.forEach(function (section) {
    if (section.title && section.title !== heading) { var h = document.createElement('h2'); h.textContent = section.title; panel.appendChild(h); }
    section.rows.forEach(function (row) {
      var b = document.createElement('button'), d = document.createElement('small');
      b.type = 'button';
      b.className = 'row';
      b.textContent = row.title;
      d.textContent = row.description;
      b.appendChild(d);
      b.addEventListener('click', function () { tapped(m, row.id); });
      panel.appendChild(b);
    });
  });
  var close = document.createElement('button');
  close.type = 'button';
  close.textContent = 'Close';
  close.addEventListener('click', function () { document.querySelector('#sheet').className = ''; });
  panel.appendChild(close);
  document.querySelector('#sheet').className = 'open';
}
function options(box, m) {
  var shown = m.interactive;
  if (!shown) return;
  if (shown.header) {
    var head = document.createElement('strong');
    head.textContent = shown.header;
    head.style.display = 'block';
    box.insertBefore(head, box.firstChild);
  }
  if (shown.footer) {
    var foot = document.createElement('div');
    foot.textContent = shown.footer;
    foot.style.cssText = 'color:#667;font-size:12px;margin-top:4px';
    box.appendChild(foot);
  }
  var opts = document.createElement('div');
  opts.className = 'opts';
  if (shown.type === 'button') shown.buttons.forEach(function (b) { option(opts, m, b.title, b.id); });
  else if (shown.type === 'list') option(opts, m, shown.label, '', function () { sheet(m); });
  else option(opts, m, shown.title, shown.payload);
  box.appendChild(opts);
}
function poll() { return fetch('api/messages' + (other ? '?number=' + encodeURIComponent(other) : '')).then(function (r) { return r.json(); }).then(draw).catch(function () {}); }
function say(text) {
  return fetch('api/reply', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(other ? { text: text, from: other } : { text: text }) }).then(poll);
}
document.querySelector('#say').addEventListener('submit', function (event) {
  event.preventDefault();
  var box = document.querySelector('#text'), text = box.value.trim();
  if (!text) return;
  box.value = '';
  say(text);
});
document.querySelectorAll('.quick button').forEach(function (b) { b.addEventListener('click', function () { say(b.textContent); }); });
setInterval(poll, 1000);
poll();
"""


def local(path):
    """the path without the prefix a proxy leaves on it"""
    if PREFIX and (path == PREFIX or path.startswith(PREFIX + "/")):
        path = path[len(PREFIX):] or "/"
    return path


class Handler(BaseHTTPRequestHandler):
    chat = Chat()

    def answer(self, status, body, kind="application/json"):
        raw = body.encode("utf-8") if isinstance(body, str) else json.dumps(body).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", kind + "; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self):
        url = urlparse(self.path)
        url = url._replace(path=local(url.path))
        if url.path == "/":
            if parse_qs(url.query).get("view") == ["both"]:
                self.answer(200, BOTH % DEPUTY, "text/html")
            else:
                self.answer(200, PAGE, "text/html")
        elif url.path == "/chat.js":
            self.answer(200, SCRIPT, "application/javascript")
        elif url.path == "/health":
            self.answer(200, {"status": "ok"})
        elif url.path == "/api/messages":
            self.answer(200, self.chat.of(parse_qs(url.query).get("number", [SAM])[0]))
        else:
            self.answer(404, {"error": "not found"})

    def do_POST(self):
        path = local(urlparse(self.path).path)
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(min(length, 1000000))
        # forms on other web sites cannot send this type, so they cannot type as Sam
        if self.headers.get("Content-Type", "").split(";")[0].strip() != "application/json":
            return self.answer(400, {"error": "send application/json"})
        try:
            body = json.loads(raw.decode("utf-8") or "{}")
        except ValueError:
            return self.answer(400, {"error": "not JSON"})
        parts = path.strip("/").split("/")
        if len(parts) == 3 and parts[2] == "messages":
            return self.answer(*send(self.chat, parts[1], self.headers.get("Authorization"), body))
        if path == "/api/reply" and isinstance(body.get("text"), str) and body["text"]:
            # "from" and "secret" let the checks play a stranger or a forger, "webhook" another web application of the same host
            other = body.get("webhook")
            if other and urlparse(str(other)).netloc != urlparse(WEBHOOK).netloc:
                return self.answer(400, {"error": "webhook must be on the same host and port as WEBHOOK_URL"})
            status = reply(self.chat, body["text"], str(body.get("from") or SAM), str(body.get("secret") or SECRET), url=other)
            return self.answer(200, {"webhook": status})
        if path == "/api/tap" and isinstance(body.get("id"), str) and isinstance(body.get("choice"), str):
            status, problem = tap(self.chat, body["id"], body["choice"], str(body.get("from") or SAM))
            if problem:
                return self.answer(400, {"error": problem})
            return self.answer(200, {"webhook": status})
        if path == "/api/clear":
            with self.chat.lock:
                self.chat.messages.clear()
            return self.answer(200, {"status": "ok"})
        self.answer(404, {"error": "not found"})

    def log_message(self, fmt, *args):
        # the chat page polls every second, only the writes are worth a line
        if self.command == "POST":
            sys.stderr.write("%s\n" % (fmt % args))


def main():
    server = ThreadingHTTPServer(("0.0.0.0", PORT), Handler)
    print("WhatsApp stand-in on port %d, webhook %s" % (PORT, WEBHOOK), flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
