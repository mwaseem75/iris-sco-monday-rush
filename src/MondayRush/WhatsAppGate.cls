/// Way into the production for code outside it (REST, tasks): hands the message to the
/// command process and waits, so the caller learns whether it went out.
Class MondayRush.WhatsAppGate Extends Ens.BusinessService
{

Method OnProcessInput(pInput As MondayRush.WhatsAppOutbound, Output pOutput As %RegisteredObject) As %Status
{
    return ..SendRequestSync(##class(MondayRush.WhatsAppChannel).#PROCESS, pInput, .pOutput, 90)
}

}
