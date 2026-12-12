/// Keeps the two slow results of the plan, the readiness report and the action list, so asking
/// again for the same plan costs a lookup instead of a second run.
/// The key is a hash of the whole planning model (every row the plan reads, the holds, the
/// settings) plus the time the planning classes were last changed. A change to any of them
/// is a different key, so an answer can never be served for data it was not worked out from.
Class MondayRush.PlanCache
{

/// most answers kept per kind and mode; the one used longest ago goes first
Parameter KEEP = 6;

/// longest answer stored, in characters (a global node holds about 3.6 million)
Parameter MAXLENGTH = 3000000;

/// the key for a model: what it holds and the planning code that reads it
ClassMethod Key(pModel As %DynamicObject, pExtra As %DynamicObject = "") As %String
{
    set stream = ##class(%Stream.TmpCharacter).%New()
    do pModel.%ToJSON(stream)
    // more input that is not part of the model, for example the open store orders
    if pExtra '= "" do pExtra.%ToJSON(stream)
    do stream.Rewind()
    return $system.Encryption.Base64Encode($system.Encryption.SHA1HashStream(stream))_..CodeStamp()
}

/// when the planning code was last changed, so a new version never reads an old answer
ClassMethod CodeStamp() As %String [ Private ]
{
    set stamp = ""
    for class = "MondayRush.Actions", "MondayRush.Readiness", "MondayRush.Engine", "MondayRush.PlanRules", "MondayRush.Explain", "MondayRush.StoreOrders" {
        set definition = ##class(%Dictionary.ClassDefinition).%OpenId(class)
        set stamp = stamp_"|"_$select($isobject(definition): definition.TimeChanged, 1: "")
    }
    return stamp
}

/// the stored answer as a dynamic object, or "" when there is none for this key
ClassMethod Get(pKind As %String, pMode As %String, pKey As %String) As %DynamicAbstractObject
{
    if '$data(^MondayRush("cache", "plan", pKind, pMode, pKey), stored) return ""
    // an answer in use stays; one nobody asks for goes first
    set ^MondayRush("cache", "plan", pKind, pMode, pKey, "used") = ..Now()
    return {}.%FromJSON($list(stored, 2))
}

ClassMethod Put(pKind As %String, pMode As %String, pKey As %String, pJson As %String)
{
    if $length(pJson) > ..#MAXLENGTH quit
    set ^MondayRush("cache", "plan", pKind, pMode, pKey) = $listbuild(..Now(), pJson)
    set ^MondayRush("cache", "plan", pKind, pMode, pKey, "used") = ..Now()
    // keep the few used last
    set key = "", count = 0
    for {
        set key = $order(^MondayRush("cache", "plan", pKind, pMode, key))
        quit:key=""
        set count = count + 1, age($get(^MondayRush("cache", "plan", pKind, pMode, key, "used"), 0), key) = ""
    }
    if count > ..#KEEP {
        set stamp = ""
        for drop = 1:1:(count - ..#KEEP) {
            set stamp = $order(age(stamp))
            set key = $order(age(stamp, ""))
            kill ^MondayRush("cache", "plan", pKind, pMode, key)
            kill age(stamp, key)
        }
    }
}

/// seconds on the wall clock, so the order survives a restart
ClassMethod Now() As %Numeric [ Private ]
{
    return ($piece($ztimestamp, ",", 1) * 86400) + $piece($ztimestamp, ",", 2)
}

ClassMethod Has(pKind As %String, pMode As %String, pKey As %String) As %Boolean
{
    return $data(^MondayRush("cache", "plan", pKind, pMode, pKey)) > 0
}

ClassMethod Clear()
{
    kill ^MondayRush("cache", "plan")
}

}
