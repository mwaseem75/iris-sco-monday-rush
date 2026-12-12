/// Delivery slack: how many extra days a supplier's open deliveries can run late before baskets
/// stop being packable. It runs the normal plan again with that supplier's expected arrivals
/// moved later by a flat number of days (see docs/PLANNING.md for what that leaves out).
/// Read only: nothing here writes to SCO.
Class MondayRush.Slack
{

/// the longest delay looked at
Parameter MAXDAYS = 14;

/// delays whose loss is always worked out, so a page and a chat can show a step line
Parameter CURVEDAYS = 10;

/// a cached answer is thrown away after this many seconds even when nothing moved
Parameter CACHESECONDS = 900;

/// Everything the planning code needs for the saved settings, with the plan as it stands today.
ClassMethod Context(Output pModel As %DynamicObject, Output pSupply, Output pInfo, Output pBase)
{
    set pModel = ##class(MondayRush.PlanData).Load(##class(MondayRush.Config).GetAsOf(), ##class(MondayRush.Config).GetMinDays())
    do ##class(MondayRush.Engine).Prepare(pModel, ##class(MondayRush.Config).GetMode(), .pSupply, .pInfo)
    do ##class(MondayRush.Engine).Run(pModel, .pSupply, , .pBase)
}

/// the supply with one supplier's open deliveries moved pDays later. Stock on hand and the
/// demand rows are copied as they are
ClassMethod Shift(ByRef pSupply, ByRef pInfo, pSupplier As %String, pDays As %Integer, Output pCopy)
{
    kill pCopy
    merge pCopy("lot") = pSupply("lot")
    merge pCopy("row") = pSupply("row")
    set pCopy("rows") = pSupply("rows")
    set part = ""
    for {
        set part = $order(pSupply("in", part))
        quit:part=""
        set day = ""
        for {
            set day = $order(pSupply("in", part, day))
            quit:day=""
            set key = ""
            for {
                set key = $order(pSupply("in", part, day, key), 1, quantity)
                quit:key=""
                set arrival = day + $select($list(pInfo(key), 3) = pSupplier: pDays, 1: 0)
                set pCopy("in", part, arrival, key) = $get(pCopy("in", part, arrival, key)) + quantity
            }
        }
    }
}

/// the plan as it stands now (saved settings, current holds): totals and one line per demand row
ClassMethod PlanDigest() As %DynamicObject
{
    do ..Context(.model, .supply, .info, .base)
    set digest = ..Digest(model, .base)
    // what the store order desk says for the same plan, so an impact can tell which orders changed verdict
    do digest.%Set("orderVerdicts", ##class(MondayRush.StoreOrders).VerdictMap(##class(MondayRush.StoreOrders).ForModel(model, ##class(MondayRush.Config).GetMode())))
    return digest
}

ClassMethod Digest(pModel As %DynamicObject, ByRef pPlan) As %DynamicObject
{
    set digest = {}
    do digest.%Set("planned", pPlan("planned"), "number")
    do digest.%Set("packable", pPlan("built"), "number")
    do digest.%Set("revenueAtRisk", ##class(MondayRush.Readiness).Money(pPlan("risk")), "number")
    set rows = []
    for n = 1:1:pPlan("rows") {
        set $listbuild(rowId, product, needDay, planned, built, limit) = pPlan("row", n)
        set row = {"basket": (pModel.products.%Get(product).name), "needDate": ($zdate(needDay, 3))}
        do row.%Set("planned", planned, "number")
        do row.%Set("built", built, "number")
        do row.%Set("limitingPart", limit)
        do row.%Set("limitingPartName", $select(limit = "": "", pModel.parts.%IsDefined(limit): pModel.parts.%Get(limit).name, 1: limit))
        do rows.%Push(row)
    }
    do digest.%Set("rows", rows)
    return digest
}

/// what changed between two digests: baskets, revenue and the first demand row that got worse
ClassMethod Impact(pBefore As %DynamicObject, pAfter As %DynamicObject) As %DynamicObject
{
    set impact = {}
    do impact.%Set("packableBefore", pBefore.packable, "number")
    do impact.%Set("packableAfter", pAfter.packable, "number")
    do impact.%Set("basketsChange", pAfter.packable - pBefore.packable, "number")
    do impact.%Set("basketsLost", pBefore.packable - pAfter.packable, "number")
    do impact.%Set("revenueAtRiskBefore", pBefore.revenueAtRisk, "number")
    do impact.%Set("revenueAtRiskAfter", pAfter.revenueAtRisk, "number")
    do impact.%Set("revenueNewlyAtRisk", ##class(MondayRush.Readiness).Money(pAfter.revenueAtRisk - pBefore.revenueAtRisk), "number")
    do impact.%Set("firstFailingBasket", ..FirstWorse(pBefore, pAfter))
    // the store orders whose verdict is not the same after as before
    do impact.%Set("ordersChanged", ##class(MondayRush.StoreOrders).Changed($select(pBefore.%IsDefined("orderVerdicts"): pBefore.orderVerdicts, 1: ""), $select(pAfter.%IsDefined("orderVerdicts"): pAfter.orderVerdicts, 1: "")))
    return impact
}

/// the first demand row, in plan order, that builds fewer baskets after than before; null when none
ClassMethod FirstWorse(pBefore As %DynamicObject, pAfter As %DynamicObject) As %DynamicObject
{
    set size = pAfter.rows.%Size()
    for i = 0:1:size - 1 {
        set was = pBefore.rows.%Get(i), now = pAfter.rows.%Get(i)
        if now.built < was.built {
            set item = {"basket": (now.basket), "needDate": (now.needDate)}
            do item.%Set("planned", now.planned, "number")
            do item.%Set("built", now.built, "number")
            do item.%Set("builtBefore", was.built, "number")
            do item.%Set("limitingPart", now.limitingPart)
            do item.%Set("limitingPartName", now.limitingPartName)
            return item
        }
    }
    return ""
}

/// the effect of putting one lot on hold, worked out for a lot that is already held
ClassMethod HoldImpact(pLotId As %String) As %DynamicObject
{
    set saved = $get(^||MondayRushHold("ignore"))
    set ^||MondayRushHold("ignore") = pLotId
    try {
        set before = ..PlanDigest()
    } catch ex {
        set ^||MondayRushHold("ignore") = saved
        throw ex
    }
    set ^||MondayRushHold("ignore") = saved
    return ..Impact(before, ..PlanDigest())
}

/// all current holds together against a plan with none, for the banner on the page
ClassMethod TotalImpact() As %DynamicObject
{
    if ##class(MondayRush.Holds).Count() = 0 {
        set none = {}
        do none.%Set("ordersChanged", [])
        do none.%Set("basketsChange", 0, "number")
        do none.%Set("revenueNewlyAtRisk", 0, "number")
        do none.%Set("firstFailingBasket", "")
        return none
    }
    set cached = ..CachedFor("holds")
    if cached '= "" return {}.%FromJSON(cached)
    set signature = ..Signature()
    set saved = $get(^||MondayRushHold("ignore"))
    set ^||MondayRushHold("ignore") = "*"
    try {
        set before = ..PlanDigest()
    } catch ex {
        set ^||MondayRushHold("ignore") = saved
        throw ex
    }
    set ^||MondayRushHold("ignore") = saved
    set impact = ..Impact(before, ..PlanDigest())
    do ..Store("holds", impact.%ToJSON(), signature)
    return impact
}

/// the answer for every supplier. Cached by the settings, the holds and the size of the
/// data it reads; lazily it would still be the same runs, so there is no lazy mode
ClassMethod All(Output pFromCache As %Boolean) As %DynamicObject
{
    set pFromCache = 0
    set cached = ..CachedFor("slack")
    if cached '= "" {
        set pFromCache = 1
        return {}.%FromJSON(cached)
    }
    // one run at a time: a caller that arrives while another is working waits and reads its answer
    lock +^MondayRush("cache", "slackRun"):120
    try {
        set cached = ..CachedFor("slack")
        if cached '= "" {
            set pFromCache = 1
            set result = {}.%FromJSON(cached)
        } else {
            set result = ..AllFresh()
        }
    } catch ex {
        lock -^MondayRush("cache", "slackRun")
        throw ex
    }
    lock -^MondayRush("cache", "slackRun")
    return result
}

ClassMethod AllFresh() As %DynamicObject [ Private ]
{
    // what the answer is worked out from, noted before the work starts (see Store)
    set signature = ..Signature()
    set started = $zhorolog
    do ..Context(.model, .supply, .info, .base)
    set mode = ##class(MondayRush.Config).GetMode()

    // how many open deliveries each supplier has
    set key = ""
    for {
        set key = $order(info(key), 1, data)
        quit:key=""
        set open($list(data, 3)) = $get(open($list(data, 3))) + 1
    }

    set result = {"asOf": (model.asOf), "mode": (mode), "boundary": (##class(MondayRush.Config).GetBoundary())}
    do result.%Set("minDays", model.minDays, "number")
    do result.%Set("maxDays", ..#MAXDAYS, "number")
    set today = {}
    do today.%Set("planned", base("planned"), "number")
    do today.%Set("packable", base("built"), "number")
    do today.%Set("revenueAtRisk", ##class(MondayRush.Readiness).Money(base("risk")), "number")
    do result.%Set("today", today)

    set list = [], iterator = model.suppliers.%GetIterator()
    while iterator.%GetNext(.id, .supplier) {
        kill lost
        set slack = ..#MAXDAYS, failed = 0, worst = base("built")
        if +$get(open(id)) > 0 {
            for days = 1:1:..#MAXDAYS {
                // past the step line, a delay is only worth looking at while nothing has failed
                quit:((days > ..#CURVEDAYS) && failed)
                do ..Shift(.supply, .info, id, days, .moved)
                kill plan
                do ##class(MondayRush.Engine).Run(model, .moved, , .plan)
                // the plan is greedy, so a later delivery can now and then pack a few more baskets.
                // that is an ordering effect, not a gain: the figure for d days is the worst of 0 to d
                if plan("built") < worst set worst = plan("built")
                set lost(days) = base("built") - worst
                if 'failed && (plan("built") < base("built")) set failed = 1, slack = days - 1
            }
        }
        set item = {"supplierId": (id), "name": (supplier.name)}
        do item.%Set("openDeliveries", +$get(open(id)), "number")
        do item.%Set("slackDays", slack, "number")
        do item.%Set("slackAtLeast", 'failed, "boolean")
        do item.%Set("zeroSlack", (slack = 0) && failed, "boolean")
        set curve = []
        for days = 1:1:..#CURVEDAYS {
            set step = {}
            do step.%Set("days", days, "number")
            do step.%Set("basketsLost", +$get(lost(days)), "number")
            do curve.%Push(step)
        }
        do item.%Set("basketsLostByDay", curve)
        do list.%Push(item)
    }
    do result.%Set("suppliers", ..MarkWeakest(list, result))
    do result.%Set("summary", ..Sentence(list))
    do result.%Set("seconds", +$justify($zhorolog - started, 0, 2), "number")
    do ..Store("slack", result.%ToJSON(), signature)
    return result
}

/// the weakest supplier: least slack, then the biggest loss at the longest step. Flags it
ClassMethod MarkWeakest(pList As %DynamicArray, pResult As %DynamicObject) As %DynamicArray [ Private ]
{
    set best = "", iterator = pList.%GetIterator()
    while iterator.%GetNext(.key, .item) {
        // a supplier with nothing open can never be the weak one
        continue:(item.openDeliveries = 0)
        set loss = item.basketsLostByDay.%Get(..#CURVEDAYS - 1).basketsLost
        set rank = item.slackDays * 1000000 - loss
        if (best = "") || (rank < best) set best = rank, weak = key
    }
    set iterator = pList.%GetIterator()
    while iterator.%GetNext(.key, .item) {
        do item.%Set("weakest", (best '= "") && (key = weak), "boolean")
        if (best '= "") && (key = weak) do pResult.%Set("weakest", item.supplierId)
    }
    return pList
}

/// the one-line summary, written by python/mondayrush/slack.py
ClassMethod Sentence(pList As %DynamicArray) As %String
{
    return ..SentenceJson(pList.%ToJSON())
}

ClassMethod SentenceJson(pRows As %String) As %String [ Language = python ]
{
    import importlib
    from mondayrush import bridge
    # a server process that has been running since before an update still holds the old module
    if not hasattr(bridge, "slack_summary"):
        bridge = importlib.reload(bridge)
    return bridge.slack_summary(pRows)
}

/// What if a supplier's open deliveries all run pDays late. pSupplier is an id or a name.
/// pCode is 200, 400 or 404
ClassMethod WhatIf(pSupplier As %String, pDays As %String, Output pCode As %Integer, Output pError As %String) As %DynamicObject
{
    set pCode = 200, pError = ""
    if '(pDays ? 1.2N) || (pDays > ..#MAXDAYS) {
        set pCode = 400, pError = "days must be a whole number from 0 to "_..#MAXDAYS
        return ""
    }
    do ..Context(.model, .supply, .info, .base)
    set id = ..FindSupplier(model, pSupplier, .matches)
    if id = "" {
        set pCode = $select(matches > 1: 400, 1: 404)
        set pError = $select(matches > 1: "More than one supplier matches '"_pSupplier_"'. Use the id, for example SUP-0006.",
            1: "There is no supplier '"_pSupplier_"'. Try an id such as SUP-0006 or part of a name.")
        return ""
    }
    // the worst plan for any delay from 0 to pDays, see All(). exact is the plan for pDays alone
    set worstBuilt = base("built"), exact = ""
    for days = 1:1:+pDays {
        do ..Shift(.supply, .info, id, days, .moved)
        kill plan
        do ##class(MondayRush.Engine).Run(model, .moved, , .plan)
        if plan("built") < worstBuilt set worstBuilt = plan("built"), worstDigest = ..Digest(model, .plan)
        set exact = plan("built")
    }
    set was = ..Digest(model, .base)
    set now = $select(worstBuilt < base("built"): worstDigest, 1: was)
    set impact = ..Impact(was, now)

    set result = {"supplierId": (id), "name": (model.suppliers.%Get(id).name)}
    do result.%Set("days", +pDays, "number")
    do result.%Set("packableToday", was.packable, "number")
    do result.%Set("packable", now.packable, "number")
    do result.%Set("packableExactlyThisLate", $select(exact = "": was.packable, 1: exact), "number")
    do result.%Set("change", now.packable - was.packable, "number")
    do result.%Set("planned", now.planned, "number")
    do result.%Set("revenueAtRiskToday", was.revenueAtRisk, "number")
    do result.%Set("revenueAtRisk", now.revenueAtRisk, "number")
    do result.%Set("revenueChange", impact.revenueNewlyAtRisk, "number")
    do result.%Set("firstFailingBasket", impact.firstFailingBasket)
    // the store orders that change verdict when this supplier is exactly this many days late
    set changed = [], today = "", later = ""
    if +pDays > 0 {
        set mode = ##class(MondayRush.Config).GetMode()
        set today = ##class(MondayRush.StoreOrders).ForModel(model, mode)
        set later = ##class(MondayRush.StoreOrders).Compute(model, .moved, .info, , mode)
        set changed = ##class(MondayRush.StoreOrders).Changed(##class(MondayRush.StoreOrders).VerdictMap(today), ##class(MondayRush.StoreOrders).VerdictMap(later))
    }
    do result.%Set("ordersChanged", changed)
    // a delay mostly moves ship dates without changing a verdict, so say how many orders ship later too
    do result.%Set("ordersShipLater", $select(+pDays > 0: ##class(MondayRush.StoreOrders).CountLater(today, later), 1: 0), "number")
    return result
}

/// the id of a supplier named by id or by name (whole or part, any case). "" when there is none
/// or more than one; pMatches says how many
ClassMethod FindSupplier(pModel As %DynamicObject, pAsked As %String, Output pMatches As %Integer) As %String
{
    set pMatches = 0
    set asked = $zconvert($zstrip(pAsked, "<>W"), "U")
    if asked = "" return ""
    set iterator = pModel.suppliers.%GetIterator()
    while iterator.%GetNext(.id, .supplier) {
        if $zconvert(id, "U") = asked {
            set pMatches = 1
            return id
        }
    }
    set found = ""
    set iterator = pModel.suppliers.%GetIterator()
    while iterator.%GetNext(.id, .supplier) {
        set name = $zconvert(supplier.name, "U")
        if (name = asked) {
            set pMatches = 1
            return id
        }
        if name [ asked set pMatches = pMatches + 1, found = id
    }
    return $select(pMatches = 1: found, 1: "")
}

/* the cache */

/// what the answers depend on. When any part of it changes the cached answers no longer apply
ClassMethod Signature() As %String
{
    set text = ##class(MondayRush.Config).GetAsOf()_"|"_##class(MondayRush.Config).GetMinDays()_"|"_##class(MondayRush.Config).GetBoundary()
        _"|"_##class(MondayRush.Config).GetMode()_"|"_##class(MondayRush.Config).GetSpread()_"|"_##class(MondayRush.Config).GetIncludePast()
        _"|"_##class(MondayRush.Holds).Version()
    // the size of what the plan reads, so a changed table starts a new answer
    for table = "PurchaseOrderLine", "SupplyShipmentLine", "ProductInventory", "DemandPlan" {
        set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Data."_table)
        if (rows.%SQLCODE >= 0) && rows.%Next() set text = text_"|"_rows.%Get("n")
    }
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n, MAX(actualTimeOfArrival) AS last FROM SC_Data.SupplyShipment")
    if (rows.%SQLCODE >= 0) && rows.%Next() set text = text_"|"_rows.%Get("n")_"|"_rows.%Get("last")
    return text
}

/// seconds since the start of the day count, so two moments can be subtracted
ClassMethod Now() As %Integer [ Private ]
{
    return ($piece($ztimestamp, ",", 1) * 86400) + $piece($ztimestamp, ",", 2)
}

ClassMethod CachedFor(pName As %String) As %String
{
    if '$data(^MondayRush("cache", pName), stored) return ""
    set $listbuild(signature, stamp, json) = stored
    if (..Now() - stamp) > ..#CACHESECONDS return ""
    if signature '= ..Signature() return ""
    return json
}

/// pSignature is what the answer was worked out from, taken before the work began. It is kept only
/// if nothing has moved since: an answer for a date that was changed meanwhile must never be filed
/// under the new date
ClassMethod Store(pName As %String, pJson As %String, pSignature As %String)
{
    if pSignature '= ..Signature() quit
    set ^MondayRush("cache", pName) = $listbuild(pSignature, ..Now(), pJson)
}

ClassMethod ClearCache()
{
    kill ^MondayRush("cache")
}

}
