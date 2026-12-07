/// Inbound adapter: on each call interval it fetches one reading per warehouse
Class MondayRush.WeatherAdapter Extends Ens.InboundAdapter
{

Property Server As %String [ InitialExpression = "api.open-meteo.com" ];

Property SSLConfig As %String [ InitialExpression = "MondayRushWeather" ];

Parameter SETTINGS = "Server:Basic,SSLConfig:Basic";

Method OnTask() As %Status
{
    set readings = ##class(MondayRush.Weather).Collect(..Server, ..SSLConfig)
    set sc = $$$OK
    if readings.%Size() > 0 {
        set message = ##class(Ens.StringContainer).%New()
        set message.StringValue = readings.%ToJSON()
        set sc = ..BusinessHost.ProcessInput(message)
    }
    // wait the full interval before the next poll
    set ..BusinessHost.%WaitForNextCallInterval = 1
    return sc
}

}
