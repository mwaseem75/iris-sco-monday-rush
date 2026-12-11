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

}
