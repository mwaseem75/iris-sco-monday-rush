Class MondayRush.Tests.PlanActionsTest Extends %UnitTest.TestCase
{

Method TestReorder()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do ##class(MondayRush.Tests.PlanModel).Demand(model, "r1", "2026-12-20", 10)
    set action = ..Find(model, "REORDER-X")
    return:action=""
    do $$$AssertEquals(action.evidence.orderQuantity, 10)
    do $$$AssertEquals(action.evidence.earliestRealisticArrival, "2026-12-16", "asOf + 5 days from order to delivery")
    do $$$AssertEquals(action.evidence.quantityNeededBeforeEarliestArrival, 0)
    do $$$AssertEquals(action.moneyAtStake, 1000)
    do $$$AssertEquals(action.suggestedOwner, "Buyer")
    do $$$AssertEquals(action.dueDate, "2026-12-15", "order in time to land by the shortage")
    do $$$AssertEquals(action.decideBy, "2026-12-15", "the first shortage minus the 5 day lead time")
    do $$$AssertTrue(action.decideByText [ "Order by 2026-12-15", action.decideByText)
}

// the shortage is closer than the lead time: today, never a date in the past
Method TestReorderDecideByIsNeverBeforeAsOf()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do ##class(MondayRush.Tests.PlanModel).Demand(model, "r1", "2026-12-13", 10)
    set action = ..Find(model, "REORDER-X")
    return:action=""
    do $$$AssertEquals(action.decideBy, model.asOf, "today")
    do $$$AssertTrue(action.decideByText [ "Order today", action.decideByText)
}

// a call to a supplier has no date in the data, so it gets none
Method TestCallHasNoDecideBy()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do ##class(MondayRush.Tests.PlanModel).Demand(model, "r1", "2026-12-20", 10)
    set line = ##class(MondayRush.Tests.PlanModel).Line(model, "L", "2026-12-05", 6)
    for i = 1:1:5 do ##class(MondayRush.Tests.PlanModel).Shipment(line, "Q"_i, 1, "2026-12-05", "2026-12-05")
    set action = ..Find(model, "LATE_SHIPMENT-S")
    return:action=""
    do $$$AssertEquals(action.decideBy, "")
    do $$$AssertEquals(action.decideByText, "")
    do $$$AssertEquals(action.%GetTypeOf("decideBy"), "null", "present, and null")
}

// only the big line, due last, wins it all back
Method TestExpedite()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do ##class(MondayRush.Tests.PlanModel).Demand(model, "r1", "2026-12-20", 10)
    do ##class(MondayRush.Tests.PlanModel).Line(model, "small", "2026-12-24", 1)
    do ##class(MondayRush.Tests.PlanModel).Line(model, "s2", "2026-12-25", 1)
    do ##class(MondayRush.Tests.PlanModel).Line(model, "s3", "2026-12-26", 1)
    do ##class(MondayRush.Tests.PlanModel).Line(model, "big", "2026-12-30", 10)
    set action = ..Find(model, "EXPEDITE-X")
    return:action=""
    do $$$AssertEquals(action.evidence.lines.%Size(), 3, "never more than three lines")
    do $$$AssertEquals(action.evidence.lines.%Get(0).poId, "PO-big", "the most useful line leads, though it is due last")
    do $$$AssertEquals(action.evidence.lines.%Get(0).savedRevenue, 1000)
    do $$$AssertEquals(action.moneyAtStake, 1000)
    do $$$AssertEquals(action.links.part, "X")
}

// Y is missing completely, so expediting X is pointless
Method TestExpediteOnlyWhenItSaves()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do model.parts.%Set("Y", {"name": "Part Y", "unitCost": 1})
    do model.bom.%Set("B", [{"part": "X", "quantity": 1}, {"part": "Y", "quantity": 1}])
    do ##class(MondayRush.Tests.PlanModel).Demand(model, "r1", "2026-12-20", 10)
    do ##class(MondayRush.Tests.PlanModel).Line(model, "late", "2026-12-30", 10)
    set iterator = ##class(MondayRush.Actions).Build(model, "promised").%GetIterator()
    set expedites = 0
    while iterator.%GetNext(.key, .action) {
        if action.type = "EXPEDITE" set expedites = expedites + 1
    }
    do $$$AssertEquals(expedites, 0)
}

