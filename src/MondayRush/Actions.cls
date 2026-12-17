/// Ranked to-do list. Any "saves $x" number is a second full run of the plan.
Class MondayRush.Actions
{

// longer lists just get ignored
Parameter MAXLINES = 3;

// below this it is normal noise
Parameter PASTETAMINIMUM = 5;

/// the ranked list for a model. The same model and mode are answered from PlanCache
ClassMethod Build(pModel As %DynamicObject, pMode As %String) As %DynamicArray
{
    set key = ##class(MondayRush.PlanCache).Key(pModel)
    set cached = ##class(MondayRush.PlanCache).Get("actions", pMode, key)
    if cached '= "" return cached
    set actions = ..BuildFresh(pModel, pMode)
    do ##class(MondayRush.PlanCache).Put("actions", pMode, key, actions.%ToJSON())
    return actions
}

ClassMethod BuildFresh(pModel As %DynamicObject, pMode As %String) As %DynamicArray
{
    do ##class(MondayRush.Engine).Prepare(pModel, pMode, .supply, .info)
    do ##class(MondayRush.Engine).Run(pModel, .supply, , .plan)
    do ##class(MondayRush.Engine).RunAlone(pModel, .supply, .alone)
    // reorder is judged as if open orders keep their dates
    do ##class(MondayRush.Engine).Prepare(pModel, "promised", .promisedSupply, .promisedInfo)
    do ##class(MondayRush.Engine).Run(pModel, .promisedSupply, , .promisedPlan)
    do ##class(MondayRush.Engine).RunAlone(pModel, .promisedSupply, .alonePromised)

    set actions = []
    do ..AddExpedite(pModel, .supply, .info, .plan, .alone, actions)
    do ..AddReorder(pModel, .promisedPlan, .alonePromised, actions)
    do ..AddUseFirst(pModel, .plan, actions)
    do ..AddWriteOff(pModel, .alone, actions)
    do ..AddPastEta(pModel, .supply, .plan, actions)
    // the same numbers, in words, for the page, the print sheet and WhatsApp
    do ##class(MondayRush.Explain).Attach(pModel, actions)
    return ..Rank(actions)
}

// try every open line, the useful ones are often not the soonest.
// only gains are listed
ClassMethod AddExpedite(pModel As %DynamicObject, ByRef pSupply, ByRef pInfo, ByRef pPlan, ByRef pAlone, pActions As %DynamicArray) [ Private ]
{
    set asOfDay = $zdateh(pModel.asOf, 3), soonest = asOfDay + 1
    set part = ""
    for {
        set part = $order(pAlone(part))
        quit:part=""
        continue:(pAlone(part, "gap")'>0)
        set firstShort = pAlone(part, "firstShort")
        // nothing arriving from tomorrow on can help a need dated before then
        set fixable = $order(pAlone(part, "short", soonest - 1))
        continue:(fixable="")

        // a line can be split over several shipments; expediting it moves all of them
        kill lineKeys, later
        set day = ""
        for {
            set day = $order(pSupply("in", part, day))
            quit:day=""
            set key = ""
            for {
                set key = $order(pSupply("in", part, day, key), 1, quantity)
                quit:key=""
                set lineId = $list(pInfo(key), 1)
                set lineKeys(lineId, key) = $listbuild(day, quantity)
                // only a delivery due after tomorrow can be pulled in
                if (day > soonest) && ('$data(later(lineId)) || (day < later(lineId))) set later(lineId) = day
            }
        }

        kill helpful
        set lineId = ""
        for {
            set lineId = $order(later(lineId), 1, day)
            quit:lineId=""
            kill moves
            set key = ""
            for {
                set key = $order(lineKeys(lineId, key))
                quit:key=""
                set moves(key) = soonest
            }
            set saved = ..Saved(pModel, .pSupply, .moves, .pPlan, .baskets)
            if saved > 0 set helpful(-saved, day, lineId) = ""
        }

        kill chosen
        set count = 0, score = ""
        for {
            set score = $order(helpful(score))
            quit:score=""
            set day = ""
            for {
                set day = $order(helpful(score, day))
                quit:day=""
                set lineId = ""
                for {
                    set lineId = $order(helpful(score, day, lineId))
                    quit:lineId=""
                    if count < ..#MAXLINES set count = count + 1, chosen(count) = lineId
                }
            }
        }
        continue:(count=0)

        set lines = [], best = 0, links = ..Links(), shipNow = 0, pullIn = 0
        do links.%Set("part", part)
        kill all
        for i = 1:1:count {
            set lineId = chosen(i)
            kill moves
            set key = "", quantity = 0, firstKey = "", moving = 0, waitingToShip = 0
            for {
                set key = $order(lineKeys(lineId, key), 1, value)
                quit:key=""
                if firstKey = "" set firstKey = key
                set moves(key) = soonest, all(key) = soonest
                set quantity = quantity + $list(value, 2)
                if $list(pInfo(key), 4) = "" {
                    set waitingToShip = 1
                } else {
                    set moving = 1
                    do ..AddOnce(links.shipmentIds, $list(pInfo(key), 4))
                }
            }
            set saved = ..Saved(pModel, .pSupply, .moves, .pPlan, .baskets)
            if saved > best set best = saved

            set $listbuild(skip, poId, supplierId, shipmentId, dueDay) = pInfo(firstKey)
            set supplier = pModel.suppliers.%Get(supplierId)
            set order = pModel.poLines.%Get(..LineIndex(pModel, lineId))
            set line = {"poId": (poId), "poLineId": (lineId), "supplierId": (supplierId), "supplier": (supplier.name)}
            do line.%Set("quantity", quantity, "number")
            do line.%Set("requestedDate", order.requested)
            if shipmentId = "" {
                do line.%Set("eta", "", "null")
            } else {
                do line.%Set("eta", $zdate(dueDay, 3))
            }
            do line.%Set("plannedArrival", $zdate($list(lineKeys(lineId, firstKey), 1), 3))
            do line.%Set("supplierLatePct", supplier.latePct, "number")
            do line.%Set("savedRevenue", saved, "number")
            // greedy can win money but lose a basket, only show gains
            if baskets > 0 do line.%Set("savedBaskets", baskets, "number")
            // unshipped goods cannot be pulled in, they have to be sent
            do line.%Set("ask", $select(
                moving && waitingToShip: "pull in the shipment on the road and ask the supplier to ship the rest now",
                waitingToShip: "ask the supplier to ship now",
                1: "pull in"))
            if waitingToShip set shipNow = shipNow + 1
            if moving set pullIn = pullIn + 1
            do lines.%Push(line)
            do ..AddOnce(links.poIds, poId)
            do ..AddOnce(links.supplierIds, supplierId)
        }
        set combined = ..Saved(pModel, .pSupply, .all, .pPlan, .combinedBaskets)
        set stake = $select(combined > best: combined, 1: best)
        set name = pModel.parts.%Get(part).name

        set evidence = {"lines": (lines), "firstShortDate": ($zdate(firstShort, 3)), "firstFixableShortDate": ($zdate(fixable, 3))}
        do evidence.%Set("partGap", pAlone(part, "gap"), "number")
        do evidence.%Set("bestSingleLineSavedRevenue", best, "number")
        if combined > 0 {
            do evidence.%Set("allLinesSavedRevenue", combined, "number")
            if combinedBaskets > 0 do evidence.%Set("allLinesSavedBaskets", combinedBaskets, "number")
        }

        set asks = ""
        if shipNow > 0 set asks = "ask the supplier to ship now ("_shipNow_" unshipped line"_$select(shipNow = 1: "", 1: "s")_")"
        if pullIn > 0 set asks = asks_$select(asks = "": "", 1: " and ")_"pull in "_pullIn_" line"_$select(pullIn = 1: "", 1: "s")_" already on the road"
        set why = name_" is short on "_$zdate(fixable, 3)_": "_asks_" to protect up to $"_$fnumber(stake, ",", 2)_" of revenue by "_$zdate(soonest, 3)
            _$select((count > 1) && (combined < best): "; doing them all wins less than the best one alone.", 1: ".")

        do ..Add(pActions, "EXPEDITE", part, stake, fixable - asOfDay, "Expedite "_name_" ("_part_")", why,
            evidence, "Buyer", fixable, links, fixable,
            "The delivery has to land by "_$zdate(fixable, 3)_", the first shortage it can still fix.")
    }
}

ClassMethod AddReorder(pModel As %DynamicObject, ByRef pPlan, ByRef pAlone, pActions As %DynamicArray) [ Private ]
{
    set asOfDay = $zdateh(pModel.asOf, 3)
    set part = ""
    for {
        set part = $order(pAlone(part))
        quit:part=""
        set gap = pAlone(part, "gap")
        continue:(gap'>0)

        // quickest supplier first, then most punctual
        kill ranked
        set known = pModel.partSuppliers.%Get(part)
        if $isobject(known) {
            set iterator = known.%GetIterator()
            while iterator.%GetNext(.key, .id) {
                set supplier = pModel.suppliers.%Get(id)
                continue:(supplier.leadDays="")
                set ranked(supplier.leadDays, supplier.latePct, id) = ""
            }
        }
        set suppliers = [], links = ..Links(), transit = "", days = ""
        do links.%Set("part", part)
        for {
            set days = $order(ranked(days))
            quit:days=""
            set latePct = ""
            for {
                set latePct = $order(ranked(days, latePct))
                quit:latePct=""
                set id = ""
                for {
                    set id = $order(ranked(days, latePct, id))
                    quit:id=""
                    if transit = "" set transit = days
                    set supplier = pModel.suppliers.%Get(id)
                    set item = {"supplierId": (id), "name": (supplier.name)}
                    do item.%Set("medianOrderToDeliveryDays", days, "number")
                    do item.%Set("latePct", supplier.latePct, "number")
                    do item.%Set("earliestArrival", $zdate(asOfDay + days, 3))
                    do suppliers.%Push(item)
                    do links.supplierIds.%Push(id)
                }
            }
        }
        set arrival = $select(transit = "": "", 1: asOfDay + transit)

        // ordering cannot help anything needed before it lands
        set tooLate = 0, day = ""
        for {
            set day = $order(pAlone(part, "short", day), 1, missing)
            quit:day=""
            if (arrival = "") || (day < arrival) set tooLate = tooLate + missing
        }
        set stake = 0
        for n = 1:1:pPlan("rows") {
            set $listbuild(rowId, product, needDay, planned, built, limit) = pPlan("row", n)
            if limit = part set stake = stake + ((planned - built) * pModel.products.%Get(product).unitPrice)
        }
        set stake = ##class(MondayRush.Readiness).Money(stake)

        set firstShort = pAlone(part, "firstShort")
        // order early enough to land by the first shortage, or today if that has passed
        set due = $select(transit = "": asOfDay, 1: firstShort - transit)
        if due < asOfDay set due = asOfDay

        set name = pModel.parts.%Get(part).name
        set evidence = {"firstShortDate": ($zdate(firstShort, 3)), "suppliers": (suppliers),
            "leadTimeBasis": "Earliest arrival is asOf plus the shortest median time from order placed to delivery among suppliers that have delivered this part."}
        do evidence.%Set("orderQuantity", gap, "number")
        do evidence.%Set("quantityNeededBeforeEarliestArrival", tooLate, "number")
        do evidence.%Set("revenueAtRiskLimitedByThisPart", stake, "number")
        if arrival = "" {
            do evidence.%Set("earliestRealisticArrival", "", "null")
        } else {
            do evidence.%Set("earliestRealisticArrival", $zdate(arrival, 3))
        }
        set timing = $select(
            tooLate = 0: "",
            tooLate < gap: ", and "_$fnumber(tooLate, ",")_" of that is needed before a new order could arrive",
            1: ", all of it needed before a new order could arrive, so first check whether those baskets can still ship late")
        set why = "Even if every open order arrives on time, "_name_" is still "_$fnumber(gap, ",")_" short from "_$zdate(firstShort, 3)_timing_"."
        // no supplier with a lead time means no honest date
        set decideDay = "", decideText = ""
        if transit '= "" {
            set decideDay = due
            set decideText = $select(
                firstShort - transit < asOfDay: "Order today. The first shortage on "_$zdate(firstShort, 3)_" is closer than the shortest lead time of "_transit_" days.",
                firstShort - transit = asOfDay: "Order today to land by the first shortage on "_$zdate(firstShort, 3)_" (shortest lead time "_transit_" days).",
                1: "Order by "_$zdate(due, 3)_" to land by the first shortage on "_$zdate(firstShort, 3)_" (shortest lead time "_transit_" days).")
        }
        do ..Add(pActions, "REORDER", part, stake, firstShort - asOfDay, "Reorder "_$fnumber(gap, ",")_" "_name_" ("_part_")", why,
            evidence, "Buyer", due, links, decideDay, decideText)
    }
}

ClassMethod AddUseFirst(pModel As %DynamicObject, ByRef pPlan, pActions As %DynamicArray) [ Private ]
{
    set asOfDay = $zdateh(pModel.asOf, 3), minDays = pModel.minDays
    set iterator = pModel.lots.%GetIterator()
    while iterator.%GetNext(.key, .lot) {
        continue:('$data(pPlan("lot", lot.uid), used))
        // window is 2 x minDays from asOf
        continue:('##class(MondayRush.PlanRules).IsBefore(lot.expires, asOfDay + (2 * minDays)))
        set $listbuild(quantity, firstNeed) = used
        set part = lot.part, info = pModel.parts.%Get(part)
        set packBy = ##class(MondayRush.PlanRules).PackByDay(lot.expires, minDays)
        set value = ##class(MondayRush.Readiness).Money(quantity * info.unitCost)

        set evidence = {"lotUid": (lot.uid), "expires": ($translate(lot.expires, " ", "T")_"Z"),
            "packByDate": ($zdate(packBy, 3)), "firstPlannedNeed": ($zdate(firstNeed, 3))}
        do evidence.%Set("lotQuantity", lot.quantity, "number")
        do evidence.%Set("plannedQuantity", quantity, "number")
        do evidence.%Set("unitCost", +$justify(info.unitCost, 0, 4), "number")
        do evidence.%Set("plannedValue", value, "number")
        set links = ..Links()
        do links.%Set("part", part)
        do links.lotUids.%Push(lot.uid)

        set why = "The plan uses "_$fnumber(quantity, ",")_" of this lot, which expires on "_$extract(lot.expires, 1, 10)
            _" and can only serve baskets needed by "_$zdate(packBy, 3)
            _$select(packBy < asOfDay: ", a date already past, so pack it now or confirm those baskets still ship", 1: "")_"."
        set decideDay = $select(packBy < asOfDay: asOfDay, 1: packBy)
        do ..Add(pActions, "USE_FIRST", lot.uid, value, packBy - asOfDay, "Use "_info.name_" lot expiring "_$extract(lot.expires, 1, 10)_" first",
            why, evidence, "Warehouse lead", decideDay, links, decideDay, ..LastUsableText(packBy, asOfDay, lot.expires, minDays))
    }
}

ClassMethod AddWriteOff(pModel As %DynamicObject, ByRef pAlone, pActions As %DynamicArray) [ Private ]
{
    set asOfDay = $zdateh(pModel.asOf, 3)
    set iterator = pModel.lots.%GetIterator()
    while iterator.%GetNext(.key, .lot) {
        if ##class(MondayRush.PlanRules).IsBefore(lot.expires, asOfDay) {
            set expired(lot.part) = $get(expired(lot.part)) + lot.quantity
        }
    }
    set part = ""
    for {
        set part = $order(pAlone(part))
        quit:part=""
        set quantity = ##class(MondayRush.Readiness).ExpireUnused(.pAlone, part, pModel.minDays, .unused)
        continue:(quantity'>0)
        set info = pModel.parts.%Get(part)
        set value = ##class(MondayRush.Readiness).Money(quantity * info.unitCost)

        set lots = [], links = ..Links(), first = "", expires = ""
        do links.%Set("part", part)
        for {
            set expires = $order(unused(expires))
            quit:expires=""
            if first = "" set first = ##class(MondayRush.PlanRules).DayOf(expires)
            set uid = ""
            for {
                set uid = $order(unused(expires, uid), 1, left)
                quit:uid=""
                set item = {"lotUid": (uid), "expires": ($translate(expires, " ", "T")_"Z")}
                do item.%Set("unusedQuantity", left, "number")
                do lots.%Push(item)
                do links.lotUids.%Push(uid)
            }
        }
        set evidence = {"lots": (lots), "firstExpiryDate": ($zdate(first, 3))}
        do evidence.%Set("unusedQuantity", quantity, "number")
        do evidence.%Set("unitCost", +$justify(info.unitCost, 0, 4), "number")
        do evidence.%Set("value", value, "number")
        // not part of the quantity above: this stock is already past its date
        do evidence.%Set("alreadyExpiredQuantity", +$get(expired(part)), "number")

        set why = $fnumber(quantity, ",")_" "_info.name_", worth $"_$fnumber(value, ",", 2)
            _" at average purchase price, will expire with no basket in the plan able to use it, starting "_$zdate(first, 3)_"."
        do ..Add(pActions, "WRITE_OFF_OR_SELL", part, value, first - asOfDay, "Sell off or write off surplus "_info.name_" ("_part_")",
            why, evidence, "Sales", first, links)
    }
}

// stake = extra revenue at risk if the overdue shipments never turn up.
// pOverdue(supplier) = $lb(count, stake), also for those below the action minimum
ClassMethod AddPastEta(pModel As %DynamicObject, ByRef pSupply, ByRef pPlan, pActions As %DynamicArray, Output pOverdue)
{
    kill pOverdue
    set asOfDay = $zdateh(pModel.asOf, 3)
    set iterator = pModel.poLines.%GetIterator()
    while iterator.%GetNext(.key, .line) {
        set shipments = line.shipments.%GetIterator()
        while shipments.%GetNext(.index, .shipment) {
            continue:(shipment.actual'="")
            set etaDay = ##class(MondayRush.PlanRules).DayOf(shipment.eta)
            set requestedDay = ##class(MondayRush.PlanRules).DayOf(shipment.requested)
            set group = $select(etaDay < asOfDay: "overdue", etaDay > requestedDay: "later", 1: "")
            continue:(group="")
            set found(line.supplier, group, shipment.id) = $listbuild(etaDay, requestedDay)
            set found(line.supplier, group, shipment.id, line.part) = $get(found(line.supplier, group, shipment.id, line.part)) + shipment.quantity
            if group = "overdue" {
                set found(line.supplier, "key", line.part, line.lineId_"|"_shipment.id) = ""
                set found(line.supplier, "po", line.poId) = ""
            }
        }
    }

    set supplierId = ""
    for {
        set supplierId = $order(found(supplierId))
        quit:supplierId=""
        kill totals
        set links = ..Links(), count = 0, oldest = 0, shipments = [], later = [], id = ""
        do links.supplierIds.%Push(supplierId)
        for {
            set id = $order(found(supplierId, "overdue", id), 1, dates)
            quit:id=""
            set item = ..ShipmentDetail(id, dates, asOfDay)
            set parts = [], part = ""
            for {
                set part = $order(found(supplierId, "overdue", id, part), 1, quantity)
                quit:part=""
                set entry = {"part": (part)}
                do entry.%Set("quantity", quantity, "number")
                do parts.%Push(entry)
                set totals(part) = $get(totals(part)) + quantity
            }
            do item.%Set("parts", parts)
            do shipments.%Push(item)
            do links.shipmentIds.%Push(id)
            set count = count + 1
            if item.daysOverdue > oldest set oldest = item.daysOverdue
        }
        continue:(count=0)

        set id = ""
        for {
            set id = $order(found(supplierId, "later", id), 1, dates)
            quit:id=""
            do later.%Push(..ShipmentDetail(id, dates, asOfDay))
        }
        set po = ""
        for {
            set po = $order(found(supplierId, "po", po))
            quit:po=""
            do links.poIds.%Push(po)
        }

        // same plan minus those deliveries
        kill without
        merge without = pSupply
        set partList = [], part = ""
        for {
            set part = $order(totals(part), 1, quantity)
            quit:part=""
            set entry = {"part": (part), "name": (pModel.parts.%Get(part).name)}
            do entry.%Set("quantity", quantity, "number")
            do partList.%Push(entry)
            set day = ""
            for {
                set day = $order(without("in", part, day))
                quit:day=""
                set key = ""
                for {
                    set key = $order(found(supplierId, "key", part, key))
                    quit:key=""
                    kill without("in", part, day, key)
                }
            }
        }
        do ##class(MondayRush.Engine).Run(pModel, .without, , .changed)
        set lost = ##class(MondayRush.Readiness).Money(changed("risk") - pPlan("risk"))
        // greedy can do better without them. not a reason to chase
        if lost < 0 set lost = 0
        set pOverdue(supplierId) = $listbuild(count, lost)
        continue:(count<..#PASTETAMINIMUM)

        set supplier = pModel.suppliers.%Get(supplierId)
        set evidence = {"shipments": (shipments), "parts": (partList), "otherShipmentsDueAfterRequested": (later)}
        do evidence.%Set("shipmentsPastEta", count, "number")
        do evidence.%Set("oldestDaysOverdue", oldest, "number")
        do evidence.%Set("revenueLostIfNeverArrive", lost, "number")

        set why = "The oldest is "_oldest_" days overdue. "_$select(
            lost > 0: "If none of them ever arrives, revenue at risk rises by $"_$fnumber(lost, ",", 2)_".",
            1: "The plan loses nothing even if none of them arrives.")
        set lead = supplier.%Get("lead")
        if lead '= "" set why = why_" "_lead.explanation
        do ..Add(pActions, "LATE_SHIPMENT", supplierId, lost, -oldest,
            count_" shipments from "_supplier.name_" are past their ETA, call them", why, evidence, "Buyer", asOfDay, links)
    }
}

ClassMethod ShipmentDetail(pId As %String, pDates As %List, pAsOfDay As %Integer) As %DynamicObject [ Private ]
{
    set $listbuild(etaDay, requestedDay) = pDates
    set item = {"shipmentId": (pId), "eta": ($zdate(etaDay, 3)), "requestedDate": ($zdate(requestedDay, 3))}
    if etaDay < pAsOfDay do item.%Set("daysOverdue", pAsOfDay - etaDay, "number")
    if etaDay > requestedDay do item.%Set("daysAfterRequested", etaDay - requestedDay, "number")
    return item
}

ClassMethod BasketList(pModel As %DynamicObject, ByRef pProducts) As %DynamicArray [ Private ]
{
    set list = [], product = ""
    for {
        set product = $order(pProducts(product))
        quit:product=""
        do list.%Push({"productId": (product), "name": (pModel.products.%Get(product).name)})
    }
    return list
}

// rerun with moves applied. a worse result counts as zero saving
ClassMethod Saved(pModel As %DynamicObject, ByRef pSupply, ByRef pMoves, ByRef pPlan, Output pBaskets As %Integer) As %Numeric [ Private ]
{
    do ##class(MondayRush.Engine).Run(pModel, .pSupply, .pMoves, .changed)
    set saved = ##class(MondayRush.Readiness).Money(pPlan("risk") - changed("risk"))
    set pBaskets = changed("built") - pPlan("built")
    if saved <= 0 {
        set pBaskets = 0
        return 0
    }
    return saved
}

ClassMethod LineIndex(pModel As %DynamicObject, pLineId As %String) As %Integer [ Private ]
{
    set iterator = pModel.poLines.%GetIterator()
    while iterator.%GetNext(.key, .line) {
        if line.lineId = pLineId return key
    }
    return ""
}

ClassMethod Links() As %DynamicObject [ Private ]
{
    return {"part": null, "poIds": [], "supplierIds": [], "shipmentIds": [], "lotUids": []}
}

ClassMethod AddOnce(pList As %DynamicArray, pValue As %String) [ Private ]
{
    set iterator = pList.%GetIterator()
    while iterator.%GetNext(.key, .value) {
        return:value=pValue
    }
    do pList.%Push(pValue)
}

// id = type + subject, so it is stable between runs
ClassMethod Add(pActions As %DynamicArray, pType As %String, pKey As %String, pMoney As %Numeric, pDays As %Integer, pTitle As %String, pWhy As %String, pEvidence As %DynamicObject, pOwner As %String, pDueDay As %Integer, pLinks As %DynamicObject, pDecideDay As %Integer = "", pDecideText As %String = "") [ Private ]
{
    set action = {"id": (pType_"-"_pKey), "type": (pType)}
    do action.%Set("severity", ##class(MondayRush.PlanRules).Severity(pMoney, pDays, pType), "number")
    do action.%Set("moneyAtStake", pMoney, "number")
    do action.%Set("daysUntil", pDays, "number")
    do action.%Set("title", pTitle)
    do action.%Set("why", pWhy)
    do action.%Set("evidence", pEvidence)
    do action.%Set("suggestedOwner", pOwner)
    do action.%Set("dueDate", $zdate(pDueDay, 3))
    // the last day to decide, from the plan's own dates; empty when there is no honest date
    if pDecideDay = "" {
        do action.%Set("decideBy", "", "null")
        do action.%Set("decideByText", "", "null")
    } else {
        do action.%Set("decideBy", $zdate(pDecideDay, 3))
        do action.%Set("decideByText", pDecideText)
    }
    do action.%Set("links", pLinks)
    do pActions.%Push(action)
}

// severity, money, id. write-offs wait until the last REORDER/EXPEDITE
// is out, they must never sit above a shortage
ClassMethod Rank(pActions As %DynamicArray) As %DynamicArray
{
    set iterator = pActions.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        set order(action.severity, -action.moneyAtStake, action.id) = key
        if ..IsShortage(action.type) set shortages = $get(shortages) + 1
    }
    set sorted = [], held = [], waiting = +$get(shortages), severity = ""
    for {
        set severity = $order(order(severity))
        quit:severity=""
        set money = ""
        for {
            set money = $order(order(severity, money))
            quit:money=""
            set id = ""
            for {
                set id = $order(order(severity, money, id), 1, position)
                quit:id=""
                set action = pActions.%Get(position)
                if (action.type = "WRITE_OFF_OR_SELL") && (waiting > 0) {
                    do held.%Push(action)
                    continue
                }
                do sorted.%Push(action)
                if ..IsShortage(action.type) {
                    set waiting = waiting - 1
                    if waiting = 0 {
                        set each = held.%GetIterator()
                        while each.%GetNext(.index, .writeOff) {
                            do sorted.%Push(writeOff)
                        }
                    }
                }
            }
        }
    }
    set iterator = sorted.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        do action.%Set("rank", key + 1, "number")
    }
    return sorted
}

/// pLastDay = the expiry date minus the minimum days (and the boundary), "today" when that has passed
ClassMethod LastUsableText(pLastDay As %Integer, pAsOfDay As %Integer, pExpires As %String, pMinDays As %Integer) As %String [ Private ]
{
    set expiry = $zdate(##class(MondayRush.PlanRules).DayOf(pExpires), 3)
    if pLastDay < pAsOfDay return "Today. The last usable day, "_$zdate(pLastDay, 3)_" (expiry "_expiry_" minus "_pMinDays_" days), has passed."
    return "Last usable day is "_$zdate(pLastDay, 3)_" (expiry "_expiry_" minus "_pMinDays_" days)."
}

ClassMethod IsShortage(pType As %String) As %Boolean
{
    return (pType = "REORDER") || (pType = "EXPEDITE")
}


}
