/// One-off wiring for the weather flow and the sync task. Safe to run again, which also
/// repairs production items lost when SCO's production class is reloaded.
Class MondayRush.Setup
{

Parameter PRODUCTION = "SC.Core.BP.SCDefaultProduction";

// seconds between weather polls
Parameter POLLSECONDS = 1800;

// the Monday page's own application, and Analytics on the namespace's CSP application,
// which SCO leaves off, so the User Portal answers 403
ClassMethod WebApps() As %Status
{
    set analytics = "/csp/"_$zconvert($namespace, "L")
    new $namespace
    set $namespace = "%SYS"
    // 32 = password auth only
    set app("NameSpace") = "SC", app("DispatchClass") = "MondayRush.Api", app("AutheEnabled") = 32, app("Enabled") = 1
    if ##class(Security.Applications).Exists("/monday-rush") {
        set sc = ##class(Security.Applications).Modify("/monday-rush", .app)
    } else {
        set sc = ##class(Security.Applications).Create("/monday-rush", .app)
    }
    return:$$$ISERR(sc) sc
    set portal("DeepSeeEnabled") = 1
    return ##class(Security.Applications).Modify(analytics, .portal)
}

// Every start of the container (docker/start.sh), after IRIS is up. The image already holds the
// data, the cubes and the production items, so this is short and safe to run twice.
// pFeed and pMock are "host:port" of a weather feed and a WhatsApp stand-in running inside this
// container (EMBED_FEEDS=1), "" for the weather-feed and whatsapp-mock services.
ClassMethod Start(pFeed As %String = "", pMock As %String = "") As %Status
{
    if pFeed '= "" {
        set ^MondayRush("weather", "feed") = pFeed
    } else {
        kill ^MondayRush("weather", "feed")
    }
    set sc = ##class(MondayRush.Cubes).EnsureCurrent()
    if $$$ISOK(sc) set sc = ##class(MondayRush.SyncTask).Install()
    if $$$ISOK(sc) set sc = ..Stand(pMock)
    return:$$$ISERR(sc) sc
    // the same readings every time, so a second run changes nothing. A feed that is not up yet
    // is not a reason to refuse to start: the production polls it again every half hour
    try {
        set poll = ##class(MondayRush.Weather).Poll()
        if $$$ISERR(poll) write !, "weather poll: ", $system.Status.GetErrorText(poll), !
    } catch ex {
        write !, "weather poll: ", $system.Status.GetErrorText(ex.AsStatus()), !
    }
    // a refresh the restart cut short, then the first answers into the caches, so the first
    // request after a start is a lookup. Nothing here is a reason to refuse to start
    try {
        if '##class(MondayRush.Refresh).IsReady() do ##class(MondayRush.Refresh).Run()
        do ##class(MondayRush.Refresh).WarmAll()
    } catch ex {
        write !, "warm caches: ", $system.Status.GetErrorText(ex.AsStatus()), !
    }
    return $$$OK
}

// points the WhatsApp operation at the stand-in, only when that differs from what it has
ClassMethod Stand(pMock As %String) As %Status [ Private ]
{
    if pMock = $get(^MondayRush("whatsapp", "mockAddress")) return $$$OK
    if pMock = "" {
        kill ^MondayRush("whatsapp", "mockAddress")
    } else {
        set ^MondayRush("whatsapp", "mockAddress") = pMock
    }
    // the production is still coming up right after IRIS starts
    for i = 1:1:60 {
        do ##class(Ens.Director).GetProductionStatus(.name, .state)
        quit:(state = 1)
        hang 1
    }
    return ##class(MondayRush.WhatsAppChannel).ApplyProduction()
}

ClassMethod Weather(pPoll As %Boolean = 1) As %Status
{
    set sc = ..SSL()
    return:$$$ISERR(sc) sc
    // left over from the earlier running replay clock and the old file replay
    kill ^MondayRush("weather", "started"), ^MondayRush("weather", "series")
    set sc = ..Items()
    return:$$$ISERR(sc) sc
    return:'pPoll $$$OK
    return ##class(MondayRush.Weather).Poll()
}

ClassMethod SSL() As %Status [ Private ]
{
    set name = ##class(MondayRush.Weather).#SSLCONFIG
    new $namespace
    set $namespace = "%SYS"
    if ##class(Security.SSLConfigs).Exists(name) return $$$OK
    set properties("Type") = 0, properties("VerifyPeer") = 1, properties("CAFile") = "%OSCertificateStore"
    return ##class(Security.SSLConfigs).Create(name, .properties)
}

