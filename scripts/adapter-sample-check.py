#!/usr/bin/env python3
"""The part of scripts/adapter-sample-check that talks HTTP: waits for the text the sample operation sent,
tries the verify call of the sample webhook, plays an inbound message from the stand-in and waits for the echo.
Arguments: stand-in address, web server address, the number that writes."""
import json
import sys
import time
import urllib.error
import urllib.request

mock, base, number = sys.argv[1:4]


def messages():
    with urllib.request.urlopen(mock + "/api/messages", timeout=30) as reply:
        return [m["text"] for m in json.load(reply) if m["direction"] == "toSam"]


def wait_for(text, seconds=45):
    end = time.time() + seconds
    while time.time() < end:
        if text in messages():
            return True
        time.sleep(0.5)
    return False


def fail(text):
    print("  " + text, file=sys.stderr)
    sys.exit(1)


if not wait_for("Sample hello"):
    fail("the text sent through the operation did not reach the stand-in: " + repr(messages()))
print("  the stand-in got: Sample hello")

# the handshake of the webhook first: the verify token of the stand-in's fixed entry
try:
    with urllib.request.urlopen(base + "/sample-whatsapp/webhook?hub.mode=subscribe&hub.verify_token=mock-verify-token&hub.challenge=12345", timeout=30) as reply:
        challenge = reply.read().decode().strip()
except urllib.error.HTTPError as failed:
    fail("the verify call of the sample webhook answered %d" % failed.code)
if challenge != "12345":
    fail("the verify call answered " + repr(challenge))
print("  the verify call of the webhook printed 12345")

body = json.dumps({"text": "echo me", "from": number, "webhook": "http://sco:52773/sample-whatsapp/webhook"}).encode()
with urllib.request.urlopen(urllib.request.Request(mock + "/api/reply", data=body, headers={"Content-Type": "application/json"}), timeout=60) as reply:
    status = json.load(reply)["webhook"]
if status != 200:
    fail("the webhook answered %s" % status)
if not wait_for("You wrote: echo me"):
    fail("no echo arrived: " + repr(messages()))
print("  the echo arrived: You wrote: echo me")
