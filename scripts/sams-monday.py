#!/usr/bin/env python3
"""Sam's Monday morning, played on the WhatsApp stand-in: the briefing with its Start button, the menu, a few
decisions, an undo, a severity 1 action nobody answers (reminder, then the deputy on a second phone), and the
questions at the end. Starts from the default data and puts everything back. Run it through
scripts/sams-monday.sh or scripts/sams-monday.ps1.

  --fast    shorter timers (6 and 12 seconds instead of 15 and 30)
  --check   no narration and the short path (no what-if, log, changes or orders questions): one line,
            exit code 0 when the end state is as expected, 1 when not
  --no-reset  do not reset first, for a caller that has just done it (verify)
  --keep    leave the chats and settings as they are at the end, for a picture. Reset by hand afterwards

Nothing here talks to WhatsApp. The phones are the stand-in on port 8089.
"""
import base64
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request

BASE = os.environ.get("MR_BASE_URL", "http://localhost:52773")
MOCK = os.environ.get("MR_MOCK_URL", "http://localhost:8089")
AUTH = "Basic " + base64.b64encode((os.environ.get("SCO_USER", "superuser") + ":" + os.environ.get("SCO_PASSWORD", "SYS")).encode()).decode()
DEPUTY = "000000000003"
FAST = "--fast" in sys.argv
CHECK = "--check" in sys.argv
REMINDER, ESCALATE = (6, 12) if FAST else (15, 30)
STARTED = time.time()
problems = []


