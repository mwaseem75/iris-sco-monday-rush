/// default settings per test, user settings restored after
Class MondayRush.Tests.Base Extends %UnitTest.TestCase
{

Property Saved As %String [ MultiDimensional ];

Property SavedHolds As %String [ MultiDimensional ];

Method OnBeforeOneTest(pTestName As %String) As %Status
{
    // keep the settings the tests play with away from the real issues, timer included
    set ^||MondayRushNoSync = 1
    lock +^MondayRush("sync", "live"):60
    if '$test return $$$ERROR($$$GeneralError, "A sync is running, try again")
    kill i%Saved, i%SavedHolds
    // holds are part of the plan, so a test starts with none and gives the user's back
    merge i%SavedHolds = ^MondayRush("hold")
    do ##class(MondayRush.Holds).Clear()
    for key = "asOf", "minDays", "boundary", "headline", "mode", "spread", "includePast" {
        if $data(^MondayRush(key)) set i%Saved(key) = ^MondayRush(key)
        kill ^MondayRush(key)
    }
    // the cubes may have been built for the user's settings
    return ##class(MondayRush.Cubes).EnsureCurrent()
}

Method OnAfterOneTest(pTestName As %String) As %Status
{
    do ##class(MondayRush.Holds).Clear()
    merge ^MondayRush("hold") = i%SavedHolds
    for key = "asOf", "minDays", "boundary", "headline", "mode", "spread", "includePast" {
        kill ^MondayRush(key)
        if $data(i%Saved(key)) set ^MondayRush(key) = i%Saved(key)
    }
    set sc = ##class(MondayRush.Cubes).EnsureCurrent()
    lock -^MondayRush("sync", "live")
    kill ^||MondayRushNoSync
    return sc
}

// tests pinned to row values carry a second set of figures for this scenario
Method Frost() As %Boolean
{
    return $get(^MondayRush("install", "scenario")) = "frost-week"
}

// first cell, empty = 0
Method CubeValue(pCube As %String, pMeasure As %String, pFilter As %String) As %Numeric
{
    set result = ##class(%DeepSee.ResultSet).%New()
    do $$$AssertStatusOK(result.%PrepareMDX("SELECT [Measures].["_pMeasure_"] ON 0 FROM ["_pCube_"] WHERE "_pFilter))
    do $$$AssertStatusOK(result.%Execute())
    return +result.%GetOrdinalValue(1)
}

}
