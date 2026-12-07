/// Business operation: stores a batch of readings (JSON array in StringValue)
Class MondayRush.WeatherSaver Extends Ens.BusinessOperation
{

Method OnMessage(pRequest As Ens.StringContainer, Output pResponse As Ens.Response) As %Status
{
    set pResponse = ##class(Ens.Response).%New()
    return ##class(MondayRush.Weather).Ingest([].%FromJSON(pRequest.StringValue))
}

}
