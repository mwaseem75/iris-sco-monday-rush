/// Task Manager job that pushes the Monday briefing. Suspended until a time is set.
Class MondayRush.BriefingTask Extends %SYS.Task.Definition
{

Parameter TaskName = "MondayRush WhatsApp briefing";

Method OnTask() As %Status
{
    try {
        if ##class(MondayRush.WhatsAppChannel).Mode() = "off" return $$$OK
        set sc = ##class(MondayRush.WhatsAppChannel).SendBriefing()
    } catch ex {
        set sc = ex.AsStatus()
    }
    return sc
}

/// pTime "HH:MM" on the server clock (UTC in the container), "" suspends the job
ClassMethod Schedule(pTime As %String) As %Status
{
    set name = ..#TaskName, space = $namespace, class = $classname()
    new $namespace
    set $namespace = "%SYS"
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID FROM %SYS.Task WHERE Name = ?", name)
    if rows.%SQLCODE < 0 return $$$ERROR($$$GeneralError, "SQL "_rows.%SQLCODE_" "_rows.%Message)
    if rows.%Next() {
        set task = ##class(%SYS.Task).%OpenId(rows.%Get("ID"))
    } else {
        set task = ##class(%SYS.Task).%New()
        set task.Name = name
        set task.Description = "Sends the Monday briefing on WhatsApp"
        set task.NameSpace = space
        set task.TaskClass = class
        // once a day
        set task.TimePeriod = 0, task.TimePeriodEvery = 1, task.DailyFrequency = 0
    }
    set seconds = $select(pTime = "": 7 * 3600, 1: ($piece(pTime, ":", 1) * 3600) + ($piece(pTime, ":", 2) * 60))
    // a start that has already passed today is refused, so begin tomorrow then
    set task.DailyStartTime = seconds
    set task.StartDate = +$horolog + (seconds <= ($piece($horolog, ",", 2) + 60))
    set task.Suspended = (pTime = "")
    return task.%Save()
}

}
