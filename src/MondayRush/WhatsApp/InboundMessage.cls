/// One message somebody sent to the business number
Class MondayRush.WhatsApp.InboundMessage Extends Ens.Request
{

Property From As %String(MAXLEN = 32);

Property MessageId As %String(MAXLEN = 256);

/// text, image, audio and so on. Text is only filled for text
Property Type As %String(MAXLEN = 32);

Property Text As %String(MAXLEN = 4096);

/// seconds since 1970, as the API sends it
Property SentAt As %String(MAXLEN = 32);

Property PhoneNumberId As %String(MAXLEN = 64);

}
