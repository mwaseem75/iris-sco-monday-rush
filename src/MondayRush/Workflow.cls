/// Sam's decisions plus the SCO issue copy of the action list. Writes SCO's Issue class
/// directly (same records the REST API makes) so no password is stored. Tests use their own pScope.
Class MondayRush.Workflow
{

Parameter MAXISSUES = 25;

// surplus stock must not push the shortages out of the issue list
Parameter MAXWRITEOFFS = 5;

Parameter LASTISSUESEVERITY = 3;

// no login of our own yet
Parameter WHO = "Sam";

Parameter APPROVEDSTATUS = "workflow action triggered";

ClassMethod Source(pScope As %String = "live") As %String
{
    return "MondayRush"_$select(pScope = "live": "", 1: "-"_pScope)
}

ClassMethod IssueUid(pActionId As %String, pScope As %String = "live") As %String
{
    return "MR-"_$select(pScope = "live": "", 1: pScope_"-")_pActionId
}

// SCO: higher = more severe (Workbench: 3+ High, 2 Medium, <=1 Low).
// ours is the reverse, so flip 1..3
ClassMethod ScoSeverity(pSeverity As %Integer) As %Integer
{
    return 4 - pSeverity
}

/// the status of the SCO issue of an action, "" when it has none
ClassMethod IssueStatus(pActionId As %String, pScope As %String = "live") As %String
{
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT status FROM SC_Data.Issue WHERE uid = ?", ..IssueUid(pActionId, pScope))
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
    return $select(rows.%Next(): rows.%Get("status"), 1: "")
}

ClassMethod Apply(pActions As %DynamicArray, pAsOfDay As %Integer, pScope As %String = "live") As %DynamicObject
{
    set visible = [], hidden = []
    set iterator = pActions.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        set decision = ..DecisionFor(action.id, pAsOfDay, pScope)
        do action.%Set("decision", decision)
        if (decision.state = "dismissed") || (decision.state = "snoozed") {
            do hidden.%Push(action)
        } else {
            do visible.%Push(action)
            do action.%Set("rank", visible.%Size(), "number")
        }
    }
    return {"visible": (visible), "hidden": (hidden)}
}

ClassMethod DecisionFor(pActionId As %String, pAsOfDay As %Integer, pScope As %String = "live") As %DynamicObject
{
    if '$data(^MondayRush("decision", pScope, pActionId), stored) return {"state": "undecided"}
    set $listbuild(state, who, at, note, until) = stored
    // a snooze is over on its end date
    if (state = "snoozed") && (pAsOfDay >= until) {
        return {"state": "undecided", "snoozeEnded": ($zdate(until, 3)), "note": (note)}
    }
    set decision = {"state": (state), "by": (who), "at": (at), "note": (note)}
    if state = "snoozed" do decision.%Set("until", $zdate(until, 3))
    return decision
}

