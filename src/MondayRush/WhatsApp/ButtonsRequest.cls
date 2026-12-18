/// A message with up to three reply buttons. Like free text it can only be sent within 24 hours
/// of the recipient's last message. The adapter shortens texts to what the API accepts and
/// refuses more than three buttons.
Class MondayRush.WhatsApp.ButtonsRequest Extends Ens.Request
{

Property To As %String(MAXLEN = 32) [ Required ];

/// optional, at most 60 characters are sent
Property Header As %String(MAXLEN = 200);

Property Body As %String(MAXLEN = 4096) [ Required ];

/// optional, at most 60 characters are sent
Property Footer As %String(MAXLEN = 200);

/// what comes back as the command when the button is tapped, one per button
Property ButtonIds As list Of %String(MAXLEN = 300);

/// the text on each button, at most 20 characters are sent
Property ButtonTitles As list Of %String(MAXLEN = 200);

}
