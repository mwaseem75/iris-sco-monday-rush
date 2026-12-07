/// rebuilt after every poll, since WeatherReading has no DSTIME and would not sync on its own
Class MondayRush.WeatherCube Extends %DeepSee.CubeDefinition [ DependsOn = (SC.Data.WeatherReading, MondayRush.Weather) ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="MrWeatherCube" sourceClass="SC.Data.WeatherReading" countMeasureName="%COUNT">
  <dimension name="latest" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="flag" sourceExpression="##class(MondayRush.Weather).IsLatest(%source.uid,%source.locationId)"/>
    </hierarchy>
  </dimension>
  <dimension name="location" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="locationId" sourceProperty="locationId"/>
    </hierarchy>
  </dimension>
  <dimension name="readingDay" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="day" sourceExpression="$extract(%source.readingTime,1,10)"/>
    </hierarchy>
  </dimension>
  <measure name="maxHumidity" sourceProperty="relativeHumidity" aggregate="MAX"/>
  <measure name="maxTemperature" sourceProperty="temperature" aggregate="MAX"/>
  <listing name="WeatherListing" listingType="table" fieldList="uid,locationId,readingTime,relativeHumidity,temperature,source,mode"/>
</cube>
}

}
