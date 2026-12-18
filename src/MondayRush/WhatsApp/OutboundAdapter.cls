/// Sends messages through the WhatsApp Business Cloud API (Graph API).
/// The credentials entry holds the phone number id as user name and the access token as password.
/// Server, port and base path are settings, so a stand-in can take the place of the real host.
Class MondayRush.WhatsApp.OutboundAdapter Extends Ens.OutboundAdapter
{

Property Server As %String [ InitialExpression = "graph.facebook.com" ];

Property Port As %Integer [ InitialExpression = 443 ];

Property UseHTTPS As %Boolean [ InitialExpression = 1 ];

/// an SSL configuration in %SYS, used when UseHTTPS is on
Property SSLConfig As %String;

/// put in front of the version, for a proxy or a mock under a path
Property BasePath As %String;

Property ApiVersion As %String [ InitialExpression = "v23.0" ];

Property CredentialsName As %String;

/// extra attempts after a connection failure, HTTP 429 or a 5xx answer
Property Retries As %Integer [ InitialExpression = 2 ];

Property RetryDelay As %Integer [ InitialExpression = 2 ];

Property TimeoutSeconds As %Integer [ InitialExpression = 20 ];

Parameter SETTINGS = "Server:Basic,Port:Basic,UseHTTPS:Basic,SSLConfig:Basic,BasePath:Basic,ApiVersion:Basic,CredentialsName:Basic:credentialsSelector,Retries:Connection,RetryDelay:Connection,TimeoutSeconds:Connection";

Parameter MAXTEXT = 4096;

// limits of interactive messages, as the API documents them
Parameter MAXBODY = 1024;

Parameter MAXHEADER = 60;

Parameter MAXFOOTER = 60;

Parameter MAXBUTTONS = 3;

Parameter MAXBUTTONTITLE = 20;

Parameter MAXBUTTONID = 256;

Parameter MAXROWS = 10;

Parameter MAXROWTITLE = 24;

Parameter MAXROWDESCRIPTION = 72;

Parameter MAXROWID = 200;

Parameter MAXSECTIONTITLE = 24;

Parameter MAXLISTLABEL = 20;

Method SendText(pTo As %String, pText As %String, Output pMessageId As %String) As %Status
{
    set pMessageId = ""
    if pText = "" return $$$ERROR($$$GeneralError, "WhatsApp: the text is empty")
    if $length(pText) > ..#MAXTEXT return $$$ERROR($$$GeneralError, "WhatsApp: text longer than "_..#MAXTEXT_" characters")
    set body = {"messaging_product": "whatsapp", "recipient_type": "individual", "type": "text", "text": {}}
    // set by name: a number-like value must stay a string
    do body.%Set("to", pTo, "string")
    do body.text.%Set("body", pText, "string")
    return ..Post(body, .pMessageId)
}

/// pParams: body values in order, may be empty. pButtonPayload: for a template with a quick reply
/// button, what comes back when it is tapped
Method SendTemplate(pTo As %String, pName As %String, pLanguage As %String = "en_US", pParams As %DynamicArray = "", Output pMessageId As %String, pButtonPayload As %String = "") As %Status
{
    set pMessageId = ""
    if pName = "" return $$$ERROR($$$GeneralError, "WhatsApp: the template needs a name")
    set body = {"messaging_product": "whatsapp", "type": "template", "template": {"language": {}}}
    do body.%Set("to", pTo, "string")
    do body.template.%Set("name", pName, "string")
    do body.template.language.%Set("code", pLanguage, "string")
    if $isobject(pParams) && (pParams.%Size() > 0) {
        set values = [], iterator = pParams.%GetIterator()
        while iterator.%GetNext(.key, .value) {
            set item = {"type": "text"}
            do item.%Set("text", value, "string")
            do values.%Push(item)
        }
        do body.template.%Set("components", [{"type": "body", "parameters": (values)}])
    }
    if pButtonPayload '= "" {
        if $length(pButtonPayload) > ..#MAXBUTTONID return $$$ERROR($$$GeneralError, "WhatsApp: the button payload is longer than "_..#MAXBUTTONID_" characters")
        if 'body.template.%IsDefined("components") do body.template.%Set("components", [])
        set button = {"type": "button", "sub_type": "quick_reply", "index": "0", "parameters": [{"type": "payload"}]}
        do button.parameters.%Get(0).%Set("payload", pButtonPayload, "string")
        do body.template.components.%Push(button)
    }
    return ..Post(body, .pMessageId)
}

