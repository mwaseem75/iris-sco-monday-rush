/// REST app mounted at /monday-rush
Class MondayRush.Api Extends %CSP.REST
{

Parameter VERSION = "0.7.0";

// the install script copies the web folder here
Parameter WEBROOT = "/external/app/web/";

// only these are served, so a request can never name another file
Parameter ASSETS = "app.css,app.js,selfcheck.js,api-docs.js";

// the Swagger UI files under web/swagger-ui, served for the API page only
Parameter SWAGGERASSETS = "swagger-ui-bundle.js,swagger-ui.css";

Parameter TABLES = "BOM,Carrier,Customer,DemandPlan,InventoryThreshold,Location,ProductInventory,Product,PurchaseOrderLine,PurchaseOrder,SalesOrderLine,SalesOrder,SalesShipmentLine,SalesShipment,Supplier,SupplyShipmentLine,SupplyShipment";

// SCO fills Consolidated/Predicted/Issue from its own tasks
Parameter CUBES = "ProductInventoryCube,SalesOrderCube,SalesOrderLineCube,SalesShipmentCube,SupplyShipmentCube,ConsolidatedInventoryCube,PredictedInventoryCube,IssueCube,MrExpiryCube,MrLateOrderCube,MrWeatherCube";

XData UrlMap [ XMLNamespace = "http://www.intersystems.com/urlmap" ]
{
<Routes>
  <Route Url="/" Method="GET" Call="Home"/>
  <Route Url="/web/:file" Method="GET" Call="Asset"/>
  <Route Url="/web/swagger-ui/:file" Method="GET" Call="SwaggerAsset"/>
  <Route Url="/api-docs" Method="GET" Call="ApiDocs"/>
  <Route Url="/openapi.yaml" Method="GET" Call="OpenApi"/>
  <Route Url="/selfcheck" Method="GET" Call="SelfCheckPage"/>
  <Route Url="/selfcheck.json" Method="GET" Call="SelfCheckJson"/>
  <Route Url="/settings" Method="GET" Call="Settings"/>
  <Route Url="/settings" Method="POST" Call="SaveSettings"/>
  <Route Url="/health" Method="GET" Call="Health"/>
  <Route Url="/lots/next" Method="GET" Call="NextLot"/>
  <Route Url="/lots/expiring" Method="GET" Call="ExpiringLots"/>
  <Route Url="/slack" Method="GET" Call="Slack"/>
  <Route Url="/holds" Method="GET" Call="HoldList"/>
  <Route Url="/holds" Method="POST" Call="HoldPlace"/>
  <Route Url="/holds" Method="DELETE" Call="HoldReleaseAll"/>
  <Route Url="/holds/:lotId" Method="DELETE" Call="HoldRelease"/>
  <Route Url="/reviewed" Method="POST" Call="Reviewed"/>
  <Route Url="/changes" Method="GET" Call="ChangesReport"/>
  <Route Url="/orders" Method="GET" Call="Orders"/>
  <Route Url="/orders/:orderId" Method="GET" Call="OrderOne"/>
  <Route Url="/suppliers/performance" Method="GET" Call="SupplierPerformance"/>
  <Route Url="/kpis/summary" Method="GET" Call="KpiSummary"/>
  <Route Url="/readiness" Method="GET" Call="Readiness"/>
  <Route Url="/actions" Method="GET" Call="Actions"/>
  <Route Url="/briefing" Method="GET" Call="Briefing"/>
  <Route Url="/actions/sync" Method="POST" Call="SyncActions"/>
  <Route Url="/actions/:id/decision" Method="POST" Call="Decide"/>
  <Route Url="/decisions" Method="GET" Call="Decisions"/>
  <Route Url="/decisions/undo" Method="POST" Call="Undo"/>
  <Route Url="/weather/latest" Method="GET" Call="WeatherLatest"/>
  <Route Url="/weather/poll" Method="POST" Call="WeatherPoll"/>
  <Route Url="/weather/mode" Method="POST" Call="WeatherMode"/>
  <Route Url="/weather/storm" Method="POST" Call="WeatherStorm"/>
  <Route Url="/whatsapp/status" Method="GET" Call="WhatsAppStatus"/>
  <Route Url="/whatsapp/check" Method="GET" Call="WhatsAppCheck"/>
  <Route Url="/whatsapp/settings" Method="POST" Call="WhatsAppSettings"/>
  <Route Url="/whatsapp/briefing" Method="POST" Call="WhatsAppBriefing"/>
  <Route Url="/whatsapp/test" Method="POST" Call="WhatsAppTest"/>
  <Route Url="/whatsapp/alerts" Method="POST" Call="WhatsAppAlerts"/>
</Routes>
}

/// Every answer that depends on the settings waits until a settings change has been worked in.
/// The page, the settings and the health call are the exceptions, they answer at once
ClassMethod OnPreDispatch(pUrl As %String, pMethod As %String, ByRef pContinue As %Boolean) As %Status
{
    set pContinue = 1
    set path = $piece(pUrl, "?", 1)
    if (path = "/") || (path = "/settings") || (path = "/health") || (path = "/selfcheck") || (path = "/api-docs") || (path = "/openapi.yaml") || ($extract(path, 1, 5) = "/web/") quit $$$OK
    if '##class(MondayRush.Refresh).Wait() {
        set pContinue = 0
        do ..Send(503, {"error": "The numbers are being recalculated after a settings change. Try again in a few seconds.", "state": "recalculating"})
    }
    quit $$$OK
}

