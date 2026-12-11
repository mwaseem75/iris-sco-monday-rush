Class MondayRush.Readiness
{

/// the readiness report for a model. The same model and mode are answered from PlanCache
ClassMethod Report(pModel As %DynamicObject, pMode As %String) As %DynamicObject
{
    set key = ##class(MondayRush.PlanCache).Key(pModel)
    set cached = ##class(MondayRush.PlanCache).Get("readiness", pMode, key)
    if cached '= "" return cached
    set result = ..ReportFresh(pModel, pMode)
    do ##class(MondayRush.PlanCache).Put("readiness", pMode, key, result.%ToJSON())
    return result
}

ClassMethod ReportFresh(pModel As %DynamicObject, pMode As %String) As %DynamicObject
{
    do ##class(MondayRush.Engine).Prepare(pModel, "promised", .promisedSupply, .promisedInfo)
    do ##class(MondayRush.Engine).Prepare(pModel, "riskAdjusted", .riskSupply, .riskInfo)
    do ##class(MondayRush.Engine).Run(pModel, .promisedSupply, , .promisedPlan)
    do ##class(MondayRush.Engine).Run(pModel, .riskSupply, , .riskPlan)
    if pMode = "promised" {
        merge supply = promisedSupply, info = promisedInfo, plan = promisedPlan
    } else {
        merge supply = riskSupply, info = riskInfo, plan = riskPlan
    }
    do ##class(MondayRush.Engine).RunAlone(pModel, .supply, .alone)
    do ##class(MondayRush.Engine).RunAlone(pModel, .promisedSupply, .alonePromised)

    set result = {"asOf": (pModel.asOf), "mode": (pMode)}
    do result.%Set("minDays", pModel.minDays, "number")
    do result.%Set("spread", pModel.spread)
    do result.%Set("includePast", pModel.includePast, "number")
    do result.%Set("definitions", ..Definitions(pModel.minDays))
    do result.%Set("totals", ..Totals(pModel, .plan))
    do result.%Set("supplierLatenessEffect", ..LatenessEffect(promisedPlan("risk"), riskPlan("risk")))
    do result.%Set("elapsed", ..Elapsed(pModel))
    if pModel.%IsDefined("humidityAlerts") do result.%Set("humidityAlerts", pModel.humidityAlerts)
    // same figures the supplier call actions use, for every supplier
    do ##class(MondayRush.Actions).AddPastEta(pModel, .supply, .plan, [], .overdue)
    do result.%Set("suppliers", ..Suppliers(pModel, .overdue, pMode))
    do result.%Set("baskets", ..Baskets(pModel, .plan))
    do result.%Set("parts", ..Parts(pModel, .supply, .info, .promisedSupply, .riskSupply, .plan, .alone, .alonePromised))
    do result.%Set("timeline", ..Timeline(pModel, .supply, .plan, .info))
    return result
}

ClassMethod Definitions(pMinDays As %Integer) As %DynamicObject [ Private ]
{
    return {
        "rule": "A simple greedy plan, not an optimizer: demand rows by need date, dearer baskets first on the same date; each row builds as many baskets as its scarcest part allows.",
        "needDate": "Each demand row is cut into 7 day tranches (spread weekly) and a tranche is needed on its first day, or on asOf if it is already under way. Days before asOf are elapsed and left out unless includePast is 1; a tranche under way is split by days. With spread none a row stays whole.",
        "eligibleLot": ("A lot with stock, not expired at asOf, that expires no earlier than midnight "_pMinDays_" days after the need date."),
        "inbound": "Lines of Open, PartialShip and FullShip purchase orders: unarrived shipments at their estimated arrival, the unshipped rest at the requested date. riskAdjusted adds the supplier's expected delay (late share times average days late, to the nearest day). Past dates move to the day after asOf and are marked overdue.",
        "revenueAtRisk": "Baskets short times the basket's average selling price per unit.",
        "savedRevenue": "In the action list: the drop in revenue at risk when the plan is run again with that change. Because the rule is greedy, earlier goods can leave a total no better or even worse; such changes are not offered as savings.",
        "gap": "Quantity of a part still missing after all stock and deliveries that arrive in time, looking at that part alone.",
        "expireUnused": "Stock left in lots that every need able to use them has already been served without."
    }
}

ClassMethod Totals(pModel As %DynamicObject, ByRef pPlan) As %DynamicObject [ Private ]
{
    set revenue = 0
    for n = 1:1:pPlan("rows") {
        set $listbuild(rowId, product, needDay, planned) = pPlan("row", n)
        set revenue = revenue + (planned * pModel.products.%Get(product).unitPrice)
    }
    set totals = {}
    do totals.%Set("plannedBaskets", pPlan("planned"), "number")
    do totals.%Set("buildableBaskets", pPlan("built"), "number")
    do totals.%Set("shortfallBaskets", pPlan("planned") - pPlan("built"), "number")
    do totals.%Set("buildablePct", $select(pPlan("planned") = 0: 0, 1: +$justify(100 * pPlan("built") / pPlan("planned"), 0, 1)), "number")
    do totals.%Set("plannedRevenue", ..Money(revenue), "number")
    do totals.%Set("revenueAtRisk", ..Money(pPlan("risk")), "number")
    return totals
}

// past demand is reported separately so it does not drive actions
ClassMethod Elapsed(pModel As %DynamicObject) As %DynamicObject
{
    set baskets = 0, revenue = 0, count = 0
    set iterator = pModel.elapsed.%GetIterator()
    while iterator.%GetNext(.key, .tranche) {
        set count = count + 1, baskets = baskets + tranche.quantity
        set revenue = revenue + (tranche.quantity * pModel.products.%Get(tranche.product).unitPrice)
    }
    set result = {"note": "Demand dated before the snapshot; check whether it already shipped."}
    do result.%Set("includedInPlan", ''pModel.includePast, "boolean")
    do result.%Set("tranches", count, "number")
    do result.%Set("plannedBaskets", baskets, "number")
    do result.%Set("plannedRevenue", ..Money(revenue), "number")
    do result.%Set("detail", pModel.elapsed)
    return result
}

ClassMethod Suppliers(pModel As %DynamicObject, ByRef pOverdue, pMode As %String) As %DynamicArray [ Private ]
{
    set list = [], iterator = pModel.suppliers.%GetIterator()
    while iterator.%GetNext(.id, .supplier) {
        set item = {"supplierId": (id), "name": (supplier.name)}
        do item.%Set("delivered", supplier.delivered, "number")
        do item.%Set("latePct", supplier.latePct, "number")
        do item.%Set("avgDaysLateWhenLate", supplier.avgDaysLate, "number")
        do item.%Set("expectedDelayDaysExact", supplier.expectedDaysExact, "number")
        do item.%Set("expectedDelayDays", supplier.delayDays, "number")
        do item.%Set("medianOrderToDeliveryDays", supplier.leadDays)
        // how late the supplier is when it is late (python/mondayrush/lead_times.py)
        set lead = supplier.%Get("lead")
        if lead '= "" {
            for field = "lateDeliveries", "medianDaysLate", "p90DaysLate", "spreadDaysLate", "reliability", "explanation" {
                do item.%Set(field, lead.%Get(field), lead.%GetTypeOf(field))
            }
        }
        // what the plan in this mode really adds to this supplier's dates
        do item.%Set("delayUsedDays", $select(pMode = "promised": 0, 1: supplier.delayDays), "number")
        set $listbuild(count, lost) = $get(pOverdue(id), $listbuild(0, 0))
        do item.%Set("overdueShipments", count, "number")
        do item.%Set("revenueLostIfNeverArrive", lost, "number")
        do list.%Push(item)
    }
    return list
}

