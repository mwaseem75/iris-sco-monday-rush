/// delivery slack and quality holds, on the contest data. Holds are cleared before and after
/// every test by the base class
Class MondayRush.Tests.SlackHoldsTest Extends MondayRush.Tests.Base
{

/// a lot the plan really uses: the PART008 lot it takes most from. PART008 is what limits the
/// first baskets, so holding that lot costs baskets
ClassMethod UsedLot() As %String [ Private ]
{
    do ##class(MondayRush.Slack).Context(.model, .supply, .info, .base)
    set part = "", best = 0, found = ""
    set iterator = model.lots.%GetIterator()
    while iterator.%GetNext(.key, .lot) {
        continue:(lot.part '= "PART008")
        set used = $listget($get(base("lot", lot.uid)), 1)
        if used > best set best = used, found = lot.uid
    }
    return found
}

Method TestZeroDelayIsToday()
{
    set result = ##class(MondayRush.Slack).WhatIf("SUP-0006", 0, .code, .error)
    do $$$AssertEquals(code, 200, "answer code")
    do $$$AssertEquals(result.packable, result.packableToday, "no delay, same baskets")
    do $$$AssertEquals(result.change, 0, "no change")
    do $$$AssertEquals(result.firstFailingBasket, "", "nothing fails")
}

Method TestLongerDelayNeverPacksMore()
{
    set last = ""
    for days = 0:1:14 {
        set result = ##class(MondayRush.Slack).WhatIf("SUP-0004", days, .code, .error)
        if last '= "" do $$$AssertTrue(result.packable <= last, "day "_days_" packs no more than the day before")
        set last = result.packable
    }
}

Method TestSlackIsTheLastDayWithoutALoss()
{
    set all = ##class(MondayRush.Slack).All()
    do $$$AssertEquals(all.suppliers.%Size(), 6, "six suppliers")
    set iterator = all.suppliers.%GetIterator()
    while iterator.%GetNext(.key, .supplier) {
        set at = ##class(MondayRush.Slack).WhatIf(supplier.supplierId, supplier.slackDays, .code)
        do $$$AssertEquals(at.change, 0, supplier.name_" loses nothing at its slack")
        if 'supplier.slackAtLeast {
            set after = ##class(MondayRush.Slack).WhatIf(supplier.supplierId, supplier.slackDays + 1, .code)
            do $$$AssertTrue(after.change < 0, supplier.name_" loses baskets one day later")
            do $$$AssertEquals(supplier.zeroSlack, (supplier.slackDays = 0), "zero slack flag")
        }
    }
    do $$$AssertTrue(all.weakest '= "", "a weakest supplier is named")
}

Method TestSupplierCanBeNamedInAnyWay()
{
    set byId = ##class(MondayRush.Slack).WhatIf("sup-0006", 3, .code)
    set byName = ##class(MondayRush.Slack).WhatIf("RIBBON", 3, .code)
    do $$$AssertEquals(byName.supplierId, "SUP-0006", "part of the name, any case")
    do $$$AssertEquals(byName.packable, byId.packable, "same answer")
}

Method TestBadAskIsAnswered()
{
    do ##class(MondayRush.Slack).WhatIf("nobody", 3, .code, .error)
    do $$$AssertEquals(code, 404, "unknown supplier")
    // two names contain "co"
    do ##class(MondayRush.Slack).WhatIf("co", 3, .code, .error)
    do $$$AssertEquals(code, 400, "ambiguous name")
    do ##class(MondayRush.Slack).WhatIf("SUP-0001", 15, .code, .error)
    do $$$AssertEquals(code, 400, "too many days")
    do ##class(MondayRush.Slack).WhatIf("SUP-0001", "x", .code, .error)
    do $$$AssertEquals(code, 400, "not a number")
    do ##class(MondayRush.Slack).WhatIf("SUP-0001", -1, .code, .error)
    do $$$AssertEquals(code, 400, "negative")
}

Method TestAnswerIsCachedUntilSomethingMoves()
{
    do ##class(MondayRush.Slack).ClearCache()
    do ##class(MondayRush.Slack).All(.cached)
    do $$$AssertEquals(cached, 0, "first answer is worked out")
    do ##class(MondayRush.Slack).All(.cached)
    do $$$AssertEquals(cached, 1, "second answer comes from the cache")
    set ^MondayRush("minDays") = 30
    do ##class(MondayRush.Slack).All(.cached)
    do $$$AssertEquals(cached, 0, "another day limit is another answer")
    do ##class(MondayRush.Slack).ClearCache()
}

Method TestHoldChangesThePlanAndReleaseRestoresIt()
{
    set lot = ..UsedLot()
    set before = ##class(MondayRush.Slack).PlanDigest()
    set result = ##class(MondayRush.Holds).Place(lot, "mould at receiving", .code, .error, .already)
    do $$$AssertEquals(code, 200, "hold placed")
    do $$$AssertEquals(already, 0, "not held before")
    do $$$AssertTrue(result.impact.basketsLost > 0, "the plan loses baskets")
    do $$$AssertTrue(result.impact.revenueNewlyAtRisk > 0, "more revenue at risk")
    do $$$AssertTrue(result.impact.firstFailingBasket '= "", "a first failing basket is named")
    do $$$AssertEquals(result.heldBy, "demo", "no personal data")
    set held = ##class(MondayRush.Slack).PlanDigest()
    do $$$AssertEquals(held.packable, before.packable - result.impact.basketsLost, "impact matches the plan")

    set released = ##class(MondayRush.Holds).Release(lot, .code)
    do $$$AssertEquals(code, 200, "released")
    set after = ##class(MondayRush.Slack).PlanDigest()
    do $$$AssertEquals(after.packable, before.packable, "same baskets as before the hold")
    do $$$AssertEquals(after.revenueAtRisk, before.revenueAtRisk, "same revenue at risk")
}

Method TestSecondHoldChangesNothing()
{
    set lot = ..UsedLot()
    do ##class(MondayRush.Holds).Place(lot, "first", .code, .error, .already)
    set version = ##class(MondayRush.Holds).Version()
    set again = ##class(MondayRush.Holds).Place(lot, "second", .code, .error, .already)
    do $$$AssertEquals(already, 1, "already held")
    do $$$AssertEquals(code, 200, "still a good answer")
    do $$$AssertEquals(##class(MondayRush.Holds).Count(), 1, "one hold")
    do $$$AssertEquals(##class(MondayRush.Holds).Version(), version, "the store did not move")
    do $$$AssertEquals(again.reason, "first", "the first reason stays")
    do $$$AssertTrue(again.impact.basketsLost > 0, "the answer still tells the impact")
}

Method TestUnknownLotAndLotNotHeld()
{
    do ##class(MondayRush.Holds).Place("no-such-lot", "x", .code, .error)
    do $$$AssertEquals(code, 404, "unknown lot")
    do $$$AssertEquals(##class(MondayRush.Holds).Count(), 0, "nothing stored")
    do ##class(MondayRush.Holds).Release(..UsedLot(), .code, .error)
    do $$$AssertEquals(code, 404, "a lot that is not held cannot be released")
}

Method TestNextLotSkipsAHeldLot()
{
    set first = ##class(MondayRush.Lots).Next("PART003", , , .code)
    set lot = first.lot.uid
    do ##class(MondayRush.Holds).Place(lot, "recall", .code)
    set next = ##class(MondayRush.Lots).Next("PART003", , , .code)
    do $$$AssertTrue(next.lot.uid '= lot, "another lot is offered")
    set found = 0, iterator = next.skipped.%GetIterator()
    while iterator.%GetNext(.key, .skipped) {
        if (skipped.uid = lot) && (skipped.reason = "held") set found = 1
    }
    do $$$AssertEquals(found, 1, "the held lot is listed as skipped, reason held")
    do $$$AssertTrue(next.why [ "on quality hold", "the sentence says so")
}

Method TestHeldLotsAreLeftOutOfTheExpiryFigures()
{
    set asOf = ##class(MondayRush.Config).GetAsOf()
    set total = ##class(MondayRush.Metrics).Summary().expiry.totalQuantity
    set lot = ..UsedLot()
    do ##class(MondayRush.Holds).Place(lot, "x", .code)
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT quantity FROM SC_Data.ProductInventory WHERE uid = ?", lot)
    do rows.%Next()
    do $$$AssertEquals(##class(MondayRush.Metrics).Summary().expiry.totalQuantity, total - rows.%Get("quantity"), "stock on hold is not counted")
}

/// the chat commands, through the same handler the webhook uses
Method TestWhatsAppCommands()
{
    set chat = "test-chat-slack", handler = "MondayRush.WhatsAppChat"
    set reply = $classmethod(handler, "Handle", chat, "WHATIF SUP-0004 2", .list)
    do $$$AssertTrue(reply [ "Harvest Hollow Nut Co. 2 days late", reply)
    do $$$AssertTrue(reply [ "7,075 of 10,577 baskets", reply)
    do $$$AssertTrue(reply [ "Dark Chocolate Santas", "names the limiting part")
    set reply = $classmethod(handler, "Handle", chat, "whatif harvest 1", .list)
    do $$$AssertTrue(reply [ "No basket gets worse", reply)
    for text = "WHATIF", "WHATIF nobody 2", "WHATIF SUP-0004 99", "WHATIF SUP-0004 x", "WHATIF SUP-0004 -1" {
        set reply = $classmethod(handler, "Handle", chat, text, .list)
        do $$$AssertTrue(reply [ "WHATIF Ribbon 3", "friendly, with an example: "_text_" gave "_reply)
    }

    set lot = ..UsedLot(), short = $extract(lot, 1, 8)
    set reply = $classmethod(handler, "Handle", chat, "HOLD "_short, .list)
    do $$$AssertEquals($length(reply, $char(10)), 2, "two lines: "_reply)
    do $$$AssertTrue(reply [ "is on hold", reply)
    do $$$AssertEquals(##class(MondayRush.Holds).Count(), 1)
    set reply = $classmethod(handler, "Handle", chat, "HOLD "_short, .list)
    do $$$AssertTrue(reply [ "was already on hold", reply)
    do $$$AssertEquals(##class(MondayRush.Holds).Count(), 1, "still one")
    set reply = $classmethod(handler, "Handle", chat, "RELEASE "_short, .list)
    do $$$AssertEquals($length(reply, $char(10)), 2, "two lines: "_reply)
    do $$$AssertTrue(reply [ "is released", reply)
    do $$$AssertEquals(##class(MondayRush.Holds).Count(), 0)
    set reply = $classmethod(handler, "Handle", chat, "RELEASE "_short, .list)
    do $$$AssertTrue(reply [ "not on hold", reply)
    for text = "HOLD", "HOLD abc", "HOLD zzzzzz", "RELEASE", "RELEASE zzzzzz" {
        set reply = $classmethod(handler, "Handle", chat, text, .list)
        do $$$AssertTrue($length(reply) > 10, "a reply for "_text)
        do $$$AssertEquals(##class(MondayRush.Holds).Count(), 0, text_" holds nothing")
    }
    kill ^MondayRush("whatsapp", "list", chat)
}

}
