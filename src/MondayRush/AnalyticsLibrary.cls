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
<dashboard xmlns="http://www.intersystems.com/deepsee/library" name="Monday Rush" folderName="MondayRush" title="Monday Rush" description="Expiring stock, late orders and supplier lateness" shared="true" public="true" snapTo="true" gridRows="12" gridCols="12" canResize="true" canModify="true">
  <!-- the portal stacks these last first, so they are listed bottom up -->
  <widget name="LateCount" type="pivot" subtype="pivot" title="Late sales orders (number, each order once)" dataSource="MondayRush/Late sales orders.pivot" width="1190" height="150" showToolbar="true">
  </widget>
  <widget name="SupplierLateness" type="pivot" subtype="pivot" title="Supplier lateness by supplier (all products)" dataSource="MondayRush/Supplier lateness by supplier.pivot" width="1190" height="260" showToolbar="true">
  </widget>
  <widget name="LateOrders" type="pivot" subtype="pivot" title="Late orders by basket" dataSource="MondayRush/Late orders by basket.pivot" width="590" height="470" showToolbar="true">
  </widget>
  <widget name="ExpiringStock" type="pivot" subtype="pivot" title="Expiring stock by product and location" dataSource="MondayRush/Expiring stock by product and location.pivot" width="590" height="470" showToolbar="true">
    <control name="product" action="applyFilter" target="ExpiringStock,LateOrders" targetProperty="[item].[H1].[name]" location="dashboard" type="auto" label="Product"></control>
  </widget>
</dashboard>
</items>
}

}
