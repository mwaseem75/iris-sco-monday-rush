/// Business service without an adapter: call it from a terminal to send one text through the operation.
///   set sc = ##class(Ens.Director).CreateBusinessService("Sample.WhatsApp.Sender", .service)
///   set sc = service.ProcessInput(##class(MondayRush.WhatsApp.TextRequest).%New(), .response)
/// Setup.Send does exactly that
Class Sample.WhatsApp.Sender Extends Ens.BusinessService
{

Property Operation As %String [ InitialExpression = "MondayRush.WhatsApp.Operation" ];

Parameter SETTINGS = "Operation:Basic:selector?context={Ens.ContextSearch/ProductionItems?targets=1&productionName=@productionId}";

Method OnProcessInput(pInput As MondayRush.WhatsApp.TextRequest, Output pOutput As MondayRush.WhatsApp.SendResponse) As %Status
{
    return ..SendRequestSync(..Operation, pInput, .pOutput)
}

}