// snooze days count from asOf ("today" for the plan). reset = undo
ClassMethod Record(pActionId As %String, pDecision As %String, pNote As %String, pDays As %String, pAsOfDay As %Integer, pScope As %String = "live") As %Status
{
    if pDecision = "reset" {
        kill ^MondayRush("decision", pScope, pActionId)
        return $$$OK
    }
    set state = $case(pDecision, "approve": "approved", "dismiss": "dismissed", "snooze": "snoozed", : "")
    if state = "" return $$$ERROR($$$GeneralError, "decision must be approve, dismiss, snooze or reset")
    set until = ""
    if state = "snoozed" {
        if '((pDays ? 1.3N) && (pDays >= 1) && (pDays <= 365)) return $$$ERROR($$$GeneralError, "snooze needs days, a whole number from 1 to 365")
        set until = pAsOfDay + pDays
    }
    set at = $translate($zdatetime($ztimestamp, 3), " ", "T")_"Z"
    // leave room for the lead-in within 512 chars
    set ^MondayRush("decision", pScope, pActionId) = $listbuild(state, ..#WHO, at, $extract(pNote, 1, 300), until)
    return $$$OK
}

// pActions = full list for saved settings. idempotent
ClassMethod Sync(pActions As %DynamicArray, pAsOfDay As %Integer, pScope As %String = "live") As %DynamicObject
{
    // two syncs at once could both create the same issue
    lock +^MondayRush("sync", pScope):30
    if '$test throw ##class(%Exception.StatusException).CreateFromStatus($$$ERROR($$$GeneralError, "Another sync is still running"))
    try {
        set result = ..SyncLocked(pActions, pAsOfDay, pScope)
    } catch ex {
        lock -^MondayRush("sync", pScope)
        throw ex
    }
    lock -^MondayRush("sync", pScope)
    return result
}

ClassMethod SyncLocked(pActions As %DynamicArray, pAsOfDay As %Integer, pScope As %String) As %DynamicObject [ Private ]
{
    // decisions for ids missing from this list stay stored: the other planning mode may
    // bring the action back, and Sam should not have to decide twice
    set split = ..Apply(pActions, pAsOfDay, pScope)
    do ..Choose(split, .chosen, .why)
    set count = 0, leftOut = []
    set iterator = pActions.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        if $data(chosen(action.id)) {
            set count = count + 1
            set target(..IssueUid(action.id, pScope)) = action
        } else {
            set item = {"id": (action.id), "reason": (why(action.id))}
            do item.%Set("severity", action.severity, "number")
            do leftOut.%Push(item)
        }
    }
    set iterator = pActions.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        set byUid(..IssueUid(action.id, pScope)) = action
    }

    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID, uid FROM SC_Data.Issue WHERE source = ?", ..Source(pScope))
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
    while rows.%Next() {
        set existing(rows.%Get("uid")) = rows.%Get("ID")
    }

    set created = 0, updated = 0, closed = 0, unchanged = 0
    set uid = ""
    for {
        set uid = $order(target(uid), 1, action)
        quit:uid=""
        kill fields
        do ..OpenFields(action, pScope, .fields)
        if $data(existing(uid), rowId) {
            set issue = ##class(SC.Data.Issue).%OpenId(rowId, , .sc)
            $$$ThrowOnError(sc)
            if ..Differs(issue, .fields) {
                do ..Write(issue, .fields)
                set updated = updated + 1
            } else {
                set unchanged = unchanged + 1
            }
        } else {
            set issue = ##class(SC.Data.Issue).%New()
            set issue.uid = uid
            do ..Write(issue, .fields)
            set created = created + 1
        }
    }

    set uid = ""
    for {
        set uid = $order(existing(uid), 1, rowId)
        quit:uid=""
        continue:($data(target(uid)))
        set issue = ##class(SC.Data.Issue).%OpenId(rowId, , .sc)
        $$$ThrowOnError(sc)
        kill fields
        do ..CloseFields($get(byUid(uid)), .fields)
        if '..Differs(issue, .fields) {
            set unchanged = unchanged + 1
            continue
        }
        set wasOpen = (issue.status '= "closed")
        if wasOpen set issue.closeTime = $zdatetime($ztimestamp, 3)
        do ..Write(issue, .fields)
        if wasOpen { set closed = closed + 1 } else { set updated = updated + 1 }
    }

    set result = {}
    do result.%Set("created", created, "number")
    do result.%Set("updated", updated, "number")
    do result.%Set("closed", closed, "number")
    do result.%Set("unchanged", unchanged, "number")
    do result.%Set("openIssues", count, "number")
    do result.%Set("leftOut", leftOut)
    return result
}

// approved first. write-offs capped, largest value wins
ClassMethod Choose(pSplit As %DynamicObject, Output pChosen, Output pWhy) [ Private ]
{
    set iterator = pSplit.hidden.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        set pWhy(action.id) = $select(action.decision.state = "dismissed": "dismissed", 1: "snoozed until "_action.decision.until)
    }

    set iterator = pSplit.visible.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        if action.severity > ..#LASTISSUESEVERITY {
            set pWhy(action.id) = "severity "_action.severity_" is below the issue limit"
            continue
        }
        set first = (action.decision.state '= "approved")
        if action.type = "WRITE_OFF_OR_SELL" {
            set writeOff(first, -action.moneyAtStake, action.id) = ""
        } else {
            set other(first, action.rank, action.id) = ""
        }
    }

    set used = 0, node = ""
    for first = 0, 1 {
        set money = ""
        for {
            set money = $order(writeOff(first, money))
            quit:money=""
            set id = ""
            for {
                set id = $order(writeOff(first, money, id))
                quit:id=""
                if used < ..#MAXWRITEOFFS {
                    set used = used + 1, pChosen(id) = ""
                } else {
                    set pWhy(id) = "only the "_..#MAXWRITEOFFS_" largest write-offs get an issue"
                }
            }
        }
    }
    for first = 0, 1 {
        set rank = ""
        for {
            set rank = $order(other(first, rank))
            quit:rank=""
            set id = ""
            for {
                set id = $order(other(first, rank, id))
                quit:id=""
                if used < ..#MAXISSUES {
                    set used = used + 1, pChosen(id) = ""
                } else {
                    set pWhy(id) = "all "_..#MAXISSUES_" issue places are taken"
                }
            }
        }
    }
}