// WhatsApp: SSL configuration, stand-in credentials, the open webhook application,
// production items, and the saved mode applied to them
ClassMethod WhatsApp() As %Status
{
    set sc = ..SSL()
    return:$$$ISERR(sc) sc
    set channel = "MondayRush.WhatsAppChannel"
    set sc = ##class(Ens.Config.Credentials).SetCredential($parameter(channel, "MOCKCREDENTIALS"), $parameter(channel, "MOCKPHONEID"), $parameter(channel, "MOCKTOKEN"), 1)
    return:$$$ISERR(sc) sc
    set sc = ##class(Ens.Config.Credentials).SetCredential($parameter(channel, "MOCKWEBHOOK"), $parameter(channel, "MOCKVERIFY"), $parameter(channel, "MOCKSECRET"), 1)
    return:$$$ISERR(sc) sc
    set sc = ..WebhookApp()
    return:$$$ISERR(sc) sc
    set changed = 0
    // each item comes after the one it sends to
    set sc = ..Add("MondayRush.WhatsApp.Operation", "", .changed)
    if $$$ISOK(sc) set sc = ..Add("MondayRush.WhatsAppCommands", "", .changed)
    if $$$ISOK(sc) set sc = ..Add("MondayRush.WhatsAppDecision", "", .changed)
    if $$$ISOK(sc) set sc = ..Add("MondayRush.WhatsApp.InboundService", "", .changed, 0)
    if $$$ISOK(sc) set sc = ..Add("MondayRush.WhatsAppGate", "", .changed, 0)
    return:$$$ISERR(sc) sc
    if changed {
        set sc = ##class(Ens.Director).UpdateProduction()
        return:$$$ISERR(sc) sc
    }
    set sc = ##class(MondayRush.WhatsAppChannel).ApplyProduction()
    return:$$$ISERR(sc) sc
    return ##class(MondayRush.BriefingTask).Schedule(##class(MondayRush.WhatsAppChannel).BriefingTime())
}

// no login: the sender proves itself with the verify token and the signature. the role
// gives that web application the namespace database, and read access to the database that
// holds credential passwords, where the app secret is
ClassMethod WebhookApp() As %Status
{
    new $namespace
    set $namespace = "%SYS"
    set role = "MondayRushWebhook", resources = ""
    for pair = "^MondayRush:RW", "^Ens.SecondaryData.Password:R" {
        set folder = $piece(##class(%SYS.Namespace).GetGlobalDest("SC", $piece(pair, ":", 1)), "^", 2)
        set resources = resources_$select(resources = "": "", 1: ",")_##class(SYS.Database).%OpenId(folder).ResourceName_":"_$piece(pair, ":", 2)
    }
    if ##class(Security.Roles).Exists(role) {
        set change("Resources") = resources
        set sc = ##class(Security.Roles).Modify(role, .change)
    } else {
        set sc = ##class(Security.Roles).Create(role, "Used by the WhatsApp webhook of Monday Rush", resources)
    }
    return:$$$ISERR(sc) sc
    // 64 = unauthenticated
    set app("NameSpace") = "SC", app("DispatchClass") = "MondayRush.WhatsApp.Webhook", app("AutheEnabled") = 64
    set app("Enabled") = 1, app("MatchRoles") = ":"_role
    if ##class(Security.Applications).Exists("/monday-rush-whatsapp") return ##class(Security.Applications).Modify("/monday-rush-whatsapp", .app)
    return ##class(Security.Applications).Create("/monday-rush-whatsapp", .app)
}

// operation and process first, so the service has somewhere to send.
// healthy items are left alone: restarting them mid-poll leaves messages stuck
ClassMethod Items() As %Status
{
    set changed = 0
    // SingleIssueBS ships with SCO but is not in the production. queued analyses ran without it
    // when tested, so it is only here for callers that start the service directly
    for item = "SC.Core.BP.Service.SingleIssueBS", "MondayRush.WeatherSaver", ##class(MondayRush.HumidityAlert).#PROCESS, "MondayRush.WeatherService" {
        set sc = ..Add(item, $select(item = "MondayRush.WeatherService": ..#POLLSECONDS, 1: ""), .changed)
        quit:$$$ISERR(sc)
    }
    return:$$$ISERR(sc) sc
    if 'changed return $$$OK
    return ##class(Ens.Director).UpdateProduction()
}

// item name = class name. a missing, disabled or mismatched item is put right
ClassMethod Add(pClass As %String, pInterval As %String, ByRef pChanged, pPool As %Integer = 1) As %Status [ Private ]
{
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT ClassName, Enabled FROM Ens_Config.Item WHERE Name = ?", pClass)
    if rows.%SQLCODE < 0 return $$$ERROR($$$GeneralError, "SQL "_rows.%SQLCODE_" "_rows.%Message)
    if rows.%Next() {
        return:((rows.%Get("ClassName")=pClass)&&(rows.%Get("Enabled")=1)) $$$OK
        set sc = ##class(SC.Core.Util.SCDefaultProductionUtil).RemoveBusinessItem(..#PRODUCTION, pClass)
        return:$$$ISERR(sc) sc
    }
    set pChanged = 1
    // pool size 0 for the dispatch service: it only runs when called
    if pClass [ "SingleIssueBS" return ##class(SC.Core.Util.SCDefaultProductionUtil).AddBusinessItem(..#PRODUCTION, pClass, pClass, "MondayRush", 1, 0, 0, "Monday Rush")
    if pInterval = "" return ##class(SC.Core.Util.SCDefaultProductionUtil).AddBusinessItem(..#PRODUCTION, pClass, pClass, "MondayRush", 1, 0, pPool, "Monday Rush")
    return ##class(SC.Core.Util.SCDefaultProductionUtil).AddBusinessItem(..#PRODUCTION, pClass, pClass, "MondayRush", 1, 0, 1, "Monday Rush", pInterval)
}

}
