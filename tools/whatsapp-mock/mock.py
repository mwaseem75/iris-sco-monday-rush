#!/usr/bin/env python3
"""A stand-in for the WhatsApp Business Cloud API, for demos and tests. Standard library only.

  POST /v23.0/<phone number id>/messages   the send endpoint, answers like the real one
  GET  /                                    a chat page that plays Sam's phone
  GET  /api/messages?number=...             what was sent to and by a number
  POST /api/reply  {"text": "..."}          types a reply: posted to the webhook in the Cloud API
                                            payload format, signed with the app secret
  POST /api/clear                           empties the chat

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
WEBHOOK = os.environ.get("WEBHOOK_URL", "http://sco:52773/monday-rush-whatsapp/webhook")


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


def error(status, message, kind="OAuthException", code=190):
    return status, {"error": {"message": message, "type": kind, "code": code}}


def send(chat, phone_id, authorization, body):
    """The send endpoint. Returns (status, body)."""
    if authorization != "Bearer " + TOKEN:
        return error(401, "Invalid OAuth access token")
    if phone_id != PHONE_ID:
        return error(400, "Unknown phone number id", "GraphMethodException", 100)
    to = body.get("to") if isinstance(body, dict) else None
    if not isinstance(to, str) or body.get("messaging_product") != "whatsapp":
        return error(400, "to and messaging_product are required", "GraphMethodException", 100)
    kind = body.get("type")
    if kind == "text" and isinstance(body.get("text"), dict) and body["text"].get("body"):
        text, template = body["text"]["body"], None
        if len(text) > 4096:
            return error(400, "text.body is longer than 4096 characters", "GraphMethodException", 100)
    elif kind == "template" and isinstance(body.get("template"), dict) and body["template"].get("name"):
        template = body["template"]["name"]
        values = [p.get("text", "") for part in body["template"].get("components", []) for p in part.get("parameters", [])]
        text = " ".join(values)
    else:
        return error(400, "unsupported message", "GraphMethodException", 100)
    if text.startswith("mock:busy-once") and text not in chat.refused:
        chat.refused.add(text)
        return error(503, "Service temporarily unavailable", "OAuthException", 2)
    message = chat.add(number=to, direction="toSam", text=text, template=template, id=chat.new_id())
    return 200, {"messaging_product": "whatsapp", "contacts": [{"input": to, "wa_id": to}],
                 "messages": [{"id": message["id"]}]}


def webhook_payload(number, text, message_id):
    """One incoming text message, shaped like a Cloud API webhook call."""
    return {"object": "whatsapp_business_account", "entry": [{"id": "0", "changes": [{"field": "messages", "value": {
        "messaging_product": "whatsapp",
        "metadata": {"display_phone_number": "0", "phone_number_id": PHONE_ID},
        "contacts": [{"profile": {"name": "Sam"}, "wa_id": number}],
        "messages": [{"from": number, "id": message_id, "timestamp": str(int(time.time())),
                      "type": "text", "text": {"body": text}}]}}]}]}


def signature(raw, secret=SECRET):
    return "sha256=" + hmac.new(secret.encode(), raw, hashlib.sha256).hexdigest()


def reply(chat, text, number=SAM, secret=SECRET):
    """Sam types something. Returns the status the webhook answered with."""
    message = chat.add(number=number, direction="fromSam", text=text, template=None, id=chat.new_id())
    raw = json.dumps(webhook_payload(number, text, message["id"])).encode("utf-8")
    request = urllib.request.Request(WEBHOOK, data=raw, method="POST", headers={
        "Content-Type": "application/json", "X-Hub-Signature-256": signature(raw, secret)})
    try:
        with urllib.request.urlopen(request, timeout=60) as answer:
            message["webhook"] = answer.status
    except urllib.error.HTTPError as failed:
        message["webhook"] = failed.code
    except OSError:
        message["webhook"] = 0
    return message["webhook"]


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
</style></head><body>
<header><h1>Sam's phone (stand-in)</h1><p>Not WhatsApp. A local test page for the WhatsApp Business Cloud API calls of Monday Rush.</p></header>
<div id="chat" aria-live="polite"></div>
<div class="quick"><button type="button">BRIEF</button><button type="button">ACTIONS</button><button type="button">APPROVE 1</button><button type="button">UNDO</button><button type="button">LOG</button><button type="button">HELP</button></div>
<form id="say"><input id="text" autocomplete="off" aria-label="Reply as Sam" placeholder="Reply as Sam"><button>Send</button></form>
<script src="chat.js"></script>
</body></html>
"""

SCRIPT = """'use strict';
var chat = document.querySelector('#chat'), shown = '';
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
    chat.appendChild(box);
  });
  chat.scrollTop = chat.scrollHeight;
}
function poll() { return fetch('api/messages').then(function (r) { return r.json(); }).then(draw).catch(function () {}); }
function say(text) {
  return fetch('api/reply', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ text: text }) }).then(poll);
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
        if url.path == "/":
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
        path = urlparse(self.path).path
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
            # "from" and "secret" let the checks play a stranger or a forger
            status = reply(self.chat, body["text"], str(body.get("from") or SAM), str(body.get("secret") or SECRET))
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
