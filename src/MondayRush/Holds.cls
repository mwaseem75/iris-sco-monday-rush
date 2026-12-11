/// Quality holds: a lot marked as unusable in this app's plan only. SCO's own data is never
/// changed. The holds live in ^MondayRush("hold"), so they survive a restart, and every
/// planning call reads them through MondayRush.PlanData.
Class MondayRush.Holds
{

/// the one name used for who placed a hold, so no personal data is stored
Parameter ACTOR = "demo";

Parameter MAXREASON = 200;

/// true when the lot is on hold. A process can look past its holds (to compare the plan with
/// and without them): set ^||MondayRushHold("ignore") to "*" for all of them or to one lot id
ClassMethod IsHeld(pLotId As %String) As %Boolean [ SqlName = IsHeld, SqlProc ]
{
    if pLotId = "" return 0
    set ignore = $get(^||MondayRushHold("ignore"))
    if (ignore = "*") || (ignore = pLotId) return 0
    return $data(^MondayRush("hold", pLotId)) > 0
}

ClassMethod Count() As %Integer
{
    set count = 0, id = ""
    for {
        set id = $order(^MondayRush("hold", id))
        quit:id=""
        set count = count + 1
    }
    return count
}

/// goes up with every change, so a cached answer can tell that the holds moved
ClassMethod Version() As %Integer
{
    return +$get(^MondayRush("holdVersion"))
}

/// pLotId can be the whole id or the first characters of it, six at least, when only one lot
/// starts like that. Returns the id as stored, "" when there is none and "?" when it is not unique.
ClassMethod Resolve(pLotId As %String) As %String
{
    set asked = $zstrip(pLotId, "<>W")
    if asked = "" return ""
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid FROM SC_Data.ProductInventory WHERE uid = ?", asked)
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
    if rows.%Next() return rows.%Get("uid")
    if $length(asked) < 6 return ""
    // the id is kept in lower case by SCO, a person may type capitals
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT TOP 2 uid FROM SC_Data.ProductInventory WHERE LOWER(uid) %STARTSWITH ?", $zconvert(asked, "L"))
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
    if 'rows.%Next() return ""
    set found = rows.%Get("uid")
    if rows.%Next() return "?"
    return found
}

/// puts a lot on hold. pCode is 200 or 404, the lot is looked up by its whole id.
/// Placing it again changes nothing and answers with pAlready = 1
ClassMethod Place(pLotId As %String, pReason As %String, Output pCode As %Integer, Output pError As %String, Output pAlready As %Boolean) As %DynamicObject
{
    set pCode = 200, pError = "", pAlready = 0
    set lot = ..LotRow(pLotId)
    if lot = "" {
        set pCode = 404, pError = "There is no lot with id '"_pLotId_"'."
        return ""
    }
    set reason = $zstrip($translate(pReason, $char(9, 10, 13), "   "), "<>W")
    if reason = "" set reason = "quality hold"
    if $length(reason) > ..#MAXREASON set reason = $extract(reason, 1, ..#MAXREASON)

    if ..IsHeldNow(pLotId) {
        set pAlready = 1
        set impact = ##class(MondayRush.Slack).HoldImpact(pLotId)
    } else {
        set before = ##class(MondayRush.Slack).PlanDigest()
        lock +^MondayRush("hold"):10
        set ^MondayRush("hold", pLotId) = $listbuild(reason, ..#ACTOR, $zdatetime($ztimestamp, 3, 1, 0), $listget(lot, 1), $listget(lot, 2), $listget(lot, 3), $listget(lot, 4))
        set ^MondayRush("holdVersion") = ..Version() + 1
        lock -^MondayRush("hold")
        do ##class(MondayRush.Slack).ClearCache()
        set impact = ##class(MondayRush.Slack).Impact(before, ##class(MondayRush.Slack).PlanDigest())
    }
    set result = ..Describe(pLotId)
    do result.%Set("alreadyHeld", pAlready, "boolean")
    do result.%Set("impact", impact)
    // the actions follow the plan, like after a change of settings
    if 'pAlready do ##class(MondayRush.ActionSync).AfterChange()
    return result
}

/// takes the hold off. pCode 404 when the lot is not on hold
ClassMethod Release(pLotId As %String, Output pCode As %Integer, Output pError As %String) As %DynamicObject
{
    set pCode = 200, pError = ""
    if '..IsHeldNow(pLotId) {
        set pCode = 404, pError = "Lot '"_pLotId_"' is not on hold."
        return ""
    }
    set result = ..Describe(pLotId)
    set before = ##class(MondayRush.Slack).PlanDigest()
    lock +^MondayRush("hold"):10
    kill ^MondayRush("hold", pLotId)
    set ^MondayRush("holdVersion") = ..Version() + 1
    lock -^MondayRush("hold")
    do ##class(MondayRush.Slack).ClearCache()
    do result.%Set("released", 1, "boolean")
    do result.%Set("impact", ##class(MondayRush.Slack).Impact(before, ##class(MondayRush.Slack).PlanDigest()))
    do ##class(MondayRush.ActionSync).AfterChange()
    return result
}

/// takes every hold off, for the demo reset and the tests. Quiet: no plan runs
ClassMethod Clear()
{
    lock +^MondayRush("hold"):10
    kill ^MondayRush("hold")
    set ^MondayRush("holdVersion") = ..Version() + 1
    lock -^MondayRush("hold")
    do ##class(MondayRush.Slack).ClearCache()
}

/// real holds only: a process that looks past them still has them
ClassMethod IsHeldNow(pLotId As %String) As %Boolean [ Private ]
{
    return $data(^MondayRush("hold", pLotId)) > 0
}

/// $lb(part, quantity, expires, location) of a lot, "" when there is none
ClassMethod LotRow(pLotId As %String) As %List [ Private ]
{
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT %EXACT(productId) AS part, quantity, expirationDate, siteLocationId "
        _"FROM SC_Data.ProductInventory WHERE uid = ?", pLotId)
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
    if 'rows.%Next() return ""
    return $listbuild(rows.%Get("part"), +rows.%Get("quantity"), $extract(rows.%Get("expirationDate"), 1, 19), rows.%Get("siteLocationId"))
}

/// one hold as JSON
ClassMethod Describe(pLotId As %String) As %DynamicObject
{
    set item = {"lotId": (pLotId)}
    if '$data(^MondayRush("hold", pLotId), stored) return item
    do item.%Set("part", $listget(stored, 4))
    do item.%Set("partName", ..PartName($listget(stored, 4)))
    do item.%Set("quantity", +$listget(stored, 5), "number")
    do item.%Set("expirationDate", $translate($listget(stored, 6), " ", "T")_"Z")
    do item.%Set("locationId", $listget(stored, 7))
    do item.%Set("reason", $listget(stored, 1))
    do item.%Set("heldBy", $listget(stored, 2))
    do item.%Set("heldAt", $translate($listget(stored, 3), " ", "T")_"Z")
    return item
}

ClassMethod PartName(pPart As %String) As %String
{
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT name FROM SC_Data.Product WHERE uid = ?", pPart)
    if (rows.%SQLCODE >= 0) && rows.%Next() return rows.%Get("name")
    return pPart
}

/// every hold, oldest first
ClassMethod List() As %DynamicArray
{
    set list = [], id = ""
    for {
        set id = $order(^MondayRush("hold", id), 1, stored)
        quit:id=""
        set order($listget(stored, 3), id) = ""
    }
    set when = ""
    for {
        set when = $order(order(when))
        quit:when=""
        set id = ""
        for {
            set id = $order(order(when, id))
            quit:id=""
            do list.%Push(..Describe(id))
        }
    }
    return list
}

/// what GET /holds answers: the holds and what they do to the plan all together
ClassMethod Report() As %DynamicObject
{
    set list = ..List()
    set result = {"count": (list.%Size()), "holds": (list)}
    do result.%Set("count", list.%Size(), "number")
    do result.%Set("impact", ##class(MondayRush.Slack).TotalImpact())
    return result
}

}
