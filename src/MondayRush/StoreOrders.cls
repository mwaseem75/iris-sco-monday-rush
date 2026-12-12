/// The store order desk: for every open store order, can it still ship, when, and if not, why.
/// One fixed rule, written in docs/PLANNING.md under "Store orders". Read only: nothing here writes to SCO.
///
/// Orders are served by promise date, then order date, then order id. Each line takes its parts from
/// usable lots first expiry first, then from deliveries by arrival. The result is one row per order.
Class MondayRush.StoreOrders
{

/// evidence lines per order, the rule line included
Parameter MAXEVIDENCE = 5;

/// the most changes one answer lists
Parameter MAXCHANGES = 1000;

/// the answer for the saved settings and the current holds, from the plan cache when the inputs are
/// the same as when it was worked out
ClassMethod Current() As %DynamicObject
{
    set model = ##class(MondayRush.PlanData).Load(##class(MondayRush.Config).GetAsOf(), +##class(MondayRush.Config).GetMinDays(),
        ##class(MondayRush.Config).GetSpread(), ##class(MondayRush.Config).GetIncludePast())
    return ..ForModel(model, ##class(MondayRush.Config).GetMode())
}

/// the answer for one loaded plan input. Kept under the same kind of key as the plan answers: the whole input of
/// the plan, the orders, and the time the planning code was last compiled
ClassMethod ForModel(pModel As %DynamicObject, pMode As %String) As %DynamicObject
{
    set orders = ..Load(pModel.asOf)
    set key = ##class(MondayRush.PlanCache).Key(pModel, orders)
    set cached = ##class(MondayRush.PlanCache).Get("orders", pMode, key)
    if cached '= "" return cached
    do ##class(MondayRush.Engine).Prepare(pModel, pMode, .supply, .info)
    set result = ..Compute(pModel, .supply, .info, orders, pMode)
    do ##class(MondayRush.PlanCache).Put("orders", pMode, key, result.%ToJSON())
    return result
}

/// the open order lines on the evening of pAsOf, grouped by order in the order they are served.
/// A line is open when its quantity is more than what shipments dated up to the end of that day carried
ClassMethod Load(pAsOf As %String) As %DynamicObject
{
    set nextDay = $zdate($zdateh(pAsOf, 3) + 1, 3)_" 00:00:00"
    set sql = "SELECT o.uid AS orderId, o.customerId AS customerId, c.name AS customer, o.orderPlacedDate AS placed, "
        _"o.committedShipDate AS promise, o.committedDeliveryDate AS delivery, l.uid AS lineId, l.lineNumber AS lineNumber, "
        _"%EXACT(l.productId) AS product, l.quantity AS ordered, NVL(s.shipped, 0) AS shipped, l.value AS value "
        _"FROM SC_Data.SalesOrder o JOIN SC_Data.SalesOrderLine l ON l.salesOrderId = o.uid "
        _"LEFT JOIN SC_Data.Customer c ON c.uid = o.customerId "
        _"LEFT JOIN (SELECT sl.salesOrderLineId AS lineId, SUM(sl.quantityShipped) AS shipped "
        _"FROM SC_Data.SalesShipmentLine sl JOIN SC_Data.SalesShipment sh ON sh.uid = sl.salesShipmentId "
        _"WHERE sh.actualShipDate < ? GROUP BY sl.salesOrderLineId) s ON s.lineId = l.uid "
        _"WHERE o.orderPlacedDate < ? AND l.quantity - NVL(s.shipped, 0) > 0"
    set rows = ##class(%SQL.Statement).%ExecDirect(, sql, nextDay, nextDay)
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
    kill sorted
    while rows.%Next() {
        set id = rows.%Get("orderId")
        set promiseDay = ##class(MondayRush.PlanRules).DayOf(rows.%Get("promise"))
        set placedDay = ##class(MondayRush.PlanRules).DayOf(rows.%Get("placed"))
        if '$data(sorted(promiseDay, placedDay, id)) {
            set sorted(promiseDay, placedDay, id) = $listbuild(rows.%Get("customerId"), rows.%Get("customer"),
                $zdate(placedDay, 3), $zdate(promiseDay, 3), $extract(rows.%Get("delivery"), 1, 10))
        }
        set remaining = rows.%Get("ordered") - rows.%Get("shipped")
        set line = $listbuild(rows.%Get("lineId"), rows.%Get("product"), +remaining, rows.%Get("value") * remaining / rows.%Get("ordered"))
        set lines(promiseDay, placedDay, id, +rows.%Get("lineNumber")) = line
    }
    set list = []
    set promiseDay = ""
    for {
        set promiseDay = $order(sorted(promiseDay))
        quit:promiseDay=""
        set placedDay = ""
        for {
            set placedDay = $order(sorted(promiseDay, placedDay))
            quit:placedDay=""
            set id = ""
            for {
                set id = $order(sorted(promiseDay, placedDay, id), 1, head)
                quit:id=""
                set order = {"orderId": (id), "customerId": ($list(head, 1)), "customer": ($list(head, 2)), "placed": ($list(head, 3)), "promise": ($list(head, 4)), "delivery": ($list(head, 5))}
                set order.lines = []
                set number = ""
                for {
                    set number = $order(lines(promiseDay, placedDay, id, number), 1, line)
                    quit:number=""
                    set item = {"lineId": ($list(line, 1)), "product": ($list(line, 2))}
                    do item.%Set("number", number, "number")
                    do item.%Set("quantity", $list(line, 3), "number")
                    do item.%Set("value", ##class(MondayRush.Readiness).Money($list(line, 4)), "number")
                    do order.lines.%Push(item)
                }
                do list.%Push(order)
            }
        }
    }
    return {"orders": (list)}
}

/// the desk for a prepared supply (stock and open deliveries, from Engine.Prepare or Slack.Shift) and the loaded orders
ClassMethod Compute(pModel As %DynamicObject, ByRef pSupply, ByRef pInfo, pOrders As %DynamicObject = "", pMode As %String = "") As %DynamicObject
{
    if pOrders = "" set pOrders = ..Load(pModel.asOf)
    if pMode = "" set pMode = ##class(MondayRush.Config).GetMode()
    set asOfDay = $zdateh(pModel.asOf, 3), minDays = pModel.minDays, edge = ##class(MondayRush.Config).EdgeDays()
    kill lots, inbound, memo, log
    merge lots = pSupply("lot")
    merge inbound = pSupply("in")
    set logSize = 0
    set rows = [], iterator = pOrders.orders.%GetIterator()
    while iterator.%GetNext(.key, .order) {
        set start = logSize
        set blocked = 0, lastDay = asOfDay, quantity = 0, revenue = 0
        kill results
        set position = 0
        set lineIterator = order.lines.%GetIterator()
        while lineIterator.%GetNext(.lineKey, .line) {
            set position = position + 1
            set quantity = quantity + line.quantity, revenue = revenue + line.value
            kill one
            do ..PlaceLine(pModel, line, asOfDay, minDays, edge, .lots, .inbound, .memo, .log, .logSize, .pInfo, .one)
            merge results(position) = one
            if one("blocked") {
                set blocked = 1
            } elseif one("day") > lastDay {
                set lastDay = one("day")
            }
        }
        // an order that cannot ship reserves nothing: its other lines give their parts back
        if blocked do ..Undo(.lots, .inbound, .memo, .log, .logSize, start)
        do rows.%Push(..Row(pModel, order, .results, position, blocked, lastDay, asOfDay, quantity, revenue, pMode, minDays))
    }
    return ..Wrap(pModel, pMode, rows)
}

/// one order line: the first day, asOf or an arrival day of one of its parts, on which every part is covered.
/// Takes the parts when it finds one. pOut("blocked") is 1 when no day works
ClassMethod PlaceLine(pModel As %DynamicObject, pLine As %DynamicObject, pAsOfDay As %Integer, pMinDays As %Integer, pEdge As %Integer, ByRef pLots, ByRef pInbound, ByRef pMemo, ByRef pLog, ByRef pLogSize, ByRef pInfo, Output pOut) [ Private ]
{
    kill pOut
    set bom = pModel.bom.%Get(pLine.product)
    set pOut("product") = pLine.product, pOut("quantity") = pLine.quantity, pOut("value") = pLine.value, pOut("blocked") = 0, pOut("day") = pAsOfDay
    if bom = "" {
        // not a basket with a bill of materials: nothing to pack it from
        set pOut("blocked") = 1, pOut("limit") = pLine.product, pOut("short") = pLine.quantity, pOut("covers") = 0, pOut("bestDay") = pAsOfDay
        return
    }
    // the parts and how many of each the line needs
    kill parts, days
    set days(pAsOfDay) = ""
    set iterator = bom.%GetIterator()
    while iterator.%GetNext(.key, .component) {
        set parts(component.part) = $get(parts(component.part)) + (component.quantity * pLine.quantity)
        set day = ""
        for {
            set day = $order(pInbound(component.part, day))
            quit:day=""
            set days(day) = ""
        }
    }

    set best = -1, bestDay = pAsOfDay, bestPart = "", found = 0, day = ""
    for {
        set day = $order(days(day))
        quit:day=""
        set cutoff = $zdate(day + pMinDays + pEdge, 3)_" 00:00:00"
        set covered = 1, worst = "", worstRatio = ""
        set part = ""
        for {
            set part = $order(parts(part), 1, need)
            quit:part=""
            set have = ..Have(.pLots, .pInbound, .pMemo, part, day, cutoff)
            set ratio = have / need
            if ratio < 1 set covered = 0
            if (worstRatio = "") || (ratio < worstRatio) set worstRatio = ratio, worst = part
        }
        if covered {
            set found = 1
            quit
        }
        if worstRatio > best set best = worstRatio, bestDay = day, bestPart = worst
    }

    if 'found {
        set cutoff = $zdate(bestDay + pMinDays + pEdge, 3)_" 00:00:00"
        set pOut("blocked") = 1, pOut("limit") = bestPart, pOut("bestDay") = bestDay
        set have = ..Have(.pLots, .pInbound, .pMemo, bestPart, bestDay, cutoff)
        set pOut("short") = parts(bestPart) - have
        set pOut("covers") = $select(parts(bestPart) = 0: 0, 1: have \ (parts(bestPart) / pLine.quantity))
        return
    }

    set pOut("day") = day
    set cutoff = $zdate(day + pMinDays + pEdge, 3)_" 00:00:00"
    set lastArrival = 0, fixing = ""
    set part = ""
    for {
        set part = $order(parts(part), 1, need)
        quit:part=""
        set from = pLogSize + 1
        do ..Take(.pLots, .pInbound, .pMemo, .pLog, .pLogSize, part, need, day, cutoff)
        for n = from:1:pLogSize {
            set entry = pLog(n)
            continue:($list(entry, 2) '= "in")
            set arrival = $list(entry, 3)
            if arrival > lastArrival set lastArrival = arrival, fixing = $list(entry, 4), pOut("fixPart") = part, pOut("fixQuantity") = $list(entry, 5)
        }
    }
    if fixing '= "" {
        set pOut("fixDay") = lastArrival, pOut("fixKey") = fixing
        if $data(pInfo(fixing)) set pOut("fixSupplier") = $list(pInfo(fixing), 3), pOut("fixPo") = $list(pInfo(fixing), 2)
    }
    // what came from stock today, for the evidence
    set part = ""
    for {
        set part = $order(parts(part), 1, need)
        quit:part=""
        set pOut("parts", part) = need
    }
}

/// usable units of a part on a day: lots with enough life left on that day, plus deliveries that arrived by then
ClassMethod Have(ByRef pLots, ByRef pInbound, ByRef pMemo, pPart As %String, pDay As %Integer, pCutoff As %String) As %Numeric [ Private ]
{
    if $data(pMemo(pPart, pDay), known) return known
    set total = 0
    set expires = $order(pLots(pPart, pCutoff), -1)
    for {
        set expires = $order(pLots(pPart, expires))
        quit:expires=""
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
        quit:((day = "") || (day > pDay))
        set key = ""
        for {
            set key = $order(pInbound(pPart, day, key), 1, quantity)
            quit:key=""
            set total = total + quantity
        }
    }
    set pMemo(pPart, pDay) = total
    return total
}

/// lots first expiry first, then deliveries by arrival. Every take is logged so it can be undone
ClassMethod Take(ByRef pLots, ByRef pInbound, ByRef pMemo, ByRef pLog, ByRef pLogSize, pPart As %String, pWanted As %Numeric, pDay As %Integer, pCutoff As %String) [ Private ]
{
    kill pMemo(pPart)
    set wanted = pWanted
    set expires = $order(pLots(pPart, pCutoff), -1)
    for {
        quit:wanted'>0
        set expires = $order(pLots(pPart, expires))
        quit:expires=""
        set uid = ""
        for {
            quit:wanted'>0
            set uid = $order(pLots(pPart, expires, uid), 1, quantity)
            quit:uid=""
            continue:quantity'>0
            set used = $select(quantity < wanted: quantity, 1: wanted)
            set pLots(pPart, expires, uid) = quantity - used, wanted = wanted - used
            set pLogSize = pLogSize + 1
            set pLog(pLogSize) = $listbuild(pPart, "lot", expires, uid, used)
        }
    }
    set day = ""
    for {
        quit:wanted'>0
        set day = $order(pInbound(pPart, day))
        quit:((day = "") || (day > pDay))
        set key = ""
        for {
            quit:wanted'>0
            set key = $order(pInbound(pPart, day, key), 1, quantity)
            quit:key=""
            continue:quantity'>0
            set used = $select(quantity < wanted: quantity, 1: wanted)
            set pInbound(pPart, day, key) = quantity - used, wanted = wanted - used
            set pLogSize = pLogSize + 1
            set pLog(pLogSize) = $listbuild(pPart, "in", day, key, used)
        }
    }
}

/// gives back every take after entry pFrom
ClassMethod Undo(ByRef pLots, ByRef pInbound, ByRef pMemo, ByRef pLog, ByRef pLogSize, pFrom As %Integer) [ Private ]
{
    for n = pLogSize:-1:pFrom + 1 {
        set $listbuild(part, kind, where, ref, used) = pLog(n)
        kill pMemo(part)
        if kind = "lot" {
            set pLots(part, where, ref) = $get(pLots(part, where, ref)) + used
        } else {
            set pInbound(part, where, ref) = $get(pInbound(part, where, ref)) + used
        }
        kill pLog(n)
    }
    set pLogSize = pFrom
}

/// one result row for an order, from what each of its lines found
ClassMethod Row(pModel As %DynamicObject, pOrder As %DynamicObject, ByRef pResults, pLines As %Integer, pBlocked As %Boolean, pShipDay As %Integer, pAsOfDay As %Integer, pQuantity As %Numeric, pRevenue As %Numeric, pMode As %String, pMinDays As %Integer) As %DynamicObject [ Private ]
{
    set promiseDay = $zdateh(pOrder.promise, 3)
    set verdict = $select(pBlocked: "BLOCKED", pShipDay > pAsOfDay: "SHIPS_WHEN", 1: "SHIPS_NOW")
    set row = {"orderId": (pOrder.orderId), "customerId": (pOrder.customerId), "customer": (pOrder.customer)}

    // the basket names, and the line that decides a blocked order: the first blocked line
    set names = "", blockedLine = 0, products = []
    for n = 1:1:pLines {
        set product = pResults(n, "product")
        set item = {"product": (product), "name": (..ProductName(pModel, product))}
        do item.%Set("quantity", pResults(n, "quantity"), "number")
        do products.%Push(item)
        if pResults(n, "blocked") && 'blockedLine set blockedLine = n
    }
    set first = products.%Get(0)
    set label = $select(pLines = 1: first.name, 1: ..Plural(pQuantity, "basket")_" ("_first.name_$select(pLines > 1: " and more", 1: "")_")")
    do row.%Set("product", label)
    do row.%Set("products", products)
    do row.%Set("quantity", pQuantity, "number")
    do row.%Set("revenue", ##class(MondayRush.Readiness).Money(pRevenue), "number")
    do row.%Set("placedDate", pOrder.placed)
    do row.%Set("promiseDate", pOrder.promise)
    do row.%Set("deliveryDate", pOrder.delivery)
    do row.%Set("verdict", verdict)
    do row.%Set("alreadyLate", $select(promiseDay < pAsOfDay: 1, 1: 0), "boolean")
    set shipDay = $select(pBlocked: "", 1: pShipDay)
    do row.%Set("shipDate", $select(shipDay = "": "", 1: $zdate(shipDay, 3)), $select(shipDay = "": "null", 1: "string"))
    set late = $select(shipDay = "": "", shipDay > promiseDay: shipDay - promiseDay, 1: 0)
    do row.%Set("daysAfterPromise", late, $select(late = "": "null", 1: "number"))
    do row.%Set("missesPromise", $select(pBlocked || (promiseDay < pAsOfDay) || (shipDay > promiseDay): 1, 1: 0), "boolean")

    set limit = "", short = "", covers = "", supplierId = "", po = "", fixDay = "", fixPart = "", fixQuantity = ""
    if pBlocked {
        set limit = pResults(blockedLine, "limit"), short = pResults(blockedLine, "short"), covers = pResults(blockedLine, "covers")
    } elseif pShipDay > pAsOfDay {
        // the line that ships last is the one waiting on a delivery
        for n = 1:1:pLines {
            if $get(pResults(n, "fixDay")) = pShipDay, supplierId = "" {
                set supplierId = $get(pResults(n, "fixSupplier")), po = $get(pResults(n, "fixPo")), fixPart = $get(pResults(n, "fixPart")), fixQuantity = $get(pResults(n, "fixQuantity"))
                set fixDay = pShipDay
            }
        }
    }
    do row.%Set("limitingPart", limit, $select(limit = "": "null", 1: "string"))
    do row.%Set("limitingPartName", $select(limit = "": "", 1: ..PartName(pModel, limit)), $select(limit = "": "null", 1: "string"))
    do row.%Set("shortfall", short, $select(short = "": "null", 1: "number"))
    do row.%Set("supplierId", supplierId, $select(supplierId = "": "null", 1: "string"))
    do row.%Set("supplier", $select(supplierId = "": "", pModel.suppliers.%IsDefined(supplierId): pModel.suppliers.%Get(supplierId).name, 1: supplierId), $select(supplierId = "": "null", 1: "string"))
    do row.%Set("purchaseOrder", po, $select(po = "": "null", 1: "string"))

    // evidence: facts only, built from the lines above
    set lines = [], facts = {}
    do facts.%Set("baskets", pQuantity, "number")
    do facts.%Set("revenue", row.revenue, "number")
    do facts.%Set("daysToPromise", promiseDay - pAsOfDay, "number")
    do lines.%Push("Order "_..ShortId(pOrder.orderId)_" for "_$select(pOrder.customer '= "": pOrder.customer_" ("_pOrder.customerId_")", 1: pOrder.customerId)_": "
        _..Plural(pQuantity, "basket")_", "_..Usd(row.revenue)_", placed "_pOrder.placed_", promised to ship "_pOrder.promise_".")
    if verdict = "SHIPS_NOW" {
        do lines.%Push("Every part it needs is in usable stock today: "_..StockSentence(pModel, .pResults, pLines)_".")
    } elseif verdict = "SHIPS_WHEN" {
        do facts.%Set("shipsAfterDays", pShipDay - pAsOfDay, "number")
        do lines.%Push("Not everything is in usable stock today. It ships "_$zdate(pShipDay, 3)_" ("_..Plural(pShipDay - pAsOfDay, "day")_" from now), when the last delivery it needs arrives.")
        if supplierId '= "" {
            do lines.%Push("That delivery is "_..Num(fixQuantity)_" units of "_..PartName(pModel, fixPart)_" ("_fixPart_") from "_row.supplier_", purchase order "_..ShortId(po)_".")
        }
    } else {
        do facts.%Set("shortfall", short, "number")
        do facts.%Set("basketsCovered", covers, "number")
        do lines.%Push(..PartName(pModel, limit)_" ("_limit_") covers "_covers_" of the "_pResults(blockedLine, "quantity")_" basket"_$select(pResults(blockedLine, "quantity") = 1: "", 1: "s")
            _" of this line even when every open delivery has arrived. It is short by "_..Num(short)_" units.")
    }
    if pBlocked {
        do lines.%Push("It cannot keep its promise of "_pOrder.promise_$select(promiseDay < pAsOfDay: " (already "_..Plural(pAsOfDay - promiseDay, "day")_" past)", 1: "")_".")
    } elseif shipDay > promiseDay {
        do facts.%Set("daysAfterPromise", late, "number")
        do lines.%Push("That is "_..Plural(late, "day")_" after its promise of "_pOrder.promise_$select(promiseDay < pAsOfDay: " (already past)", 1: "")_".")
    } elseif promiseDay < pAsOfDay {
        do lines.%Push("Its promise of "_pOrder.promise_" is already "_..Plural(pAsOfDay - promiseDay, "day")_" past, but it can ship today.")
    } else {
        do lines.%Push("It ships "_..Plural(promiseDay - shipDay, "day")_" before its promise of "_pOrder.promise_".")
    }
    do lines.%Push("Rule: orders are served by promise date, then order date, then order id. Held lots and lots with under "_pMinDays_" days left on the ship day are not used.")
    // at most MAXEVIDENCE lines: the header, the verdict (one or two lines), the promise and the rule
    do row.%Set("evidence", lines)
    do row.%Set("facts", facts)
    return row
}

/// "PART003 8 units (lot 992db0b1, expires 2027-02-01), ..." for the first parts of the first line
ClassMethod StockSentence(pModel As %DynamicObject, ByRef pResults, pLines As %Integer) As %String [ Private ]
{
    set text = "", count = 0
    for n = 1:1:pLines {
        set part = ""
        for {
            set part = $order(pResults(n, "parts", part), 1, need)
            quit:part=""
            set count = count + 1
            if count > 3 quit
            set text = text_$select(text = "": "", 1: ", ")_..Num(need)_" x "_..PartName(pModel, part)
        }
        quit:(count > 3)
    }
    if count > 3 set text = text_" and more"
    return text
}

/// counts and revenue per verdict, the late ones, the parts that hold most revenue back, and the baskets that ship now per product
ClassMethod Wrap(pModel As %DynamicObject, pMode As %String, pRows As %DynamicArray) As %DynamicObject
{
    kill count, baskets, revenue, blockedPart, shipNow
    set late = 0, lateRevenue = 0, lateShips = 0, lateShipsRevenue = 0, miss = 0, missRevenue = 0, orders = 0
    set iterator = pRows.%GetIterator()
    while iterator.%GetNext(.key, .row) {
        set orders = orders + 1
        set verdict = row.verdict
        set count(verdict) = $get(count(verdict)) + 1, baskets(verdict) = $get(baskets(verdict)) + row.quantity, revenue(verdict) = $get(revenue(verdict)) + row.revenue
        if row.alreadyLate {
            set late = late + 1, lateRevenue = lateRevenue + row.revenue
            if verdict '= "BLOCKED" set lateShips = lateShips + 1, lateShipsRevenue = lateShipsRevenue + row.revenue
        }
        if row.missesPromise set miss = miss + 1, missRevenue = missRevenue + row.revenue
        if verdict = "BLOCKED" {
            set part = row.limitingPart
            set blockedPart(part, "orders") = $get(blockedPart(part, "orders")) + 1
            set blockedPart(part, "revenue") = $get(blockedPart(part, "revenue")) + row.revenue
            if row.shortfall > $get(blockedPart(part, "shortfall")) set blockedPart(part, "shortfall") = row.shortfall
        }
        if verdict = "SHIPS_NOW" {
            set productIterator = row.products.%GetIterator()
            while productIterator.%GetNext(.k, .item) {
                set shipNow(item.product) = $get(shipNow(item.product)) + item.quantity
            }
        }
    }
    set summary = {"asOf": (pModel.asOf), "mode": (pMode), "boundary": (##class(MondayRush.Config).GetBoundary())}
    do summary.%Set("minDays", pModel.minDays, "number")
    do summary.%Set("orders", orders, "number")
    set total = 0, totalBaskets = 0
    set verdicts = {}
    for verdict = "SHIPS_NOW", "SHIPS_WHEN", "BLOCKED" {
        set item = {}
        do item.%Set("orders", +$get(count(verdict)), "number")
        do item.%Set("baskets", +$get(baskets(verdict)), "number")
        do item.%Set("revenue", ##class(MondayRush.Readiness).Money(+$get(revenue(verdict))), "number")
        do verdicts.%Set(verdict, item)
        set total = total + $get(revenue(verdict)), totalBaskets = totalBaskets + $get(baskets(verdict))
    }
    do summary.%Set("baskets", totalBaskets, "number")
    do summary.%Set("revenue", ##class(MondayRush.Readiness).Money(total), "number")
    do summary.%Set("verdicts", verdicts)
    set lateItem = {}
    do lateItem.%Set("orders", late, "number")
    do lateItem.%Set("revenue", ##class(MondayRush.Readiness).Money(lateRevenue), "number")
    set stillShip = {}
    do stillShip.%Set("orders", lateShips, "number")
    do stillShip.%Set("revenue", ##class(MondayRush.Readiness).Money(lateShipsRevenue), "number")
    do lateItem.%Set("stillShip", stillShip)
    do summary.%Set("alreadyLate", lateItem)
    set missItem = {}
    do missItem.%Set("orders", miss, "number")
    do missItem.%Set("revenue", ##class(MondayRush.Readiness).Money(missRevenue), "number")
    do summary.%Set("missPromise", missItem)

    // the parts that hold the most revenue back
    set part = ""
    for {
        set part = $order(blockedPart(part))
        quit:part=""
        set order(-blockedPart(part, "revenue"), part) = ""
    }
    set top = [], size = 0, key = ""
    for {
        set key = $order(order(key))
        quit:key=""
        set part = ""
        for {
            set part = $order(order(key, part))
            quit:part=""
            quit:(size = 5)
            set size = size + 1
            set item = {"part": (part), "name": (..PartName(pModel, part))}
            do item.%Set("orders", blockedPart(part, "orders"), "number")
            do item.%Set("revenue", ##class(MondayRush.Readiness).Money(blockedPart(part, "revenue")), "number")
            do item.%Set("shortfall", blockedPart(part, "shortfall"), "number")
            do top.%Push(item)
        }
    }
    do summary.%Set("topBlockedParts", top)
    set byProduct = {}, product = ""
    for {
        set product = $order(shipNow(product))
        quit:product=""
        do byProduct.%Set(product, shipNow(product), "number")
    }
    do summary.%Set("shipsNowByProduct", byProduct)
    return {"summary": (summary), "rows": (pRows)}
}

/// order id to verdict, in the order the orders are served
ClassMethod VerdictMap(pResult As %DynamicObject) As %DynamicObject
{
    set map = {}, iterator = pResult.rows.%GetIterator()
    while iterator.%GetNext(.key, .row) {
        do map.%Set(row.orderId, row.verdict)
    }
    return map
}

/// the orders whose verdict differs: [{"orderId", "from", "to"}]. Two verdict maps, or "" for no answer
ClassMethod Changed(pBefore As %DynamicObject, pAfter As %DynamicObject) As %DynamicArray
{
    set list = []
    if (pBefore = "") || (pAfter = "") return list
    set iterator = pAfter.%GetIterator()
    while iterator.%GetNext(.id, .now) {
        set was = pBefore.%Get(id)
        if (was '= "") && (was '= now) {
            do list.%Push({"orderId": (id), "from": (was), "to": (now)})
            quit:(list.%Size() '< ..#MAXCHANGES)
        }
    }
    return list
}

/// what GET /orders answers: the summary of every order and the rows that match. Rows come without
/// their evidence (that is GET /orders/{id}). pCode is 200 or 400
ClassMethod Query(pVerdict As %String = "", pProduct As %String = "", pAlreadyLate As %String = "", pSearch As %String = "", pLimit As %String = "", pOffset As %String = "", pSort As %String = "", pMisses As %String = "", pIds As %String = "", pView As %String = "", Output pCode As %Integer, Output pError As %String) As %DynamicObject
{
    set pCode = 200, pError = ""
    set verdict = ""
    if pVerdict '= "" {
        set verdict = $case($zconvert($translate(pVerdict, " _-", ""), "U"), "SHIPSNOW": "SHIPS_NOW", "SHIPSWHEN": "SHIPS_WHEN", "BLOCKED": "BLOCKED", : "")
        if verdict = "" {
            set pCode = 400, pError = "verdict must be SHIPS_NOW, SHIPS_WHEN or BLOCKED"
            return ""
        }
    }
    set late = ""
    if pAlreadyLate '= "" {
        set late = $case($zconvert(pAlreadyLate, "L"), "true": 1, "1": 1, "false": 0, "0": 0, : "")
        if late = "" {
            set pCode = 400, pError = "alreadyLate must be true or false"
            return ""
        }
    }
    set misses = ""
    if pMisses '= "" {
        set misses = $case($zconvert(pMisses, "L"), "true": 1, "1": 1, "false": 0, "0": 0, : "")
        if misses = "" {
            set pCode = 400, pError = "missesPromise must be true or false"
            return ""
        }
    }
    if (pView '= "") && (pView '= "verdicts") {
        set pCode = 400, pError = "view must be verdicts, or left out"
        return ""
    }
    set limit = $select(pLimit = "": 50, 1: pLimit), offset = $select(pOffset = "": 0, 1: pOffset)
    if '(limit ? 1.N) || (limit < 1) || (limit > 500) {
        set pCode = 400, pError = "limit must be a whole number from 1 to 500"
        return ""
    }
    if '(offset ? 1.N) {
        set pCode = 400, pError = "offset must be a whole number, 0 or more"
        return ""
    }
    set sort = $select(pSort = "": "promiseDate", 1: pSort), descending = ($extract(sort) = "-")
    if descending set sort = $extract(sort, 2, *)
    if '$listfind($listbuild("promiseDate", "shipDate", "revenue", "quantity", "verdict", "orderId", "customer"), sort) {
        set pCode = 400, pError = "sort must be promiseDate, shipDate, revenue, quantity, verdict, orderId or customer, with - in front for the other way"
        return ""
    }

    set result = ..Current()
    // the compact form: every order id with its verdict, for a page that wants to see what moved
    if pView = "verdicts" {
        set compact = {"asOf": (result.summary.asOf)}
        do compact.%Set("verdicts", ..VerdictMap(result))
        return compact
    }
    kill wanted
    for i = 1:1:$length(pIds, ",") {
        set one = $zconvert($zstrip($piece(pIds, ",", i), "<>W"), "L")
        if one '= "" set wanted(one) = ""
    }
    set product = $zconvert(pProduct, "L"), search = $zconvert($zstrip(pSearch, "<>W"), "L")
    kill order
    set count = 0, iterator = result.rows.%GetIterator()
    while iterator.%GetNext(.key, .row) {
        continue:((verdict '= "") && (row.verdict '= verdict))
        continue:((late '= "") && (row.alreadyLate '= late))
        continue:((misses '= "") && (row.missesPromise '= misses))
        continue:(($data(wanted) > 1) && '$data(wanted(row.orderId)))
        if product '= "" {
            set hit = 0, items = row.products.%GetIterator()
            while items.%GetNext(.k, .item) {
                if ($zconvert(item.product, "L") = product) || ($zconvert(item.name, "L") [ product) set hit = 1
            }
            continue:'hit
        }
        if search '= "" {
            set hit = ($extract(row.orderId, 1, $length(search)) = search) || ($zconvert(row.customer, "L") [ search)
            set items = row.products.%GetIterator()
            while items.%GetNext(.k, .item) {
                if ($zconvert(item.product, "L") = search) || ($zconvert(item.name, "L") [ search) set hit = 1
            }
            continue:'hit
        }
        set value = $case(sort, "promiseDate": key, "shipDate": $select(row.shipDate = "": "9999-99-99", 1: row.shipDate), "revenue": row.revenue, "quantity": row.quantity,
            "verdict": $case(row.verdict, "SHIPS_NOW": 1, "SHIPS_WHEN": 2, : 3), "orderId": row.orderId, "customer": row.customer)
        // the position keeps the served order for equal values
        set order($select(value = "": " ", 1: value), key) = ""
        set count = count + 1
    }

    set rows = [], skipped = 0, taken = 0
    set value = $select(descending: $order(order(""), -1), 1: $order(order("")))
    while value '= "" {
        set position = $select(descending: $order(order(value, ""), -1), 1: $order(order(value, "")))
        while position '= "" {
            if skipped < offset {
                set skipped = skipped + 1
            } elseif taken < limit {
                set row = {}.%FromJSON(result.rows.%Get(position).%ToJSON())
                do row.%Remove("evidence")
                do row.%Remove("facts")
                do rows.%Push(row)
                set taken = taken + 1
            }
            set position = $select(descending: $order(order(value, position), -1), 1: $order(order(value, position)))
        }
        set value = $select(descending: $order(order(value), -1), 1: $order(order(value)))
    }
    set answer = {"summary": (result.summary)}
    do answer.%Set("matching", count, "number")
    do answer.%Set("limit", +limit, "number")
    do answer.%Set("offset", +offset, "number")
    do answer.%Set("rows", rows)
    return answer
}

/// how many orders ship later in pAfter than in pBefore (two results of the same orders), or are blocked in it
ClassMethod CountLater(pBefore As %DynamicObject, pAfter As %DynamicObject) As %Integer
{
    if (pBefore = "") || (pAfter = "") return 0
    set count = 0
    for i = 0:1:pBefore.rows.%Size() - 1 {
        set was = pBefore.rows.%Get(i), now = pAfter.rows.%Get(i)
        continue:(now.orderId '= was.orderId)
        if (was.verdict '= "BLOCKED") && ((now.verdict = "BLOCKED") || (now.shipDate ] was.shipDate)) set count = count + 1
    }
    return count
}

/// an order by its id or by the first characters of it (at least 6); "" when none or more than one fits
ClassMethod Find(pResult As %DynamicObject, pAsked As %String, Output pMatches As %Integer) As %DynamicObject
{
    set pMatches = 0, found = "", asked = $zconvert($zstrip(pAsked, "<>W"), "L")
    if $length(asked) < 6 return ""
    set iterator = pResult.rows.%GetIterator()
    while iterator.%GetNext(.key, .row) {
        if $extract(row.orderId, 1, $length(asked)) = asked {
            set pMatches = pMatches + 1
            set found = row
            // a whole id is exact even when it starts another one
            if row.orderId = asked set pMatches = 1 quit
        }
    }
    return $select(pMatches = 1: found, 1: "")
}

ClassMethod ShortId(pId As %String) As %String
{
    return $extract(pId, 1, 8)
}

ClassMethod ProductName(pModel As %DynamicObject, pProduct As %String) As %String [ Private ]
{
    return $select(pModel.products.%IsDefined(pProduct): pModel.products.%Get(pProduct).name, 1: pProduct)
}

ClassMethod PartName(pModel As %DynamicObject, pPart As %String) As %String [ Private ]
{
    return $select(pModel.parts.%IsDefined(pPart): pModel.parts.%Get(pPart).name, 1: pPart)
}

ClassMethod Num(pValue As %Numeric) As %String [ Private ]
{
    return $fnumber(pValue, ",", 0)
}

ClassMethod Usd(pValue As %Numeric) As %String [ Private ]
{
    return "$"_$fnumber(pValue, ",", 2)
}

ClassMethod Plural(pCount As %Integer, pOne As %String, pMany As %String = "") As %String [ Private ]
{
    return $fnumber(pCount, ",", 0)_" "_$select(pCount = 1: pOne, pMany '= "": pMany, 1: pOne_"s")
}

}
