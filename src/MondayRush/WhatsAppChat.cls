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

/// "" for anything not understood. pNumber, pDays and pTag only for the decision words
ClassMethod Command(pText As %String, Output pNumber As %Integer, Output pDays As %Integer, Output pTag As %Integer) As %String
{
    set pNumber = "", pDays = "", pTag = ""
    set text = $zconvert($zstrip($translate(pText, $char(9, 10, 13), "   "), "<=>W"), "U")
    set word = $piece(text, " ", 1), count = $length(text, " ")
    if (word = "BRIEF") || (word = "ACTIONS") || (word = "HELP") return $select(count = 1: word, 1: "")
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
        _"APPROVE 1, DISMISS 2, SNOOZE 3 (or SNOOZE 3 7 for 7 days)"_$char(10)
        _"APPROVE 1 L7: only if List 7 is still the current list"_$char(10)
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
    set command = ..Command(pText, .number, .days, .tag)
    if command = "HELP" return ..Help()
    if command = "BRIEF" return ..Briefing(.pList, .pTag)
    if command = "ACTIONS" return ..Actions(.pList, .pTag)
    if command = "" return "Not understood. Reply BRIEF, ACTIONS, APPROVE 1, SNOOZE 1, DISMISS 1 or HELP."
    return ..Decide(pChat, command, number, days, tag)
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
    for i = 0:1:$select(ordered.%Size() < ..#TOP: ordered.%Size(), 1: ..#TOP) - 1 {
        set action = ordered.%Get(i)
        set text = text_$char(10)_(i + 1)_". "_action.title_" (severity "_action.severity_", $"_$fnumber(action.moneyAtStake, ",", 0)_" at stake)"
        do pList.%Push(action.id)
    }
    if pList.%Size() = 0 return "Nothing is waiting on you."
    set pTag = ..NewTag()
    return text_$char(10)_..Footer(pTag)
}

ClassMethod Decide(pChat As %String, pCommand As %String, pNumber As %Integer, pDays As %Integer, pTag As %Integer = "") As %String
{
    set id = ..Resolve(pChat, pNumber, .sentAt, .size, .current)
    if size = 0 return "No list has been sent yet. Reply ACTIONS or BRIEF first. Numbers refer to the last list sent here."
    // the number was read from another list, so it may mean another action by now
    if (pTag '= "") && (pTag '= current) return "The list changed, nothing was done. The current one:"_$char(10)_..Current(pChat)
    if id = "" return "There is no number "_pNumber_" in List "_current_". It has 1 to "_size_"."
    set decision = $zconvert(pCommand, "L")
    set result = ##class(MondayRush.ActionSync).Decide(id, decision, "By WhatsApp", pDays, .code, .error)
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