def api(path, body=None):
    request = urllib.request.Request(BASE + "/monday-rush/" + path, data=None if body is None else json.dumps(body).encode(),
                                     headers={"Authorization": AUTH, "Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=300) as reply:
        return json.loads(reply.read().decode())


def mock(path, body=None):
    request = urllib.request.Request(MOCK + path, data=None if body is None else json.dumps(body).encode(),
                                     headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=120) as reply:
        return json.loads(reply.read().decode())


def say(who, text):
    if CHECK:
        return
    elapsed = int(time.time() - STARTED)
    print("  %02d:%02d  %-13s %s" % (elapsed // 60, elapsed % 60, who, text), flush=True)


def step(number, title):
    if not CHECK:
        print("\n%d. %s" % (number, title), flush=True)


def expect(ok, what):
    if not ok:
        problems.append(what)
        say("CHECK FAILED", what)


def to_phone(number=None):
    path = "/api/messages" + ("?number=" + number if number else "")
    return [m for m in mock(path) if m["direction"] == "toSam"]


def describe(message):
    text = " / ".join(line for line in message["text"].splitlines() if line)
    shown = message.get("interactive") or {}
    if shown.get("type") == "button":
        text += "  [buttons: " + " | ".join(b["title"] for b in shown["buttons"]) + "]"
    elif shown.get("type") == "list":
        text += "  [list, %d rows: %s]" % (sum(len(s["rows"]) for s in shown["sections"]), " | ".join(r["title"] for s in shown["sections"] for r in s["rows"]))
    elif shown.get("type") == "template":
        text += "  [template %s, button: %s]" % (message["template"], shown["title"])
    return text if len(text) < 330 else text[:327] + "..."


class Phone:
    """One stand-in phone. Everything that arrives is narrated as it comes; take() then picks the message a
    step is waiting for, so a reminder that lands in between does not get mistaken for an answer."""

    def __init__(self, name, number=None):
        self.name, self.number, self.shown, self.inbox = name, number, 0, []

    def fetch(self):
        got = to_phone(self.number)
        while len(got) > self.shown:
            message = got[self.shown]
            self.shown += 1
            self.inbox.append(message)
            say("Monday Rush", "to %s: %s" % (self.name, describe(message)))

    def take(self, wanted, wait=60):
        end = time.time() + wait
        while True:
            self.fetch()
            for message in self.inbox:
                if wanted(message):
                    self.inbox.remove(message)
                    return message
            if time.time() > end:
                expect(False, "nothing the step waited for arrived on %s's phone within %d seconds" % (self.name, wait))
                return {"text": "", "id": ""}
            time.sleep(0.4)

    def send(self, text):
        say(self.name, 'types "%s"' % text)
        mock("/api/reply", {"text": text, "from": self.number} if self.number else {"text": text})

    def types(self, text):
        self.send(text)
        return self.take(answer)

    def types_all(self, texts):
        """sends them one after the other, then reads the answers in the same order"""
        for text in texts:
            self.send(text)
        return [self.take(answer) for _ in texts]

    def taps(self, message, choice, label):
        say(self.name, "taps " + label)
        try:
            mock("/api/tap", {"id": message["id"], "choice": choice})
        except urllib.error.HTTPError as refused:
            expect(False, "tap on %s refused (%d)" % (label, refused.code))
            return {"text": "", "id": ""}
        return self.take(answer)


# ids of the actions that get a card of their own from a decision request, set when they start
requested = set()


def request_card(message):
    buttons = (message.get("interactive") or {}).get("buttons") or []
    return bool(buttons) and buttons[0]["id"][len("APPROVE:"):] in requested


def reminder(message):
    return message["text"].startswith("Reminder: ")


def answer(message):
    """a reply to what somebody typed or tapped, not a card, a reminder or a text of a decision request"""
    return not (request_card(message) or reminder(message) or message["text"].startswith("Sam has not decided yet: "))


def reset():
    if not os.environ.get("MR_RESET"):
        return  # the caller does the reset (verify)
    done = subprocess.run(os.environ["MR_RESET"], shell=True, capture_output=True, timeout=300)
    if done.returncode != 0:
        raise SystemExit("the demo reset failed: " + done.stdout.decode(errors="replace")[-300:])


def money(value):
    return "${:,.0f}".format(value)


def run():
    step(1, "Monday, 7:00. The default data, WhatsApp in mock mode, a deputy on a second phone")
    if "--no-reset" not in sys.argv:
        reset()
    mock("/api/clear", {})
    api("whatsapp/settings", {"mode": "mock", "decisionRequests": True, "reminderSeconds": REMINDER, "escalateSeconds": ESCALATE,
                              "deputyNumber": DEPUTY, "template": "monday_briefing", "templateButton": "Start"})
    api("reviewed", {})
    say("Setup", "mock mode on, decision requests on (reminder after %d s, deputy after %d s), deputy number ...%s" % (REMINDER, ESCALATE, DEPUTY[-4:]))
    say("Sam", "marks the plan as reviewed on the Monday page, to see later what changed")
    before = api("actions")
    waiting_before = [a for a in before["actions"] if a["decision"]["state"] == "undecided"]
    sam, deputy = Phone("Sam"), Phone("Deputy", DEPUTY)

    step(2, "The morning briefing arrives as a template with a Start button")
    api("whatsapp/briefing", {})
    template = sam.take(lambda m: m.get("template") == "monday_briefing")
    expect((template.get("interactive") or {}).get("type") == "template", "the briefing is a template with a button")

    step(3, "Sam taps Start, gets the menu and opens the first action")
    menu = sam.taps(template, "START", "Start")
    rows = ((menu.get("interactive") or {}).get("sections") or [{"rows": []}])[0]["rows"]
    expect(1 <= len(rows) <= 5, "the menu has 1 to 5 rows")
    first_id = rows[0]["id"][len("ACTION:"):] if rows else ""
    card = sam.taps(menu, rows[0]["id"], "the first row")
    first = next((a for a in before["actions"] if a["id"] == first_id), {})
    for line in (first.get("explain") or {}).get("lines", [])[:3]:
        say("Evidence", line)

    step(4, "Sam approves it. Meanwhile the alert check starts a decision request for each severity 1 action still waiting")
    confirm = sam.taps(card, "APPROVE:" + first_id, "Approve")
    expect("Approved: " in confirm["text"], "the approval is confirmed")
    requested.update(a["id"] for a in waiting_before if a["severity"] == 1 and a["id"] != first_id)
    started = api("whatsapp/alerts", {}).get("decisionRequests", 0)
    say("Monday Rush", "starts %d decision requests (the sync task runs this check every 10 minutes)" % started)
    expect(started == len(requested) and started >= 1, "a decision request starts for each severity 1 action that waits")

    step(5, "Sam keeps working: a second action is dismissed, a what-if is asked, the dismissal is taken back, the log is read")
    if CHECK:
        # the short path for verify: the same decisions, without the reading in between
        dismissed_id = next(a["id"] for a in waiting_before if a["severity"] == 2)
        sam.types("DISMISS:" + dismissed_id)
        undone = sam.types("UNDO")
    else:
        after = sam.taps(confirm, "NEXT", "Next action")
        rows = ((after.get("interactive") or {}).get("sections") or [{"rows": []}])[0]["rows"]
        pick = next((r for r in rows if "severity 2" in r["description"]), rows[-1] if rows else None)
        dismissed_id = pick["id"][len("ACTION:"):] if pick else ""
        card = sam.taps(after, pick["id"], "the row " + pick["title"]) if pick else {}
        sam.taps(card, "DISMISS:" + dismissed_id, "Dismiss")
        what_if, undone, log_text = sam.types_all(["WHATIF Cocoa Ridge 3", "UNDO", "LOG"])
    expect(undone["text"].startswith("Undone: Dismissed"), "UNDO takes the dismissal back")

    step(6, "The severity 1 actions nobody answered: a reminder for Sam, then the deputy is asked")
    for _ in range(started):
        sam.take(request_card)
    say("Sam", "is busy and leaves them alone")
    for _ in range(started):
        sam.take(reminder, wait=REMINDER + 30)
    asked = [deputy.take(lambda m: m["text"].startswith("Sam has not decided yet: "), wait=ESCALATE + 40) for _ in range(started)]
    deputy_ids = [m.group(1) for t in asked for m in [re.search(r"Reply APPROVE:(\S+?), ", t["text"])] if m]
    deputy.types_all(["APPROVE:" + action_id for action_id in deputy_ids])

    if not CHECK:
        step(7, "Sam asks what changed and what the store orders look like")
        sam.types_all(["CHANGES", "ORDERS"])

    # the end state, read the way the page reads it, before everything is put back
    actions = {a["id"]: a for a in api("actions")["actions"]}
    log = api("decisions")["decisions"]
    approved = [a for a in actions.values() if a["decision"]["state"] == "approved"]
    expect({a["id"] for a in approved} == {first_id, *deputy_ids}, "approved: Sam's first action and what the deputy approved")
    expect(len(deputy_ids) == started, "the deputy approved every action that was asked about")
    expect(actions.get(dismissed_id, {}).get("decision", {}).get("state") == "undecided", "the dismissed action is waiting again")
    expect(len(log) == 2 + started and all(e["channel"] == "phone" for e in log) and sum(1 for e in log if e["undone"]) == 1, "the log has every decision, all by phone, one undone")
    return {"approved": approved, "log": log, "waiting_total": sum(a["moneyAtStake"] for a in waiting_before), "started": started,
            "first": first_id, "deputy": deputy_ids}


def tell(summary):
    approved = summary["approved"]
    print("\nSummary")
    print("  Decisions in the log: %d (%d undone)" % (len(summary["log"]), sum(1 for e in summary["log"] if e["undone"])))
    for entry in reversed(summary["log"]):
        who = "the deputy" if entry["actionId"] in summary["deputy"] else "Sam"
        print("    %s  %-9s %s, %s, by %s%s" % (entry["time"][11:16], entry["decision"], entry["action"][:60], "phone", who, ", undone" if entry["undone"] else ""))
    print("  Approved: %d (Sam %d, the deputy %d). All of them through the phone, none through the page." % (
        len(approved), len(approved) - len(summary["deputy"]), len(summary["deputy"])))
    print("  Money at stake in the approved actions: %s of the %s that waited for a decision at the start." % (
        money(sum(a["moneyAtStake"] for a in approved)), money(summary["waiting_total"])))


def main():
    try:
        summary = run()
    except Exception as failure:
        problems.append("stopped: %s" % failure)
        summary = None
    finally:
        # everything back to the default data, WhatsApp off, no decisions, no timers, no deputy
        try:
            if "--keep" in sys.argv:
                raise StopIteration
            api("whatsapp/settings", {"mode": "off", "decisionRequests": False, "reminderSeconds": 0, "escalateSeconds": 0, "deputyNumber": "", "template": "", "templateButton": ""})
            mock("/api/clear", {})
            reset()
        except StopIteration:
            pass
        except Exception as failure:
            problems.append("could not put the stack back: %s" % failure)
    if summary and not CHECK:
        tell(summary)
    if CHECK:
        print("SAMS MONDAY " + ("OK: %d decisions, %d requests, the deputy approved %d" % (len(summary["log"]), summary["started"], len(summary["deputy"]))
                               if not problems else "FAILED: " + "; ".join(problems)))
    elif problems:
        print("\nProblems: " + "; ".join(problems))
    else:
        print("\nPut back: WhatsApp off, decision requests off, no timers, no deputy, default data.")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
