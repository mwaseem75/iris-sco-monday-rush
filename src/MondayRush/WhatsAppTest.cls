/// "Send me a test message": the checks on the number, the sending, and the plain words for what Meta answers
Class MondayRush.WhatsAppTest Extends %RegisteredObject
{

Parameter TEXT = "Test message from Monday Rush. If you can read this, the WhatsApp channel works.";

/// the number as typed, checked. pProblem says how to fix it. pNumber is the digits
ClassMethod CheckNumber(pTyped As %String, Output pNumber As %String, Output pProblem As %String) As %Boolean
{
    set pNumber = "", pProblem = ""
    set typed = $zstrip($get(pTyped), "<>W")
    if typed = "" {
        set pProblem = "Enter your number: digits only, country code first, no + and no 00."
    } elseif $extract(typed) = "+" {
        set pProblem = "Remove the + at the start. Write digits only, country code first, for example 4915112345678."
    } elseif $extract(typed, 1, 2) = "00" {
        set pProblem = "Remove the 00 at the start. Write the country code first, for example 4915112345678."
    } elseif $translate(typed, "0123456789") '= "" {
        set pProblem = "Use digits only. Remove spaces, dashes and brackets."
    } elseif ($length(typed) < 8) || ($length(typed) > 15) {
        set pProblem = "A number has 8 to 15 digits, country code first. This one has "_$length(typed)_"."
    }
    if pProblem '= "" return 0
    set pNumber = typed
    return 1
}

/// the last four digits, for answers and logs
ClassMethod Mask(pNumber As %String) As %String
{
    return "..."_$extract(pNumber, $length(pNumber) - 3, *)
}

/// the plain sentences for a Meta error code: pReason says what happened, pFix what to do
ClassMethod Explain(pCode As %String, pMessage As %String, Output pReason As %String, Output pFix As %String)
{
    if pCode = 131030 {
        set pReason = "Meta refused the number: it is not on the list of recipients of the test number."
        set pFix = "Add this number as a recipient on Meta's API Setup page and confirm it with the code Meta sends to the phone, then try again."
    } elseif (pCode = 131047) || (pCode = 131026) {
        set pReason = $select(pCode = 131047: "The last message from this number to yours is more than 24 hours old, so Meta only takes a template.",
            1: "Meta could not deliver the message. Often the number has no WhatsApp, or the 24 hour window is closed.")
        set pFix = "Set an approved template in the settings, or write to the business number from the phone first, then try again."
    } elseif pCode = 190 {
        set pReason = "The access token has expired or is not valid."
        set pFix = "Generate a new token on Meta's API Setup page and save it in the credentials entry (see docs/WHATSAPP_SETUP.md)."
    } elseif pCode = 131009 {
        set pReason = "Meta says a parameter is not valid."
        set pFix = "Check the number (digits only, country code first) and the template name and language in the settings."
    } elseif pCode '= "" {
        set pReason = "Meta answered with code "_pCode_": "_pMessage
        set pFix = "Look the code up in Meta's list of Cloud API error codes."
    } else {
        set pReason = $select(pMessage '= "": pMessage, 1: "The message was not sent.")
        set pFix = "Check that the stand-in or the network is reachable, then try again."
    }
}

/// does the work for the route. Returns the answer as an object and the HTTP status in pStatus
ClassMethod Run(pTyped As %String, pRemember As %Boolean = 0, Output pStatus As %Integer) As %DynamicObject
{
    set pStatus = 200
    if '..CheckNumber(pTyped, .number, .problem) {
        set pStatus = 400
        return {"error": (problem)}
    }
    set mode = ##class(MondayRush.WhatsAppChannel).Mode()
    if mode = "off" {
        return {"sent": false, "mode": "off", "reason": "WhatsApp is off, switch to mock or live.", "fix": "Choose mock or live in the Channel box and try again."}
    }
    if pRemember {
        set sc = ##class(MondayRush.WhatsAppChannel).Save({"samNumber": (number)})
        if $$$ISERR(sc) {
            set pStatus = 400
            return {"error": ($system.Status.GetOneErrorText(sc))}
        }
    }
    kill ^MondayRush.WhatsApp("last", "outbound")
    set request = ##class(MondayRush.WhatsAppTestRequest).%New()
    set request.Number = number
    set sc = ##class(Ens.Director).CreateBusinessService(##class(MondayRush.WhatsAppChannel).#GATE, .gate)
    if $$$ISOK(sc) set sc = gate.ProcessInput(request)
    if $$$ISOK(sc) {
        set result = {"sent": true, "mode": (mode), "to": (..Mask(number))}
        if mode = "mock" do result.%Set("standInUrl", ##class(MondayRush.WhatsAppChannel).StandInBase()_"?number="_number, "string")
        return result
    }
    // what Meta said, kept by the adapter: error code and message of the last call
    set last = $get(^MondayRush.WhatsApp("last", "outbound"))
    set code = $select(last '= "": $listget(last, 4), 1: ""), message = $select(last '= "": $listget(last, 5), 1: "")
    if message = "" set message = $system.Status.GetOneErrorText(sc)
    do ..Explain(code, message, .reason, .fix)
    // Meta sometimes repeats the number in its text
    set reason = $replace(reason, number, ..Mask(number))
    return {"sent": false, "mode": (mode), "reason": (reason), "fix": (fix)}
}

}
