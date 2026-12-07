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
ClassMethod Decide(pId As %String, pDecision As %String, pNote As %String, pDays As %String, Output pCode As %Integer, Output pError As %String) As %DynamicObject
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
    set synced = ##class(MondayRush.Workflow).Sync(actions, asOfDay)
    set result = {"id": (found.id), "title": (found.title)}
    do result.%Set("decision", ##class(MondayRush.Workflow).DecisionFor(found.id, asOfDay))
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
