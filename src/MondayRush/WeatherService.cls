Class MondayRush.WeatherService Extends Ens.BusinessService
{

Parameter ADAPTER = "MondayRush.WeatherAdapter";

Method OnProcessInput(pInput As Ens.StringContainer, Output pOutput As %RegisteredObject) As %Status
{
    return ..SendRequestSync("MondayRush.WeatherSaver", pInput, .response, 90)
}

}
