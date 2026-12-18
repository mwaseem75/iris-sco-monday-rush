/// Business process that sends the words of every inbound message back to whoever wrote them
Class Sample.WhatsApp.Echo Extends Ens.BusinessProcess
{

Property Operation As %String [ InitialExpression = "MondayRush.WhatsApp.Operation" ];

Parameter SETTINGS = "Operation:Basic:selector?context={Ens.ContextSearch/ProductionItems?targets=1&productionName=@productionId}";

Method OnRequest(pRequest As MondayRush.WhatsApp.InboundMessage, Output pResponse As Ens.Response) As %Status
{
    set text = ##class(MondayRush.WhatsApp.TextRequest).%New()
    set text.To = pRequest.From
    set text.Text = "You wrote: "_pRequest.Text
    return ..SendRequestAsync(..Operation, text)
}

Method OnResponse(pRequest As Ens.Request, ByRef pResponse As Ens.Response, pCallRequest As Ens.Request, pCallResponse As Ens.Response, pCompletionKey As %String) As %Status
{
    return $$$OK
}

}
