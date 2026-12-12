/// What has to be redone after a settings change, and when it is finished.
/// A new date or boundary means rebuilding two cubes, polling the weather, syncing the issues
/// and working out the plan again. That is several seconds, more than a web gateway should be
/// kept waiting, so the settings call only saves the values and asks for a refresh. One
/// background job does the work. Until it has finished every other request waits for it
/// (Api.OnPreDispatch), so nothing is ever answered from half of the old numbers and half of the new.
Class MondayRush.Refresh
{

/// how long a request waits for a refresh before it answers 503, in seconds
Parameter WAITSECONDS = 40;

/// a settings change asks for a refresh. pMoved is true when the date moved, which restarts the weather replay.
/// Tests (^||MondayRushNoSync) get the work done inline, in their own process
ClassMethod Request(pMoved As %Boolean = 0)
{
    if pMoved set ^MondayRush("refresh", "moved") = 1
    set revision = $increment(^MondayRush("refresh", "want"))
    if $data(^||MondayRushNoSync) {
        do ..Run()
        quit
    }
    do ..Start()
}

ClassMethod Start()
{
    job ##class(MondayRush.Refresh).Run()
}

/// the worker. Whoever holds the lock does every pending request, one pass per wanted revision,
/// then warms the slower caches. A second copy finds the lock taken and leaves
ClassMethod Run()
{
    lock +^MondayRush("refresh", "lock"):0
    if '$test quit
    try {
        for {
            set target = +$get(^MondayRush("refresh", "want"))
            quit:(target <= +$get(^MondayRush("refresh", "done")))
            set moved = +$get(^MondayRush("refresh", "moved"))
            kill ^MondayRush("refresh", "moved")
            set started = $zhorolog
            set sc = ..Steps(moved)
            if $$$ISERR(sc) {
                set ^MondayRush("refresh", "error") = $system.Status.GetErrorText(sc)
            } else {
                kill ^MondayRush("refresh", "error")
            }
            set ^MondayRush("refresh", "seconds") = +$justify($zhorolog - started, 0, 2)
            // done last: this is the moment reads stop waiting
            set ^MondayRush("refresh", "done") = target
        }
        if '$data(^||MondayRushNoSync) do ..WarmSlack()
    } catch ex {
        set ^MondayRush("refresh", "error") = $system.Status.GetErrorText(ex.AsStatus())
        // do not leave readers waiting on a pass that cannot finish
        set ^MondayRush("refresh", "done") = +$get(^MondayRush("refresh", "want"))
    }
    lock -^MondayRush("refresh", "lock")
}

/// one pass: cubes, weather, issues, then the plan itself so the first read is a lookup
ClassMethod Steps(pMoved As %Boolean) As %Status
{
    try {
        set sc = ##class(MondayRush.Cubes).EnsureCurrent()
        // replay time hangs off asOf
        if $$$ISOK(sc) && pMoved && '$data(^||MondayRushNoSync) && (##class(MondayRush.Weather).BaseMode() = "replay") {
            set sc = ##class(MondayRush.Weather).Poll()
        }
        if $$$ISOK(sc) set sc = ##class(MondayRush.ActionSync).AfterChange()
        if $$$ISOK(sc) do ..WarmPlan()
    } catch ex {
        set sc = ex.AsStatus()
    }
    return sc
}

/// the readiness report, the action list and the store order desk for the saved settings, into PlanCache
ClassMethod WarmPlan()
{
    set model = ##class(MondayRush.PlanData).Load(##class(MondayRush.Config).GetAsOf(), ##class(MondayRush.Config).GetMinDays())
    set mode = ##class(MondayRush.Config).GetMode()
    do ##class(MondayRush.Readiness).Report(model, mode)
    do ##class(MondayRush.Actions).Build(model, mode)
    do ##class(MondayRush.StoreOrders).ForModel(model, mode)
}

/// the delivery slack of every supplier, and what the holds change. Slower, so it comes after the plan
ClassMethod WarmSlack()
{
    try {
        do ##class(MondayRush.Slack).All()
        do ##class(MondayRush.Slack).TotalImpact()
    } catch ex {
        do ex.Log()
    }
}

/// everything, in this process: for the start of the container
ClassMethod WarmAll()
{
    do ..WarmPlan()
    do ..WarmSlack()
}

ClassMethod IsReady() As %Boolean
{
    return +$get(^MondayRush("refresh", "done")) >= +$get(^MondayRush("refresh", "want"))
}

/// true once nothing is pending. Waits up to pSeconds; a pass that died is started again
ClassMethod Wait(pSeconds As %Numeric = "") As %Boolean
{
    if ..IsReady() return 1
    set end = $zhorolog + $select(pSeconds = "": ..#WAITSECONDS, 1: pSeconds), next = 0
    while '..IsReady() {
        if $zhorolog > end return 0
        if $zhorolog >= next {
            do ..Revive()
            set next = $zhorolog + 3
        }
        hang 0.1
    }
    return 1
}

/// a request is pending but nobody holds the lock, so the job that should do it is gone
ClassMethod Revive()
{
    if ..IsReady() quit
    lock +^MondayRush("refresh", "lock"):0
    if '$test quit
    lock -^MondayRush("refresh", "lock")
    do ..Start()
}

/// ready, recalculating, or failed (the last pass ended in an error)
ClassMethod Status() As %DynamicObject
{
    if '..IsReady() {
        do ..Revive()
        set state = "recalculating"
    } else {
        set state = $select($data(^MondayRush("refresh", "error")): "failed", 1: "ready")
    }
    set result = {"state": (state)}
    do result.%Set("revision", +$get(^MondayRush("refresh", "want")), "number")
    if state = "failed" do result.%Set("error", ^MondayRush("refresh", "error"))
    return result
}

}
