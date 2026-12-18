/// Runs a saved pivot on the server and hands the cells back as JSON, so verify can hold
/// them against the CSV files over plain SQL. Read only.
Class MondayRush.PivotData
{

// pProduct applies the same filter the dashboard's Product box does
ClassMethod Cells(pPivot As %String, pProduct As %String = "") As %String(MAXLEN="") [ SqlName = PivotCells, SqlProc ]
{
    set mdx = ##class(%DeepSee.Utils).%GetMDXFromPivot("MondayRush/"_pPivot_".pivot", .sc, 0)
    if $$$ISERR(sc) || (mdx = "") return {"error": "no such pivot"}.%ToJSON()
    // SQL hands an empty string over as $char(0)
    if (pProduct '= "") && (pProduct '= $char(0)) set mdx = mdx_" %FILTER [item].[H1].[name].&["_$replace(pProduct, "]", "]]")_"]"
    set result = ##class(%DeepSee.ResultSet).%New()
    set sc = result.%PrepareMDX(mdx)
    if $$$ISOK(sc) set sc = result.%Execute()
    if $$$ISERR(sc) return {"error": ($system.Status.GetErrorText(sc))}.%ToJSON()

    set columns = [], rows = []
    for column = 1:1:result.%GetColumnCount() {
        do columns.%Push(..Label(result, 1, column))
    }
    for row = 1:1:result.%GetRowCount() {
        set values = []
        for column = 1:1:result.%GetColumnCount() {
            do values.%Push(+result.%GetOrdinalValue(column, row), "number")
        }
        do rows.%Push({"label": (..Label(result, 2, row)), "values": (values)})
    }
    return {"columns": (columns), "rows": (rows)}.%ToJSON()
}

// the widgets of the saved Monday Rush dashboard, so verify can hold them against the pivots
ClassMethod Widgets() As %String(MAXLEN="") [ SqlName = DashboardWidgets, SqlProc ]
{
    &sql(SELECT ID INTO :id FROM %DeepSee_Dashboard.Definition WHERE fullName = 'MondayRush/Monday Rush.dashboard')
    if SQLCODE '= 0 return {"error": "no such dashboard"}.%ToJSON()
    set dashboard = ##class(%DeepSee.Dashboard.Definition).%OpenId(id)
    if '$isobject(dashboard) return {"error": "no such dashboard"}.%ToJSON()
    set widgets = []
    for i = 1:1:dashboard.widgets.Count() {
        set widget = dashboard.widgets.GetAt(i)
        do widgets.%Push({"name": (widget.name), "type": (widget.type), "subtype": (widget.subtype), "dataSource": (widget.dataSource), "title": (widget.title)})
    }
    return {"widgets": (widgets)}.%ToJSON()
}

// all parts of an axis label, so a crossed column reads like "Late/Count"
ClassMethod Label(pResult As %DeepSee.ResultSet, pAxis As %Integer, pPosition As %Integer) As %String [ Private ]
{
    set parts = pResult.%GetOrdinalLabel(.label, pAxis, pPosition)
    set text = ""
    for i = 1:1:parts {
        set text = text_$select(i > 1: "/", 1: "")_$get(label(i))
    }
    return text
}

}
