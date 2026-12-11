/// Humidity readings: where they come from (live, replay, storm) and saving them.
/// Live asks Open-Meteo. Replay asks the weather-feed container, which answers the same way.
Class MondayRush.Weather
{

// replay "now" is this time on asOf, with this many days of history behind it
Parameter REPLAYHOUR = "08:00:00";

Parameter HISTORYDAYS = 7;

// demo value, high enough to be unmistakable on screen
Parameter STORMHUMIDITY = 96;

Parameter SERVER = "api.open-meteo.com";

// the weather-feed service of docker-compose.yml, by its name on the compose network
Parameter FEEDSERVER = "weather-feed";

Parameter FEEDPORT = 8080;

Parameter SSLCONFIG = "MondayRushWeather";

// replay is the default: no internet needed and everyone gets the same numbers
ClassMethod BaseMode() As %String
{
    return $get(^MondayRush("weather", "mode"), "replay")
}

/// What replay plays: "recorded" is a real recorded week (data/weather), "synthetic" the made-up
/// series of data/weather-replay.csv. The feed does the work, this only says which to ask for
ClassMethod Source() As %String
{
    return $get(^MondayRush("weather", "source"), "recorded")
}

ClassMethod SetSource(pSource As %String) As %Status
{
    if (pSource '= "recorded") && (pSource '= "synthetic") return $$$ERROR($$$GeneralError, "source must be recorded or synthetic")
    set ^MondayRush("weather", "source") = pSource
    return $$$OK
}

/// the credit line for the recorded series, shown wherever it is used
ClassMethod Attribution() As %String
{
    return "Recorded weather: Open-Meteo.com historical weather data (CC BY 4.0), 16 to 22 November 2026 in Harrisburg, Pittsburgh, Burlington, Omaha and Columbus. The warehouse and the business data are synthetic."
}

ClassMethod StormLocation() As %String
{
    return $get(^MondayRush("weather", "storm"))
}

ClassMethod Mode() As %String
{
    return $select(..StormLocation() '= "": "storm", 1: ..BaseMode())
}

ClassMethod SetMode(pMode As %String) As %Status
{
    if (pMode '= "live") && (pMode '= "replay") return $$$ERROR($$$GeneralError, "mode must be live or replay; use the storm call for a storm")
    set ^MondayRush("weather", "mode") = pMode
    kill ^MondayRush("weather", "storm")
    return $$$OK
}

ClassMethod StartStorm(pLocation As %String) As %Status
{
    do ..Warehouses(.sites)
    if (pLocation = "") || '$data(sites(pLocation)) return $$$ERROR($$$GeneralError, "unknown warehouse location '"_pLocation_"'")
    set ^MondayRush("weather", "storm") = pLocation
    return $$$OK
}

ClassMethod StopStorm()
{
    kill ^MondayRush("weather", "storm")
}

// follows asOf only, so everyone on the same date sees the same weather
ClassMethod ReplayTime(pAsOf As %String) As %String
{
    return pAsOf_" "_..#REPLAYHOUR
}

// host:port of the feed. ^MondayRush("weather", "feed") overrides it, for a setup outside compose
ClassMethod FeedAddress() As %String
{
    return $get(^MondayRush("weather", "feed"), ..#FEEDSERVER_":"_..#FEEDPORT)
}

// GET on the feed. A feed that is down raises a message that says what to do
ClassMethod GetFeed(pPath As %String) As %DynamicObject
{
    set address = ..FeedAddress()
    set request = ##class(%Net.HttpRequest).%New()
    set request.Server = $piece(address, ":", 1), request.Port = +$piece(address, ":", 2), request.Https = 0, request.Timeout = 10
    set sc = request.Get(pPath)
    if $$$ISERR(sc) {
        $$$ThrowStatus($$$ERROR($$$GeneralError, "weather feed not reachable at "_address_". Start it with: docker compose up -d weather-feed"))
    }
    set status = request.HttpResponse.StatusCode
    if status '= 200 $$$ThrowStatus($$$ERROR($$$GeneralError, "weather feed at "_address_" answered HTTP "_status_" for "_pPath))
    return {}.%FromJSON(request.HttpResponse.Data)
}

// "" when the feed answers, otherwise the reason it does not
ClassMethod FeedStatus() As %String
{
    try {
        do ..GetFeed("/health")
    } catch ex {
        return $system.Status.GetErrorText(ex.AsStatus())
    }
    return ""
}

/// "" when the feed holds data for the source in use and for every warehouse, else what is missing.
/// Used by the self-check, so it makes one small call to the feed
ClassMethod SourceStatus() As %String
{
    try {
        set health = ..GetFeed("/health")
        if ..Source() = "synthetic" {
            return $select(health.points > 0: "", 1: "the feed has no made-up series")
        }
        set known = ","
        set iterator = health.recordedLocations.%GetIterator()
        while iterator.%GetNext(.key, .value) {
            set known = known_value_","
        }
        do ..Warehouses(.sites)
        set id = "", missing = ""
        for {
            set id = $order(sites(id))
            quit:id=""
            if known '[ (","_id_",") set missing = missing_id_" "
        }
        return $select(missing = "": "", 1: "no recorded weather for "_$zstrip(missing, ">W"))
    } catch ex {
        return $extract($system.Status.GetErrorText(ex.AsStatus()), 1, 90)
    }
}

// the reading at or before pAt ("YYYY-MM-DD HH:MM:SS"). pTime stays "" when the series starts later
ClassMethod FeedCurrent(pLatitude, pLongitude, pAt As %String, Output pTime, Output pHumidity, Output pTemperature)
{
    set pTime = "", pHumidity = "", pTemperature = ""
    set body = ..GetFeed("/v1/forecast?latitude="_pLatitude_"&longitude="_pLongitude_"&current=temperature_2m,relative_humidity_2m&timezone=UTC&source="_..Source()_"&asof="_$translate($extract(pAt, 1, 16), " ", "T"))
    set current = body.current
    if '$isobject(current) return
    set pTime = $translate(current.time, "T", " ")_":00"
    set pHumidity = current."relative_humidity_2m", pTemperature = current."temperature_2m"
}

// pPoints(time) = $lb(humidity, temperature) for the week before the replay time on asOf,
// the replay time itself left out
ClassMethod History(pLatitude, pLongitude, pAsOf As %String, Output pPoints)
{
    kill pPoints
    set from = $zdate($zdateh(pAsOf, 3) - ..#HISTORYDAYS, 3)
    set body = ..GetFeed("/v1/forecast?latitude="_pLatitude_"&longitude="_pLongitude_"&hourly=temperature_2m,relative_humidity_2m&timezone=UTC&source="_..Source()_"&start_date="_from_"&end_date="_pAsOf)
    do ..Window(body.hourly, from_" "_..#REPLAYHOUR, ..ReplayTime(pAsOf), .pPoints)
}

// the points of an hourly block from pFrom up to, not including, pUntil. the feed hands out
// whole days, and the rest of the last day is in the future
ClassMethod Window(pHourly As %DynamicObject, pFrom As %String, pUntil As %String, Output pPoints)
{
    kill pPoints
    if '$isobject(pHourly) return
    set times = pHourly.time, humidity = pHourly."relative_humidity_2m", temperature = pHourly."temperature_2m"
    for i = 0:1:times.%Size() - 1 {
        set at = $translate(times.%Get(i), "T", " ")_":00"
        continue:(pFrom ] at)
        quit:('(pUntil ] at))
        set pPoints(at) = $listbuild(humidity.%Get(i), temperature.%Get(i))
    }
}

// replace the replay rows with the week leading up to asOf. rows from another
// date would make the history depend on what was looked at before
ClassMethod SaveHistory() [ Private ]
{
    set asOf = ##class(MondayRush.Config).GetAsOf()
    set from = $zdate($zdateh(asOf, 3) - ..#HISTORYDAYS, 3)_" "_..#REPLAYHOUR
    do ..Warehouses(.sites)
    // ask first: with the feed down the rows saved earlier stay as they are
    set id = ""
    for {
        set id = $order(sites(id), 1, site)
        quit:id=""
        try {
            do ..History($list(site, 2), $list(site, 3), asOf, .points)
            merge week(id) = points
        } catch ex {
            set ^MondayRush("weather", "lastError") = $zdatetime($ztimestamp, 3)_" "_id_": "_$system.Status.GetErrorText(ex.AsStatus())
            return
        }
    }
    set gone = ##class(%SQL.Statement).%ExecDirect(, "DELETE FROM SC_Data.WeatherReading WHERE source = ? AND (readingTime < ? OR readingTime > ?)",
        "replay-feed", from, ..ReplayTime(asOf))
    if gone.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(gone.%SQLCODE, gone.%Message)
    set id = ""
    for {
        set id = $order(sites(id))
        quit:id=""
        // set again by the next save; stays empty when the series has nothing for this date
        kill ^MondayRush("weather", "latest", id)
        set at = ""
        for {
            set at = $order(week(id, at), 1, point)
            quit:at=""
            do ..Save(..Reading(id, at, $list(point, 1), $list(point, 2), "replay-feed", "replay"))
        }
    }
}

// pSites(uid) = $lb(name, latitude, longitude). coordinates come as "lat, lon" text
ClassMethod Warehouses(Output pSites)
{
    kill pSites
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, name, coordinates FROM SC_Data.Location WHERE type = ? ORDER BY uid", "Warehouse")
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
    while rows.%Next() {
        set at = rows.%Get("coordinates")
        set pSites(rows.%Get("uid")) = $listbuild(rows.%Get("name"), $zstrip($piece(at, ",", 1), "<>W"), $zstrip($piece(at, ",", 2), "<>W"))
    }
}

ClassMethod Reading(pLocation As %String, pTime As %String, pHumidity, pTemperature, pSource As %String, pMode As %String) As %DynamicObject
{
    set reading = {"locationId": (pLocation), "readingTime": (pTime), "source": (pSource), "mode": (pMode)}
    do reading.%Set("relativeHumidity", +pHumidity, "number")
    if pTemperature '= "" do reading.%Set("temperature", +pTemperature, "number")
    return reading
}

// one reading per warehouse for the current mode. a failed live call gives no reading, never a made-up one
ClassMethod Collect(pServer As %String = "", pSSL As %String = "") As %DynamicArray
{
    set base = ..BaseMode(), storm = ..StormLocation(), readings = []
    set sim = ..ReplayTime(##class(MondayRush.Config).GetAsOf())
    do ..Warehouses(.sites)
    set id = ""
    for {
        set id = $order(sites(id), 1, site)
        quit:id=""
        set time = "", humidity = "", temperature = "", source = ""
        if base = "live" {
            try {
                do ..FetchLive($list(site, 2), $list(site, 3), $select(pServer = "": ..#SERVER, 1: pServer), $select(pSSL = "": ..#SSLCONFIG, 1: pSSL), .time, .humidity, .temperature)
                set source = "open-meteo"
                kill ^MondayRush("weather", "lastError")
            } catch ex {
                set ^MondayRush("weather", "lastError") = $zdatetime($ztimestamp, 3)_" "_id_": "_ex.DisplayString()
                do ex.Log()
            }
        } else {
            try {
                do ..FeedCurrent($list(site, 2), $list(site, 3), sim, .time, .humidity, .temperature)
                set source = "replay-feed"
                kill ^MondayRush("weather", "lastError")
            } catch ex {
                // no reading rather than a made-up one; the page shows this text
                set ^MondayRush("weather", "lastError") = $zdatetime($ztimestamp, 3)_" "_id_": "_$system.Status.GetErrorText(ex.AsStatus())
            }
        }
        if id = storm {
            // keep the temperature, force the humidity
            if time = "" set time = sim
            do readings.%Push(..Reading(id, time, ..#STORMHUMIDITY, temperature, "storm", "storm"))
        } elseif time '= "" {
            do readings.%Push(..Reading(id, time, humidity, temperature, source, base))
        }
    }
    return readings
}

ClassMethod FetchLive(pLatitude, pLongitude, pServer As %String, pSSL As %String, Output pTime, Output pHumidity, Output pTemperature)
{
    set request = ##class(%Net.HttpRequest).%New()
    set request.Server = pServer, request.Port = 443, request.Https = 1, request.Timeout = 20
    set request.SSLConfiguration = pSSL, request.SSLCheckServerIdentity = 1
    $$$ThrowOnError(request.Get("/v1/forecast?latitude="_pLatitude_"&longitude="_pLongitude_"&current=temperature_2m,relative_humidity_2m&timezone=UTC"))
    set response = request.HttpResponse
    if response.StatusCode '= 200 throw ##class(%Exception.General).%New("OpenMeteo", , , "HTTP "_response.StatusCode)
    set current = {}.%FromJSON(response.Data).current
    // comes back as 2026-01-31T14:45
    set pTime = $translate(current.time, "T", " ")_":00"
    set pHumidity = current."relative_humidity_2m", pTemperature = current."temperature_2m"
}

// save, rebuild the cube, then open or close humidity issues
ClassMethod Ingest(pReadings As %DynamicArray) As %Status
{
    lock +^MondayRush("weather", "ingest"):60
    if '$test return $$$ERROR($$$GeneralError, "another weather poll is still running")
    set sc = $$$OK
    try {
        // history first, so the new readings end up marked as latest
        if ..BaseMode() = "replay" do ..SaveHistory()
        set iterator = pReadings.%GetIterator()
        while iterator.%GetNext(.key, .reading) {
            do ..Save(reading)
        }
        set sc = ##class(MondayRush.Cubes).Build("MrWeatherCube", "poll")
        if $$$ISOK(sc) {
            set iterator = pReadings.%GetIterator()
            while iterator.%GetNext(.key, .reading) {
                do ##class(MondayRush.HumidityAlert).Update(reading.locationId, reading.relativeHumidity, reading.readingTime, reading.source)
            }
        }
    } catch ex {
        set sc = ex.AsStatus()
    }
    lock -^MondayRush("weather", "ingest")
    return sc
}

// same place, time and source = same row, so polling twice adds nothing
ClassMethod Save(pReading As %DynamicObject) [ Private ]
{
    set uid = pReading.locationId_"|"_pReading.readingTime_"|"_pReading.source
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID FROM SC_Data.WeatherReading WHERE uid = ?", uid)
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
    if rows.%Next() {
        set row = ##class(SC.Data.WeatherReading).%OpenId(rows.%Get("ID"))
    } else {
        set row = ##class(SC.Data.WeatherReading).%New()
        set row.uid = uid
    }
    set row.locationId = pReading.locationId, row.readingTime = pReading.readingTime, row.source = pReading.source
    set row.mode = pReading.mode, row.relativeHumidity = pReading.relativeHumidity
    set row.temperature = pReading.%Get("temperature")
    $$$ThrowOnError(row.%Save())
    // "latest" = last one received; replay time can jump back when the clock restarts
    set ^MondayRush("weather", "latest", pReading.locationId) = uid
}

ClassMethod Poll() As %Status
{
    return ..Ingest(..Collect())
}

// used by the cube
ClassMethod IsLatest(pUid As %String, pLocation As %String) As %String
{
    return $select($get(^MondayRush("weather", "latest", pLocation)) = pUid: "Latest", 1: "Older")
}

ClassMethod Latest() As %DynamicObject
{
    set result = {"mode": (..Mode()), "baseMode": (..BaseMode()), "stormLocation": (..StormLocation()), "readings": []}
    set result.thresholds = {"warning": (##class(MondayRush.HumidityAlert).#WARNING), "critical": (##class(MondayRush.HumidityAlert).#CRITICAL), "note": "demo thresholds, not a storage standard"}
    if ..BaseMode() = "replay" {
        do result.%Set("replayTime", ..ReplayTime(##class(MondayRush.Config).GetAsOf()))
        // which series replay plays, and where the recorded one comes from
        do result.%Set("replaySource", ..Source())
        if ..Source() = "recorded" do result.%Set("attribution", ..Attribution())
    }
    if $data(^MondayRush("weather", "lastError")) do result.%Set("lastError", ^MondayRush("weather", "lastError"))
    set location = ""
    for {
        set location = $order(^MondayRush("weather", "latest", location), 1, uid)
        quit:location=""
        set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT locationId, readingTime, relativeHumidity, temperature, source FROM SC_Data.WeatherReading WHERE uid = ?", uid)
        continue:('rows.%Next())
        set item = {"locationId": (rows.%Get("locationId")), "readingTime": ($extract(rows.%Get("readingTime"), 1, 19)), "source": (rows.%Get("source"))}
        do item.%Set("relativeHumidity", +rows.%Get("relativeHumidity"), "number")
        if rows.%Get("temperature") '= "" do item.%Set("temperature", +rows.%Get("temperature"), "number")
        set level = ##class(MondayRush.HumidityAlert).Level(item.relativeHumidity)
        do item.%Set("level", $select(level = "": "normal", 1: level))
        do item.%Set("issueOpen", ##class(MondayRush.HumidityAlert).IsOpen(location), "boolean")
        do result.readings.%Push(item)
    }
    return result
}

}