Method TestExpediteWording()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do ##class(MondayRush.Tests.PlanModel).Demand(model, "r1", "2026-12-20", 10)
    do ##class(MondayRush.Tests.PlanModel).Line(model, "waiting", "2026-12-30", 5)
    set moving = ##class(MondayRush.Tests.PlanModel).Line(model, "moving", "2026-12-28", 5)
    do ##class(MondayRush.Tests.PlanModel).Shipment(moving, "ROAD", 5, "2026-12-28", "2026-12-28")
    set action = ..Find(model, "EXPEDITE-X")
    return:action=""
    set iterator = action.evidence.lines.%GetIterator()
    while iterator.%GetNext(.key, .line) {
        do $$$AssertTrue(line.savedRevenue > 0, "only savings above zero are listed")
        do $$$AssertEquals(line.ask, $select(line.poId = "PO-waiting": "ask the supplier to ship now", 1: "pull in"))
    }
    do $$$AssertTrue(action.why [ "ask the supplier to ship now", action.why)
}

Method TestPastEtaNeedsFiveShipments()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do ##class(MondayRush.Tests.PlanModel).Demand(model, "r1", "2026-12-20", 10)
    set line = ##class(MondayRush.Tests.PlanModel).Line(model, "L", "2026-12-05", 6)
    for i = 1:1:4 do ##class(MondayRush.Tests.PlanModel).Shipment(line, "Q"_i, 1, "2026-12-05", "2026-12-05")
    // due on asOf itself is not past
    do ##class(MondayRush.Tests.PlanModel).Shipment(line, "TODAY", 1, "2026-12-11", "2026-12-11")
    set iterator = ##class(MondayRush.Actions).Build(model, "promised").%GetIterator()
    while iterator.%GetNext(.key, .action) {
        do $$$AssertNotEquals(action.type, "LATE_SHIPMENT", "four is not enough")
    }
    do ##class(MondayRush.Tests.PlanModel).Shipment(line, "Q5", 1, "2026-12-10", "2026-12-10")
    set line.ordered = 7
    set action = ..Find(model, "LATE_SHIPMENT-S")
    return:action=""
    do $$$AssertEquals(action.evidence.shipmentsPastEta, 5)
    do $$$AssertEquals(action.evidence.shipments.%Size(), 5)
    do $$$AssertEquals(action.evidence.oldestDaysOverdue, 6)
    // 6 of 10 can be built now (the 7th is unshipped and also lands in time); without the five, 5 fewer
    do $$$AssertEquals(action.evidence.revenueLostIfNeverArrive, 500)
    do $$$AssertEquals(action.moneyAtStake, 500)
    do $$$AssertEquals(action.severity, 3, "250 band, one step up for being overdue")
    do $$$AssertEquals(action.title, "5 shipments from Supplier S are past their ETA, call them")
}

// plenty of other supply on the way, so losing the overdue ones costs nothing
Method TestPastEtaWithNothingToLose()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do ##class(MondayRush.Tests.PlanModel).Demand(model, "r1", "2026-12-20", 10)
    set line = ##class(MondayRush.Tests.PlanModel).Line(model, "L", "2026-12-05", 100)
    for i = 1:1:5 do ##class(MondayRush.Tests.PlanModel).Shipment(line, "Q"_i, 1, "2026-12-05", "2026-12-05")
    set action = ..Find(model, "LATE_SHIPMENT-S")
    return:action=""
    do $$$AssertEquals(action.moneyAtStake, 0)
    do $$$AssertEquals(action.severity, 5)
    set listed = ##class(MondayRush.Briefing).DecisionOrder([(action)])
    do $$$AssertEquals(listed.%Size(), 0, "not worth a place in the briefing")
}

Method TestBriefingOrder()
{
    set actions = []
    for item = "WRITE_OFF_OR_SELL:2:9000", "USE_FIRST:1:100", "LATE_SHIPMENT:1:100", "REORDER:4:300", "EXPEDITE:3:200" {
        set action = {"id": ($piece(item, ":", 1)), "type": ($piece(item, ":", 1))}
        do action.%Set("severity", +$piece(item, ":", 2), "number")
        do action.%Set("moneyAtStake", +$piece(item, ":", 3), "number")
        do actions.%Push(action)
    }
    set order = "", iterator = ##class(MondayRush.Briefing).DecisionOrder(actions).%GetIterator()
    while iterator.%GetNext(.key, .action) {
        set order = order_action.type_" "
    }
    do $$$AssertEquals(order, "EXPEDITE REORDER LATE_SHIPMENT USE_FIRST WRITE_OFF_OR_SELL ")
}

