/// Read-only SQL views for outside BI tools, over SCO's own SC_Data tables. Plan figures
/// (revenue at risk, basket readiness) come from the same code the Monday page runs.
Class MondayRush.BiViews
{

ClassMethod Create() As %Status
{
    for name = "BiSupplierSummary", "BiLateShipments", "BiExpiringLots", "BiLots", "BiBasketReadiness", "BiOpenActions" {
        set sql = "CREATE OR REPLACE VIEW MondayRush."_name_" AS "_$classmethod($classname(), name)_" WITH READ ONLY"
        set result = ##class(%SQL.Statement).%ExecDirect(, sql)
        return:result.%SQLCODE<0 $$$ERROR($$$GeneralError, "view "_name_": SQL "_result.%SQLCODE_" "_result.%Message)
    }
    return $$$OK
}

/// one row per supplier (key supplierId), with the figures Sam compares before picking up the phone.
/// The columns from revenueAtRisk on, and the reliability ones, come from the same plan the Monday page uses

ClassMethod BiSupplierSummary() As %String [ Private ]
{
    return "SELECT %EXACT(s.uid) AS supplierId, %EXACT(s.name) AS supplierName, "
        _"COUNT(h.actualTimeOfArrival) AS delivered, "
        _"SUM(CASE WHEN h.actualTimeOfArrival > h.requestedTimeOfArrival THEN 1 ELSE 0 END) AS deliveredLate, "
        _"CAST(100.0 * SUM(CASE WHEN h.actualTimeOfArrival > h.requestedTimeOfArrival THEN 1 ELSE 0 END) "
        _"/ NULLIF(COUNT(h.actualTimeOfArrival), 0) AS NUMERIC(5,1)) AS lateSharePct, "
        _"SUM(CASE WHEN h.actualTimeOfArrival IS NULL AND h.estimatedTimeOfArrival < MondayRush.BiAsOf() THEN 1 ELSE 0 END) AS pastEta, "
        _"SUM(CASE WHEN h.actualTimeOfArrival IS NULL AND h.estimatedTimeOfArrival > h.requestedTimeOfArrival THEN 1 ELSE 0 END) AS dueLate, "
        _"MondayRush.BiRevenueAtRisk(%EXACT(s.uid)) AS revenueAtRisk, "
        _"CAST(100.0 * SUM(CASE WHEN h.actualTimeOfArrival <= h.requestedTimeOfArrival THEN 1 ELSE 0 END) "
        _"/ NULLIF(COUNT(h.actualTimeOfArrival), 0) AS NUMERIC(5,1)) AS onTimePct, "
        _"MondayRush.BiSupplierNumber(%EXACT(s.uid), 'avgDaysLateWhenLate') AS avgDaysLate, "
        _"MondayRush.BiSupplierNumber(%EXACT(s.uid), 'medianOrderToDeliveryDays') AS medianLeadDays, "
        _"MondayRush.BiSupplierNumber(%EXACT(s.uid), 'expectedDelayDays') AS expectedDelayDays, "
        _"MondayRush.BiSupplierNumber(%EXACT(s.uid), 'reliability') AS reliabilityScore, "
        _"MondayRush.BiSupplierNumber(%EXACT(s.uid), 'p90DaysLate') AS p90DaysLate, "
        _"MondayRush.BiSupplierNumber(%EXACT(s.uid), 'spreadDaysLate') AS spreadDaysLate, "
        _"MondayRush.BiSupplierText(%EXACT(s.uid), 'explanation') AS explanation "
        _"FROM SC_Data.Supplier s LEFT JOIN SC_Data.SupplyShipment h ON h.supplierId = s.uid "
        _"GROUP BY %EXACT(s.uid), %EXACT(s.name)"
}

/// shipments that arrived after the requested time, or are still out and already late.
/// Key shipmentId
ClassMethod BiLateShipments() As %String [ Private ]
{
    return "SELECT h.supplierId AS supplierId, s.name AS supplierName, p.poId AS poId, h.uid AS shipmentId, "
        _"CAST(h.requestedTimeOfArrival AS DATE) AS requestedDate, "
        _"CAST(h.committedTimeOfArrival AS DATE) AS committedDate, "
        _"CAST(COALESCE(h.actualTimeOfArrival, h.estimatedTimeOfArrival) AS DATE) AS arrivalDate, "
        _"CASE WHEN h.actualTimeOfArrival IS NULL THEN 'ETA' ELSE 'actual' END AS arrivalIs, "
        _"CASE WHEN h.actualTimeOfArrival IS NOT NULL THEN 'delivered late' "
        _"WHEN h.estimatedTimeOfArrival < MondayRush.BiAsOf() THEN 'not arrived, past ETA' "
        _"ELSE 'in transit, due late' END AS state, "
        _"p.shipmentValue AS shipmentValue, "
        // a shipment past its ETA is late by at least the days up to today
        _"DATEDIFF('dd', h.requestedTimeOfArrival, CASE WHEN h.actualTimeOfArrival IS NOT NULL THEN h.actualTimeOfArrival "
        _"WHEN h.estimatedTimeOfArrival < MondayRush.BiAsOf() THEN MondayRush.BiAsOf() ELSE h.estimatedTimeOfArrival END) AS daysLate "
        _"FROM SC_Data.SupplyShipment h JOIN SC_Data.Supplier s ON s.uid = h.supplierId "
        _"LEFT JOIN (SELECT %EXACT(l.supplyShipmentId) AS shipmentId, MIN(%EXACT(l.purchaseOrderId)) AS poId, "
        // the shipment lines carry no value, so units shipped times the order line's price per unit
        _"CAST(SUM(l.quantityShipped * o.value / NULLIF(o.quantity, 0)) AS NUMERIC(14,2)) AS shipmentValue "
        _"FROM SC_Data.SupplyShipmentLine l LEFT JOIN SC_Data.PurchaseOrderLine o ON o.uid = l.purchaseOrderLineId "
        _"GROUP BY %EXACT(l.supplyShipmentId)) p ON p.shipmentId = h.uid "
        _"WHERE h.actualTimeOfArrival > h.requestedTimeOfArrival "
        _"OR (h.actualTimeOfArrival IS NULL AND (h.estimatedTimeOfArrival > h.requestedTimeOfArrival "
        _"OR h.requestedTimeOfArrival < MondayRush.BiAsOf()))"
}

/// lots with stock that are expired or inside the day limit
ClassMethod BiExpiringLots() As %String [ Private ]
{
    return "SELECT i.productId AS productId, p.name AS productName, i.uid AS lotId, i.siteLocationId AS locationId, "
        _"i.quantity AS quantity, CAST(i.expirationDate AS DATE) AS expirationDate, "
        _"DATEDIFF('dd', MondayRush.BiAsOf(), i.expirationDate) AS daysToExpiry, "
        _"CASE WHEN i.expirationDate < MondayRush.BiAsOf() THEN 'expired' ELSE 'expiring soon' END AS status "
        _"FROM SC_Data.ProductInventory i JOIN SC_Data.Product p ON p.uid = i.productId "
        _"WHERE i.quantity > 0 AND i.expirationDate < MondayRush.BiCutoff()"
}

/// every lot with stock, expired or not (key lotId). BiExpiringLots keeps only the lots at risk
ClassMethod BiLots() As %String [ Private ]
{
    return "SELECT i.productId AS productId, p.name AS productName, i.uid AS lotId, i.siteLocationId AS locationId, "
        _"i.quantity AS quantity, CAST(i.expirationDate AS DATE) AS expirationDate, "
        _"DATEDIFF('dd', MondayRush.BiAsOf(), i.expirationDate) AS daysToExpiry, "
        _"CASE WHEN i.expirationDate < MondayRush.BiAsOf() THEN 'expired' "
        _"WHEN i.expirationDate < MondayRush.BiCutoff() THEN 'soon' ELSE 'ok' END AS status "
        _"FROM SC_Data.ProductInventory i JOIN SC_Data.Product p ON p.uid = i.productId "
        _"WHERE i.quantity > 0"
}

/// one row per basket (key productId)
ClassMethod BiBasketReadiness() As %String [ Private ]
{
    return "SELECT p.uid AS productId, p.name AS basketName, "
        _"MondayRush.BiBasketNumber(p.uid, 'planned') AS planned, "
        _"MondayRush.BiBasketNumber(p.uid, 'buildable') AS buildable, "
        _"MondayRush.BiBasketNumber(p.uid, 'shortfall') AS shortfall, "
        _"MondayRush.BiBasketNumber(p.uid, 'buildablePct') AS buildablePct, "
        _"MondayRush.BiBasketNumber(p.uid, 'revenueAtRisk') AS revenueAtRisk, "
        _"MondayRush.BiLimitingParts(p.uid) AS limitingParts, "
        _"MondayRush.BiFirstShortPart(p.uid) AS firstShortfallPart "
        _"FROM SC_Data.Product p WHERE p.uid IN (SELECT productId FROM SC_Data.DemandPlan)"
}

/// open actions as SCO issues (key issueId), with severity turned back so that 1 is the worst.
/// actionRank is the place in the Monday page list
ClassMethod BiOpenActions() As %String [ Private ]
{
    return "SELECT uid AS issueId, issueCategory AS actionType, 4 - severity AS severity, description AS action, "
        _"status AS status, impactedObjectType AS objectType, impactedObjectId AS objectId, "
        _"MondayRush.BiActionNumber(uid, 'rank') AS actionRank, "
        _"MondayRush.BiActionNumber(uid, 'moneyAtStake') AS revenueAtStake, "
        _"MondayRush.BiActionDecision(uid) AS decision "
        _"FROM SC_Data.Issue WHERE source = 'MondayRush' AND status <> 'closed'"
}

ClassMethod AsOf() As %String [ SqlName = BiAsOf, SqlProc ]
{
    return ##class(MondayRush.Config).GetAsOf()_" 00:00:00"
}

ClassMethod Cutoff() As %String [ SqlName = BiCutoff, SqlProc ]
{
    do ##class(MondayRush.Expiry).Limits(, , , .cutoff)
    return cutoff
}

ClassMethod RevenueAtRisk(pSupplier As %String) As %Numeric(SCALE=2) [ SqlName = BiRevenueAtRisk, SqlProc ]
{
    set row = ..Find(..Plan().suppliers, "supplierId", pSupplier)
    return $select(row = "": 0, 1: row.revenueLostIfNeverArrive)
}

ClassMethod BasketNumber(pProduct As %String, pField As %String) As %Numeric(SCALE=2) [ SqlName = BiBasketNumber, SqlProc ]
{
    set row = ..Find(..Plan().baskets, "productId", pProduct)
    return $select(row = "": "", 1: row.%Get(pField))
}

ClassMethod SupplierNumber(pSupplier As %String, pField As %String) As %Numeric(SCALE=2) [ SqlName = BiSupplierNumber, SqlProc ]
{
    set row = ..Find(..Plan().suppliers, "supplierId", pSupplier)
    return $select(row = "": 0, 1: row.%Get(pField))
}

/// a text field of the supplier, for example the one sentence about how late it is
ClassMethod SupplierText(pSupplier As %String, pField As %String) As %String(MAXLEN=300) [ SqlName = BiSupplierText, SqlProc ]
{
    set row = ..Find(..Plan().suppliers, "supplierId", pSupplier)
    return $select(row = "": "", 1: row.%Get(pField))
}

/// the most limiting part of a basket, by name
ClassMethod FirstShortPart(pProduct As %String) As %String(MAXLEN=200) [ SqlName = BiFirstShortPart, SqlProc ]
{
    set row = ..Find(..Plan().baskets, "productId", pProduct)
    return:row="" ""
    set part = row.limitingParts.%Get(0)
    return $select(part = "": "", 1: part.name)
}

/// pField is rank (place in the Monday page list, 1 first) or moneyAtStake. 0 for an issue that
/// is no longer a current action
ClassMethod ActionNumber(pIssue As %String, pField As %String) As %Numeric(SCALE=2) [ SqlName = BiActionNumber, SqlProc ]
{
    set row = ..Find(..Actions(), "issue", pIssue)
    return $select(row = "": 0, 1: row.%Get(pField))
}

ClassMethod ActionDecision(pIssue As %String) As %String(MAXLEN=20) [ SqlName = BiActionDecision, SqlProc ]
{
    set row = ..Find(..Actions(), "issue", pIssue)
    return $select(row = "": "undecided", 1: row.decision)
}

ClassMethod LimitingParts(pProduct As %String) As %String(MAXLEN=1000) [ SqlName = BiLimitingParts, SqlProc ]
{
    set row = ..Find(..Plan().baskets, "productId", pProduct)
    return:row="" ""
    set text = "", iterator = row.limitingParts.%GetIterator()
    while iterator.%GetNext(.key, .part) {
        set text = text_$select(text = "": "", 1: ", ")_part.name
    }
    return text
}

ClassMethod Find(pList As %DynamicArray, pKey As %String, pValue As %String) As %DynamicObject [ Private ]
{
    set iterator = pList.%GetIterator()
    while iterator.%GetNext(.key, .item) {
        return:item.%Get(pKey)=pValue item
    }
    return ""
}

// the current actions in page order, kept like the plan. Reading them builds the whole plan
ClassMethod Actions() As %DynamicArray [ Private ]
{
    set asOf = ##class(MondayRush.Config).GetAsOf()
    set stamp = $listbuild(asOf, ##class(MondayRush.Config).GetMinDays(), ##class(MondayRush.Config).GetMode(), ##class(MondayRush.Config).GetSpread(), ##class(MondayRush.Config).GetIncludePast())
    if $get(^||MondayRushBi("astamp")) = stamp, $zhorolog - $get(^||MondayRushBi("aat")) < 10 {
        return [].%FromJSON(^||MondayRushBi("actions"))
    }
    set list = ##class(MondayRush.ActionSync).Current(.asOfDay)
    set slim = [], iterator = list.%GetIterator(), rank = 0
    while iterator.%GetNext(.key, .action) {
        set rank = rank + 1
        do slim.%Push({"issue": ("MR-"_action.id), "rank": (rank), "moneyAtStake": (action.moneyAtStake), "decision": (##class(MondayRush.Workflow).DecisionFor(action.id, asOfDay).state)})
    }
    set ^||MondayRushBi("actions") = slim.%ToJSON(), ^||MondayRushBi("astamp") = stamp, ^||MondayRushBi("aat") = $zhorolog
    return slim
}

// a view asks once per cell, so the plan is kept for this process for a few seconds
ClassMethod Plan() As %DynamicObject [ Private ]
{
    set asOf = ##class(MondayRush.Config).GetAsOf()
    set minDays = ##class(MondayRush.Config).GetMinDays()
    set mode = ##class(MondayRush.Config).GetMode()
    set stamp = $listbuild(asOf, minDays, mode, ##class(MondayRush.Config).GetSpread(), ##class(MondayRush.Config).GetIncludePast())
    if $get(^||MondayRushBi("stamp")) = stamp, $zhorolog - $get(^||MondayRushBi("at")) < 10 {
        return {}.%FromJSON(^||MondayRushBi("plan"))
    }
    set model = ##class(MondayRush.PlanData).Load(asOf, +minDays)
    set report = ##class(MondayRush.Readiness).Report(model, mode)
    set slim = {"suppliers": (report.suppliers), "baskets": (report.baskets)}
    set ^||MondayRushBi("plan") = slim.%ToJSON(), ^||MondayRushBi("stamp") = stamp, ^||MondayRushBi("at") = $zhorolog
    return slim
}

}