ClassMethod LatenessEffect(pPromised As %Numeric, pRisk As %Numeric) As %DynamicObject [ Private ]
{
    set effect = {"definition": "Revenue at risk with each supplier's usual delay added, minus revenue at risk if deliveries keep their dates"}
    do effect.%Set("revenueAtRiskPromised", ..Money(pPromised), "number")
    do effect.%Set("revenueAtRiskRiskAdjusted", ..Money(pRisk), "number")
    do effect.%Set("difference", ..Money(pRisk - pPromised), "number")
    return effect
}

ClassMethod Baskets(pModel As %DynamicObject, ByRef pPlan) As %DynamicArray [ Private ]
{
    for n = 1:1:pPlan("rows") {
        set $listbuild(rowId, product, needDay, planned, built, limit) = pPlan("row", n)
        set sum(product, "planned") = $get(sum(product, "planned")) + planned
        set sum(product, "built") = $get(sum(product, "built")) + built
        if limit '= "" set sum(product, "limit", limit) = $get(sum(product, "limit", limit)) + (planned - built)
    }
    set list = [], product = ""
    for {
        set product = $order(sum(product))
        quit:product=""
        set basket = pModel.products.%Get(product)
        set short = sum(product, "planned") - sum(product, "built")
        set item = {"productId": (product), "name": (basket.name)}
        do item.%Set("unitPrice", +$justify(basket.unitPrice, 0, 4), "number")
        do item.%Set("planned", sum(product, "planned"), "number")
        do item.%Set("buildable", sum(product, "built"), "number")
        do item.%Set("shortfall", short, "number")
        do item.%Set("buildablePct", $select(sum(product, "planned") = 0: 0, 1: +$justify(100 * sum(product, "built") / sum(product, "planned"), 0, 1)), "number")
        do item.%Set("revenueAtRisk", ..Money(short * basket.unitPrice), "number")

        set limits = [], part = ""
        kill ranked
        for {
            set part = $order(sum(product, "limit", part), 1, lost)
            quit:part=""
            set ranked(-lost, part) = lost
        }
        set rank = ""
        for {
            set rank = $order(ranked(rank))
            quit:rank=""
            set part = ""
            for {
                set part = $order(ranked(rank, part), 1, lost)
                quit:part=""
                set limiting = {"part": (part), "name": (pModel.parts.%Get(part).name)}
                do limiting.%Set("basketsShort", lost, "number")
                do limits.%Push(limiting)
            }
        }
        do item.%Set("limitingParts", limits)
        do list.%Push(item)
    }
    return list
}

