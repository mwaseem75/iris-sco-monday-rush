# Basket readiness and the action list

Can the demand plan be packed?

1. Demand is split into 7 day tranches (largest remainder). Past days (393 baskets, $21,951.07)
   are shown, not planned.
2. Tranches are served by need date, the dearer basket first on a tie.
3. Stock goes first expiry first, with 21 days left on the need date; deliveries follow by arrival.
4. Open purchase order lines are delivered, in transit (due at ETA) or unshipped (due as
   requested). Past dates become `asOf` + 1.
5. `riskAdjusted` (default) adds each supplier's late share times average days late, rounded (1 day
   for Golden Oven and Prairie). `promised` skips it: 7,269 baskets and $187,156.92 at risk, not
   7,202 and $190,716.25.

| Action (52 in total) | Raised when |
|---|---|
| Reorder (2) | a part is short even if every open order is on time |
| Expedite (1) | pulling open lines to `asOf` + 1 saves revenue in a second plan run; max 3 lines |
| Call supplier (6) | 5 or more of its shipments are past ETA |
| Use first (28) | the plan uses a lot expiring within 42 days |
| Sell off or write off (15) | stock will expire and no planned basket can use it |

**Severity** is 1 (worst) to 5: at stake from $10,000, $5,000, $1,000 or $250 gives 1 to 4, else 5.
Due within 7 days is a step up, beyond 28 a step down; $0 stays 5, write-offs stop at 2.
Severities 1 to 3 become SCO issues (at most 25, 5 write-offs), stored reversed as SCO counts up.

**Decisions:** approve marks the issue "workflow action triggered", dismiss closes it, snooze
closes it for some days from `asOf` (3 from the page), reset undoes. They survive an action leaving
the list. A Task Manager task re-syncs every 10 minutes. `GET /briefing` gives three headlines and
five actions; it counts 52 open, the page 49 (three supplier calls with $0 at stake are skipped).

**Example:** Dark Chocolate Santas go into Chocolate Deluxe and Office Party Sharing Tray; only 867
of 2,306 Chocolate Deluxe can be packed. The top action reorders 11,136 ($121,954 at stake). They
arrive 16 December at the earliest and 1,186 are needed sooner, so another action asks for 2
unshipped lines now (up to $8,388.19).

## How late is a supplier: `lead_times`

The statistics about supplier delays are Embedded Python in `python/mondayrush/lead_times.py`
(standard library only). `MondayRush.PlanData` hands it, for each supplier, the days each delivery
arrived after the requested date (0 when on time) and gets a summary back as JSON. The Docker image
puts the module in IRIS's `mgr/python` folder, which is on the Python path; the IPM module copies it
to the same place. `python -m unittest discover -s python/tests` tests it without IRIS.

Counting only the late deliveries:

| Figure | Meaning |
|---|---|
| median days late | the middle value; a half day goes up (4.5 is 5) |
| p90 | nine in ten late deliveries are no later than this, "in a bad week" |
| spread | p75 minus p25, how much the delay varies |

Percentiles interpolate between the two nearest values (the same as `statistics.quantiles` with
`method="inclusive"`).

**Reliability score, 0 to 100.** `penalty = late share * (1 + p90 / 14)`, with p90 capped at 14 days
and the penalty capped at 1; the score is `100 * (1 - penalty)`, rounded. A supplier that is always on
time scores 100; one that is late 40% of the time with a p90 of 5 days scores 46; one that is always
late by two weeks or more scores 0. A supplier with no deliveries has no score.

