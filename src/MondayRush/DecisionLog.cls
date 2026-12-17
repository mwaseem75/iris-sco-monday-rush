/// What Sam decided and when: the last 200 decisions, newest first when listed. An undone
/// decision stays in the list, marked as undone. Tests use their own pScope.
Class MondayRush.DecisionLog
{

Parameter KEEP = 200;

/// one entry: time, action id, action text, decision, channel (page or phone), undone, list number
ClassMethod Add(pActionId As %String, pText As %String, pDecision As %String, pChannel As %String, pNumber As %String = "", pScope As %String = "live") As %Integer
{
    set at = $translate($zdatetime($ztimestamp, 3), " ", "T")_"Z"
    set number = $increment(^MondayRush("decisionlog", pScope, "seq"))
    set ^MondayRush("decisionlog", pScope, "e", number) = $listbuild(at, pActionId, pText, pDecision, pChannel, 0, pNumber)
    // only the last KEEP stay
    set old = ""
    for {
        set old = $order(^MondayRush("decisionlog", pScope, "e", old))
        quit:old=""
        quit:(old > (number - ..#KEEP))
        kill ^MondayRush("decisionlog", pScope, "e", old)
    }
    return number
}

/// newest first. pLimit 0 = all of them
ClassMethod List(pLimit As %Integer = 0, pScope As %String = "live") As %DynamicArray
{
    set list = [], number = ""
    for {
        set number = $order(^MondayRush("decisionlog", pScope, "e", number), -1, stored)
        quit:number=""
        quit:((pLimit > 0) && (list.%Size() >= pLimit))
        do list.%Push(..Entry(number, stored))
    }
    return list
}

ClassMethod Entry(pNumber As %Integer, pStored As %List = "") As %DynamicObject
{
    set $listbuild(at, id, text, decision, channel, undone, listNumber) = pStored
    set entry = {"time": (at), "actionId": (id), "action": (text), "decision": (decision), "channel": (channel)}
    do entry.%Set("entry", pNumber, "number")
    do entry.%Set("undone", undone, "boolean")
    if listNumber '= "" do entry.%Set("number", listNumber, "number")
    return entry
}

/// the newest entry that is not undone, for one action or for any. "" when there is none
ClassMethod LastLive(pActionId As %String = "", pScope As %String = "live") As %Integer
{
    set number = ""
    for {
        set number = $order(^MondayRush("decisionlog", pScope, "e", number), -1, stored)
        quit:number=""
        if '$list(stored, 6) && ((pActionId = "") || ($list(stored, 2) = pActionId)) return number
    }
    return ""
}

ClassMethod Get(pNumber As %Integer, pScope As %String = "live") As %DynamicObject
{
    if '$data(^MondayRush("decisionlog", pScope, "e", pNumber), stored) return ""
    return ..Entry(pNumber, stored)
}

/// the action is waiting again, so none of its earlier decisions holds any more
ClassMethod MarkUndone(pActionId As %String, pScope As %String = "live")
{
    set number = ""
    for {
        set number = $order(^MondayRush("decisionlog", pScope, "e", number), 1, stored)
        quit:number=""
        if ($list(stored, 2) = pActionId) && '$list(stored, 6) {
            set $list(stored, 6) = 1
            set ^MondayRush("decisionlog", pScope, "e", number) = stored
        }
    }
}

ClassMethod Clear(pScope As %String = "live")
{
    kill ^MondayRush("decisionlog", pScope)
}

}
