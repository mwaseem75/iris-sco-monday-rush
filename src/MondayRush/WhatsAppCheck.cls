/// The setup check of the WhatsApp channel: what is in place for live mode and what is not, each with a
/// one-line hint. It reports whether things are set, never their values: no token, secret, verify token or
/// full number leaves this class.
Class MondayRush.WhatsAppCheck
{

ClassMethod Run() As %DynamicObject
{
    set channel = "MondayRush.WhatsAppChannel"
    set mode = ##class(MondayRush.WhatsAppChannel).Mode()
    set checks = [], ok = 0
    set account = ..Entry($parameter(channel, "LIVECREDENTIALS"), .idLooksWrong)
    set webhook = ..Entry($parameter(channel, "LIVEWEBHOOK"))

    do ..Add(checks, "Mode is live", mode = "live", 0, $select(mode = "mock": "Mock mode talks to the stand-in. Send {""mode"":""live""} to POST /whatsapp/settings when the checks below pass.", 1: "Send {""mode"":""live""} to POST /whatsapp/settings when the checks below pass."), "")
    do ..Add(checks, "Credentials entry "_$parameter(channel, "LIVECREDENTIALS")_" exists", account.exists, 1, "In the Management Portal, Interoperability, Configure, Credentials, add it. The user name is the phone number id and the password is the access token.", "")
    do ..Add(checks, "Phone number id is set", account.user, 1, "Put the phone number id of the API Setup page in the user name of that entry.", "")
    do ..Add(checks, "Access token is set", account.secret, 1, "Put the access token in the password of that entry. A temporary token lasts 24 hours.", "")
    do ..Add(checks, "Sam's number is set", ($get(^MondayRush("whatsapp", "sam")) '= ""), 1, "Send {""samNumber"":""<digits>""} to POST /whatsapp/settings: country code first, no plus sign.", "")
    do ..Add(checks, "Credentials entry "_$parameter(channel, "LIVEWEBHOOK")_" exists", webhook.exists, 1, "Add it the same way. The user name is the verify token and the password is the app secret.", "")
    do ..Add(checks, "Verify token is set", webhook.user, 1, "Put the verify token you gave Meta in the user name of that entry.", "")
    do ..Add(checks, "Webhook secret is set", webhook.secret, 1, "Put the app secret (App settings, Basic) in the password of that entry, or no signature can be checked.", "")

    // warnings, only when something looks wrong, so a clean setup shows the same ten checks as before
    if $extract($get(^MondayRush("whatsapp", "sam")), 1, 2) = "00" {
        do ..Add(checks, "Sam's number has no leading 00", 0, 1, "Remove the 00: digits only, country code first, no plus sign and no 00.", "")
    }
    if $extract(##class(MondayRush.WhatsAppChannel).DeputyNumber(), 1, 2) = "00" {
        do ..Add(checks, "The deputy's number has no leading 00", 0, 1, "Remove the 00: digits only, country code first, no plus sign and no 00.", "")
    }
    if idLooksWrong {
        do ..Add(checks, "The phone number id looks like an id", 0, 1, "That looks like a phone number, not the phone number id. Use the long id shown on the API Setup page.", "")
    }

    set inbound = $get(^MondayRush.WhatsApp("last", "inbound"))
    do ..Add(checks, "A webhook call has arrived", inbound '= "", 0, "Meta calls the webhook only after the callback URL is verified and the field messages is subscribed. Send a message to the number and look again.", $select(inbound = "": "none yet", 1: "last at "_inbound))

    set last = $get(^MondayRush.WhatsApp("last", "outbound"))
    if last = "" {
        do ..Add(checks, "The last message went out", 1, 0, "", "nothing sent yet")
    } else {
        set sent = $listget(last, 2)
        do ..Add(checks, "The last message went out", sent, 0, "Read the answer from Meta in the detail, then see the troubleshooting table in docs/WHATSAPP_SETUP.md.",
            "at "_$listget(last, 1)_": "_$select(sent: "accepted", 1: "HTTP "_$listget(last, 3)_$select($listget(last, 4) = "": "", 1: ", code "_$listget(last, 4))_", "_..Plain($listget(last, 5))))
    }

    set iterator = checks.%GetIterator()
    while iterator.%GetNext(.key, .item) {
        if item.ok set ok = ok + 1
    }
    set result = {"mode": (mode), "checks": (checks)}
    do result.%Set("modeNote", $case(mode, "mock": "Mock mode: messages go to the stand-in on port 8089, with fixed stand-in credentials. The checks marked liveOnly matter only for live mode.", "live": "Live mode: messages go to the WhatsApp Business Cloud API. All the checks apply.", : "The channel is off. Mock mode sends to the stand-in, live mode to the WhatsApp Business Cloud API. The checks marked liveOnly matter only for live mode."), "string")
    do result.%Set("summary", ok_" of "_checks.%Size()_" checks ok", "string")
    return result
}

/// what is known about a credentials entry: whether it exists and has a user name and a password.
/// The values themselves are not kept
ClassMethod Entry(pName As %String, ByRef pUserLooksWrong As %Boolean) As %DynamicObject [ Private ]
{
    set pUserLooksWrong = 0
    set entry = {"exists": false, "user": false, "secret": false}
    set credentials = ##class(Ens.Config.Credentials).%OpenId(pName)
    if '$isobject(credentials) return entry
    do entry.%Set("exists", 1, "boolean")
    do entry.%Set("user", (credentials.Username '= ""), "boolean")
    // a phone number id is a long number of 13 or more digits that does not start with 00
    set pUserLooksWrong = (credentials.Username '= "") && ($extract(credentials.Username, 1, 2) = "00" || ($length(credentials.Username) < 13 && (credentials.Username ?1.N)))
    do entry.%Set("secret", (credentials.Password '= ""), "boolean")
    return entry
}

ClassMethod Add(pChecks As %DynamicArray, pName As %String, pOk As %Boolean, pLiveOnly As %Boolean, pFix As %String, pDetail As %String)
{
    set item = {"name": (pName)}
    do item.%Set("ok", +pOk, "boolean")
    do item.%Set("liveOnly", +pLiveOnly, "boolean")
    do item.%Set("fix", $select(pOk: "", 1: pFix), "string")
    if pDetail '= "" do item.%Set("detail", pDetail, "string")
    do pChecks.%Push(item)
}

/// the text of an error answer without any long number in it, which could be a phone number
ClassMethod Plain(pText As %String) As %String
{
    set matcher = ##class(%Regex.Matcher).%New("\d{7,}", $extract(pText, 1, 200))
    return matcher.ReplaceAll("...")
}

}
