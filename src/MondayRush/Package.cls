/// The setup steps after a package load (module.xml), the ones that need no Docker.
/// SCO, its loaded tables and the WeatherReading object must already be there.
Class MondayRush.Package
{

// pRoot holds web/ and kpi/, and ends with a slash
ClassMethod Install(pRoot As %String) As %Status
{
    if '##class(%File).Exists(pRoot_"web/index.html") return $$$ERROR($$$GeneralError, "no web files under "_pRoot)
    set sc = ##class(MondayRush.Setup).WebApps()
    return:$$$ISERR(sc) sc
    set ^MondayRush("webRoot") = pRoot_"web/"
    set sc = ##class(MondayRush.Cubes).BuildAll()
    return:$$$ISERR(sc) sc
    // KPIs are checked against their cubes, so they come after the build
    set sc = ..Kpis(pRoot_"kpi/")
    return:$$$ISERR(sc) sc
    // outside compose there may be no feed yet. set everything up anyway and say so
    set feed = ##class(MondayRush.Weather).FeedStatus()
    set sc = ##class(MondayRush.Setup).Weather(feed = "")
    return:$$$ISERR(sc) sc
    if feed '= "" write !, "Weather not read yet: ", feed, !
    set sc = ##class(MondayRush.Setup).WhatsApp()
    return:$$$ISERR(sc) sc
    set sc = ##class(MondayRush.BiViews).Create()
    return:$$$ISERR(sc) sc
    return ##class(MondayRush.SyncTask).Install()
}

// same definitions the install scripts send over REST
ClassMethod Kpis(pFolder As %String) As %Status
{
    set sc = $$$OK, count = 0
    set files = ##class(%File).FileSetFunc(pFolder, "*.json")
    while files.%Next() {
        set body = {}.%FromJSONFile(files.%Get("Name"))
        set name = body.name
        // -1 means there is no KPI of that name yet
        if ##class(SC.Core.API.KPI.KpiApiImpl).GetKpiIdByName(name) > 0 {
            set reply = ##class(SC.Core.API.KPI.KpiApiImpl).UpdateKpiDefinition(name, body)
        } else {
            set reply = ##class(SC.Core.API.KPI.KpiApiImpl).CreateKpiDefinition(body)
        }
        // SCO answers with JSON text on success, and only a saved definition carries the name back
        if '$isobject(reply) set reply = {}.%FromJSON(reply)
        if reply.name '= name {
            set sc = $$$ERROR($$$GeneralError, "KPI "_name_" was not saved")
            quit
        }
        set count = count + 1
    }
    if $$$ISOK(sc) && (count = 0) set sc = $$$ERROR($$$GeneralError, "no KPI files in "_pFolder)
    return sc
}

}
