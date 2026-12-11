/// The "why" behind each ranked action: one plain sentence, a short list of evidence lines and
/// the numbers they use. Every figure is read from the finished action (its money, its days, its
/// evidence block) or from the model the plan ran on. Nothing is worked out a second time here,
/// so a line cannot disagree with the action it belongs to. Nothing is sent anywhere.
Class MondayRush.Explain
{

/// most lines an action shows, the rule line included
Parameter MAXLINES = 5;

/// adds "explain" to every action in the list
ClassMethod Attach(pModel As %DynamicObject, pActions As %DynamicArray)
{
    set iterator = pActions.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        do action.%Set("explain", ..For(pModel, action))
    }
}

/// {"why": "...", "lines": ["...", ...], "facts": {...}}
ClassMethod For(pModel As %DynamicObject, pAction As %DynamicObject) As %DynamicObject
{
    set facts = {}
    do facts.%Set("moneyAtStake", pAction.moneyAtStake, "number")
    do facts.%Set("daysUntil", pAction.daysUntil, "number")
    set lines = [], held = ..HeldLine(pModel, pAction)
    set method = $case(pAction.type, "EXPEDITE": "Expedite", "REORDER": "Reorder", "USE_FIRST": "UseFirst", "WRITE_OFF_OR_SELL": "WriteOff", "LATE_SHIPMENT": "LateShipment", : "")
    set why = ""
    if method '= "" set why = $classmethod("MondayRush.Explain", "Explain"_method, pModel, pAction, lines, facts)
    if why = "" set why = pAction.why
    // lines that are not essential go first when the list is too long; the rule line stays
    set rule = ..Rule(pModel, pAction)
    set room = ..#MAXLINES - 1 - $select(held '= "": 1, 1: 0)
    set kept = []
    for i = 0:1:lines.%Size() - 1 {
        quit:(i >= room)
        do kept.%Push(lines.%Get(i))
    }
    if held '= "" do kept.%Push(held)
    do kept.%Push(rule)
    set result = {"why": (why), "lines": (kept), "facts": (facts)}
    return result
}

ClassMethod Num(pValue As %Numeric) As %String
{
    return $fnumber(pValue, ",")
}

ClassMethod Usd(pValue As %Numeric) As %String
{
    return "$"_$fnumber(pValue, ",", 2)
}

