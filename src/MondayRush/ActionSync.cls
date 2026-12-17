/// Issue sync on the saved settings. What-if requests never end up here.
Class MondayRush.ActionSync
{

ClassMethod Current(Output pAsOfDay As %Integer) As %DynamicArray
{
    set asOf = ##class(MondayRush.Config).GetAsOf()
    set pAsOfDay = $zdateh(asOf, 3)
    set model = ##class(MondayRush.PlanData).Load(asOf, ##class(MondayRush.Config).GetMinDays())
    return ##class(MondayRush.Actions).Build(model, ##class(MondayRush.Config).GetMode())
}

ClassMethod Now() As %DynamicObject
{
    // lock first, or we could read settings halfway through a change
    lock +^MondayRush("sync", "live"):30
    if '$test throw ##class(%Exception.StatusException).CreateFromStatus($$$ERROR($$$GeneralError, "Another sync is still running"))
    try {
        set actions = ..Current(.asOfDay)
        set result = ##class(MondayRush.Workflow).Sync(actions, asOfDay)
    } catch ex {
        lock -^MondayRush("sync", "live")
        throw ex
    }
    lock -^MondayRush("sync", "live")
    return result
}

/// Sam's decision on a current action, from the page or from WhatsApp. pCode is 200, 400 or 404
ClassMethod Decide(pId As %String, pDecision As %String, pNote As %String, pDays As %String, Output pCode As %Integer, Output pError As %String, pChannel As %String = "page", pNumber As %String = "") As %DynamicObject
{
    set pCode = 200, pError = ""
    set actions = ..Current(.asOfDay)
    set found = "", iterator = actions.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        if action.id = pId set found = action
    }
    if found = "" {
        set pCode = 404, pError = "There is no current action with id '"_pId_"'."
        return ""
    }
    set sc = ##class(MondayRush.Workflow).Record(found.id, pDecision, pNote, pDays, asOfDay)
    if $$$ISERR(sc) {
        set pCode = 400, pError = $system.Status.GetOneErrorText(sc)
        return ""
    }
    set decision = ##class(MondayRush.Workflow).DecisionFor(found.id, asOfDay)
    if pDecision = "reset" {
        do ##class(MondayRush.DecisionLog).MarkUndone(found.id)
    } else {
        do ##class(MondayRush.DecisionLog).Add(found.id, found.title, decision.state, pChannel, pNumber)
    }
    set synced = ##class(MondayRush.Workflow).Sync(actions, asOfDay)
    set result = {"id": (found.id), "title": (found.title)}
    do result.%Set("decision", decision)
    do result.%Set("sync", synced)
    return result
}

/// Takes back a decision: the action waits for Sam again and its issue goes back the way it was, the
/// same way a reset does it. pId "" = the newest decision that is not undone, from any channel.
/// pCode is 200 or 404 (the action is no longer in the plan, nothing changes)
ClassMethod Undo(pId As %String = "", Output pCode As %Integer, Output pError As %String) As %DynamicObject
{
    set pCode = 200, pError = ""
    set number = ##class(MondayRush.DecisionLog).LastLive(pId)
    set entry = $select(number = "": "", 1: ##class(MondayRush.DecisionLog).Get(number))
    set actions = ..Current(.asOfDay)
    // a decision from before the log existed, or one that has dropped out of it, can still be taken back
    if (entry = "") && (pId '= "") {
        set state = ##class(MondayRush.Workflow).DecisionFor(pId, asOfDay).state
        if (state '= "undecided") set entry = {"actionId": (pId), "decision": (state), "channel": ""}
    }
    if entry = "" return {"undone": false, "message": "There is nothing to undo."}
    set found = "", iterator = actions.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        if action.id = entry.actionId set found = action
    }
    if found = "" {
        set pCode = 404, pError = "That action is no longer on the list."
        return ""
    }
    $$$ThrowOnError(##class(MondayRush.Workflow).Record(found.id, "reset", "", "", asOfDay))
    do ##class(MondayRush.DecisionLog).MarkUndone(found.id)
    set synced = ##class(MondayRush.Workflow).Sync(actions, asOfDay)
    set message = "Undone: "_$zconvert(entry.decision, "W")_$select(entry.%IsDefined("number"): " ("_entry.number_")", 1: "")_" "_found.title_" is waiting again."
    set result = {"undone": true, "id": (found.id), "title": (found.title), "was": (entry.decision), "channel": (entry.channel), "message": (message)}
    do result.%Set("issueStatus", ##class(MondayRush.Workflow).IssueStatus(found.id))
    do result.%Set("sync", synced)
    return result
}

// tests set the flag: their fake settings must not rewrite real issues
// or throw away real decisions
ClassMethod AfterChange() As %Status
{
    if $data(^||MondayRushNoSync) return $$$OK
    try {
        do ..Now()
    } catch ex {
        return ex.AsStatus()
    }
    return $$$OK
}

}
