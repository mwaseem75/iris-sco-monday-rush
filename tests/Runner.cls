/// the manager's status says nothing about failed asserts, so read the results back
Class MondayRush.Tests.Runner
{

/// every suite, or only pOnly (for example "RefreshTest") while working on one
ClassMethod Run(pOnly As %String = "") As %Status
{
    set total = 0, failed = 0, sc = $$$OK
    for suite = "LotRuleTest", "ExpiryBucketTest", "LateOrderTest", "PlanRulesTest", "LeadTimesTest", "SlackHoldsTest", "RefreshTest", "ExplainTest", "ChangesTest", "StoreOrdersTest", "PlanEngineTest", "PlanActionsTest", "WorkflowTest", "WeatherTest", "WhatsAppTest", "WhatsAppDecisionTest", "WhatsAppCheckTest", "WhatsAppTestMessageTest", "AnalyticsLibraryTest" {
        continue:((pOnly '= "") && (pOnly '= suite))
        set sc = ..RunOne("MondayRush.Tests."_suite, .total, .failed)
        quit:$$$ISERR(sc)
    }
    if $$$ISERR(sc) return sc
    write "RESULT ", total - failed, " of ", total, " test methods passed", !
    if failed > 0 return $$$ERROR($$$GeneralError, failed_" of "_total_" test methods failed")
    return $$$OK
}

ClassMethod RunOne(pClass As %String, ByRef pTotal As %Integer, ByRef pFailed As %Integer) As %Status [ Private ]
{
    // /noload still wants a real test root, borrow one
    set hadRoot = $data(^UnitTestRoot), savedRoot = $get(^UnitTestRoot)
    set ^UnitTestRoot = ##class(%File).ManagerDirectory()
    set sc = ##class(%UnitTest.Manager).DebugRunTestCase("", pClass, "/noload/nodelete")
    if hadRoot { set ^UnitTestRoot = savedRoot } else { kill ^UnitTestRoot }
    if $$$ISERR(sc) return sc
    set run = $order(^UnitTest.Result(""), -1)
    set rows = ##class(%SQL.Statement).%ExecDirect(,
        "SELECT Name, Status FROM %UnitTest_Result.TestMethod WHERE TestCase->TestSuite->TestInstance->InstanceIndex = ? ORDER BY Name",
        run)
    if rows.%SQLCODE < 0 return $$$ERROR($$$GeneralError, "SQL "_rows.%SQLCODE_" "_rows.%Message)
    set found = 0
    write !
    while rows.%Next() {
        set found = found + 1
        set passed = (rows.%Get("Status") = 1)
        if 'passed set pFailed = pFailed + 1
        write "RESULT ", $select(passed: "PASS", 1: "FAIL"), "  ", $piece(pClass, ".", *), ".", rows.%Get("Name"), !
    }
    set pTotal = pTotal + found
    // no results must not count as success, and one silent class must not hide behind the others
    if found = 0 return $$$ERROR($$$GeneralError, "No test results for "_pClass)
    return $$$OK
}

}