ClassMethod Plural(pCount As %Integer, pOne As %String, pMany As %String = "") As %String
{
    return pCount_" "_$select(pCount = 1: pOne, pMany '= "": pMany, 1: pOne_"s")
}

ClassMethod ShortId(pId As %String) As %String
{
    return $extract(pId, 1, 8)
}

ClassMethod PartName(pModel As %DynamicObject, pPart As %String) As %String
{
    return $select(pModel.parts.%IsDefined(pPart): pModel.parts.%Get(pPart).name, 1: pPart)
}

/// "Lot 992db0b1, 4,000 units, expires 2026-12-30, 19 days left, under the 21-day minimum, so it counts as unusable"
ClassMethod LotLine(pModel As %DynamicObject, pUid As %String, pUnits As %Numeric, pExpires As %String, pWhatItMeans As %String = "") As %String
{
    set expiresDay = ##class(MondayRush.PlanRules).DayOf(pExpires), asOfDay = $zdateh(pModel.asOf, 3)
    set left = expiresDay - asOfDay, minDays = pModel.minDays
    set text = "Lot "_..ShortId(pUid)_", "_..Num(pUnits)_" units, expires "_$zdate(expiresDay, 3)_", "
    if left < 0 {
        set text = text_..Plural(-left, "day")_" ago, already expired"
    } else {
        set text = text_..Plural(left, "day")_" left"
        if left < minDays set text = text_", under the "_minDays_"-day minimum, so it counts as unusable"
    }
    if pWhatItMeans '= "" set text = text_", "_pWhatItMeans
    return text
}

/// lots of this part on quality hold are not in the plan: say so on the actions they affect
ClassMethod HeldLine(pModel As %DynamicObject, pAction As %DynamicObject) As %String [ Private ]
{
    if 'pModel.%IsDefined("held") || (pModel.held.%Size() = 0) return ""
    set part = pAction.links.%Get("part")
    if part = "" return ""
    set units = 0, count = 0, first = "", iterator = pModel.held.%GetIterator()
    while iterator.%GetNext(.key, .lot) {
        continue:(lot.part '= part)
        set count = count + 1, units = units + lot.quantity
        if first = "" set first = lot.uid
    }
    if count = 0 return ""
    return ..Plural(count, "lot")_" of this part ("_..Num(units)_" units, first "_..ShortId(first)_") "_$select(count = 1: "is", 1: "are")_" on hold and left out of the plan."
}

ClassMethod ExplainExpedite(pModel As %DynamicObject, pAction As %DynamicObject, pLines As %DynamicArray, pFacts As %DynamicObject) As %String
{
    set evidence = pAction.evidence, part = pAction.links.%Get("part"), name = ..PartName(pModel, part)
    do pFacts.%Set("shortfall", evidence.partGap, "number")
    do pFacts.%Set("bestSingleLineSavedRevenue", evidence.bestSingleLineSavedRevenue, "number")
    do pLines.%Push(name_" ("_part_") is short by "_..Num(evidence.partGap)_" units, first on "_evidence.firstShortDate
        _". The first shortage a delivery from tomorrow can still fix is on "_evidence.firstFixableShortDate_".")
    set text = "Moving the best single order to tomorrow protects "_..Usd(evidence.bestSingleLineSavedRevenue)_" of revenue"
    if evidence.%IsDefined("allLinesSavedRevenue") {
        do pFacts.%Set("allLinesSavedRevenue", evidence.allLinesSavedRevenue, "number")
        set text = text_"; moving all of them protects "_..Usd(evidence.allLinesSavedRevenue)
    }
    do pLines.%Push(text_".")
    set size = evidence.lines.%Size()
    for i = 0:1:$select(size < 2: size, 1: 2) - 1 {
        set line = evidence.lines.%Get(i)
        do pLines.%Push("Order "_..ShortId(line.poId)_", "_..Num(line.quantity)_" units from "_line.supplier_" (late "_line.supplierLatePct_"% of the time), planned for "
            _line.plannedArrival_", asked for "_line.requestedDate_": "_line.ask_".")
    }
    if size > 2 do pLines.%Push((size - 2)_" more open "_$select(size - 2 = 1: "order is", 1: "orders are")_" in the plan.")
    return name_" is short on "_evidence.firstFixableShortDate_": pull in or hurry open orders to protect up to "_..Usd(pAction.moneyAtStake)_"."
}

ClassMethod ExplainReorder(pModel As %DynamicObject, pAction As %DynamicObject, pLines As %DynamicArray, pFacts As %DynamicObject) As %String
{
    set evidence = pAction.evidence, part = pAction.links.%Get("part"), name = ..PartName(pModel, part)
    do pFacts.%Set("shortfall", evidence.orderQuantity, "number")
    do pFacts.%Set("neededBeforeArrival", evidence.quantityNeededBeforeEarliestArrival, "number")
    do pLines.%Push("Even if every open order arrives on time, "_name_" ("_part_") is "_..Num(evidence.orderQuantity)_" units short from "_evidence.firstShortDate_".")
    do pFacts.%Set("revenueAtRiskLimitedByThisPart", evidence.revenueAtRiskLimitedByThisPart, "number")
    do pLines.%Push("Baskets held back by this part put "_..Usd(evidence.revenueAtRiskLimitedByThisPart)_" of revenue at risk.")
    if evidence.suppliers.%Size() > 0 {
        set first = evidence.suppliers.%Get(0)
        set text = "The quickest supplier is "_first.name_": "_..Plural(first.medianOrderToDeliveryDays, "day")_" from order to delivery, so a new order arrives "_evidence.earliestRealisticArrival_"."
    } else {
        set text = "No supplier has delivered this part before, so there is no lead time to plan with."
    }
    if evidence.quantityNeededBeforeEarliestArrival > 0 {
        set text = text_" "_..Num(evidence.quantityNeededBeforeEarliestArrival)_" units are needed before that, so a new order cannot cover them."
    }
    do pLines.%Push(text)
    return "Open orders alone leave "_name_" "_..Num(evidence.orderQuantity)_" units short from "_evidence.firstShortDate_": order more."
}

ClassMethod ExplainUseFirst(pModel As %DynamicObject, pAction As %DynamicObject, pLines As %DynamicArray, pFacts As %DynamicObject) As %String
{
    set evidence = pAction.evidence, part = pAction.links.%Get("part"), name = ..PartName(pModel, part)
    do pFacts.%Set("lotQuantity", evidence.lotQuantity, "number")
    do pFacts.%Set("plannedQuantity", evidence.plannedQuantity, "number")
    do pFacts.%Set("plannedValue", evidence.plannedValue, "number")
    do pLines.%Push(..LotLine(pModel, evidence.lotUid, evidence.lotQuantity, evidence.expires)_" ("_name_").")
    do pLines.%Push("The plan takes "_..Num(evidence.plannedQuantity)_" of those units, the first needed on "_evidence.firstPlannedNeed_".")
    do pLines.%Push("Those units are worth "_..Usd(evidence.plannedValue)_" at purchase price ("_..Usd(evidence.unitCost)_" each).")
    do pLines.%Push("Baskets needed after "_evidence.packByDate_" cannot use it: it would have under "_pModel.minDays_" days left.")
    return "Use lot "_..ShortId(evidence.lotUid)_" first: it expires "_$extract(evidence.expires, 1, 10)_" and only baskets needed by "_evidence.packByDate_" can use it."
}

ClassMethod ExplainWriteOff(pModel As %DynamicObject, pAction As %DynamicObject, pLines As %DynamicArray, pFacts As %DynamicObject) As %String
{
    set evidence = pAction.evidence, part = pAction.links.%Get("part"), name = ..PartName(pModel, part)
    do pFacts.%Set("unusedQuantity", evidence.unusedQuantity, "number")
    do pFacts.%Set("value", evidence.value, "number")
    do pLines.%Push(..Num(evidence.unusedQuantity)_" units of "_name_" ("_part_") will expire with no planned basket able to use them, worth "
        _..Usd(evidence.value)_" at purchase price ("_..Usd(evidence.unitCost)_" each).")
    if evidence.alreadyExpiredQuantity > 0 {
        do pFacts.%Set("alreadyExpiredQuantity", evidence.alreadyExpiredQuantity, "number")
        do pLines.%Push(..Num(evidence.alreadyExpiredQuantity)_" more units are already past their date and are not counted above.")
    }
    set size = evidence.lots.%Size()
    for i = 0:1:$select(size < 2: size, 1: 2) - 1 {
        set lot = evidence.lots.%Get(i)
        do pLines.%Push(..LotLine(pModel, lot.lotUid, lot.unusedQuantity, lot.expires)_".")
    }
    if size > 2 do pLines.%Push((size - 2)_" more "_$select(size - 2 = 1: "lot", 1: "lots")_" of this part also go unused.")
    return ..Num(evidence.unusedQuantity)_" "_name_" will expire unused, worth "_..Usd(evidence.value)_": sell or write them off."
}

ClassMethod ExplainLateShipment(pModel As %DynamicObject, pAction As %DynamicObject, pLines As %DynamicArray, pFacts As %DynamicObject) As %String
{
    set evidence = pAction.evidence, supplierId = pAction.links.supplierIds.%Get(0)
    set supplier = pModel.suppliers.%Get(supplierId)
    do pFacts.%Set("shipmentsPastEta", evidence.shipmentsPastEta, "number")
    do pFacts.%Set("oldestDaysOverdue", evidence.oldestDaysOverdue, "number")
    do pFacts.%Set("revenueLostIfNeverArrive", evidence.revenueLostIfNeverArrive, "number")
    do pLines.%Push(..Plural(evidence.shipmentsPastEta, "shipment")_" from "_supplier.name_" ("_supplierId_") "_$select(evidence.shipmentsPastEta = 1: "is", 1: "are")
        _" past the estimated arrival; the oldest is "_..Plural(evidence.oldestDaysOverdue, "day")_" overdue.")
    do pLines.%Push($select(evidence.revenueLostIfNeverArrive > 0:
        "If none of them arrives, revenue at risk rises by "_..Usd(evidence.revenueLostIfNeverArrive)_".",
        1: "The plan loses nothing even if none of them arrives."))
    set parts = "", size = evidence.parts.%Size()
    for i = 0:1:$select(size < 3: size, 1: 3) - 1 {
        set item = evidence.parts.%Get(i)
        set parts = parts_$select(parts = "": "", 1: ", ")_..Num(item.quantity)_" "_..PartName(pModel, item.part)
    }
    do pLines.%Push("They carry "_parts_$select(size > 3: " and "_(size - 3)_" more parts", 1: "")_".")
    if supplier.latePct '= "" do pLines.%Push(supplier.name_" has delivered "_supplier.latePct_"% of its orders late.")
    return evidence.shipmentsPastEta_" shipments from "_supplier.name_" are past their estimated arrival, the oldest "_..Plural(evidence.oldestDaysOverdue, "day")_": call them."
}

/// the rule that put this action on the list, with the numbers it used
ClassMethod Rule(pModel As %DynamicObject, pAction As %DynamicObject) As %String [ Private ]
{
    set band = $case(pAction.type,
        "REORDER": "Listed because open orders alone leave a gap",
        "EXPEDITE": "Listed because moving open deliveries to tomorrow lets more baskets pack",
        "USE_FIRST": "Listed because the lot expires within "_(2 * pModel.minDays)_" days (twice the "_pModel.minDays_"-day minimum) and the plan uses it",
        "WRITE_OFF_OR_SELL": "Listed because no planned basket can use the stock before it expires",
        "LATE_SHIPMENT": "Listed because "_##class(MondayRush.Actions).#PASTETAMINIMUM_" or more shipments are past their estimated arrival",
        : "Listed by the plan")
    set days = pAction.daysUntil
    set when = $select(days < 0: ..Plural(-days, "day")_" overdue", days = 0: "due today", 1: ..Plural(days, "day")_" until it matters")
    return band_". Priority "_pAction.severity_": "_..Usd(pAction.moneyAtStake)_" at stake, "_when_"."
}

}
