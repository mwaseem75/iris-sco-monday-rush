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

/// pParams: body values in order, may be empty
Method SendTemplate(pTo As %String, pName As %String, pLanguage As %String = "en_US", pParams As %DynamicArray = "", Output pMessageId As %String) As %Status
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
    return ..Post(body, .pMessageId)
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
            return $$$OK
        }
        set pAgain = (code = 429) || (code >= 500)
        set detail = ""
        if $isobject(reply), $isobject(reply.error) set detail = ", "_reply.error.type_" "_reply.error.code_": "_reply.error.message
        return $$$ERROR($$$GeneralError, "WhatsApp: send failed with HTTP "_code_$replace(detail, pToken, "***"))
    } catch ex {
        return $$$ERROR($$$GeneralError, "WhatsApp: send failed ("_ex.Name_")")
    }
}

}
