/// Way into the production for code outside it (REST, tasks): hands the message to the
/// command process and waits, so the caller learns whether it went out.
Class MondayRush.WhatsAppGate Extends Ens.BusinessService
{

Method OnProcessInput(pInput As Ens.Request, Output pOutput As %RegisteredObject) As %Status
{
    // a decision request runs on its own, in its own process, so it is not waited for
    if pInput.%IsA("MondayRush.WhatsAppDecisionRequest") return ..SendRequestAsync("MondayRush.WhatsAppDecision", pInput)
    return ..SendRequestSync(##class(MondayRush.WhatsAppChannel).#PROCESS, pInput, .pOutput, 90)
}

}
