/// Monday morning text, plain template
Class MondayRush.Briefing
{

Parameter TOPACTIONS = 5;

ClassMethod Build(pModel As %DynamicObject, pMode As %String, pScope As %String = "live") As %DynamicObject
{
    set report = ##class(MondayRush.Readiness).Report(pModel, pMode)
    set actions = ##class(MondayRush.Actions).Build(pModel, pMode)

    // stock fact, so dismissing an action must not change it
    set unusedValue = 0
    set iterator = actions.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        if action.type = "WRITE_OFF_OR_SELL" set unusedValue = unusedValue + action.moneyAtStake
    }
    set split = ##class(MondayRush.Workflow).Apply(actions, $zdateh(pModel.asOf, 3), pScope)

    set totals = report.totals, effect = report.supplierLatenessEffect, elapsed = report.elapsed
    set share = $select(totals.plannedBaskets = 0: 0, 1: 100 * totals.buildableBaskets / totals.plannedBaskets)
    set headlines = []
    do headlines.%Push("We can pack "_..Number(totals.buildableBaskets)_" of "_..Number(totals.plannedBaskets)
        _" planned baskets ("_$justify(share, 0, 1)_"%); "_..Number(totals.shortfallBaskets)_" are short.")
    set lateness = $select(
        effect.difference > 0: "Late suppliers account for "_..Money(effect.difference)_" of it.",
        effect.difference < 0: "Counting late suppliers lowers it by "_..Money(-effect.difference)_" in this plan.",
        1: "Late suppliers do not change it.")
    do headlines.%Push("Revenue at risk is "_..Money(totals.revenueAtRisk)_" of "_..Money(totals.plannedRevenue)_" planned. "_lateness)
    do headlines.%Push("Stock worth "_..Money(unusedValue)_" at purchase price will expire with no planned basket able to use it.")

    set humidityLine = ""
    if pModel.%IsDefined("humidityAlerts") && (pModel.humidityAlerts.%Size() > 0) {
        set places = "", iterator = pModel.humidityAlerts.%GetIterator()
        while iterator.%GetNext(.key, .alert) {
            set places = places_$select(places = "": "", 1: "; ")_alert.level_" at "_alert.locationId_$select(alert.%Get("humidity") = "": "", 1: " ("_alert.humidity_"%)")
        }
        set stored = 0, iterator = report.parts.%GetIterator()
        while iterator.%GetNext(.key, .part) {
            if part.humidityRisk set stored = stored + 1
        }
        set humidityLine = "Humidity alert: "_places_". "_stored_" parts have stock there; Warehouse lead to check."
    }

    set elapsedLine = ""
    if elapsed.tranches > 0 {
        set elapsedLine = "Elapsed demand: "_..Number(elapsed.plannedBaskets)_" baskets ("_..Money(elapsed.plannedRevenue)
            _") dated before the snapshot; check whether they already shipped. "
            _$select(pModel.includePast: "They are included above.", 1: "They are not in the figures above.")
    }

    set undecided = [], approved = []
    set iterator = split.visible.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        if action.decision.state = "approved" {
            do approved.%Push(action)
        } else {
            do undecided.%Push(action)
        }
    }
    set ordered = ..DecisionOrder(undecided)

    set assumption = $select(pMode = "promised": "assuming suppliers keep their dates", 1: "allowing for each supplier's expected delay")
    set text = "Monday briefing for "_pModel.asOf_", "_assumption_"."_$char(10, 10)
    set iterator = headlines.%GetIterator()
    while iterator.%GetNext(.key, .headline) {
        set text = text_"- "_headline_$char(10)
    }
    if humidityLine '= "" set text = text_$char(10)_humidityLine_$char(10)
    if elapsedLine '= "" set text = text_$char(10)_elapsedLine_$char(10)

    set text = text_$char(10)_"Needs your decision ("_undecided.%Size()_" open):"_$char(10)
    set needs = []
    for i = 0:1:$select(ordered.%Size() < ..#TOPACTIONS: ordered.%Size(), 1: ..#TOPACTIONS) - 1 {
        set action = ordered.%Get(i)
        set text = text_(i + 1)_". [Severity "_action.severity_"] "_action.title_". "_action.suggestedOwner_", by "_action.dueDate_"."_$char(10)
            _"   "_action.why_$char(10)
        do needs.%Push(..Short(action))
    }
    if ordered.%Size() = 0 set text = text_"Nothing is waiting on you."_$char(10)

    set text = text_$char(10)_"Approved, waiting for delivery ("_approved.%Size()_"):"_$char(10)
    set waiting = [], iterator = approved.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        set note = action.decision.note
        set text = text_"- "_action.title_$select(note = "": "", 1: " ("_note_")")_$char(10)
        set item = ..Short(action)
        do item.%Set("note", note)
        do waiting.%Push(item)
    }
    if approved.%Size() = 0 set text = text_"None yet."_$char(10)

    set result = {"asOf": (pModel.asOf), "mode": (pMode)}
    do result.%Set("minDays", pModel.minDays, "number")
    do result.%Set("headlines", headlines)
    do result.%Set("elapsedLine", elapsedLine)
    do result.%Set("humidityLine", humidityLine)
    do result.%Set("needsDecision", needs)
    do result.%Set("undecidedCount", undecided.%Size(), "number")
    do result.%Set("approved", waiting)
    do result.%Set("approvedCount", approved.%Size(), "number")
    do result.%Set("text", text)
    return result
}

// shortages, supplier calls, use-first, write-offs. then severity, money.
// $0 calls do not get a top slot
ClassMethod DecisionOrder(pActions As %DynamicArray) As %DynamicArray
{
    set iterator = pActions.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        continue:((action.type="LATE_SHIPMENT")&&(action.moneyAtStake'>0))
        set group = $case(action.type, "REORDER": 1, "EXPEDITE": 1, "LATE_SHIPMENT": 2, "USE_FIRST": 3, : 4)
        set order(group, action.severity, -action.moneyAtStake, action.id) = key
    }
    set sorted = [], group = ""
    for {
        set group = $order(order(group))
        quit:group=""
        set severity = ""
        for {
            set severity = $order(order(group, severity))
            quit:severity=""
            set money = ""
            for {
                set money = $order(order(group, severity, money))
                quit:money=""
                set id = ""
                for {
                    set id = $order(order(group, severity, money, id), 1, position)
                    quit:id=""
                    do sorted.%Push(pActions.%Get(position))
                }
            }
        }
    }
    return sorted
}

ClassMethod Short(pAction As %DynamicObject) As %DynamicObject [ Private ]
{
    set item = {"id": (pAction.id), "type": (pAction.type), "title": (pAction.title)}
    do item.%Set("severity", pAction.severity, "number")
    return item
}

ClassMethod Number(pValue As %Numeric) As %String [ Private ]
{
    return $fnumber(pValue, ",")
}

ClassMethod Money(pValue As %Numeric) As %String [ Private ]
{
    return "$"_$fnumber(pValue, ",", 2)
}

}
