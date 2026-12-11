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
