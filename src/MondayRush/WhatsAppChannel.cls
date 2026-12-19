/// Monday Rush's side of the WhatsApp channel: the settings in ^MondayRush("whatsapp"),
/// the production items that follow from them, and the short log shown on the page.
Class MondayRush.WhatsAppChannel
{

Parameter OPERATION = "MondayRush.WhatsApp.Operation";

Parameter INBOUND = "MondayRush.WhatsApp.InboundService";

Parameter PROCESS = "MondayRush.WhatsAppCommands";

Parameter GATE = "MondayRush.WhatsAppGate";

// stand-ins for the whatsapp-mock service of docker-compose.yml. none of them is a secret,
// and the number is not a real one
Parameter MOCKSAM = "000000000001";

Parameter MOCKPHONEID = "000000000000000";

Parameter MOCKTOKEN = "mock-access-token";

Parameter MOCKVERIFY = "mock-verify-token";

Parameter MOCKSECRET = "mock-app-secret";

Parameter MOCKSERVER = "whatsapp-mock";

Parameter MOCKPORT = 8080;

// live mode reads these two entries. nobody creates them but the person who owns the account
Parameter LIVECREDENTIALS = "MondayRushWhatsApp";

Parameter LIVEWEBHOOK = "MondayRushWhatsAppWebhook";

Parameter MOCKCREDENTIALS = "MondayRushWhatsAppMock";

Parameter MOCKWEBHOOK = "MondayRushWhatsAppMockWebhook";

Parameter KEPT = 50;

Parameter REMINDERMINUTES = 30;

Parameter ESCALATEMINUTES = 60;

// the settings of the decision process, besides the ones Save knows from the start
/// the stand-in on the address a browser reaches it by, when that is not this page's host on port 8089
Parameter STANDINKEY = "standInUrl";

Parameter DECISIONKEYS = "decisionRequests,reminderMinutes,escalateMinutes,reminderSeconds,escalateSeconds,deputyNumber";

ClassMethod Mode() As %String
{
    return $get(^MondayRush("whatsapp", "mode"), "off")
}

ClassMethod SamNumber() As %String
{
    if ..Mode() = "mock" return ..#MOCKSAM
    return $get(^MondayRush("whatsapp", "sam"))
}

ClassMethod Template() As %String
{
    return $get(^MondayRush("whatsapp", "template"))
}

/// the label of the quick reply button the pushed template carries. empty = the template has none
ClassMethod TemplateButton() As %String
{
    return $get(^MondayRush("whatsapp", "templateButton"))
}

/// 1 when a new severity 1 action starts the decision process instead of the one-line alert
ClassMethod DecisionRequests() As %Boolean
{
    return +$get(^MondayRush("whatsapp", "decisionRequests"), 0)
}

ClassMethod ReminderMinutes() As %Integer
{
    return $get(^MondayRush("whatsapp", "reminderMinutes"), ..#REMINDERMINUTES)
}

ClassMethod EscalateMinutes() As %Integer
{
    return $get(^MondayRush("whatsapp", "escalateMinutes"), ..#ESCALATEMINUTES)
}

/// for tests: when set, these replace the minutes. 0 = not set
ClassMethod ReminderSeconds() As %Integer
{
    return +$get(^MondayRush("whatsapp", "reminderSeconds"), 0)
}

ClassMethod EscalateSeconds() As %Integer
{
    return +$get(^MondayRush("whatsapp", "escalateSeconds"), 0)
}

/// the public base address of the stand-in: an address or a path such as /standin/. Empty = this page's host, port 8089
ClassMethod StandInUrl() As %String
{
    set url = $get(^MondayRush("whatsapp", ..#STANDINKEY))
    if (url '= "") && ($extract(url, *) '= "/") && (url '[ "?") set url = url_"/"
    return url
}

/// where the stand-in is on this machine, for answers that have no page host to go by
ClassMethod StandInBase() As %String
{
    set url = ..StandInUrl()
    return $select(url '= "": url, 1: "http://localhost:8089/")
}

/// an address or a path of this host, with characters that cannot break out of a header or a link
ClassMethod CheckStandInUrl(pUrl As %String) As %Status
{
    if pUrl = "" return $$$OK
    if ($length(pUrl) > 200) || ($translate(pUrl, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._~:/?#@!$&()*+=%-[]") '= "") || (pUrl [ "..") {
        return $$$ERROR($$$GeneralError, "standInUrl has letters, digits and . _ ~ : / ? # @ ! $ & ( ) * + = % - only, at most 200 characters")
    }
    if ($extract(pUrl, 1) = "/") && ($extract(pUrl, 2) '= "/") return $$$OK
    if ($extract(pUrl, 1, 8) = "https://") || ($extract(pUrl, 1, 7) = "http://") return $$$OK
    return $$$ERROR($$$GeneralError, "standInUrl is a path of this host such as /standin/, or an address that starts with http:// or https://, or empty")
}

ClassMethod DeputyNumber() As %String
{
    return $get(^MondayRush("whatsapp", "deputyNumber"))
}

ClassMethod BriefingTime() As %String
{
    return $get(^MondayRush("whatsapp", "briefingTime"))
}

/// any of mode, samNumber, template, templateButton, briefingTime. all are checked before one is saved
ClassMethod Save(pSettings As %DynamicObject) As %Status
{
    set known = 0
    for key = "mode", "samNumber", "template", "templateButton", "briefingTime", ..#STANDINKEY {
        if pSettings.%IsDefined(key) set known = 1
    }
    for i = 1:1:$length(..#DECISIONKEYS, ",") {
        if pSettings.%IsDefined($piece(..#DECISIONKEYS, ",", i)) set known = 1
    }
    if 'known return $$$ERROR($$$GeneralError, "send mode, samNumber, template, templateButton, briefingTime, standInUrl or a decision request setting")
    set sc = ..CheckDecisionSettings(pSettings, .decision)
    return:$$$ISERR(sc) sc
    set standIn = $select(pSettings.%IsDefined(..#STANDINKEY): pSettings.%Get(..#STANDINKEY), 1: $get(^MondayRush("whatsapp", ..#STANDINKEY)))
    set sc = ..CheckStandInUrl(standIn)
    return:$$$ISERR(sc) sc
    set mode = $select(pSettings.%IsDefined("mode"): pSettings.mode, 1: ..Mode())
    set sam = $select(pSettings.%IsDefined("samNumber"): pSettings.samNumber, 1: $get(^MondayRush("whatsapp", "sam")))
    set template = $select(pSettings.%IsDefined("template"): pSettings.template, 1: ..Template())
    set button = $select(pSettings.%IsDefined("templateButton"): pSettings.templateButton, 1: ..TemplateButton())
    set time = $select(pSettings.%IsDefined("briefingTime"): pSettings.briefingTime, 1: ..BriefingTime())
    if (mode '= "off") && (mode '= "mock") && (mode '= "live") return $$$ERROR($$$GeneralError, "mode must be off, mock or live")
    if (sam '= "") && '(sam ? 6.15N) return $$$ERROR($$$GeneralError, "samNumber is 6 to 15 digits, country code first, without a plus sign")
    if ($length(template) > 100) || ($translate(template, "abcdefghijklmnopqrstuvwxyz0123456789_") '= "") return $$$ERROR($$$GeneralError, "template names use a-z, 0-9 and _")
    if $length(button) > 25 return $$$ERROR($$$GeneralError, "templateButton is the text of the template's button, at most 25 characters")
    if (time '= "") && '((time ? 2N1":"2N) && ($piece(time, ":", 1) < 24) && ($piece(time, ":", 2) < 60)) return $$$ERROR($$$GeneralError, "briefingTime is HH:MM in UTC, or empty")
    if mode = "live" {
        if sam = "" return $$$ERROR($$$GeneralError, "live mode needs samNumber")
        for name = ..#LIVECREDENTIALS, ..#LIVEWEBHOOK {
            if '##class(Ens.Config.Credentials).%ExistsId(name) return $$$ERROR($$$GeneralError, "live mode needs the credentials entry "_name)
        }
    }
    // another mode means another phone: old numbers and "already sent" marks do not apply
    if mode '= ..Mode() kill ^MondayRush("whatsapp", "sent", "live"), ^MondayRush("whatsapp", "list")
    set ^MondayRush("whatsapp", "mode") = mode, ^MondayRush("whatsapp", "sam") = sam
    set ^MondayRush("whatsapp", "template") = template, ^MondayRush("whatsapp", "briefingTime") = time
    set ^MondayRush("whatsapp", "templateButton") = button
    if standIn = "" { kill ^MondayRush("whatsapp", ..#STANDINKEY) } else { set ^MondayRush("whatsapp", ..#STANDINKEY) = standIn }
    set key = ""
    for {
        set key = $order(decision(key), 1, value)
        quit:key=""
        // an empty value or 0 for the seconds puts the setting back to its default
        if value = "" { kill ^MondayRush("whatsapp", key) } else { set ^MondayRush("whatsapp", key) = value }
    }
    set sc = ..ApplyProduction()
    return:$$$ISERR(sc) sc
    return ##class(MondayRush.BriefingTask).Schedule(time)
}

/// the decision process settings that came with a save, checked: decision(name) = the value to keep
ClassMethod CheckDecisionSettings(pSettings As %DynamicObject, Output pValues) As %Status [ Private ]
{
    kill pValues
    for i = 1:1:$length(..#DECISIONKEYS, ",") {
        set key = $piece(..#DECISIONKEYS, ",", i)
        continue:'pSettings.%IsDefined(key)
        set value = pSettings.%Get(key)
        if key = "decisionRequests" {
            if '((value = 1) || (value = 0) || (value = "true") || (value = "false")) return $$$ERROR($$$GeneralError, "decisionRequests is true or false")
            set value = $select((value = 1) || (value = "true"): 1, 1: 0)
        } elseif key = "deputyNumber" {
            if (value '= "") && '(value ? 6.15N) return $$$ERROR($$$GeneralError, "deputyNumber is 6 to 15 digits, country code first, without a plus sign, or empty")
        } elseif (key [ "Minutes") {
            if '((value ? 1.4N) && (value >= 1) && (value <= 1440)) return $$$ERROR($$$GeneralError, key_" is a whole number of minutes from 1 to 1440")
        } else {
            if (value '= "") && (value '= 0) && '((value ? 1.5N) && (value >= 1) && (value <= 86400)) return $$$ERROR($$$GeneralError, key_" is a whole number of seconds from 1 to 86400, or empty")
            if value = 0 set value = ""
        }
        set pValues(key) = value
    }
    return $$$OK
}

/// writes the mode into the item settings, which is where the portal shows them too
// host:port of the stand-in. ^MondayRush("whatsapp", "mockAddress") overrides it, for the
// one-container setup where the stand-in runs inside the same container
ClassMethod MockAddress() As %String
{
    return $get(^MondayRush("whatsapp", "mockAddress"), ..#MOCKSERVER_":"_..#MOCKPORT)
}

ClassMethod ApplyProduction() As %Status
{
    set mode = ..Mode(), mock = (mode = "mock")
    set wanted(..#OPERATION, "Adapter", "Server") = $select(mock: $piece(..MockAddress(), ":", 1), 1: "graph.facebook.com")
    set wanted(..#OPERATION, "Adapter", "Port") = $select(mock: +$piece(..MockAddress(), ":", 2), 1: 443)
    set wanted(..#OPERATION, "Adapter", "UseHTTPS") = $select(mock: 0, 1: 1)
    set wanted(..#OPERATION, "Adapter", "SSLConfig") = ##class(MondayRush.Weather).#SSLCONFIG
    set wanted(..#OPERATION, "Adapter", "CredentialsName") = $select(mock: ..#MOCKCREDENTIALS, 1: ..#LIVECREDENTIALS)
    set wanted(..#INBOUND, "Host", "TargetConfigName") = ..#PROCESS
    // off: nobody is allowed and there is no secret to check against
    // the deputy may answer a request that was sent to them too
    set wanted(..#INBOUND, "Host", "AllowedSenders") = $select(mode = "off": "", ..DeputyNumber() '= "": ..SamNumber()_","_..DeputyNumber(), 1: ..SamNumber())
    set wanted(..#INBOUND, "Host", "WebhookCredentials") = $select(mode = "mock": ..#MOCKWEBHOOK, mode = "live": ..#LIVEWEBHOOK, 1: "")

    set production = ##class(Ens.Config.Production).%OpenId(##class(MondayRush.Setup).#PRODUCTION, , .sc)
    return:$$$ISERR(sc) sc
    set changed = 0, found = 0
    for i = 1:1:production.Items.Count() {
        set item = production.Items.GetAt(i), name = item.Name
        continue:('$data(wanted(name)))
        set found = found + 1
        set target = ""
        for {
            set target = $order(wanted(name, target))
            quit:target=""
            set key = ""
            for {
                set key = $order(wanted(name, target, key), 1, value)
                quit:key=""
                if ..Put(item, target, key, value) set changed = 1
            }
        }
    }
    if found < 2 return $$$ERROR($$$GeneralError, "The WhatsApp items are not in the production. Run the install script.")
    if 'changed return $$$OK
    set sc = production.%Save()
    return:$$$ISERR(sc) sc
    set sc = production.SaveToClass()
    return:$$$ISERR(sc) sc
    return ##class(Ens.Director).UpdateProduction()
}

/// 1 when the setting had to change
ClassMethod Put(pItem As Ens.Config.Item, pTarget As %String, pName As %String, pValue As %String) As %Boolean [ Private ]
{
    for i = 1:1:pItem.Settings.Count() {
        set setting = pItem.Settings.GetAt(i)
        continue:((setting.Target'=pTarget)||(setting.Name'=pName))
        return:setting.Value=pValue 0
        set setting.Value = pValue
        return 1
    }
    set setting = ##class(Ens.Config.Setting).%New()
    set setting.Target = pTarget, setting.Name = pName, setting.Value = pValue
    do pItem.Settings.Insert(setting)
    return 1
}

/// send something Sam did not ask for. pActionIds = the numbered lines of the text
ClassMethod Deliver(pKind As %String, pText As %String, pActionIds As %DynamicArray = "", pTag As %Integer = "") As %Status
{
    if ..Mode() = "off" return $$$ERROR($$$GeneralError, "The WhatsApp channel is off")
    if ..SamNumber() = "" return $$$ERROR($$$GeneralError, "Sam's WhatsApp number is not set")
    set request = ##class(MondayRush.WhatsAppOutbound).%New()
    set request.Kind = pKind, request.Text = $extract(pText, 1, 8000), request.ListTag = pTag
    if $isobject(pActionIds) {
        set iterator = pActionIds.%GetIterator()
        while iterator.%GetNext(.key, .id) {
            do request.ActionIds.Insert(id)
        }
    }
    set sc = ##class(Ens.Director).CreateBusinessService(..#GATE, .gate)
    return:$$$ISERR(sc) sc
    return gate.ProcessInput(request)
}

ClassMethod SendBriefing() As %Status
{
    if ..Mode() = "off" return $$$ERROR($$$GeneralError, "The WhatsApp channel is off")
    if ..Template() = "" {
        set text = ##class(MondayRush.WhatsAppChat).Briefing(.list, .tag)
    } else {
        set text = ##class(MondayRush.WhatsAppChat).ShortBriefing(.list, .tag)
    }
    return ..Deliver("briefing", text, list, tag)
}

ClassMethod Log(pDirection As %String, pText As %String, pState As %String)
{
    set n = $increment(^MondayRush("whatsapp", "log"))
    set ^MondayRush("whatsapp", "log", n) = $listbuild($translate($zdatetime($ztimestamp, 3), " ", "T")_"Z", pDirection, $extract(pState, 1, 300), $extract(pText, 1, 600))
    kill ^MondayRush("whatsapp", "log", n - ..#KEPT)
}

/// what GET /whatsapp/status answers. the number is masked
ClassMethod Status() As %DynamicObject
{
    set number = ..SamNumber()
    set result = {"mode": (..Mode()), "template": (..Template()), "templateButton": (..TemplateButton()), "briefingTime": (..BriefingTime())}
    do result.%Set("standInUrl", ..StandInUrl(), "string")
    do result.%Set("samNumber", $select(number = "": "", 1: "..."_$extract(number, $length(number) - 3, *)), "string")
    set deputy = ..DeputyNumber()
    do result.%Set("decisionRequests", ..DecisionRequests(), "boolean")
    do result.%Set("reminderMinutes", ..ReminderMinutes(), "number")
    do result.%Set("escalateMinutes", ..EscalateMinutes(), "number")
    do result.%Set("reminderSeconds", ..ReminderSeconds(), "number")
    do result.%Set("escalateSeconds", ..EscalateSeconds(), "number")
    do result.%Set("deputyNumber", $select(deputy = "": "", 1: "..."_$extract(deputy, $length(deputy) - 3, *)), "string")
    set messages = [], n = ""
    for {
        set n = $order(^MondayRush("whatsapp", "log", n), -1, entry)
        quit:((n="")||(messages.%Size()>=5))
        set item = {"at": ($list(entry, 1)), "direction": ($list(entry, 2)), "state": ($list(entry, 3))}
        do item.%Set("text", $list(entry, 4), "string")
        do messages.%Push(item)
    }
    do result.%Set("messages", messages)
    set counts = {}
    for kind = "accepted", "ignored", "repeated", "statuses", "badSignature" {
        do counts.%Set(kind, ##class(MondayRush.WhatsApp.InboundService).Counted(..#INBOUND, kind), "number")
    }
    do result.%Set("received", counts)
    return result
}

/// back to a fresh install, for the demo reset
ClassMethod Reset() As %Status
{
    // the list counter keeps going, or an old tag in the chat could match a new list
    set tag = $get(^MondayRush("whatsapp", "tag"))
    kill ^MondayRush("whatsapp"), ^MondayRush.WhatsApp
    if tag '= "" set ^MondayRush("whatsapp", "tag") = tag
    set sc = ..ApplyProduction()
    return:$$$ISERR(sc) sc
    return ##class(MondayRush.BriefingTask).Schedule("")
}

}
