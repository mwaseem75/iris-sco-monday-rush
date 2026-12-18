/// One message somebody sent to the business number
Class MondayRush.WhatsApp.InboundMessage Extends Ens.Request
{

Property From As %String(MAXLEN = 32);

Property MessageId As %String(MAXLEN = 256);

/// text, image, audio, interactive (a tapped reply button or list row), button (a tapped template
/// button) and so on. Text is only filled for those that carry a command: the words, the id of
/// the button or row, the payload of the template button
Property Type As %String(MAXLEN = 32);

Property Text As %String(MAXLEN = 4096);

/// seconds since 1970, as the API sends it
Property SentAt As %String(MAXLEN = 32);

Property PhoneNumberId As %String(MAXLEN = 64);

}