ClassMethod Parts(pModel As %DynamicObject, ByRef pSupply, ByRef pInfo, ByRef pPromisedSupply, ByRef pRiskSupply, ByRef pPlan, ByRef pAlone, ByRef pAlonePromised) As %DynamicArray [ Private ]
{
    set asOfDay = $zdateh(pModel.asOf, 3), minDays = pModel.minDays

    set iterator = pModel.lots.%GetIterator()
    while iterator.%GetNext(.key, .lot) {
        if ##class(MondayRush.PlanRules).IsBefore(lot.expires, asOfDay) {
            set expired(lot.part) = $get(expired(lot.part)) + lot.quantity
        } else {
            set unexpired(lot.part) = $get(unexpired(lot.part)) + lot.quantity
            if ##class(MondayRush.PlanRules).IsEligible(lot.expires, asOfDay, minDays, asOfDay) {
                set eligible(lot.part) = $get(eligible(lot.part)) + lot.quantity
            }
        }
    }
    for n = 1:1:pPlan("rows") {
        set part = ""
        for {
            set part = $order(pPlan("take", n, part))
            quit:part=""
            set i = ""
            for {
                set i = $order(pPlan("take", n, part, i), 1, take)
                quit:i=""
                set consumed(part) = $get(consumed(part)) + $list(take, 3)
            }
        }
    }

    if 'pModel.includePast {
        set iterator = pModel.elapsed.%GetIterator()
        while iterator.%GetNext(.key, .tranche) {
            set components = pModel.bom.%Get(tranche.product).%GetIterator()
            while components.%GetNext(.index, .component) {
                set past(component.part) = $get(past(component.part)) + (tranche.quantity * component.quantity)
            }
        }
    }

    set humid = ..HumidParts(pModel)

    set list = [], iterator = pModel.parts.%GetIterator()
    while iterator.%GetNext(.part, .info) {
        set sorted(part) = info.name
    }
    set part = ""
    for {
        set part = $order(sorted(part), 1, name)
        quit:part=""
        set item = {"part": (part), "name": (name)}
        do item.%Set("humidityRisk", humid.%IsDefined(part), "boolean")
        set lastNeed = pAlone(part, "lastNeed")
        do item.%Set("totalNeed", pAlone(part, "need"), "number")
        do item.%Set("elapsedNeed", +$get(past(part)), "number")
        do item.%Set("onHandNotExpired", +$get(unexpired(part)), "number")
        // usable for a need dated asOf
        do item.%Set("eligibleOnHandAtAsOf", +$get(eligible(part)), "number")
        do item.%Set("alreadyExpired", +$get(expired(part)), "number")
        do item.%Set("inboundOpenTotal", ..InboundBy(.pSupply, part, ""), "number")
        do item.%Set("inboundPromised", ..InboundBy(.pPromisedSupply, part, lastNeed), "number")
        do item.%Set("inboundRiskAdjusted", ..InboundBy(.pRiskSupply, part, lastNeed), "number")
        do item.%Set("consumedByPlan", +$get(consumed(part)), "number")
        do item.%Set("gap", pAlone(part, "gap"), "number")
        do item.%Set("gapIfPromised", pAlonePromised(part, "gap"), "number")
        if pAlone(part, "firstShort") = "" {
            do item.%Set("firstShortDate", "", "null")
        } else {
            do item.%Set("firstShortDate", $zdate(pAlone(part, "firstShort"), 3))
        }
        do item.%Set("expireUnused", ..ExpireUnused(.pAlone, part, minDays), "number")
        do item.%Set("openPoLines", ..OpenLines(pModel, .pSupply, .pInfo, part))
        do list.%Push(item)
    }
    return list
}

