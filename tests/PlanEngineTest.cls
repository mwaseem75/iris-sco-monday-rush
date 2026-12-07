Class MondayRush.Tests.PlanEngineTest Extends %UnitTest.TestCase
{

// listed out of order on purpose
Method TestFirstExpiryFirstOut()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do ##class(MondayRush.Tests.PlanModel).Lot(model, "late", "2027-03-01 00:00:00", 10)
    do ##class(MondayRush.Tests.PlanModel).Lot(model, "tooShort", "2027-01-05 00:00:00", 10)
    do ##class(MondayRush.Tests.PlanModel).Lot(model, "early", "2027-02-01 00:00:00", 10)
    do ##class(MondayRush.Tests.PlanModel).Demand(model, "r1", "2026-12-20", 15)
    do ..Plan(model, "promised", .plan)
    do ..AssertTake(.plan, 1, 1, "lot", "early", 10)
    do ..AssertTake(.plan, 1, 2, "lot", "late", 5)
    do $$$AssertEquals($data(plan("lot", "tooShort")), 0, "a lot too close to expiry is left alone")
}

Method TestLotsBeforeInboundAndInboundByNeedDate()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do ##class(MondayRush.Tests.PlanModel).Lot(model, "stock", "2027-02-01 00:00:00", 4)
    do ##class(MondayRush.Tests.PlanModel).Line(model, "onDay", "2026-12-20", 3)
    do ##class(MondayRush.Tests.PlanModel).Line(model, "dayAfter", "2026-12-21", 50)
    do ##class(MondayRush.Tests.PlanModel).Demand(model, "r1", "2026-12-20", 10)
    do ..Plan(model, "promised", .plan)
    do $$$AssertEquals(plan("built"), 7, "arriving on the need date counts, a day later does not")
    do ..AssertTake(.plan, 1, 1, "lot", "stock", 4)
    do ..AssertTake(.plan, 1, 2, "inbound", "onDay|unshipped", 3)
}

Method TestModeMovesArrival()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do ##class(MondayRush.Tests.PlanModel).Line(model, "L", "2026-12-19", 10)
    do ##class(MondayRush.Tests.PlanModel).Demand(model, "r1", "2026-12-20", 10)
    do ..Plan(model, "promised", .promised)
    do ..Plan(model, "riskAdjusted", .risk)
    do $$$AssertEquals(promised("built"), 10)
    do $$$AssertEquals(risk("built"), 0, "3 days of usual delay misses the date")
    do $$$AssertEquals(risk("risk"), 1000)
}

// dearer basket first, and nothing used for baskets not built
Method TestPriorityAndLimitingPart()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do model.products.%Set("C", {"name": "Dear basket", "unitPrice": 500})
    do model.parts.%Set("Y", {"name": "Part Y", "unitCost": 1})
    do model.bom.%Set("C", [{"part": "X", "quantity": 2}, {"part": "Y", "quantity": 1}])
    do ##class(MondayRush.Tests.PlanModel).Lot(model, "x", "2027-02-01 00:00:00", 20)
    do ##class(MondayRush.Tests.PlanModel).Lot(model, "y", "2027-02-01 00:00:00", 3, "Y")
    do ##class(MondayRush.Tests.PlanModel).Demand(model, "cheap", "2026-12-20", 20)
    do ##class(MondayRush.Tests.PlanModel).Demand(model, "dear", "2026-12-20", 8, "C")
    do ..Plan(model, "promised", .plan)
    do $$$AssertEquals($list(plan("row", 1), 1), "dear")
    do $$$AssertEquals($list(plan("row", 1), 5), 3, "Y covers only 3 baskets")
    do $$$AssertEquals($list(plan("row", 1), 6), "Y", "limiting part")
    do $$$AssertEquals($list(plan("row", 2), 5), 14, "the cheap basket gets the X that was not used")
    do $$$AssertEquals($list(plan("row", 2), 6), "X")
}

Method TestDeliveredAndTransitAreNotCountedTwice()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    set line = ##class(MondayRush.Tests.PlanModel).Line(model, "L", "2026-12-18", 100)
    do ##class(MondayRush.Tests.PlanModel).Shipment(line, "D", 30, "2026-12-01", "2026-12-01", "2026-12-01 09:00:00")
    do ##class(MondayRush.Tests.PlanModel).Shipment(line, "T", 20, "2026-12-15", "2026-12-15")
    do ##class(MondayRush.Tests.PlanModel).Demand(model, "r1", "2026-12-20", 500)
    do ..Plan(model, "promised", .plan)
    do $$$AssertEquals(plan("built"), 70, "20 on the road and 50 unshipped")
}

// live + elapsed = reference needs
Method TestLoadedData()
{
    set expected = $listbuild(5130, 3960, 13590, 12020, 1460, 1850, 5430, 19660, 3530, 460, 460, 1050, 730, 280, 8760, 10970)
    for asOf = "2026-12-11", "2026-12-18" {
        set model = ##class(MondayRush.PlanData).Load(asOf, 21, "weekly", 0)
        do ##class(MondayRush.Engine).Prepare(model, "riskAdjusted", .supply, .info)
        do ##class(MondayRush.Engine).RunAlone(model, .supply, .alone)
        kill past
        set iterator = model.elapsed.%GetIterator()
        while iterator.%GetNext(.key, .tranche) {
            set components = model.bom.%Get(tranche.product).%GetIterator()
            while components.%GetNext(.index, .component) {
                set past(component.part) = $get(past(component.part)) + (tranche.quantity * component.quantity)
            }
        }
        for i = 1:1:16 {
            set part = "PART"_$translate($justify(i, 3), " ", "0")
            do $$$AssertEquals(alone(part, "need") + $get(past(part)), $list(expected, i), asOf_" "_part)
        }
    }
    do $$$AssertTrue(model.elapsed.%Size() > 0, "a week on, some demand has elapsed")
}

Method Plan(pModel As %DynamicObject, pMode As %String, Output pPlan)
{
    do ##class(MondayRush.Engine).Prepare(pModel, pMode, .supply, .info)
    do ##class(MondayRush.Engine).Run(pModel, .supply, , .pPlan)
}

Method AssertTake(ByRef pPlan, pRow As %Integer, pPosition As %Integer, pKind As %String, pReference As %String, pQuantity As %Integer)
{
    set take = $get(pPlan("take", pRow, "X", pPosition))
    do $$$AssertTrue(take '= "", "take "_pPosition_" exists")
    return:take=""
    do $$$AssertEquals($list(take, 1)_" "_$list(take, 2)_" "_$list(take, 3), pKind_" "_pReference_" "_pQuantity, "take "_pPosition)
}

}
