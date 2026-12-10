Class MondayRush.Tests.LotRuleTest Extends MondayRush.Tests.Base
{

Method TestPart003Default()
{
    set result = ##class(MondayRush.Lots).Next("PART003", , , .code)
    do $$$AssertEquals(code, 200)
    do $$$AssertEquals(result.asOf, "2026-12-11")
    do $$$AssertEquals(result.minDays, 21)
    do $$$AssertEquals(result.cutoff, "2027-01-01")
    do ..AssertLot(result.lot, "111f92ef", "2027-01-11T14:26:00Z", "picked lot")
    do $$$AssertEquals(result.lot.quantity, 2960)
    do $$$AssertEquals(result.lot.daysToExpiry, 31)
    do ..AssertSkipped(result, 0, 5)
    do $$$AssertEquals(result.status, "ok")
    do $$$AssertEquals(result.%GetTypeOf("reason"), "null")
    do $$$AssertEquals(result.matchedBy, "id")
    do $$$AssertEquals(result.itemName, "Butter Sugar Cookies (12 ct)")
    do $$$AssertEquals(result.alternatives.%Size(), 2)
    do ..AssertLot(result.alternatives.%Get(0), "600db225", "2027-01-18T09:05:00Z", "first alternative")
    do ..AssertLot(result.alternatives.%Get(1), "a4e1dd1d", "2027-01-19T14:05:00Z", "second alternative")
}

// the pick expires on the cutoff day itself
Method TestPart004WithExpiredLot()
{
    set result = ##class(MondayRush.Lots).Next("PART004", , , .code)
    do $$$AssertEquals(code, 200)
    set first = result.skipped.%Get(0)
    do $$$AssertEquals(first.reason, "expired")
    do $$$AssertEquals(first.daysToExpiry, -11)
    if ..Frost() {
        // an added lot expires a few hours before the contest pick and pushes it down one
        do ..AssertLot(result.lot, "8ba2e63d", "2027-01-01T07:30:00Z", "picked lot")
        do ..AssertSkipped(result, 2, 4)
        do ..AssertLot(result.alternatives.%Get(0), "d205327a", "2027-01-01T11:05:00Z", "first alternative")
        do ..AssertLot(result.alternatives.%Get(1), "7c6c1fec", "2027-01-04T16:46:00Z", "second alternative")
    } else {
        do ..AssertLot(result.lot, "d205327a", "2027-01-01T11:05:00Z", "picked lot")
        do ..AssertSkipped(result, 1, 3)
        do ..AssertLot(result.alternatives.%Get(0), "7c6c1fec", "2027-01-04T16:46:00Z", "first alternative")
        do ..AssertLot(result.alternatives.%Get(1), "258f96f8", "2027-01-14T13:52:00Z", "second alternative")
    }
}

// ship date 2026-12-11 and 21 days: day 21 is 2027-01-01. the pure rule, 1 = usable
Method TestDay21AndItsNeighbours()
{
    set asOf = $zdateh("2026-12-11", 3)
    for pair = "2026-12-31 23:59:59:0:0", "2027-01-01 00:00:00:1:0", "2027-01-01 11:05:00:1:0", "2027-01-01 23:59:59:1:0", "2027-01-02 00:00:00:1:1", "2027-01-03 09:00:00:1:1" {
        set stamp = $piece(pair, ":", 1, 3), usable = $piece(pair, ":", 4), tooSoon = $piece(pair, ":", 5)
        do $$$AssertEquals(+##class(MondayRush.PlanRules).IsEligible(stamp, asOf, 21, asOf, "usable"), usable, stamp_" at 21 days, boundary usable")
        do $$$AssertEquals(+##class(MondayRush.PlanRules).IsEligible(stamp, asOf, 21, asOf, "tooSoon"), tooSoon, stamp_" at 21 days, boundary tooSoon")
    }
}

// the lookup under both readings. the lot of 1 January is on day 21 and is the one that moves
Method TestPart004UnderBothReadings()
{
    do $$$AssertEquals(##class(MondayRush.Config).GetBoundary(), "usable", "the default")
    set usable = ##class(MondayRush.Lots).Next("PART004", "2026-12-11", 21, .code, "usable")
    set tooSoon = ##class(MondayRush.Lots).Next("PART004", "2026-12-11", 21, .code, "tooSoon")
    do $$$AssertEquals(##class(MondayRush.Lots).Next("PART004", "2026-12-11", 21, .code).lot.uid, usable.lot.uid, "no parameter means the saved setting")
    do ..AssertLot(usable.lot, $select(..Frost(): "8ba2e63d", 1: "d205327a"), $select(..Frost(): "2027-01-01T07:30:00Z", 1: "2027-01-01T11:05:00Z"), "usable")
    do ..AssertLot(tooSoon.lot, "7c6c1fec", "2027-01-04T16:46:00Z", "tooSoon")
    do $$$AssertEquals(tooSoon.cutoff, "2027-01-02")
    do $$$AssertEquals(usable.cutoff, "2027-01-01")
    do ##class(MondayRush.Lots).Next("PART004", "2026-12-11", 21, .code, "maybe")
    do $$$AssertEquals(code, 400, "unknown boundary")
}

// the saved setting reaches the lookup, the cube bucket and the pack-by day
Method TestBoundarySetting()
{
    do $$$AssertStatusOK(##class(MondayRush.Config).SetBoundary("tooSoon"))
    do $$$AssertEquals(##class(MondayRush.Lots).Next("PART004", "2026-12-11", 21, .code).lot.uid [ "7c6c1fec", 1)
    do $$$AssertEquals(##class(MondayRush.Expiry).Bucket("2027-01-01 11:05:00", "2026-12-11", 21), "Expiring")
    do $$$AssertEquals(##class(MondayRush.Expiry).Bucket("2027-01-02 00:00:00", "2026-12-11", 21), "Good")
    do $$$AssertEquals(##class(MondayRush.PlanRules).PackByDay("2027-01-01 11:05:00", 21), $zdateh("2026-12-11", 3) - 1)
    do $$$AssertStatusNotOK(##class(MondayRush.Config).SetBoundary("later"))
    do $$$AssertEquals(##class(MondayRush.Config).GetBoundary(), "tooSoon", "a bad value changes nothing")
    do $$$AssertStatusOK(##class(MondayRush.Config).SetBoundary("usable"))
    do $$$AssertEquals(##class(MondayRush.Expiry).Bucket("2027-01-01 11:05:00", "2026-12-11", 21), "Good")
    do $$$AssertEquals(##class(MondayRush.PlanRules).PackByDay("2027-01-01 11:05:00", 21), $zdateh("2026-12-11", 3))
}

Method TestNoUsableLot()
{
    set result = ##class(MondayRush.Lots).Next("PART003", , 3650, .code)
    do $$$AssertEquals(code, 200)
    do $$$AssertEquals(result.%GetTypeOf("lot"), "null")
    do ..AssertSkipped(result, 0, 8)
    do $$$AssertEquals(result.alternatives.%Size(), 0)
    do $$$AssertTrue(result.why [ "No usable lot", result.why)
    do $$$AssertEquals(result.status, "noUsableLot")
    do $$$AssertEquals(result.reason, "allTooSoon")
    do $$$AssertEquals(result.item, "PART003")
}

// every lot is past asOf, so the reason is the stock itself, not the day limit
Method TestNoUsableLotAllExpired()
{
    set result = ##class(MondayRush.Lots).Next("PART003", "2040-01-01", 21, .code)
    do $$$AssertEquals(code, 200)
    do $$$AssertEquals(result.%GetTypeOf("lot"), "null")
    do $$$AssertEquals(result.status, "noUsableLot")
    do $$$AssertEquals(result.reason, "allExpired")
    do $$$AssertTrue(result.skipped.%Size() > 0, "the skipped lots are listed")
    do $$$AssertEquals(result.skipped.%Get(0).reason, "expired")
}

// a basket is a known product with no stock: a clear 200, not a 404
Method TestKnownItemWithoutStock()
{
    set result = ##class(MondayRush.Lots).Next("PROD001", , , .code)
    do $$$AssertEquals(code, 200)
    do $$$AssertEquals(result.status, "noUsableLot")
    do $$$AssertEquals(result.reason, "noStock")
    do $$$AssertEquals(result.skipped.%Size(), 0)
    do $$$AssertTrue(result.why [ "No usable lot for PROD001", result.why)
}

// the id in any letter case, or the product name in any letter case, finds the same lot as the id
Method TestItemAsLowerCaseIdOrName()
{
    set byId = ##class(MondayRush.Lots).Next("PART004", , , .code)
    for asked = "part004", " Part004 ", "Gingerbread Cookies (10 ct)", "gingerbread cookies (10 CT)", "  GINGERBREAD COOKIES (10 CT) " {
        set result = ##class(MondayRush.Lots).Next(asked, , , .code)
        do $$$AssertEquals(code, 200, asked)
        do $$$AssertEquals(result.item, "PART004", asked_" is reported as the stored id")
        do $$$AssertEquals(result.itemName, "Gingerbread Cookies (10 ct)", asked)
        do $$$AssertEquals(result.lot.uid, byId.lot.uid, asked_" finds the same lot")
        do $$$AssertEquals(result.skipped.%Size(), byId.skipped.%Size(), asked)
    }
    do $$$AssertEquals(##class(MondayRush.Lots).Next("part004", , , .code).matchedBy, "id")
    do $$$AssertEquals(##class(MondayRush.Lots).Next("gingerbread cookies (10 ct)", , , .code).matchedBy, "name")
}

Method TestAsOfChanged()
{
    do $$$AssertStatusOK(##class(MondayRush.Config).SetAsOf("2027-01-01"))
    set result = ##class(MondayRush.Lots).Next("PART004", , , .code)
    do $$$AssertEquals(code, 200)
    do $$$AssertEquals(result.asOf, "2027-01-01")
    do $$$AssertEquals(result.cutoff, "2027-01-22")
    do ..AssertLot(result.lot, "2ab86b85", "2027-01-24T13:49:00Z", "picked lot")
    do ..AssertSkipped(result, $select(..Frost(): 6, 1: 4), $select(..Frost(): 4, 1: 3))
    // only one later lot is left
    do $$$AssertEquals(result.alternatives.%Size(), 1)
    do ..AssertLot(result.alternatives.%Get(0), "dc6f93ce", "2027-01-27T09:15:00Z", "only alternative")
}

Method TestUnknownItem()
{
    set result = ##class(MondayRush.Lots).Next("PART999", , , .code)
    do $$$AssertEquals(code, 404)
    do $$$AssertTrue(result.error [ "PART999", result.error)
    // a name that is no product gets the same answer, and the message says what to try
    set result = ##class(MondayRush.Lots).Next("Moon cheese", , , .code)
    do $$$AssertEquals(code, 404)
    do $$$AssertTrue(result.error [ "Moon cheese", result.error)
    do $$$AssertTrue(result.error [ "part id or a product name", result.error)
    do $$$AssertEquals(result.%GetTypeOf("lot"), "unassigned", "an error carries no lot")
    // a half name is not a match
    do ##class(MondayRush.Lots).Next("Gingerbread", , , .code)
    do $$$AssertEquals(code, 404)
    do ##class(MondayRush.Lots).Next("   ", , , .code)
    do $$$AssertEquals(code, 400, "a blank item")
}

Method TestBadInput()
{
    do ##class(MondayRush.Lots).Next("PART003", "2026-02-30", , .code)
    do $$$AssertEquals(code, 400, "impossible date")
    do ##class(MondayRush.Lots).Next("PART003", , "-1", .code)
    do $$$AssertEquals(code, 400, "negative minDays")
    do $$$AssertStatusNotOK(##class(MondayRush.Config).SetAsOf("tomorrow"))
}

Method AssertLot(pLot As %DynamicObject, pUidStart As %String, pExpiry As %String, pLabel As %String)
{
    do $$$AssertEquals($extract(pLot.uid, 1, $length(pUidStart)), pUidStart, pLabel_" uid")
    do $$$AssertEquals(pLot.expirationDate, pExpiry, pLabel_" expiry")
}

Method AssertSkipped(pResult As %DynamicObject, pExpired As %Integer, pTooSoon As %Integer)
{
    set expired = 0, tooSoon = 0
    set iterator = pResult.skipped.%GetIterator()
    while iterator.%GetNext(.key, .lot) {
        if lot.reason = "expired" set expired = expired + 1
        if lot.reason = "tooSoon" set tooSoon = tooSoon + 1
    }
    do $$$AssertEquals(expired, pExpired, "expired lots skipped")
    do $$$AssertEquals(tooSoon, pTooSoon, "lots expiring too soon")
    do $$$AssertEquals(pResult.skipped.%Size(), pExpired + pTooSoon, "all skipped lots have a known reason")
}

}
