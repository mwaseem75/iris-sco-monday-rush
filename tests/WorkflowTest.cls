/// own scope, never touches real decisions or issues
Class MondayRush.Tests.WorkflowTest Extends %UnitTest.TestCase
{

Parameter SCOPE = "test";

Property Day As %Integer;

Method OnBeforeOneTest(pTestName As %String) As %Status
{
    set ..Day = $zdateh("2026-12-11", 3)
    return ..Clean()
}

Method OnAfterOneTest(pTestName As %String) As %Status
{
    return ..Clean()
}

Method Clean() As %Status
{
    kill ^MondayRush("decision", ..#SCOPE)
    set rows = ##class(%SQL.Statement).%ExecDirect(, "DELETE FROM SC_Data.Issue WHERE source = ?", ##class(MondayRush.Workflow).Source(..#SCOPE))
    if rows.%SQLCODE < 0 return $$$ERROR($$$GeneralError, "cleanup SQL "_rows.%SQLCODE)
    return $$$OK
}

Method TestSyncTwiceChangesNothing()
{
    set actions = [(..Fake("A", 1)), (..Fake("B", 3)), (..Fake("C", 4))]
    do ..AssertSync(actions, 2, 0, 0, "first run: severity 4 gets no issue")
    do ..AssertSync(actions, 0, 0, 0, "second run")
    do $$$AssertEquals(..OpenIssues(), 2)
}

Method TestSeverityIsStoredScoWay()
{
    do ..Sync([(..Fake("A", 1)), (..Fake("C", 3))])
    set issue = ..Issue("A")
    do $$$AssertEquals(issue.severity, 3, "our 1 is SCO's High")
    do $$$AssertEquals(..Issue("C").severity, 1)
    do $$$AssertEquals(issue.description, "Title A")
    for expected = "Why: Why A", "Owner: Buyer", "Due: 2026-12-20", "part PART001", "quantity=5" {
        do $$$AssertTrue(issue.issueData [ expected, "issue text has "_expected)
    }
}

Method TestCapAtTwentyFive()
{
    set actions = []
    for i = 1:1:30 do actions.%Push(..Fake("N"_i, 2))
    do actions.%Push(..Fake("LOW", 5))
    do ..AssertSync(actions, 25, 0, 0, "capped")
    do $$$AssertEquals(..OpenIssues(), 25)

    // an approved action keeps a place even from the bottom of the list
    do ..Decide("N30", "approve", "")
    do ..AssertSync(actions, 1, 0, 1, "N30 in, the lowest undecided one out")
    do $$$AssertEquals(..OpenIssues(), 25)
    do $$$AssertEquals(..Issue("N30").status, "workflow action triggered")
}

// surplus gets five places at most, the biggest ones
Method TestWriteOffSlots()
{
    set actions = []
    for i = 1:1:30 do actions.%Push(..Fake("R"_i, 2))
    for i = 1:1:8 do actions.%Push(..Fake("W"_i, 2, "WRITE_OFF_OR_SELL", i * 100))
    set result = ..Sync(actions)
    do $$$AssertEquals(result.openIssues, 25)
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Data.Issue WHERE source = ? AND issueCategory = ?",
        ##class(MondayRush.Workflow).Source(..#SCOPE), "WRITE_OFF_OR_SELL")
    do rows.%Next()
    do $$$AssertEquals(+rows.%Get("n"), 5)
    do ..Issue("W8")
    do ..Issue("W4")
    do $$$AssertEquals(result.leftOut.%Size(), 38 - 25)
    set capped = 0, full = 0, iterator = result.leftOut.%GetIterator()
    while iterator.%GetNext(.key, .item) {
        if item.reason [ "largest write-offs" set capped = capped + 1
        if item.reason [ "places are taken" set full = full + 1
    }
    do $$$AssertEquals(capped_"/"_full, "3/10")
}

Method TestSyncTaskInstallsOnce()
{
    do $$$AssertStatusOK(##class(MondayRush.SyncTask).Install())
    do $$$AssertStatusOK(##class(MondayRush.SyncTask).Install())
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM %SYS.Task WHERE Name = ? AND StartDate <= CURRENT_DATE", "MondayRush action sync")
    do rows.%Next()
    do $$$AssertEquals(+rows.%Get("n"), 1)
}

Method TestChangedAndGone()
{
    set a = ..Fake("A", 2), b = ..Fake("B", 2)
    do ..Sync([(a), (b)])
    do a.%Set("why", "A new reason")
    do a.%Set("dueDate", "2026-12-22")
    do ..AssertSync([(a)], 0, 1, 1, "A changed, B gone")
    do $$$AssertTrue(..Issue("A").issueData [ "A new reason")
    do $$$AssertEquals(..Issue("B").status, "closed")
    do $$$AssertEquals(..Issue("B").resolutionType, "noLongerValid")
    do ..AssertSync([(a)], 0, 0, 0, "and then nothing")
}

Method TestApprove()
{
    set actions = [(..Fake("A", 1))]
    do ..Sync(actions)
    do ..Decide("A", "approve", "ordered by phone")
    do ..Sync(actions)
    set issue = ..Issue("A")
    do $$$AssertEquals(issue.status, "workflow action triggered")
    do $$$AssertEquals(issue.resolutionUser, "Sam")
    do $$$AssertTrue(issue.resolutionNote [ "ordered by phone")
    set split = ##class(MondayRush.Workflow).Apply(actions, ..Day, ..#SCOPE)
    do $$$AssertEquals(split.visible.%Get(0).decision.state, "approved")
}

Method TestDismiss()
{
    set actions = [(..Fake("A", 1)), (..Fake("B", 1))]
    do ..Sync(actions)
    do ..Decide("A", "dismiss", "not needed")
    do ..Sync(actions)
    set split = ##class(MondayRush.Workflow).Apply(actions, ..Day, ..#SCOPE)
    do $$$AssertEquals(split.visible.%Size(), 1)
    do $$$AssertEquals(split.hidden.%Get(0).id, "A")
    set issue = ..Issue("A")
    do $$$AssertEquals(issue.status, "closed")
    do $$$AssertEquals(issue.resolutionType, "manual")
    do $$$AssertTrue(issue.resolutionNote [ "not needed")
    do ..AssertSync(actions, 0, 0, 0, "stays dismissed")

    do ..Decide("A", "reset", "")
    do ..AssertSync(actions, 0, 1, 0, "reset reopens the same issue")
    do $$$AssertEquals(..Issue("A").status, "open")
}

Method TestSnoozeEndsOnItsDate()
{
    set actions = [(..Fake("A", 1))]
    do ..Sync(actions)
    do $$$AssertStatusOK(##class(MondayRush.Workflow).Record("A", "snooze", "after the weekend", 3, ..Day, ..#SCOPE))
    do ..AssertSync(actions, 0, 0, 1, "snoozed")
    do $$$AssertEquals(##class(MondayRush.Workflow).Apply(actions, ..Day + 2, ..#SCOPE).visible.%Size(), 0, "hidden the day before")
    do $$$AssertEquals(##class(MondayRush.Workflow).Apply(actions, ..Day + 3, ..#SCOPE).visible.%Size(), 1, "back on the date")
    do ##class(MondayRush.Workflow).Sync(actions, ..Day + 3, ..#SCOPE)
    do $$$AssertEquals(..Issue("A").status, "open")
}

// a mode change can drop an action and bring it back; the decision has to survive that
Method TestDecisionSurvivesAbsentAction()
{
    set both = [(..Fake("A", 1)), (..Fake("B", 1))], other = [(..Fake("B", 1))]
    do ..Sync(both)
    do ..Decide("A", "approve", "called them")
    do ..Sync(both)

    do ..AssertSync(other, 0, 0, 1, "A absent: its issue closes")
    do $$$AssertEquals(..Issue("A").status, "closed")
    do $$$AssertEquals(##class(MondayRush.Workflow).DecisionFor("A", ..Day, ..#SCOPE).state, "approved", "decision kept")

    do ..AssertSync(both, 0, 1, 0, "A back: same issue, approved again")
    do $$$AssertEquals(..Issue("A").status, "workflow action triggered")
    do $$$AssertTrue(..Issue("A").resolutionNote [ "called them")

    do ..Decide("A", "dismiss", "")
    do ..Sync(other)
    do ..Sync(both)
    do $$$AssertEquals(##class(MondayRush.Workflow).Apply(both, ..Day, ..#SCOPE).hidden.%Get(0).id, "A", "still dismissed")
}

Method TestSaveSettingsAllOrNothing()
{
    set before = ##class(MondayRush.Config).GetAsOf()_" "_##class(MondayRush.Config).GetMode()
    do $$$AssertStatusNotOK(##class(MondayRush.Config).Save({"asOf": "2026-12-14", "mode": "hopeful"}))
    do $$$AssertStatusNotOK(##class(MondayRush.Config).Save({}))
    do $$$AssertEquals(##class(MondayRush.Config).GetAsOf()_" "_##class(MondayRush.Config).GetMode(), before)
}

Method TestBadDecisions()
{
    do $$$AssertStatusNotOK(##class(MondayRush.Workflow).Record("A", "maybe", "", "", ..Day, ..#SCOPE))
    do $$$AssertStatusNotOK(##class(MondayRush.Workflow).Record("A", "snooze", "", "", ..Day, ..#SCOPE))
    do $$$AssertStatusNotOK(##class(MondayRush.Workflow).Record("A", "snooze", "", 0, ..Day, ..#SCOPE))
}

Method TestBriefingFollowsDecisions()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do ##class(MondayRush.Tests.PlanModel).Demand(model, "r1", "2026-12-20", 10)
    set before = ##class(MondayRush.Briefing).Build(model, "promised", ..#SCOPE)
    do $$$AssertEquals(before.needsDecision.%Get(0).id, "REORDER-X")

    do ..Decide("REORDER-X", "approve", "PO sent")
    set approved = ##class(MondayRush.Briefing).Build(model, "promised", ..#SCOPE)
    do $$$AssertEquals(approved.approvedCount, 1)
    do $$$AssertEquals(approved.needsDecision.%Size(), 0)
    do $$$AssertTrue(approved.text [ "Approved, waiting for delivery (1)", approved.text)

    do ..Decide("REORDER-X", "dismiss", "")
    set dismissed = ##class(MondayRush.Briefing).Build(model, "promised", ..#SCOPE)
    do $$$AssertEquals(dismissed.approvedCount, 0)
    do $$$AssertTrue(dismissed.text '[ "Reorder 10", "a dismissed action is not in the briefing")
}

Method TestIdsAreStable()
{
    set first = "", second = ""
    for run = 1, 2 {
        set model = ##class(MondayRush.PlanData).Load("2026-12-11", 21, "weekly", 0)
        set iterator = ##class(MondayRush.Actions).Build(model, "riskAdjusted").%GetIterator()
        set ids = ""
        while iterator.%GetNext(.key, .action) {
            set ids = ids_action.id_" "
        }
        if run = 1 { set first = ids } else { set second = ids }
    }
    do $$$AssertTrue(first '= "")
    do $$$AssertEquals(first, second)
}

Method Fake(pId As %String, pSeverity As %Integer, pType As %String = "REORDER", pMoney As %Integer = 0) As %DynamicObject
{
    set action = {"id": (pId), "type": (pType), "title": ("Title "_pId), "why": ("Why "_pId), "suggestedOwner": "Buyer",
        "dueDate": "2026-12-20", "evidence": {"quantity": 5},
        "links": {"part": "PART001", "poIds": [], "supplierIds": [], "shipmentIds": [], "lotUids": []}}
    do action.%Set("severity", pSeverity, "number")
    do action.%Set("moneyAtStake", pMoney, "number")
    return action
}

Method Sync(pActions As %DynamicArray) As %DynamicObject
{
    return ##class(MondayRush.Workflow).Sync(pActions, ..Day, ..#SCOPE)
}

Method Decide(pId As %String, pDecision As %String, pNote As %String)
{
    do $$$AssertStatusOK(##class(MondayRush.Workflow).Record(pId, pDecision, pNote, "", ..Day, ..#SCOPE))
}

Method AssertSync(pActions As %DynamicArray, pCreated As %Integer, pUpdated As %Integer, pClosed As %Integer, pLabel As %String)
{
    set result = ..Sync(pActions)
    do $$$AssertEquals(result.created_"/"_result.updated_"/"_result.closed, pCreated_"/"_pUpdated_"/"_pClosed, "created/updated/closed, "_pLabel)
}

Method OpenIssues() As %Integer
{
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Data.Issue WHERE source = ? AND status <> ?",
        ##class(MondayRush.Workflow).Source(..#SCOPE), "closed")
    do rows.%Next()
    return +rows.%Get("n")
}

Method Issue(pActionId As %String) As %RegisteredObject
{
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID FROM SC_Data.Issue WHERE uid = ?",
        ##class(MondayRush.Workflow).IssueUid(pActionId, ..#SCOPE))
    do $$$AssertTrue(rows.%Next(), "issue for "_pActionId_" exists")
    return ##class(SC.Data.Issue).%OpenId(rows.%Get("ID"), 0)
}

}
