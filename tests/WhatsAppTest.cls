/// parsing, signature, commands, numbering, dedupe and sending through the stand-in service
Class MondayRush.Tests.WhatsAppTest Extends %UnitTest.TestCase
{

Parameter SCOPE = "test";

// not a real number, and not the one the stand-in shows as Sam
Parameter OTHER = "000000000009";

Method OnAfterOneTest(pTestName As %String) As %Status
{
    kill ^MondayRush("whatsapp", "sent", ..#SCOPE), ^MondayRush("whatsapp", "list", "test-chat")
    return $$$OK
}

Method TestParseTextMessage()
{
    set found = ##class(MondayRush.WhatsApp.InboundService).Parse(..Payload("messages", [{"from": "000000000001", "id": "wamid.1", "timestamp": "1796000000", "type": "text", "text": {"body": "APPROVE 2"}}]), .statuses)
    do $$$AssertEquals(found.%Size(), 1)
    do $$$AssertEquals(statuses, 0)
    set message = found.%Get(0)
    do $$$AssertEquals(message.from, "000000000001")
    do $$$AssertEquals(message.text, "APPROVE 2")
    do $$$AssertEquals(message.id, "wamid.1")
    do $$$AssertEquals(message.phoneNumberId, "000000000000000")
}

Method TestParseStatusCallbackAndImage()
{
    set found = ##class(MondayRush.WhatsApp.InboundService).Parse(..Payload("statuses", [{"id": "wamid.1", "status": "delivered"}, {"id": "wamid.1", "status": "read"}]), .statuses)
    do $$$AssertEquals(found.%Size(), 0, "status callbacks are not messages")
    do $$$AssertEquals(statuses, 2, "but they are counted")
    set found = ##class(MondayRush.WhatsApp.InboundService).Parse(..Payload("messages", [{"from": "000000000001", "id": "wamid.2", "type": "image", "image": {}}]), .statuses)
    do $$$AssertEquals(found.%Get(0).type, "image")
    do $$$AssertEquals(found.%Get(0).text, "")
}

Method TestParseEmpty()
{
    for body = {}, {"entry": []}, {"entry": [{}]}, {"entry": [{"changes": [{"value": {}}]}]}, {"entry": "nonsense"} {
        set found = ##class(MondayRush.WhatsApp.InboundService).Parse(body, .statuses)
        do $$$AssertEquals(found.%Size() + statuses, 0, body.%ToJSON())
    }
}

Method TestSignature()
{
    set body = "{""a"":1}"
    set good = ##class(MondayRush.WhatsApp.Webhook).Signature(body, "key")
    // worked out separately with Python's hmac module
    set known = "sha256=f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8"
    do $$$AssertEquals(##class(MondayRush.WhatsApp.Webhook).Signature("The quick brown fox jumps over the lazy dog", "key"), known)
    do $$$AssertTrue(##class(MondayRush.WhatsApp.Webhook).SignatureOk(body, good, "key"), "valid")
    do $$$AssertNotTrue(##class(MondayRush.WhatsApp.Webhook).SignatureOk(body, good, "other"), "wrong secret")
    do $$$AssertNotTrue(##class(MondayRush.WhatsApp.Webhook).SignatureOk(body_" ", good, "key"), "changed body")
    do $$$AssertNotTrue(##class(MondayRush.WhatsApp.Webhook).SignatureOk(body, "", "key"), "missing")
    do $$$AssertNotTrue(##class(MondayRush.WhatsApp.Webhook).SignatureOk(body, good, ""), "no secret configured")
}

Method TestAnotherNumberIsRefused()
{
    do $$$AssertTrue(##class(MondayRush.WhatsApp.InboundService).IsAllowed("000000000001", "000000000001"))
    do $$$AssertNotTrue(##class(MondayRush.WhatsApp.InboundService).IsAllowed("000000000002", "000000000001"))
    do $$$AssertNotTrue(##class(MondayRush.WhatsApp.InboundService).IsAllowed("000000000001", ""), "nobody when empty")
    // through the real service item: a number that is never allowed here
    do $$$AssertStatusOK(##class(Ens.Director).CreateBusinessService("MondayRush.WhatsApp.InboundService", .service))
    set item = "MondayRush.WhatsApp.InboundService"
    set before = ##class(MondayRush.WhatsApp.InboundService).Counted(item, "ignored")
    set id = "wamid.test."_$zhorolog
    set body = ..Payload("messages", [{"from": "000000000008", "id": (id), "type": "text", "text": {"body": "APPROVE 1"}}])
    do $$$AssertStatusOK(service.ProcessInput(body, .result))
    do $$$AssertEquals(result.accepted, 0)
    do $$$AssertEquals(result.ignored, 1)
    do $$$AssertEquals(##class(MondayRush.WhatsApp.InboundService).Counted(item, "ignored"), before + 1, "counted")
    // the same call delivered again is not counted twice
    do $$$AssertStatusOK(service.ProcessInput(body, .result))
    do $$$AssertEquals(##class(MondayRush.WhatsApp.InboundService).Counted(item, "ignored"), before + 1)
    kill ^MondayRush.WhatsApp("seen", item, id)
}

Method TestCommands()
{
    for pair = "brief:BRIEF:::", " Actions :ACTIONS:::", "HELP:HELP:::", "changes:CHANGES:::", "undo:UNDO:::", " Log :LOG:::", "undo 1::::", "log 5::::", "approve 2:APPROVE:2::", "Dismiss   3:DISMISS:3::",
        "snooze 1:SNOOZE:1:3:", "SNOOZE 4 10:SNOOZE:4:10:", "approve 2 L7:APPROVE:2::7", "dismiss 1 l12:DISMISS:1::12",
        "snooze 3 L7:SNOOZE:3:3:7", "snooze 3 5 L7:SNOOZE:3:5:7", "approve:::::", "approve two::::", "approve 0::::", "approve 1 2::::",
        "approve L7::::", "approve 1 L::::", "approve 1 7 L7::::", "snooze 1 400::::", "brief L7::::", "hello::::", "::::" {
        set command = ##class(MondayRush.WhatsAppChat).Command($piece(pair, ":", 1), .number, .days, .tag)
        do $$$AssertEquals(command_":"_number_":"_days_":"_tag, $piece(pair, ":", 2, 5), "'"_$piece(pair, ":", 1)_"'")
    }
}

Method TestNumbersReferToTheLastList()
{
    do $$$AssertEquals(##class(MondayRush.WhatsAppChat).Resolve("test-chat", 1, .at, .size), "")
    do $$$AssertEquals(size, 0, "nothing sent yet")
    do ##class(MondayRush.WhatsAppChat).Remember("test-chat", ["A", "B", "C"], 4)
    do $$$AssertEquals(##class(MondayRush.WhatsAppChat).Resolve("test-chat", 2, .at, .size, .tag), "B")
    do $$$AssertEquals(size_" "_tag, "3 4")
    do ##class(MondayRush.WhatsAppChat).Remember("test-chat", ["C", "A"], 5)
    do $$$AssertEquals(##class(MondayRush.WhatsAppChat).Resolve("test-chat", 2, .at, .size, .tag), "A", "the newer list wins")
    do $$$AssertEquals(##class(MondayRush.WhatsAppChat).Resolve("test-chat", 3, .at, .size), "")
    set reply = ##class(MondayRush.WhatsAppChat).Handle("test-chat", "APPROVE 9", .list)
    do $$$AssertTrue(reply [ "There is no number 9 in List 5", reply)
    kill ^MondayRush("whatsapp", "list", "test-chat")
    set reply = ##class(MondayRush.WhatsAppChat).Handle("test-chat", "APPROVE 1", .list)
    do $$$AssertTrue(reply [ "No list has been sent yet", reply)
}

// ids that are no real actions, so nothing can be decided by accident
Method TestOldListTagDoesNothing()
{
    do ##class(MondayRush.WhatsAppChat).Remember("test-chat", ["TEST-A", "TEST-B"], 8)
    set reply = ##class(MondayRush.WhatsAppChat).Handle("test-chat", "APPROVE 1 L7", .list)
    do $$$AssertTrue(reply [ "The list changed, nothing was done", reply)
    do $$$AssertEquals($piece(reply, $char(10), *), "List 8", "ends with the current tag")
    do $$$AssertTrue('$data(^MondayRush("decision", "live", "TEST-A")))
    set reply = ##class(MondayRush.WhatsAppChat).Handle("test-chat", "APPROVE 1 L8", .list)
    do $$$AssertTrue(reply [ "no longer in the action list", "the current tag is accepted: "_reply)
    set first = ##class(MondayRush.WhatsAppChat).NewTag()
    do $$$AssertEquals(##class(MondayRush.WhatsAppChat).NewTag(), first + 1)
}

Method TestTemplateTextStaysShort()
{
    set text = ##class(MondayRush.WhatsAppChat).TemplateText("2026-12-11", ["Reorder A", "Call B", "Use C", "Not this one"], 7)
    do $$$AssertEquals(text, "Monday briefing 2026-12-11: 1. Reorder A; 2. Call B; 3. Use C; Reply BRIEF for the full list. List 7")
    set long = ""
    for i = 1:1:200 set long = long_"word"_i_" "
    set text = ##class(MondayRush.WhatsAppChat).TemplateText("2026-12-11", [(long), (long), (long)], 123456)
    do $$$AssertTrue($length(text) <= 1000, $length(text))
    do $$$AssertTrue($length(text) > 900, "and the room is used")
    do $$$AssertTrue((text [ " 3. word1 ") && (text [ "Reply BRIEF for the full list. List 123456"), text)
    do $$$AssertTrue(text [ "...;", "cut at a word")
    do $$$AssertEquals($length(text, $char(10)), 1, "no line breaks in a template value")
}

Method TestAlertsAreSentOnce()
{
    set actions = [(..Action("A", 1, "undecided")), (..Action("B", 2, "undecided")), (..Action("C", 1, "approved"))]
    set humidity = [{"locationId": "LOC-T", "level": "warning", "humidity": "80"}]
    set items = ##class(MondayRush.WhatsAppAlerts).Collect(actions, humidity, ..#SCOPE)
    set due = ##class(MondayRush.WhatsAppAlerts).Due(items, ..#SCOPE)
    do $$$AssertEquals(due.%Size(), 2, "one severity 1 action still waiting, one humidity alert")
    do ##class(MondayRush.WhatsAppAlerts).Mark(due, ..#SCOPE)
    do $$$AssertEquals(..DueCount(actions, humidity), 0, "same again")
    set humidity = [{"locationId": "LOC-T", "level": "critical", "humidity": "90"}]
    do $$$AssertEquals(..DueCount(actions, humidity), 1, "the level changed")
    // A drops to severity 2 and comes back
    do ..DueCount([(..Action("A", 2, "undecided"))], [])
    do $$$AssertEquals(..DueCount(actions, []), 1, "back to severity 1")
    do $$$AssertEquals(..DueCount([], humidity), 1, "a humidity alert that closed and opened again")
}

Method TestSendTextAndTemplate()
{
    set adapter = ..Adapter()
    set text = "unit test "_$zhorolog
    do $$$AssertStatusOK(adapter.SendText(..#OTHER, text, .id))
    do $$$AssertTrue(id [ "wamid.", id)
    do $$$AssertTrue(..AtMock(text, ""), "the text arrived")
    do $$$AssertStatusOK(adapter.SendTemplate(..#OTHER, "monday_alert", "en_US", [(text_" as value")], .id))
    do $$$AssertTrue(..AtMock(text_" as value", "monday_alert"), "the template arrived")
}

Method TestRetryAndErrors()
{
    set adapter = ..Adapter()
    set adapter.RetryDelay = 0
    set text = "mock:busy-once "_$zhorolog
    do $$$AssertStatusOK(adapter.SendText(..#OTHER, text, .id), "one 503, then through")
    set adapter.Retries = 0
    set sc = adapter.SendText(..#OTHER, text_" again", .id)
    do $$$AssertStatusNotOK(sc)
    do $$$AssertTrue($system.Status.GetOneErrorText(sc) [ "HTTP 503")
    // the wrong entry: the webhook one has no token the stand-in knows
    set adapter.CredentialsName = "MondayRushWhatsAppMockWebhook"
    set sc = adapter.SendText(..#OTHER, "x", .id)
    do $$$AssertStatusNotOK(sc)
    set message = $system.Status.GetOneErrorText(sc)
    do $$$AssertTrue(message [ "HTTP 401", message)
    do $$$AssertNotTrue(message [ "mock-app-secret", "no secret in the error")
    set adapter.CredentialsName = "NoSuchEntry"
    do $$$AssertStatusNotOK(adapter.SendText(..#OTHER, "x", .id))
}

Method TestParseTappedButton()
{
    set message = {"from": "000000000001", "id": "wamid.b1", "timestamp": "1796000000", "type": "interactive",
        "context": {"from": "000000000000000", "id": "wamid.card"},
        "interactive": {"type": "button_reply", "button_reply": {"id": "APPROVE:REORDER-PART008", "title": "Approve"}}}
    set found = ##class(MondayRush.WhatsApp.InboundService).Parse(..Payload("messages", [(message)]), .statuses)
    do $$$AssertEquals(found.%Size(), 1)
    do $$$AssertEquals(found.%Get(0).text, "APPROVE:REORDER-PART008", "the button id is the command")
    do $$$AssertEquals(found.%Get(0).type, "interactive")
    do $$$AssertEquals(found.%Get(0).id, "wamid.b1")
}

Method TestParseChosenListRow()
{
    set message = {"from": "000000000001", "id": "wamid.l1", "timestamp": "1796000000", "type": "interactive",
        "context": {"from": "000000000000000", "id": "wamid.menu"},
        "interactive": {"type": "list_reply", "list_reply": {"id": "ACTION:REORDER-PART004", "title": "Reorder 5,282...", "description": "Severity 1"}}}
    set found = ##class(MondayRush.WhatsApp.InboundService).Parse(..Payload("messages", [(message)]), .statuses)
    do $$$AssertEquals(found.%Size(), 1)
    do $$$AssertEquals(found.%Get(0).text, "ACTION:REORDER-PART004", "the row id is the command")
}

Method TestParseTemplateQuickReply()
{
    set message = {"from": "000000000001", "id": "wamid.t1", "timestamp": "1796000000", "type": "button",
        "context": {"from": "000000000000000", "id": "wamid.briefing"},
        "button": {"payload": "START", "text": "Start"}}
    set found = ##class(MondayRush.WhatsApp.InboundService).Parse(..Payload("messages", [(message)]), .statuses)
    do $$$AssertEquals(found.%Size(), 1)
    do $$$AssertEquals(found.%Get(0).text, "START", "the payload is the command")
    do $$$AssertEquals(found.%Get(0).type, "button")
}

Method TestParseOddInteractiveMessages()
{
    // a reply without its object, an unknown kind and a context that is not an object: no command, no error
    for message = {"type": "interactive"}, {"type": "interactive", "interactive": {"type": "nfm_reply"}}, {"type": "interactive", "interactive": {"type": "button_reply"}},
        {"type": "button"}, {"type": "button", "button": "START"}, {"type": "text", "text": {"body": "HELP"}, "context": "nonsense"} {
        do message.%Set("from", "000000000001"), message.%Set("id", "wamid.odd")
        set found = ##class(MondayRush.WhatsApp.InboundService).Parse(..Payload("messages", [(message)]), .statuses)
        do $$$AssertEquals(found.%Size(), 1, message.%ToJSON())
        do $$$AssertEquals(found.%Get(0).text, $select(message.type = "text": "HELP", 1: ""), message.%ToJSON())
    }
}

Method TestButtonsAreCutAndCounted()
{
    set adapter = ..Adapter()
    do $$$AssertEquals(adapter.Fit("short", 20), "short")
    do $$$AssertEquals(adapter.Fit("12345678901234567890", 20), "12345678901234567890", "exactly the limit")
    do $$$AssertEquals(adapter.Fit("123456789012345678901", 20), "12345678901234567...", "cut with dots, 20 in all")
    // the stand-in refuses a title above 20 characters, so these arrive only because they were cut
    set text = "buttons "_$zhorolog
    set buttons = [{"id": "ONE", "title": "A button title that is far too long"}, {"id": "TWO", "title": "Two"}]
    do $$$AssertStatusOK(adapter.SendButtons(..#OTHER, "A header that goes on and on and on and on and on and on and on", text, "", buttons, .id))
    do $$$AssertTrue(..AtMock(text, ""), "the buttons arrived")
    // more buttons than the API takes are refused here, before anything is sent
    set four = [{"id": "A", "title": "A"}, {"id": "B", "title": "B"}, {"id": "C", "title": "C"}, {"id": "D", "title": "D"}]
    set sc = adapter.SendButtons(..#OTHER, "", "four", "", four, .id)
    do $$$AssertStatusNotOK(sc)
    do $$$AssertTrue($system.Status.GetOneErrorText(sc) [ "1 to 3 reply buttons, not 4", $system.Status.GetOneErrorText(sc))
    do $$$AssertStatusNotOK(adapter.SendButtons(..#OTHER, "", "none", "", [], .id), "none")
    do $$$AssertStatusNotOK(adapter.SendButtons(..#OTHER, "", "", "", buttons, .id), "empty body")
    do $$$AssertStatusNotOK(adapter.SendButtons(..#OTHER, "", "twice", "", [{"id": "A", "title": "A"}, {"id": "A", "title": "B"}], .id), "same id twice")
}

Method TestListRowsAreCutAndCounted()
{
    set adapter = ..Adapter()
    set rows = []
    for i = 1:1:10 do rows.%Push({"id": ("ROW"_i), "title": ("A row title that is longer than 24 characters "_i), "description": ($translate($justify("", 100), " ", "d"))})
    set text = "list "_$zhorolog
    do $$$AssertStatusOK(adapter.SendList(..#OTHER, "Header", text, "Footer", "A very long button label", [{"title": "A section title that is far too long", "rows": (rows)}], .id), "ten rows, texts cut")
    do $$$AssertTrue(..AtMock(text, ""), "the list arrived")
    do rows.%Push({"id": "ROW11", "title": "eleven"})
    set sc = adapter.SendList(..#OTHER, "", "eleven", "", "", [{"title": "x", "rows": (rows)}], .id)
    do $$$AssertStatusNotOK(sc)
    do $$$AssertTrue($system.Status.GetOneErrorText(sc) [ "1 to 10 rows, not 11", $system.Status.GetOneErrorText(sc))
    do $$$AssertStatusNotOK(adapter.SendList(..#OTHER, "", "no rows", "", "", [{"title": "x", "rows": []}], .id), "no rows")
    // rows may be spread over sections, the limit is for all of them
    do $$$AssertStatusNotOK(adapter.SendList(..#OTHER, "", "two", "", "", [{"title": "a", "rows": [(rows.%Get(0))]}, {"title": "b", "rows": [(rows.%Get(0))]}], .id), "same id twice")
}

Method TestTemplateButton()
{
    set adapter = ..Adapter()
    set text = "template with a button "_$zhorolog
    do $$$AssertStatusOK(adapter.SendTemplate(..#OTHER, "monday_alert", "en_US", [(text)], .id, "START"))
    do $$$AssertTrue(..AtMock(text, "monday_alert"), "the template arrived, the button adds no text")
    do $$$AssertStatusNotOK(adapter.SendTemplate(..#OTHER, "monday_alert", "en_US", [(text)], .id, $translate($justify("", 300), " ", "x")), "payload too long")
}

Method TestIdFormsAreOnlyTheNewOnes()
{
    set class = "MondayRush.WhatsAppChat"
    do $$$AssertEquals($classmethod(class, "Parse", "menu", .word, .id, .days)_"|"_word, "1|MENU")
    do $$$AssertEquals($classmethod(class, "Parse", "APPROVE:REORDER-PART008", .word, .id, .days)_"|"_word_"|"_id_"|"_days, "1|APPROVE|REORDER-PART008|")
    do $$$AssertEquals($classmethod(class, "Parse", "dismiss:use_first-600db225", .word, .id, .days)_"|"_word_"|"_id_"|"_days, "1|DISMISS|use_first-600db225|", "the id keeps its case")
    do $$$AssertEquals($classmethod(class, "Parse", "SNOOZE:EXPEDITE-PART008:1", .word, .id, .days)_"|"_word_"|"_id_"|"_days, "1|SNOOZE|EXPEDITE-PART008|1")
    do $$$AssertEquals($classmethod(class, "Parse", "SNOOZE:EXPEDITE-PART008", .word, .id, .days)_"|"_word_"|"_id_"|"_days, "1|SNOOZE|EXPEDITE-PART008|")
    do $$$AssertEquals($classmethod(class, "Parse", "ACTION:LATE_SHIPMENT-SUP-0003", .word, .id, .days)_"|"_word_"|"_id_"|"_days, "1|ACTION|LATE_SHIPMENT-SUP-0003|")
    do $$$AssertEquals($classmethod(class, "Parse", "approve REORDER-PART008", .word, .id, .days)_"|"_word_"|"_id_"|"_days, "1|APPROVE|REORDER-PART008|", "typed")
    do $$$AssertEquals($classmethod(class, "Parse", "snooze REORDER-PART008 7", .word, .id, .days)_"|"_word_"|"_id_"|"_days, "1|SNOOZE|REORDER-PART008|7")
    // everything the commands with list numbers know stays with them
    for text = "approve 1", "APPROVE 2 L7", "snooze 3 5", "dismiss 1", "approve two", "approve", "snooze REORDER-PART008 x", "approve REORDER-PART008 now", "hello", "menu please", "next 1", "BRIEF", "undo", "hello:world", "" {
        do $$$AssertEquals($classmethod(class, "Parse", text, .word, .id, .days), 0, "'"_text_"'")
    }
}

Method TestMenuCardAndStaleId()
{
    set reply = ##class(MondayRush.WhatsAppChat).Menu()
    do $$$AssertEquals(reply.kind, "list")
    do $$$AssertTrue((reply.rows.%Size() >= 1) && (reply.rows.%Size() <= 5), reply.rows.%Size())
    set iterator = reply.rows.%GetIterator()
    while iterator.%GetNext(.key, .row) {
        do $$$AssertTrue($length(row.title) <= 24, row.title)
        do $$$AssertTrue($length(row.description) <= 72, row.description)
        do $$$AssertTrue($extract(row.id, 1, 7) = "ACTION:", row.id)
    }
    set id = $extract(reply.rows.%Get(0).id, 8, *)
    set card = ##class(MondayRush.WhatsAppChat).Card(id)
    do $$$AssertEquals(card.kind, "buttons")
    do $$$AssertEquals(card.buttons.%Size(), 3)
    do $$$AssertEquals(card.buttons.%Get(0).id, "APPROVE:"_id)
    do $$$AssertEquals(card.buttons.%Get(1).id, "SNOOZE:"_id_":1")
    do $$$AssertEquals(card.buttons.%Get(2).id, "DISMISS:"_id)
    // an id that is not in the plan changes nothing and says so
    for text = "APPROVE:NO-SUCH-ACTION", "DISMISS:NO-SUCH-ACTION", "SNOOZE:NO-SUCH-ACTION:2", "ACTION:NO-SUCH-ACTION", "approve NO-SUCH-ACTION" {
        do $$$AssertTrue(##class(MondayRush.WhatsAppChat).Interactive("test-chat", text, .answer), text)
        do $$$AssertEquals(answer.kind_"|"_answer.text, "text|That action is no longer on the list.", text)
    }
    do $$$AssertTrue('$data(^MondayRush("decision", "live", "NO-SUCH-ACTION")))
    do $$$AssertEquals(##class(MondayRush.WhatsAppChat).DecideById(id, "SNOOZE", 400).text, "Days must be a whole number from 1 to 365.")
}

Method Adapter() As MondayRush.WhatsApp.OutboundAdapter
{
    set adapter = ##class(MondayRush.WhatsApp.OutboundAdapter).%New()
    set adapter.Server = "whatsapp-mock", adapter.Port = 8080, adapter.UseHTTPS = 0
    set adapter.CredentialsName = "MondayRushWhatsAppMock", adapter.ApiVersion = "v23.0"
    return adapter
}

Method AtMock(pText As %String, pTemplate As %String) As %Boolean
{
    set request = ##class(%Net.HttpRequest).%New()
    set request.Server = "whatsapp-mock", request.Port = 8080
    do $$$AssertStatusOK(request.Get("/api/messages?number="_..#OTHER))
    set data = request.HttpResponse.Data
    set list = [].%FromJSON(data)
    set iterator = list.%GetIterator()
    while iterator.%GetNext(.key, .message) {
        if (message.text = pText) && (message.template = pTemplate) return 1
    }
    return 0
}

Method Payload(pKind As %String, pList As %DynamicArray) As %DynamicObject
{
    set value = {"messaging_product": "whatsapp", "metadata": {"phone_number_id": "000000000000000"}}
    do value.%Set(pKind, pList)
    return {"object": "whatsapp_business_account", "entry": [{"id": "0", "changes": [{"field": "messages", "value": (value)}]}]}
}

Method Action(pId As %String, pSeverity As %Integer, pState As %String) As %DynamicObject
{
    set action = {"id": (pId), "title": ("Title "_pId), "decision": {"state": (pState)}}
    do action.%Set("severity", pSeverity, "number")
    do action.%Set("moneyAtStake", 100, "number")
    return action
}

Method DueCount(pActions As %DynamicArray, pHumidity As %DynamicArray) As %Integer
{
    set items = ##class(MondayRush.WhatsAppAlerts).Collect(pActions, pHumidity, ..#SCOPE)
    set due = ##class(MondayRush.WhatsAppAlerts).Due(items, ..#SCOPE)
    do ##class(MondayRush.WhatsAppAlerts).Mark(due, ..#SCOPE)
    return due.%Size()
}

}