Method TestWriteOffNeverOutranksShortage()
{
    set actions = []
    for item = "WRITE_OFF_OR_SELL:2:90000", "REORDER:3:2000", "USE_FIRST:2:6000", "EXPEDITE:5:0" {
        set action = {"id": ($piece(item, ":", 1)), "type": ($piece(item, ":", 1))}
        do action.%Set("severity", +$piece(item, ":", 2), "number")
        do action.%Set("moneyAtStake", +$piece(item, ":", 3), "number")
        do actions.%Push(action)
    }
    set ranked = ##class(MondayRush.Actions).Rank(actions), order = ""
    set iterator = ranked.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        set order = order_action.type_" "
    }
    do $$$AssertEquals(order, "USE_FIRST REORDER EXPEDITE WRITE_OFF_OR_SELL ")
}

Method TestUseFirst()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do ##class(MondayRush.Tests.PlanModel).Lot(model, "soon", "2027-01-15 08:00:00", 10)
    do ##class(MondayRush.Tests.PlanModel).Demand(model, "r1", "2026-12-20", 6)
    set action = ..Find(model, "USE_FIRST-soon")
    return:action=""
    do $$$AssertEquals(action.evidence.plannedQuantity, 6)
    do $$$AssertEquals(action.evidence.packByDate, "2026-12-25", "expiry date less 21 days")
    do $$$AssertEquals(action.moneyAtStake, 60)
    do $$$AssertEquals(action.decideBy, "2026-12-25", "the last usable day")
    do $$$AssertEquals(action.suggestedOwner, "Warehouse lead")
}

Method TestWriteOffOrSell()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do ##class(MondayRush.Tests.PlanModel).Lot(model, "unusable", "2026-12-20 00:00:00", 7)
    do ##class(MondayRush.Tests.PlanModel).Lot(model, "expired", "2026-12-01 00:00:00", 5)
    do ##class(MondayRush.Tests.PlanModel).Lot(model, "longLife", "2027-06-01 00:00:00", 9)
    do ##class(MondayRush.Tests.PlanModel).Demand(model, "r1", "2026-12-20", 2)
    set action = ..Find(model, "WRITE_OFF_OR_SELL-X")
    return:action=""
    do $$$AssertEquals(action.evidence.unusedQuantity, 7, "stock good beyond the plan is not surplus yet")
    do $$$AssertEquals(action.evidence.alreadyExpiredQuantity, 5)
    do $$$AssertEquals(action.moneyAtStake, 70)
    do $$$AssertEquals(action.decideBy, "", "no honest date for a write-off")
    do $$$AssertEquals(action.%GetTypeOf("decideBy"), "null")
    do $$$AssertEquals(action.suggestedOwner, "Sales")
}

Method TestNothingToDo()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do ##class(MondayRush.Tests.PlanModel).Lot(model, "fine", "2027-06-01 00:00:00", 10)
    do ##class(MondayRush.Tests.PlanModel).Demand(model, "r1", "2026-12-20", 10)
    do $$$AssertEquals(##class(MondayRush.Actions).Build(model, "promised").%Size(), 0)
}

Method TestRanking()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do ##class(MondayRush.Tests.PlanModel).Lot(model, "unusable", "2026-12-20 00:00:00", 5000)
    do ##class(MondayRush.Tests.PlanModel).Demand(model, "r1", "2026-12-15", 200)
    set actions = ##class(MondayRush.Actions).Build(model, "promised")
    do $$$AssertEquals(actions.%Get(0).id, "REORDER-X", "a shortage outranks a bigger pile of surplus")
    do $$$AssertEquals(actions.%Get(0).severity, 1)
    do $$$AssertEquals(actions.%Get(1).severity, 2)
    do $$$AssertEquals(actions.%Get(1).rank, 2)
}

Method Find(pModel As %DynamicObject, pId As %String) As %DynamicObject
{
    set iterator = ##class(MondayRush.Actions).Build(pModel, "promised").%GetIterator()
    set found = ""
    while iterator.%GetNext(.key, .action) {
        if action.id = pId set found = action
    }
    do $$$AssertTrue(found '= "", pId_" is in the list")
    return found
}

}
