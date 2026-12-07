/// Expiry bucket rule, shared by cube, summary and tests
Class MondayRush.Expiry
{

// Expired < asOf 00:00 <= Expiring < asOf+minDays (+1 when boundary is tooSoon) <= Good
// (Good is the same line the lot picker uses)
ClassMethod Bucket(pExpiration As %String, pAsOf As %String = "", pMinDays As %String = "") As %String
{
    if pExpiration = "" return "Unknown"
    set expiry = pExpiration
    // a bare date means midnight; left short it would sort before "date 00:00:00"
    if $length(expiry) = 10 set expiry = expiry_" 00:00:00"
    do ..Limits(pAsOf, pMinDays, .start, .cutoff)
    // fixed-width timestamps compare as strings; "a ] b" = a sorts after b
    if start ] expiry return "Expired"
    if cutoff ] expiry return "Expiring"
    return "Good"
}

// shown on the dashboard instead of PART008. an unknown id stays as it is
ClassMethod ProductName(pId As %String) As %String
{
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT name FROM SC_Data.Product WHERE uid = ?", pId)
    if rows.%SQLCODE < 0 throw ##class(%Exception.SQL).CreateFromSQLCODE(rows.%SQLCODE, rows.%Message)
    if rows.%Next() && (rows.%Get("name") '= "") return rows.%Get("name")
    return pId
}

ClassMethod Limits(pAsOf As %String = "", pMinDays As %String = "", Output pStart As %String, Output pCutoff As %String)
{
    set asOf = $select(pAsOf = "": ##class(MondayRush.Config).GetAsOf(), 1: pAsOf)
    set minDays = $select(pMinDays = "": ##class(MondayRush.Config).GetMinDays(), 1: pMinDays)
    set pStart = asOf_" 00:00:00"
    set pCutoff = $zdate($zdateh(asOf, 3) + minDays + ##class(MondayRush.Config).EdgeDays(), 3)_" 00:00:00"
}

}
