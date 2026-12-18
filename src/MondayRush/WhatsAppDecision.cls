/// Looks after one action that waits for Sam's decision: sends the card, waits, reminds, and after a
/// second wait asks the deputy. It stops at once, and sends nothing, whenever the action has been decided.
/// The waits are real delays of the process. The times and the deputy are settings of the channel,
/// see MondayRush.WhatsAppDecisionRules.
Class MondayRush.WhatsAppDecision Extends Ens.BusinessProcessBPL
{

/// BPL Definition
XData BPL [ XMLNamespace = "http://www.intersystems.com/bpl" ]
{
<process language='objectscript' request='MondayRush.WhatsAppDecisionRequest' response='Ens.Response' height='2000' width='2000' >
<context>
<property name='ActionId' type='%String' instantiate='0' >
<parameters>
<parameter name='MAXLEN' value='200' />
</parameters>
</property>
<property name='Next' type='%String' instantiate='0' >
<parameters>
<parameter name='MAXLEN' value='20' />
</parameters>
</property>
<property name='DeputyNumber' type='%String' instantiate='0' >
<parameters>
<parameter name='MAXLEN' value='32' />
</parameters>
</property>
<property name='Note' type='%String' instantiate='0' >
<parameters>
<parameter name='MAXLEN' value='500' />
</parameters>
</property>
<property name='ReminderSeconds' type='%Integer' instantiate='0' />
<property name='SecondSeconds' type='%Integer' instantiate='0' />
</context>
<sequence name='Decision request' xend='200' yend='1500' >
<assign name='Action' property='context.ActionId' value='request.ActionId' action='set' />
<assign name='First wait' property='context.ReminderSeconds' value='##class(MondayRush.WhatsAppDecisionRules).ReminderSeconds()' action='set' />
<assign name='Second wait' property='context.SecondSeconds' value='##class(MondayRush.WhatsAppDecisionRules).SecondSeconds()' action='set' />
<assign name='Deputy' property='context.DeputyNumber' value='##class(MondayRush.WhatsAppDecisionRules).DeputyNumber()' action='set' />
<assign name='Check before the card' property='context.Next' value='##class(MondayRush.WhatsAppDecisionRules).Decide("start", context.ActionId, context.DeputyNumber)' action='set' />
<if name='Waiting?' condition='context.Next="card"' >
<true>
<call name='Send card' target='MondayRush.WhatsApp.Operation' async='0' >
<request type='MondayRush.WhatsApp.ButtonsRequest' >
<assign property='callrequest' value='##class(MondayRush.WhatsAppDecisionRules).CardRequest(context.ActionId)' action='set' />
</request>
<response type='MondayRush.WhatsApp.SendResponse' />
</call>
<delay name='Wait for reminder' duration='context.ReminderSeconds' />
<assign name='Check after the first wait' property='context.Next' value='##class(MondayRush.WhatsAppDecisionRules).Decide("first", context.ActionId, context.DeputyNumber)' action='set' />
<if name='Still waiting for the reminder?' condition='context.Next="remind"' >
<true>
<call name='Reminder' target='MondayRush.WhatsApp.Operation' async='0' >
<request type='MondayRush.WhatsApp.TextRequest' >
<assign property='callrequest' value='##class(MondayRush.WhatsAppDecisionRules).ReminderRequest(context.ActionId)' action='set' />
</request>
<response type='MondayRush.WhatsApp.SendResponse' />
</call>
<delay name='Wait for escalation' duration='context.SecondSeconds' />
<assign name='Check after the second wait' property='context.Next' value='##class(MondayRush.WhatsAppDecisionRules).Decide("second", context.ActionId, context.DeputyNumber)' action='set' />
<if name='Ask the deputy?' condition='context.Next="deputy"' >
<true>
<call name='Escalate to deputy' target='MondayRush.WhatsApp.Operation' async='0' >
<request type='MondayRush.WhatsApp.TextRequest' >
<assign property='callrequest' value='##class(MondayRush.WhatsAppDecisionRules).DeputyRequest(context.ActionId)' action='set' />
</request>
<response type='MondayRush.WhatsApp.SendResponse' />
</call>
</true>
<false>
<if name='No deputy?' condition='context.Next="nobody"' >
<true>
<assign name='No deputy' property='context.Note' value='##class(MondayRush.WhatsAppDecisionRules).NoDeputy(context.ActionId)' action='set' />
<trace name='No deputy to ask' value='context.Note' />
</true>
</if>
</false>
</if>
</true>
</if>
</true>
</if>
<assign name='Done' property='context.Note' value='##class(MondayRush.WhatsAppDecisionRules).Done(context.ActionId, context.Next)' action='set' />
</sequence>
</process>
}

}
