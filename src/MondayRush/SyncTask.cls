/// Task Manager job, keeps issues current and the plan answers warm
Class MondayRush.SyncTask Extends %SYS.Task.Definition
{

Parameter TaskName = "MondayRush action sync";

Parameter EVERYMINUTES = 10;

Method OnTask() As %Status
{
    try {
        do ##class(MondayRush.ActionSync).Now()
    } catch ex {
        return ex.AsStatus()
    }
    // the slack answers are kept for 15 minutes: keep them there, so a request after a quiet spell is a lookup
    try {
        do ##class(MondayRush.Refresh).WarmAll()
    } catch ex {
        do ex.Log()
    }
    // a message that cannot go out must not make the sync look broken
    try {
        do ##class(MondayRush.WhatsAppAlerts).Check()
    } catch ex {
        do ex.Log()
    }
    return $$$OK
}

// leaves an existing task alone
ClassMethod Install() As %Status
{
    set name = ..#TaskName, minutes = ..#EVERYMINUTES, space = $namespace
    new $namespace
    set $namespace = "%SYS"
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID FROM %SYS.Task WHERE Name = ?", name)
    if rows.%SQLCODE < 0 return $$$ERROR($$$GeneralError, "SQL "_rows.%SQLCODE_" "_rows.%Message)
    if rows.%Next() {
        set task = ##class(%SYS.Task).%OpenId(rows.%Get("ID"))
        if task.StartDate <= +$horolog return $$$OK
        set task.StartDate = +$horolog
        return task.%Save()
    }

    set task = ##class(%SYS.Task).%New()
    set task.Name = name
    set task.Description = "Syncs Monday Rush actions to SCO issues"
    set task.NameSpace = space
    set task.TaskClass = "MondayRush.SyncTask"
    // daily, repeating every n minutes
    set task.TimePeriod = 0, task.TimePeriodEvery = 1
    set task.DailyFrequency = 1, task.DailyFrequencyTime = 0, task.DailyIncrement = minutes
    set task.DailyStartTime = 0, task.DailyEndTime = 86399
    // the default start date is tomorrow, which leaves a fresh install unsynced all day
    set task.StartDate = +$horolog
    return task.%Save()
}

/// For the test scripts. The task sends its own WhatsApp alert and re-warms the plan every ten minutes,
/// which can land in the middle of a check that counts alerts or times a call. Pause suspends the task
/// and waits for a run that is already going; Resume puts it back the way it was found. What was found
/// is kept in ^MondayRush("sync", "pause"), so a run that died halfway is put right by the next one.
ClassMethod Pause() As %Status
{
    set space = $namespace
    if '$data(^MondayRush("sync", "pause")) {
        set was = ..Suspended()
        if was = "" return $$$OK
        set ^MondayRush("sync", "pause") = was
    }
    new $namespace
    set $namespace = "%SYS"
    set id = ..TaskId()
    quit:(id = "") $$$OK
    set sc = ##class(%SYS.Task).Suspend(id)
    if $$$ISERR(sc) return sc
    // a run that started before the suspend finishes on its own
    for wait = 1:1:120 {
        quit:('..Running(id))
        hang 1
    }
    set $namespace = space
    // and let go of anything the run still holds
    lock +^MondayRush("sync", "live"):30
    if '$test return $$$ERROR($$$GeneralError, "the sync task is still running")
    lock -^MondayRush("sync", "live")
    lock +^MondayRush("whatsapp", "alerts"):30
    if '$test return $$$ERROR($$$GeneralError, "an alert check is still running")
    lock -^MondayRush("whatsapp", "alerts")
    return $$$OK
}

/// puts the task back as Pause found it: running again, unless it was suspended before
ClassMethod Resume() As %Status
{
    quit:('$data(^MondayRush("sync", "pause"))) $$$OK
    set was = ^MondayRush("sync", "pause"), space = $namespace
    new $namespace
    set $namespace = "%SYS"
    set id = ..TaskId()
    set sc = $$$OK
    if (id '= "") && ('was) set sc = ##class(%SYS.Task).Resume(id)
    if $$$ISOK(sc) kill ^|space|MondayRush("sync", "pause")
    return sc
}

/// what a run of the scripts can look at: is the task there, active, and when does it run next
ClassMethod State() As %DynamicObject
{
    set space = $namespace
    new $namespace
    set $namespace = "%SYS"
    set id = ..TaskId(), state = {"found": (id '= ""), "suspended": null, "next": "", "paused": 0}
    if id = "" return state
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT Suspended, DayNextScheduled, TimeNextScheduled FROM %SYS.Task WHERE ID = ?", id)
    if rows.%Next() {
        set state.suspended = (rows.%Get("Suspended") = 1)
        set day = rows.%Get("DayNextScheduled"), time = rows.%Get("TimeNextScheduled")
        if day '= "" set state.next = $zdate(day, 3)_" "_$ztime(time, 1)
    }
    set state.paused = ''$data(^|space|MondayRush("sync", "pause"))
    return state
}

/// State as one line for the shell scripts
ClassMethod StateLine() As %String
{
    set state = ..State()
    return "found="_state.found_" suspended="_state.suspended_" paused="_state.paused_" next="_$select(state.next = "": "none", 1: $translate(state.next, " ", "_"))
}

ClassMethod TaskId() As %String [ Private ]
{
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID FROM %SYS.Task WHERE Name = ?", ..#TaskName)
    if rows.%Next() return rows.%Get("ID")
    return ""
}

ClassMethod Suspended() As %String [ Private ]
{
    new $namespace
    set $namespace = "%SYS"
    set id = ..TaskId()
    if id = "" return ""
    return +##class(%SYS.Task).%OpenId(id).Suspended
}

/// true while a run has started and not finished. A run that was killed never finishes, so only a recent start counts
ClassMethod Running(pId As %String) As %Boolean [ Private ]
{
    set task = ##class(%SYS.Task).%OpenId(pId)
    set started = task.LastStarted, finished = task.LastFinished
    if started = "" return 0
    set began = +started * 86400 + $piece(started, ",", 2)
    set now = +$horolog * 86400 + $piece($horolog, ",", 2)
    if now - began > 600 return 0
    if finished = "" return 1
    return began > (+finished * 86400 + $piece(finished, ",", 2))
}

}
