/// SCO's expiry dimension uses the real clock and a 7 day window, hence our own.
/// Bucket is stored at build time: full rebuild after asOf/minDays changes, a sync is not enough.
Class MondayRush.ExpiryCube Extends %DeepSee.CubeDefinition [ DependsOn = (SC.Data.ProductInventory, MondayRush.Expiry) ]
{

XData Cube [ XMLNamespace = "http://www.intersystems.com/deepsee" ]
{
<cube xmlns="http://www.intersystems.com/deepsee" name="MrExpiryCube" sourceClass="SC.Data.ProductInventory" countMeasureName="%COUNT">
  <dimension name="expiryStatus" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="status" sourceExpression="##class(MondayRush.Expiry).Bucket(%source.expirationDate)"/>
    </hierarchy>
  </dimension>
  <dimension name="product" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="productId" sourceProperty="productId"/>
    </hierarchy>
  </dimension>
  <dimension name="location" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="locationId" sourceProperty="siteLocationId"/>
    </hierarchy>
  </dimension>
  <!-- same dimension name as on the late order cube, so one dashboard filter reaches both -->
  <dimension name="item" displayName="Product" type="data" hasAll="false">
    <hierarchy name="H1">
      <level name="name" sourceExpression="##class(MondayRush.Expiry).ProductName(%source.productId)"/>
    </hierarchy>
  </dimension>
  <measure name="totalQuantity" sourceProperty="quantity" aggregate="SUM"/>
  <!-- SCO's KPI service fails on a cube that has no listing -->
  <listing name="ExpiryListing" listingType="table" fieldList="uid,productId,siteLocationId,quantity,expirationDate"/>
</cube>
}

}
