/// Settings, kept in ^MondayRush
Class MondayRush.Config
{

// date of the contest snapshot
Parameter DEFAULTASOF = "2026-12-11";

// anything expiring within 3 weeks is too late to ship
Parameter DEFAULTMINDAYS = 21;

// A lot that expires on day asOf + minDays (day 21 at the default) is usable. The task says
// "within the next 3 weeks", which can also be read as too soon. "tooSoon" switches the reading
Parameter DEFAULTBOUNDARY = "usable";

Parameter DEFAULTHEADLINE = "requested";

Parameter DEFAULTMODE = "riskAdjusted";

Parameter DEFAULTSPREAD = "weekly";

Parameter DEFAULTINCLUDEPAST = 0;

// DEMO ASSUMPTION. The contest data says nothing about storage, so these product
// categories are taken to spoil or go soft in damp air: canes and bark, cookies and kits,
// cocoa mix, popcorn, bars and pretzels. Chocolate, nuts and packaging are left out
Parameter DAMPCATEGORIES = "Candy,Cookies,Beverage,Snacks";

ClassMethod GetAsOf() As %String
{
    return $get(^MondayRush("asOf"), ..#DEFAULTASOF)
}

// rebuilds the cubes before returning
ClassMethod SetAsOf(pAsOf As %String) As %Status
{
    if '..IsDate(pAsOf) return $$$ERROR($$$GeneralError, "asOf must be a real date written as YYYY-MM-DD")
    set ^MondayRush("asOf") = pAsOf
    set sc = ##class(MondayRush.Cubes).EnsureCurrent()
    return:$$$ISERR(sc) sc
    // replay time hangs off asOf
    if '$data(^||MondayRushNoSync) && (##class(MondayRush.Weather).BaseMode() = "replay") {
        set sc = ##class(MondayRush.Weather).Poll()
        return:$$$ISERR(sc) sc
    }
    return ##class(MondayRush.ActionSync).AfterChange()
}

ClassMethod GetMinDays() As %Integer
{
    return $get(^MondayRush("minDays"), ..#DEFAULTMINDAYS)
}

ClassMethod SetMinDays(pMinDays As %String) As %Status
{
    if '..IsDayCount(pMinDays) return $$$ERROR($$$GeneralError, "minDays must be a whole number from 0 to 36500")
    set ^MondayRush("minDays") = +pMinDays
    set sc = ##class(MondayRush.Cubes).EnsureCurrent()
    return:$$$ISERR(sc) sc
    return ##class(MondayRush.ActionSync).AfterChange()
}

ClassMethod GetBoundary() As %String
{
    return $get(^MondayRush("boundary"), ..#DEFAULTBOUNDARY)
}

ClassMethod SetBoundary(pBoundary As %String) As %Status
{
    if '..IsBoundary(pBoundary) return $$$ERROR($$$GeneralError, "boundary must be usable or tooSoon")
    set ^MondayRush("boundary") = pBoundary
    set sc = ##class(MondayRush.Cubes).EnsureCurrent()
    return:$$$ISERR(sc) sc
    return ##class(MondayRush.ActionSync).AfterChange()
}

ClassMethod IsBoundary(pBoundary As %String) As %Boolean
{
    return (pBoundary = "usable") || (pBoundary = "tooSoon")
}

/// extra days on top of minDays before a lot is usable: 0 when day 21 itself is usable, 1 when it is too soon
ClassMethod EdgeDays(pBoundary As %String = "") As %Integer
{
    return $select($select(pBoundary = "": ..GetBoundary(), 1: pBoundary) = "tooSoon": 1, 1: 0)
}

ClassMethod GetHeadline() As %String
{
    return $get(^MondayRush("headline"), ..#DEFAULTHEADLINE)
}

ClassMethod SetHeadline(pHeadline As %String) As %Status
{
    if (pHeadline '= "requested") && (pHeadline '= "committed") {
        return $$$ERROR($$$GeneralError, "headline must be requested or committed")
    }
    set ^MondayRush("headline") = pHeadline
    return $$$OK
}

ClassMethod GetMode() As %String
{
    return $get(^MondayRush("mode"), ..#DEFAULTMODE)
}

ClassMethod SetMode(pMode As %String) As %Status
{
    if '..IsMode(pMode) return $$$ERROR($$$GeneralError, "mode must be riskAdjusted or promised")
    set ^MondayRush("mode") = pMode
    return ##class(MondayRush.ActionSync).AfterChange()
}

ClassMethod IsMode(pMode As %String) As %Boolean
{
    return (pMode = "riskAdjusted") || (pMode = "promised")
}

// weekly, or none (one need date per row)
ClassMethod GetSpread() As %String
{
    return $get(^MondayRush("spread"), ..#DEFAULTSPREAD)
}

ClassMethod SetSpread(pSpread As %String) As %Status
{
    if '..IsSpread(pSpread) return $$$ERROR($$$GeneralError, "spread must be weekly or none")
    set ^MondayRush("spread") = pSpread
    return ##class(MondayRush.ActionSync).AfterChange()
}

ClassMethod IsSpread(pSpread As %String) As %Boolean
{
    return (pSpread = "weekly") || (pSpread = "none")
}

ClassMethod GetIncludePast() As %Integer
{
    return $get(^MondayRush("includePast"), ..#DEFAULTINCLUDEPAST)
}

ClassMethod SetIncludePast(pValue As %String) As %Status
{
    if (pValue '= 0) && (pValue '= 1) return $$$ERROR($$$GeneralError, "includePast must be 0 or 1")
    set ^MondayRush("includePast") = +pValue
    return ##class(MondayRush.ActionSync).AfterChange()
}

ClassMethod IsDampSensitive(pCategory As %String) As %Boolean
{
    return (pCategory '= "") && ((","_..#DAMPCATEGORIES_",") [ (","_pCategory_","))
}

// several settings in one go, with a single rebuild and issue sync. pLater saves the values and
// returns; the rebuild then runs in the background (see MondayRush.Refresh) and the answer to
// a read waits for it
ClassMethod Save(pSettings As %DynamicObject, pLater As %Boolean = 0) As %Status
{
    set asOf = pSettings.%Get("asOf"), minDays = pSettings.%Get("minDays"), mode = pSettings.%Get("mode")
    set boundary = pSettings.%Get("boundary")
    if (asOf = "") && (minDays = "") && (mode = "") && (boundary = "") return $$$ERROR($$$GeneralError, "send asOf, minDays, mode or boundary")
    if (boundary '= "") && '..IsBoundary(boundary) return $$$ERROR($$$GeneralError, "boundary must be usable or tooSoon")
    // check all of them first: a bad one must not leave the others half saved
    if (asOf '= "") && '..IsDate(asOf) return $$$ERROR($$$GeneralError, "asOf must be a real date written as YYYY-MM-DD")
    if (minDays '= "") && '..IsDayCount(minDays) return $$$ERROR($$$GeneralError, "minDays must be a whole number from 0 to 36500")
    if (mode '= "") && '..IsMode(mode) return $$$ERROR($$$GeneralError, "mode must be riskAdjusted or promised")

    set moved = (asOf '= "") && (asOf '= ..GetAsOf())
    if asOf '= "" set ^MondayRush("asOf") = asOf
    if minDays '= "" set ^MondayRush("minDays") = +minDays
    if mode '= "" set ^MondayRush("mode") = mode
    if boundary '= "" set ^MondayRush("boundary") = boundary
    if pLater {
        do ##class(MondayRush.Refresh).Request(moved)
        return $$$OK
    }
    // does nothing when the cubes already match
    set sc = ##class(MondayRush.Cubes).EnsureCurrent()
    return:$$$ISERR(sc) sc
    if moved && '$data(^||MondayRushNoSync) && (##class(MondayRush.Weather).BaseMode() = "replay") {
        set sc = ##class(MondayRush.Weather).Poll()
        return:$$$ISERR(sc) sc
    }
    return ##class(MondayRush.ActionSync).AfterChange()
}

ClassMethod IsDate(pDate As %String) As %Boolean
{
    if pDate '? 4N1"-"2N1"-"2N return 0
    // last arg: bad dates like 02-30 give -1 instead of throwing
    return $zdateh(pDate, 3, , , , , , , -1) '= -1
}

ClassMethod IsDayCount(pDays As %String) As %Boolean
{
    return (pDays ? 1.5N) && (pDays <= 36500)
}

}
