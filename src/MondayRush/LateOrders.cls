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

/* Building the cube asks the same three questions about every order (last delivery, baskets,
   parts). Asked one order at a time that is thousands of small queries and over a minute, so
   Prepare asks each once for all orders and parks the answers in a scratch global. The
   methods below use it only while it matches the date they are asked about. */

/// the answers for every order at pAsOf, in ^IRIS.Temp (scratch space, not SCO data)
ClassMethod Prepare(pAsOf As %String)
{
    do ..Forget()
    set nextDay = $zdate($zdateh(pAsOf, 3) + 1, 3)_" 00:00:00"
    set rows = ##class(%SQL.Statement).%ExecDirect(,
        "SELECT l.salesOrderId AS orderUid, MAX(s.actualTimeOfArrival) AS lastArrival FROM SC_Data.SalesShipmentLine l "
        _"JOIN SC_Data.SalesShipment s ON s.uid = l.salesShipmentId WHERE s.actualTimeOfArrival < ? GROUP BY l.salesOrderId", nextDay)
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
    while rows.%Next() {
        set ^IRIS.Temp.MondayRushLate("last", ..Key(rows.%Get("orderUid"))) = rows.%Get("lastArrival")
    }
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, name FROM SC_Data.Product")
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
    while rows.%Next() {
        set names(rows.%Get("uid")) = rows.%Get("name")
    }
    // alternates are left out, same as in the plan
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT DISTINCT l.salesOrderId AS orderUid, %EXACT(l.productId) AS id, %EXACT(b.itemId) AS part "
        _"FROM SC_Data.SalesOrderLine l LEFT JOIN SC_Data.BOM b ON b.productId = l.productId AND (b.isAlternate = 0 OR b.isAlternate IS NULL)")
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
    while rows.%Next() {
        set order = ..Key(rows.%Get("orderUid")), id = rows.%Get("id"), part = rows.%Get("part")
        set basket = $get(names(id)), basket = $select(basket '= "": basket, 1: id)
        set ^IRIS.Temp.MondayRushLate("basket", order, basket) = ""
        set ^IRIS.Temp.MondayRushLate("item", order, basket) = ""
        if part '= "" {
            set item = $get(names(part)), item = $select(item '= "": item, 1: part)
            set ^IRIS.Temp.MondayRushLate("item", order, item) = ""
        }
    }
    set ^IRIS.Temp.MondayRushLate = pAsOf
}

ClassMethod Forget()
{
    kill ^IRIS.Temp.MondayRushLate
}

/// true while Prepare's answers are for this date
ClassMethod IsPrepared(pAsOf As %String) As %Boolean [ Private ]
{
    return $get(^IRIS.Temp.MondayRushLate) = pAsOf
}

/// order ids are compared without regard to case in SQL, so the scratch keys are upper case
ClassMethod Key(pOrderUid As %String) As %String [ Private ]
{
    return $zconvert(pOrderUid, "U")
}

ClassMethod PreparedNames(pKind As %String, pOrderUid As %String) As %List [ Private ]
{
    set names = "", name = ""
    for {
        set name = $order(^IRIS.Temp.MondayRushLate(pKind, ..Key(pOrderUid), name))
        quit:name=""
        set names = names_$listbuild(name)
    }
    return names
}

ClassMethod CubeFlag(pOrderUid As %String, pStatus As %String, pCommitted As %String) As %String
{
    return $select(..CubeReason(pOrderUid, pStatus, pCommitted) = "NotLate": "NotLate", 1: "Late")
}

ClassMethod CubeBaskets(pOrderUid As %String) As %List
{
    if ..IsPrepared(##class(MondayRush.Config).GetAsOf()) return ..PreparedNames("basket", pOrderUid)
    return ..Names(pOrderUid, 0)
}

ClassMethod CubeItems(pOrderUid As %String) As %List
{
    if ..IsPrepared(##class(MondayRush.Config).GetAsOf()) return ..PreparedNames("item", pOrderUid)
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
    if ..IsPrepared(pAsOf) return $get(^IRIS.Temp.MondayRushLate("last", ..Key(pOrderUid)))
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
