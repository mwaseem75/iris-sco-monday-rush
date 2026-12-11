Class MondayRush.Cubes
{

ClassMethod BuildAll() As %Status
{
    set sc = ..Build("MrExpiryCube", ..ExpiryStamp())
    if $$$ISERR(sc) return sc
    set sc = ..Build("MrLateOrderCube", ..LateOrderStamp())
    return:$$$ISERR(sc) sc
    return ..Build("MrWeatherCube", "poll")
}

// compare with the last good build, not the previous setting,
// so a failed build gets retried
ClassMethod EnsureCurrent() As %Status
{
    set sc = $$$OK
    if ..IsCompiled("MondayRush.ExpiryCube") && ($get(^MondayRush("built", "MrExpiryCube")) '= ..ExpiryStamp()) {
        set sc = ..Build("MrExpiryCube", ..ExpiryStamp())
        if $$$ISERR(sc) return sc
    }
    if ..IsCompiled("MondayRush.LateOrderCube") && ($get(^MondayRush("built", "MrLateOrderCube")) '= ..LateOrderStamp()) {
        set sc = ..Build("MrLateOrderCube", ..LateOrderStamp())
    }
    return sc
}

ClassMethod Build(pCube As %String, pStamp As %String) As %Status
{
    kill ^MondayRush("built", pCube)
    // the late order cube asks the same questions of every order: ask them once
    if pCube = "MrLateOrderCube" do ##class(MondayRush.LateOrders).Prepare(##class(MondayRush.Config).GetAsOf())
    // SCO's minute sync may hold the lock
    for attempt = 1:1:12 {
        set sc = ##class(%DeepSee.Utils).%BuildCube(pCube, 0, 0)
        quit:$$$ISOK(sc)
        quit:($system.Status.GetErrorText(sc) '[ "lock")
        hang 5
    }
    if pCube = "MrLateOrderCube" do ##class(MondayRush.LateOrders).Forget()
    if $$$ISOK(sc) set ^MondayRush("built", pCube) = pStamp
    return sc
}

ClassMethod ExpiryStamp() As %String [ Private ]
{
    return ##class(MondayRush.Config).GetAsOf()_"|"_##class(MondayRush.Config).GetMinDays()_"|"_##class(MondayRush.Config).EdgeDays()
}

ClassMethod LateOrderStamp() As %String [ Private ]
{
    return ##class(MondayRush.Config).GetAsOf()
}

ClassMethod IsCompiled(pClass As %String) As %Boolean [ Private ]
{
    return ##class(%Dictionary.CompiledClass).%ExistsId(pClass)
}

}
