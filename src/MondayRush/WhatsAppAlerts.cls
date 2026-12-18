/// One short message when the 10 minute sync meets a severity 1 action or a humidity alert
/// that has not been sent yet. Sent again only after its level changed.
Class MondayRush.WhatsAppAlerts
{

Parameter TOP = 5;

ClassMethod Check() As %DynamicObject
{
    if ##class(MondayRush.WhatsAppChannel).Mode() = "off" return {"sent": 0, "reason": "the channel is off"}
    // the task and a manual run must not both send the same thing
    lock +^MondayRush("whatsapp", "alerts"):60
    if '$test return {"sent": 0, "reason": "another check is running"}
    try {
        set result = ..CheckLocked()
    } catch ex {
        lock -^MondayRush("whatsapp", "alerts")
        throw ex
    }
    lock -^MondayRush("whatsapp", "alerts")
    return result
}

ClassMethod CheckLocked() As %DynamicObject [ Private ]
{
    set actions = ##class(MondayRush.ActionSync).Current(.asOfDay)
    set split = ##class(MondayRush.Workflow).Apply(actions, asOfDay)
    set items = ..Collect(split.visible, ##class(MondayRush.HumidityAlert).Open())
    set due = ..Due(items)

    set text = "Monday Rush alert, "_$zdate(asOfDay, 3)_":", ids = [], picked = [], numbered = 0, started = []
    set requests = ##class(MondayRush.WhatsAppChannel).DecisionRequests()
    set iterator = due.%GetIterator()
    while iterator.%GetNext(.key, .item) {
        if item.action '= "" {
            // with decision requests on, an action gets a card and its own follow up instead of a line
            if requests {
                do started.%Push(item)
                continue
            }
            // the rest stay unmarked and go out with the next sync
            continue:(numbered >= ..#TOP)
            set numbered = numbered + 1
            set text = text_$char(10)_numbered_". "_item.text
            do ids.%Push(item.action)
        } else {
            set text = text_$char(10)_item.text
        }
        do picked.%Push(item)
    }
    set begun = 0, iterator = started.%GetIterator()
    while iterator.%GetNext(.key, .item) {
        if $$$ISOK(##class(MondayRush.WhatsAppDecisionRules).Start(item.action)) {
            do ..Mark([(item)])
            set begun = begun + 1
        }
    }
    if picked.%Size() = 0 {
        if begun = 0 return {"sent": 0, "reason": "nothing new"}
        return {"sent": (begun), "decisionRequests": (begun)}
    }
    set tag = ""
    if numbered > 0 {
        set tag = ##class(MondayRush.WhatsAppChat).NewTag()
        set text = text_$char(10)_##class(MondayRush.WhatsAppChat).Footer(tag)
    }

    set sc = ##class(MondayRush.WhatsAppChannel).Deliver("alert", text, ids, tag)
    if $$$ISERR(sc) return {"sent": 0, "reason": ($system.Status.GetOneErrorText(sc))}
    do ..Mark(picked)
    set result = {}
    do result.%Set("sent", picked.%Size() + begun, "number")
    return result
}

/// for the checks: forgets what was already sent, so the next sync treats every severity 1 action as new
ClassMethod ForgetSent() As %Status
{
    kill ^MondayRush("whatsapp", "sent", "live")
    return $$$OK
}

/// severity 1 actions still waiting, plus open humidity alerts. also forgets what no longer applies
ClassMethod Collect(pActions As %DynamicArray, pHumidity As %DynamicArray, pScope As %String = "live") As %DynamicArray
{
    set items = [], iterator = pActions.%GetIterator()
    while iterator.%GetNext(.key, .action) {
        if action.severity '= 1 {
            // dropping out of severity 1 counts as a change, so coming back is news again
            if $data(^MondayRush("whatsapp", "sent", pScope, action.id)) set ^MondayRush("whatsapp", "sent", pScope, action.id) = action.severity
            continue
        }
        continue:(action.decision.state '= "undecided")
        set item = {"key": (action.id), "action": (action.id), "level": "1",
            "text": (action.title_" ($"_$fnumber(action.moneyAtStake, ",", 0)_" at stake)")}
        do items.%Push(item)
    }
    set iterator = pHumidity.%GetIterator()
    while iterator.%GetNext(.key, .alert) {
        set name = "humidity:"_alert.locationId
        set open(name) = ""
        set percent = alert.%Get("humidity")
        set item = {"key": (name), "action": "", "level": (alert.level),
            "text": ("Humidity "_alert.level_" at "_alert.locationId_$select(percent = "": "", 1: ": "_percent_"%")_". Check the soft goods there.")}
        do items.%Push(item)
    }
    // a closed humidity alert that opens again is a new one
    set name = "humidity:"
    for {
        set name = $order(^MondayRush("whatsapp", "sent", pScope, name))
        quit:(name'?1"humidity:".E)
        if '$data(open(name)) kill ^MondayRush("whatsapp", "sent", pScope, name)
    }
    return items
}

ClassMethod Due(pItems As %DynamicArray, pScope As %String = "live") As %DynamicArray
{
    set due = [], iterator = pItems.%GetIterator()
    while iterator.%GetNext(.key, .item) {
        if $get(^MondayRush("whatsapp", "sent", pScope, item.key)) '= item.level do due.%Push(item)
    }
    return due
}

ClassMethod Mark(pItems As %DynamicArray, pScope As %String = "live")
{
    set iterator = pItems.%GetIterator()
    while iterator.%GetNext(.key, .item) {
        set ^MondayRush("whatsapp", "sent", pScope, item.key) = item.level
    }
}

}