/// up to three reply buttons under a text. pButtons: [{"id": "...", "title": "..."}]. Texts that are
/// too long are cut with dots. More buttons than allowed, or an id that is too long, are refused
Method SendButtons(pTo As %String, pHeader As %String = "", pBody As %String, pFooter As %String = "", pButtons As %DynamicArray, Output pMessageId As %String) As %Status
{
    set pMessageId = ""
    if pBody = "" return $$$ERROR($$$GeneralError, "WhatsApp: the text is empty")
    set count = $select($isobject(pButtons): pButtons.%Size(), 1: 0)
    if (count < 1) || (count > ..#MAXBUTTONS) return $$$ERROR($$$GeneralError, "WhatsApp: a message takes 1 to "_..#MAXBUTTONS_" reply buttons, not "_count)
    set buttons = [], iterator = pButtons.%GetIterator()
    while iterator.%GetNext(.key, .item) {
        if (item.id = "") || (item.title = "") return $$$ERROR($$$GeneralError, "WhatsApp: each button needs an id and a title")
        if $length(item.id) > ..#MAXBUTTONID return $$$ERROR($$$GeneralError, "WhatsApp: a button id is longer than "_..#MAXBUTTONID_" characters")
        if $data(seen(item.id)) return $$$ERROR($$$GeneralError, "WhatsApp: two buttons have the id "_item.id)
        set seen(item.id) = 1
        set reply = {}
        do reply.%Set("id", item.id, "string")
        do reply.%Set("title", ..Fit(item.title, ..#MAXBUTTONTITLE), "string")
        do buttons.%Push({"type": "reply", "reply": (reply)})
    }
    set interactive = {"type": "button"}
    do ..AddTexts(interactive, pHeader, pBody, pFooter)
    do interactive.%Set("action", {"buttons": (buttons)})
    set body = {"messaging_product": "whatsapp", "recipient_type": "individual", "type": "interactive"}
    do body.%Set("to", pTo, "string")
    do body.%Set("interactive", interactive)
    return ..Post(body, .pMessageId)
}

/// a list message. pSections: [{"title": "...", "rows": [{"id": "...", "title": "...", "description": "..."}]}],
/// at most ten rows in all. Texts that are too long are cut with dots, too many rows are refused
Method SendList(pTo As %String, pHeader As %String = "", pBody As %String, pFooter As %String = "", pButtonLabel As %String = "", pSections As %DynamicArray, Output pMessageId As %String) As %Status
{
    set pMessageId = ""
    if pBody = "" return $$$ERROR($$$GeneralError, "WhatsApp: the text is empty")
    set sections = [], total = 0, secs = $select($isobject(pSections): pSections.%GetIterator(), 1: "")
    while $isobject(secs) && secs.%GetNext(.i, .section) {
        set rows = [], list = $select($isobject(section.rows): section.rows.%GetIterator(), 1: "")
        while $isobject(list) && list.%GetNext(.j, .item) {
            if (item.id = "") || (item.title = "") return $$$ERROR($$$GeneralError, "WhatsApp: each row needs an id and a title")
            if $length(item.id) > ..#MAXROWID return $$$ERROR($$$GeneralError, "WhatsApp: a row id is longer than "_..#MAXROWID_" characters")
            if $data(seen(item.id)) return $$$ERROR($$$GeneralError, "WhatsApp: two rows have the id "_item.id)
            set seen(item.id) = 1, total = total + 1
            set row = {}
            do row.%Set("id", item.id, "string")
            do row.%Set("title", ..Fit(item.title, ..#MAXROWTITLE), "string")
            if item.description '= "" do row.%Set("description", ..Fit(item.description, ..#MAXROWDESCRIPTION), "string")
            do rows.%Push(row)
        }
        set entry = {}
        if section.title '= "" do entry.%Set("title", ..Fit(section.title, ..#MAXSECTIONTITLE), "string")
        do entry.%Set("rows", rows)
        do sections.%Push(entry)
    }
    if (total < 1) || (total > ..#MAXROWS) return $$$ERROR($$$GeneralError, "WhatsApp: a list takes 1 to "_..#MAXROWS_" rows, not "_total)
    set interactive = {"type": "list"}
    do ..AddTexts(interactive, pHeader, pBody, pFooter)
    set action = {}
    do action.%Set("button", ..Fit($select(pButtonLabel = "": "Choose", 1: pButtonLabel), ..#MAXLISTLABEL), "string")
    do action.%Set("sections", sections)
    do interactive.%Set("action", action)
    set body = {"messaging_product": "whatsapp", "recipient_type": "individual", "type": "interactive"}
    do body.%Set("to", pTo, "string")
    do body.%Set("interactive", interactive)
    return ..Post(body, .pMessageId)
}

/// header, body and footer in the order the API shows them
ClassMethod AddTexts(pInteractive As %DynamicObject, pHeader As %String, pBody As %String, pFooter As %String) [ Private ]
{
    if pHeader '= "" {
        set header = {"type": "text"}
        do header.%Set("text", ..Fit(pHeader, ..#MAXHEADER), "string")
        do pInteractive.%Set("header", header)
    }
    set body = {}
    do body.%Set("text", ..Fit(pBody, ..#MAXBODY), "string")
    do pInteractive.%Set("body", body)
    if pFooter '= "" {
        set footer = {}
        do footer.%Set("text", ..Fit(pFooter, ..#MAXFOOTER), "string")
        do pInteractive.%Set("footer", footer)
    }
}

/// pText cut to pMax characters, the last three of them dots, when it is longer
ClassMethod Fit(pText As %String, pMax As %Integer) As %String
{
    if $length(pText) <= pMax return pText
    return $extract(pText, 1, pMax - 3)_"..."
}

/// the outcome of the last call, for the setup check: time, accepted, HTTP code, error code, short text
Method Record(pOk As %Boolean, pCode As %Integer, pErrorCode As %String, pText As %String) [ Private ]
{
    set ^MondayRush.WhatsApp("last", "outbound") = $listbuild($translate($zdatetime($ztimestamp, 3), " ", "T")_"Z", pOk, pCode, pErrorCode, $extract(pText, 1, 120))
}

Method Post(pBody As %DynamicObject, Output pMessageId As %String) As %Status [ Private ]
{
    set credentials = ##class(Ens.Config.Credentials).%OpenId(..CredentialsName)
    if '$isobject(credentials) return $$$ERROR($$$GeneralError, "WhatsApp: no credentials named '"_..CredentialsName_"'")
    set phoneId = credentials.Username, token = credentials.Password
    if (phoneId = "") || (token = "") return $$$ERROR($$$GeneralError, "WhatsApp: credentials '"_..CredentialsName_"' need the phone number id and the token")

    set path = $zstrip(..BasePath, "<>", "/")
    set path = $select(path = "": "", 1: "/"_path)_"/"_..ApiVersion_"/"_phoneId_"/messages"
    set sc = $$$OK
    for attempt = 0:1:..Retries {
        if attempt > 0 hang ..RetryDelay
        set sc = ..Once(path, token, pBody, .pMessageId, .again)
        quit:($$$ISOK(sc)||'again)
    }
    return sc
}

/// one HTTP call. pAgain says whether another try could help
Method Once(pPath As %String, pToken As %String, pBody As %DynamicObject, Output pMessageId As %String, Output pAgain As %Boolean) As %Status [ Private ]
{
    set pAgain = 0, pMessageId = ""
    try {
        set request = ##class(%Net.HttpRequest).%New()
        set request.Server = ..Server, request.Port = ..Port, request.Timeout = ..TimeoutSeconds
        set request.Https = ..UseHTTPS
        if ..UseHTTPS set request.SSLConfiguration = ..SSLConfig
        // the token goes into this header and nowhere else, error texts below never include it
        do request.SetHeader("Authorization", "Bearer "_pToken)
        set request.ContentType = "application/json", request.ContentCharset = "utf-8"
        do request.EntityBody.Write($zconvert(pBody.%ToJSON(), "O", "UTF8"))
        set sc = request.Post(pPath)
        if $$$ISERR(sc) {
            set pAgain = 1
            do ..Record(0, 0, "", "no answer from "_..Server)
            return $$$ERROR($$$GeneralError, "WhatsApp: no answer from "_..Server_":"_..Port_" ("_$system.Status.GetOneErrorText(sc)_")")
        }
        set code = request.HttpResponse.StatusCode, text = ""
        set data = request.HttpResponse.Data
        if $isobject(data) {
            set text = $zconvert(data.Read(32000), "I", "UTF8")
        } else {
            set text = data
        }
        set reply = ""
        try { set reply = {}.%FromJSON(text) } catch { }
        if code = 200, $isobject(reply), $isobject(reply.messages) {
            set pMessageId = reply.messages.%Get(0).id
            do ..Record(1, code, "", "")
            return $$$OK
        }
        set pAgain = (code = 429) || (code >= 500)
        set detail = ""
        if $isobject(reply), $isobject(reply.error) set detail = ", "_reply.error.type_" "_reply.error.code_": "_reply.error.message
        do ..Record(0, code, $select($isobject(reply) && $isobject(reply.error): reply.error.code, 1: ""), $select($isobject(reply) && $isobject(reply.error): $replace(reply.error.message, pToken, "***"), 1: ""))
        return $$$ERROR($$$GeneralError, "WhatsApp: send failed with HTTP "_code_$replace(detail, pToken, "***"))
    } catch ex {
        return $$$ERROR($$$GeneralError, "WhatsApp: send failed ("_ex.Name_")")
    }
}

}
