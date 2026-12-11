/// the "why" of an action must say what the action says: same money, same days, same quantities
Class MondayRush.Tests.ExplainTest Extends MondayRush.Tests.Base
{

/// action type -> "fact name=evidence field" pairs: the number in explain.facts must be the one the plan put in the evidence
ClassMethod Pairs(pType As %String) As %String
{
    return $case(pType,
        "EXPEDITE": "shortfall=partGap,bestSingleLineSavedRevenue=bestSingleLineSavedRevenue,allLinesSavedRevenue=allLinesSavedRevenue",
        "REORDER": "shortfall=orderQuantity,neededBeforeArrival=quantityNeededBeforeEarliestArrival,revenueAtRiskLimitedByThisPart=revenueAtRiskLimitedByThisPart",
        "USE_FIRST": "lotQuantity=lotQuantity,plannedQuantity=plannedQuantity,plannedValue=plannedValue",
        "WRITE_OFF_OR_SELL": "unusedQuantity=unusedQuantity,value=value,alreadyExpiredQuantity=alreadyExpiredQuantity",
        "LATE_SHIPMENT": "shipmentsPastEta=shipmentsPastEta,oldestDaysOverdue=oldestDaysOverdue,revenueLostIfNeverArrive=revenueLostIfNeverArrive",
        : "")
}

/// the number as the lines write it
ClassMethod Written(pName As %String, pValue As %Numeric) As %String [ Private ]
{
    // money is written with a dollar sign and cents, counts with thousands commas
    if (pName [ "evenue") || (pName = "moneyAtStake") || (pName = "plannedValue") || (pName = "value") {
        return "$"_$fnumber(pValue, ",", 2)
    }
    return $fnumber(pValue, ",")
}

Method CheckAll(pActions As %DynamicArray, pWhen As %String, ByRef pSeen)
{
    set iterator = pActions.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        set label = pWhen_" "_action.id
        set pSeen(action.type) = $get(pSeen(action.type)) + 1
        set pSeen = $get(pSeen) + 1
        do $$$AssertTrue(action.%IsDefined("explain"), label_" has an explanation")
        set explain = action.explain
        do $$$AssertTrue(explain.why '= "", label_" has a why line")
        do $$$AssertTrue((explain.lines.%Size() >= 1) && (explain.lines.%Size() <= 5), label_" shows one to five lines, not "_explain.lines.%Size())
        set text = explain.why
        set iterator2 = explain.lines.%GetIterator()
        while iterator2.%GetNext(.key2, .line) {
            do $$$AssertTrue($length(line) > 10, label_" line "_key2_" has text")
            set text = text_" "_line
        }
        // the figures every action carries
        do $$$AssertEquals(explain.facts.moneyAtStake, action.moneyAtStake, label_" money at stake")
        do $$$AssertEquals(explain.facts.daysUntil, action.daysUntil, label_" days")
        do $$$AssertTrue(text [ ..Written("moneyAtStake", action.moneyAtStake), label_" the lines write the money at stake as "_..Written("moneyAtStake", action.moneyAtStake))
        do $$$AssertTrue(text [ $select(action.daysUntil < 0: -action.daysUntil, 1: action.daysUntil), label_" the lines write the days")
        // the figures of its own kind come from the evidence block
        set pairs = ..Pairs(action.type)
        for i = 1:1:$length(pairs, ",") {
            set name = $piece($piece(pairs, ",", i), "=", 1), field = $piece($piece(pairs, ",", i), "=", 2)
            if explain.facts.%IsDefined(name) {
                do $$$AssertEquals(explain.facts.%Get(name), action.evidence.%Get(field), label_" "_name_" equals evidence "_field)
                do $$$AssertTrue(text [ ..Written(name, explain.facts.%Get(name)), label_" the lines write "_name_" as "_..Written(name, explain.facts.%Get(name)))
            }
        }
        do $$$AssertEquals(explain.facts.%Size(), 2 + ..FactCount(explain.facts), "no fact without a name")
    }
}

ClassMethod FactCount(pFacts As %DynamicObject) As %Integer [ Private ]
{
    set count = 0, iterator = pFacts.%GetIterator()
    while iterator.%GetNext(.key, .value) {
        if (key '= "moneyAtStake") && (key '= "daysUntil") set count = count + 1
    }
    return count
}

Method TestEveryActionOnTheContestData()
{
    for asOf = "2026-12-11", "2026-12-08", "2026-12-20" {
        set model = ##class(MondayRush.PlanData).Load(asOf, 21)
        set actions = ##class(MondayRush.Actions).BuildFresh(model, "riskAdjusted")
        do $$$AssertTrue(actions.%Size() > 0, "actions at "_asOf)
        do ..CheckAll(actions, asOf, .seen)
    }
    // the default day has reorders, expedites and use-first actions
    do $$$AssertTrue($get(seen("REORDER")) > 0, "reorders were checked")
    do $$$AssertTrue($get(seen("USE_FIRST")) > 0, "use-first actions were checked")
}

Method TestEveryKindOfActionOnSmallModels()
{
    set make = "MondayRush.Tests.PlanModel"
    // a shortage nothing open can fix: a reorder
    set model = $classmethod(make, "New")
    do $classmethod(make, "Demand", model, "r1", "2026-12-20", 10)
    do ..Models(model, "reorder", .set)
    // open orders that come too late: an expedite
    set model = $classmethod(make, "New")
    do $classmethod(make, "Demand", model, "r1", "2026-12-20", 10)
    do $classmethod(make, "Line", model, "small", "2026-12-24", 1)
    do $classmethod(make, "Line", model, "s2", "2026-12-25", 1)
    do $classmethod(make, "Line", model, "s3", "2026-12-26", 1)
    do $classmethod(make, "Line", model, "big", "2026-12-30", 10)
    do ..Models(model, "expedite", .set)
    // five shipments past their ETA
    set model = $classmethod(make, "New")
    do $classmethod(make, "Demand", model, "r1", "2026-12-20", 10)
    set line = $classmethod(make, "Line", model, "L", "2026-12-05", 7)
    for i = 1:1:5 do $classmethod(make, "Shipment", line, "Q"_i, 1, "2026-12-05", "2026-12-05")
    do ..Models(model, "late shipment", .set)
    // a lot the plan has to use first
    set model = $classmethod(make, "New")
    do $classmethod(make, "Lot", model, "soon", "2027-01-15 08:00:00", 10)
    do $classmethod(make, "Demand", model, "r1", "2026-12-20", 6)
    do ..Models(model, "use first", .set)
    // stock that cannot be used
    set model = $classmethod(make, "New")
    do $classmethod(make, "Lot", model, "unusable", "2026-12-20 00:00:00", 7)
    do $classmethod(make, "Lot", model, "expired", "2026-12-01 00:00:00", 5)
    do $classmethod(make, "Demand", model, "r1", "2026-12-20", 2)
    do ..Models(model, "write-off", .set)
    // every kind showed up, and every explanation holds
    for type = "REORDER", "EXPEDITE", "LATE_SHIPMENT", "USE_FIRST", "WRITE_OFF_OR_SELL" {
        do $$$AssertTrue($get(set(type)) > 0, type_" was explained on a small model")
    }
}

Method Models(pModel As %DynamicObject, pWhen As %String, ByRef pSeen) [ Private ]
{
    set actions = ##class(MondayRush.Actions).BuildFresh(pModel, "promised")
    do ..CheckAll(actions, pWhen, .pSeen)
}

Method TestExplanationFollowsTheNumbers()
{
    // a different day limit changes the money and the dates, and the lines must follow
    for minDays = 14, 30 {
        set model = ##class(MondayRush.PlanData).Load("2026-12-11", minDays)
        do ..CheckAll(##class(MondayRush.Actions).BuildFresh(model, "riskAdjusted"), "minDays "_minDays, .seen)
    }
}

Method TestLotLineSaysWhyItIsUnusable()
{
    set model = {"asOf": "2026-12-11", "minDays": 21}
    set text = ##class(MondayRush.Explain).LotLine(model, "992db0b1-aaaa-bbbb-cccc-000000000000", 4000, "2026-12-30 00:00:00")
    do $$$AssertEquals(text, "Lot 992db0b1, 4,000 units, expires 2026-12-30, 19 days left, under the 21-day minimum, so it counts as unusable")
    set text = ##class(MondayRush.Explain).LotLine(model, "abcdef12-aaaa", 10, "2027-02-01 00:00:00")
    do $$$AssertEquals(text, "Lot abcdef12, 10 units, expires 2027-02-01, 52 days left")
    set text = ##class(MondayRush.Explain).LotLine(model, "abcdef12-aaaa", 10, "2026-12-09 00:00:00")
    do $$$AssertEquals(text, "Lot abcdef12, 10 units, expires 2026-12-09, 2 days ago, already expired")
}

/// the lot of a hold is named on the actions of its part
Method TestHeldLotIsNamedOnItsPart()
{
    set lot = ##class(MondayRush.Tests.SlackHoldsTest).UsedLot()
    do ##class(MondayRush.Holds).Place(lot, "test", .code, .error)
    set model = ##class(MondayRush.PlanData).Load("2026-12-11", 21)
    set actions = ##class(MondayRush.Actions).BuildFresh(model, "riskAdjusted")
    set named = 0, iterator = actions.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        set iterator2 = action.explain.lines.%GetIterator()
        while iterator2.%GetNext(.key2, .line) {
            if line [ "on hold and left out of the plan" set named = named + 1
        }
    }
    do ##class(MondayRush.Holds).Release(lot)
    do $$$AssertTrue(named > 0, "an action of the held part says the lot is on hold: "_named)
}


/// the WhatsApp action list stays under the 1,000 character limit, and a reason is added only where it fits
Method TestWhatsAppActionsKeepTheLimit()
{
    set reply = ##class(MondayRush.WhatsAppChat).Handle("test-chat-explain", "ACTIONS", .list)
    do $$$AssertTrue($length(reply) <= ##class(MondayRush.WhatsAppChat).#TEMPLATELIMIT, "length "_$length(reply)_": "_reply)
    do $$$AssertTrue(reply [ "Why: ", "at least the first action has its reason: "_reply)
    do $$$AssertEquals($length(reply, "Why: ") - 1 <= list.%Size(), 1, "no more reasons than actions")
    kill ^MondayRush("whatsapp", "list", "test-chat-explain")
}

}
