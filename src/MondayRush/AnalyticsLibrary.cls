/// IRIS Analytics pivots and the dashboard that holds them. Compiling the class saves them
/// into the user library, folder MondayRush.
Class MondayRush.AnalyticsLibrary Extends %DeepSee.UserLibrary.Container [ DependsOn = (MondayRush.ExpiryCube, MondayRush.LateOrderCube, MondayRush.WeatherCube) ]
{

XData Contents [ XMLNamespace = "http://www.intersystems.com/deepsee/library" ]
{
<items>
<pivot xmlns="http://www.intersystems.com/deepsee/library" name="Expiring stock by product and location" folderName="MondayRush" title="Expiring stock by product and location" description="Units that expire between asOf and asOf plus the minimum days" shared="true" public="true" cubeName="MrExpiryCube" showEmptyRows="true">
  <rowLevel spec="[item].[H1].[name].Members" enabled="true"></rowLevel>
  <columnLevel spec="[location].[H1].[locationId].Members" enabled="true"></columnLevel>
  <filter spec="[expiryStatus].[H1].[status].&amp;[Expiring]" enabled="true"></filter>
  <measure spec="[Measures].[totalQuantity]" enabled="true"></measure>
</pivot>
<pivot xmlns="http://www.intersystems.com/deepsee/library" name="Late orders by basket" folderName="MondayRush" title="Late orders by basket" description="Late sales orders at asOf. An order with several baskets counts under each one" shared="true" public="true" cubeName="MrLateOrderCube">
  <rowLevel spec="[basket].[H1].[name].Members" enabled="true"></rowLevel>
  <columnLevel spec="[lateReason].[H1].[reason].Members" enabled="true"></columnLevel>
  <filter spec="[lateFlag].[H1].[flag].&amp;[Late]" enabled="true"></filter>
  <measure spec="[Measures].[%COUNT]" enabled="true"></measure>
</pivot>
<pivot xmlns="http://www.intersystems.com/deepsee/library" name="Supplier lateness by supplier" folderName="MondayRush" title="Supplier lateness by supplier" description="Delivered shipments by arrival against the requested time. SCO counts Late as more than 8 hours" shared="true" public="true" cubeName="SupplyShipmentCube">
  <rowLevel spec="[supplier].[H1].[name].Members" enabled="true"></rowLevel>
  <columnLevel spec="[actualVsRequestedDelivery].[H1].[status].Members" enabled="true"></columnLevel>
  <filter spec="[status].[H1].[status].&amp;[Delivered]" enabled="true"></filter>
  <measure spec="[Measures].[%COUNT]" enabled="true"></measure>
</pivot>
<pivot xmlns="http://www.intersystems.com/deepsee/library" name="Late sales orders" folderName="MondayRush" title="Late sales orders" description="The number of late sales orders at asOf, each order once, by reason" shared="true" public="true" cubeName="MrLateOrderCube">
  <rowLevel spec="[lateReason].[H1].[reason].Members" enabled="true"></rowLevel>
  <filter spec="[lateFlag].[H1].[flag].&amp;[Late]" enabled="true"></filter>
  <measure spec="[Measures].[%COUNT]" enabled="true"></measure>
</pivot>
<pivot xmlns="http://www.intersystems.com/deepsee/library" name="Expiring stock by product" folderName="MondayRush" title="Expiring stock by product" description="Units that expire between asOf and asOf plus the minimum days, one row per product" shared="true" public="true" cubeName="MrExpiryCube" showEmptyRows="false">
  <rowLevel spec="[item].[H1].[name].Members" enabled="true"></rowLevel>
  <filter spec="[expiryStatus].[H1].[status].&amp;[Expiring]" enabled="true"></filter>
  <measure spec="[Measures].[totalQuantity]" enabled="true"></measure>
</pivot>
<pivot xmlns="http://www.intersystems.com/deepsee/library" name="Revenue by basket" folderName="MondayRush" title="Revenue by basket" description="The value of all sales order lines, open orders included, by basket (product), in USD" shared="true" public="true" cubeName="SalesOrderLineCube">
  <rowLevel spec="[productBrand].[H1].[productName].Members" enabled="true"></rowLevel>
  <measure spec="[Measures].[lineValue]" enabled="true"></measure>
</pivot>
<pivot xmlns="http://www.intersystems.com/deepsee/library" name="Expired stock share" folderName="MondayRush" title="Expired stock share" description="Share of all stock quantity in lots that expired before asOf, in percent" shared="true" public="true" cubeName="MrExpiryCube">
  <measure spec="[Measures].[ExpiredPct]" enabled="true"></measure>
  <calculatedMember memberName="ExpiredPct" dimension="Measures" valueExpression="100*([Measures].[totalQuantity],[expiryStatus].[H1].[status].&amp;[Expired])/[Measures].[totalQuantity]" formatString="#.#"></calculatedMember>
</pivot>
<pivot xmlns="http://www.intersystems.com/deepsee/library" name="Expiring stock share" folderName="MondayRush" title="Expiring stock share" description="Share of all stock quantity in lots that expire within the minimum days after asOf, in percent" shared="true" public="true" cubeName="MrExpiryCube">
  <measure spec="[Measures].[ExpiringPct]" enabled="true"></measure>
  <calculatedMember memberName="ExpiringPct" dimension="Measures" valueExpression="100*([Measures].[totalQuantity],[expiryStatus].[H1].[status].&amp;[Expiring])/[Measures].[totalQuantity]" formatString="#.#"></calculatedMember>
</pivot>
<pivot xmlns="http://www.intersystems.com/deepsee/library" name="Late sales orders share" folderName="MondayRush" title="Late sales orders share" description="Late sales orders at asOf as a percentage of all sales orders" shared="true" public="true" cubeName="MrLateOrderCube">
  <measure spec="[Measures].[LatePct]" enabled="true"></measure>
  <calculatedMember memberName="LatePct" dimension="Measures" valueExpression="100*([Measures].[%COUNT],[lateFlag].[H1].[flag].&amp;[Late])/[Measures].[%COUNT]" formatString="#.#"></calculatedMember>
</pivot>
<pivot xmlns="http://www.intersystems.com/deepsee/library" name="Supplier on time share" folderName="MondayRush" title="Supplier on time share" description="Delivered shipments that did not arrive late against the requested time, in percent" shared="true" public="true" cubeName="SupplyShipmentCube">
  <measure spec="[Measures].[OnTimePct]" enabled="true"></measure>
  <calculatedMember memberName="OnTimePct" dimension="Measures" valueExpression="100*([Measures].[%COUNT],[status].[H1].[status].&amp;[Delivered],[actualVsRequestedDelivery].[H1].[status].&amp;[Late].%NOT)/([Measures].[%COUNT],[status].[H1].[status].&amp;[Delivered])" formatString="#.#"></calculatedMember>
</pivot>
<pivot xmlns="http://www.intersystems.com/deepsee/library" name="Highest humidity now" folderName="MondayRush" title="Highest humidity now" description="The highest of the latest humidity readings over all locations, in percent" shared="true" public="true" cubeName="MrWeatherCube">
  <filter spec="[latest].[H1].[flag].&amp;[Latest]" enabled="true"></filter>
  <measure spec="[Measures].[maxHumidity]" enabled="true"></measure>
</pivot>
<pivot xmlns="http://www.intersystems.com/deepsee/library" name="Late sales orders total" folderName="MondayRush" title="Late sales orders total" description="The number of late sales orders at asOf, each order once" shared="true" public="true" cubeName="MrLateOrderCube">
  <filter spec="[lateFlag].[H1].[flag].&amp;[Late]" enabled="true"></filter>
  <measure spec="[Measures].[%COUNT]" enabled="true"></measure>
</pivot>
<dashboard xmlns="http://www.intersystems.com/deepsee/library" name="Monday Rush" folderName="MondayRush" title="Monday Rush" description="Expiring stock, late orders, revenue and supplier lateness" shared="true" public="true" snapTo="true" snapGrid="true" gridRows="20" gridCols="12" canResize="true" canModify="true">
  <widget name="TileExpired" type="meter" subtype="speedometer" title="Expired stock %" dataSource="MondayRush/Expired stock share.pivot" width="200" height="200" homeRowL="0" homeColL="0" colSpanL="2" rowSpanL="2" showToolbar="false">
    <dataProperty name="ExpiredPct" label="Expired stock %" dataValue="ExpiredPct" rangeLower="0" rangeUpper="20" thresholdLower="2" thresholdUpper="5"></dataProperty>
  </widget>
  <widget name="TileExpiring" type="meter" subtype="speedometer" title="Expiring stock %" dataSource="MondayRush/Expiring stock share.pivot" width="200" height="200" homeRowL="0" homeColL="2" colSpanL="2" rowSpanL="2" showToolbar="false">
    <dataProperty name="ExpiringPct" label="Expiring stock %" dataValue="ExpiringPct" rangeLower="0" rangeUpper="100" thresholdLower="20" thresholdUpper="40"></dataProperty>
  </widget>
  <widget name="TileLate" type="meter" subtype="speedometer" title="Late orders %" dataSource="MondayRush/Late sales orders share.pivot" width="200" height="200" homeRowL="0" homeColL="4" colSpanL="2" rowSpanL="2" showToolbar="false">
    <dataProperty name="LatePct" label="Late orders %" dataValue="LatePct" rangeLower="0" rangeUpper="50" thresholdLower="10" thresholdUpper="25"></dataProperty>
  </widget>
  <widget name="TileLateCount" type="meter" subtype="textMeter" title="Late orders" dataSource="MondayRush/Late sales orders total.pivot" width="200" height="200" homeRowL="0" homeColL="6" colSpanL="2" rowSpanL="2" showToolbar="false">
    <dataProperty name="Count" label="Late orders" dataValue="Count" rangeLower="0" rangeUpper="2000" thresholdLower="500" thresholdUpper="1000"></dataProperty>
  </widget>
  <widget name="TileOnTime" type="meter" subtype="speedometer" title="On time %" dataSource="MondayRush/Supplier on time share.pivot" width="200" height="200" homeRowL="0" homeColL="8" colSpanL="2" rowSpanL="2" showToolbar="false">
    <dataProperty name="OnTimePct" label="On time %" dataValue="OnTimePct" rangeLower="0" rangeUpper="100" thresholdLower="75" thresholdUpper="90"></dataProperty>
  </widget>
  <widget name="TileHumidity" type="meter" subtype="speedometer" title="Humidity %" dataSource="MondayRush/Highest humidity now.pivot" width="200" height="200" homeRowL="0" homeColL="10" colSpanL="2" rowSpanL="2" showToolbar="false">
    <dataProperty name="maxHumidity" label="Humidity %" dataValue="maxHumidity" rangeLower="0" rangeUpper="100" thresholdLower="75" thresholdUpper="85"></dataProperty>
  </widget>
  <widget name="ExpiringChart" type="pivot" subtype="barChart" title="Expiring stock by product (units)" dataSource="MondayRush/Expiring stock by product.pivot" width="200" height="200" homeRowL="2" homeColL="0" colSpanL="5" rowSpanL="6" showToolbar="false">
    <control name="product" action="applyFilter" target="ExpiringChart,ExpiringTable,LateChart,LateTable" targetProperty="[item].[H1].[name]" location="dashboard" type="auto" label="Product"></control>
  </widget>
  <widget name="ExpiringTable" type="pivot" subtype="pivot" title="Expiring stock by product and location (units)" dataSource="MondayRush/Expiring stock by product and location.pivot" width="200" height="200" homeRowL="2" homeColL="5" colSpanL="7" rowSpanL="6" showToolbar="false">
  </widget>
  <widget name="LateChart" type="pivot" subtype="columnChartStacked" title="Late orders by basket" dataSource="MondayRush/Late orders by basket.pivot" width="200" height="200" homeRowL="8" homeColL="0" colSpanL="5" rowSpanL="4" showToolbar="false">
  </widget>
  <widget name="LateTable" type="pivot" subtype="pivot" title="Late orders by basket (numbers)" dataSource="MondayRush/Late orders by basket.pivot" width="200" height="200" homeRowL="8" homeColL="5" colSpanL="7" rowSpanL="4" showToolbar="false">
  </widget>
  <widget name="RevenueChart" type="pivot" subtype="pieChart" title="Revenue by basket (USD)" dataSource="MondayRush/Revenue by basket.pivot" width="200" height="200" homeRowL="12" homeColL="0" colSpanL="5" rowSpanL="4" showToolbar="false">
  </widget>
  <widget name="RevenueTable" type="pivot" subtype="pivot" title="Revenue by basket (USD, numbers)" dataSource="MondayRush/Revenue by basket.pivot" width="200" height="200" homeRowL="12" homeColL="5" colSpanL="7" rowSpanL="4" showToolbar="false">
  </widget>
  <widget name="SupplierChart" type="pivot" subtype="barChartStacked" title="Supplier deliveries: early, on time, late" dataSource="MondayRush/Supplier lateness by supplier.pivot" width="200" height="200" homeRowL="16" homeColL="0" colSpanL="5" rowSpanL="4" showToolbar="false">
    <control name="supplier" action="applyFilter" target="SupplierChart,SupplierTable,TileOnTime" targetProperty="[supplier].[H1].[name]" location="dashboard" type="auto" label="Supplier"></control>
  </widget>
  <widget name="SupplierTable" type="pivot" subtype="pivot" title="Supplier deliveries (numbers)" dataSource="MondayRush/Supplier lateness by supplier.pivot" width="200" height="200" homeRowL="16" homeColL="5" colSpanL="7" rowSpanL="4" showToolbar="false">
  </widget>
</dashboard>
</items>
}

}
