/// the lead time statistics are Embedded Python (python/mondayrush/lead_times.py); these tests
/// go through the ObjectScript methods that call it, so they also prove the module is on the path
Class MondayRush.Tests.LeadTimesTest Extends %UnitTest.TestCase
{

Method TestOddCountTakesTheMiddle()
{
    do ..AssertMedian("9,2,5,", 5, "order of the input does not matter")
    do ..AssertMedian("7", 7, "single delivery")
}

Method TestEvenCountRoundsHalfUp()
{
    do ..AssertMedian("4,5,", 5, "4.5 goes up, Python's round() would say 4")
    do ..AssertMedian("5,6,", 6, "5.5")
    do ..AssertMedian("3,3,8,8,", 6, "5.5 between two runs")
    do ..AssertMedian("4,6,", 5, "whole average stays")
}

Method TestNoDeliveriesGivesNothing()
{
    do $$$AssertEquals(##class(MondayRush.PlanData).MedianLeadDays(""), "")
}

Method TestLateSupplierSummary()
{
    set lead = ##class(MondayRush.PlanData).LeadSummary("Prairie Crunch Snacks", "0,0,0,0,0,0,2,2,3,5,")
    do $$$AssertEquals(lead.deliveries, 10, "deliveries")
    do $$$AssertEquals(lead.lateDeliveries, 4, "late deliveries")
    do $$$AssertEquals(lead.medianDaysLate, 2.5, "median days late")
    do $$$AssertEquals(lead.reliability, 47, "reliability")
    do $$$AssertEquals(lead.explanation, "Prairie Crunch Snacks is late 40% of the time; plan on 3 extra days, 4 in a bad week.", "sentence")
}

Method TestSupplierThatIsNeverLate()
{
    set lead = ##class(MondayRush.PlanData).LeadSummary("Ribbon", "0,0,0,")
    do $$$AssertEquals(lead.reliability, 100, "always on time scores 100")
    do $$$AssertEquals(lead.%GetTypeOf("p90DaysLate"), "null", "no late delivery, no p90")
    do $$$AssertEquals(lead.explanation, "Ribbon was on time for all 3 deliveries.", "sentence")
}

Method TestSupplierWithNoDeliveries()
{
    set lead = ##class(MondayRush.PlanData).LeadSummary("New Co", "")
    do $$$AssertEquals(lead.deliveries, 0, "deliveries")
    do $$$AssertEquals(lead.%GetTypeOf("reliability"), "null", "no score without history")
}

Method TestPlanCarriesTheScoreForEverySupplier()
{
    set model = ##class(MondayRush.PlanData).Load(##class(MondayRush.Config).GetAsOf(), +##class(MondayRush.Config).GetMinDays())
    set plan = ##class(MondayRush.Readiness).Report(model, "riskAdjusted")
    set iterator = plan.suppliers.%GetIterator()
    set count = 0
    while iterator.%GetNext(.key, .supplier) {
        set count = count + 1
        do $$$AssertTrue(supplier.%Get("explanation") '= "", supplier.name_" has a sentence")
        do $$$AssertTrue((supplier.reliability >= 0) && (supplier.reliability <= 100), supplier.name_" score is 0 to 100")
    }
    do $$$AssertTrue(count > 0, "the plan lists suppliers")
}

Method AssertMedian(pDays As %String, pWant As %Integer, pLabel As %String)
{
    do $$$AssertEquals(+##class(MondayRush.PlanData).MedianLeadDays(pDays), pWant, pLabel)
}

}
