Class MondayRush.Tests.PlanRulesTest Extends %UnitTest.TestCase
{

// need 2026-12-20 + 21 days = 2027-01-10
Method TestEligibilityBoundary()
{
    set need = $zdateh("2026-12-20", 3), asOf = $zdateh("2026-12-11", 3)
    do $$$AssertEquals(##class(MondayRush.PlanRules).IsEligible("2027-01-10 00:00:00", need, 21, asOf), 1, "exactly needDate + minDays is eligible")
    do $$$AssertEquals(##class(MondayRush.PlanRules).IsEligible("2027-01-09 23:59:59", need, 21, asOf), 0, "one second earlier is not")
    do $$$AssertEquals(##class(MondayRush.PlanRules).IsEligible("2027-01-10 11:00:00", need, 21, asOf), 1, "later that day")
    do $$$AssertEquals(##class(MondayRush.PlanRules).IsEligible("", need, 21, asOf), 0, "no date")
}

Method TestExpiredAtAsOfIsNeverEligible()
{
    // a need dated before asOf must still not use stock that is already expired
    set need = $zdateh("2026-11-01", 3), asOf = $zdateh("2026-12-11", 3)
    do $$$AssertEquals(##class(MondayRush.PlanRules).IsEligible("2026-12-10 23:59:59", need, 21, asOf), 0)
    do $$$AssertEquals(##class(MondayRush.PlanRules).IsEligible("2026-12-11 00:00:00", need, 21, asOf), 1)
}

Method TestInboundSplit()
{
    set shipments = [
        {"id": "D", "quantity": 30, "actual": "2026-12-01 09:00:00"},
        {"id": "T", "quantity": 20, "actual": ""}
    ]
    set split = ##class(MondayRush.PlanRules).SplitLine(100, shipments)
    do $$$AssertEquals(split.delivered, 30, "delivered is already in stock")
    do $$$AssertEquals(split.inTransit, 20)
    do $$$AssertEquals(split.unshipped, 50)
    do $$$AssertEquals(split.pieces.%Size(), 1, "only the shipment on the road is still coming")
    do $$$AssertEquals(split.pieces.%Get(0).id, "T")

    set split = ##class(MondayRush.PlanRules).SplitLine(40, shipments)
    do $$$AssertEquals(split.unshipped, 0, "an over-shipped line never goes negative")
}

// args: total days late, deliveries
Method TestExpectedDelayRounding()
{
    do $$$AssertEquals(##class(MondayRush.PlanRules).ExpectedDelayDays(7, 269), 0, "rarely late gets no delay")
    do $$$AssertEquals(##class(MondayRush.PlanRules).ExpectedDelayDays(49, 100), 0)
    do $$$AssertEquals(##class(MondayRush.PlanRules).ExpectedDelayDays(1, 2), 1, "a half rounds up")
    do $$$AssertEquals(##class(MondayRush.PlanRules).ExpectedDelayDays(149, 100), 1)
    do $$$AssertEquals(##class(MondayRush.PlanRules).ExpectedDelayDays(8, 5), 2)
    do $$$AssertEquals(##class(MondayRush.PlanRules).ExpectedDelayDays(0, 0), 0, "no deliveries yet")
}

Method TestTranchesAddUpToTheRow()
{
    set start = $zdateh("2026-12-07", 3), wrong = 0
    for period = 1, 7, 8, 14, 30, 31, 90 {
        for quantity = 0, 1, 7, 70, 140, 310, 420, 1000 {
            set sum = 0, days = 0, iterator = ##class(MondayRush.PlanRules).Tranches(start, period, quantity).%GetIterator()
            while iterator.%GetNext(.key, .tranche) {
                set sum = sum + tranche.quantity, days = days + (tranche.endDay - tranche.startDay + 1)
            }
            if (sum '= quantity) || (days '= period) set wrong = wrong + 1
        }
    }
    do $$$AssertEquals(wrong, 0, "every split keeps both the quantity and the days")

    // two spare: one to the 2 day piece (biggest remainder),
    // one to the first of the tied four
    set tranches = ##class(MondayRush.PlanRules).Tranches(start, 30, 100)
    do $$$AssertEquals(tranches.%Size(), 5)
    do $$$AssertEquals(tranches.%Get(0).quantity, 24, "earliest of the tie")
    do $$$AssertEquals(tranches.%Get(1).quantity, 23)
    do $$$AssertEquals(tranches.%Get(4).quantity, 7, "largest remainder")
    do $$$AssertEquals(tranches.%Get(4).endDay - tranches.%Get(4).startDay, 1, "last piece is 2 days")
}

Method TestElapsedBoundary()
{
    set rows = [
        {"id": "ended", "product": "B", "startDate": "2026-12-04", "periodDays": 7, "quantity": 5},
        {"id": "ending", "product": "B", "startDate": "2026-12-05", "periodDays": 7, "quantity": 6}
    ]
    set asOf = $zdateh("2026-12-11", 3)
    set plan = ##class(MondayRush.PlanRules).Schedule(rows, asOf, "weekly", 0)
    do $$$AssertEquals(plan.elapsed.%Size(), 2, "one whole row and six gone days of the other")
    do $$$AssertEquals(plan.elapsed.%Get(0).quantity, 5, "last day asOf - 1: all elapsed")
    do $$$AssertEquals(plan.live.%Size(), 1)
    do $$$AssertEquals(plan.live.%Get(0).id, "ending", "last day on asOf: that day is still live")
    do $$$AssertEquals(plan.live.%Get(0).trancheStart, "2026-12-11")
    do $$$AssertEquals(plan.live.%Get(0).needDate, "2026-12-11")
    do $$$AssertEquals(plan.live.%Get(0).quantity, 1, "6 over 7 days: 5.14 gone, 0.86 left")
    do $$$AssertEquals(plan.elapsed.%Get(1).quantity, 5)
    do $$$AssertEquals(plan.elapsed.%Get(1).trancheEnd, "2026-12-10")

    set plan = ##class(MondayRush.PlanRules).Schedule(rows, asOf, "weekly", 1)
    do $$$AssertEquals(plan.live.%Size(), 2, "includePast takes both rows whole")
    do $$$AssertEquals(plan.live.%Get(1).needDate, "2026-12-05")
    do $$$AssertEquals(plan.live.%Get(1).quantity, 6)
}

Method TestSplitByDays()
{
    do ..AssertSplit(10, 1, 6, 1, 9, "larger remainder wins")
    do ..AssertSplit(1, 1, 1, 1, 0, "tie goes to the days gone")
    do ..AssertSplit(140, 4, 3, 80, 60, "exact")
    set wrong = 0
    for quantity = 0, 1, 11, 97, 420 {
        for gone = 1:1:6 {
            do ##class(MondayRush.PlanRules).SplitByDays(quantity, gone, 7 - gone, .a, .b)
            if (a + b) '= quantity set wrong = wrong + 1
        }
    }
    do $$$AssertEquals(wrong, 0, "shares always add up")
}

// live + elapsed has to give back every row, whatever the date
Method TestLivePlusElapsedKeepsRowTotals()
{
    set rows = [{"id": "r", "product": "B", "startDate": "2026-12-08", "periodDays": 30, "quantity": 419}]
    set wrong = 0
    for day = $zdateh("2026-12-01", 3):1:$zdateh("2027-01-10", 3) {
        set plan = ##class(MondayRush.PlanRules).Schedule(rows, day, "weekly", 0), sum = 0
        for list = plan.live, plan.elapsed {
            set iterator = list.%GetIterator()
            while iterator.%GetNext(.key, .piece) {
                set sum = sum + piece.quantity
            }
        }
        if sum '= 419 set wrong = wrong + 1
    }
    do $$$AssertEquals(wrong, 0)
}

Method AssertSplit(pQuantity As %Integer, pGone As %Integer, pLeft As %Integer, pWantGone As %Integer, pWantLeft As %Integer, pLabel As %String)
{
    do ##class(MondayRush.PlanRules).SplitByDays(pQuantity, pGone, pLeft, .gone, .left)
    do $$$AssertEquals(gone_"/"_left, pWantGone_"/"_pWantLeft, pLabel)
}

Method TestSpreadNoneKeepsRowsWhole()
{
    set rows = [{"id": "long", "product": "B", "startDate": "2026-12-14", "periodDays": 30, "quantity": 420}]
    set plan = ##class(MondayRush.PlanRules).Schedule(rows, $zdateh("2026-12-11", 3), "none", 0)
    do $$$AssertEquals(plan.live.%Size(), 1)
    do $$$AssertEquals(plan.live.%Get(0).quantity, 420)
    do $$$AssertEquals(plan.live.%Get(0).trancheEnd, "2027-01-12")
}

Method TestSupplierDelayAdjustment()
{
    do ..AssertArrival("2026-12-20", 3, "promised", "2026-12-20", 0)
    do ..AssertArrival("2026-12-20", 3, "riskAdjusted", "2026-12-23", 0)
}

Method TestOverdueFlag()
{
    do ..AssertArrival("2026-12-05", 0, "promised", "2026-12-12", 1)
    do ..AssertArrival("2026-12-05", 3, "riskAdjusted", "2026-12-12", 1)
    // due on asOf itself is not in the past
    do ..AssertArrival("2026-12-11", 0, "promised", "2026-12-11", 0)
    // the delay carries this one past asOf, so it is not flagged in riskAdjusted mode
    do ..AssertArrival("2026-12-09", 5, "riskAdjusted", "2026-12-14", 0)
}

// delayed date lands on asOf here
Method TestDelayNeverBringsGoodsSooner()
{
    do ..AssertArrival("2026-12-08", 3, "promised", "2026-12-12", 1)
    do ..AssertArrival("2026-12-08", 3, "riskAdjusted", "2026-12-12", 1)
}

Method TestSeverityBands()
{
    do $$$AssertEquals(##class(MondayRush.PlanRules).Severity(10000, 14), 1)
    do $$$AssertEquals(##class(MondayRush.PlanRules).Severity(5000, 14), 2)
    do $$$AssertEquals(##class(MondayRush.PlanRules).Severity(1000, 14), 3)
    do $$$AssertEquals(##class(MondayRush.PlanRules).Severity(250, 14), 4)
    do $$$AssertEquals(##class(MondayRush.PlanRules).Severity(249.99, 14), 5)
    do $$$AssertEquals(##class(MondayRush.PlanRules).Severity(1000, 7), 2, "within a week")
    do $$$AssertEquals(##class(MondayRush.PlanRules).Severity(1000, 29), 4, "more than four weeks away")
    do $$$AssertEquals(##class(MondayRush.PlanRules).Severity(0, -3), 5, "nothing at stake")
    do $$$AssertEquals(##class(MondayRush.PlanRules).Severity(99999, 1, "WRITE_OFF_OR_SELL"), 2, "write-offs stop at 2")
}

Method AssertArrival(pDue As %String, pDelay As %Integer, pMode As %String, pExpected As %String, pOverdue As %Boolean)
{
    set arrival = ##class(MondayRush.PlanRules).ArrivalDay($zdateh(pDue, 3), pDelay, pMode, $zdateh("2026-12-11", 3), .overdue)
    do $$$AssertEquals($zdate(arrival, 3), pExpected, pMode_" arrival for "_pDue)
    do $$$AssertEquals(overdue, pOverdue, pMode_" overdue for "_pDue)
}

}
