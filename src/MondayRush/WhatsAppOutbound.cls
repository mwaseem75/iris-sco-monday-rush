/// Something Monday Rush wants to tell Sam without being asked
Class MondayRush.WhatsAppOutbound Extends Ens.Request
{

/// briefing or alert
Property Kind As %String(MAXLEN = 32);

Property Text As %String(MAXLEN = 8000);

/// the numbered actions in the text, in order. empty when it has none
Property ActionIds As list Of %String(MAXLEN = 200);

/// the number of that list, as written at the end of the text
Property ListTag As %Integer;

}
