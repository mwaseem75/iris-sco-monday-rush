/// "What is different from yesterday?" A snapshot of the plan is kept when Sam marks it as reviewed
/// (the last ten, in ^MondayRush). The plan as it stands now is compared with the newest one.
/// Read only apart from our own ^MondayRush: nothing here writes to SCO.
Class MondayRush.Changes
{

/// snapshots kept
Parameter KEEP = 10;

/// the plan as it is now: date, headline numbers, every action with its decision, holds, humidity
ClassMethod Current() As %DynamicObject
{
    set asOf = ##class(MondayRush.Config).GetAsOf(), minDays = ##class(MondayRush.Config).GetMinDays(), mode = ##class(MondayRush.Config).GetMode()
    set model = ##class(MondayRush.PlanData).Load(asOf, minDays)
    set report = ##class(MondayRush.Readiness).Report(model, mode)
    set actions = ##class(MondayRush.Actions).Build(model, mode)
    set split = ##class(MondayRush.Workflow).Apply(actions, $zdateh(asOf, 3))

    set result = {"asOf": (asOf), "mode": (mode)}
    do result.%Set("minDays", minDays, "number")
    do result.%Set("planned", report.totals.plannedBaskets, "number")
    do result.%Set("packable", report.totals.buildableBaskets, "number")
    do result.%Set("revenueAtRisk", report.totals.revenueAtRisk, "number")
    set list = []
    for kind = "visible", "hidden" {
        set iterator = $property(split, kind).%GetIterator()
        while iterator.%GetNext(.key, .action) {
            set item = {"id": (action.id), "title": (action.title), "state": (action.decision.state)}
            do item.%Set("severity", action.severity, "number")
            do item.%Set("moneyAtStake", action.moneyAtStake, "number")
            do list.%Push(item)
        }
    }
    do result.%Set("actions", list)
    set holds = [], iterator = ##class(MondayRush.Holds).List().%GetIterator()
    while iterator.%GetNext(.key, .hold) {
        do holds.%Push(hold.lotId)
    }
    do result.%Set("holds", holds)
    set alerts = [], iterator = model.humidityAlerts.%GetIterator()
    while iterator.%GetNext(.key, .alert) {
        do alerts.%Push({"locationId": (alert.locationId), "level": (alert.level)})
    }
    do result.%Set("humidity", alerts)
    return result
}

/// "Mark as reviewed": keeps the plan as it is now. Returns the snapshot, with when it was taken
ClassMethod Mark() As %DynamicObject
{
    set snapshot = ..Current()
    do snapshot.%Set("savedAt", $translate($zdatetime($ztimestamp, 3, 1), " ", "T")_"Z")
    set number = $increment(^MondayRush("snapshot", "seq"))
    set ^MondayRush("snapshot", number) = snapshot.%ToJSON()
    // only the newest few
    set key = ""
    for {
        set key = $order(^MondayRush("snapshot", key))
        quit:key=""
        if (key ? 1.N) && (key <= (number - ..#KEEP)) kill ^MondayRush("snapshot", key)
    }
    do snapshot.%Set("number", number, "number")
    return snapshot
}

/// how many snapshots are kept
ClassMethod Count() As %Integer
{
    set count = 0, key = ""
    for {
        set key = $order(^MondayRush("snapshot", key))
        quit:key=""
        if key ? 1.N set count = count + 1
    }
    return count
}

/// the newest snapshot, or "" when there is none
ClassMethod Last() As %DynamicObject
{
    set key = $order(^MondayRush("snapshot", ""), -1)
    // the counter node is not a snapshot: only whole numbers are
    while (key '= "") && '(key ? 1.N) {
        set key = $order(^MondayRush("snapshot", key), -1)
    }
    if key = "" return ""
    set snapshot = {}.%FromJSON(^MondayRush("snapshot", key))
    do snapshot.%Set("number", +key, "number")
    return snapshot
}

ClassMethod Clear()
{
    kill ^MondayRush("snapshot")
}

/// the plan now against the newest snapshot
ClassMethod Report() As %DynamicObject
{
    set then = ..Last()
    if then = "" {
        set none = {"hasSnapshot": 0}
        do none.%Set("hasSnapshot", 0, "boolean")
        do none.%Set("message", "Nothing has been marked as reviewed yet, so there is nothing to compare with. Press Mark as reviewed (or POST /monday-rush/reviewed) to keep the plan as it is now.")
        do none.%Set("summary", "No review saved yet.")
        return none
    }
    return ..Compare(then, ..Current())
}

/// pure comparison of two snapshots, so it can be tested without any data
ClassMethod Compare(pThen As %DynamicObject, pNow As %DynamicObject) As %DynamicObject
{
    set result = {}
    do result.%Set("hasSnapshot", 1, "boolean")
    do result.%Set("since", {"savedAt": (pThen.savedAt), "asOf": (pThen.asOf)})
    do result.%Set("asOf", pNow.asOf)
    do result.%Set("dateChanged", (pThen.asOf '= pNow.asOf), "boolean")
    do result.%Set("packable", ..Pair(pThen.packable, pNow.packable))
    do result.%Set("revenueAtRisk", ..Pair(pThen.revenueAtRisk, pNow.revenueAtRisk))

    // actions by id, then each side against the other
    set iterator = pThen.actions.%GetIterator()
    while iterator.%GetNext(.key, .item) {
        set was(item.id) = item
    }
    set newActions = [], decisions = [], iterator = pNow.actions.%GetIterator()
    while iterator.%GetNext(.key, .item) {
        set now(item.id) = ""
        if '$data(was(item.id)) {
            do newActions.%Push(item)
        } elseif was(item.id).state '= item.state {
            set change = {"id": (item.id), "title": (item.title), "was": (was(item.id).state), "now": (item.state)}
            do decisions.%Push(change)
        }
    }
    set gone = [], id = ""
    for {
        set id = $order(was(id))
        quit:id=""
        if '$data(now(id)) do gone.%Push(was(id))
    }
    do result.%Set("newActions", newActions)
    do result.%Set("goneActions", gone)
    do result.%Set("decisionsMade", decisions)
    do result.%Set("holdsAdded", ..Minus(pNow.holds, pThen.holds))
    do result.%Set("holdsReleased", ..Minus(pThen.holds, pNow.holds))
    set thenPlaces = [], nowPlaces = []
    set iterator = pThen.humidity.%GetIterator()
    while iterator.%GetNext(.key, .alert) {
        do thenPlaces.%Push(alert.locationId)
    }
    set iterator = pNow.humidity.%GetIterator()
    while iterator.%GetNext(.key, .alert) {
        do nowPlaces.%Push(alert.locationId)
    }
    do result.%Set("humidityOpened", ..Minus(nowPlaces, thenPlaces))
    do result.%Set("humidityClosed", ..Minus(thenPlaces, nowPlaces))

    set changed = (result.packable.change '= 0) || (result.revenueAtRisk.change '= 0) || result.dateChanged || (newActions.%Size() > 0) || (gone.%Size() > 0) || (decisions.%Size() > 0)
        || (result.holdsAdded.%Size() > 0) || (result.holdsReleased.%Size() > 0) || (result.humidityOpened.%Size() > 0) || (result.humidityClosed.%Size() > 0)
    do result.%Set("changed", changed, "boolean")
    do result.%Set("summary", ..Summary(result))
    return result
}

ClassMethod Pair(pThen As %Numeric, pNow As %Numeric) As %DynamicObject
{
    set pair = {}
    do pair.%Set("then", pThen, "number")
    do pair.%Set("now", pNow, "number")
    do pair.%Set("change", +$justify(pNow - pThen, 0, 2), "number")
    return pair
}

/// the values of pA that are not in pB
ClassMethod Minus(pA As %DynamicArray, pB As %DynamicArray) As %DynamicArray [ Private ]
{
    set iterator = pB.%GetIterator()
    while iterator.%GetNext(.key, .value) {
        set in(value) = ""
    }
    set list = [], iterator = pA.%GetIterator()
    while iterator.%GetNext(.key, .value) {
        if '$data(in(value)) do list.%Push(value)
    }
    return list
}

ClassMethod Signed(pValue As %Numeric, pMoney As %Boolean = 0) As %String
{
    set text = $select(pMoney: "$"_$fnumber($zabs(pValue), ",", 0), 1: $fnumber($zabs(pValue), ","))
    return $select(pValue > 0: "+", pValue < 0: "-", 1: "")_text
}

/// a short plain text, two or three lines, the same one WhatsApp sends
ClassMethod Summary(pResult As %DynamicObject) As %String
{
    set lf = $char(10)
    set text = "Since you marked the plan as reviewed ("_$translate($extract(pResult.since.savedAt, 1, 16), "T", " ")_" UTC, as of "_pResult.since.asOf_"):"_lf
    if 'pResult.changed return text_"nothing has changed."
    set text = text_"packable baskets "_$fnumber(pResult.packable.now, ",")_" ("_..Signed(pResult.packable.change)_"), revenue at risk "
        _..Dollars(pResult.revenueAtRisk.now)_" ("_..Signed(pResult.revenueAtRisk.change, 1)_")"
    if pResult.dateChanged set text = text_", date moved to "_pResult.asOf
    set text = text_"."
    set parts = ""
    do ..Add(.parts, pResult.newActions.%Size(), "new action", "new actions")
    do ..Add(.parts, pResult.goneActions.%Size(), "action gone", "actions gone")
    do ..Add(.parts, pResult.decisionsMade.%Size(), "decision made", "decisions made")
    if pResult.holdsAdded.%Size() || pResult.holdsReleased.%Size() {
        do ..Add(.parts, 1, "holds +"_pResult.holdsAdded.%Size()_" -"_pResult.holdsReleased.%Size(), "")
    }
    if pResult.humidityOpened.%Size() do ..Add(.parts, 1, "humidity alert opened", "")
    if pResult.humidityClosed.%Size() do ..Add(.parts, 1, "humidity alert closed", "")
    if parts '= "" set text = text_lf_parts_"."
    return text
}

ClassMethod Dollars(pValue As %Numeric) As %String [ Private ]
{
    return "$"_$fnumber(pValue, ",", 0)
}

/// adds "2 new actions" to a list, nothing when the count is 0. A one-off phrase has no count in front
ClassMethod Add(ByRef pParts As %String, pCount As %Integer, pOne As %String, pMany As %String) [ Private ]
{
    if pCount = 0 quit
    set item = $select(pMany = "": pOne, 1: pCount_" "_$select(pCount = 1: pOne, 1: pMany))
    set pParts = pParts_$select(pParts = "": "", 1: ", ")_item
}

}
