/// What the REST applications serve, read from their URL maps, so docs/openapi.yaml can be checked
/// against the running app (scripts/verify does it)
Class MondayRush.ApiDocs
{

/// "GET /monday-rush/settings" and so on, one per route, as a JSON array. The web application
/// path of each class is the prefix
ClassMethod Routes() As %String(MAXLEN=4000) [ SqlName = ApiRoutes, SqlProc ]
{
    set list = []
    do ..Add(list, "MondayRush.Api", "/monday-rush")
    do ..Add(list, "MondayRush.WhatsApp.Webhook", "/monday-rush-whatsapp")
    return list.%ToJSON()
}

ClassMethod Add(pList As %DynamicArray, pClass As %String, pPrefix As %String) [ Private ]
{
    set xdata = ##class(%Dictionary.CompiledXData).%OpenId(pClass_"||UrlMap")
    quit:'$isobject(xdata)
    set sc = ##class(%XML.TextReader).ParseStream(xdata.Data, .reader)
    quit:$$$ISERR(sc)
    while reader.Read() {
        if (reader.NodeType = "element") && (reader.Name = "Route") {
            kill attribute
            for i = 1:1:reader.AttributeCount {
                do reader.MoveToAttributeIndex(i)
                set attribute(reader.Name) = reader.Value
            }
            do pList.%Push($get(attribute("Method"))_" "_pPrefix_$get(attribute("Url")))
        }
    }
}

}
