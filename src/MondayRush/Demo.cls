/// Puts a shared demo back the way a fresh install leaves it. Run by scripts/demo-reset.
Class MondayRush.Demo
{

ClassMethod Reset() As %Status
{
    // the sync task must not rebuild issues from half restored settings
    lock +^MondayRush("sync", "live"):60
    if '$test return $$$ERROR($$$GeneralError, "a sync is still running, try again")
    set sc = $$$OK
    try {
        for key = "asOf", "minDays", "boundary", "headline", "mode", "spread", "includePast" {
            kill ^MondayRush(key)
        }
        kill ^MondayRush("decision", "live")
        do ##class(MondayRush.DecisionLog).Clear()
        kill ^MondayRush("weather", "storm"), ^MondayRush("weather", "mode"), ^MondayRush("weather", "lastError"), ^MondayRush("weather", "source")
        // quality holds are part of the plan, so a reset takes them off
        do ##class(MondayRush.Holds).Clear()
        // so are the snapshots of the plan that were marked as reviewed
        do ##class(MondayRush.Changes).Clear()
        // storm and live readings are what visitors added; replay rows come back from the file
        set gone = ##class(%SQL.Statement).%ExecDirect(, "DELETE FROM SC_Data.WeatherReading WHERE source IN (?, ?)", "storm", "open-meteo")
        if gone.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(gone.%SQLCODE, gone.%Message)
        // analysis rows first. SCO's queue keeps retrying a row whose issue is gone,
        // and nothing queued behind it ever runs. the second condition clears such leftovers
        set gone = ##class(%SQL.Statement).%ExecDirect(, "DELETE FROM SC_Core_Data_Internal.IssueAnalysis "
            _"WHERE issueId IN (SELECT ID FROM SC_Data.Issue WHERE source IN (?, ?)) "
            _"OR (processName %STARTSWITH ? AND issueId NOT IN (SELECT ID FROM SC_Data.Issue))",
            ##class(MondayRush.Workflow).Source(), ##class(MondayRush.HumidityAlert).Source(), "MondayRush.")
        if gone.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(gone.%SQLCODE, gone.%Message)
        // decision notes are copied into the issues, so closing them would not be enough
        set gone = ##class(%SQL.Statement).%ExecDirect(, "DELETE FROM SC_Data.Issue WHERE source IN (?, ?)",
            ##class(MondayRush.Workflow).Source(), ##class(MondayRush.HumidityAlert).Source())
        if gone.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(gone.%SQLCODE, gone.%Message)
        kill ^MondayRush("humidity", "now", "live")
        $$$ThrowOnError(##class(MondayRush.WhatsAppChannel).Reset())
        set sc = ##class(MondayRush.Cubes).EnsureCurrent()
        if $$$ISOK(sc) set sc = ##class(MondayRush.Weather).Poll()
        if $$$ISOK(sc) do ##class(MondayRush.ActionSync).Now()
        if $$$ISOK(sc) do ##class(MondayRush.Refresh).WarmAll()
    } catch ex {
        set sc = ex.AsStatus()
    }
    lock -^MondayRush("sync", "live")
    return sc
}

}
