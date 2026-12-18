/// the setup check of the WhatsApp channel: what it reports, and that no secret leaves it
Class MondayRush.Tests.WhatsAppCheckTest Extends MondayRush.Tests.Base
{

Parameter ACCOUNT = "MondayRushWhatsApp";

Parameter HOOK = "MondayRushWhatsAppWebhook";

// obviously fake values, so a leak is easy to see
Parameter TOKEN = "fake-token-4f9c1a";

Parameter SECRET = "fake-secret-7b2d0e";

Parameter VERIFY = "fake-verify-1a8e55";

Method OnBeforeOneTest(pTestName As %String) As %Status
{
    set sc = ##super(pTestName)
    do ..Clean()
    return sc
}

Method OnAfterOneTest(pTestName As %String) As %Status
{
    do ..Clean()
    return ##super(pTestName)
}

Method Clean()
{
    kill ^MondayRush.WhatsApp("last")
    for name = ..#ACCOUNT, ..#HOOK {
        if ##class(Ens.Config.Credentials).%ExistsId(name) do ##class(Ens.Config.Credentials).%DeleteId(name)
    }
}

Method Find(pResult As %DynamicObject, pStart As %String) As %DynamicObject
{
    set iterator = pResult.checks.%GetIterator()
    while iterator.%GetNext(.key, .item) {
        if $extract(item.name, 1, $length(pStart)) = pStart return item
    }
    return ""
}

