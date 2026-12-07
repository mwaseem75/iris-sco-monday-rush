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
    set sc = ..Adapter.SendTemplate(pRequest.To, pRequest.Name, pRequest.Language, params, .id)
    set pResponse.MessageId = id
    return sc
}

XData MessageMap
{
<MapItems>
  <MapItem MessageType="MondayRush.WhatsApp.TextRequest"><Method>SendText</Method></MapItem>
  <MapItem MessageType="MondayRush.WhatsApp.TemplateRequest"><Method>SendTemplate</Method></MapItem>
</MapItems>
}

}