// not called Page: %CSP.Page already uses that name to run the request
ClassMethod Home() As %Status
{
    // the one frame the page may show is Sam's phone, the WhatsApp stand-in: on this machine, on this host at
    // port 8089, at the address of the standInUrl setting, or under a path of this host
    return ..SendFile("index.html", "default-src 'self'; img-src 'self' data:; frame-src "_..FrameSources())
}

/// the sources the page may frame. The host name comes from the request, so only plain host name characters pass
ClassMethod FrameSources() As %String [ Private ]
{
    set sources = "'self' http://localhost:8089"
    set host = $piece(%request.GetCgiEnv("HTTP_HOST"), ":", 1)
    if (host '= "") && (host '= "localhost") && ($translate(host, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-") = "") {
        set sources = sources_" http://"_host_":8089 https://"_host_":8089"
    }
    set url = ##class(MondayRush.WhatsAppChannel).StandInUrl()
    if $extract(url, 1) '= "/", url '= "" {
        // the origin of an address: scheme and host
        set origin = $piece(url, "/", 1, 3)
        if sources '[ origin set sources = sources_" "_origin
    }
    return sources
}

ClassMethod Asset(pFile As %String) As %Status
{
    if (pFile [ ",") || '((","_..#ASSETS_",") [ (","_pFile_",")) {
        do ..Send(404, {"error": "No such file."})
        return $$$OK
    }
    return ..SendFile(pFile)
}

ClassMethod SwaggerAsset(pFile As %String) As %Status
{
    if (pFile [ ",") || '((","_..#SWAGGERASSETS_",") [ (","_pFile_",")) {
        do ..Send(404, {"error": "No such file."})
        return $$$OK
    }
    return ..SendFile("swagger-ui/"_pFile)
}

/// the interactive API page. Swagger UI needs inline styles, so its page gets a looser style rule
ClassMethod ApiDocs() As %Status
{
    return ..SendFile("api-docs.html", "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'")
}

/// the OpenAPI file, the same one that is in docs/openapi.yaml
ClassMethod OpenApi() As %Status
{
    return ..SendFile("openapi.yaml")
}

ClassMethod SelfCheckPage() As %Status
{
    return ..SendFile("selfcheck.html")
}

ClassMethod SelfCheckJson() As %Status
{
    try {
        // an answer even when checks fail: 200 with status "fail", so a browser shows the detail
        do ..Send(200, ##class(MondayRush.SelfCheck).Run())
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

ClassMethod SendFile(pName As %String, pPolicy As %String = "default-src 'self'; img-src 'self' data:") As %Status [ Private ]
{
    try {
        set stream = ##class(%Stream.FileCharacter).%New()
        set stream.TranslateTable = "UTF8"
        // a package install keeps the web files somewhere else
        $$$ThrowOnError(stream.LinkToFile($get(^MondayRush("webRoot"), ..#WEBROOT)_pName))
        if stream.Size = 0 {
            do ..Send(404, {"error": "The web files are missing. Run the install script again."})
            return $$$OK
        }
        set kind = $piece(pName, ".", *)
        set %response.ContentType = $case(kind, "html": "text/html", "css": "text/css", "js": "application/javascript", "yaml": "application/yaml")
        set %response.CharSet = "utf-8"
        do %response.SetHeader("Cache-Control", "no-cache")
        // everything the page needs comes from this application
        do %response.SetHeader("Content-Security-Policy", pPolicy)
        do %response.SetHeader("X-Content-Type-Options", "nosniff")
        while 'stream.AtEnd {
            write stream.Read(32000)
        }
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

ClassMethod Settings() As %Status
{
    try {
        do ..Send(200, ..CurrentSettings())
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

// {"asOf": "...", "minDays": 21, "mode": "...", "boundary": "usable"}, any of them. rebuilds cubes when needed
ClassMethod SaveSettings() As %Status
{
    try {
        set body = ..Body()
        if body = "" {
            do ..NoBody()
            return $$$OK
        }
        // the values are saved at once; cubes, issues and the plan are redone in the background
        set sc = ##class(MondayRush.Config).Save(body, 1)
        if $$$ISERR(sc) {
            do ..Send(400, {"error": ($system.Status.GetOneErrorText(sc))})
            return $$$OK
        }
        do ..Send(200, ..CurrentSettings())
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

ClassMethod CurrentSettings() As %DynamicObject [ Private ]
{
    set result = {"asOf": (##class(MondayRush.Config).GetAsOf()), "mode": (##class(MondayRush.Config).GetMode()), "boundary": (##class(MondayRush.Config).GetBoundary())}
    do result.%Set("minDays", ##class(MondayRush.Config).GetMinDays(), "number")
    // ready, recalculating (a change is still being worked in) or failed
    set refresh = ##class(MondayRush.Refresh).Status()
    do result.%Set("state", refresh.state)
    do result.%Set("revision", refresh.revision, "number")
    if refresh.state = "failed" do result.%Set("error", refresh.error)
    return result
}

ClassMethod Health() As %Status
{
    try {
        set counts = {}
        for i = 1:1:$length(..#TABLES, ",") {
            set table = $piece(..#TABLES, ",", i)
            // table name cannot be a parameter (fixed list)
            set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS n FROM SC_Data."_table)
            if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
            do rows.%Next()
            do counts.%Set(table, +rows.%Get("n"), "number")
        }

        set facts = {}
        for i = 1:1:$length(..#CUBES, ",") {
            set cube = $piece(..#CUBES, ",", i)
            set count = ##class(%DeepSee.Utils).%GetCubeFactCount(cube, .sc)
            // null tells "cannot read this cube" apart from "cube is empty"
            if $$$ISERR(sc) { do facts.%Set(cube, "", "null") } else { do facts.%Set(cube, +count, "number") }
        }

        set result = {"status": "ok", "versions": {}}
        do result.versions.%Set("mondayRush", ..#VERSION)
        do result.versions.%Set("supplyChain", ..ScoVersion())
        do result.versions.%Set("iris", $zversion)
        do result.%Set("asOf", ##class(MondayRush.Config).GetAsOf())
        do result.%Set("minDays", ##class(MondayRush.Config).GetMinDays(), "number")
        do result.%Set("rowCounts", counts)
        do result.%Set("cubeFacts", facts)
        do ..Send(200, result)
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

ClassMethod NextLot() As %Status
{
    try {
        set result = ##class(MondayRush.Lots).Next($get(%request.Data("item", 1)),
            $get(%request.Data("asOf", 1)), $get(%request.Data("minDays", 1)), .code, $get(%request.Data("boundary", 1)))
        do ..Send(code, result)
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

ClassMethod ExpiringLots() As %Status
{
    try {
        do ..Send(200, ##class(MondayRush.Lots).Expiring($get(%request.Data("limit", 1))))
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

/// every supplier's delivery slack, or with supplier and days one what-if. Query only: nothing is saved
ClassMethod Slack() As %Status
{
    try {
        set supplier = $get(%request.Data("supplier", 1)), days = $get(%request.Data("days", 1))
        if (supplier = "") && (days = "") {
            set result = ##class(MondayRush.Slack).All(.cached)
            do result.%Set("cached", cached, "boolean")
            do ..Send(200, result)
        } elseif (supplier = "") || (days = "") {
            do ..Send(400, {"error": "Give both supplier and days for one what-if, or neither for every supplier."})
        } else {
            set result = ##class(MondayRush.Slack).WhatIf(supplier, days, .code, .error)
            do ..Send(code, $select(code = 200: result, 1: {"error": (error)}))
        }
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

ClassMethod HoldList() As %Status
{
    try {
        do ..Send(200, ##class(MondayRush.Holds).Report())
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

// {"lotId": "...", "reason": "..."}. Holding a lot twice changes nothing and says alreadyHeld
ClassMethod HoldPlace() As %Status
{
    try {
        set body = ..Body()
        if body = "" {
            do ..NoBody()
            return $$$OK
        }
        set lotId = body.%Get("lotId")
        if (lotId = "") || ($length(lotId) > 100) {
            do ..Send(400, {"error": "Send lotId, the id of the lot, and a reason."})
            return $$$OK
        }
        set result = ##class(MondayRush.Holds).Place(lotId, body.%Get("reason"), .code, .error)
        do ..Send(code, $select(code = 200: result, 1: {"error": (error)}))
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

ClassMethod HoldRelease(pLotId As %String) As %Status
{
    try {
        set result = ##class(MondayRush.Holds).Release(pLotId, .code, .error)
        do ..Send(code, $select(code = 200: result, 1: {"error": (error)}))
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

ClassMethod HoldReleaseAll() As %Status
{
    try {
        set released = [], count = ##class(MondayRush.Holds).Count()
        set impact = ##class(MondayRush.Slack).Impact({"packable": 0, "revenueAtRisk": 0, "rows": []}, {"packable": 0, "revenueAtRisk": 0, "rows": []})
        if count > 0 {
            set before = ##class(MondayRush.Slack).PlanDigest()
            set list = ##class(MondayRush.Holds).List(), iterator = list.%GetIterator()
            while iterator.%GetNext(.key, .item) {
                do released.%Push(item.lotId)
            }
            do ##class(MondayRush.Holds).Clear()
            set impact = ##class(MondayRush.Slack).Impact(before, ##class(MondayRush.Slack).PlanDigest())
            do ##class(MondayRush.ActionSync).AfterChange()
        }
        set result = {"released": (released), "count": (count)}
        do result.%Set("count", count, "number")
        do result.%Set("impact", impact)
        do ..Send(200, result)
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

/// "Mark as reviewed": keeps the plan as it is now, the last ten are kept. Send {}
ClassMethod Reviewed() As %Status
{
    try {
        if ..Body() = "" {
            do ..NoBody()
            return $$$OK
        }
        set snapshot = ##class(MondayRush.Changes).Mark()
        set result = {"savedAt": (snapshot.savedAt), "asOf": (snapshot.asOf)}
        do result.%Set("number", snapshot.number, "number")
        do result.%Set("packable", snapshot.packable, "number")
        do result.%Set("revenueAtRisk", snapshot.revenueAtRisk, "number")
        do result.%Set("actions", snapshot.actions.%Size(), "number")
        do result.%Set("holds", snapshot.holds.%Size(), "number")
        do result.%Set("humidityAlerts", snapshot.humidity.%Size(), "number")
        do result.%Set("kept", ##class(MondayRush.Changes).Count(), "number")
        do ..Send(200, result)
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

/// the plan now against the newest snapshot, or how to make one
ClassMethod ChangesReport() As %Status
{
    try {
        do ..Send(200, ##class(MondayRush.Changes).Report())
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

ClassMethod Orders() As %Status
{
    try {
        set answer = ##class(MondayRush.StoreOrders).Query($get(%request.Data("verdict", 1)), $get(%request.Data("product", 1)), $get(%request.Data("alreadyLate", 1)),
            $get(%request.Data("q", 1)), $get(%request.Data("limit", 1)), $get(%request.Data("offset", 1)), $get(%request.Data("sort", 1)), $get(%request.Data("missesPromise", 1)), $get(%request.Data("ids", 1)), $get(%request.Data("view", 1)), .code, .error)
        do ..Send(code, $select(code = 200: answer, 1: {"error": (error)}))
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

ClassMethod OrderOne(pOrderId As %String) As %Status
{
    try {
        set row = ##class(MondayRush.StoreOrders).Find(##class(MondayRush.StoreOrders).Current(), pOrderId, .matches)
        if row '= "" {
            do ..Send(200, row)
        } elseif matches > 1 {
            do ..Send(400, {"error": ("More than one open order starts with '"_pOrderId_"'. Use more characters of the id.")})
        } else {
            do ..Send(404, {"error": ("There is no open store order '"_pOrderId_"'. It may be shipped already, or the id is not from the list at GET /monday-rush/orders.")})
        }
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

ClassMethod SupplierPerformance() As %Status
{
    try {
        do ..Send(200, ##class(MondayRush.Metrics).SupplierPerformance())
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

ClassMethod KpiSummary() As %Status
{
    try {
        do ..Send(200, ##class(MondayRush.Metrics).Summary())
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

ClassMethod Readiness() As %Status
{
    return ..Plan("readiness")
}

ClassMethod Actions() As %Status
{
    return ..Plan("actions")
}

ClassMethod Briefing() As %Status
{
    return ..Plan("briefing")
}

// query params are what-if only, saved settings stay as they are
ClassMethod Plan(pWhat As %String) As %Status [ Private ]
{
    try {
        set mode = $get(%request.Data("mode", 1))
        set asOf = $get(%request.Data("asOf", 1))
        set minDays = $get(%request.Data("minDays", 1))
        set spread = $get(%request.Data("spread", 1))
        set includePast = $get(%request.Data("includePast", 1))
        if spread = "" set spread = ##class(MondayRush.Config).GetSpread()
        if includePast = "" set includePast = ##class(MondayRush.Config).GetIncludePast()
        if mode = "" set mode = ##class(MondayRush.Config).GetMode()
        if asOf = "" set asOf = ##class(MondayRush.Config).GetAsOf()
        if minDays = "" set minDays = ##class(MondayRush.Config).GetMinDays()

        set problem = $select(
            '##class(MondayRush.Config).IsMode(mode): "mode must be riskAdjusted or promised",
            '##class(MondayRush.Config).IsDate(asOf): "asOf must be a real date written as YYYY-MM-DD",
            '##class(MondayRush.Config).IsDayCount(minDays): "minDays must be a whole number from 0 to 36500",
            '##class(MondayRush.Config).IsSpread(spread): "spread must be weekly or none",
            (includePast '= 0) && (includePast '= 1): "includePast must be 0 or 1",
            1: "")
        if problem '= "" {
            do ..Send(400, {"error": (problem)})
            return $$$OK
        }

        set model = ##class(MondayRush.PlanData).Load(asOf, +minDays, spread, includePast)
        if pWhat = "readiness" {
            set result = ##class(MondayRush.Readiness).Report(model, mode)
        } elseif pWhat = "briefing" {
            set result = ##class(MondayRush.Briefing).Build(model, mode)
        } else {
            set list = ##class(MondayRush.Actions).Build(model, mode)
            set split = ##class(MondayRush.Workflow).Apply(list, $zdateh(asOf, 3))
            set result = {"asOf": (asOf), "mode": (mode), "severityRule": "1 is most critical. Money at stake sets the band (10,000+ is 1, 5,000+ is 2, 1,000+ is 3, 250+ is 4, less is 5); 7 days or fewer until the shortage or due date raises it one step, more than 28 days lowers it one step; nothing at stake stays 5. WRITE_OFF_OR_SELL never goes above 2 and is never listed above a REORDER or EXPEDITE."}
            do result.%Set("minDays", +minDays, "number")
            do result.%Set("count", split.visible.%Size(), "number")
            do result.%Set("actions", split.visible)
            // hidden = dismissed or snoozed
            do result.%Set("hidden", split.hidden)
            // ids still waiting, in the order the briefing would raise them
            set undecided = [], iterator = split.visible.%GetIterator()
            while iterator.%GetNext(.key, .action) {
                if action.decision.state = "undecided" do undecided.%Push(action)
            }
            set order = [], iterator = ##class(MondayRush.Briefing).DecisionOrder(undecided).%GetIterator()
            while iterator.%GetNext(.key, .action) {
                do order.%Push(action.id)
            }
            do result.%Set("decisionOrder", order)
        }
        do ..Send(200, result)
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

ClassMethod SyncActions() As %Status
{
    try {
        do ..Send(200, ##class(MondayRush.ActionSync).Now())
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

ClassMethod Decide(pId As %String) As %Status
{
    try {
        set body = ..Body()
        if body = "" {
            do ..NoBody()
            return $$$OK
        }
        set result = ##class(MondayRush.ActionSync).Decide(pId, body.decision, body.note, body.days, .code, .error)
        if code '= 200 {
            do ..Send(code, {"error": (error)})
            return $$$OK
        }
        do ..Send(200, result)
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

ClassMethod Decisions() As %Status
{
    try {
        set limit = $get(%request.Data("limit", 1))
        if (limit '= "") && '((limit ? 1.3N) && (limit >= 1) && (limit <= ##class(MondayRush.DecisionLog).#KEEP)) {
            do ..Send(400, {"error": ("limit must be a whole number from 1 to "_##class(MondayRush.DecisionLog).#KEEP)})
            return $$$OK
        }
        set list = ##class(MondayRush.DecisionLog).List(+limit)
        do ..Send(200, {"decisions": (list), "count": (list.%Size())})
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

/// the body is optional: {"id": "<action id>"} undoes that action's decision, no body the newest one.
/// The JSON content type is still needed, like for every other POST
ClassMethod Undo() As %Status
{
    try {
        if $zconvert($zstrip($piece(%request.ContentType, ";", 1), "<>W"), "L") '= "application/json" {
            do ..NoBody()
            return $$$OK
        }
        set body = ..Body()
        set id = $select($isobject(body): body.id, 1: "")
        set result = ##class(MondayRush.ActionSync).Undo(id, .code, .error)
        if code '= 200 {
            do ..Send(code, {"error": (error)})
            return $$$OK
        }
        do ..Send(200, result)
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

ClassMethod WeatherLatest() As %Status
{
    try {
        do ..Send(200, ##class(MondayRush.Weather).Latest())
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

ClassMethod WeatherPoll() As %Status
{
    try {
        do ..PollAndReply()
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

ClassMethod WeatherMode() As %Status
{
    try {
        set body = ..Body()
        if body = "" {
            do ..NoBody()
            return $$$OK
        }
        // "source" picks what replay plays; "mode" alone keeps the source as it is
        set sc = $$$OK
        if body.%Get("source") '= "" set sc = ##class(MondayRush.Weather).SetSource(body.%Get("source"))
        if $$$ISOK(sc) && ((body.%Get("mode") '= "") || (body.%Get("source") = "")) set sc = ##class(MondayRush.Weather).SetMode(body.%Get("mode"))
        if $$$ISERR(sc) {
            do ..Send(400, {"error": ($system.Status.GetOneErrorText(sc))})
        } else {
            do ..PollAndReply()
        }
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

// {"locationId": "..."} starts a storm there (first warehouse if left out), {"reset": true} ends it
ClassMethod WeatherStorm() As %Status
{
    try {
        set body = ..Body()
        if body = "" {
            do ..NoBody()
            return $$$OK
        }
        if body.%Get("reset") {
            do ##class(MondayRush.Weather).StopStorm()
        } else {
            set location = body.%Get("locationId")
            if location = "" {
                do ##class(MondayRush.Weather).Warehouses(.sites)
                set location = $order(sites(""))
            }
            set sc = ##class(MondayRush.Weather).StartStorm(location)
            if $$$ISERR(sc) {
                do ..Send(400, {"error": ($system.Status.GetOneErrorText(sc))})
                return $$$OK
            }
        }
        do ..PollAndReply()
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

ClassMethod WhatsAppStatus() As %Status
{
    try {
        do ..Send(200, ##class(MondayRush.WhatsAppChannel).Status())
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

// what is set up for live mode and what is not, without any secret
ClassMethod WhatsAppCheck() As %Status
{
    try {
        do ..Send(200, ##class(MondayRush.WhatsAppCheck).Run())
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

// {"mode": "off|mock|live", "samNumber": "...", "template": "...", "briefingTime": "07:00"}
ClassMethod WhatsAppSettings() As %Status
{
    try {
        set body = ..Body()
        if body = "" {
            do ..NoBody()
            return $$$OK
        }
        set sc = ##class(MondayRush.WhatsAppChannel).Save(body)
        if $$$ISERR(sc) {
            do ..Send(400, {"error": ($system.Status.GetOneErrorText(sc))})
        } else {
            do ..Send(200, ##class(MondayRush.WhatsAppChannel).Status())
        }
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

// send the briefing now
ClassMethod WhatsAppBriefing() As %Status
{
    try {
        if ..Body() = "" {
            do ..NoBody()
            return $$$OK
        }
        set sc = ##class(MondayRush.WhatsAppChannel).SendBriefing()
        if $$$ISERR(sc) {
            do ..Send(400, {"error": ($system.Status.GetOneErrorText(sc))})
        } else {
            do ..Send(200, ##class(MondayRush.WhatsAppChannel).Status())
        }
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

// send the test messages to one number
ClassMethod WhatsAppTest() As %Status
{
    try {
        set body = ..Body()
        if body = "" {
            do ..NoBody()
            return $$$OK
        }
        if body.%GetTypeOf("number") '= "string" {
            do ..Send(400, {"error": "number is a string of digits, country code first, without + and without 00"})
            return $$$OK
        }
        set result = ##class(MondayRush.WhatsAppTest).Run(body.number, body.remember = 1, .status)
        do ..Send(status, result)
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

// the alert check the 10 minute sync runs
ClassMethod WhatsAppAlerts() As %Status
{
    try {
        if ..Body() = "" {
            do ..NoBody()
            return $$$OK
        }
        do ..Send(200, ##class(MondayRush.WhatsAppAlerts).Check())
    } catch ex {
        do ..SendError(ex)
    }
    return $$$OK
}

ClassMethod PollAndReply() [ Private ]
{
    $$$ThrowOnError(##class(MondayRush.Weather).Poll())
    do ..Send(200, ##class(MondayRush.Weather).Latest())
}

// "" unless this is a JSON object sent as JSON. Guessing at an empty body would turn a
// reset into a new storm, and the content type also keeps other sites' forms out
ClassMethod Body() As %DynamicObject [ Private ]
{
    if $zconvert($zstrip($piece(%request.ContentType, ";", 1), "<>W"), "L") '= "application/json" return ""
    try {
        set body = {}.%FromJSON(%request.Content)
    } catch {
        return ""
    }
    if '$isobject(body) || (body.%Extends("%DynamicArray")) return ""
    return body
}

ClassMethod NoBody() [ Private ]
{
    do ..Send(400, {"error": "Send a JSON object with Content-Type: application/json"})
}

ClassMethod ScoVersion() As %String [ Private ]
{
    set version = ##class(SC.Core.Version).GetLatestVersion()
    // SCO hands this back as a stream
    if $isobject(version) {
        do version.Rewind()
        set version = version.Read()
    }
    return $zstrip(version, "<>WC")
}

ClassMethod Send(pCode As %Integer, pBody As %DynamicObject) [ Private ]
{
    set %response.Status = pCode_" "_$case(pCode, 200: "OK", 400: "Bad Request", 404: "Not Found", 503: "Service Unavailable", : "Internal Server Error")
    set %response.ContentType = "application/json"
    set %response.CharSet = "utf-8"
    do pBody.%ToJSON()
}

// log the detail, keep it out of the response
ClassMethod SendError(pException As %Exception.AbstractException) [ Private ]
{
    do pException.Log()
    do ..Send(500, {"error": "The request failed. See the application error log in namespace SC."})
}

}
