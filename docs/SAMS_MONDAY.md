# Sam's Monday

One script plays a whole Monday morning on the WhatsApp stand-in and tells it as a story, with the time,
who and what. It is the quickest way to see all of the WhatsApp side working together. Nothing here
talks to WhatsApp or Meta: the two phones are the local stand-in.

```bash
bash scripts/sams-monday.sh --fast        # about 80 seconds
powershell -ExecutionPolicy Bypass -File scripts\sams-monday.ps1 -Fast
```

Without `--fast` the timers are 15 and 30 seconds, so the reminder and the deputy come a little later.
The script resets to the default data first, and at the end puts everything back: WhatsApp off, decision
requests off, no timers, no deputy, default data. It pauses the sync task while it runs and resumes it.
Open http://localhost:8089/?view=both while it plays to watch both phones.

![Sam's phone and the deputy's phone after the morning](img/sams-monday.png)

*Both stand-in phones at the end of the morning: Sam's chat on the left, the deputy's on the right.*

## The story

1. **Set up.** Mock mode, decision requests on with a reminder after 6 seconds and the deputy after 12,
   and a second phone (`000000000003`) as the deputy. Sam marks the plan as reviewed on the page, so
   `CHANGES` has something to compare with later.
2. **The briefing.** It arrives as a template with a **Start** button, the way it has to outside the
   24-hour window.
3. **Start.** Sam taps it and gets the menu, a list of the top five actions. Sam opens the first row and
   reads the card and its evidence.
4. **First decision.** Sam taps **Approve**. The confirmation says what the SCO issue is now, and offers
   Undo and Next action. At this point the alert check runs, as the sync task does every 10 minutes, and
   starts a decision request for each severity 1 action still waiting.
5. **More work.** Sam dismisses a second action, asks `WHATIF Cocoa Ridge 3`, takes the dismissal back
   with `UNDO`, and reads `LOG`.
6. **Nobody answers.** Sam leaves the severity 1 actions alone. A reminder comes to Sam. Then the deputy
   gets a text with the action and what to reply, and approves each one from the second phone.
7. **The end.** Sam asks `CHANGES` and `ORDERS`, and the script prints a summary.

There are two severity 1 actions left at step 4 (the third is the one approved in step 4), so the deputy
decides two, not one.

## The transcript

A run with `--fast`, shortened. Times are minutes and seconds from the start, and wait for the stand-in.

```
1. Monday, 7:00. The default data, WhatsApp in mock mode, a deputy on a second phone
  00:06  Setup         mock mode on, decision requests on (reminder after 6 s, deputy after 12 s), deputy number ...0003
  00:06  Sam           marks the plan as reviewed on the Monday page, to see later what changed
2. The morning briefing arrives as a template with a Start button
  00:08  Monday Rush   to Sam: Monday briefing 2026-12-11: 1. Reorder 11,136 Dark Chocolate Santas (PART008); ...  [template monday_briefing, button: Start]
3. Sam taps Start, gets the menu and opens the first action
  00:08  Sam           taps Start
  00:12  Monday Rush   to Sam: Top actions at 2026-12-11. ...  [list, 5 rows: Order Dark Chocolate... | Order Gingerbread... | ...]
  00:12  Sam           taps the first row
  00:16  Monday Rush   to Sam: Reorder 11,136 Dark Chocolate Santas (PART008) / Why: ...  [buttons: Approve | Snooze 1 day | Dismiss]
  00:16  Evidence      Even if every open order arrives on time, Dark Chocolate Santas (PART008) is 11,136 units short from 2026-12-11.
  00:16  Evidence      Baskets held back by this part put $121,954.13 of revenue at risk.
4. Sam approves it. Meanwhile the alert check starts a decision request for each severity 1 action still waiting
  00:16  Sam           taps Approve
  00:20  Monday Rush   to Sam: Approved: Reorder 11,136 Dark Chocolate Santas (PART008). / SCO issue MR-REORDER-PART008 is now 'workflow action triggered'.  [buttons: Undo | Next action]
  00:21  Monday Rush   starts 2 decision requests
5. Sam keeps working ...
  00:33  Monday Rush   to Sam: Dismissed: Expedite Dark Chocolate Santas (PART008). / SCO issue MR-EXPEDITE-PART008 is now 'closed'.  [buttons: Undo | Next action]
  00:35  Sam           types "UNDO"
  00:41  Monday Rush   to Sam: Undone: Dismissed Expedite Dark Chocolate Santas (PART008) is waiting again.
6. The severity 1 actions nobody answered: a reminder for Sam, then the deputy is asked
  00:29  Monday Rush   to Sam: Reminder: Reorder 5,282 Gingerbread Cookies (10 ct) (PART004) is still waiting for your decision. Reply APPROVE:REORDER-PART004, ...
  00:55  Monday Rush   to Deputy: Sam has not decided yet: Reorder 5,282 Gingerbread Cookies (10 ct) (PART004) (severity 1, $65,203 at stake). Reply APPROVE:REORDER-PART004, ...
  00:58  Deputy        types "APPROVE:REORDER-PART004"
  01:04  Monday Rush   to Deputy: Approved: Reorder 5,282 Gingerbread Cookies (10 ct) (PART004). / SCO issue MR-REORDER-PART004 is now 'workflow action triggered'.  [buttons: Undo | Next action]
7. Sam asks what changed and what the store orders look like
  01:12  Monday Rush   to Sam: Since you marked the plan as reviewed ...: packable baskets 7,202 (0), revenue at risk $190,716 ($0). 3 decisions made.

Summary
  Decisions in the log: 4 (1 undone)
    approved  Reorder 11,136 Dark Chocolate Santas (PART008), phone, by Sam
    dismissed Expedite Dark Chocolate Santas (PART008), phone, by Sam, undone
    approved  Reorder 5,282 Gingerbread Cookies (10 ct) (PART004), phone, by the deputy
    approved  8 shipments from Cocoa Ridge Chocolatiers are past their ETA, phone, by the deputy
  Approved: 3 (Sam 1, the deputy 2). All of them through the phone, none through the page.
  Money at stake in the approved actions: $194,856 of the $819,160 that waited for a decision at the start.
```

## Reading the summary

The money line is the money at stake in the actions that were approved, next to the money at stake in
everything that waited at the start. It is not a measured saving: approving an action starts it in SCO,
and the numbers move only when what it orders arrives. The script does not claim more than that.

## As a check

`scripts/sams-monday.sh --fast --check --no-reset` (`-Fast -Check -NoReset` in PowerShell) plays the
short path without narration: the briefing, Start, one approval, the decision requests, a dismiss with
its undo, the reminders, and the deputy's two approvals. It prints one line and exits with 0 when the
end state is as expected (the right decisions, all by phone, one undone, the deputy asked about every
action) and 1 when not. `scripts/verify.sh` and `scripts/verify.ps1` run it once, straight after a demo
reset, and then check that WhatsApp is off and nothing is left set.

See [WHATSAPP.md](WHATSAPP.md) for the commands and [WHATSAPP_SETUP.md](WHATSAPP_SETUP.md) for the live
setup. Sending to a real phone was verified live on Dec 18, 2026, receiving replies from Meta was not, and this scenario ran on the stand-in only.
