/// Next lot to pack. Outside the REST class so tests can call it.
Class MondayRush.Lots
{

// empty asOf/minDays = saved settings
ClassMethod Next(pItem As %String, pAsOf As %String = "", pMinDays As %String = "", Output pHttpStatus As %Integer, pBoundary As %String = "") As %DynamicObject
{
    set pHttpStatus = 200
    set asked = $zstrip(pItem, "<>W")
    set asOf = $select(pAsOf = "": ##class(MondayRush.Config).GetAsOf(), 1: pAsOf)
    set minDays = $select(pMinDays = "": ##class(MondayRush.Config).GetMinDays(), 1: pMinDays)

    if asked = "" return ..Fail(400, "Give an item: a part id such as item=PART003, or a product name", .pHttpStatus)
    if '##class(MondayRush.Config).IsDate(asOf) return ..Fail(400, "asOf must be a real date written as YYYY-MM-DD", .pHttpStatus)
    if '##class(MondayRush.Config).IsDayCount(minDays) return ..Fail(400, "minDays must be a whole number from 0 to 36500", .pHttpStatus)
    if (pBoundary '= "") && '##class(MondayRush.Config).IsBoundary(pBoundary) return ..Fail(400, "boundary must be usable or tooSoon", .pHttpStatus)
    set found = ..Resolve(asked, .item, .matchedBy, .itemName)
    if found < 0 return ..Fail(400, "More than one product is called '"_asked_"' ("_item_"). Use the part id instead.", .pHttpStatus)
    if 'found return ..Fail(404, "Unknown item '"_asked_"'. It is not a part id or a product name. Try item=PART004.", .pHttpStatus)

    set minDays = +minDays
    set asOfDay = $zdateh(asOf, 3)
    set cutoffDay = $zdate(asOfDay + minDays + ##class(MondayRush.Config).EdgeDays(pBoundary), 3)

    // "item" is the id as stored, whatever the caller typed
    set result = {"item": (item), "asOf": (asOf)}
    do result.%Set("itemName", itemName, $select(itemName = "": "null", 1: "string"))
    do result.%Set("matchedBy", matchedBy)
    do result.%Set("minDays", minDays, "number")
    do result.%Set("cutoff", cutoffDay)
    do result.%Set("lot", "", "null")
    set skipped = [], alternatives = []
    set expired = 0, tooSoon = 0, held = 0, best = ""

    // a lot on hold is skipped first, whatever its date says, and the answer names it.
    // the cutoff day is the first good one: a lot expiring that day counts (boundary usable, the default). no-date and empty lots are skipped,
    // uid breaks ties
    set sql = "SELECT uid, siteLocationId, quantity, expirationDate, "
        _"CASE WHEN MondayRush.IsHeld(uid) = 1 THEN 'held' WHEN expirationDate < ? THEN 'expired' WHEN expirationDate < ? THEN 'tooSoon' ELSE 'usable' END AS reason "
        _"FROM SC_Data.ProductInventory "
        _"WHERE productId = ? AND quantity > 0 AND expirationDate IS NOT NULL "
        _"ORDER BY expirationDate, uid"
    set rows = ##class(%SQL.Statement).%ExecDirect(, sql, asOf_" 00:00:00", cutoffDay_" 00:00:00", item)
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)

    while rows.%Next() {
        set lot = ..LotJson(rows, asOfDay)
        set reason = rows.%Get("reason")
        if reason '= "usable" {
            do lot.%Set("reason", reason)
            do skipped.%Push(lot)
            if reason = "held" {
                set held = held + 1
                do lot.%Set("heldReason", ##class(MondayRush.Holds).Describe(lot.uid).%Get("reason"))
            } elseif reason = "expired" {
                set expired = expired + 1
            } else {
                set tooSoon = tooSoon + 1
            }
        } elseif best = "" {
            set best = lot
        } elseif alternatives.%Size() < 2 {
            do alternatives.%Push(lot)
        }
    }
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)

    if best '= "" do result.%Set("lot", best)
    do result.%Set("skipped", skipped)
    do result.%Set("alternatives", alternatives)
    do result.%Set("status", $select(best = "": "noUsableLot", 1: "ok"))
    // a machine-readable reason when nothing qualifies, null when a lot was found
    set noLot = $select(best '= "": "", (expired + tooSoon + held) = 0: "noStock", (expired + tooSoon) = 0: "allOnHold",
        held > 0: "expiredTooSoonOrOnHold", tooSoon = 0: "allExpired", expired = 0: "allTooSoon", 1: "expiredOrTooSoon")
    do result.%Set("reason", noLot, $select(noLot = "": "null", 1: "string"))
    do result.%Set("why", ..Explain(item, asOf, minDays, cutoffDay, best, expired, tooSoon, held))
    return result
}

/// The lots that expire first, for the page: unexpired stock, soonest expiry first, with
/// whether each one is on hold. pLimit is how many, 1 to 50
ClassMethod Expiring(pLimit As %String = "") As %DynamicObject
{
    set limit = $select(pLimit ? 1.2N: +pLimit, 1: 8)
    if (limit < 1) || (limit > 50) set limit = 8
    set asOf = ##class(MondayRush.Config).GetAsOf()
    set asOfDay = $zdateh(asOf, 3)
    set rows = ..Query("SELECT TOP "_limit_" i.uid, i.productId, p.name, i.siteLocationId, i.quantity, i.expirationDate "
        _"FROM SC_Data.ProductInventory i LEFT JOIN SC_Data.Product p ON p.uid = i.productId "
        _"WHERE i.quantity > 0 AND i.expirationDate >= ? ORDER BY i.expirationDate, i.uid", asOf_" 00:00:00")
    set list = []
    while rows.%Next() {
        set lot = ..LotJson(rows, asOfDay)
        do lot.%Set("part", rows.%Get("productId"))
        do lot.%Set("partName", $select(rows.%Get("name") = "": rows.%Get("productId"), 1: rows.%Get("name")))
        do lot.%Set("held", ##class(MondayRush.Holds).IsHeld(lot.uid), "boolean")
        do list.%Push(lot)
    }
    set result = {"asOf": (asOf), "lots": (list)}
    return result
}

/// An item is a part id in any letter case, or a product name in any letter case.
/// Returns 1 when found (pId is the id as stored, pBy "id" or "name"), 0 when unknown, and -1 when
/// several products share the name (pId then lists them).
ClassMethod Resolve(pItem As %String, Output pId As %String, Output pBy As %String, Output pName As %String) As %Integer
{
    set pId = "", pBy = "", pName = ""
    set upper = $zconvert($zstrip(pItem, "<>W"), "U")
    if upper = "" return 0
    // an id first: a product, then a lot of a product that is not in the product list
    set rows = ..Query("SELECT uid, name FROM SC_Data.Product WHERE UPPER(uid) = ?", upper)
    if rows.%Next() {
        set pId = rows.%Get("uid"), pName = rows.%Get("name"), pBy = "id"
        return 1
    }
    set rows = ..Query("SELECT TOP 1 productId FROM SC_Data.ProductInventory WHERE UPPER(productId) = ?", upper)
    if rows.%Next() {
        set pId = rows.%Get("productId"), pBy = "id"
        return 1
    }
    set rows = ..Query("SELECT uid, name FROM SC_Data.Product WHERE UPPER(name) = ? ORDER BY uid", upper)
    set count = 0
    while rows.%Next() {
        set count = count + 1
        set ids(count) = rows.%Get("uid"), pName = rows.%Get("name")
    }
    if count = 0 return 0
    set pBy = "name"
    if count = 1 {
        set pId = ids(1)
        return 1
    }
    for i = 1:1:count set pId = pId_$select(i = 1: "", 1: ", ")_ids(i)
    return -1
}

ClassMethod Query(pSql As %String, pArgs...) As %SQL.StatementResult [ Private ]
{
    set rows = ##class(%SQL.Statement).%ExecDirect(, pSql, pArgs...)
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
    return rows
}

ClassMethod LotJson(pRows As %SQL.StatementResult, pAsOfDay As %Integer) As %DynamicObject [ Private ]
{
    set expiry = pRows.%Get("expirationDate")
    set lot = {}
    do lot.%Set("uid", pRows.%Get("uid"))
    do lot.%Set("locationId", pRows.%Get("siteLocationId"))
    do lot.%Set("quantity", +pRows.%Get("quantity"), "number")
    // same date style as the SCO data API
    do lot.%Set("expirationDate", $translate($extract(expiry, 1, 19), " ", "T")_"Z")
    // whole calendar days, negative once expired
    do lot.%Set("daysToExpiry", $zdateh($extract(expiry, 1, 10), 3) - pAsOfDay, "number")
    return lot
}

ClassMethod Explain(pItem As %String, pAsOf As %String, pMinDays As %Integer, pCutoff As %String, pBest, pExpired As %Integer, pTooSoon As %Integer, pHeld As %Integer = 0) As %String [ Private ]
{
    set passed = "Skipped "_pExpired_" expired as of "_pAsOf_" and "_pTooSoon_" expiring before "_pCutoff_"."
    if pHeld > 0 set passed = passed_" Skipped "_pHeld_" on quality hold."
    if pBest '= "" {
        return "Pack lot "_pBest.uid_" from "_pBest.locationId_". It expires on "_$extract(pBest.expirationDate, 1, 10)
            _", in "_pBest.daysToExpiry_" days, and is the oldest stock that still has at least "_pMinDays
            _" days left (good until "_pCutoff_" or later). "_passed
    }
    if (pExpired + pTooSoon + pHeld) = 0 {
        return "No usable lot for "_pItem_": there is no stock with a quantity above zero and an expiry date."
    }
    return "No usable lot for "_pItem_": no stock is good until "_pCutoff_" or later. "_passed
}

ClassMethod Fail(pCode As %Integer, pMessage As %String, Output pHttpStatus As %Integer) As %DynamicObject [ Private ]
{
    set pHttpStatus = pCode
    return {"error": (pMessage)}
}

}
