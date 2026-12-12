/// Seventeen quick checks of the running app, for the page /monday-rush/selfcheck and the JSON at
/// /monday-rush/selfcheck.json. Each check says pass or fail in one line and, when it fails, what
/// to do. Run() never throws: a check that breaks is reported as a failure with the error text.
Class MondayRush.SelfCheck
{

/// seconds the whole run should stay under
Parameter LIMIT = 5;

/// the plan has to answer within this many seconds (the same limit verify uses)
Parameter PLANLIMIT = 5;

Parameter CHECKS = "Version,Data,Production,Cube,HighHumidityKpi,Weather,WeatherSource,WhatsApp,Python,Ipm,Decisions,PlanTime,Totals,Holds,Caches,Snapshots,Orders";

ClassMethod Run() As %DynamicObject
{
    set start = $zhorolog, passed = 0, failed = 0, list = []
    kill ^||MondayRushSelf
    for i = 1:1:$length(..#CHECKS, ",") {
        set name = $piece(..#CHECKS, ",", i), detail = "", ok = 0, began = $zhorolog
        try {
            set ok = $classmethod($classname(), "Check"_name, .detail)
        } catch ex {
            set detail = "the check broke: "_$extract(ex.DisplayString(), 1, 160), ok = 0
        }
        set $listbuild(title, fix) = ..Info(name)
        set item = {"name": (title), "result": ($select(ok: "pass", 1: "fail")), "detail": ($extract(detail, 1, 240))}
        do item.%Set("seconds", +$justify($zhorolog - began, 0, 2), "number")
        if 'ok { do item.%Set("fix", fix) set failed = failed + 1 } else { set passed = passed + 1 }
        do list.%Push(item)
    }
    kill ^||MondayRushSelf
    set seconds = $zhorolog - start
    set result = {"status": ($select(failed = 0: "pass", 1: "fail"))}
    do result.%Set("passed", passed, "number")
    do result.%Set("failed", failed, "number")
    do result.%Set("seconds", +$justify(seconds, 0, 2), "number")
    do result.%Set("limitSeconds", ..#LIMIT, "number")
    do result.%Set("checks", list)
    return result
}

/// title and the fix hint shown when the check fails
ClassMethod Info(pName As %String) As %List [ Private ]
{
    return $case(pName,
        "Version": $listbuild("SCO version and namespace", "Run the app in namespace SC of a Supply Chain Orchestrator container: docker compose up -d --wait."),
        "Data": $listbuild("Contest data loaded", "Load the 17 tables again: docker compose down -v, then docker compose up -d --build --wait."),
        "Production": $listbuild("SCO production running", "Start it in the Management Portal (Interoperability, Production, namespace SC), or restart the container."),
        "Cube": $listbuild("BI cube built and a KPI answering", "Rebuild the cubes: do ##class(MondayRush.Cubes).BuildAll() in namespace SC, or change a setting on the page."),
        "HighHumidityKpi": $listbuild("KPI MR_HighHumidity present", "Load the KPI files again: scripts/install (or docker compose up -d --build --wait)."),
        "Weather": $listbuild("Weather feed reachable", "Start the weather-feed service (docker compose up -d weather-feed), or choose live on the page to read Open-Meteo."),
        "WeatherSource": $listbuild("Weather source in use", "Rebuild the weather-feed image (docker compose up -d --build weather-feed): it must carry data/weather. Or pick the made-up series with POST /monday-rush/weather/mode {""source"":""synthetic""}."),
        "Holds": $listbuild("Quality holds agree with the plan", "A held lot may have been removed from stock. Release all holds with DELETE /monday-rush/holds, then check again."),
        "Caches": $listbuild("Plan and slack caches warm", "Not an error, only slow: the first request fills a cold cache. Call GET /monday-rush/readiness, /actions and /slack once, or wait a few seconds after a settings change."),
        "Orders": $listbuild("Store order desk answers", "A bug, or no open store orders for this date. Change the date on the page, or check GET /monday-rush/orders."),
        "Snapshots": $listbuild("Reviewed-plan snapshots writable", "The database of namespace SC is read only or full. Check the free space and the mount of the container."),
        "WhatsApp": $listbuild("WhatsApp channel configured", "Run do ##class(MondayRush.Setup).WhatsApp() in namespace SC to restore the channel items."),
        "Python": $listbuild("Embedded Python (lead_times)", "The module must be in the mgr/python folder of IRIS: copy python/mondayrush there, or rebuild the image."),
        "Ipm": $listbuild("IPM client", "Optional. The image installs it at build time; if it says missing, the build could not reach pm.community.intersystems.com."),
        "Decisions": $listbuild("Decisions store writable", "The database of namespace SC is read only or full. Check the free space and the mount of the container."),
        "PlanTime": $listbuild("Planning answers in time", "Slow machine or too little memory for Docker (4 GB is enough). Try again once the cubes have finished building."),
        "Totals": $listbuild("Plan and readiness totals agree", "A bug: the basket rows and the totals of the readiness report differ. Report it with the asOf date and mode."),
        : $listbuild(pName, ""))
}

ClassMethod CheckVersion(Output pDetail As %String) As %Boolean
{
    set version = ##class(SC.Core.Version).GetLatestVersion()
    if $isobject(version) {
        do version.Rewind()
        set version = version.Read()
    }
    set version = $zstrip(version, "<>WC")
    set pDetail = "SCO "_version_", namespace "_$namespace_", Monday Rush "_##class(MondayRush.Api).#VERSION
    return ($namespace = "SC") && (version '= "")
}

ClassMethod CheckData(Output pDetail As %String) As %Boolean
{
    set tables = ##class(MondayRush.Api).#TABLES, empty = "", rowCount = 0
    for i = 1:1:$length(tables, ",") {
        set table = $piece(tables, ",", i)
        set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Data."_table)
        if rows.%SQLCODE < 0 {
            set empty = empty_table_" "
            continue
        }
        do rows.%Next()
        set rowCount = rowCount + rows.%Get("n")
        if +rows.%Get("n") = 0 set empty = empty_table_" "
    }
    set pDetail = $select(empty = "": $length(tables, ",")_" tables, "_$fnumber(rowCount, ",")_" rows", 1: "no rows in "_$zstrip(empty, ">W"))
    return empty = ""
}

ClassMethod CheckProduction(Output pDetail As %String) As %Boolean
{
    set status = ##class(Ens.Director).IsProductionRunning(.name)
    set pDetail = $select($$$ISOK(status) && (name '= ""): name_" is running", 1: "no production is running in "_$namespace)
    return $$$ISOK(status) && (name '= "")
}

ClassMethod CheckCube(Output pDetail As %String) As %Boolean
{
    // the cube behind MR_LateSalesOrdersPct has to answer an MDX query, the way the KPI service asks it
    set results = ##class(%DeepSee.ResultSet).%New()
    set sc = results.%PrepareMDX("SELECT MEASURES.[%COUNT] ON 0 FROM [MrLateOrderCube]")
    if $$$ISOK(sc) set sc = results.%Execute()
    set facts = $select($$$ISOK(sc): +results.%GetOrdinalValue(1), 1: 0)
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Core_Analytics_KPI.KpiDefinition WHERE name = ?", "MR_LateSalesOrdersPct")
    do rows.%Next()
    set defined = rows.%Get("n") > 0
    set pDetail = "MrLateOrderCube answers with "_$fnumber(facts, ",")_" facts; KPI MR_LateSalesOrdersPct "_$select(defined: "is defined", 1: "is missing")
    return (facts > 0) && defined
}

ClassMethod CheckHighHumidityKpi(Output pDetail As %String) As %Boolean
{
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Core_Analytics_KPI.KpiDefinition WHERE name = ?", "MR_HighHumidity")
    do rows.%Next()
    set pDetail = $select(rows.%Get("n") > 0: "defined", 1: "no KPI named MR_HighHumidity")
    return rows.%Get("n") > 0
}

ClassMethod CheckWeather(Output pDetail As %String) As %Boolean
{
    set mode = ##class(MondayRush.Weather).Mode()
    if mode = "live" {
        // the live source is on the internet. Do not wait for it here
        set pDetail = "mode live (Open-Meteo), not tested by this check"
        return 1
    }
    set problem = ##class(MondayRush.Weather).FeedStatus()
    set pDetail = "mode "_mode_$select(problem = "": ", the feed answers", 1: ", the feed does not answer: "_$extract(problem, 1, 90))
    return problem = ""
}

ClassMethod CheckWeatherSource(Output pDetail As %String) As %Boolean
{
    set mode = ##class(MondayRush.Weather).Mode()
    if mode = "live" {
        set pDetail = "mode live (Open-Meteo), the replay source is not used"
        return 1
    }
    set source = ##class(MondayRush.Weather).Source()
    set problem = ##class(MondayRush.Weather).SourceStatus()
    set pDetail = "replay plays the "_source_" series"_$select(source = "recorded": " (one real week, Open-Meteo)", 1: " (made up)")_$select(problem = "": "", 1: ": "_problem)
    return problem = ""
}

ClassMethod CheckWhatsApp(Output pDetail As %String) As %Boolean
{
    set status = ##class(MondayRush.WhatsAppChannel).Status()
    set mode = status.mode
    set pDetail = "channel "_mode_$select(mode = "off": " (switched off after install, which is normal)", mode = "mock": " (local stand-in)", 1: "")
    return (mode = "off") || (mode = "mock") || (mode = "live")
}

ClassMethod CheckPython(Output pDetail As %String) As %Boolean
{
    set lead = ##class(MondayRush.PlanData).LeadSummary("Self check", "0,0,3,5,")
    set version = ##class(%SYS.Python).Import("sys").version
    set pDetail = "Python "_$piece(version, " ", 1)_", lead_times scores a sample "_lead.reliability
    return (lead.deliveries = 4) && (lead.reliability '= "")
}

ClassMethod CheckIpm(Output pDetail As %String) As %Boolean
{
    set client = ##class(%Dictionary.CompiledClass).%ExistsId("%IPM.Main")
    if 'client {
        set pDetail = "the IPM client is not installed"
        return 0
    }
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT VersionString FROM %IPM_Storage.ModuleItem WHERE Name = ?", "zpm")
    set zpm = $select(rows.%SQLCODE '< 0 && rows.%Next(): rows.%Get("VersionString"), 1: "")
    set loaded = ##class(%IPM.Storage.Module).NameExists("monday-rush")
    set pDetail = "IPM client "_$select(zpm '= "": zpm, 1: "installed")_"; monday-rush "_$select(loaded: "loaded as a module", 1: "runs from the image, not loaded as a module")
    return 1
}

ClassMethod CheckDecisions(Output pDetail As %String) As %Boolean
{
    set stamp = $zhorolog
    set ^MondayRush("selfcheck") = stamp
    set back = ^MondayRush("selfcheck")
    kill ^MondayRush("selfcheck")
    set pDetail = $select(back = stamp: "a test entry was written, read and removed", 1: "the value read back was different")
    return back = stamp
}

ClassMethod CheckPlanTime(Output pDetail As %String) As %Boolean
{
    set began = $zhorolog
    set asOf = ##class(MondayRush.Config).GetAsOf()
    set model = ##class(MondayRush.PlanData).Load(asOf, +##class(MondayRush.Config).GetMinDays(), ##class(MondayRush.Config).GetSpread(), ##class(MondayRush.Config).GetIncludePast())
    // was the answer already kept? asked before it is worked out, for the cache check below
    set mode = ##class(MondayRush.Config).GetMode(), key = ##class(MondayRush.PlanCache).Key(model)
    set ^||MondayRushSelf("warmReport") = ##class(MondayRush.PlanCache).Has("readiness", mode, key)
    set ^||MondayRushSelf("warmActions") = ##class(MondayRush.PlanCache).Has("actions", mode, key)
    set report = ##class(MondayRush.Readiness).Report(model, mode)
    set seconds = $zhorolog - began
    set ^||MondayRushSelf("report") = report.%ToJSON()
    set ^||MondayRushSelf("held") = model.held.%Size()
    set pDetail = "the plan for "_asOf_" took "_$justify(seconds, 0, 2)_" s (limit "_..#PLANLIMIT_" s)"
    return seconds < ..#PLANLIMIT
}

ClassMethod CheckTotals(Output pDetail As %String) As %Boolean
{
    if '$data(^||MondayRushSelf("report")) {
        set pDetail = "no plan to compare"
        return 0
    }
    set report = {}.%FromJSON(^||MondayRushSelf("report"))
    set planned = 0, built = 0, risk = 0, iterator = report.baskets.%GetIterator()
    while iterator.%GetNext(.key, .basket) {
        set planned = planned + basket.planned, built = built + basket.buildable, risk = risk + basket.revenueAtRisk
    }
    set totals = report.totals
    set same = (planned = totals.plannedBaskets) && (built = totals.buildableBaskets) && ($justify(risk, 0, 2) = $justify(totals.revenueAtRisk, 0, 2))
    set pDetail = "baskets add up to "_$fnumber(built, ",")_" of "_$fnumber(planned, ",")_", $"_$fnumber(risk, ",", 0)_" at risk"_$select(same: ", the same as the totals", 1: ", but the totals say "_totals.buildableBaskets_" of "_totals.plannedBaskets)
    return same
}

/// the lots on hold exist, the plan leaves out exactly the ones that still have stock, and the
/// SQL function the plan uses answers. Reads only, it never places a hold
ClassMethod CheckHolds(Output pDetail As %String) As %Boolean
{
    set count = ##class(MondayRush.Holds).Count()
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Data.ProductInventory WHERE quantity > 0 AND MondayRush.IsHeld(uid) = 1")
    if rows.%SQLCODE < 0 {
        set pDetail = "MondayRush.IsHeld did not answer: "_rows.%Message
        return 0
    }
    do rows.%Next()
    set inStock = rows.%Get("n"), leftOut = $get(^||MondayRushSelf("held"), -1)
    set pDetail = count_" lot"_$select(count = 1: "", 1: "s")_" on hold, "_inStock_" with stock, the plan leaves out "_leftOut
    return (leftOut = inStock) && (inStock '> count)
}


/// the answers a request would look up are already kept: the readiness report and the action list for
/// the saved settings (read from the plan check above) and the delivery slack
ClassMethod CheckCaches(Output pDetail As %String) As %Boolean
{
    if '$data(^||MondayRushSelf("warmReport")) {
        set pDetail = "no plan check ran before this one"
        return 0
    }
    set cold = ""
    if '^||MondayRushSelf("warmReport") set cold = cold_"readiness, "
    if '^||MondayRushSelf("warmActions") set cold = cold_"actions, "
    if ##class(MondayRush.Slack).CachedFor("slack") = "" set cold = cold_"slack, "
    if cold '= "" {
        // a cold answer is slow, not wrong, and the sync task fills them every ten minutes anyway. Start filling
        // them now in the background, so this run stays fast. It fails only when that job cannot be started
        job ##class(MondayRush.Refresh).WarmAll()
        set started = $test
        set pDetail = "not yet kept: "_$extract(cold, 1, *-2)_"; "_$select(started: "a background job is working them out now, the next request may still be slow", 1: "the background job could not be started")
        return started
    }
    set pDetail = "readiness, actions and slack answers were already kept"
    return 1
}

/// a review snapshot can be written, read back and removed. Uses its own test entry, never a real snapshot
ClassMethod CheckSnapshots(Output pDetail As %String) As %Boolean
{
    set stamp = $ztimestamp
    set ^MondayRush("snapshot", "selfcheck") = stamp
    set back = $get(^MondayRush("snapshot", "selfcheck"))
    kill ^MondayRush("snapshot", "selfcheck")
    set pDetail = $select(back = stamp: ##class(MondayRush.Changes).Count()_" snapshot"_$select(##class(MondayRush.Changes).Count() = 1: "", 1: "s")_" kept; a test entry was written, read and removed", 1: "the value read back was different")
    return (back = stamp)
}

/// the store order desk has an answer, with at least one row, and every row has one verdict
ClassMethod CheckOrders(Output pDetail As %String) As %Boolean
{
    set result = ##class(MondayRush.StoreOrders).Current()
    set rows = result.rows.%Size(), verdicts = result.summary.verdicts
    set now = verdicts.%Get("SHIPS_NOW").orders, later = verdicts.%Get("SHIPS_WHEN").orders, blocked = verdicts.%Get("BLOCKED").orders
    set pDetail = $fnumber(rows, ",")_" open orders: "_$fnumber(now, ",")_" ship now, "_$fnumber(later, ",")_" ship when a delivery arrives, "_$fnumber(blocked, ",")_" blocked"
    return (rows > 0) && ((now + later + blocked) = rows) && (result.summary.orders = rows)
}

}
