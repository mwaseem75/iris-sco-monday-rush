/// SCO rounds KPI values up, so the dashboard numbers come from raw counts here
Class MondayRush.Metrics
{

ClassMethod SupplierPerformance() As %DynamicObject
{
    set headline = ##class(MondayRush.Config).GetHeadline()
    set result = {"asOf": (##class(MondayRush.Config).GetAsOf()), "headline": (headline)}
    do result.%Set("definitions", ..SupplierDefinitions())
    do result.%Set("note", ..PurchaseOrderNote())

    // timestamp compare is fine: arrivals and due dates share a time of day,
    // which also matches the cube's >8h band
    set sql = "SELECT sp.uid AS id, sp.name AS name, "
        _"SUM(CASE WHEN s.actualTimeOfArrival IS NOT NULL THEN 1 ELSE 0 END) AS delivered, "
        _"SUM(CASE WHEN s.actualTimeOfArrival > s.requestedTimeOfArrival THEN 1 ELSE 0 END) AS lateRequested, "
        _"SUM(CASE WHEN s.actualTimeOfArrival > s.requestedTimeOfArrival THEN DATEDIFF('dd', s.requestedTimeOfArrival, s.actualTimeOfArrival) ELSE 0 END) AS daysRequested, "
        _"SUM(CASE WHEN s.actualTimeOfArrival > s.committedTimeOfArrival THEN 1 ELSE 0 END) AS lateCommitted, "
        _"SUM(CASE WHEN s.actualTimeOfArrival > s.committedTimeOfArrival THEN DATEDIFF('dd', s.committedTimeOfArrival, s.actualTimeOfArrival) ELSE 0 END) AS daysCommitted, "
        _"SUM(CASE WHEN s.ID IS NOT NULL AND s.actualTimeOfArrival IS NULL THEN 1 ELSE 0 END) AS inTransit "
        _"FROM SC_Data.Supplier sp LEFT JOIN SC_Data.SupplyShipment s ON s.supplierId = sp.uid "
        _"GROUP BY sp.ID ORDER BY sp.uid"
    set rows = ..Query(sql)

    set list = []
    while rows.%Next() {
        set id = rows.%Get("id"), delivered = +rows.%Get("delivered")
        set item = {"supplierId": (id), "name": (rows.%Get("name"))}
        do item.%Set("delivered", delivered, "number")
        set requested = ..LateShare(+rows.%Get("lateRequested"), delivered, +rows.%Get("daysRequested"))
        set committed = ..LateShare(+rows.%Get("lateCommitted"), delivered, +rows.%Get("daysCommitted"))
        do item.%Set("onTimeVsRequested", ..OnTimeShare(requested))
        do item.%Set("lateVsRequested", requested)
        do item.%Set("lateVsCommitted", committed)
        set lead = $select(headline = "committed": committed, 1: requested)
        do ..SetNumber(item, "headlineLatePct", lead.%Get("pct"))
        do item.%Set("inTransit", +rows.%Get("inTransit"), "number")
        set expected = ..ExpectedLate(id)
        do item.%Set("expectedLate", expected.%Size(), "number")
        do item.%Set("expectedLateShipments", expected)
        do list.%Push(item)
    }
    do result.%Set("suppliers", ..SortByHeadline(list))
    do result.%Set("expectedLateTotal", ..ExpectedLate("").%Size(), "number")
    return result
}

ClassMethod Summary() As %DynamicObject
{
    set asOf = ##class(MondayRush.Config).GetAsOf()
    set minDays = ##class(MondayRush.Config).GetMinDays()
    set result = {"asOf": (asOf)}
    do result.%Set("minDays", minDays, "number")
    do result.%Set("expiry", ..ExpirySummary(asOf, minDays))
    do result.%Set("suppliers", ..SupplierShares())
    do result.%Set("lateSalesOrders", ..LateOrderSummary(asOf))
    do result.%Set("revenue", ..RevenueSummary())
    do result.%Set("kpiStatus", ..KpiStatus(result))

    set inTransit = {"definition": "Supply shipments not yet arrived whose estimated arrival is after the requested arrival"}
    do inTransit.%Set("count", ..ExpectedLate("").%Size(), "number")
    do result.%Set("inTransitExpectedLate", inTransit)
    return result
}

// exact shares (SCO's KPI service rounds up) against the thresholds stored in SCO.
// same banding as the Workbench: warning first, then watching
ClassMethod KpiStatus(pSummary As %DynamicObject) As %DynamicArray [ Private ]
{
    set list = []
    do list.%Push(..OneStatus("MR_LateSalesOrdersPct", "Late sales orders", pSummary.lateSalesOrders))
    do list.%Push(..OneStatus("MR_ExpiringInventoryPct", "Expiring stock", pSummary.expiry.expiring))
    do list.%Push(..OneStatus("MR_ExpiredInventoryPct", "Expired stock", pSummary.expiry.expired))
    return list
}

ClassMethod OneStatus(pName As %String, pLabel As %String, pShare As %DynamicObject) As %DynamicObject [ Private ]
{
    set item = {"name": (pName), "label": (pLabel)}
    set value = pShare.%Get("pct")
    do ..SetNumber(item, "pct", value)
    set watching = "", warning = ""
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT watchingThreshold AS watching, warningThreshold AS warning "
        _"FROM SC_Core_Analytics_KPI.KpiDefinition WHERE name = ?", pName)
    if (rows.%SQLCODE >= 0) && rows.%Next() {
        set watching = rows.%Get("watching"), warning = rows.%Get("warning")
    }
    do ..SetNumber(item, "watchingThreshold", watching)
    do ..SetNumber(item, "warningThreshold", warning)
    do item.%Set("status", $select((value = "") || (warning = ""): "unknown", value >= warning: "warning", value >= watching: "watching", 1: "ok"))
    return item
}

ClassMethod SupplierShares() As %DynamicObject [ Private ]
{
    set full = ..SupplierPerformance()
    set list = []
    set iterator = full.suppliers.%GetIterator()
    while iterator.%GetNext(.key, .supplier) {
        set item = {"supplierId": (supplier.supplierId), "name": (supplier.name)}
        do item.%Set("onTimeVsRequested", supplier.onTimeVsRequested)
        do item.%Set("lateVsRequested", supplier.lateVsRequested)
        do item.%Set("lateVsCommitted", supplier.lateVsCommitted)
        do list.%Push(item)
    }
    set result = {"headline": (full.headline), "definitions": (full.definitions), "note": (full.note)}
    do result.%Set("list", list)
    return result
}

ClassMethod ExpirySummary(pAsOf As %String, pMinDays As %Integer) As %DynamicObject [ Private ]
{
    // same limits as the cube
    do ##class(MondayRush.Expiry).Limits(pAsOf, pMinDays, .start, .cutoff)
    set sums = "SUM(quantity) AS total, "
        _"SUM(CASE WHEN expirationDate < ? THEN quantity ELSE 0 END) AS expired, "
        _"SUM(CASE WHEN expirationDate >= ? AND expirationDate < ? THEN quantity ELSE 0 END) AS expiring "
    // stock on quality hold is not counted: it cannot be packed, so it is not stock to save
    set rows = ..Query("SELECT "_sums_"FROM SC_Data.ProductInventory WHERE MondayRush.IsHeld(uid) = 0", start, start, cutoff)
    do rows.%Next()
    set total = +rows.%Get("total"), expired = +rows.%Get("expired"), expiring = +rows.%Get("expiring")

    set result = {}
    do result.%Set("totalQuantity", total, "number")
    set part = {"definition": ("Quantity in lots that expire before "_start)}
    do ..FillShare(part, "quantity", expired, total)
    do result.%Set("expired", part)
    set part = {"definition": ("Quantity in lots that expire from "_start_" up to, not including, "_cutoff)}
    do ..FillShare(part, "quantity", expiring, total)
    do result.%Set("expiring", part)

    // %EXACT, otherwise GROUP BY upper-cases the ids
    set rows = ..Query("SELECT %EXACT(i.productId) AS id, MAX(%EXACT(p.name)) AS name, "_sums
        _"FROM SC_Data.ProductInventory i LEFT JOIN SC_Data.Product p ON p.uid = i.productId "
        _"WHERE MondayRush.IsHeld(i.uid) = 0 "
        _"GROUP BY %EXACT(i.productId) ORDER BY 1", start, start, cutoff)
    set list = []
    while rows.%Next() {
        set item = {"productId": (rows.%Get("id")), "name": (rows.%Get("name"))}
        set productTotal = +rows.%Get("total")
        do item.%Set("totalQuantity", productTotal, "number")
        do item.%Set("expiredQuantity", +rows.%Get("expired"), "number")
        do item.%Set("expiringQuantity", +rows.%Get("expiring"), "number")
        do list.%Push(item)
    }
    do result.%Set("byProduct", list)
    return result
}

ClassMethod LateOrderSummary(pAsOf As %String) As %DynamicObject [ Private ]
{
    do ##class(MondayRush.LateOrders).Totals(pAsOf, .orders, .deliveredLate, .openOverdue)
    set result = {"definition": ("As of "_pAsOf_": the latest delivery arrived on a later day than the committed delivery date, "
        _"or the order is not Closed and its committed delivery date is before "_pAsOf_". Percent is of all sales orders.")}
    do ..FillShare(result, "count", deliveredLate + openOverdue, orders)
    do result.%Set("totalOrders", orders, "number")
    do result.%Set("deliveredLate", deliveredLate, "number")
    do result.%Set("openOverdue", openOverdue, "number")
    return result
}

ClassMethod RevenueSummary() As %DynamicObject [ Private ]
{
    set result = {"definition": "Sum of the value of all sales order lines in the snapshot, open orders included, in USD (booked revenue)"}
    set rows = ..Query("SELECT SUM(value) AS revenue FROM SC_Data.SalesOrderLine")
    do rows.%Next()
    do ..SetNumber(result, "total", +rows.%Get("revenue"))

    set rows = ..Query("SELECT %EXACT(l.productId) AS id, MAX(%EXACT(p.name)) AS name, SUM(l.value) AS revenue, SUM(l.quantity) AS units "
        _"FROM SC_Data.SalesOrderLine l LEFT JOIN SC_Data.Product p ON p.uid = l.productId "
        _"GROUP BY %EXACT(l.productId) ORDER BY 3 DESC")
    set list = [], top = 0
    while rows.%Next() {
        set item = {"productId": (rows.%Get("id")), "name": (rows.%Get("name"))}
        do ..SetNumber(item, "revenue", +rows.%Get("revenue"))
        // rows come largest first
        if top = 0 set top = +rows.%Get("revenue")
        do item.%Set("pctOfLargest", $select(top = 0: 0, 1: +$justify(100 * rows.%Get("revenue") / top, 0, 1)), "number")
        do item.%Set("units", +rows.%Get("units"), "number")
        do list.%Push(item)
    }
    do result.%Set("byProduct", list)
    return result
}

// empty supplier = all
ClassMethod ExpectedLate(pSupplierId As %String) As %DynamicArray [ Private ]
{
    set sql = "SELECT uid, requestedTimeOfArrival AS requested, estimatedTimeOfArrival AS eta, "
        _"DATEDIFF('dd', requestedTimeOfArrival, estimatedTimeOfArrival) AS days FROM SC_Data.SupplyShipment "
        _"WHERE actualTimeOfArrival IS NULL AND estimatedTimeOfArrival > requestedTimeOfArrival"
    if pSupplierId = "" {
        set rows = ..Query(sql)
    } else {
        set rows = ..Query(sql_" AND supplierId = ? ORDER BY estimatedTimeOfArrival, uid", pSupplierId)
    }
    set list = []
    while rows.%Next() {
        set item = {"uid": (rows.%Get("uid"))}
        do item.%Set("requestedDate", $extract(rows.%Get("requested"), 1, 10))
        do item.%Set("estimatedArrival", $extract(rows.%Get("eta"), 1, 10))
        do item.%Set("daysLate", +rows.%Get("days"), "number")
        do list.%Push(item)
    }
    return list
}

// counted live so the sentence stays true
ClassMethod PurchaseOrderNote() As %String [ Private ]
{
    set rows = ..Query("SELECT COUNT(*) AS pairs, "
        _"SUM(CASE WHEN CAST(s.requestedTimeOfArrival AS DATE) = CAST(p.requestedDeliveryDate AS DATE) THEN 1 ELSE 0 END) AS same "
        _"FROM (SELECT DISTINCT supplyShipmentId AS shipmentUid, purchaseOrderId AS orderUid FROM SC_Data.SupplyShipmentLine) x "
        _"JOIN SC_Data.SupplyShipment s ON s.uid = x.shipmentUid JOIN SC_Data.PurchaseOrder p ON p.uid = x.orderUid")
    do rows.%Next()
    set pairs = +rows.%Get("pairs"), same = +rows.%Get("same")
    return "The requested arrival date on a supply shipment is the same calendar date as the requested delivery date "
        _"on its purchase order in "_$fnumber(same, ",")_" of "_$fnumber(pairs, ",")_" shipment and purchase order pairs, "
        _"so lateness against the shipment date is lateness against the purchase order."
}

ClassMethod SupplierDefinitions() As %DynamicObject [ Private ]
{
    return {
        "delivered": "Supply shipments with an actual arrival time",
        "onTimeVsRequested": "Share of delivered shipments that arrived on or before the requested arrival time: 100 minus lateVsRequested",
        "lateVsRequested": "Share of delivered shipments that arrived after the requested arrival time",
        "lateVsCommitted": "Share of delivered shipments that arrived after the supplier's committed arrival time",
        "avgDaysLate": "Average calendar days late, over the late shipments only",
        "expectedLate": "Shipments not yet arrived whose estimated arrival is after the requested arrival",
        "headline": "headlineLatePct repeats whichever share the headline setting picks; suppliers are listed worst first"
    }
}

ClassMethod LateShare(pLate As %Integer, pDelivered As %Integer, pDaysLate As %Integer) As %DynamicObject [ Private ]
{
    set share = {}
    do ..FillShare(share, "late", pLate, pDelivered)
    do share.%Set("delivered", pDelivered, "number")
    do share.%Set("daysLateTotal", pDaysLate, "number")
    do ..SetNumber(share, "avgDaysLate", $select(pLate = 0: "", 1: pDaysLate / pLate))
    return share
}

/// on time is the rest of the delivered shipments, so the two shares always add up to 100
ClassMethod OnTimeShare(pLate As %DynamicObject) As %DynamicObject [ Private ]
{
    set share = {}
    do ..FillShare(share, "onTime", pLate.delivered - pLate.late, pLate.delivered)
    return share
}

ClassMethod FillShare(pTarget As %DynamicObject, pName As %String, pPart As %Numeric, pBase As %Numeric) [ Private ]
{
    do pTarget.%Set(pName, pPart, "number")
    do pTarget.%Set("base", pBase, "number")
    // no base means no percentage, which is not the same as zero
    do ..SetNumber(pTarget, "pct", $select(pBase = 0: "", 1: 100 * pPart / pBase))
}

ClassMethod SetNumber(pTarget As %DynamicObject, pKey As %String, pValue) [ Private ]
{
    if pValue = "" {
        do pTarget.%Set(pKey, "", "null")
    } else {
        do pTarget.%Set(pKey, +pValue, "number")
    }
}

ClassMethod SortByHeadline(pList As %DynamicArray) As %DynamicArray [ Private ]
{
    set iterator = pList.%GetIterator()
    while iterator.%GetNext(.key, .item) {
        set order(-(+item.%Get("headlineLatePct")), item.supplierId) = key
    }
    set sorted = [], score = ""
    for {
        set score = $order(order(score))
        quit:score=""
        set id = ""
        for {
            set id = $order(order(score, id))
            quit:id=""
            do sorted.%Push(pList.%Get(order(score, id)))
        }
    }
    return sorted
}

ClassMethod Query(pSql As %String, pArgs...) As %SQL.StatementResult [ Private ]
{
    set rows = ##class(%SQL.Statement).%ExecDirect(, pSql, pArgs...)
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
    return rows
}

}
