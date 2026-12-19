/// Asks the WhatsApp process to send the test messages to one number
Class MondayRush.WhatsAppTestRequest Extends Ens.Request
{

/// digits only, already checked
Property Number As %String(MAXLEN = 15);

}
