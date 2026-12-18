/// Business operation in front of the adapter
Class MondayRush.WhatsApp.Operation Extends Ens.BusinessOperation
{

Parameter ADAPTER = "MondayRush.WhatsApp.OutboundAdapter";

Parameter INVOCATION = "Queue";

Method SendText(pRequest As MondayRush.WhatsApp.TextRequest, Output pResponse As MondayRush.WhatsApp.SendResponse) As %Status
{
    set pResponse = ##class(MondayRush.WhatsApp.SendResponse).%New()
    set sc = ..Adapter.SendText(pRequest.To, pRequest.Text, .id)
    set pResponse.MessageId = id
    return sc
}

Method SendTemplate(pRequest As MondayRush.WhatsApp.TemplateRequest, Output pResponse As MondayRush.WhatsApp.SendResponse) As %Status
{
    set pResponse = ##class(MondayRush.WhatsApp.SendResponse).%New()
    set params = []
    for i = 1:1:pRequest.Params.Count() do params.%Push(pRequest.Params.GetAt(i))
    set sc = ..Adapter.SendTemplate(pRequest.To, pRequest.Name, pRequest.Language, params, .id, pRequest.ButtonPayload)
    set pResponse.MessageId = id
    return sc
}

Method SendButtons(pRequest As MondayRush.WhatsApp.ButtonsRequest, Output pResponse As MondayRush.WhatsApp.SendResponse) As %Status
{
    set pResponse = ##class(MondayRush.WhatsApp.SendResponse).%New()
    set buttons = []
    for i = 1:1:pRequest.ButtonIds.Count() {
        do buttons.%Push({"id": (pRequest.ButtonIds.GetAt(i)), "title": (pRequest.ButtonTitles.GetAt(i))})
    }
    set sc = ..Adapter.SendButtons(pRequest.To, pRequest.Header, pRequest.Body, pRequest.Footer, buttons, .id)
    set pResponse.MessageId = id
    return sc
}

Method SendList(pRequest As MondayRush.WhatsApp.ListRequest, Output pResponse As MondayRush.WhatsApp.SendResponse) As %Status
{
    set pResponse = ##class(MondayRush.WhatsApp.SendResponse).%New()
    set rows = []
    for i = 1:1:pRequest.RowIds.Count() {
        do rows.%Push({"id": (pRequest.RowIds.GetAt(i)), "title": (pRequest.RowTitles.GetAt(i)), "description": (pRequest.RowDescriptions.GetAt(i))})
    }
    set sections = [{"title": (pRequest.SectionTitle), "rows": (rows)}]
    set sc = ..Adapter.SendList(pRequest.To, pRequest.Header, pRequest.Body, pRequest.Footer, pRequest.ButtonLabel, sections, .id)
    set pResponse.MessageId = id
    return sc
}

XData MessageMap
{
<MapItems>
  <MapItem MessageType="MondayRush.WhatsApp.TextRequest"><Method>SendText</Method></MapItem>
  <MapItem MessageType="MondayRush.WhatsApp.TemplateRequest"><Method>SendTemplate</Method></MapItem>
  <MapItem MessageType="MondayRush.WhatsApp.ButtonsRequest"><Method>SendButtons</Method></MapItem>
  <MapItem MessageType="MondayRush.WhatsApp.ListRequest"><Method>SendList</Method></MapItem>
</MapItems>
}

}
