/// "what changed since I last looked": the snapshot, the comparison and the text
Class MondayRush.Tests.ChangesTest Extends MondayRush.Tests.Base
{

Method TestNoSnapshotSaysSoAndHowToMakeOne()
{
    do $$$AssertEquals(##class(MondayRush.Changes).Count(), 0, "none kept")
    set report = ##class(MondayRush.Changes).Report()
    do $$$AssertEquals(report.hasSnapshot, 0, "no snapshot")
    do $$$AssertTrue(report.message [ "Mark as reviewed", "the message says how to make one")
    do $$$AssertTrue('(report.message [ "/monday-rush/"), "written for a person, with no address")
}

Method TestNothingChanged()
{
    set marked = ##class(MondayRush.Changes).Mark()
    do $$$AssertEquals(##class(MondayRush.Changes).Count(), 1, "one kept")
    set report = ##class(MondayRush.Changes).Report()
    do $$$AssertEquals(report.hasSnapshot, 1, "compared with the one just made")
    do $$$AssertEquals(report.changed, 0, "nothing changed")
    do $$$AssertEquals(report.packable.change, 0, "packable")
    do $$$AssertEquals(report.packable.now, marked.packable, "packable now")
    do $$$AssertEquals(report.revenueAtRisk.change, 0, "revenue at risk")
    do $$$AssertEquals(report.newActions.%Size() + report.goneActions.%Size() + report.decisionsMade.%Size(), 0, "no actions moved")
    do $$$AssertTrue(report.summary [ "nothing has changed", report.summary)
}

Method TestOneNewAction()
{
    // take a snapshot, then forget one action from it: the plan now has one the snapshot does not
    set then = ##class(MondayRush.Changes).Current()
    set dropped = then.actions.%Pop()
    set report = ##class(MondayRush.Changes).Compare(then, ##class(MondayRush.Changes).Current())
    do $$$AssertEquals(report.newActions.%Size(), 1, "one new action")
    do $$$AssertEquals(report.newActions.%Get(0).id, dropped.id, "the one that was dropped")
    do $$$AssertEquals(report.goneActions.%Size(), 0, "none gone")
    do $$$AssertEquals(report.changed, 1, "changed")
    do $$$AssertTrue(report.summary [ "1 new action", report.summary)
}

Method TestAnActionThatWentAway()
{
    set then = ##class(MondayRush.Changes).Current()
    do then.actions.%Push({"id": "REORDER-GONE", "title": "Reorder something that is no longer short", "state": "undecided", "severity": 3, "moneyAtStake": 1000})
    set report = ##class(MondayRush.Changes).Compare(then, ##class(MondayRush.Changes).Current())
    do $$$AssertEquals(report.goneActions.%Size(), 1, "one gone")
    do $$$AssertEquals(report.goneActions.%Get(0).id, "REORDER-GONE")
    do $$$AssertTrue(report.summary [ "1 action gone", report.summary)
}

Method TestADecisionMadeSince()
{
    set top = ##class(MondayRush.ActionSync).Current(.asOfDay).%Get(0)
    // a decision left over from earlier would hide the one made here
    do ##class(MondayRush.Workflow).Record(top.id, "reset", "", "", asOfDay)
    do ##class(MondayRush.Changes).Mark()
    do ##class(MondayRush.Workflow).Record(top.id, "approve", "test", "", asOfDay)
    set report = ##class(MondayRush.Changes).Report()
    do ##class(MondayRush.Workflow).Record(top.id, "reset", "", "", asOfDay)
    do $$$AssertEquals(report.decisionsMade.%Size(), 1, "one decision")
    do $$$AssertEquals(report.decisionsMade.%Get(0).id, top.id, "on the top action")
    do $$$AssertEquals(report.decisionsMade.%Get(0).was, "undecided", "was")
    do $$$AssertEquals(report.decisionsMade.%Get(0).now, "approved", "now")
}

Method TestOneHold()
{
    do ##class(MondayRush.Changes).Mark()
    set lot = ##class(MondayRush.Tests.SlackHoldsTest).UsedLot()
    do ##class(MondayRush.Holds).Place(lot, "test", .code, .error)
    set report = ##class(MondayRush.Changes).Report()
    do ##class(MondayRush.Holds).Release(lot)
    do $$$AssertEquals(report.holdsAdded.%Size(), 1, "one hold added")
    do $$$AssertEquals(report.holdsAdded.%Get(0), lot, "the lot")
    do $$$AssertEquals(report.holdsReleased.%Size(), 0, "none released")
    do $$$AssertTrue(report.packable.change < 0, "holding it lowers the packable baskets: "_report.packable.change)
    do $$$AssertTrue(report.revenueAtRisk.change > 0, "and raises the revenue at risk")
    do $$$AssertTrue(report.summary [ "holds +1 -0", report.summary)
    // released again, against a snapshot that has the hold: the other way round
    do ##class(MondayRush.Holds).Place(lot, "test", .code, .error)
    do ##class(MondayRush.Changes).Mark()
    do ##class(MondayRush.Holds).Release(lot)
    set back = ##class(MondayRush.Changes).Report()
    do $$$AssertEquals(back.holdsReleased.%Size(), 1, "one released")
    do $$$AssertTrue(back.packable.change > 0, "releasing it gives the baskets back")
}

Method TestAChangedDate()
{
    do ##class(MondayRush.Changes).Mark()
    do ##class(MondayRush.Config).SetAsOf("2026-12-08")
    set report = ##class(MondayRush.Changes).Report()
    do $$$AssertEquals(report.dateChanged, 1, "the date moved")
    do $$$AssertEquals(report.since.asOf, "2026-12-11", "snapshot date")
    do $$$AssertEquals(report.asOf, "2026-12-08", "now")
    do $$$AssertEquals(report.changed, 1, "changed")
    do $$$AssertTrue(report.summary [ "date moved to 2026-12-08", report.summary)
}

Method TestAHumidityAlertOpenedOrClosed()
{
    set then = ##class(MondayRush.Changes).Current()
    set now = ##class(MondayRush.Changes).Current()
    do now.humidity.%Push({"locationId": "LOC-X", "level": "critical"})
    set opened = ##class(MondayRush.Changes).Compare(then, now)
    do $$$AssertEquals(opened.humidityOpened.%Get(0), "LOC-X", "opened")
    do $$$AssertTrue(opened.summary [ "humidity alert opened", opened.summary)
    set closed = ##class(MondayRush.Changes).Compare(now, then)
    do $$$AssertEquals(closed.humidityClosed.%Get(0), "LOC-X", "closed")
}

Method TestOnlyTheLastTenAreKept()
{
    for i = 1:1:13 do ##class(MondayRush.Changes).Mark()
    do $$$AssertEquals(##class(MondayRush.Changes).Count(), 10, "ten kept")
    do $$$AssertEquals(##class(MondayRush.Changes).Last().number, +$get(^MondayRush("snapshot", "seq")), "the newest is the last made")
}

/// the numbers in the snapshot are the numbers of the plan, not a second calculation
Method TestSnapshotHoldsThePlanNumbers()
{
    set snapshot = ##class(MondayRush.Changes).Mark()
    set model = ##class(MondayRush.PlanData).Load(##class(MondayRush.Config).GetAsOf(), ##class(MondayRush.Config).GetMinDays())
    set report = ##class(MondayRush.Readiness).Report(model, ##class(MondayRush.Config).GetMode())
    do $$$AssertEquals(snapshot.packable, report.totals.buildableBaskets, "packable")
    do $$$AssertEquals(snapshot.revenueAtRisk, report.totals.revenueAtRisk, "revenue at risk")
    do $$$AssertEquals(snapshot.actions.%Size(), ##class(MondayRush.ActionSync).Current().%Size(), "every action is in it")
    do $$$AssertEquals(snapshot.asOf, ##class(MondayRush.Config).GetAsOf(), "date")
}


Method TestWhatsAppChanges()
{
    set chat = "test-chat-changes", handler = "MondayRush.WhatsAppChat"
    set reply = $classmethod(handler, "Handle", chat, "CHANGES", .list)
    do $$$AssertTrue(reply [ "Mark as reviewed", "no snapshot says how to make one: "_reply)
    do $$$AssertTrue($classmethod(handler, "Help") [ "CHANGES", "HELP lists it")
    do ##class(MondayRush.Changes).Mark()
    set reply = $classmethod(handler, "Handle", chat, "changes", .list)
    do $$$AssertTrue(reply [ "nothing has changed", reply)
    do $$$AssertEquals($length(reply, $char(10)), 2, "two lines when nothing changed: "_reply)
    set lot = ##class(MondayRush.Tests.SlackHoldsTest).UsedLot()
    do ##class(MondayRush.Holds).Place(lot, "test", .code, .error)
    set reply = $classmethod(handler, "Handle", chat, "CHANGES", .list)
    do ##class(MondayRush.Holds).Release(lot)
    do $$$AssertTrue(($length(reply, $char(10)) >= 2) && ($length(reply, $char(10)) <= 3), "two or three lines: "_reply)
    do $$$AssertTrue(reply [ "holds +1 -0", reply)
    do $$$AssertTrue(reply [ "packable baskets", reply)
}

}
