Class MondayRush.Tests.LateOrderTest Extends MondayRush.Tests.Base
{

Method TestDeliveryAgainstCommittedDay()
{
    do ..AssertReason("Closed", "2026-12-05", "2026-12-05 09:00:00", "NotLate", "arrived during the committed day")
    do ..AssertReason("Closed", "2026-12-05", "2026-12-06 09:00:00", "DeliveredLate", "arrived the next day")
    do ..AssertReason("Closed", "2026-12-05", "2026-12-03 09:00:00", "NotLate", "arrived early, date long past")
}

Method TestOpenOrderDueDate()
{
    do ..AssertReason("Open", "2026-12-11", "", "NotLate", "due on asOf is not overdue yet")
    do ..AssertReason("Open", "2026-12-10", "", "OpenOverdue", "due the day before asOf")
    do ..AssertReason("FullShip", "2026-12-10", "", "OpenOverdue", "shipped but not closed")
    do ..AssertReason("PartialShip", "2026-12-20", "", "NotLate", "not due")
    do ..AssertReason("Closed", "2026-12-01", "", "NotLate", "closed without a delivery record")
}

Method TestDeliveryOnAndAfterAsOf()
{
    do ..AssertReason("Closed", "2026-12-09", "2026-12-11 09:00:00", "DeliveredLate", "arrived on asOf counts")
    do ..AssertReason("Closed", "2026-12-09", "2026-12-12 09:00:00", "NotLate", "arrival after asOf is not known yet")
    do ..AssertReason("PartialShip", "2026-12-09", "2026-12-12 09:00:00", "OpenOverdue", "but an open order is already overdue")
}

Method TestCountedOnce()
{
    do ..AssertReason("PartialShip", "2026-12-01", "2026-12-04 09:00:00", "DeliveredLate", "late delivery and still open")
}

Method TestLoadedTotals()
{
    // 8 extra orders in frost-week: 6 delivered late, 2 open and overdue
    set frost = ..Frost()
    set wantOrders = $select(frost: 3628, 1: 3620), wantDelivered = $select(frost: 952, 1: 946)
    set wantOverdue = $select(frost: 91, 1: 89)
    do ##class(MondayRush.LateOrders).Totals("2026-12-11", .orders, .deliveredLate, .openOverdue)
    do $$$AssertEquals(orders, wantOrders)
    do $$$AssertEquals(deliveredLate, wantDelivered)
    do $$$AssertEquals(openOverdue, wantOverdue)
    do $$$AssertEquals(..CubeValue("MrLateOrderCube", "%COUNT", "[lateReason].[H1].[reason].&[DeliveredLate]"), wantDelivered, "cube, delivered late")
    do $$$AssertEquals(..CubeValue("MrLateOrderCube", "%COUNT", "[lateReason].[H1].[reason].&[OpenOverdue]"), wantOverdue, "cube, open overdue")
    do $$$AssertEquals(..CubeValue("MrLateOrderCube", "%COUNT", "[lateFlag].[H1].[flag].&[Late]"), wantDelivered + wantOverdue, "cube, late")
}

// early asOf puts lots of deliveries in the future, the default date never does
Method TestQueryMatchesRule()
{
    set asOf = "2026-12-01"
    set rows = ##class(%SQL.Statement).%ExecDirect(, "SELECT uid, orderStatus, committedDeliveryDate FROM SC_Data.SalesOrder")
    set count("DeliveredLate") = 0, count("OpenOverdue") = 0, count("NotLate") = 0
    while rows.%Next() {
        set lastDelivery = ##class(MondayRush.LateOrders).LastDelivery(rows.%Get("uid"), asOf)
        set reason = ##class(MondayRush.LateOrders).Classify(rows.%Get("orderStatus"), rows.%Get("committedDeliveryDate"), lastDelivery, asOf)
        set count(reason) = count(reason) + 1
    }
    do ##class(MondayRush.LateOrders).Totals(asOf, .orders, .deliveredLate, .openOverdue)
    do $$$AssertEquals(deliveredLate, count("DeliveredLate"))
    do $$$AssertEquals(openOverdue, count("OpenOverdue"))
    do $$$AssertEquals(orders, count("DeliveredLate") + count("OpenOverdue") + count("NotLate"))
}

Method AssertReason(pStatus As %String, pCommittedDay As %String, pLastDelivery As %String, pExpected As %String, pLabel As %String)
{
    set reason = ##class(MondayRush.LateOrders).Classify(pStatus, pCommittedDay_" 00:00:00", pLastDelivery, "2026-12-11")
    do $$$AssertEquals(reason, pExpected, pLabel)
}

}
