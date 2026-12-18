/// Takes the webhook JSON of the WhatsApp Business Cloud API and sends one InboundMessage per
/// message to the target. It has no adapter: the webhook class calls it. Only numbers in
/// AllowedSenders get through, delivery and read callbacks are only counted.
Class MondayRush.WhatsApp.InboundService Extends Ens.BusinessService
{

Property TargetConfigName As %String(MAXLEN = 1000);

/// comma separated numbers as the API writes them, digits only. empty = nobody
Property AllowedSenders As %String(MAXLEN = 1000);

/// credentials entry with the verify token as user name and the app secret as password
Property WebhookCredentials As %String;

Parameter SETTINGS = "TargetConfigName:Basic:selector?context={Ens.ContextSearch/ProductionItems?targets=1&productionName=@productionId},AllowedSenders:Basic,WebhookCredentials:Basic:credentialsSelector";

/// pInput: the webhook body. pOutput: {"accepted":n, "ignored":n, "repeated":n, "statuses":n}
Method OnProcessInput(pInput As %RegisteredObject, Output pOutput As %RegisteredObject) As %Status
{
    set pOutput = {}
    // when the last call came, for the setup check
    set ^MondayRush.WhatsApp("last", "inbound") = $translate($zdatetime($ztimestamp, 3), " ", "T")_"Z"
    set messages = ..Parse(pInput, .statuses)
    set accepted = 0, ignored = 0, repeated = 0, sc = $$$OK
    set iterator = messages.%GetIterator()
    while iterator.%GetNext(.key, .item) {
        // the API delivers again when it gets no 200, so each id is handled once
        set seen = (item.id '= "") && $data(^MondayRush.WhatsApp("seen", ..%ConfigName, item.id))
        if '..IsAllowed(item.from, ..AllowedSenders) {
            set ignored = ignored + 1
            if 'seen {
                do ..Count("ignored")
                // only the end of the number goes into the log
                $$$LOGWARNING("Ignored a WhatsApp message from a number that is not allowed, ending "_$extract(item.from, $length(item.from) - 3, *))
            }
        } elseif seen {
            set repeated = repeated + 1
        } else {
            set message = ##class(MondayRush.WhatsApp.InboundMessage).%New()
            set message.From = item.from, message.MessageId = item.id, message.Type = item.type
            set message.Text = $extract(item.text, 1, 4096), message.SentAt = item.sentAt
            set message.PhoneNumberId = item.phoneNumberId
            set sc = ..SendRequestAsync(..TargetConfigName, message)
            quit:$$$ISERR(sc)
            set accepted = accepted + 1
            do ..Count("accepted")
        }
        if item.id '= "" set ^MondayRush.WhatsApp("seen", ..%ConfigName, item.id) = $horolog
    }
    if statuses > 0 do ..Count("statuses", statuses)
    do pOutput.%Set("accepted", accepted, "number")
    do pOutput.%Set("ignored", ignored, "number")
    do pOutput.%Set("repeated", repeated, "number")
    do pOutput.%Set("statuses", statuses, "number")
    return sc
}

Method Count(pKind As %String, pBy As %Integer = 1)
{
    do $increment(^MondayRush.WhatsApp("count", ..%ConfigName, pKind), pBy)
}

ClassMethod CountFor(pItem As %String, pKind As %String)
{
    do $increment(^MondayRush.WhatsApp("count", pItem, pKind))
}

ClassMethod Counted(pItem As %String, pKind As %String) As %Integer
{
    return $get(^MondayRush.WhatsApp("count", pItem, pKind), 0)
}

/// entry[].changes[].value.messages[] as flat objects. pStatuses counts value.statuses[]
ClassMethod Parse(pBody As %DynamicObject, Output pStatuses As %Integer) As %DynamicArray
{
    set found = [], pStatuses = 0
    set entries = ..Array(pBody, "entry").%GetIterator()
    while entries.%GetNext(.i, .entry) {
        set changes = ..Array(entry, "changes").%GetIterator()
        while changes.%GetNext(.j, .change) {
            continue:'..IsObject(change, "value")
            set value = change.value
            set pStatuses = pStatuses + ..Array(value, "statuses").%Size()
            set phoneId = ""
            if ..IsObject(value, "metadata") set phoneId = value.metadata."phone_number_id"
            set messages = ..Array(value, "messages").%GetIterator()
            while messages.%GetNext(.k, .message) {
                continue:'$isobject(message)
                set text = ..CommandText(message)
                set item = {}
                do item.%Set("from", message.from, "string")
                do item.%Set("id", message.id, "string")
                do item.%Set("type", message.type, "string")
                do item.%Set("text", text, "string")
                do item.%Set("sentAt", message.timestamp, "string")
                do item.%Set("phoneNumberId", phoneId, "string")
                do found.%Push(item)
            }
        }
    }
    return found
}

/// what the message says as a command: the text of a text message, the id of a tapped reply button
/// or list row, the payload of a tapped template button. The context member, which names the
/// message that was answered, is not looked at
ClassMethod CommandText(pMessage As %DynamicObject) As %String [ Private ]
{
    set type = pMessage.type
    if (type = "text") && ..IsObject(pMessage, "text") return pMessage.text.body
    if (type = "interactive") && ..IsObject(pMessage, "interactive") {
        set interactive = pMessage.interactive
        if (interactive.type = "button_reply") && ..IsObject(interactive, "button_reply") return interactive."button_reply".id
        if (interactive.type = "list_reply") && ..IsObject(interactive, "list_reply") return interactive."list_reply".id
    }
    if (type = "button") && ..IsObject(pMessage, "button") return pMessage.button.payload
    return ""
}

/// the member as an array, or an empty one when it is missing or something else
ClassMethod Array(pObject, pName As %String) As %DynamicArray [ Private ]
{
    if $isobject(pObject), pObject.%GetTypeOf(pName) = "array" return pObject.%Get(pName)
    return []
}

ClassMethod IsObject(pObject, pName As %String) As %Boolean [ Private ]
{
    return $isobject(pObject) && (pObject.%GetTypeOf(pName) = "object")
}

ClassMethod IsAllowed(pFrom As %String, pAllowed As %String) As %Boolean
{
    set number = $zstrip(pFrom, "*E'N")
    if number = "" return 0
    for i = 1:1:$length(pAllowed, ",") {
        if $zstrip($piece(pAllowed, ",", i), "*E'N") = number return 1
    }
    return 0
}

}
