/// speed work must not change an answer: the cube lookups, the plan cache and the
/// refresh after a settings change
Class MondayRush.Tests.RefreshTest Extends MondayRush.Tests.Base
{

/// the late order cube asks Prepare's answers when it has them. They must equal the one-order-at-a-time queries
Method TestPreparedCubeAnswersMatchTheSlowQueries()
{
    do ##class(MondayRush.LateOrders).Prepare("2026-12-11")
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, orderStatus, committedDeliveryDate FROM SC_Data.SalesOrder ORDER BY uid")
    set seen = 0, bad = 0
    while rows.%Next() {
        set uid = rows.%Get("uid"), status = rows.%Get("orderStatus"), committed = rows.%Get("committedDeliveryDate")
        // every 20th order is enough to catch a wrong join and keeps the test quick
        set seen = seen + 1
        continue:(seen # 20 '= 0)
        set fast = ##class(MondayRush.LateOrders).CubeReason(uid, status, committed)_"|"_$listtostring(##class(MondayRush.LateOrders).CubeBaskets(uid))_"|"_$listtostring(##class(MondayRush.LateOrders).CubeItems(uid))
        do ##class(MondayRush.LateOrders).Forget()
        set slow = ##class(MondayRush.LateOrders).CubeReason(uid, status, committed)_"|"_$listtostring(##class(MondayRush.LateOrders).CubeBaskets(uid))_"|"_$listtostring(##class(MondayRush.LateOrders).CubeItems(uid))
        do ##class(MondayRush.LateOrders).Prepare("2026-12-11")
        // same names, order aside
        if ..SortedParts(fast) '= ..SortedParts(slow) set bad = bad + 1
    }
    do ##class(MondayRush.LateOrders).Forget()
    do $$$AssertTrue(seen > 3000, "orders checked: "_seen)
    do $$$AssertEquals(bad, 0, "orders where the prepared answer differs from the query")
}

/// "a,b|c" in any order inside each list becomes the same text
ClassMethod SortedParts(pText As %String) As %String [ Private ]
{
    set out = ""
    for i = 1:1:$length(pText, "|") {
        set list = $piece(pText, "|", i), sorted = ""
        for j = 1:1:$length(list, ",") set item($piece(list, ",", j)) = ""
        set name = ""
        for {
            set name = $order(item(name))
            quit:name=""
            set sorted = sorted_name_","
        }
        kill item
        set out = out_sorted_"|"
    }
    return out
}

Method TestPreparedAnswersAreOnlyUsedForTheirDate()
{
    do ##class(MondayRush.LateOrders).Prepare("2026-12-11")
    // asked about another day, the scratch answers must not be used
    set order = $order(^IRIS.Temp.MondayRushLate("last", ""))
    set viaQuery = ##class(MondayRush.LateOrders).LastDelivery(order, "2000-01-01")
    do ##class(MondayRush.LateOrders).Forget()
    do $$$AssertEquals(viaQuery, "", "no delivery before the year 2000, whatever Prepare holds")
}

/// the cached answer for a plan equals a fresh run, for several dates, and never the one for another date
Method TestCacheNeverAnswersForAnotherPlan()
{
    do ##class(MondayRush.PlanCache).Clear()
    for asOf = "2026-12-11", "2026-12-08", "2026-12-11", "2026-12-15", "2026-12-08" {
        set model = ##class(MondayRush.PlanData).Load(asOf, 21)
        set cached = ##class(MondayRush.Readiness).Report(model, "riskAdjusted")
        set fresh = ##class(MondayRush.Readiness).ReportFresh(model, "riskAdjusted")
        do $$$AssertEquals(cached.%ToJSON(), fresh.%ToJSON(), "readiness for "_asOf_" equals a fresh run")
        do $$$AssertEquals(cached.asOf, asOf, "report is for "_asOf)
        set listed = ##class(MondayRush.Actions).Build(model, "riskAdjusted")
        set freshList = ##class(MondayRush.Actions).BuildFresh(model, "riskAdjusted")
        do $$$AssertEquals(listed.%ToJSON(), freshList.%ToJSON(), "actions for "_asOf_" equal a fresh run")
    }
    do ##class(MondayRush.PlanCache).Clear()
}

Method TestCacheSeesAHold()
{
    do ##class(MondayRush.PlanCache).Clear()
    set model = ##class(MondayRush.PlanData).Load("2026-12-11", 21)
    set before = ##class(MondayRush.Readiness).Report(model, "riskAdjusted").totals.buildableBaskets
    set lot = ##class(MondayRush.Tests.SlackHoldsTest).UsedLot()
    do $$$AssertTrue(lot '= "", "a lot the plan uses")
    set held = ##class(MondayRush.Holds).Place(lot, "test", .code, .error)
    set model = ##class(MondayRush.PlanData).Load("2026-12-11", 21)
    set after = ##class(MondayRush.Readiness).Report(model, "riskAdjusted").totals.buildableBaskets
    do ##class(MondayRush.Holds).Release(lot)
    set back = ##class(MondayRush.Readiness).Report(##class(MondayRush.PlanData).Load("2026-12-11", 21), "riskAdjusted").totals.buildableBaskets
    do $$$AssertTrue(after < before, "the hold lowers the packable baskets: "_before_" to "_after)
    do $$$AssertEquals(back, before, "released, the original number is back")
    do ##class(MondayRush.PlanCache).Clear()
}

Method TestCacheKeepsOnlyTheNewest()
{
    do ##class(MondayRush.PlanCache).Clear()
    // more distinct plans than are kept, the first one asked for again in between so it stays
    for day = 8:1:20 {
        do ##class(MondayRush.Actions).Build(##class(MondayRush.PlanData).Load("2026-12-"_$select(day < 10: "0", 1: "")_day, 21), "riskAdjusted")
        if day > 8 do ##class(MondayRush.Actions).Build(##class(MondayRush.PlanData).Load("2026-12-08", 21), "riskAdjusted")
    }
    set stays = ##class(MondayRush.PlanCache).Has("actions", "riskAdjusted", ##class(MondayRush.PlanCache).Key(##class(MondayRush.PlanData).Load("2026-12-08", 21)))
    do $$$AssertEquals(stays, 1, "the plan that keeps being asked for is not pushed out")
    set count = 0, key = ""
    for {
        set key = $order(^MondayRush("cache", "plan", "actions", "riskAdjusted", key))
        quit:key=""
        set count = count + 1
    }
    do $$$AssertEquals(count, ##class(MondayRush.PlanCache).#KEEP, "entries kept")
    do ##class(MondayRush.PlanCache).Clear()
}

/// a settings change followed straight away by a read: the read is for the new settings
Method TestSettingsChangeThenReadIsNeverStale()
{
    set revision = +$get(^MondayRush("refresh", "want"))
    set sc = ##class(MondayRush.Config).Save({"asOf": "2026-12-08"}, 1)
    do $$$AssertStatusOK(sc, "saved")
    do $$$AssertTrue(##class(MondayRush.Refresh).Wait(5), "the refresh is done (inline in tests)")
    do $$$AssertEquals(+$get(^MondayRush("refresh", "want")), revision + 1, "one refresh was asked for")
    do $$$AssertEquals(##class(MondayRush.Config).GetAsOf(), "2026-12-08", "date saved")
    set model = ##class(MondayRush.PlanData).Load(##class(MondayRush.Config).GetAsOf(), ##class(MondayRush.Config).GetMinDays())
    set report = ##class(MondayRush.Readiness).Report(model, ##class(MondayRush.Config).GetMode())
    do $$$AssertEquals(report.asOf, "2026-12-08", "report is for the new date")
    do $$$AssertEquals(report.%ToJSON(), ##class(MondayRush.Readiness).ReportFresh(model, ##class(MondayRush.Config).GetMode()).%ToJSON(), "and equals a fresh run")
    // and a bad value is refused without asking for a refresh
    set sc = ##class(MondayRush.Config).Save({"asOf": "2026-02-30"}, 1)
    do $$$AssertTrue($$$ISERR(sc), "bad date refused")
    do $$$AssertEquals(+$get(^MondayRush("refresh", "want")), revision + 1, "a refused change asks for nothing")
    do $$$AssertEquals(##class(MondayRush.Config).GetAsOf(), "2026-12-08", "and changes nothing")
    do ##class(MondayRush.PlanCache).Clear()
}

Method TestRefreshStateWhileOneIsPending()
{
    set want = +$get(^MondayRush("refresh", "want")), done = +$get(^MondayRush("refresh", "done"))
    // make one look pending, with nothing to do it: Wait must say no, Status must say so
    set ^MondayRush("refresh", "done") = want - 1
    lock +^MondayRush("refresh", "lock")
    do $$$AssertEquals(##class(MondayRush.Refresh).IsReady(), 0, "pending")
    do $$$AssertEquals(##class(MondayRush.Refresh).Wait(0.3), 0, "waiting gives up")
    do $$$AssertEquals(##class(MondayRush.Refresh).Status().state, "recalculating", "state")
    lock -^MondayRush("refresh", "lock")
    set ^MondayRush("refresh", "done") = done
    do $$$AssertEquals(##class(MondayRush.Refresh).Status().state, "ready", "ready again")
}

}
