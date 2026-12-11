/// the weather feed, humidity levels and the one-issue-per-location rule. issues here use the "test" scope
Class MondayRush.Tests.WeatherTest Extends %UnitTest.TestCase
{

Parameter SCOPE = "test";

Property SavedSource As %String;

/// the first tests were written for the made-up series, so every test starts on it; the
/// recorded week has its own tests that switch
Method OnBeforeOneTest(pTestName As %String) As %Status
{
    set ..SavedSource = $get(^MondayRush("weather", "source"))
    set ^MondayRush("weather", "source") = "synthetic"
    return ..Clean()
}

Method OnAfterOneTest(pTestName As %String) As %Status
{
    if ..SavedSource = "" { kill ^MondayRush("weather", "source") } else { set ^MondayRush("weather", "source") = ..SavedSource }
    return ..Clean()
}

Method Clean() As %Status
{
    kill ^MondayRush("humidity", "now", ..#SCOPE)
    set rows = ##class(%SQL.Statement).%ExecDirect(, "DELETE FROM SC_Data.Issue WHERE source = ?", ##class(MondayRush.HumidityAlert).Source(..#SCOPE))
    if rows.%SQLCODE < 0 return $$$ERROR($$$GeneralError, "cleanup SQL "_rows.%SQLCODE)
    return $$$OK
}

// the feed container is part of the stack, so these call it for real
Method TestFeedCurrent()
{
    do ..AssertFeed("2026-12-11 08:00:00", "2026-12-11 08:00:00", 61, "snapshot date")
    do ..AssertFeed("2026-12-17 08:00:00", "2026-12-17 08:00:00", 94, "wet spell")
    do ..AssertFeed("2026-12-11 08:40:00", "2026-12-11 08:00:00", 61, "between points: the earlier one")
    do ..AssertFeed("2026-12-03 23:00:00", "", "", "before the series starts")
}

Method TestReplayTimeFollowsAsOf()
{
    do $$$AssertEquals(##class(MondayRush.Weather).ReplayTime("2026-12-11"), "2026-12-11 08:00:00")
    do $$$AssertEquals(##class(MondayRush.Weather).ReplayTime("2026-12-17"), "2026-12-17 08:00:00")
}

// seven days back to the same hour, the replay time itself not included
Method TestHistoryWindow()
{
    set hourly = {"time": [], "relative_humidity_2m": [], "temperature_2m": []}
    for at = "2026-12-04T07:00", "2026-12-04T08:00", "2026-12-08T12:00", "2026-12-11T07:00", "2026-12-11T08:00", "2026-12-11T09:00" {
        do hourly.time.%Push(at), hourly."relative_humidity_2m".%Push(50), hourly."temperature_2m".%Push(1)
    }
    do ##class(MondayRush.Weather).Window(hourly, "2026-12-04 08:00:00", "2026-12-11 08:00:00", .points)
    set seen = "", at = ""
    for {
        set at = $order(points(at))
        quit:at=""
        set seen = seen_$extract(at, 6, 13)_" "
    }
    do $$$AssertEquals(seen, "12-04 08 12-08 12 12-11 07 ")
}

// the shipped file through the feed: normal on the default date, wet on the 17th, a full week behind
Method TestShippedSeries()
{
    do ##class(MondayRush.Weather).Warehouses(.sites)
    set site = sites("LOC-WARE-001")
    for date = "2026-12-11", "2026-12-17" {
        do ##class(MondayRush.Weather).FeedCurrent($list(site, 2), $list(site, 3), ##class(MondayRush.Weather).ReplayTime(date), .time, .humidity, .temperature)
        set level(date) = ##class(MondayRush.HumidityAlert).Level(humidity)
    }
    do $$$AssertEquals(level("2026-12-11"), "")
    do $$$AssertEquals(level("2026-12-17"), "critical")
    do ##class(MondayRush.Weather).History($list(site, 2), $list(site, 3), "2026-12-11", .points)
    set count = 0, at = ""
    for {
        set at = $order(points(at))
        quit:at=""
        set count = count + 1
    }
    do $$$AssertEquals(count, 7 * 24, "hourly points in the week before")
}

// the recorded week, through the feed: calm on the default Friday, a clear spike on a Tuesday
Method TestRecordedSeries()
{
    set ^MondayRush("weather", "source") = "recorded"
    do ##class(MondayRush.Weather).Warehouses(.sites)
    set site = sites("LOC-WARE-001")
    for date = "2026-12-11", "2026-12-08" {
        do ##class(MondayRush.Weather).FeedCurrent($list(site, 2), $list(site, 3), ##class(MondayRush.Weather).ReplayTime(date), .time, .humidity, .temperature)
        set level(date) = ##class(MondayRush.HumidityAlert).Level(humidity)
        set value(date) = humidity
    }
    do $$$AssertEquals(value("2026-12-11"), 70, "Friday 20 November, 08:00")
    do $$$AssertEquals(level("2026-12-11"), "", "below the warning")
    do $$$AssertEquals(value("2026-12-08"), 92, "Tuesday 17 November, 08:00")
    do $$$AssertEquals(level("2026-12-08"), "critical", "the spike")
    do ##class(MondayRush.Weather).History($list(site, 2), $list(site, 3), "2026-12-11", .points)
    set count = 0, at = ""
    for {
        set at = $order(points(at))
        quit:at=""
        set count = count + 1
    }
    do $$$AssertEquals(count, 7 * 24, "a full week behind, from the recording")
    do $$$AssertTrue(##class(MondayRush.Weather).Attribution() [ "Open-Meteo.com", "the credit line is there")
}

Method TestSourceIsChecked()
{
    do $$$AssertStatusOK(##class(MondayRush.Weather).SetSource("recorded"))
    do $$$AssertStatusNotOK(##class(MondayRush.Weather).SetSource("invented"))
    do $$$AssertEquals(##class(MondayRush.Weather).Source(), "recorded")
}

// with no feed, replay gives no reading and a message, and does not raise an error
Method TestFeedDown()
{
    set saved = $get(^MondayRush("weather", "feed")), savedError = $get(^MondayRush("weather", "lastError"))
    set ^MondayRush("weather", "feed") = "no-such-feed.invalid:8080"
    try {
        set readings = ##class(MondayRush.Weather).Collect()
        set text = ##class(MondayRush.Weather).FeedStatus()
        set message = $get(^MondayRush("weather", "lastError"))
    } catch ex {
        set text = "raised "_ex.DisplayString(), message = text
        set readings = ""
    }
    if saved = "" { kill ^MondayRush("weather", "feed") } else { set ^MondayRush("weather", "feed") = saved }
    if savedError = "" { kill ^MondayRush("weather", "lastError") } else { set ^MondayRush("weather", "lastError") = savedError }
    do $$$AssertEquals($isobject(readings) && (readings.%Size() = 0), 1, "no reading, no crash")
    do $$$AssertTrue(text [ "weather feed not reachable at no-such-feed.invalid:8080", text)
    do $$$AssertTrue(message [ "docker compose up -d weather-feed", message)
}

Method TestLevels()
{
    do $$$AssertEquals(##class(MondayRush.HumidityAlert).Level(74.9), "")
    do $$$AssertEquals(##class(MondayRush.HumidityAlert).Level(75), "warning")
    do $$$AssertEquals(##class(MondayRush.HumidityAlert).Level(84.9), "warning")
    do $$$AssertEquals(##class(MondayRush.HumidityAlert).Level(85), "critical")
}

Method TestOneIssuePerLocation()
{
    do ..Reading(80)
    do ..Reading(80)
    do ..Reading(82)
    do ..AssertIssues(1, 1, "three high readings")
    do $$$AssertEquals(..Field("severity"), 2, "warning is SCO medium")
    set first = ..Field("ID")

    do ..Reading(90)
    do ..AssertIssues(1, 1, "worse, same issue")
    do $$$AssertEquals(..Field("severity"), 3, "critical is SCO high")

    do ..Reading(74)
    do ..AssertIssues(0, 1, "back to normal closes it")
    do $$$AssertEquals(..Field("resolutionType"), "noLongerValid")
    do ..Reading(60)
    do ..AssertIssues(0, 1, "stays closed")

    do ..Reading(88)
    do ..AssertIssues(1, 1, "humid again reopens the same record")
    do $$$AssertEquals(..Field("ID"), first)
}

// only damp-sensitive stock at the flagged location is marked
Method TestHumidityMarksSensitivePartsOnly()
{
    for category = "Candy", "Cookies", "Beverage", "Snacks" {
        do $$$AssertTrue(##class(MondayRush.Config).IsDampSensitive(category), category)
    }
    for category = "Chocolate", "Nuts", "Packaging", "" {
        do $$$AssertNotTrue(##class(MondayRush.Config).IsDampSensitive(category), "not "_category)
    }
    set model = {"asOf": "2026-12-11", "humidityAlerts": [{"locationId": "W"}],
        "parts": {"SOFT": {"dampSensitive": true}, "HARD": {"dampSensitive": false}, "GONE": {"dampSensitive": true}},
        "lots": [{"part": "SOFT", "location": "W", "quantity": 5, "expires": "2027-01-30 00:00:00"},
            {"part": "HARD", "location": "W", "quantity": 5, "expires": "2027-01-30 00:00:00"},
            {"part": "GONE", "location": "W", "quantity": 5, "expires": "2026-12-01 00:00:00"}]}
    set flagged = ##class(MondayRush.Readiness).HumidParts(model)
    do $$$AssertEquals(flagged.%ToJSON(), "{""SOFT"":1}")
}

Method TestShippedPartsFlagged()
{
    set model = ##class(MondayRush.PlanData).Load("2026-12-11", 21, "weekly", 0)
    set list = "", part = "", iterator = model.parts.%GetIterator()
    while iterator.%GetNext(.part, .info) {
        if info.dampSensitive set sensitive(part) = ""
    }
    set part = ""
    for {
        set part = $order(sensitive(part))
        quit:part=""
        set list = list_+$extract(part, 5, *)_" "
    }
    do $$$AssertEquals(list, "1 2 3 4 5 6 9 13 14 15 ")
}

Method TestStormNeedsAWarehouse()
{
    do $$$AssertStatusNotOK(##class(MondayRush.Weather).StartStorm("LOC-CUST-1"))
    do $$$AssertStatusNotOK(##class(MondayRush.Weather).SetMode("storm"))
}

Method Reading(pHumidity)
{
    do ##class(MondayRush.HumidityAlert).Update("LOC-T", pHumidity, "2026-12-11 00:00:00", "test", ..#SCOPE)
}

Method AssertFeed(pAt As %String, pTime As %String, pHumidity, pLabel As %String)
{
    do ##class(MondayRush.Weather).Warehouses(.sites)
    set site = sites("LOC-WARE-001")
    do ##class(MondayRush.Weather).FeedCurrent($list(site, 2), $list(site, 3), pAt, .time, .humidity, .temperature)
    do $$$AssertEquals(time_" "_humidity, pTime_" "_pHumidity, pLabel)
}

Method AssertIssues(pOpen As %Integer, pTotal As %Integer, pLabel As %String)
{
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT COUNT(*) AS total, SUM(CASE WHEN status <> 'closed' THEN 1 ELSE 0 END) AS live FROM SC_Data.Issue WHERE source = ?",
        ##class(MondayRush.HumidityAlert).Source(..#SCOPE))
    do rows.%Next()
    do $$$AssertEquals((+rows.%Get("live"))_" of "_(+rows.%Get("total")), pOpen_" of "_pTotal, pLabel)
}

Method Field(pName As %String) As %String
{
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT ID FROM SC_Data.Issue WHERE uid = ?", ##class(MondayRush.HumidityAlert).Uid("LOC-T", ..#SCOPE))
    do rows.%Next()
    set issue = ##class(SC.Data.Issue).%OpenId(rows.%Get("ID"), 0)
    return $select(pName = "ID": issue.%Id(), 1: $property(issue, pName))
}

}
