Class MondayRush.Tests.ExpiryBucketTest Extends MondayRush.Tests.Base
{

Method TestExactlyOnAsOf()
{
    do ..AssertBucket("2026-12-11 00:00:00", "Expiring", "midnight starting asOf")
    do ..AssertBucket("2026-12-10 23:59:59", "Expired", "one second earlier")
    do ..AssertBucket("2026-12-11", "Expiring", "bare date means midnight")
}

Method TestExactlyMinDaysLater()
{
    do ..AssertBucket("2027-01-01 00:00:00", "Good", "asOf + 21 days")
    do ..AssertBucket("2026-12-31 23:59:59", "Expiring", "one second earlier")
    do ..AssertBucket("2027-01-01 11:05:00", "Good", "later on the cutoff day")
}

Method TestNullDate()
{
    do ..AssertBucket("", "Unknown", "no date")
}

Method TestOtherSettings()
{
    do $$$AssertEquals(##class(MondayRush.Expiry).Bucket("2026-12-11 00:00:00", "2026-12-11", 0), "Good", "minDays 0 leaves no expiring window")
    do $$$AssertEquals(##class(MondayRush.Expiry).Bucket("2027-02-28 12:00:00", "2027-02-01", 28), "Expiring", "window across a short month")
}

// bucket is baked into the cube, setters must rebuild
Method TestSettingsRebuildCube()
{
    set expired = "[expiryStatus].[H1].[status].&[Expired]"
    set expiring = "[expiryStatus].[H1].[status].&[Expiring]"
    do $$$AssertEquals(..CubeValue("MrExpiryCube", "totalQuantity", expired), $select(..Frost(): 5286, 1: 5091), "expired at the default date")
    do $$$AssertEquals(..CubeValue("MrExpiryCube", "totalQuantity", expiring), $select(..Frost(): 61314, 1: 61189), "expiring at the default window")

    do $$$AssertStatusOK(##class(MondayRush.Config).SetMinDays(0))
    do $$$AssertEquals(..CubeValue("MrExpiryCube", "totalQuantity", expiring), 0, "no window, nothing expiring")

    do $$$AssertStatusOK(##class(MondayRush.Config).SetAsOf("2027-01-01"))
    do ##class(MondayRush.Expiry).Limits(, , .start, .cutoff)
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT SUM(quantity) AS n FROM SC_Data.ProductInventory WHERE expirationDate < ?", start)
    do $$$AssertTrue(rows.%Next(), "expected quantity query")
    do $$$AssertEquals(..CubeValue("MrExpiryCube", "totalQuantity", expired), +rows.%Get("n"), "expired at the new date")
}

Method AssertBucket(pExpiration As %String, pExpected As %String, pLabel As %String)
{
    do $$$AssertEquals(##class(MondayRush.Expiry).Bucket(pExpiration), pExpected, pLabel)
}

}
