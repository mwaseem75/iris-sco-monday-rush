#!/usr/bin/env python3
"""Makes the pictures and the GIF of "Sam's morning, step by step" (docs/img/story-*.png and sams-monday.gif).

    python scripts/make-story-images.py

It plays the morning of scripts/sams-monday.py on the stand-in, one tap at a time as Sam would, and takes a
picture of the phone page at each step: the briefing, the list, the action card, the confirmation, the
reminder, the deputy's phone and the board. Needs the running stack, the same browser as
scripts/browser-check.py, and Pillow for the smaller files and the GIF.

It starts with scripts/demo-reset, pauses the 10 minute sync task, and ends with another demo-reset,
with WhatsApp off and decision requests off. Do not run it on a stack someone is using.
"""
import base64
import importlib.util
import io
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))

spec = importlib.util.spec_from_file_location("screenshots", os.path.join(HERE, "screenshots.py"))
shots = importlib.util.module_from_spec(spec)
spec.loader.exec_module(shots)
bc, api, mock, OUT, MOCK = shots.bc, shots.api, shots.mock, shots.OUT, shots.MOCK

try:
    from PIL import Image
except ImportError:
    sys.exit("this script needs Pillow (pip install pillow); the project itself does not")

DEPUTY = "000000000003"
LIMIT = 150 * 1024
frames = []


def phone_size(shooter):
    shooter.b.send("Emulation.setDeviceMetricsOverride", width=420, height=860, deviceScaleFactor=2, mobile=True)


def snap(shooter):
    data = base64.b64decode(shooter.b.send("Page.captureScreenshot", format="png", fromSurface=True)["data"])
    return Image.open(io.BytesIO(data)).convert("RGB")


