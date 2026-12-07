/// Late order rule, relative to asOf and never the real clock
Class MondayRush.LateOrders
{

// DeliveredLate wins over OpenOverdue so an order counts once. compare whole days:
// committed is a date, deliveries have a time. status is snapshot only
ClassMethod Classify(pStatus As %String, pCommitted As %String, pLastDelivery As %String, pAsOf As %String) As %String
{
    if pCommitted = "" return "NotLate"
    set asOf = $zdateh(pAsOf, 3)
    set committed = $zdateh($extract(pCommitted, 1, 10), 3)
    if pLastDelivery '= "" {
        set delivered = $zdateh($extract(pLastDelivery, 1, 10), 3)
        if (delivered <= asOf) && (delivered > committed) return "DeliveredLate"
    }
    // due today is not overdue yet
    if (pStatus '= "Closed") && (committed < asOf) return "OpenOverdue"
    return "NotLate"
}

ClassMethod CubeReason(pOrderUid As %String, pStatus As %String, pCommitted As %String) As %String
{
    set asOf = ##class(MondayRush.Config).GetAsOf()
    return ..Classify(pStatus, pCommitted, ..LastDelivery(pOrderUid, asOf), asOf)
}

ClassMethod CubeFlag(pOrderUid As %String, pStatus As %String, pCommitted As %String) As %String
{
    return $select(..CubeReason(pOrderUid, pStatus, pCommitted) = "NotLate": "NotLate", 1: "Late")
}

ClassMethod CubeBaskets(pOrderUid As %String) As %List
{
    return ..Names(pOrderUid, 0)
}

ClassMethod CubeItems(pOrderUid As %String) As %List
{
    return ..Names(pOrderUid, 1)
}

// distinct names for one order. alternates are left out, same as in the plan
ClassMethod Names(pOrderUid As %String, pWithParts As %Boolean) As %List [ Private ]
{
    set sql = "SELECT %EXACT(productId) AS id FROM SC_Data.SalesOrderLine WHERE salesOrderId = ?"
    if pWithParts {
        set sql = sql_" UNION SELECT %EXACT(b.itemId) FROM SC_Data.SalesOrderLine l "
            _"JOIN SC_Data.BOM b ON b.productId = l.productId "
            _"WHERE l.salesOrderId = ? AND (b.isAlternate = 0 OR b.isAlternate IS NULL)"
    }
    // the union needs the order id twice
    if pWithParts {
        set rows = ##class(%SQL.Statement).%ExecDirect(, sql, pOrderUid, pOrderUid)
    } else {
        set rows = ##class(%SQL.Statement).%ExecDirect(, sql, pOrderUid)
    }
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
    set names = ""
    while rows.%Next() {
        set name = ##class(MondayRush.Expiry).ProductName(rows.%Get("id"))
        if '$listfind(names, name) set names = names_$listbuild(name)
    }
    return names
}

// ignore arrivals after asOf
ClassMethod LastDelivery(pOrderUid As %String, pAsOf As %String) As %String
{
    set nextDay = $zdate($zdateh(pAsOf, 3) + 1, 3)_" 00:00:00"
    set rows = ##class(%SQL.Statement).%ExecDirect(,
        "SELECT MAX(s.actualTimeOfArrival) AS lastArrival FROM SC_Data.SalesShipmentLine l "
        _"JOIN SC_Data.SalesShipment s ON s.uid = l.salesShipmentId "
        _"WHERE l.salesOrderId = ? AND s.actualTimeOfArrival < ?", pOrderUid, nextDay)
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
    do rows.%Next()
    return rows.%Get("lastArrival")
}

// same rule as one query; a unit test keeps the two in step
ClassMethod Totals(pAsOf As %String, Output pOrders As %Integer, Output pDeliveredLate As %Integer, Output pOpenOverdue As %Integer)
{
    set start = pAsOf_" 00:00:00"
    set nextDay = $zdate($zdateh(pAsOf, 3) + 1, 3)_" 00:00:00"
    set sql = "SELECT COUNT(*) AS orders, "
        _"SUM(CASE WHEN CAST(d.lastArrival AS DATE) > CAST(o.committedDeliveryDate AS DATE) THEN 1 ELSE 0 END) AS deliveredLate, "
        _"SUM(CASE WHEN CAST(d.lastArrival AS DATE) > CAST(o.committedDeliveryDate AS DATE) THEN 0 "
        _"WHEN o.orderStatus <> 'Closed' AND o.committedDeliveryDate < ? THEN 1 ELSE 0 END) AS openOverdue "
        _"FROM SC_Data.SalesOrder o LEFT JOIN ("
        _"SELECT l.salesOrderId AS orderUid, MAX(s.actualTimeOfArrival) AS lastArrival "
        _"FROM SC_Data.SalesShipmentLine l JOIN SC_Data.SalesShipment s ON s.uid = l.salesShipmentId "
        _"WHERE s.actualTimeOfArrival < ? GROUP BY l.salesOrderId) d ON d.orderUid = o.uid"
    set rows = ##class(%SQL.Statement).%ExecDirect(, sql, start, nextDay)
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
    do rows.%Next()
    set pOrders = +rows.%Get("orders")
    set pDeliveredLate = +rows.%Get("deliveredLate")
    set pOpenOverdue = +rows.%Get("openOverdue")
}

}
