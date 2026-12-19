/// the test message of the WhatsApp panel: the checks on the number, the plain words for each Meta error,
/// and the whole send against the stand-in
Class MondayRush.Tests.WhatsAppTestMessageTest Extends MondayRush.Tests.Base
{

Method OnAfterOneTest(pTestName As %String) As %Status
{
    do ##class(MondayRush.WhatsAppChannel).Save({"mode": "off", "standInUrl": ""})
    return ##super(pTestName)
}

Method TestNumberChecks()
{
    do $$$AssertTrue(##class(MondayRush.WhatsAppTest).CheckNumber("4915112345678", .number, .problem), "a good number")
    do $$$AssertEquals(number, "4915112345678")
    do $$$AssertTrue(##class(MondayRush.WhatsAppTest).CheckNumber(" 12345678 ", .number), "spaces around it are dropped")
    do $$$AssertEquals(number, "12345678")
    do $$$AssertTrue(##class(MondayRush.WhatsAppTest).CheckNumber("123456789012345", .number), "15 digits is the longest")
    do $$$AssertNotTrue(##class(MondayRush.WhatsAppTest).CheckNumber("+4915112345678", .number, .problem))
    do $$$AssertTrue(problem [ "Remove the +", problem)
    do $$$AssertNotTrue(##class(MondayRush.WhatsAppTest).CheckNumber("004915112345678", .number, .problem))
    do $$$AssertTrue(problem [ "Remove the 00", problem)
    do $$$AssertNotTrue(##class(MondayRush.WhatsAppTest).CheckNumber("49 151 12345", .number, .problem))
    do $$$AssertTrue(problem [ "digits only", problem)
    do $$$AssertNotTrue(##class(MondayRush.WhatsAppTest).CheckNumber("1234567", .number, .problem))
    do $$$AssertTrue(problem [ "8 to 15", problem)
    do $$$AssertNotTrue(##class(MondayRush.WhatsAppTest).CheckNumber("1234567890123456", .number, .problem))
    do $$$AssertNotTrue(##class(MondayRush.WhatsAppTest).CheckNumber("", .number, .problem))
    do $$$AssertEquals(##class(MondayRush.WhatsAppTest).Mask("4915112345678"), "...5678")
}

Method TestMetaErrorsInPlainWords()
{
    do ##class(MondayRush.WhatsAppTest).Explain(131030, "(#131030) Recipient phone number not in allowed list", .reason, .fix)
    do $$$AssertTrue(reason [ "not on the list", reason)
    do $$$AssertTrue(fix [ "Add this number as a recipient", fix)
    for code = 131047, 131026 {
        do ##class(MondayRush.WhatsAppTest).Explain(code, "x", .reason, .fix)
        do $$$AssertTrue((reason [ "24 hour") || (reason [ "24 hours"), code_": "_reason)
        do $$$AssertTrue(fix [ "template", fix)
    }
    do ##class(MondayRush.WhatsAppTest).Explain(190, "x", .reason, .fix)
    do $$$AssertTrue(reason [ "expired", reason)
    do $$$AssertTrue(fix [ "new token", fix)
    do ##class(MondayRush.WhatsAppTest).Explain(131009, "x", .reason, .fix)
    do $$$AssertTrue(reason [ "parameter", reason)
    do ##class(MondayRush.WhatsAppTest).Explain(132000, "Template parameter count mismatch", .reason, .fix)
    do $$$AssertTrue(reason [ "Template parameter count mismatch", "an unknown code shows Meta's own text")
    do $$$AssertTrue(reason [ "132000", reason)
}

Method TestStandInUrlSetting()
{
    do $$$AssertEquals(##class(MondayRush.WhatsAppChannel).StandInUrl(), "", "empty by default")
    do $$$AssertEquals(##class(MondayRush.WhatsAppChannel).StandInBase(), "http://localhost:8089/")
    do $$$AssertStatusOK(##class(MondayRush.WhatsAppChannel).Save({"standInUrl": "/standin"}))
    do $$$AssertEquals(##class(MondayRush.WhatsAppChannel).StandInUrl(), "/standin/", "a trailing slash is added")
    do $$$AssertEquals(##class(MondayRush.WhatsAppChannel).Status().standInUrl, "/standin/")
    do $$$AssertStatusOK(##class(MondayRush.WhatsAppChannel).Save({"standInUrl": "https://phone.example.org/standin/"}))
    for bad = "javascript:alert(1)", "//other.example.org/", "/a b", "/x;y", "/../up", "ftp://host/" {
        do $$$AssertStatusNotOK(##class(MondayRush.WhatsAppChannel).Save({"standInUrl": (bad)}), bad)
    }
    do $$$AssertEquals(##class(MondayRush.WhatsAppChannel).StandInUrl(), "https://phone.example.org/standin/", "a refused value changes nothing")
    do $$$AssertStatusOK(##class(MondayRush.WhatsAppChannel).Save({"standInUrl": ""}))
    do $$$AssertEquals(##class(MondayRush.WhatsAppChannel).StandInUrl(), "")
}

Method TestOffAndBadNumber()
{
    set result = ##class(MondayRush.WhatsAppTest).Run("4915112345678", 0, .status)
    do $$$AssertEquals(status, 200)
    do $$$AssertNotTrue(result.sent)
    do $$$AssertEquals(result.mode, "off")
    do $$$AssertTrue(result.reason [ "WhatsApp is off", result.reason)
    set result = ##class(MondayRush.WhatsAppTest).Run("0049151", 0, .status)
    do $$$AssertEquals(status, 400)
    do $$$AssertTrue(result.error [ "Remove the 00", result.error)
}

Method TestSendAgainstTheStandIn()
{
    do $$$AssertStatusOK(##class(MondayRush.WhatsAppChannel).Save({"mode": "mock"}))
    set sam = $get(^MondayRush("whatsapp", "sam"))
    set result = ##class(MondayRush.WhatsAppTest).Run("4915112345678", 0, .status)
    do $$$AssertTrue(result.sent, "sent: "_result.%ToJSON())
    do $$$AssertEquals(result.mode, "mock")
    do $$$AssertEquals(result.to, "...5678")
    do $$$AssertEquals(result.standInUrl, "http://localhost:8089/?number=4915112345678")
    do $$$AssertEquals($get(^MondayRush("whatsapp", "sam")), sam, "the number of Sam is not changed without remember")
    // remembered: the stored number changes (mock mode keeps showing its own fixed one)
    set result = ##class(MondayRush.WhatsAppTest).Run("4915112345679", 1, .status)
    do $$$AssertEquals($get(^MondayRush("whatsapp", "sam")), "4915112345679")
}

/// the stand-in refuses a number that starts with 999000 with the error code at its end
Method TestEachErrorThroughTheStandIn()
{
    do $$$AssertStatusOK(##class(MondayRush.WhatsAppChannel).Save({"mode": "mock"}))
    for code = 131030, 131047, 131026, 190, 131009, 132000 {
        set result = ##class(MondayRush.WhatsAppTest).Run("999000"_code, 0, .status)
        do $$$AssertNotTrue(result.sent, code)
        do $$$AssertEquals(status, 200)
        do ##class(MondayRush.WhatsAppTest).Explain(code, "", .reason, .fix)
        if code '= 132000 {
            do $$$AssertEquals(result.reason, reason, code)
            do $$$AssertEquals(result.fix, fix, code)
        } else {
            do $$$AssertTrue(result.reason [ "132000", result.reason)
        }
        do $$$AssertTrue(result.reason '[ "999000", "the answer does not repeat the number")
    }
}

}
