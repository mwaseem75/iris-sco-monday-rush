/// One humidity issue per location, opened, updated and closed from the readings.
/// A KPI with issueKpi on would raise one issue per matching record, i.e. per reading,
/// so the issue is written directly with a fixed uid per location.
Class MondayRush.HumidityAlert
{

// demo thresholds
Parameter WARNING = 75;

Parameter CRITICAL = 85;

// also the business process name in the production
Parameter PROCESS = "MondayRush.HumidityAnalysis";

ClassMethod Level(pHumidity) As %String
{
    return $select(pHumidity = "": "", pHumidity >= ..#CRITICAL: "critical", pHumidity >= ..#WARNING: "warning", 1: "")
}

ClassMethod Source(pScope As %String = "live") As %String
{
    return "MondayRush-weather"_$select(pScope = "live": "", 1: "-"_pScope)
}

ClassMethod Uid(pLocation As %String, pScope As %String = "live") As %String
{
    return "MR-HUMIDITY-"_$select(pScope = "live": "", 1: pScope_"-")_pLocation
}

// tests use their own scope and get no analysis run
ClassMethod Update(pLocation As %String, pHumidity, pTime As %String = "", pReadingSource As %String = "", pScope As %String = "live")
{
    lock +^MondayRush("humidity", pScope, pLocation):30
    if '$test throw ##class(%Exception.General).%New("Humidity", , , "alert for "_pLocation_" is locked")
    try {
        set issue = ..Find(..Uid(pLocation, pScope))
        set level = ..Level(pHumidity)
        if level '= "" {
            do ..Raise(issue, pLocation, pHumidity, level, pTime, pReadingSource, pScope)
        } elseif $isobject(issue) && (issue.status '= "closed") {
            set issue.status = "closed", issue.resolutionType = "noLongerValid"
            set issue.resolutionNote = "Humidity back to "_pHumidity_"%, below the warning level of "_..#WARNING_"%."
            set issue.closeTime = $zdatetime($ztimestamp, 3)
            $$$ThrowOnError(issue.%Save())
            kill ^MondayRush("humidity", "now", pScope, pLocation)
        }
    } catch ex {
        lock -^MondayRush("humidity", pScope, pLocation)
        throw ex
    }
    lock -^MondayRush("humidity", pScope, pLocation)
}

ClassMethod Raise(pIssue, pLocation As %String, pHumidity, pLevel As %String, pTime As %String, pReadingSource As %String, pScope As %String) [ Private ]
{
    set ^MondayRush("humidity", "now", pScope, pLocation) = $listbuild(pHumidity, pLevel)
    // our 1 = critical, 2 = warning, stored SCO's way round
    set severity = ##class(MondayRush.Workflow).ScoSeverity($select(pLevel = "critical": 1, 1: 2))
    set wasOpen = $isobject(pIssue) && (pIssue.status '= "closed")
    set levelChanged = 'wasOpen || (pIssue.severity '= severity)
    if '$isobject(pIssue) {
        set pIssue = ##class(SC.Data.Issue).%New()
        set pIssue.uid = ..Uid(pLocation, pScope)
    }
    set title = $zconvert($extract(pLevel), "U")_$extract(pLevel, 2, *)_" humidity at "_pLocation
    set detail = "Why: humidity "_pHumidity_"% at "_pLocation_" ("_pTime_" UTC, "_pReadingSource_"). Demo thresholds: warning "_..#WARNING_", critical "_..#CRITICAL_"."
        _$char(10)_"Owner: Warehouse lead"_$char(10)_"Links: location "_pLocation
    // nothing new: leave the record alone
    return:(wasOpen&&(pIssue.issueData=detail)&&(pIssue.severity=severity))

    set pIssue.description = title, pIssue.issueData = $extract(detail, 1, 512)
    set pIssue.severity = severity, pIssue.urgency = severity
    set pIssue.status = "open", pIssue.source = ..Source(pScope), pIssue.triggerType = "API"
    set pIssue.triggerObjectId = ..Source(pScope), pIssue.issueCategory = "HUMIDITY"
    set pIssue.impactedObjectType = "Location", pIssue.impactedObjectId = pLocation
    set pIssue.resolutionType = "", pIssue.resolutionNote = "", pIssue.resolutionUser = "", pIssue.closeTime = ""
    $$$ThrowOnError(pIssue.%Save())

    // analyse again only when it opens or changes level, not on every poll
    if levelChanged && (pScope = "live") do ..RequestAnalysis(pIssue)
}

// asks SCO to run our process; a failure here must not lose the alert itself
ClassMethod RequestAnalysis(pIssue As %RegisteredObject) [ Private ]
{
    try {
        // same method the REST call runs: it makes the analysis row and then dispatches.
        // IssueUtil.runIssueAnalysis alone sends row id 0
        set reply = ##class(SC.Core.API.KPI.IssueApiImpl).RunIssueAnalysis(pIssue.uid, {"processName": (..#PROCESS)}, .code)
        // keep SCO's last answer, a refused request is otherwise silent
        set ^MondayRush("humidity", "analysis", pIssue.uid) = $listbuild($zdatetime($ztimestamp, 3), code, $select($isobject(reply) && reply.%Extends("%DynamicAbstractObject"): $extract(reply.%ToJSON(), 1, 300), 1: ""))
    } catch ex {
        do ex.Log()
    }
}

ClassMethod Find(pUid As %String) As %RegisteredObject [ Private ]
{
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID FROM SC_Data.Issue WHERE uid = ?", pUid)
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
    if 'rows.%Next() return ""
    return ##class(SC.Data.Issue).%OpenId(rows.%Get("ID"))
}

