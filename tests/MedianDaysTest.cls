/// the median lead time is the one piece written in embedded Python
Class MondayRush.Tests.MedianDaysTest Extends %UnitTest.TestCase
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
    do $$$AssertEquals(##class(MondayRush.PlanData).MedianDays(""), "")
}

Method AssertMedian(pDays As %String, pWant As %Integer, pLabel As %String)
{
    do $$$AssertEquals(+##class(MondayRush.PlanData).MedianDays(pDays), pWant, pLabel)
}

}
