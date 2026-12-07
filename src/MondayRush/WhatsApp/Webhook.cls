/// REST dispatch class for the webhook. It needs its own web application without a login,
/// because the caller proves itself with the verify token (GET) and the signature (POST).
/// Subclass and change SERVICE if the business service item has another name.
Class MondayRush.WhatsApp.Webhook Extends %CSP.REST
{

Parameter SERVICE = "MondayRush.WhatsApp.InboundService";

// the signature is over the bytes as sent
Parameter CONVERTINPUTSTREAM = 0;

Parameter MAXBODY = 1000000;

XData UrlMap [ XMLNamespace = "http://www.intersystems.com/urlmap" ]
{
<Routes>
  <Route Url="/webhook" Method="GET" Call="Verify"/>
  <Route Url="/webhook" Method="POST" Call="Receive"/>
</Routes>
}

/// the subscription handshake: echo hub.challenge when the verify token is ours
ClassMethod Verify() As %Status
{
    try {
        set sc = ##class(Ens.Director).CreateBusinessService(..#SERVICE, .service)
        $$$ThrowOnError(sc)
        set expected = ..Secret(service.WebhookCredentials, "Username")
        if (expected = "") || ($get(%request.Data("hub.mode", 1)) '= "subscribe") || ($get(%request.Data("hub.verify_token", 1)) '= expected) {
            do ..Reply(403, "forbidden")
        } else {
            do ..Reply(200, $get(%request.Data("hub.challenge", 1)))
        }
    } catch ex {
        do ex.Log()
        do ..Reply(503, "unavailable")
    }
    return $$$OK
}

ClassMethod Receive() As %Status
{
    try {
        set raw = "", content = %request.Content
        if $isobject(content) {
            if content.Size > ..#MAXBODY {
                do ..Reply(413, "too large")
                return $$$OK
            }
            do content.Rewind()
            set raw = content.Read(..#MAXBODY)
        }
        set sc = ##class(Ens.Director).CreateBusinessService(..#SERVICE, .service)
        $$$ThrowOnError(sc)
        if '..SignatureOk(raw, $get(%request.CgiEnvs("HTTP_X_HUB_SIGNATURE_256")), ..Secret(service.WebhookCredentials, "Password")) {
            do ##class(MondayRush.WhatsApp.InboundService).CountFor(..#SERVICE, "badSignature")
            do ..Reply(403, "forbidden")
            return $$$OK
        }
        set body = {}.%FromJSON($zconvert(raw, "I", "UTF8"))
        $$$ThrowOnError(service.ProcessInput(body, .result))
        // strangers get a 200 as well: anything else makes the API send the same call again
        do ..Reply(200, result.%ToJSON())
    } catch ex {
        do ex.Log()
        // not a 200, so the sender tries again later
        do ..Reply(503, "unavailable")
    }
    return $$$OK
}

ClassMethod Signature(pRaw As %String, pSecret As %String) As %String
{
    set hash = $system.Encryption.HMACSHA(256, pRaw, $zconvert(pSecret, "O", "UTF8"))
    set hex = ""
    for i = 1:1:$length(hash) set hex = hex_$translate($justify($zhex($ascii(hash, i)), 2), " ", "0")
    return "sha256="_$zconvert(hex, "L")
}

ClassMethod SignatureOk(pRaw As %String, pHeader As %String, pSecret As %String) As %Boolean
{
    // no secret configured means nothing can be trusted
    if (pSecret = "") || (pHeader = "") return 0
    return $zconvert(pHeader, "L") = ..Signature(pRaw, pSecret)
}

ClassMethod Secret(pName As %String, pField As %String) As %String [ Private ]
{
    if pName = "" return ""
    set credentials = ##class(Ens.Config.Credentials).%OpenId(pName)
    if '$isobject(credentials) return ""
    return $property(credentials, pField)
}

ClassMethod Reply(pCode As %Integer, pText As %String) [ Private ]
{
    set %response.Status = pCode_" "_$case(pCode, 200: "OK", 403: "Forbidden", 413: "Payload Too Large", : "Service Unavailable")
    set %response.ContentType = "text/plain"
    set %response.CharSet = "utf-8"
    write pText
}

}
