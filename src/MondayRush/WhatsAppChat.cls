/// What Sam can type and what comes back. A number always means a line of the list last
/// sent to that chat, kept in ^MondayRush, so "APPROVE 2" cannot drift when the plan moves.
Class MondayRush.WhatsAppChat
{

Parameter TOP = 5;

// a template value is kept to this, and shows only this many actions
Parameter TEMPLATELIMIT = 1000;

Parameter TEMPLATETOP = 3;

// the page snoozes for the same number of days
Parameter SNOOZEDAYS = 3;

Parameter LOGLINES = 5;

Parameter GONE = "That action is no longer on the list.";

/// "" for anything not understood. pNumber, pDays and pTag only for the decision words
ClassMethod Command(pText As %String, Output pNumber As %Integer, Output pDays As %Integer, Output pTag As %Integer, Output pArgument As %String) As %String
{
    set pNumber = "", pDays = "", pTag = "", pArgument = ""
    set text = $zconvert($zstrip($translate(pText, $char(9, 10, 13), "   "), "<=>W"), "U")
    set word = $piece(text, " ", 1), count = $length(text, " ")
    if (word = "BRIEF") || (word = "ACTIONS") || (word = "HELP") || (word = "CHANGES") || (word = "ORDERS") || (word = "UNDO") || (word = "LOG") return $select(count = 1: word, 1: "")
    // what-if and holds take free text, so a missing or odd argument gets its own friendly answer
    if (word = "WHATIF") || (word = "HOLD") || (word = "RELEASE") || (word = "ORDER") {
        set pArgument = $zstrip($extract(text, $length(word) + 2, *), "<>W")
        return word
    }
    if (word '= "APPROVE") && (word '= "SNOOZE") && (word '= "DISMISS") return ""
    set number = $piece(text, " ", 2)
    if '((number ? 1.2N) && (number > 0)) return ""
    // an L7 at the end names the list the number was read from
    set tag = ""
    if (count > 2) && ($piece(text, " ", count) ? 1"L"1.9N) {
        set tag = +$extract($piece(text, " ", count), 2, *), count = count - 1
    }
    set days = ""
    if count > 2 {
        // only a snooze takes a second number
        set days = $piece(text, " ", 3)
        if (word '= "SNOOZE") || (count > 3) || '((days ? 1.3N) && (days >= 1) && (days <= 365)) return ""
    }
    set pNumber = +number, pTag = tag
    if word = "SNOOZE" set pDays = $select(days = "": ..#SNOOZEDAYS, 1: +days)
    return word
}

ClassMethod Help() As %String
{
    return "Monday Rush commands:"_$char(10)
        _"BRIEF: the Monday briefing"_$char(10)
        _"ACTIONS: the top "_..#TOP_" actions, numbered"_$char(10)
        _"CHANGES: what is different since the plan was last marked as reviewed"_$char(10)
        _"APPROVE 1, DISMISS 2, SNOOZE 3 (or SNOOZE 3 7 for 7 days)"_$char(10)
        _"APPROVE 1 L7: only if List 7 is still the current list"_$char(10)
        _"ORDERS: which waiting store orders ship now, ship later or are blocked"_$char(10)
        _"ORDER 6b5b39c2: one order, its verdict and why"_$char(10)
        _"WHATIF Ribbon 3: what happens to the plan if that supplier runs 3 days late"_$char(10)
        _"HOLD 7af6f84a: stop using a lot, RELEASE 7af6f84a: use it again"_$char(10)
        _"UNDO: take back the last decision, from the phone or the page"_$char(10)
        _"LOG: the last "_..#LOGLINES_" decisions"_$char(10)
        _"MENU: the top "_..#TOP_" actions as a list to tap, NEXT: the list again after a decision"_$char(10)
        _"HELP: this text"_$char(10)
        _"Numbers refer to the list last sent to this chat."
}

/// the last lines of every message that numbers actions. the tag must come last
ClassMethod Footer(pTag As %Integer) As %String
{
    return "Reply APPROVE 1, SNOOZE 1 or DISMISS 1. Numbers refer to this list."_$char(10)_"List "_pTag
}

/// a new number for a list about to be written
ClassMethod NewTag() As %Integer
{
    return $increment(^MondayRush("whatsapp", "tag"))
}

/// pList: the action ids the reply numbers, or "" when it numbers nothing new. pTag goes with it
ClassMethod Handle(pChat As %String, pText As %String, Output pList As %DynamicArray, Output pTag As %Integer) As %String
{
    set pList = "", pTag = ""
    // a settings change is still being worked in: answer from the new figures, not the old
    do ##class(MondayRush.Refresh).Wait()
    set command = ..Command(pText, .number, .days, .tag, .argument)
    if command = "HELP" return ..Help()
    if command = "CHANGES" return ..Changes()
    if command = "ORDERS" return ..Orders()
    if command = "UNDO" return ..Undo()
    if command = "LOG" return ..Log()
    if command = "ORDER" return ..Order(argument)
    if command = "WHATIF" return ..WhatIf(argument)
    if command = "HOLD" return ..Hold(argument)
    if command = "RELEASE" return ..Release(argument)
    if command = "BRIEF" return ..Briefing(.pList, .pTag)
    if command = "ACTIONS" return ..Actions(.pList, .pTag)
    if command = "" return "Not understood. Reply BRIEF, ACTIONS, CHANGES, ORDERS, ORDER, APPROVE 1, SNOOZE 1, DISMISS 1, UNDO, LOG, WHATIF, HOLD or HELP."
    return ..Decide(pChat, command, number, days, tag)
}

/// The commands that work with buttons and lists: MENU, START and NEXT, and the action id forms
/// ACTION:id, APPROVE:id, DISMISS:id and SNOOZE:id:days (also typed as APPROVE id). 1 when pText is one
/// of them, then pReply is {"kind": "text", "text": ...}, {"kind": "buttons", ...} or {"kind": "list", ...}.
/// Anything else, including every command with a list number, is left to Handle
ClassMethod Interactive(pChat As %String, pText As %String, Output pReply As %DynamicObject) As %Boolean
{
    set pReply = ""
    if '..Parse(pText, .word, .id, .days) return 0
    do ##class(MondayRush.Refresh).Wait()
    if (word = "MENU") || (word = "START") || (word = "NEXT") {
        set pReply = ..Menu()
    } elseif word = "ACTION" {
        set pReply = ..Card(id)
    } else {
        set pReply = ..DecideById(id, word, days)
    }
    return 1
}

/// the word, the action id and the days of the forms Interactive takes
ClassMethod Parse(pText As %String, Output pWord As %String, Output pId As %String, Output pDays As %String) As %Boolean
{
    set pWord = "", pId = "", pDays = ""
    set text = $zstrip($translate(pText, $char(9, 10, 13), "   "), "<=>W")
    set first = $piece(text, " ", 1), upper = $zconvert(first, "U")
    if (text = first) && ((upper = "MENU") || (upper = "START") || (upper = "NEXT")) {
        set pWord = upper
        return 1
    }
    if first [ ":" {
        set word = $zconvert($piece(first, ":", 1), "U")
        if '..TakesId(word) return 0
        set rest = $extract(text, $length($piece(first, ":", 1)) + 2, *), parts = $length(rest, ":")
        set pWord = word
        if (word = "SNOOZE") && (parts > 1) && ($piece(rest, ":", parts) ? 1.9N) {
            set pDays = $piece(rest, ":", parts), pId = $piece(rest, ":", 1, parts - 1)
        } else {
            set pId = rest
        }
        return 1
    }
    // typed: the id has a dash in it, a list number never does
    set count = $length(text, " ")
    if (upper = "ACTION") || '..TakesId(upper) || (count < 2) || (count > $select(upper = "SNOOZE": 3, 1: 2)) return 0
    if $piece(text, " ", 2) '[ "-" return 0
    set pWord = upper, pId = $piece(text, " ", 2)
    if count = 3 {
        if '($piece(text, " ", 3) ? 1.9N) return 0
        set pDays = $piece(text, " ", 3)
    }
    return 1
}

ClassMethod TakesId(pWord As %String) As %Boolean [ Private ]
{
    return (pWord = "ACTION") || (pWord = "APPROVE") || (pWord = "DISMISS") || (pWord = "SNOOZE")
}

ClassMethod TextReply(pText As %String) As %DynamicObject [ Private ]
{
    set reply = {"kind": "text"}
    do reply.%Set("text", pText, "string")
    return reply
}

/// the actions that wait for a decision, in the order of the briefing
ClassMethod Waiting(Output pAsOfDay As %Integer) As %DynamicArray
{
    set actions = ##class(MondayRush.ActionSync).Current(.pAsOfDay)
    set split = ##class(MondayRush.Workflow).Apply(actions, pAsOfDay)
    set undecided = [], iterator = split.visible.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        if action.decision.state = "undecided" do undecided.%Push(action)
    }
    return ##class(MondayRush.Briefing).DecisionOrder(undecided)
}

/// the top actions as a list message, one row each. Choosing a row sends ACTION:id
ClassMethod Menu() As %DynamicObject
{
    set ordered = ..Waiting(.asOfDay)
    if ordered.%Size() = 0 return ..TextReply("Nothing is waiting on you.")
    set rows = [], count = $select(ordered.%Size() < ..#TOP: ordered.%Size(), 1: ..#TOP)
    for i = 0:1:count - 1 {
        set action = ordered.%Get(i)
        do rows.%Push({"id": ("ACTION:"_action.id), "title": (..RowTitle(action)), "description": (..RowDescription(action))})
    }
    set reply = {"kind": "list", "header": "Top actions", "label": "Choose", "section": "Top actions", "rows": (rows)}
    do reply.%Set("body", "Top actions at "_$zdate(asOfDay, 3)_". Choose one to read it and decide.", "string")
    return reply
}

/// a short verb and the product or supplier, cut at a word to the 24 characters a row title may have
ClassMethod RowTitle(pAction As %DynamicObject) As %String
{
    set title = pAction.title, type = pAction.type, name = "", verb = ""
    if type = "REORDER" {
        set verb = "Order", name = $piece($piece(title, " ", 3, *), " (PART", 1)
    } elseif type = "EXPEDITE" {
        set verb = "Rush", name = $piece($piece(title, " ", 2, *), " (PART", 1)
    } elseif type = "USE_FIRST" {
        set verb = "Use first", name = $piece($piece(title, "Use ", 2), " lot expiring", 1)
    } elseif type = "WRITE_OFF_OR_SELL" {
        set verb = "Sell", name = $piece($piece(title, "surplus ", 2), " (PART", 1)
    } elseif type = "LATE_SHIPMENT" {
        set verb = "Call", name = $piece($piece(title, " from ", 2), " are past", 1)
    }
    // the pack size in brackets is not worth the room
    set name = $zstrip($piece(name, " (", 1), "<>W")
    if (verb = "") || (name = "") return ..Shorten(title, 24)
    return ..Shorten(verb_" "_name, 24)
}

/// quantity, value and urgency in the 72 characters a row description may have
ClassMethod RowDescription(pAction As %DynamicObject) As %String
{
    set type = pAction.type, links = pAction.links, quantity = ""
    if type = "REORDER" {
        set quantity = $piece($piece(pAction.title, " ", 2), " ", 1)_" units"
    } elseif type = "LATE_SHIPMENT" {
        set quantity = ..Count(links.shipmentIds.%Size(), "shipment")
    } elseif type = "EXPEDITE" {
        set quantity = ..Count(links.poIds.%Size(), "delivery", "deliveries")
    } elseif (type = "USE_FIRST") || (type = "WRITE_OFF_OR_SELL") {
        set quantity = ..Count(links.lotUids.%Size(), "lot")
    }
    set days = pAction.daysUntil
    set when = $select(days = 0: "due today", days < 0: -days_" days late", days = 1: "due in 1 day", 1: "due in "_days_" days")
    set text = $select(quantity = "": "", 1: quantity_", ")_"$"_$fnumber(pAction.moneyAtStake, ",", 0)_", "_when_", severity "_pAction.severity
    return ..Shorten(text, 72)
}

ClassMethod Count(pCount As %Integer, pOne As %String, pMany As %String = "") As %String
{
    return pCount_" "_$select(pCount = 1: pOne, pMany '= "": pMany, 1: pOne_"s")
}

/// one action as reply buttons: what it is, why, when to decide, and the three decisions
ClassMethod Card(pId As %String) As %DynamicObject
{
    set actions = ##class(MondayRush.ActionSync).Current(.asOfDay)
    set found = "", iterator = actions.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        if action.id = pId set found = action
    }
    if found = "" return ..TextReply(..#GONE)
    if ##class(MondayRush.Workflow).DecisionFor(pId, asOfDay).state '= "undecided" return ..TextReply("That action has a decision already. Reply UNDO to take it back.")
    set body = found.title
    if found.%IsDefined("explain") set body = body_$char(10)_"Why: "_..Shorten(found.explain.why, 300)
    if found.decideByText '= "" set body = body_$char(10)_"Decide by: "_..Shorten(found.decideByText, 200)
    set reply = {"kind": "buttons"}
    do reply.%Set("body", body, "string")
    do reply.%Set("footer", "Severity "_found.severity_", $"_$fnumber(found.moneyAtStake, ",", 0)_" at stake", "string")
    do reply.%Set("buttons", [{"id": ("APPROVE:"_pId), "title": "Approve"}, {"id": ("SNOOZE:"_pId_":1"), "title": "Snooze 1 day"}, {"id": ("DISMISS:"_pId), "title": "Dismiss"}])
    return reply
}

/// a decision by action id: the confirmation of the number forms, then Undo and Next action buttons
ClassMethod DecideById(pId As %String, pCommand As %String, pDays As %String) As %DynamicObject
{
    set decision = $zconvert(pCommand, "L"), days = ""
    if decision = "snooze" {
        set days = $select(pDays = "": ..#SNOOZEDAYS, 1: pDays)
        if '((days ? 1.3N) && (days >= 1) && (days <= 365)) return ..TextReply("Days must be a whole number from 1 to 365.")
    }
    set result = ##class(MondayRush.ActionSync).Decide(pId, decision, "By WhatsApp", days, .code, .error, "phone")
    if code = 404 return ..TextReply(..#GONE)
    if code '= 200 return ..TextReply("Not done: "_error)
    if decision = "snooze" {
        set done = "Snoozed until "_result.decision.until
    } else {
        set done = $select(decision = "approve": "Approved", 1: "Dismissed")
    }
    set issue = ##class(MondayRush.Workflow).IssueStatus(pId)
    set reply = {"kind": "buttons"}
    do reply.%Set("body", done_": "_result.title_"."_$char(10)_$select(issue = "": "It has no SCO issue.", 1: "SCO issue MR-"_pId_" is now '"_issue_"'."), "string")
    do reply.%Set("buttons", [{"id": "UNDO", "title": "Undo"}, {"id": "NEXT", "title": "Next action"}])
    return reply
}

/// one line: what was taken back, or why nothing was
ClassMethod Undo() As %String
{
    set result = ##class(MondayRush.ActionSync).Undo("", .code, .error)
    if code '= 200 return error
    return result.message
}

/// the last decisions, newest first, one line each. Times are UTC
ClassMethod Log() As %String
{
    set list = ##class(MondayRush.DecisionLog).List(..#LOGLINES)
    if list.%Size() = 0 return "No decisions yet."
    set text = "Last decisions (UTC):", iterator = list.%GetIterator()
    while iterator.%GetNext(.key, .entry) {
        set text = text_$char(10)_$extract(entry.time, 12, 16)_" "_$zconvert(entry.decision, "W")_", "_..Shorten(entry.action, 60)_" ("_entry.channel_")"_$select(entry.undone: ", undone", 1: "")
    }
    return text
}

/// two or three lines: what is different since the plan was last marked as reviewed
ClassMethod Changes() As %String
{
    set report = ##class(MondayRush.Changes).Report()
    if 'report.hasSnapshot return "No review has been saved yet. Press Mark as reviewed on the Monday page, then ask again."
    return report.summary
}

/// the store order desk in three or four lines
ClassMethod Orders() As %String
{
    set summary = ##class(MondayRush.StoreOrders).Current().summary
    set verdicts = summary.verdicts
    set text = "Store orders on "_..Day(summary.asOf)_": "_$fnumber(summary.orders, ",")_" open, "_..Dollars(summary.revenue)_"."_$char(10)
        _"Ships now "_$fnumber(verdicts.%Get("SHIPS_NOW").orders, ",")_", ships later "_$fnumber(verdicts.%Get("SHIPS_WHEN").orders, ",")_", blocked "_$fnumber(verdicts.%Get("BLOCKED").orders, ",")_"."_$char(10)
        _$fnumber(summary.alreadyLate.orders, ",")_" already late, "_$fnumber(summary.missPromise.orders, ",")_" will miss their promise."
    set top = summary.topBlockedParts.%Get(0)
    if top '= "" {
        set text = text_$char(10)_"Holding most back: "_top.name_" ("_$fnumber(top.orders, ",")_" orders, "_..Dollars(top.revenue)_")."
    }
    return text_$char(10)_"ORDER <id> explains one."
}

/// "ORDER 6b5b39c2": the verdict of one order, its ship date and the reason
ClassMethod Order(pArgument As %String) As %String
{
    set example = "Send ORDERS for the counts, or ORDER and the first 6 or more characters of an order id."
    if pArgument = "" return example
    set row = ##class(MondayRush.StoreOrders).Find(##class(MondayRush.StoreOrders).Current(), pArgument, .matches)
    if row = "" {
        if matches > 1 return "More than one open order starts with that. Send more characters of the id."
        return "I do not know an open order '"_$zconvert(pArgument, "L")_"'. It may be shipped already. "_example
    }
    set verdict = row.verdict
    set head = "Order "_$extract(row.orderId, 1, 8)_", "_$select(row.customer '= "": row.customer, 1: row.customerId)_": "
        _$case(verdict, "SHIPS_NOW": "ships now", "SHIPS_WHEN": "ships "_..Day(row.shipDate), : "blocked")_"."
    set text = head_$char(10)_"Promised "_..Day(row.promiseDate)_$select(row.alreadyLate: " (already late)", row.missesPromise: " (it will miss that)", 1: "")_"."
    if verdict = "SHIPS_WHEN" {
        set text = text_$char(10)_"Waiting for "_$select(row.supplier '= "": "a delivery from "_row.supplier, 1: "a delivery")_"."
    } elseif verdict = "BLOCKED" {
        set text = text_$char(10)_row.limitingPartName_" is short by "_$fnumber(row.shortfall, ",")_" units, even with every open delivery."
    } else {
        set text = text_$char(10)_"Every part is in usable stock today."
    }
    return text
}

/// "WHATIF Ribbon 3": the supplier is everything before the last word, the days that word
ClassMethod WhatIf(pArgument As %String) As %String
{
    set example = "Try WHATIF Ribbon 3 (a supplier name or id, then 0 to "_##class(MondayRush.Slack).#MAXDAYS_" days)."
    set days = $piece(pArgument, " ", $length(pArgument, " "))
    set name = $zstrip($piece(pArgument, " ", 1, $length(pArgument, " ") - 1), "<>W")
    if (pArgument = "") || (name = "") return example
    if '((days ? 1.2N) && (days <= ##class(MondayRush.Slack).#MAXDAYS)) return "Days must be a whole number from 0 to "_##class(MondayRush.Slack).#MAXDAYS_". "_example
    set result = ##class(MondayRush.Slack).WhatIf(name, days, .code, .error)
    if code '= 200 return $select(code = 404: "I do not know a supplier called '"_$zconvert(name, "W")_"'. "_example, 1: error)
    set text = result.name_" "_result.days_" day"_$select(result.days = 1: "", 1: "s")_" late: "_$fnumber(result.packable, ",")_" of "
        _$fnumber(result.planned, ",")_" baskets can be packed (now "_$fnumber(result.packableToday, ",")_", "_..Signed(result.change)_")."
    set first = result.firstFailingBasket
    if first = "" return text_$char(10)_"No basket gets worse."
    return text_$char(10)_"Revenue at risk "_..Dollars(result.revenueAtRisk)_" ("_..Signed(result.revenueChange, "$")_")."
        _$char(10)_"First to fail: "_first.basket_" on "_..Day(first.needDate)_", short of "_first.limitingPartName_"."
}

/// "HOLD 7af6f84a": the lot may be named by the first characters of its id
ClassMethod Hold(pArgument As %String) As %String
{
    set found = ..FindLot(pArgument, "HOLD")
    if $extract(found, 1, 4) '= "LOT:" return found
    set result = ##class(MondayRush.Holds).Place($extract(found, 5, *), "By WhatsApp", .code, .error, .already)
    if code '= 200 return "Not done: "_error
    return ..HoldAnswer(result, $select(already: " was already on hold.", 1: " is on hold."), 1)
}

ClassMethod Release(pArgument As %String) As %String
{
    set found = ..FindLot(pArgument, "RELEASE")
    if $extract(found, 1, 4) '= "LOT:" return found
    set result = ##class(MondayRush.Holds).Release($extract(found, 5, *), .code, .error)
    if code = 404 return "That lot is not on hold."
    if code '= 200 return "Not done: "_error
    return ..HoldAnswer(result, " is released.", 0)
}

/// two lines: which lot, and what the plan does now
ClassMethod HoldAnswer(pResult As %DynamicObject, pEnding As %String, pShowFailure As %Boolean) As %String
{
    set impact = pResult.impact, change = impact.basketsChange
    set text = "Lot "_$extract(pResult.lotId, 1, 8)_" ("_pResult.partName_", "_$fnumber(pResult.quantity, ",")_" units)"_pEnding_$char(10)
    if change = 0 return text_"The plan does not change: "_$fnumber(impact.packableAfter, ",")_" baskets can be packed."
    set text = text_"Plan "_..Signed(change)_" baskets, now "_$fnumber(impact.packableAfter, ",")_" ("_..Signed(impact.revenueNewlyAtRisk, "$")_" revenue at risk)."
    if pShowFailure && (impact.firstFailingBasket '= "") set text = text_" First to fail: "_impact.firstFailingBasket.basket_" on "_..Day(impact.firstFailingBasket.needDate)_"."
    return text
}

/// "LOT:<id>" for one lot, or the sentence to send back
ClassMethod FindLot(pArgument As %String, pWord As %String) As %String [ Private ]
{
    if pArgument = "" return "Say which lot: "_pWord_" 7af6f84a (the first characters of its id are enough)."
    set id = ##class(MondayRush.Holds).Resolve($zconvert(pArgument, "L"))
    if id = "?" return "More than one lot starts with '"_pArgument_"'. Type a few more characters of the id."
    if id = "" return "I cannot find a lot starting with '"_pArgument_"'. Use at least 6 characters of its id, as shown on the Monday page."
    return "LOT:"_id
}

/// +12 or -12, with a sign even for zero left plain; pUnit "$" for money
ClassMethod Signed(pNumber As %Numeric, pUnit As %String = "") As %String
{
    set sign = $select(pNumber < 0: "-", pNumber > 0: "+", 1: "")
    set size = $select(pNumber < 0: -pNumber, 1: pNumber)
    return sign_$select(pUnit = "$": "$"_$fnumber(size, ",", 0), 1: $fnumber(size, ","))
}

/// 2026-12-29 as 29 Dec 2026
ClassMethod Day(pIsoDate As %String) As %String
{
    return $zdate($zdateh(pIsoDate, 3), 2)
}

ClassMethod Dollars(pNumber As %Numeric) As %String
{
    return "$"_$fnumber(pNumber, ",", 0)
}

/// same text as GET /briefing
ClassMethod Briefing(Output pList As %DynamicArray, Output pTag As %Integer) As %String
{
    set pTag = ""
    set asOf = ##class(MondayRush.Config).GetAsOf()
    set model = ##class(MondayRush.PlanData).Load(asOf, ##class(MondayRush.Config).GetMinDays())
    set briefing = ##class(MondayRush.Briefing).Build(model, ##class(MondayRush.Config).GetMode())
    set pList = [], iterator = briefing.needsDecision.%GetIterator()
    while iterator.%GetNext(.key, .item) {
        do pList.%Push(item.id)
    }
    if pList.%Size() = 0 return briefing.text
    set pTag = ..NewTag()
    return briefing.text_$char(10)_..Footer(pTag)
}

/// the briefing for a template: one line, the top few actions, under the limit
ClassMethod ShortBriefing(Output pList As %DynamicArray, Output pTag As %Integer) As %String
{
    set asOf = ##class(MondayRush.Config).GetAsOf()
    set model = ##class(MondayRush.PlanData).Load(asOf, ##class(MondayRush.Config).GetMinDays())
    set briefing = ##class(MondayRush.Briefing).Build(model, ##class(MondayRush.Config).GetMode())
    set pList = [], titles = [], iterator = briefing.needsDecision.%GetIterator()
    while iterator.%GetNext(.key, .item) {
        quit:pList.%Size()>=..#TEMPLATETOP
        do pList.%Push(item.id)
        do titles.%Push(item.title)
    }
    set pTag = $select(pList.%Size() = 0: "", 1: ..NewTag())
    return ..TemplateText(asOf, titles, pTag)
}

ClassMethod TemplateText(pAsOf As %String, pTitles As %DynamicArray, pTag As %Integer) As %String
{
    set head = "Monday briefing "_pAsOf_":"
    set tail = " Reply BRIEF for the full list."_$select(pTag = "": "", 1: " List "_pTag)
    set count = pTitles.%Size()
    if count > ..#TEMPLATETOP set count = ..#TEMPLATETOP
    if count = 0 return head_" nothing is waiting on you."_tail
    // each action gets an equal share of the room, so one long title cannot push out the rest
    set share = (..#TEMPLATELIMIT - $length(head) - $length(tail)) \ count - 5
    set text = head
    for i = 0:1:count - 1 {
        set text = text_" "_(i + 1)_". "_..Shorten(pTitles.%Get(i), share)_";"
    }
    return text_tail
}

/// cut at a word, with dots, when pText is longer than pLength
ClassMethod Shorten(pText As %String, pLength As %Integer) As %String
{
    set text = $translate(pText, $char(10, 13, 9), "   ")
    if $length(text) <= pLength return text
    set cut = $extract(text, 1, pLength - 3)
    if $length(cut, " ") > 1 set cut = $piece(cut, " ", 1, $length(cut, " ") - 1)
    return cut_"..."
}

ClassMethod Actions(Output pList As %DynamicArray, Output pTag As %Integer) As %String
{
    set pTag = ""
    set actions = ##class(MondayRush.ActionSync).Current(.asOfDay)
    set split = ##class(MondayRush.Workflow).Apply(actions, asOfDay)
    set undecided = [], iterator = split.visible.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        if action.decision.state = "undecided" do undecided.%Push(action)
    }
    set ordered = ##class(MondayRush.Briefing).DecisionOrder(undecided)
    set pList = [], text = "Top actions at "_$zdate(asOfDay, 3)_":"
    set count = $select(ordered.%Size() < ..#TOP: ordered.%Size(), 1: ..#TOP)
    if count = 0 return "Nothing is waiting on you."
    set pTag = ..NewTag()
    set footer = $char(10)_..Footer(pTag)
    // the plain list first, then a one-line reason under each action for as long as the whole message stays under the limit
    for i = 0:1:count - 1 {
        set action = ordered.%Get(i)
        set line(i) = (i + 1)_". "_action.title_" (severity "_action.severity_", $"_$fnumber(action.moneyAtStake, ",", 0)_" at stake)"
        set why(i) = $select(action.%IsDefined("explain"): $char(10)_"Why: "_action.explain.why, 1: "")
        do pList.%Push(action.id)
        set length = $get(length) + 1 + $length(line(i))
    }
    set length = length + $length(text) + $length(footer)
    for i = 0:1:count - 1 {
        if (why(i) '= "") && ((length + $length(why(i))) '> ..#TEMPLATELIMIT) {
            set line(i) = line(i)_why(i), length = length + $length(why(i))
        }
        set text = text_$char(10)_line(i)
    }
    return text_footer
}

ClassMethod Decide(pChat As %String, pCommand As %String, pNumber As %Integer, pDays As %Integer, pTag As %Integer = "") As %String
{
    set id = ..Resolve(pChat, pNumber, .sentAt, .size, .current)
    if size = 0 return "No list has been sent yet. Reply ACTIONS or BRIEF first. Numbers refer to the last list sent here."
    // the number was read from another list, so it may mean another action by now
    if (pTag '= "") && (pTag '= current) return "The list changed, nothing was done. The current one:"_$char(10)_..Current(pChat)
    if id = "" return "There is no number "_pNumber_" in List "_current_". It has 1 to "_size_"."
    set decision = $zconvert(pCommand, "L")
    set result = ##class(MondayRush.ActionSync).Decide(id, decision, "By WhatsApp", pDays, .code, .error, "phone", pNumber)
    if code = 404 return "Number "_pNumber_" is no longer in the action list. Reply ACTIONS for a new one."
    if code '= 200 return "Not done: "_error
    if decision = "snooze" {
        set done = "Snoozed until "_result.decision.until
    } else {
        set done = $select(decision = "approve": "Approved", 1: "Dismissed")
    }
    set issue = ##class(MondayRush.Workflow).IssueStatus(id)
    return done_" ("_pNumber_"): "_result.title_"."_$char(10)
        _$select(issue = "": "It has no SCO issue.", 1: "SCO issue MR-"_id_" is now '"_issue_"'.")_$char(10)
        _"Numbers still refer to List "_current_"."
}

/// the list the numbers point at now, written out again under its own tag
ClassMethod Current(pChat As %String) As %String
{
    set $listbuild(sentAt, ids, tag) = ^MondayRush("whatsapp", "list", pChat)
    set actions = ##class(MondayRush.ActionSync).Current(.asOfDay)
    set iterator = actions.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        set title(action.id) = action.title
    }
    set text = ""
    for i = 1:1:$listlength(ids) {
        set text = text_i_". "_$get(title($list(ids, i)), "(no longer in the action list)")_$char(10)
    }
    return text_..Footer(tag)
}

ClassMethod Remember(pChat As %String, pIds As %DynamicArray, pTag As %Integer)
{
    set ids = "", iterator = pIds.%GetIterator()
    while iterator.%GetNext(.key, .id) {
        set ids = ids_$listbuild(id)
    }
    set ^MondayRush("whatsapp", "list", pChat) = $listbuild($extract($zdatetime($ztimestamp, 3), 1, 16)_" UTC", ids, pTag)
}

/// the action id behind a number, "" when there is none. pSize 0 = no list at all
ClassMethod Resolve(pChat As %String, pNumber As %Integer, Output pSentAt As %String, Output pSize As %Integer, Output pTag As %Integer) As %String
{
    set pSentAt = "", pSize = 0, pTag = ""
    if '$data(^MondayRush("whatsapp", "list", pChat), stored) return ""
    set pSentAt = $list(stored, 1), ids = $list(stored, 2), pTag = $listget(stored, 3)
    set pSize = $listlength(ids)
    if (pNumber < 1) || (pNumber > pSize) return ""
    return $list(ids, pNumber)
}

}
