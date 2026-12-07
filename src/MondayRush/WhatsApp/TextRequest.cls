/// A free text message. The Cloud API only delivers these within 24 hours of the
/// recipient's last message; outside that window use a template.
Class MondayRush.WhatsApp.TextRequest Extends Ens.Request
{

Property To As %String(MAXLEN = 32) [ Required ];

Property Text As %String(MAXLEN = 4096) [ Required ];

}
