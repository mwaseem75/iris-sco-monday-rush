/// Planning rule. Greedy on purpose so it can be checked by hand:
/// rows by need date (dearer basket first), build what the scarcest part allows,
/// then use lots FEFO and after them inbound by arrival.
/// It never holds stock back or swaps alternates, so more supply can give a worse total.
Class MondayRush.Engine
{

// pSupply("lot",part,expires,uid) / ("in",part,day,key) = qty, ("row",n) = $lb(id,product,day,qty,tranche,from,to)
// pInfo(key) = $lb(lineId,poId,supplier,shipmentId,dueDay,overdue); key = PO line + shipment
ClassMethod Prepare(pModel As %DynamicObject, pMode As %String, Output pSupply, Output pInfo)
{
    kill pSupply, pInfo
    set asOfDay = $zdateh(pModel.asOf, 3)

    set iterator = pModel.lots.%GetIterator()
    while iterator.%GetNext(.key, .lot) {
        // expired stock is not supply at all
        continue:((lot.quantity <= 0) || ##class(MondayRush.PlanRules).IsBefore(lot.expires, asOfDay))
        set pSupply("lot", lot.part, lot.expires, lot.uid) = lot.quantity
    }

    set iterator = pModel.poLines.%GetIterator()
    while iterator.%GetNext(.key, .line) {
        set delay = +pModel.suppliers.%Get(line.supplier).delayDays
        set split = ##class(MondayRush.PlanRules).SplitLine(line.ordered, line.shipments)
        set pieces = split.pieces.%GetIterator()
        while pieces.%GetNext(.index, .shipment) {
            do ..AddInbound(line, shipment.id, shipment.quantity, ##class(MondayRush.PlanRules).DayOf(shipment.eta),
                delay, pMode, asOfDay, .pSupply, .pInfo)
        }
        if split.unshipped > 0 {
            do ..AddInbound(line, "", split.unshipped, ##class(MondayRush.PlanRules).DayOf(line.requested),
                delay, pMode, asOfDay, .pSupply, .pInfo)
        }
    }

    set iterator = pModel.demand.%GetIterator()
    while iterator.%GetNext(.key, .row) {
        set price = +pModel.products.%Get(row.product).unitPrice
        set tranche = $select(row.%IsDefined("tranche"): row.tranche, 1: 1)
        set order($zdateh(row.needDate, 3), -price, row.product, row.id, tranche) = $listbuild(row.quantity, row.%Get("trancheStart"), row.%Get("trancheEnd"))
    }
    set sequence = 0, day = ""
    for {
        set day = $order(order(day))
        quit:day=""
        set rank = ""
        for {
            set rank = $order(order(day, rank))
            quit:rank=""
            set product = ""
            for {
                set product = $order(order(day, rank, product))
                quit:product=""
                set id = ""
                for {
                    set id = $order(order(day, rank, product, id))
                    quit:id=""
                    set tranche = ""
                    for {
                        set tranche = $order(order(day, rank, product, id, tranche), 1, data)
                        quit:tranche=""
                        set sequence = sequence + 1
                        set pSupply("row", sequence) = $listbuild(id, product, day, $list(data, 1), tranche, $list(data, 2), $list(data, 3))
                    }
                }
            }
        }
    }
    set pSupply("rows") = sequence
}

ClassMethod AddInbound(pLine As %DynamicObject, pShipmentId As %String, pQuantity As %Numeric, pDueDay As %Integer, pDelay As %Integer, pMode As %String, pAsOfDay As %Integer, ByRef pSupply, ByRef pInfo) [ Private ]
{
    set arrival = ##class(MondayRush.PlanRules).ArrivalDay(pDueDay, pDelay, pMode, pAsOfDay, .overdue)
    set key = pLine.lineId_"|"_$select(pShipmentId = "": "unshipped", 1: pShipmentId)
    // a shipment can list the same order line twice
    set pSupply("in", pLine.part, arrival, key) = $get(pSupply("in", pLine.part, arrival, key)) + pQuantity
    set pInfo(key) = $listbuild(pLine.lineId, pLine.poId, pLine.supplier, pShipmentId, pDueDay, overdue)
}

// pMoves(key)=day only ever brings a delivery forward.
// pPlan("row",n)=$lb(id,product,day,planned,built,limit), ("take",n,part,i)=$lb(kind,ref,qty,when), plus lot/planned/built/risk
ClassMethod Run(pModel As %DynamicObject, ByRef pSupply, ByRef pMoves, Output pPlan)
{
    kill pPlan
    set asOfDay = $zdateh(pModel.asOf, 3), minDays = pModel.minDays
    merge lots = pSupply("lot")
    do ..ApplyMoves(.pSupply, .pMoves, .inbound)

    set pPlan("planned") = 0, pPlan("built") = 0, pPlan("risk") = 0
    set pPlan("rows") = pSupply("rows")
    for n = 1:1:pSupply("rows") {
        set $listbuild(rowId, product, needDay, planned) = pSupply("row", n)
        set bom = pModel.bom.%Get(product)

        set build = planned, limit = "", tightest = ""
        set iterator = bom.%GetIterator()
        while iterator.%GetNext(.key, .component) {
            set part = component.part, each = component.quantity
            set available = ..Available(.lots, .inbound, part, needDay, minDays, asOfDay)
            set possible = available \ each
            if possible < build set build = possible
            // limiting part: fewest baskets covered, then by id
            if (possible < planned) && ((tightest = "") || ((available / each) < tightest) || (((available / each) = tightest) && (limit ] part))) {
                set tightest = available / each, limit = part
            }
        }

        // only consume for what actually gets built
        set iterator = bom.%GetIterator()
        while iterator.%GetNext(.key, .component) {
            do ..Take(.lots, .inbound, component.part, build * component.quantity, needDay, minDays, asOfDay, n, .pPlan)
        }

        set pPlan("row", n) = $listbuild(rowId, product, needDay, planned, build, $select(build < planned: limit, 1: ""))
        set pPlan("planned") = pPlan("planned") + planned
        set pPlan("built") = pPlan("built") + build
        set pPlan("risk") = pPlan("risk") + ((planned - build) * pModel.products.%Get(product).unitPrice)
    }
}

// each part on its own, as if the others were unlimited: separates real shortages
// from stock stranded by another part. fills need/used/gap/firstShort/lastNeed/short/left
ClassMethod RunAlone(pModel As %DynamicObject, ByRef pSupply, Output pAlone)
{
    kill pAlone
    set asOfDay = $zdateh(pModel.asOf, 3), minDays = pModel.minDays
    merge lots = pSupply("lot")
    do ..ApplyMoves(.pSupply, .none, .inbound)

    set iterator = pModel.parts.%GetIterator()
    while iterator.%GetNext(.part, .info) {
        set pAlone(part, "need") = 0, pAlone(part, "used") = 0, pAlone(part, "gap") = 0
        set pAlone(part, "firstShort") = "", pAlone(part, "lastNeed") = ""
    }

    for n = 1:1:pSupply("rows") {
        set $listbuild(rowId, product, needDay, planned) = pSupply("row", n)
        set iterator = pModel.bom.%Get(product).%GetIterator()
        while iterator.%GetNext(.key, .component) {
            set part = component.part, need = planned * component.quantity
            set take = ..Available(.lots, .inbound, part, needDay, minDays, asOfDay)
            if need < take set take = need
            kill scratch
            do ..Take(.lots, .inbound, part, take, needDay, minDays, asOfDay, n, .scratch)
            set pAlone(part, "need") = pAlone(part, "need") + need
            set pAlone(part, "used") = pAlone(part, "used") + take
            set pAlone(part, "lastNeed") = needDay
            if take < need {
                set pAlone(part, "gap") = pAlone(part, "gap") + (need - take)
                set pAlone(part, "short", needDay) = $get(pAlone(part, "short", needDay)) + (need - take)
                if pAlone(part, "firstShort") = "" set pAlone(part, "firstShort") = needDay
            }
        }
    }

    set part = ""
    for {
        set part = $order(pAlone(part))
        quit:part=""
        merge pAlone(part, "left") = lots(part)
    }
}

ClassMethod ApplyMoves(ByRef pSupply, ByRef pMoves, Output pInbound) [ Private ]
{
    kill pInbound
    set part = ""
    for {
        set part = $order(pSupply("in", part))
        quit:part=""
        set day = ""
        for {
            set day = $order(pSupply("in", part, day))
            quit:day=""
            set key = ""
            for {
                set key = $order(pSupply("in", part, day, key), 1, quantity)
                quit:key=""
                set arrival = day
                if $data(pMoves(key)) && (pMoves(key) < day) set arrival = pMoves(key)
                set pInbound(part, arrival, key) = quantity
            }
        }
    }
}

ClassMethod Available(ByRef pLots, ByRef pInbound, pPart As %String, pNeedDay As %Integer, pMinDays As %Integer, pAsOfDay As %Integer) As %Numeric [ Private ]
{
    set total = 0, expires = ""
    for {
        set expires = $order(pLots(pPart, expires))
        quit:expires=""
        continue:'##class(MondayRush.PlanRules).IsEligible(expires, pNeedDay, pMinDays, pAsOfDay)
        set uid = ""
        for {
            set uid = $order(pLots(pPart, expires, uid), 1, quantity)
            quit:uid=""
            set total = total + quantity
        }
    }
    set day = ""
    for {
        set day = $order(pInbound(pPart, day))
        quit:((day="")||(day>pNeedDay))
        set key = ""
        for {
            set key = $order(pInbound(pPart, day, key), 1, quantity)
            quit:key=""
            set total = total + quantity
        }
    }
    return total
}

// lots FEFO, then inbound. inbound has no expiry, assumed good
ClassMethod Take(ByRef pLots, ByRef pInbound, pPart As %String, pWanted As %Numeric, pNeedDay As %Integer, pMinDays As %Integer, pAsOfDay As %Integer, pRow As %Integer, ByRef pPlan) [ Private ]
{
    set wanted = pWanted, count = 0, expires = ""
    for {
        quit:wanted'>0
        set expires = $order(pLots(pPart, expires))
        quit:expires=""
        continue:'##class(MondayRush.PlanRules).IsEligible(expires, pNeedDay, pMinDays, pAsOfDay)
        set uid = ""
        for {
            quit:wanted'>0
            set uid = $order(pLots(pPart, expires, uid), 1, quantity)
            quit:uid=""
            continue:quantity'>0
            set used = $select(quantity < wanted: quantity, 1: wanted)
            set pLots(pPart, expires, uid) = quantity - used, wanted = wanted - used
            set count = count + 1, pPlan("take", pRow, pPart, count) = $listbuild("lot", uid, used, expires)
            set previous = $get(pPlan("lot", uid), $listbuild(0, pNeedDay))
            set pPlan("lot", uid) = $listbuild($list(previous, 1) + used, $list(previous, 2))
            if pLots(pPart, expires, uid) = 0 kill pLots(pPart, expires, uid)
        }
    }
    set day = ""
    for {
        quit:wanted'>0
        set day = $order(pInbound(pPart, day))
        quit:((day="")||(day>pNeedDay))
        set key = ""
        for {
            quit:wanted'>0
            set key = $order(pInbound(pPart, day, key), 1, quantity)
            quit:key=""
            set used = $select(quantity < wanted: quantity, 1: wanted)
            set pInbound(pPart, day, key) = quantity - used, wanted = wanted - used
            set count = count + 1, pPlan("take", pRow, pPart, count) = $listbuild("inbound", key, used, day)
            if pInbound(pPart, day, key) = 0 kill pInbound(pPart, day, key)
        }
    }
}

}
