/// the pivots and the dashboard that the IRIS Analytics portal shows
Class MondayRush.Tests.AnalyticsLibraryTest Extends MondayRush.Tests.Base
{

Method TestDashboardWidgets()
{
    set found = {}.%FromJSON(##class(MondayRush.PivotData).Widgets())
    do $$$AssertEquals(found.%Get("error"), "", "the dashboard is saved")
    set widgets = found.widgets
    do $$$AssertEquals(widgets.%Size(), 14, "six tiles, four charts and four tables")
    set tiles = 0, charts = 0, tables = 0
    for i = 0:1:widgets.%Size() - 1 {
        set widget = widgets.%Get(i)
        do $$$AssertTrue(widget.title '= "", widget.name_" has a title")
        if widget.type = "meter" { set tiles = tiles + 1 }
        elseif widget.subtype = "pivot" { set tables = tables + 1 }
        else { set charts = charts + 1 }
    }
    do $$$AssertEquals(tiles _ " " _ charts _ " " _ tables, "6 4 4", "tiles, charts, tables")
}

Method TestEveryWidgetPivotAnswers()
{
    set widgets = {}.%FromJSON(##class(MondayRush.PivotData).Widgets()).widgets
    for i = 0:1:widgets.%Size() - 1 {
        set source = widgets.%Get(i).dataSource
        set name = $piece($extract(source, 1, *-6), "/", 2)
        set cells = {}.%FromJSON(##class(MondayRush.PivotData).Cells(name))
        do $$$AssertEquals(cells.%Get("error"), "", name_" answers")
        do $$$AssertTrue(cells.rows.%Size() > 0, name_" has rows")
    }
}

Method TestSharesAreWithinZeroAndHundred()
{
    for name = "Expired stock share", "Expiring stock share", "Late sales orders share", "Supplier on time share" {
        set cells = {}.%FromJSON(##class(MondayRush.PivotData).Cells(name))
        set value = cells.rows.%Get(0).values.%Get(0)
        do $$$AssertTrue((value >= 0) && (value <= 100), name_" is "_value)
    }
}

Method TestExistingPivotsKeepTheirColumns()
{
    set cells = {}.%FromJSON(##class(MondayRush.PivotData).Cells("Late orders by basket"))
    do $$$AssertEquals(cells.columns.%Get(0)_" "_cells.columns.%Get(1), "Count/DeliveredLate Count/OpenOverdue", "late orders columns")
    set cells = {}.%FromJSON(##class(MondayRush.PivotData).Cells("Supplier lateness by supplier"))
    do $$$AssertEquals(cells.columns.%Size(), 3, "early, on time, late")
}

}
