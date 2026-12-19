# Screenshots

All pictures are of the default data (11 December 2026, 21 days, `riskAdjusted`) in a 1440 by 900
browser, made by `python scripts/screenshots.py`. Run it again after a change to the page.

## The Monday page

![The top of the Monday page](img/monday-top.png)

The first action with its **Why** open: the reason, the money and the evidence lines.

![An action with its evidence](img/actions-why.png)

Decisions today: an approval typed on the phone, a dismissal that was taken back with **Undo**, and a snooze. Each line says what was decided, where, and whether it was undone; times are UTC.

![The decisions panel](img/decisions-today.png)

Suppliers, with on-time share, reliability score and the days to plan for in a bad week.

![The Suppliers table](img/suppliers.png)

Delivery slack: how many days each supplier can be late before a basket fails.

![Delivery slack](img/delivery-slack.png)

Store orders: a verdict for every open order.

![Store orders](img/monday-orders.png)

Lot `df50ef52` on hold: the banner with the plan change and **Release**, and the store orders that moved.

![A lot on hold](img/lots-hold.png)

"What changed since I last looked", after **Mark as reviewed** and a hold.

![What changed](img/what-changed.png)

The guided tour, one of nine steps.

![A tour step](img/tour-step.png)

The one-page print sheet.

![The print sheet](img/print-sheet.png)

The humidity alert on 8 December: the alert is open, as an SCO issue.

![The humidity alert](img/humidity-alert.png)

**Open Sam's phone**: the test chat beside the board, after one approval tapped on a button in it: the list, the action card and the confirmation with Undo and Next action.

![Sam's phone beside the board](img/monday-phone.png)

Dark colours and a phone width.

![Dark mode](img/monday-dark.png)
![Phone width](img/monday-mobile.png)

## Other pages

The self-check, 17 checks of the running app.

![The self-check page](img/selfcheck.png)

The API page (Swagger UI, bundled).

![The API page](img/api-docs.png)

WhatsApp for Sam in the local stand-in: the briefing, the `MENU` list and the action card with its three buttons.

![The stand-in chat](img/whatsapp-chat.png)

## Power BI

Taken by hand in Power BI Desktop on the default date. The report file is `bi/MondayRush.pbix`.

![Whom do I call?](img/powerbi-whom-to-call.png)
![What expires soon?](img/powerbi-what-expires.png)
![Can we pack the plan?](img/powerbi-can-we-pack.png)

## IRIS Analytics

The Monday Rush dashboard in the Analytics user portal, on the default date: six gauges on top (expired and expiring stock, late orders as a share and a count, supplier on-time share, humidity), then a chart and its numbers for expiring stock, late orders by basket, revenue by basket and supplier deliveries. The Product and Supplier boxes on the left filter the widgets that have that dimension.

![The IRIS Analytics dashboard](img/analytics-dashboard.png)

One pivot opened in the Analyzer: supplier lateness by supplier, delivered shipments only.

![A pivot in the Analytics Portal](img/analytics-pivot.png)

## Interoperability production

The production page of SCO's production in namespace SC, filtered to the MondayRush category: the weather feed and WhatsApp items, all enabled and green.

![The production](img/production.png)

The Visual Trace of one `ACTIONS` command typed in the stand-in chat: service, process and operation.

![A decision request in the Visual Trace](img/production-decision.png)

The Visual Trace of a decision request nobody answered, with short timers: the card, the first alarm, the reminder, the second alarm and the text to the deputy.

![The Visual Trace of a WhatsApp command](img/production-trace.png)

The diagram of the process `MondayRush.WhatsAppDecision` in the Business Process Designer (viewed, not changed): the steps Send card, Wait for reminder, Reminder, Wait for escalation, Escalate to deputy, No deputy and Done.

![The diagram of MondayRush.WhatsAppDecision](img/production-decision-bpl.png)

## Live on WhatsApp

Two real messages on a phone and the Visual Trace of each send, Dec 18, 2026. The call to Meta runs inside the outbound adapter, so the trace shows it as the time between the request and the answer.

![The briefing and the alert on a real phone, with their traces](img/live-whatsapp-proof.png)

The two traces on their own.

![Trace of the briefing](img/live-trace-briefing.png)

![Trace of the alert](img/live-trace-alert.png)

The phone pictures on their own.

![The briefing on the phone](img/live-phone-briefing.png)

![The alert on the phone](img/live-phone-alert.png)

## Sam's Monday

Both stand-in phones after the scripted morning of [SAMS_MONDAY.md](SAMS_MONDAY.md): Sam on the left, the deputy on the right, who approved the two actions Sam left alone.

![Sam's phone and the deputy's phone](img/sams-monday.png)

## Sam's morning, step by step

These are made by `scripts/make-story-images.py`, which plays the morning on the stand-in one tap at a time and takes a picture at each step. The phone pictures show the stand-in page, not WhatsApp.

1. The briefing arrives as a template with a Start button.

![The morning briefing with its Start button](img/story-1-briefing.png)

2. Start opens the list, and Choose shows the top actions.

![The list of the top actions](img/story-2-menu.png)

3. The reorder of Dark Chocolate Santas, as a card with three buttons.

![The action card with Approve, Snooze 1 day and Dismiss](img/story-3-card.png)

4. After Approve: the confirmation with Undo and Next action.

![The confirmation with Undo and Next action](img/story-4-approved.png)

5. An action nobody decided gets a reminder.

![The reminder for an undecided severity 1 action](img/story-5-reminder.png)

6. A little later the deputy gets a plain text that says what to reply.

![The deputy's phone with the plain text](img/story-6-deputy.png)

7. The deputy replies and gets the confirmation.

![The deputy's phone after the approval](img/story-7-deputy-approved.png)

8. On the Monday page, the action Sam approved is under Approved, waiting for delivery.

![The Approved list of the Monday page](img/story-8-board.png)

The same steps as an animation, about 20 seconds:

![Sam's morning on the stand-in phone, from the briefing to the confirmation](img/sams-monday.gif)

## Not made by the script

The Workbench layout needs its own container, so this is an older picture.

![The Workbench dashboard](img/workbench-dashboard.png)

## Survey

The confirmation page of the contest survey, Dec 19, 2026.

![The survey confirmation page](img/survey-done.png)
