/// Everything around the production that is not an item: the credentials entries with the fixed values
/// of the stand-in, the web application for the webhook, and starting the production. Run it in the
/// namespace that holds the classes. Nothing here is Monday Rush: it needs the WhatsApp classes only.
Class Sample.WhatsApp.Setup
{

/// the stand-in's fixed values, not secrets
Parameter ACCOUNT = "SampleWhatsApp";

Parameter HOOK = "SampleWhatsAppWebhook";

Parameter APP = "/sample-whatsapp";

Parameter ROLE = "SampleWhatsAppWebhook";

ClassMethod Run() As %Status
{
    // phone number id and access token of the stand-in
    set sc = ##class(Ens.Config.Credentials).SetCredential(..#ACCOUNT, "000000000000000", "mock-access-token", 1)
    // verify token and app secret of the stand-in
    if $$$ISOK(sc) set sc = ##class(Ens.Config.Credentials).SetCredential(..#HOOK, "mock-verify-token", "mock-app-secret", 1)
    if $$$ISOK(sc) set sc = ..WebApp()
    if $$$ISOK(sc) set sc = ##class(Ens.Director).StartProduction("Sample.WhatsApp.Production")
    return sc
}

/// the web application has no login, the caller proves itself with the verify token and the signature.
/// Its role gives it the database of this namespace, where the counts and seen ids are kept, and read
/// access to the database that holds credential passwords, where the app secret is
ClassMethod WebApp() As %Status
{
    set namespace = $namespace
    new $namespace
    set $namespace = "%SYS"
    // one entry for each database, with the better right when both globals are in the same one
    for pair = "^MondayRush.WhatsApp:RW", "^Ens.SecondaryData.Password:R" {
        set folder = $piece(##class(%SYS.Namespace).GetGlobalDest(namespace, $piece(pair, ":", 1)), "^", 2)
        set resource = ##class(SYS.Database).%OpenId(folder).ResourceName
        if ($get(right(resource)) '= "RW") set right(resource) = $piece(pair, ":", 2)
    }
    set resources = "", resource = ""
    for {
        set resource = $order(right(resource), 1, permission)
        quit:resource=""
        set resources = resources_$select(resources = "": "", 1: ",")_resource_":"_permission
    }
    set role = ..#ROLE
    if ##class(Security.Roles).Exists(role) {
        set change("Resources") = resources
        set sc = ##class(Security.Roles).Modify(role, .change)
    } else {
        set sc = ##class(Security.Roles).Create(role, "Used by the WhatsApp adapter sample", resources)
    }
    return:$$$ISERR(sc) sc
    // 64 = unauthenticated
    set app("NameSpace") = namespace, app("DispatchClass") = "MondayRush.WhatsApp.Webhook", app("AutheEnabled") = 64
    set app("Enabled") = 1, app("MatchRoles") = ":"_role
    if ##class(Security.Applications).Exists(..#APP) return ##class(Security.Applications).Modify(..#APP, .app)
    return ##class(Security.Applications).Create(..#APP, .app)
}

/// sends one text through the operation. Returns the id the API gave the message
ClassMethod Send(pTo As %String, pText As %String, Output pMessageId As %String) As %Status
{
    set request = ##class(MondayRush.WhatsApp.TextRequest).%New()
    set request.To = pTo, request.Text = pText
    set sc = ##class(Ens.Director).CreateBusinessService("Sample.WhatsApp.Sender", .service)
    return:$$$ISERR(sc) sc
    set sc = service.ProcessInput(request, .response)
    if $$$ISOK(sc) set pMessageId = response.MessageId
    return sc
}

/// stops the production and removes what Run made outside the namespace
ClassMethod Remove() As %Status
{
    do ##class(Ens.Director).StopProduction(10, 1)
    new $namespace
    set $namespace = "%SYS"
    if ##class(Security.Applications).Exists(..#APP) do ##class(Security.Applications).Delete(..#APP)
    if ##class(Security.Roles).Exists(..#ROLE) do ##class(Security.Roles).Delete(..#ROLE)
    return $$$OK
}

}