ClassMethod IsOpen(pLocation As %String, pScope As %String = "live") As %Boolean
{
    set issue = ..Find(..Uid(pLocation, pScope))
    return $isobject(issue) && (issue.status '= "closed")
}

// [{locationId, humidity, level}] for every open humidity issue
ClassMethod Open(pScope As %String = "live") As %DynamicArray
{
    set list = []
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT impactedObjectId AS location FROM SC_Data.Issue WHERE source = ? AND status <> ? ORDER BY impactedObjectId",
        ..Source(pScope), "closed")
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
    while rows.%Next() {
        set location = rows.%Get("location")
        set now = $get(^MondayRush("humidity", "now", pScope, location), $listbuild("", "warning"))
        set item = {"locationId": (location), "level": ($list(now, 2))}
        do item.%Set("humidity", $list(now, 1))
        do list.%Push(item)
    }
    return list
}

// called by the BPL: fills the analysis row SCO made for this run
ClassMethod WriteAnalysis(pIssueId As %String, pAnalysisId As %String, pProcess As %String) As %Status
{
    // the request carries the uid on a manual run, a row id from SCO's scheduler
    if pIssueId?1.N {
        set issue = ##class(SC.Data.Issue).%OpenId(pIssueId, , .sc)
        return:$$$ISERR(sc) sc
    } else {
        set issue = ..Find(pIssueId)
        if '$isobject(issue) return $$$ERROR($$$GeneralError, "no issue "_pIssueId)
    }
    set analysis = ##class(SC.Core.Data.Internal.IssueAnalysis).%OpenId(pAnalysisId, , .sc)
    return:$$$ISERR(sc) sc
    do ..Describe(issue.impactedObjectId, .cause, .impact, .lots)
    set analysis.processName = pProcess
    set analysis.severity = issue.severity, analysis.urgency = issue.severity
    set analysis.rootCauseAnalysis = cause, analysis.impactAnalysis = impact, analysis.supportingData = lots
    set analysis.recommendation = "Warehouse lead: check dryness where soft goods sit, and pack the soonest-expiring lots first."
    set analysis.status = "completed"
    return analysis.%Save()
}

// damp-sensitive stock at the location and the baskets it feeds, from the readiness plan.
// which parts count is a demo list, see Config. 512 chars each
ClassMethod Describe(pLocation As %String, Output pCause As %String, Output pImpact As %String, Output pLots As %String)
{
    set asOf = ##class(MondayRush.Config).GetAsOf(), asOfDay = $zdateh(asOf, 3)
    set model = ##class(MondayRush.PlanData).Load(asOf, ##class(MondayRush.Config).GetMinDays())
    set report = ##class(MondayRush.Readiness).Report(model, ##class(MondayRush.Config).GetMode())

    set count = 0, units = 0, iterator = model.lots.%GetIterator()
    while iterator.%GetNext(.key, .lot) {
        continue:((lot.%Get("location")'=pLocation)||##class(MondayRush.PlanRules).IsBefore(lot.expires,asOfDay))
        continue:('##class(MondayRush.Readiness).IsDampSensitive(model, lot.part))
        set count = count + 1, units = units + lot.quantity, parts(lot.part) = ""
        set bySoonest(lot.expires, lot.uid) = $listbuild(lot.part, lot.quantity)
    }
    set now = $get(^MondayRush("humidity", "now", "live", pLocation), $listbuild("", ""))
    set pCause = "Humidity "_$list(now, 1)_"% at "_pLocation_" is at or above the demo warning level of "_..#WARNING_"% (critical "_..#CRITICAL_"%)."

    set fed = 0, shortList = "", iterator = report.baskets.%GetIterator()
    while iterator.%GetNext(.key, .basket) {
        set uses = 0, components = model.bom.%Get(basket.productId).%GetIterator()
        while components.%GetNext(.index, .component) {
            if $data(parts(component.part)) set uses = 1
        }
        continue:('uses)
        set fed = fed + 1
        if basket.shortfall > 0 set shortList = shortList_$select(shortList = "": "", 1: ", ")_basket.name_" ("_basket.shortfall_" short)"
    }
    set expiry = $order(bySoonest("")), first = "none"
    if expiry '= "" {
        set uid = $order(bySoonest(expiry, "")), data = bySoonest(expiry, uid)
        set first = $extract(expiry, 1, 10)_" ("_model.parts.%Get($list(data, 1)).name_")"
    }
    set partCount = 0, part = ""
    for {
        set part = $order(parts(part))
        quit:part=""
        set partCount = partCount + 1
    }
    set text = count_" unexpired damp-sensitive lots there, "_$fnumber(units, ",")_" units of "_partCount_" parts; soonest expiry "_first
        _". Their parts feed "_fed_" baskets"_$select(shortList = "": ".", 1: "; short in the plan: "_shortList_".")
    set pImpact = $select($length(text) > 512: $extract(text, 1, 509)_"...", 1: text)

    set pLots = "Soonest damp-sensitive lots:", expiry = "", full = 0
    for {
        set expiry = $order(bySoonest(expiry))
        quit:((expiry="")||full)
        set uid = ""
        for {
            set uid = $order(bySoonest(expiry, uid), 1, data)
            quit:uid=""
            set entry = " "_$extract(uid, 1, 8)_" "_$list(data, 1)_" x"_$list(data, 2)_" exp "_$extract(expiry, 1, 10)_";"
            if ($length(pLots) + $length(entry)) > 512 {
                set full = 1
                quit
            }
            set pLots = pLots_entry
        }
    }
}

}
