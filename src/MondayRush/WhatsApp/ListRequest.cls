/// A list message: a button that opens a sheet of up to ten rows. Like free text it can only be
/// sent within 24 hours of the recipient's last message.
Class MondayRush.WhatsApp.ListRequest Extends Ens.Request
{

Property To As %String(MAXLEN = 32) [ Required ];

/// optional, at most 60 characters are sent
Property Header As %String(MAXLEN = 200);

Property Body As %String(MAXLEN = 4096) [ Required ];

/// optional, at most 60 characters are sent
Property Footer As %String(MAXLEN = 200);

/// the text on the button that opens the list, at most 20 characters. Empty = Choose
Property ButtonLabel As %String(MAXLEN = 100);

/// the one section the rows are in, at most 24 characters
Property SectionTitle As %String(MAXLEN = 100);

/// what comes back as the command when the row is chosen, one per row
Property RowIds As list Of %String(MAXLEN = 300);

/// at most 24 characters are sent
Property RowTitles As list Of %String(MAXLEN = 200);

/// optional, at most 72 characters are sent
Property RowDescriptions As list Of %String(MAXLEN = 300);

}
