/// What the decision process (MondayRush.WhatsAppDecision) asks of Monday Rush: the settings, whether the
/// action still waits, and the messages it sends. Kept out of the process so each part can be tried alone.
Class MondayRush.WhatsAppDecisionRules
{

/// starts the process for one action. It returns at once, the process runs on its own
ClassMethod Start(pActionId As %String) As %Status
{
    set request = ##class(MondayRush.WhatsAppDecisionRequest).%New()
    set request.ActionId = pActionId
    set sc = ##class(Ens.Director).CreateBusinessService(##class(MondayRush.WhatsAppChannel).#GATE, .gate)
    return:$$$ISERR(sc) sc
    return gate.ProcessInput(request)
}

/// seconds from the card to the reminder
ClassMethod ReminderSeconds() As %Integer
{
    set channel = "MondayRush.WhatsAppChannel"
    set seconds = $classmethod(channel, "ReminderSeconds")
    return $select(seconds > 0: seconds, 1: $classmethod(channel, "ReminderMinutes") * 60)
}

/// seconds from the card to the escalation
ClassMethod EscalateSeconds() As %Integer
{
    set channel = "MondayRush.WhatsAppChannel"
    set seconds = $classmethod(channel, "EscalateSeconds")
    return $select(seconds > 0: seconds, 1: $classmethod(channel, "EscalateMinutes") * 60)
}

/// the second wait: what is left between the reminder and the escalation, at least one second
ClassMethod SecondSeconds() As %Integer
{
    set left = ..EscalateSeconds() - ..ReminderSeconds()
    return $select(left > 1: left, 1: 1)
}

ClassMethod DeputyNumber() As %String
{
    return ##class(MondayRush.WhatsAppChannel).DeputyNumber()
}

/// the action as the plan has it now, or "" when it is no longer in the plan
ClassMethod Find(pActionId As %String, Output pAsOfDay As %Integer) As %DynamicObject
{
    set actions = ##class(MondayRush.ActionSync).Current(.pAsOfDay)
    set iterator = actions.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        if action.id = pActionId return action
    }
    return ""
}

/// 1 while nobody has decided: not approved, dismissed or snoozed, on the page, by API or by phone
ClassMethod StillWaiting(pActionId As %String) As %Boolean
{
    set action = ..Find(pActionId, .asOfDay)
    if action = "" return 0
    return ##class(MondayRush.Workflow).DecisionFor(pActionId, asOfDay).state = "undecided"
}

/// What the process does at a wake-up. pStage is start, first (after the first wait) or second.
/// card, remind, deputy or nobody go on, stop ends it at once and nothing is sent
ClassMethod Decide(pStage As %String, pActionId As %String, pDeputy As %String) As %String
{
    if '..StillWaiting(pActionId) return "stop"
    if pStage = "start" return "card"
    if pStage = "first" return "remind"
    return $select(pDeputy '= "": "deputy", 1: "nobody")
}

/// the card of the menu, sent to Sam. "" when the action has been decided meanwhile
ClassMethod CardRequest(pActionId As %String) As MondayRush.WhatsApp.ButtonsRequest
{
    set card = ##class(MondayRush.WhatsAppChat).Card(pActionId)
    if card.kind '= "buttons" return ""
    set request = ##class(MondayRush.WhatsApp.ButtonsRequest).%New()
    set request.To = ##class(MondayRush.WhatsAppChannel).SamNumber()
    set request.Body = card.body, request.Footer = card.footer
    set titles = "", iterator = card.buttons.%GetIterator()
    while iterator.%GetNext(.key, .button) {
        do request.ButtonIds.Insert(button.id)
        do request.ButtonTitles.Insert(button.title)
        set titles = titles_$select(titles = "": "", 1: ", ")_button.title
    }
    do ##class(MondayRush.WhatsAppChannel).Log("out", card.body_" [buttons: "_titles_"]", "decision request: card")
    return request
}

ClassMethod ReminderRequest(pActionId As %String) As MondayRush.WhatsApp.TextRequest
{
    set action = ..Find(pActionId)
    set request = ##class(MondayRush.WhatsApp.TextRequest).%New()
    set request.To = ##class(MondayRush.WhatsAppChannel).SamNumber()
    set request.Text = "Reminder: "_action.title_" is still waiting for your decision. Reply "_..Replies(pActionId)_"."
    do ##class(MondayRush.WhatsAppChannel).Log("out", request.Text, "decision request: reminder")
    return request
}

ClassMethod DeputyRequest(pActionId As %String) As MondayRush.WhatsApp.TextRequest
{
    set action = ..Find(pActionId)
    set request = ##class(MondayRush.WhatsApp.TextRequest).%New()
    set request.To = ..DeputyNumber()
    set request.Text = "Sam has not decided yet: "_action.title_" (severity "_action.severity_", $"_$fnumber(action.moneyAtStake, ",", 0)_" at stake). Reply "_..Replies(pActionId)_"."
    do ##class(MondayRush.WhatsAppChannel).Log("out", request.Text, "decision request: deputy")
    return request
}

/// what a person can answer with, by action id
ClassMethod Replies(pActionId As %String) As %String
{
    return "APPROVE:"_pActionId_", SNOOZE:"_pActionId_":1 or DISMISS:"_pActionId
}

/// no deputy to ask: a line in the channel log and in the trace of the process
ClassMethod NoDeputy(pActionId As %String) As %String
{
    set action = ..Find(pActionId)
    set text = "Nobody decided "_$select(action = "": pActionId, 1: action.title)_" and no deputy number is set, so nobody else was asked."
    do ##class(MondayRush.WhatsAppChannel).Log("out", text, "decision request: ended")
    return text
}

ClassMethod Done(pActionId As %String, pLast As %String) As %String
{
    return "Decision request for "_pActionId_" ended: "_$case(pLast, "stop": "decided or gone, nothing more sent", "remind": "reminder sent", "deputy": "deputy asked", "nobody": "no deputy", : "finished")
}

}
