/// A message from a template approved in the WhatsApp Business account
Class MondayRush.WhatsApp.TemplateRequest Extends Ens.Request
{

Property To As %String(MAXLEN = 32) [ Required ];

Property Name As %String(MAXLEN = 512) [ Required ];

Property Language As %String(MAXLEN = 16) [ InitialExpression = "en_US" ];

/// values for the {{1}}, {{2}} ... places in the template body, in order
Property Params As list Of %String(MAXLEN = 1024);

}
