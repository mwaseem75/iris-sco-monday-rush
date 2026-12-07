/// SCO's SalesOrderCube cannot say 'open and past due' (and uses ETA for unshipped), so this one.
/// Full rebuild whenever asOf moves.
Class MondayRush.LateOrderCube Extends %DeepSee.CubeDefinition [ DependsOn = (SC.Data.SalesOrder, MondayRush.LateOrders) ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="MrLateOrderCube" sourceClass="SC.Data.SalesOrder" countMeasureName="%COUNT">
  <dimension name="lateFlag" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="flag" sourceExpression="##class(MondayRush.LateOrders).CubeFlag(%source.uid,%source.orderStatus,%source.committedDeliveryDate)"/>
    </hierarchy>
  </dimension>
  <dimension name="lateReason" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="reason" sourceExpression="##class(MondayRush.LateOrders).CubeReason(%source.uid,%source.orderStatus,%source.committedDeliveryDate)"/>
    </hierarchy>
  </dimension>
  <dimension name="customer" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="customerId" sourceProperty="customerId"/>
    </hierarchy>
  </dimension>
  <!-- list levels: an order with two baskets counts under both, so rows add up to more than the orders -->
  <dimension name="basket" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="name" list="true" sourceExpression="##class(MondayRush.LateOrders).CubeBaskets(%source.uid)"/>
    </hierarchy>
  </dimension>
  <!-- the dashboard product filter: the baskets ordered plus the parts packed into them -->
  <dimension name="item" displayName="Product" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="name" list="true" sourceExpression="##class(MondayRush.LateOrders).CubeItems(%source.uid)"/>
    </hierarchy>
  </dimension>
  <measure name="totalOrderValue" sourceProperty="orderValue" aggregate="SUM"/>
  <listing name="LateOrderListing" listingType="table" fieldList="uid,customerId,orderStatus,orderPlacedDate,committedDeliveryDate,orderValue"/>
</cube>
}

}