def save(picture, name):
    """a palette PNG, fewer colours and then a smaller picture until it is under the limit"""
    path = os.path.join(OUT, name + ".png")
    for colors in (128, 64, 32):
        picture.quantize(colors=colors, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE).save(path, optimize=True)
        if os.path.getsize(path) <= LIMIT:
            break
    else:
        small = picture.resize((picture.width * 3 // 4, picture.height * 3 // 4), Image.LANCZOS)
        small.quantize(colors=64, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE).save(path, optimize=True)
    print("wrote docs/img/%s.png (%d KB)" % (name, os.path.getsize(path) // 1024))


def frame(shooter, seconds):
    frames.append((snap(shooter), seconds))


def wait(shooter, condition, seconds=60, what=""):
    if not shooter.b.wait(condition, seconds):
        raise SystemExit("the page never showed: " + (what or condition))
    time.sleep(0.5)


def button(label, last=True):
    """the JavaScript that finds the newest enabled button of the chat with this text"""
    return "[...document.querySelectorAll('.opts button:not(:disabled)')].filter(b => b.textContent === %s)%s" % (
        bc.json.dumps(label), ".pop()" if last else "")


def click(shooter, label):
    wait(shooter, button(label, False) + ".length > 0", 60, "a button " + label)
    shooter.b.js(button(label) + ".click()")


def make_gif(path="sams-monday.gif"):
    width = 360
    pictures = []
    for picture, seconds in frames:
        height = round(picture.height * width / picture.width)
        pictures.append((picture.resize((width, height), Image.LANCZOS), seconds))
    # one palette made from all frames keeps the colours steady
    stack = Image.new("RGB", (width, sum(p.height for p, _ in pictures)))
    top = 0
    for picture, _ in pictures:
        stack.paste(picture, (0, top))
        top += picture.height
    palette = stack.quantize(colors=96, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
    converted = [p.quantize(palette=palette, dither=Image.Dither.NONE) for p, _ in pictures]
    target = os.path.join(OUT, path)
    converted[0].save(target, save_all=True, append_images=converted[1:], duration=[int(s * 1000) for _, s in pictures],
                      loop=0, optimize=True, disposal=1)
    print("wrote docs/img/%s (%d KB, %d frames, %.1f s)" % (path, os.path.getsize(target) // 1024, len(frames), sum(s for _, s in frames)))


def main():
    own = not os.environ.get("MR_SYNC_PAUSED")
    if own and not bc.sync_task("Pause"):
        print("note: could not pause the sync task")
        own = False
    shooter = None
    try:
        shots.demo_reset()
        shooter = shots.Shooter()
        story(shooter)
    finally:
        if shooter:
            shooter.close()
        try:
            api("whatsapp/settings", {"mode": "off", "decisionRequests": False, "reminderSeconds": 0, "escalateSeconds": 0,
                                      "deputyNumber": "", "template": "", "templateButton": ""})
            mock("/api/clear", {})
        except Exception as problem:
            print("could not put the settings back: %s" % problem)
        shots.demo_reset()
        if own and not bc.sync_task("Resume"):
            print("The sync task could not be resumed. Run scripts/sync-task.sh resume.")
    return 0


def story(shooter):
    os.makedirs(OUT, exist_ok=True)
    mock("/api/clear", {})
    api("whatsapp/settings", {"mode": "mock", "template": "monday_briefing", "templateButton": "Start"})
    phone_size(shooter)
    shooter.b.send("Page.navigate", url=MOCK + "/")
    wait(shooter, "document.readyState === 'complete'", 30)
    time.sleep(1)
    frame(shooter, 1.5)

    # 1. the briefing arrives as a template with a Start button
    api("whatsapp/briefing", {})
    wait(shooter, button("Start", False) + ".length > 0", 60, "the briefing")
    save(snap(shooter), "story-1-briefing")
    frame(shooter, 2.5)

    # 2. Start opens the list, Choose shows the rows
    click(shooter, "Start")
    time.sleep(0.4)
    frame(shooter, 1.5)
    wait(shooter, button("Choose", False) + ".length > 0", 60, "the list")
    frame(shooter, 2)
    shooter.b.js(button("Choose") + ".click()")
    wait(shooter, "document.querySelectorAll('#sheet.open .row').length > 0", 30, "the rows")
    picture = snap(shooter)
    save(picture, "story-2-menu")
    frames.append((picture, 2.5))

    # 3. the Dark Chocolate Santas reorder, as an action card with three buttons
    shooter.b.js("""(function () {
        var rows = [...document.querySelectorAll('#sheet .row')];
        var row = rows.filter(r => /Reorder/.test(r.textContent) && /Dark Chocolate Santas/.test(r.textContent))[0] || rows[0];
        row.click();
    })()""")
    wait(shooter, button("Approve", False) + ".length > 0", 60, "the action card")
    picture = snap(shooter)
    save(picture, "story-3-card")
    frames.append((picture, 2.5))

    # 4. Approve: the confirmation with Undo and Next action
    shooter.b.js(button("Approve") + ".click()")
    time.sleep(0.4)
    frame(shooter, 1.5)
    wait(shooter, button("Undo", False) + ".length > 0 && " + button("Next action", False) + ".length > 0", 60, "the confirmation")
    picture = snap(shooter)
    save(picture, "story-4-approved")
    frames.append((picture, 3))
    # Next action: the list again, without the action that was just decided
    shooter.b.js(button("Next action") + ".click()")
    wait(shooter, "[...document.querySelectorAll('.opts button')].filter(b => b.textContent === 'Choose' && !b.disabled).length > 0", 60, "the next list")
    frame(shooter, 2)
    shooter.b.js(button("Choose") + ".click()")
    wait(shooter, "document.querySelectorAll('#sheet.open .row').length > 0", 30, "the rows of the next list")
    frame(shooter, 2.5)

    # 8. the board: the approved action in the list of decisions
    shooter.size(1440, 900)
    shooter.open_ready()
    # the Approved part of the decisions panel scrolls inside it: bring its heading to the top, then cut it
    # out of a picture of the window
    wait(shooter, "document.querySelectorAll('#approved li:not(.empty)').length > 0", 60, "the approved action on the board")
    shooter.b.js("document.querySelector('#approved').previousElementSibling.scrollIntoView({block: 'start'})")
    time.sleep(1)
    box = shooter.b.js("""(function () {
        var h = document.querySelector('#approved').previousElementSibling.getBoundingClientRect();
        var list = document.querySelector('#approved').getBoundingClientRect();
        var panel = document.querySelector('#approved').closest('.scroll').getBoundingClientRect();
        return {x: panel.left, y: h.top, width: panel.width, height: Math.min(list.bottom, panel.bottom) - h.top};
    })()""")
    window = snap(shooter)
    x, y = max(0, int(box["x"]) - 8), max(0, int(box["y"]) - 8)
    save(window.crop((x, y, min(window.width, x + int(box["width"]) + 16), min(window.height, y + int(box["height"]) + 16))), "story-8-board")
    phone_size(shooter)
    shooter.b.send("Page.navigate", url=MOCK + "/")
    wait(shooter, "document.readyState === 'complete'", 30)

    # 5. a severity 1 action nobody answers: the reminder, then the deputy
    api("whatsapp/settings", {"decisionRequests": True, "reminderSeconds": 8, "escalateSeconds": 18, "deputyNumber": DEPUTY})
    api("whatsapp/alerts", {})
    wait(shooter, "[...document.querySelectorAll('.m')].some(m => m.textContent.indexOf('Reminder: ') === 0)", 90, "the reminder")
    save(snap(shooter), "story-5-reminder")

    # 6. the deputy's phone: a plain text, no buttons, with what to reply
    shooter.b.send("Page.navigate", url=MOCK + "/?number=" + DEPUTY)
    wait(shooter, "[...document.querySelectorAll('.m')].some(m => m.textContent.indexOf('Sam has not decided yet: ') === 0)", 90, "the deputy text")
    text = shooter.b.js("[...document.querySelectorAll('.m')].filter(m => m.textContent.indexOf('Sam has not decided yet: ') === 0)[0].textContent")
    save(snap(shooter), "story-6-deputy")

    # 7. the deputy answers with the words of the text
    import re
    reply = re.search(r"(APPROVE:[\w.-]+)", text)
    if not reply:
        raise SystemExit("the deputy text does not say what to reply: " + text)
    mock("/api/reply", {"text": reply.group(1), "from": DEPUTY})
    wait(shooter, "[...document.querySelectorAll('.m.toSam')].some(m => m.textContent.indexOf('Approved: ') === 0)", 60, "the answer to the deputy")
    save(snap(shooter), "story-7-deputy-approved")
    make_gif()


if __name__ == "__main__":
    sys.exit(main())