ClassMethod OpenFields(pAction As %DynamicObject, pScope As %String, Output pFields) [ Private ]
{
    set approved = (pAction.decision.state = "approved")
    set pFields("description") = ..Cut(pAction.title, 128)
    set pFields("issueData") = ..Detail(pAction)
    set pFields("severity") = ..ScoSeverity(pAction.severity)
    set pFields("status") = $select(approved: ..#APPROVEDSTATUS, 1: "open")
    set pFields("source") = ..Source(pScope)
    set pFields("triggerType") = "API"
    set pFields("triggerObjectId") = ..Source(pScope)
    set pFields("issueCategory") = pAction.type
    do ..Impacted(pAction, .objectType, .objectId)
    set pFields("impactedObjectType") = objectType
    set pFields("impactedObjectId") = objectId
    set pFields("resolutionType") = ""
    set pFields("resolutionUser") = $select(approved: ..#WHO, 1: "")
    set pFields("resolutionNote") = $select(
        approved: ..Cut("Approved by "_..#WHO_", waiting for delivery. "_pAction.decision.note, 512),
        1: "")
}

// pAction empty = action is gone
ClassMethod CloseFields(pAction, Output pFields) [ Private ]
{
    set pFields("status") = "closed"
    set pFields("resolutionType") = "noLongerValid"
    set pFields("resolutionUser") = ""
    set note = "No longer in the Monday Rush action list."
    if $isobject(pAction) {
        set decision = pAction.decision
        if decision.state = "dismissed" {
            set pFields("resolutionType") = "manual", pFields("resolutionUser") = ..#WHO
            set note = "Dismissed by "_..#WHO_". "_decision.note
        } elseif decision.state = "snoozed" {
            set pFields("resolutionType") = "manual", pFields("resolutionUser") = ..#WHO
            set note = "Snoozed by "_..#WHO_" until "_decision.until_". "_decision.note
        } else {
            set note = "Still listed, but no longer among the actions that get an issue."
        }
    }
    set pFields("resolutionNote") = ..Cut(note, 512)
}

ClassMethod Differs(pIssue As %RegisteredObject, ByRef pFields) As %Boolean [ Private ]
{
    set name = ""
    for {
        set name = $order(pFields(name), 1, value)
        quit:name=""
        if $property(pIssue, name) '= value return 1
    }
    return 0
}

ClassMethod Write(pIssue As %RegisteredObject, ByRef pFields) [ Private ]
{
    set name = ""
    for {
        set name = $order(pFields(name), 1, value)
        quit:name=""
        set $property(pIssue, name) = value
    }
    if pIssue.status '= "closed" set pIssue.closeTime = ""
    $$$ThrowOnError(pIssue.%Save())
}

ClassMethod Impacted(pAction As %DynamicObject, Output pType As %String, Output pId As %String) [ Private ]
{
    set links = pAction.links
    if pAction.type = "USE_FIRST" {
        set pType = "ProductInventory", pId = links.lotUids.%Get(0)
    } elseif pAction.type = "LATE_SHIPMENT" {
        set pType = "Supplier", pId = links.supplierIds.%Get(0)
    } else {
        set pType = "Product", pId = links.part
    }
}

// 512 char limit, so most important first: why, owner/due, links, numbers that fit
ClassMethod Detail(pAction As %DynamicObject) As %String
{
    set text = "Why: "_..Cut(pAction.why, 250)_$char(10)
        _"Owner: "_pAction.suggestedOwner_" | Due: "_pAction.dueDate_" | Severity "_pAction.severity_" of 5, 1 is most critical"
    set links = pAction.links, parts = ""
    if links.part '= "" set parts = "part "_links.part
    for pair = "poIds:PO", "supplierIds:supplier", "shipmentIds:shipment", "lotUids:lot" {
        set list = links.%Get($piece(pair, ":", 1))
        continue:(list.%Size()=0)
        set parts = parts_$select(parts = "": "", 1: "; ")_$piece(pair, ":", 2)_" "_list.%Get(0)
        if list.%Size() > 1 set parts = parts_" (+"_(list.%Size() - 1)_")"
    }
    set text = ..Cut(text_$char(10)_"Links: "_parts, 512)

    set separator = $char(10)_"Numbers: ", iterator = pAction.evidence.%GetIterator()
    while iterator.%GetNext(.name, .value, .type) {
        continue:((type'="number")&&'((type="string")&&(value?4N1"-"2N1"-"2N)))
        set piece = separator_name_"="_value
        continue:(($length(text)+$length(piece))>512)
        set text = text_piece, separator = "; "
    }
    return text
}

ClassMethod Cut(pText As %String, pLength As %Integer) As %String [ Private ]
{
    if $length(pText) <= pLength return pText
    return $extract(pText, 1, pLength - 3)_"..."
}

}
