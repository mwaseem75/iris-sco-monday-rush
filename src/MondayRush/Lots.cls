/// Next lot to pack. Outside the REST class so tests can call it.
Class MondayRush.Lots
{

// empty asOf/minDays = saved settings
ClassMethod Next(pItem As %String, pAsOf As %String = "", pMinDays As %String = "", Output pHttpStatus As %Integer, pBoundary As %String = "") As %DynamicObject
{
    set pHttpStatus = 200
    set item = $zconvert($zstrip(pItem, "<>W"), "U")
    set asOf = $select(pAsOf = "": ##class(MondayRush.Config).GetAsOf(), 1: pAsOf)
    set minDays = $select(pMinDays = "": ##class(MondayRush.Config).GetMinDays(), 1: pMinDays)

    if item = "" return ..Fail(400, "Give an item, for example item=PART003", .pHttpStatus)
    if '##class(MondayRush.Config).IsDate(asOf) return ..Fail(400, "asOf must be a real date written as YYYY-MM-DD", .pHttpStatus)
    if '##class(MondayRush.Config).IsDayCount(minDays) return ..Fail(400, "minDays must be a whole number from 0 to 36500", .pHttpStatus)
    if (pBoundary '= "") && '##class(MondayRush.Config).IsBoundary(pBoundary) return ..Fail(400, "boundary must be usable or tooSoon", .pHttpStatus)
    if '..IsKnownItem(item) return ..Fail(404, "Unknown item '"_item_"'. No product or inventory record has that ID.", .pHttpStatus)

    set minDays = +minDays
    set asOfDay = $zdateh(asOf, 3)
    set cutoffDay = $zdate(asOfDay + minDays + ##class(MondayRush.Config).EdgeDays(pBoundary), 3)

    set result = {"item": (item), "asOf": (asOf)}
    do result.%Set("minDays", minDays, "number")
    do result.%Set("cutoff", cutoffDay)
    do result.%Set("lot", "", "null")
    set skipped = [], alternatives = []
    set expired = 0, tooSoon = 0, best = ""

    // the cutoff day is the first good one: a lot expiring that day counts (boundary usable, the default). no-date and empty lots are skipped,
    // uid breaks ties
    set sql = "SELECT uid, siteLocationId, quantity, expirationDate, "
        _"CASE WHEN expirationDate < ? THEN 'expired' WHEN expirationDate < ? THEN 'tooSoon' ELSE 'usable' END AS reason "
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
            if reason = "expired" { set expired = expired + 1 } else { set tooSoon = tooSoon + 1 }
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
    do result.%Set("why", ..Explain(item, asOf, minDays, cutoffDay, best, expired, tooSoon))
    return result
}

ClassMethod IsKnownItem(pItem As %String) As %Boolean
{
    set rows = ##class(%SQL.Statement).%ExecDirect(,
        "SELECT 1 FROM SC_Data.Product WHERE uid = ? UNION ALL SELECT 1 FROM SC_Data.ProductInventory WHERE productId = ?",
        pItem, pItem)
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
    return rows.%Next()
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

ClassMethod Explain(pItem As %String, pAsOf As %String, pMinDays As %Integer, pCutoff As %String, pBest, pExpired As %Integer, pTooSoon As %Integer) As %String [ Private ]
{
    set passed = "Skipped "_pExpired_" expired as of "_pAsOf_" and "_pTooSoon_" expiring before "_pCutoff_"."
    if pBest '= "" {
        return "Pack lot "_pBest.uid_" from "_pBest.locationId_". It expires on "_$extract(pBest.expirationDate, 1, 10)
            _", in "_pBest.daysToExpiry_" days, and is the oldest stock that still has at least "_pMinDays
            _" days left (good until "_pCutoff_" or later). "_passed
    }
    if (pExpired + pTooSoon) = 0 {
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