Method TestNothingIsSetUpYet()
{
    set result = ##class(MondayRush.WhatsAppCheck).Run()
    do $$$AssertEquals(result.mode, "off")
    do $$$AssertTrue(result.modeNote [ "channel is off", result.modeNote)
    do $$$AssertEquals(result.checks.%Size(), 10)
    do $$$AssertNotTrue(..Find(result, "Mode is live").ok)
    do $$$AssertNotTrue(..Find(result, "Credentials entry MondayRushWhatsApp exists").ok)
    do $$$AssertTrue(..Find(result, "Credentials entry MondayRushWhatsApp exists").liveOnly)
    do $$$AssertTrue(..Find(result, "Credentials entry MondayRushWhatsApp exists").fix '= "", "a hint for what is missing")
    do $$$AssertTrue(..Find(result, "The last message went out").ok, "nothing sent is not a failure")
    do $$$AssertNotTrue(..Find(result, "A webhook call has arrived").ok)
    do $$$AssertEquals(..Find(result, "A webhook call has arrived").detail, "none yet")
    do $$$AssertTrue(result.summary [ " of 10 checks ok", result.summary)
}

Method TestEntriesAreReportedNotRevealed()
{
    do $$$AssertStatusOK(##class(Ens.Config.Credentials).SetCredential(..#ACCOUNT, "123456789012345", ..#TOKEN, 1))
    do $$$AssertStatusOK(##class(Ens.Config.Credentials).SetCredential(..#HOOK, ..#VERIFY, ..#SECRET, 1))
    set result = ##class(MondayRush.WhatsAppCheck).Run()
    for name = "Credentials entry MondayRushWhatsApp exists", "Phone number id is set", "Access token is set", "Credentials entry MondayRushWhatsAppWebhook exists", "Verify token is set", "Webhook secret is set" {
        do $$$AssertTrue(..Find(result, name).ok, name)
        do $$$AssertEquals(..Find(result, name).fix, "", "no hint when it is fine: "_name)
    }
    set json = result.%ToJSON()
    for secret = ..#TOKEN, ..#SECRET, ..#VERIFY, "123456789012345" {
        do $$$AssertNotTrue(json [ secret, "the output holds no "_secret)
    }
    // an entry without a password: the token is missing
    do $$$AssertStatusOK(##class(Ens.Config.Credentials).SetCredential(..#ACCOUNT, "123456789012345", "x", 1))
    set entry = ##class(Ens.Config.Credentials).%OpenId(..#ACCOUNT)
    set entry.Password = ""
    do entry.%Save()
    do $$$AssertNotTrue(..Find(##class(MondayRush.WhatsAppCheck).Run(), "Access token is set").ok)
}

Method TestTheLastCallsAreShownShort()
{
    set ^MondayRush.WhatsApp("last", "inbound") = "2026-12-11T09:00:00Z"
    set result = ##class(MondayRush.WhatsAppCheck).Run()
    do $$$AssertTrue(..Find(result, "A webhook call has arrived").ok)
    do $$$AssertEquals(..Find(result, "A webhook call has arrived").detail, "last at 2026-12-11T09:00:00Z")
    set ^MondayRush.WhatsApp("last", "outbound") = $listbuild("2026-12-11T09:01:00Z", 0, 400, 131030, "Recipient phone number not in allowed list: 4915112345678")
    set check = ..Find(##class(MondayRush.WhatsAppCheck).Run(), "The last message went out")
    do $$$AssertNotTrue(check.ok)
    do $$$AssertTrue((check.detail [ "HTTP 400, code 131030"), check.detail)
    do $$$AssertNotTrue(check.detail [ "4915112345678", "a long number is masked")
    do $$$AssertTrue(check.fix [ "WHATSAPP_SETUP", check.fix)
    set ^MondayRush.WhatsApp("last", "outbound") = $listbuild("2026-12-11T09:02:00Z", 1, 200, "", "")
    do $$$AssertTrue(..Find(##class(MondayRush.WhatsAppCheck).Run(), "The last message went out").ok)
}

Method TestNumbersThatLookWrongAreWarnedAbout()
{
    set sam = $get(^MondayRush("whatsapp", "sam")), deputy = $get(^MondayRush("whatsapp", "deputyNumber"))
    try {
        set ^MondayRush("whatsapp", "sam") = "004915112345678", ^MondayRush("whatsapp", "deputyNumber") = "0049151999888"
        do $$$AssertStatusOK(##class(Ens.Config.Credentials).SetCredential(..#ACCOUNT, "4915112345", ..#TOKEN, 1))
        set result = ##class(MondayRush.WhatsAppCheck).Run()
        do $$$AssertEquals(result.checks.%Size(), 13, "three warnings on top of the ten checks")
        for name = "Sam's number has no leading 00", "The deputy's number has no leading 00", "The phone number id looks like an id" {
            do $$$AssertNotTrue(..Find(result, name).ok, name)
            do $$$AssertTrue(..Find(result, name).fix '= "", "a hint for "_name)
        }
        set json = result.%ToJSON()
        for value = "004915112345678", "0049151999888", "4915112345", ..#TOKEN {
            do $$$AssertNotTrue(json [ value, "the output holds no "_value)
        }
        // an id of 15 digits is fine, and so are numbers without 00
        do $$$AssertStatusOK(##class(Ens.Config.Credentials).SetCredential(..#ACCOUNT, "123456789012345", ..#TOKEN, 1))
        set ^MondayRush("whatsapp", "sam") = "4915112345678", ^MondayRush("whatsapp", "deputyNumber") = ""
        set result = ##class(MondayRush.WhatsAppCheck).Run()
        do $$$AssertEquals(result.checks.%Size(), 10)
        // an id that starts with 00 is flagged whatever its length
        do $$$AssertStatusOK(##class(Ens.Config.Credentials).SetCredential(..#ACCOUNT, "001234567890123456", ..#TOKEN, 1))
        do $$$AssertNotTrue(..Find(##class(MondayRush.WhatsAppCheck).Run(), "The phone number id looks like an id").ok)
    } catch ex {
        set ^MondayRush("whatsapp", "sam") = sam, ^MondayRush("whatsapp", "deputyNumber") = deputy
        throw ex
    }
    set ^MondayRush("whatsapp", "sam") = sam, ^MondayRush("whatsapp", "deputyNumber") = deputy
}

Method TestMockModeSaysWhatItIs()
{
    do $$$AssertStatusOK(##class(MondayRush.WhatsAppChannel).Save({"mode": "mock"}))
    try {
        set result = ##class(MondayRush.WhatsAppCheck).Run()
        do $$$AssertEquals(result.mode, "mock")
        do $$$AssertTrue(result.modeNote [ "stand-in", result.modeNote)
        do $$$AssertTrue(..Find(result, "Mode is live").fix [ "stand-in", "the hint says what mock mode is")
        do $$$AssertNotTrue(result.%ToJSON() [ "000000000001", "not even the stand-in number in full")
    } catch ex {
        do ##class(MondayRush.WhatsAppChannel).Save({"mode": "off"})
        throw ex
    }
    do $$$AssertStatusOK(##class(MondayRush.WhatsAppChannel).Save({"mode": "off"}))
}

}
