/// what the decision process does at each wake-up, and the times it waits
Class MondayRush.Tests.WhatsAppDecisionTest Extends MondayRush.Tests.Base
{

Parameter DEPUTY = "000000000003";

Method OnBeforeOneTest(pTestName As %String) As %Status
{
    set sc = ##super(pTestName)
    do ..Clean()
    return sc
}

Method OnAfterOneTest(pTestName As %String) As %Status
{
    do ..Clean()
    return ##super(pTestName)
}

/// the settings and the decision this suite touches go back to what they were
Method Clean()
{
    for key = "decisionRequests", "reminderMinutes", "escalateMinutes", "reminderSeconds", "escalateSeconds", "deputyNumber" {
        kill ^MondayRush("whatsapp", key)
    }
    set action = ..Top()
    do ##class(MondayRush.Workflow).Record(action.id, "reset", "", "", ..AsOf())
}

Method AsOf() As %Integer
{
    do ##class(MondayRush.ActionSync).Current(.asOfDay)
    return asOfDay
}

Method Top() As %DynamicObject
{
    return ##class(MondayRush.ActionSync).Current().%Get(0)
}

Method Decide(pId As %String, pDecision As %String, pDays As %String = "")
{
    do ##class(MondayRush.Workflow).Record(pId, pDecision, "test", pDays, ..AsOf())
}

Method TestDecidedEarlyStopsAtOnce()
{
    set id = ..Top().id, rules = "MondayRush.WhatsAppDecisionRules"
    do $$$AssertEquals($classmethod(rules, "Decide", "start", id, ""), "card", "waiting at the start")
    do ..Decide(id, "approve")
    for stage = "start", "first", "second" {
        do $$$AssertEquals($classmethod(rules, "Decide", stage, id, ..#DEPUTY), "stop", "approved, "_stage)
    }
    do ..Decide(id, "dismiss")
    do $$$AssertEquals($classmethod(rules, "Decide", "first", id, ""), "stop", "dismissed")
    do ..Decide(id, "snooze", 3)
    do $$$AssertEquals($classmethod(rules, "Decide", "first", id, ""), "stop", "snoozed")
    do $$$AssertEquals($classmethod(rules, "Decide", "first", "NO-SUCH-ACTION", ""), "stop", "gone from the plan")
    do $$$AssertNotTrue($classmethod(rules, "StillWaiting", id))
}

Method TestReminderOnlyWhenDecidedAfterIt()
{
    set id = ..Top().id, rules = "MondayRush.WhatsAppDecisionRules"
    do $$$AssertEquals($classmethod(rules, "Decide", "first", id, ..#DEPUTY), "remind")
    set reminder = $classmethod(rules, "ReminderRequest", id)
    do $$$AssertTrue(reminder.Text [ "Reminder: ", reminder.Text)
    do $$$AssertTrue(reminder.Text [ ("APPROVE:"_id), "it says what to reply")
    do ..Decide(id, "approve")
    do $$$AssertEquals($classmethod(rules, "Decide", "second", id, ..#DEPUTY), "stop", "decided after the reminder: nobody else is asked")
}

Method TestEscalationAsksTheDeputy()
{
    set top = ..Top(), rules = "MondayRush.WhatsAppDecisionRules"
    set ^MondayRush("whatsapp", "deputyNumber") = ..#DEPUTY
    do $$$AssertEquals($classmethod(rules, "Decide", "second", top.id, ..#DEPUTY), "deputy")
    set request = $classmethod(rules, "DeputyRequest", top.id)
    do $$$AssertEquals(request.To, ..#DEPUTY)
    do $$$AssertTrue(request.Text [ top.title, "the action")
    do $$$AssertTrue(request.Text [ ("APPROVE:"_top.id), "and how to answer")
    do $$$AssertTrue(request.Text [ ("DISMISS:"_top.id), request.Text)
}

Method TestEscalationWithoutDeputyEnds()
{
    set top = ..Top(), rules = "MondayRush.WhatsAppDecisionRules"
    do $$$AssertEquals($classmethod(rules, "DeputyNumber"), "", "none by default")
    do $$$AssertEquals($classmethod(rules, "Decide", "second", top.id, ""), "nobody")
    do $$$AssertTrue($classmethod(rules, "NoDeputy", top.id) [ "no deputy number is set")
    do $$$AssertEquals($classmethod(rules, "Done", top.id, "nobody"), "Decision request for "_top.id_" ended: no deputy")
}

Method TestTheWaits()
{
    set rules = "MondayRush.WhatsAppDecisionRules"
    do $$$AssertEquals($classmethod(rules, "ReminderSeconds"), 1800, "30 minutes by default")
    do $$$AssertEquals($classmethod(rules, "EscalateSeconds"), 3600, "60 minutes by default")
    do $$$AssertEquals($classmethod(rules, "SecondSeconds"), 1800, "the second wait is what is left")
    set ^MondayRush("whatsapp", "reminderMinutes") = 10, ^MondayRush("whatsapp", "escalateMinutes") = 45
    do $$$AssertEquals($classmethod(rules, "ReminderSeconds"), 600)
    do $$$AssertEquals($classmethod(rules, "SecondSeconds"), 2100)
    set ^MondayRush("whatsapp", "reminderSeconds") = 5, ^MondayRush("whatsapp", "escalateSeconds") = 12
    do $$$AssertEquals($classmethod(rules, "ReminderSeconds"), 5, "seconds win over minutes")
    do $$$AssertEquals($classmethod(rules, "EscalateSeconds"), 12)
    do $$$AssertEquals($classmethod(rules, "SecondSeconds"), 7)
    set ^MondayRush("whatsapp", "escalateSeconds") = 3
    do $$$AssertEquals($classmethod(rules, "SecondSeconds"), 1, "never less than a second")
}

Method TestTheSettingsAreChecked()
{
    set channel = "MondayRush.WhatsAppChannel"
    for bad = {"deputyNumber": "12ab"}, {"reminderMinutes": 0}, {"escalateMinutes": 5000}, {"reminderSeconds": "soon"}, {"decisionRequests": "maybe"}, {"escalateSeconds": -4} {
        do $$$AssertStatusNotOK($classmethod(channel, "Save", bad), bad.%ToJSON())
    }
    do $$$AssertNotTrue($classmethod(channel, "DecisionRequests"), "off by default")
    do $$$AssertEquals($classmethod(channel, "DeputyNumber"), "")
}

}
