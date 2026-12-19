/// Business process for the WhatsApp channel: answers what Sam types and sends what
/// Monday Rush pushes. Everything goes out through the WhatsApp operation.
Class MondayRush.WhatsAppCommands Extends Ens.BusinessProcess
{

Method OnRequest(pRequest As Ens.Request, Output pResponse As Ens.Response) As %Status
{
    set pResponse = ##class(Ens.Response).%New()
    if ##class(MondayRush.WhatsAppChannel).Mode() = "off" return $$$ERROR($$$GeneralError, "The WhatsApp channel is off")
    if pRequest.%IsA("MondayRush.WhatsApp.InboundMessage") return ..Answer(pRequest)
    if pRequest.%IsA("MondayRush.WhatsAppOutbound") return ..Push(pRequest)
    if pRequest.%IsA("MondayRush.WhatsAppTestRequest") return ..Test(pRequest.Number)
    return $$$ERROR($$$GeneralError, "Unexpected request "_pRequest.%ClassName(1))
}

Method Answer(pMessage As MondayRush.WhatsApp.InboundMessage) As %Status
{
    do ##class(MondayRush.WhatsAppChannel).Log("in", $select((pMessage.Type = "text") || (pMessage.Text '= ""): pMessage.Text, 1: "["_pMessage.Type_"]"), "received")
    set list = "", tag = "", reply = ""
    try {
        // buttons, lists and action ids first, then the commands with list numbers
        if ##class(MondayRush.WhatsAppChat).Interactive(pMessage.From, pMessage.Text, .reply) {
            set text = ""
        } else {
            set text = ##class(MondayRush.WhatsAppChat).Handle(pMessage.From, pMessage.Text, .list, .tag)
        }
    } catch ex {
        do ex.Log()
        set reply = "", text = "That did not work. Please try again or use the Monday page."
    }
    if $isobject(reply) return ..SendReply(pMessage.From, reply)
    set sc = ..Send(pMessage.From, text, 0)
    // only a list that reached the phone may take over the numbers
    if $$$ISOK(sc), $isobject(list), tag '= "" do ##class(MondayRush.WhatsAppChat).Remember(pMessage.From, list, tag)
    return sc
}

Method Push(pRequest As MondayRush.WhatsAppOutbound) As %Status
{
    set number = ##class(MondayRush.WhatsAppChannel).SamNumber()
    set sc = ..Send(number, pRequest.Text, 1)
    if $$$ISOK(sc), pRequest.ActionIds.Count() > 0 {
        set list = []
        for i = 1:1:pRequest.ActionIds.Count() do list.%Push(pRequest.ActionIds.GetAt(i))
        do ##class(MondayRush.WhatsAppChat).Remember(number, list, pRequest.ListTag)
    }
    return sc
}

/// the test messages of the page: one short text, then a card with three buttons. In live mode one message,
/// the template when there is one
Method Test(pNumber As %String) As %Status
{
    if ##class(MondayRush.WhatsAppChannel).Mode() = "live" {
        return ..Send(pNumber, ##class(MondayRush.WhatsAppTest).#TEXT, 1)
    }
    set sc = ..Send(pNumber, ##class(MondayRush.WhatsAppTest).#TEXT, 0)
    return:$$$ISERR(sc) sc
    // the ids belong to no action, a tap on them answers that the action is not on the list
    set card = {"kind": "buttons", "body": "This is how a decision card looks. Tap a button to see the answer.", "footer": "Test card", "buttons": []}
    do card.buttons.%Push({"id": "APPROVE:TEST", "title": "Approve"})
    do card.buttons.%Push({"id": "SNOOZE:TEST:1", "title": "Snooze 1 day"})
    do card.buttons.%Push({"id": "DISMISS:TEST", "title": "Dismiss"})
    return ..SendReply(pNumber, card)
}

/// an answer from WhatsAppChat.Interactive: text, reply buttons or a list
Method SendReply(pTo As %String, pReply As %DynamicObject) As %Status
{
    if pReply.kind = "text" return ..Send(pTo, pReply.text, 0)
    if pReply.kind = "buttons" {
        set message = ##class(MondayRush.WhatsApp.ButtonsRequest).%New()
        set message.Body = pReply.body, message.Footer = pReply.footer
        set logged = pReply.body, titles = "", iterator = pReply.buttons.%GetIterator()
        while iterator.%GetNext(.key, .button) {
            do message.ButtonIds.Insert(button.id)
            do message.ButtonTitles.Insert(button.title)
            set titles = titles_$select(titles = "": "", 1: ", ")_button.title
        }
        set logged = logged_" [buttons: "_titles_"]"
    } else {
        set message = ##class(MondayRush.WhatsApp.ListRequest).%New()
        set message.Header = pReply.header, message.Body = pReply.body, message.ButtonLabel = pReply.label, message.SectionTitle = pReply.section
        set logged = pReply.body_" [list: ", rows = 0, iterator = pReply.rows.%GetIterator()
        while iterator.%GetNext(.key, .row) {
            do message.RowIds.Insert(row.id)
            do message.RowTitles.Insert(row.title)
            do message.RowDescriptions.Insert(row.description)
            set rows = rows + 1
        }
        set logged = logged_rows_" rows]"
    }
    set message.To = pTo
    set sc = ..SendRequestSync(##class(MondayRush.WhatsAppChannel).#OPERATION, message, .response, 90)
    do ##class(MondayRush.WhatsAppChannel).Log("out", logged, $select($$$ISOK(sc): "sent", 1: "failed: "_$system.Status.GetOneErrorText(sc)))
    return sc
}

/// pPushed = nobody asked for it, so a configured template is used. pText is what the template
/// carries then, already short for a briefing
Method Send(pTo As %String, pText As %String, pPushed As %Boolean) As %Status
{
    set template = ##class(MondayRush.WhatsAppChannel).Template()
    if pPushed && (template '= "") {
        set message = ##class(MondayRush.WhatsApp.TemplateRequest).%New()
        set message.Name = template
        // template values may not hold line breaks
        do message.Params.Insert(##class(MondayRush.WhatsAppChat).Shorten(pText, ##class(MondayRush.WhatsAppChat).#TEMPLATELIMIT))
        // a template with a Start button: a tap on it comes back as START and opens the list
        if ##class(MondayRush.WhatsAppChannel).TemplateButton() '= "" set message.ButtonPayload = "START"
    } else {
        set message = ##class(MondayRush.WhatsApp.TextRequest).%New()
        set message.Text = $select($length(pText) > 4096: $extract(pText, 1, 4093)_"...", 1: pText)
    }
    set message.To = pTo
    set sc = ..SendRequestSync(##class(MondayRush.WhatsAppChannel).#OPERATION, message, .response, 90)
    do ##class(MondayRush.WhatsAppChannel).Log("out", pText, $select($$$ISOK(sc): "sent", 1: "failed: "_$system.Status.GetOneErrorText(sc)))
    return sc
}

}
