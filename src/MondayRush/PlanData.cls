/// Loads the planning model as JSON. Read only, and the tests can fake one.
Class MondayRush.PlanData
{

// empty spread/includePast = saved settings
ClassMethod Load(pAsOf As %String, pMinDays As %Integer, pSpread As %String = "", pIncludePast As %String = "") As %DynamicObject
{
    set spread = $select(pSpread = "": ##class(MondayRush.Config).GetSpread(), 1: pSpread)
    set includePast = $select(pIncludePast = "": ##class(MondayRush.Config).GetIncludePast(), 1: pIncludePast)
    set model = {"asOf": (pAsOf), "spread": (spread), "demand": [], "elapsed": [], "products": {}, "parts": {}, "bom": {},
        "lots": [], "held": [], "poLines": [], "suppliers": {}, "partSuppliers": {}}
    do model.%Set("minDays", pMinDays, "number")
    do model.%Set("includePast", +includePast, "number")
    do ..LoadDemand(model)
    do ..LoadProducts(model)
    do ..LoadLots(model)
    do ..LoadOpenPurchases(model)
    do ..LoadSuppliers(model, pAsOf)
    do model.%Set("humidityAlerts", ##class(MondayRush.HumidityAlert).Open())
    return model
}

ClassMethod LoadDemand(pModel As %DynamicObject) [ Private ]
{
    set list = []
    set rows = ..Query("SELECT uid, %EXACT(productId) AS product, startDate, quantity, timeFrameDays FROM SC_Data.DemandPlan ORDER BY uid")
    while rows.%Next() {
        set row = {"id": (rows.%Get("uid")), "product": (rows.%Get("product"))}
        do row.%Set("startDate", $extract(rows.%Get("startDate"), 1, 10))
        do row.%Set("quantity", +rows.%Get("quantity"), "number")
        do row.%Set("periodDays", +rows.%Get("timeFrameDays"), "number")
        do list.%Push(row)
    }
    set plan = ##class(MondayRush.PlanRules).Schedule(list, $zdateh(pModel.asOf, 3), pModel.spread, pModel.includePast)
    do pModel.%Set("demand", plan.live)
    do pModel.%Set("elapsed", plan.elapsed)

    // alternates are left out: the plan does not substitute one part for another
    set rows = ..Query("SELECT %EXACT(productId) AS product, %EXACT(itemId) AS part, SUM(quantity) AS quantity "
        _"FROM SC_Data.BOM WHERE isAlternate = ? OR isAlternate IS NULL "
        _"GROUP BY %EXACT(productId), %EXACT(itemId) ORDER BY 1, 2", 0)
    while rows.%Next() {
        set product = rows.%Get("product")
        if 'pModel.bom.%IsDefined(product) do pModel.bom.%Set(product, [])
        set line = {"part": (rows.%Get("part"))}
        do line.%Set("quantity", +rows.%Get("quantity"), "number")
        do pModel.bom.%Get(product).%Push(line)
    }
}

ClassMethod LoadProducts(pModel As %DynamicObject) [ Private ]
{
    set rows = ..Query("SELECT uid, name, %EXACT(productCategory) AS category FROM SC_Data.Product")
    while rows.%Next() {
        set names(rows.%Get("uid")) = rows.%Get("name")
        set categories(rows.%Get("uid")) = rows.%Get("category")
    }

    set rows = ..Query("SELECT %EXACT(productId) AS id, SUM(value) AS total, SUM(quantity) AS units "
        _"FROM SC_Data.SalesOrderLine GROUP BY %EXACT(productId)")
    while rows.%Next() {
        if rows.%Get("units") > 0 set price(rows.%Get("id")) = rows.%Get("total") / rows.%Get("units")
    }

    set rows = ..Query("SELECT %EXACT(productId) AS id, SUM(value) AS total, SUM(quantity) AS units "
        _"FROM SC_Data.PurchaseOrderLine GROUP BY %EXACT(productId)")
    while rows.%Next() {
        if rows.%Get("units") > 0 set cost(rows.%Get("id")) = rows.%Get("total") / rows.%Get("units")
    }

    set iterator = pModel.bom.%GetIterator()
    while iterator.%GetNext(.product, .lines) {
        // a basket never sold has no price, so it carries no revenue at risk
        set item = {"name": ($get(names(product), product))}
        do item.%Set("unitPrice", +$get(price(product), 0), "number")
        do pModel.products.%Set(product, item)

        set lineIterator = lines.%GetIterator()
        while lineIterator.%GetNext(.key, .line) {
            set part = line.part
            continue:pModel.parts.%IsDefined(part)
            set item = {"name": ($get(names(part), part))}
            do item.%Set("unitCost", +$get(cost(part), 0), "number")
            do item.%Set("dampSensitive", ##class(MondayRush.Config).IsDampSensitive($get(categories(part))), "boolean")
            do pModel.parts.%Set(part, item)
        }
    }
}

// All stock sits in the one warehouse the demand plan ships from, so location is not matched
ClassMethod LoadLots(pModel As %DynamicObject) [ Private ]
{
    set rows = ..Query("SELECT uid, %EXACT(productId) AS part, quantity, expirationDate, siteLocationId FROM SC_Data.ProductInventory "
        _"WHERE quantity > ? ORDER BY expirationDate, uid", 0)
    while rows.%Next() {
        set lot = {"uid": (rows.%Get("uid")), "part": (rows.%Get("part")), "expires": ($extract(rows.%Get("expirationDate"), 1, 19))}
        do lot.%Set("location", rows.%Get("siteLocationId"))
        do lot.%Set("quantity", +rows.%Get("quantity"), "number")
        // a lot on hold is not stock for any plan, whatever else is true of it. It is listed apart
        if ##class(MondayRush.Holds).IsHeld(lot.uid) {
            do pModel.held.%Push(lot)
            continue
        }
        do pModel.lots.%Push(lot)
    }
}

ClassMethod LoadOpenPurchases(pModel As %DynamicObject) [ Private ]
{
    // the requested date lives on the order; the date columns on the lines are empty
    set rows = ..Query("SELECT l.uid AS lineId, l.purchaseOrderId AS poId, %EXACT(l.productId) AS part, l.quantity AS ordered, "
        _"p.supplierId AS supplier, p.requestedDeliveryDate AS requested "
        _"FROM SC_Data.PurchaseOrderLine l JOIN SC_Data.PurchaseOrder p ON p.uid = l.purchaseOrderId "
        _"WHERE p.orderStatus IN (?, ?, ?) ORDER BY l.uid", "Open", "PartialShip", "FullShip")
    while rows.%Next() {
        set line = {"lineId": (rows.%Get("lineId")), "poId": (rows.%Get("poId")), "part": (rows.%Get("part")),
            "supplier": (rows.%Get("supplier")), "requested": ($extract(rows.%Get("requested"), 1, 10)), "shipments": []}
        do line.%Set("ordered", +rows.%Get("ordered"), "number")
        set position(line.lineId) = pModel.poLines.%Size()
        do pModel.poLines.%Push(line)
    }

    set rows = ..Query("SELECT sl.purchaseOrderLineId AS lineId, sl.supplyShipmentId AS shipmentId, sl.quantityShipped AS quantity, "
        _"s.actualTimeOfArrival AS actual, s.estimatedTimeOfArrival AS eta, s.requestedTimeOfArrival AS requested "
        _"FROM SC_Data.SupplyShipmentLine sl "
        _"JOIN SC_Data.SupplyShipment s ON s.uid = sl.supplyShipmentId "
        _"JOIN SC_Data.PurchaseOrder p ON p.uid = sl.purchaseOrderId "
        _"WHERE p.orderStatus IN (?, ?, ?) ORDER BY sl.uid", "Open", "PartialShip", "FullShip")
    while rows.%Next() {
        set lineId = rows.%Get("lineId")
        continue:'$data(position(lineId))
        set shipment = {"id": (rows.%Get("shipmentId")), "actual": (rows.%Get("actual")),
            "eta": (rows.%Get("eta")), "requested": (rows.%Get("requested"))}
        do shipment.%Set("quantity", +rows.%Get("quantity"), "number")
        do pModel.poLines.%Get(position(lineId)).shipments.%Push(shipment)
    }
}

// supplier history up to asOf
ClassMethod LoadSuppliers(pModel As %DynamicObject, pAsOf As %String) [ Private ]
{
    set nextDay = $zdate($zdateh(pAsOf, 3) + 1, 3)_" 00:00:00"
    set rows = ..Query("SELECT supplierId, actualTimeOfArrival AS arrived, requestedTimeOfArrival AS requested "
        _"FROM SC_Data.SupplyShipment WHERE actualTimeOfArrival < ?", nextDay)
    while rows.%Next() {
        set id = rows.%Get("supplierId"), arrived = rows.%Get("arrived"), days = 0
        set delivered(id) = $get(delivered(id)) + 1
        if arrived ] rows.%Get("requested") {
            set late(id) = $get(late(id)) + 1
            set days = ##class(MondayRush.PlanRules).DayOf(arrived) - ##class(MondayRush.PlanRules).DayOf(rows.%Get("requested"))
            set daysLate(id) = $get(daysLate(id)) + days
        }
        // days late of every delivery, 0 when on time, for the lead_times module
        set history(id) = $get(history(id))_days_","
    }

    // one row per delivered shipment and its order, however many lines tie them together
    set rows = ..Query("SELECT DISTINCT s.uid AS shipment, p.uid AS po, s.supplierId AS supplier, "
        _"s.actualTimeOfArrival AS arrived, p.orderPlacedDate AS placed "
        _"FROM SC_Data.SupplyShipment s "
        _"JOIN SC_Data.SupplyShipmentLine l ON l.supplyShipmentId = s.uid "
        _"JOIN SC_Data.PurchaseOrder p ON p.uid = l.purchaseOrderId "
        _"WHERE s.actualTimeOfArrival < ?", nextDay)
    while rows.%Next() {
        continue:(rows.%Get("placed")="")
        set id = rows.%Get("supplier")
        set days = ##class(MondayRush.PlanRules).DayOf(rows.%Get("arrived")) - ##class(MondayRush.PlanRules).DayOf(rows.%Get("placed"))
        set lead(id, days) = $get(lead(id, days)) + 1
    }

    set rows = ..Query("SELECT uid, name FROM SC_Data.Supplier ORDER BY uid")
    while rows.%Next() {
        set id = rows.%Get("uid"), count = +$get(delivered(id)), lateCount = +$get(late(id)), total = +$get(daysLate(id))
        set supplier = {"name": (rows.%Get("name"))}
        do supplier.%Set("delivered", count, "number")
        do supplier.%Set("latePct", $select(count = 0: 0, 1: +$justify(100 * lateCount / count, 0, 1)), "number")
        do supplier.%Set("avgDaysLate", $select(lateCount = 0: 0, 1: +$justify(total / lateCount, 0, 2)), "number")
        do supplier.%Set("expectedDaysExact", $select(count = 0: 0, 1: +$justify(total / count, 0, 3)), "number")
        do supplier.%Set("delayDays", ##class(MondayRush.PlanRules).ExpectedDelayDays(total, count), "number")
        // one entry per delivery, comma separated, for the Python side
        set days = "", spread = ""
        for {
            set days = $order(lead(id, days), 1, times)
            quit:days=""
            for i = 1:1:times set spread = spread_days_","
        }
        set median = ..MedianLeadDays(spread)
        do supplier.%Set("lead", ..LeadSummary(supplier.name, $get(history(id))))
        if median = "" {
            do supplier.%Set("leadDays", "", "null")
        } else {
            do supplier.%Set("leadDays", median, "number")
        }
        do pModel.suppliers.%Set(id, supplier)
    }

    set rows = ..Query("SELECT DISTINCT %EXACT(sl.productId) AS part, %EXACT(s.supplierId) AS supplier "
        _"FROM SC_Data.SupplyShipmentLine sl JOIN SC_Data.SupplyShipment s ON s.uid = sl.supplyShipmentId "
        _"WHERE s.actualTimeOfArrival < ? ORDER BY 1, 2", nextDay)
    while rows.%Next() {
        set part = rows.%Get("part")
        if 'pModel.partSuppliers.%IsDefined(part) do pModel.partSuppliers.%Set(part, [])
        do pModel.partSuppliers.%Get(part).%Push(rows.%Get("supplier"))
    }
}

/// Median of "3,5,8," in whole days, half a day goes up, "" for an empty list.
/// The statistics are in python/mondayrush/lead_times.py.
ClassMethod MedianLeadDays(pDays As %String) As %String [ Language = python ]
{
    from mondayrush import bridge
    return bridge.median_lead_days(pDays)
}

/// How late a supplier is: pDays is "0,0,3,5," (days late of each delivery, 0 when on time).
/// Gives the lead_times summary: median, p90, spread, reliability score and a sentence.
ClassMethod LeadSummary(pName As %String, pDays As %String) As %DynamicObject
{
    return {}.%FromJSON(..LeadSummaryJson(pName, pDays))
}

ClassMethod LeadSummaryJson(pName As %String, pDays As %String) As %String [ Language = python ]
{
    from mondayrush import bridge
    return bridge.summary_json(pName, pDays)
}

ClassMethod Query(pSql As %String, pArgs...) As %SQL.StatementResult [ Private ]
{
    set rows = ##class(%SQL.Statement).%ExecDirect(, pSql, pArgs...)
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
    return rows
}

}