// empty day = no limit
ClassMethod InboundBy(ByRef pSupply, pPart As %String, pDay As %String) As %Numeric [ Private ]
{
    set total = 0, day = ""
    for {
        set day = $order(pSupply("in", pPart, day))
        quit:day=""
        quit:((pDay'="")&&(day>pDay))
        set key = ""
        for {
            set key = $order(pSupply("in", pPart, day, key), 1, quantity)
            quit:key=""
            set total = total + quantity
        }
    }
    return total
}

// only lots whose last possible taker is inside the plan.
// longer-dated stock may still go to later demand
ClassMethod ExpireUnused(ByRef pAlone, pPart As %String, pMinDays As %Integer, Output pLots) As %Numeric
{
    kill pLots
    set total = 0, lastNeed = pAlone(pPart, "lastNeed"), expires = ""
    for {
        set expires = $order(pAlone(pPart, "left", expires))
        quit:expires=""
        quit:((lastNeed'="")&&('##class(MondayRush.PlanRules).IsBefore(expires, lastNeed + pMinDays)))
        set uid = ""
        for {
            set uid = $order(pAlone(pPart, "left", expires, uid), 1, quantity)
            quit:uid=""
            continue:quantity'>0
            set total = total + quantity
            set pLots(expires, uid) = quantity
        }
    }
    return total
}

ClassMethod OpenLines(pModel As %DynamicObject, ByRef pSupply, ByRef pInfo, pPart As %String) As %DynamicArray [ Private ]
{
    set list = [], day = ""
    for {
        set day = $order(pSupply("in", pPart, day))
        quit:day=""
        set key = ""
        for {
            set key = $order(pSupply("in", pPart, day, key), 1, quantity)
            quit:key=""
            do list.%Push(..Delivery(pModel, .pInfo, key, quantity, day))
        }
    }
    return list
}

ClassMethod Delivery(pModel As %DynamicObject, ByRef pInfo, pKey As %String, pQuantity As %Numeric, pArrivalDay As %Integer) As %DynamicObject
{
    set pAsOfDay = $zdateh(pModel.asOf, 3)
    set $listbuild(lineId, poId, supplierId, shipmentId, dueDay, overdue) = pInfo(pKey)
    set item = {"poId": (poId), "poLineId": (lineId), "supplierId": (supplierId),
        "supplier": (pModel.suppliers.%Get(supplierId).name)}
    do item.%Set("status", $select(shipmentId = "": "unshipped", 1: "inTransit"))
    if shipmentId = "" {
        do item.%Set("shipmentId", "", "null")
    } else {
        do item.%Set("shipmentId", shipmentId)
    }
    do item.%Set("quantity", pQuantity, "number")
    // the estimated arrival for goods on the road, the requested date for the rest
    do item.%Set("dueDate", $zdate(dueDay, 3))
    do item.%Set("plannedArrival", $zdate(pArrivalDay, 3))
    do item.%Set("overdue", overdue, "boolean")
    // stays true even when the delay hides it from "overdue"
    do item.%Set("duePassed", dueDay < pAsOfDay, "boolean")
    return item
}

ClassMethod Timeline(pModel As %DynamicObject, ByRef pSupply, ByRef pPlan, ByRef pInfo) As %DynamicArray [ Private ]
{
    set list = []
    for n = 1:1:pPlan("rows") {
        set $listbuild(rowId, product, needDay, planned, built, limit) = pPlan("row", n)
        set item = {"demandId": (rowId), "date": ($zdate(needDay, 3)), "productId": (product),
            "basket": (pModel.products.%Get(product).name)}
        do item.%Set("tranche", $list(pSupply("row", n), 5), "number")
        do item.%Set("trancheStart", $list(pSupply("row", n), 6))
        do item.%Set("trancheEnd", $list(pSupply("row", n), 7))
        do item.%Set("planned", planned, "number")
        do item.%Set("built", built, "number")
        do item.%Set("shortfall", planned - built, "number")
        if limit = "" {
            do item.%Set("limitingPart", "", "null")
        } else {
            do item.%Set("limitingPart", limit)
        }

        set parts = [], iterator = pModel.bom.%Get(product).%GetIterator()
        while iterator.%GetNext(.key, .component) {
            set part = component.part
            set entry = {"part": (part), "from": []}
            do entry.%Set("needed", planned * component.quantity, "number")
            do entry.%Set("used", built * component.quantity, "number")
            set i = ""
            for {
                set i = $order(pPlan("take", n, part, i), 1, take)
                quit:i=""
                set $listbuild(kind, reference, quantity, when) = take
                if kind = "lot" {
                    set source = {"type": "lot", "lotUid": (reference), "expires": ($translate(when, " ", "T")_"Z")}
                    do source.%Set("quantity", quantity, "number")
                } else {
                    set source = ..Delivery(pModel, .pInfo, reference, quantity, when)
                    do source.%Set("type", "inbound")
                }
                do entry.from.%Push(source)
            }
            do parts.%Push(entry)
        }
        do item.%Set("parts", parts)
        do list.%Push(item)
    }
    return list
}

// damp-sensitive parts with unexpired stock at a location that has an open humidity issue
ClassMethod HumidParts(pModel As %DynamicObject) As %DynamicObject
{
    set humid = {}
    if 'pModel.%IsDefined("humidityAlerts") return humid
    set iterator = pModel.humidityAlerts.%GetIterator()
    while iterator.%GetNext(.key, .alert) {
        set flagged(alert.locationId) = ""
    }
    set asOfDay = $zdateh(pModel.asOf, 3), iterator = pModel.lots.%GetIterator()
    while iterator.%GetNext(.key, .lot) {
        set location = lot.%Get("location")
        continue:((location="")||('$data(flagged(location)))||(lot.quantity'>0)||##class(MondayRush.PlanRules).IsBefore(lot.expires,asOfDay))
        continue:('..IsDampSensitive(pModel, lot.part))
        do humid.%Set(lot.part, 1)
    }
    return humid
}

ClassMethod IsDampSensitive(pModel As %DynamicObject, pPart As %String) As %Boolean
{
    return pModel.parts.%IsDefined(pPart) && (+pModel.parts.%Get(pPart).%Get("dampSensitive"))
}

ClassMethod Money(pValue As %Numeric) As %Numeric
{
    return +$justify(pValue, 0, 2)
}

}