Where it shows: the Reliability and Bad week columns of the Suppliers table, the closing sentence of
the "call supplier" action (for example "Cocoa Ridge Chocolatiers is late 11% of the time; plan on 3
extra days, 6 in a bad week."), `reliability`, `p90DaysLate`, `spreadDaysLate` and `explanation` on the
suppliers in `GET /readiness`, and the columns `reliabilityScore`, `p90DaysLate`, `spreadDaysLate` and
`explanation` of the SQL view `BiSupplierSummary`. The median order-to-delivery time that the plan
uses (`medianOrderToDeliveryDays`) comes from the same module.

## Delivery slack

The question: how late can a supplier run before Sam packs fewer baskets? `MondayRush.Slack` answers
it by running the plan again, not by a formula.

**Method.** The plan of the current settings is the baseline. For a supplier and a number of extra
days d, every open delivery of that supplier (an open purchase order line with its shipment) gets
d more days on the date it is expected, and the same greedy plan runs again on the same lots and
demand. Stock already in the warehouse does not move. The result is compared with the baseline:
packable baskets, revenue at risk (the price of the baskets that cannot be packed), the first
basket by need date that packs fewer than before, and the part that limits it. The part is the one
the engine names for that basket in the new run: the part that covers the fewest baskets of it
(ties by id). Other parts may be short too.

**Slack** is the largest d from 0 to 14 for which packable baskets do not drop below the baseline.
When even 14 days make no difference it is reported as "14 days or more" (`slackAtLeast`). A supplier
with slack 0 is marked as zero slack, and the weakest supplier is the one with the least slack, ties
broken by the baskets lost at one day, then by name. The list also gives the baskets lost at 1, 2, 3,
5, 7 and 10 days late.

**Limits, which matter when you read the numbers:**

- The plan is greedy and not monotone. A later delivery can, by changing the order in which lots
  are taken, pack a few more baskets than an earlier one. So the figure for d is the worst result
  over 0 to d days, not the plain result for d, and `packableExactlyThisLate` shows the plain one.
  Slack and "baskets lost" never get better with more delay.
- One flat delay for all open deliveries of the supplier. Real delays differ per shipment, and a
  supplier cannot be partly late.
- Only the open deliveries move. A delivery already received, or demand, does not change. With
  `riskAdjusted` the supplier's usual delay is added first and the extra days come on top.
- It is a what-if over the data as it stands. It does not know about a supplier who ships early,
  split deliveries, or other suppliers failing at the same time.
- Slack is whole days. 14 is the largest delay tried.
- All suppliers take about 3 s the first time and are then cached for 15 minutes. The cache is
  dropped when a setting, a quality hold or a table changes. `?supplier=&days=` is never cached.

## Quality holds

A hold marks one lot as unusable in this plan only. It is stored in `^MondayRush("hold", lotId)`
with the reason, the time and the actor (`demo`), and it survives restarts. The lot loader of the plan
(`MondayRush.PlanData`) skips held lots, so the readiness report, the action list, the briefing, the
slack, `/lots/next` and the expiry figures of `/kpis/summary` all work without them. `/lots/next`
says how many lots it skipped for that reason. Releasing the lot gives back exactly the numbers
from before the hold; the tests check this.

The impact of a hold is worked out by running the plan with and without it (the override
`^||MondayRushHold("ignore")` makes the loader ignore holds for one run). It is the figure for the
lot alone on `POST /holds` and for all holds together on `GET /holds`.

What a hold does not do: it does not change SCO's stock tables or its issues, so the SCO cubes and
the KPIs built on them (`MR_ExpiringInventoryPct`, `MR_ExpiredInventoryPct` and the other cube figures) still count the lot. The
page and the REST answers are the source of truth for "what can be packed".

## Caches, "why" and "what changed"

**Speed.** A settings change is saved and answered at once, and the cubes, the weather poll, the
issue sync and the plan answers are then rebuilt by one background job (`MondayRush.Refresh`).
Readiness and the action list are kept in `^MondayRush("cache","plan")`, keyed by a hash of the
whole input of the plan (settings, held lots, stock, orders) and by the time the planning classes were
compiled, so an old answer cannot be given for a new situation. Requests that need the plan wait for
a pending change (up to 40 s, then 503). The late-order cube used to cost about 8 SQL statements
per order; it now reads three prepared lists, and builds in about 3 s instead of 73 s with the same content.

**Why this action.** `MondayRush.Explain` writes the `explain` of each action from the same numbers the
action was built from: `why` (one line), at most five `lines` and the `facts` they quote. The
last line is always the rule that put the action on the list. The facts `moneyAtStake` and `daysUntil` always equal the action's own fields; a test
checks that for every action type.

**What changed.** "Mark as reviewed" keeps the last ten snapshots in `^MondayRush("snapshot")`: time,
`asOf`, packable baskets, revenue at risk, action ids with severity and decision, held lots and open
humidity alerts. `GET /changes` compares the plan now with the last snapshot. Nothing in SCO is written.

## Decide by

Only `REORDER`, `EXPEDITE` and `USE_FIRST` carry `decideBy` (a date) and `decideByText` (what it means),
shown on the action row and as a line of its own under the evidence (not one of the five evidence lines). Both come from numbers the plan already has, and
both follow `asOf`, not the clock. A date that has passed shows as `asOf`, "today". `dueDate` is a separate,
older field and is not changed.

| Action | decideBy |
|---|---|
| `REORDER` | the first shortage date minus the shortest median days from order to delivery among the part's suppliers, so a new order lands on the day the part runs short. Today when that day has passed. No date when no supplier has a lead time. |
| `EXPEDITE` | the first shortage date the part can still be helped with: the delivery has to land by then. |
| `USE_FIRST` | the last usable day of the lot: expiry date minus the minimum days (and the boundary setting). Today when that has passed. |
| `WRITE_OFF_OR_SELL` | none. Nothing in the data says when surplus has to be sold or written off, and no date is made up. |
| `LATE_SHIPMENT` | none, for the same reason. |

## Decisions and undo

Approve, dismiss and snooze are written to `^MondayRush("decisionlog")` with the time, the action, the channel
(`page` or `phone`) and whether the decision was undone. The last 200 are kept, and the demo reset empties them.
Undo is the same step as `reset`: the stored decision goes and the issue sync runs again, so a decision that
had closed or advanced the issue puts it back the way the plan alone would have it. Nothing in SCO is written
by hand.

## Store orders

Sam's second Monday question: of the store orders waiting, which can still ship, which are stuck, and
why? The order desk answers it per order with one fixed rule. This section was written before the code.

**What the data says.** A sales order has lines of one basket each (`PROD001` to `PROD008`, quantity 1
in the contest data). A basket is made of parts through the bill of materials, the same one the plan
uses. Each order carries a placed date, a committed ship date and a committed delivery date. What is
already shipped is in the shipment lines (`quantityShipped` per order line, with the ship date of the
shipment). Orders with status `Closed` or `FullShip` have every line shipped; `PartialShip` orders have
some lines shipped.

**In scope.** An order line is open when its quantity minus what the shipments dated up to the end of
`asOf` carried is above zero. An order is on the desk when at least one of its lines is open. Shipped and
delivered lines are not listed and do not count. This does not use the order status, so changing `asOf`
shows the desk as it stood on that day. On 11 December 2026 it is 504 orders and 916 baskets.

**Promise date.** The committed ship date. It is the date Sam can still keep or miss. The committed
delivery date is shown too, but the verdict is about shipping. An order is **already late** when its
promise date is before `asOf`.

**Order of allocation.** Orders are served by promise date (earliest first), then by the date they were
placed, then by order id; lines inside an order by line number. Each line takes its parts from stock in
this order:

1. Lots on quality hold are not stock at all (the same rule as everywhere else).
2. A lot is usable for a ship day when it is not expired on `asOf` and has at least `minDays` days left
   on the ship day. The `boundary` setting decides a lot that is exactly `minDays` out, as in the plan.
3. Inside a part, the lot that expires first goes first (FEFO), then incoming deliveries by arrival.

**Verdicts.** Every order gets exactly one:

| Verdict | Meaning |
|---|---|
| `SHIPS_NOW` | every open line is covered by usable lots today (`asOf`) |
| `SHIPS_WHEN` | not all today, but covered once open deliveries arrive. Gives the ship date (when the last needed delivery arrives) and the supplier of that delivery |
| `BLOCKED` | not covered even when every open delivery has arrived. Names the limiting part, the fewest baskets it covers, and the shortfall in units |

`alreadyLate` is a flag next to the verdict. An order **misses its promise** when it is blocked, or ships
after its promise date, or is already late.

**Incoming deliveries** use the arrival the plan already uses: the shipment ETA or the requested date,
past dates moved to `asOf` plus 1, and the supplier's usual delay when the planning mode is
`riskAdjusted`. The slack what-if moves one supplier's deliveries by `d` more days and re-runs the desk.

**The ship day of a line** is the first day, `asOf` or an arrival day of one of its parts, on which every
part has enough usable stock plus deliveries that arrived by then. The order ships when its last line
can: an order is judged on its worst line. An order that is blocked reserves no stock; the lines of an
order that ships all take their parts, even those that ship later, so a later order cannot take them.

**How it relates to the basket plan.** The two views answer different questions on the same stock. The
plan serves the demand forecast of the whole season (10,577 baskets in weekly tranches, 7,202 can be
packed). The desk serves only orders already placed (916 baskets of open lines), and does not hold stock
back for the forecast. The data has no link from a forecast tranche to an order, so the plan does not
count the orders and the desk does not subtract the plan. They cannot contradict each other in one way
that matters: the baskets that ship now cannot be more, product by product and in total, than the
baskets the plan can pack, and `verify` checks this. The difference is the forecast baskets that have no
order yet.

**Limits.** A basket is not split: no partial shipping of one basket. One flat allocation order, no
priorities by customer. One warehouse, so no split between sites. Lots are not reserved against the
plan. An order with several lines is judged on its worst line. Alternates are not swapped (the plan does
not either).
