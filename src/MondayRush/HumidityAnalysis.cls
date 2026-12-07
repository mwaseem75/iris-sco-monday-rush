/// Issue analysis for humidity issues. SCO makes the analysis row, this fills it in.
/// context.analysis is a fresh unsaved object, so the row has to be opened from the request.
Class MondayRush.HumidityAnalysis Extends Ens.BusinessProcessBPL [ ProcedureBlock ]
{

XData BPL [ XMLNamespace = "http://www.intersystems.com/bpl" ]
{
<process language="objectscript" request="SC.Core.BP.Message.IssueAnalysisRequest" response="Ens.Response" contextsuperclass="SC.Core.BP.IssueContext">
<sequence>
  <assign property="context.issueId" value="request.issueId" action="set"/>
  <code><![CDATA[
 $$$ThrowOnError(##class(MondayRush.HumidityAlert).WriteAnalysis(request.issueId, request.issueAnalysisId, request.targetProcess))
]]></code>
</sequence>
</process>
}

}
