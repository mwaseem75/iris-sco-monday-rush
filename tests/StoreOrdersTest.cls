/// the store order desk: one rule, so the tests spell out small cases by hand and then check the real data
Class MondayRush.Tests.StoreOrdersTest Extends MondayRush.Tests.Base
{

/// {"orders": []} to add to
ClassMethod NewOrders() As %DynamicObject
{
    return {"orders": []}
}

/// a one-line order for basket B (or another product), revenue 100 a basket
ClassMethod Order(pOrders As %DynamicObject, pId As %String, pPromise As %String, pQuantity As %Integer, pPlaced As %String = "2026-12-05", pProduct As %String = "B")
{
    set line = {"lineId": (pId_"-10"), "product": (pProduct)}
    do line.%Set("number", 10, "number")
    do line.%Set("quantity", pQuantity, "number")
    do line.%Set("value", pQuantity * 100, "number")
    do pOrders.orders.%Push({"orderId": (pId), "customerId": "C1", "customer": "Store one", "placed": (pPlaced), "promise": (pPromise), "delivery": (pPromise), "lines": [(line)]})
}

Method Run(pModel As %DynamicObject, pOrders As %DynamicObject, pMode As %String = "promised") As %DynamicObject
{
    do ##class(MondayRush.Engine).Prepare(pModel, pMode, .supply, .info)
    return ##class(MondayRush.StoreOrders).Compute(pModel, .supply, .info, pOrders, pMode)
}

Method Row(pResult As %DynamicObject, pId As %String) As %DynamicObject
{
    set iterator = pResult.rows.%GetIterator()
    while iterator.%GetNext(.key, .row) {
        return:row.orderId=pId row
    }
    return ""
}

/// stock first, then the delivery, then nothing: three orders in promise order
Method TestShipsNowShipsWhenAndBlocked()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do ##class(MondayRush.Tests.PlanModel).Lot(model, "stock", "2027-02-01 00:00:00", 3)
    do ##class(MondayRush.Tests.PlanModel).Line(model, "L", "2026-12-20", 2)
    set orders = ..NewOrders()
    do ..Order(orders, "a", "2026-12-12", 2)
    do ..Order(orders, "b", "2026-12-13", 2)
    do ..Order(orders, "c", "2026-12-14", 5)
    set result = ..Run(model, orders)
    set a = ..Row(result, "a"), b = ..Row(result, "b"), c = ..Row(result, "c")
    do $$$AssertEquals(a.verdict, "SHIPS_NOW", "the first order takes 2 of the 3 in stock")
    do $$$AssertEquals(a.shipDate, "2026-12-11")
    do $$$AssertEquals(b.verdict, "SHIPS_WHEN", "the second finds 1 in stock and needs the delivery")
    do $$$AssertEquals(b.shipDate, "2026-12-20", "it ships when the delivery arrives")
    do $$$AssertEquals(b.supplier, "Supplier S")
    do $$$AssertEquals(b.purchaseOrder, "PO-L")
    do $$$AssertEquals(c.verdict, "BLOCKED", "5 baskets are more than everything on hand and on the way")
    do $$$AssertEquals(c.limitingPart, "X")
    do $$$AssertEquals(c.shortfall, 4, "1 unit is left after the first two orders")
    do $$$AssertEquals(c.shipDate, "", "a blocked order has no ship date")
    do $$$AssertEquals(result.summary.verdicts.%Get("SHIPS_NOW").orders, 1)
    do $$$AssertEquals(result.summary.verdicts.%Get("SHIPS_WHEN").orders, 1)
    do $$$AssertEquals(result.summary.verdicts.%Get("BLOCKED").orders, 1)
    do $$$AssertEquals(result.summary.topBlockedParts.%Get(0).part, "X")
}

/// an order served earlier takes the stock, even if a later order was placed first
Method TestPromiseDateDecidesWhoGetsTheStock()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do ##class(MondayRush.Tests.PlanModel).Lot(model, "stock", "2027-02-01 00:00:00", 1)
    set orders = ..NewOrders()
    do ..Order(orders, "early", "2026-12-12", 1, "2026-12-10")
    do ..Order(orders, "later", "2026-12-14", 1, "2026-12-01")
    set result = ..Run(model, orders)
    do $$$AssertEquals(..Row(result, "early").verdict, "SHIPS_NOW")
    do $$$AssertEquals(..Row(result, "later").verdict, "BLOCKED", "nothing on the way, so the later order is stuck")
}

/// nothing on the way: stock is all there is
Method TestEmptyIncoming()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do ##class(MondayRush.Tests.PlanModel).Lot(model, "stock", "2027-02-01 00:00:00", 3)
    set orders = ..NewOrders()
    do ..Order(orders, "big", "2026-12-12", 5)
    set row = ..Row(..Run(model, orders), "big")
    do $$$AssertEquals(row.verdict, "BLOCKED")
    do $$$AssertEquals(row.shortfall, 2)
    do $$$AssertEquals(row.facts.basketsCovered, 3, "stock covers 3 of the 5 baskets")
    do $$$AssertEquals(row.supplier, "", "no delivery can fix it")
}

/// a lot that is exactly minDays out is usable with the usable boundary and not with tooSoon
Method TestBoundarySetting()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do ##class(MondayRush.Tests.PlanModel).Lot(model, "edge", "2027-01-01 00:00:00", 2)
    set orders = ..NewOrders()
    do ..Order(orders, "o", "2026-12-12", 1)
    do $$$AssertStatusOK(##class(MondayRush.Config).SetBoundary("usable"))
    do $$$AssertEquals(..Row(..Run(model, orders), "o").verdict, "SHIPS_NOW", "21 days left on the ship day is enough")
    do $$$AssertStatusOK(##class(MondayRush.Config).SetBoundary("tooSoon"))
    do $$$AssertEquals(..Row(..Run(model, orders), "o").verdict, "BLOCKED", "with tooSoon exactly 21 days is out")
}

/// a late promise is a flag, not a verdict
Method TestAlreadyLate()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do ##class(MondayRush.Tests.PlanModel).Lot(model, "stock", "2027-02-01 00:00:00", 5)
    set orders = ..NewOrders()
    do ..Order(orders, "late", "2026-12-08", 1)
    do ..Order(orders, "fine", "2026-12-20", 1)
    set result = ..Run(model, orders)
    set late = ..Row(result, "late"), fine = ..Row(result, "fine")
    do $$$AssertEquals(late.verdict, "SHIPS_NOW")
    do $$$AssertTrue(late.alreadyLate, "promised 3 days ago")
    do $$$AssertTrue(late.missesPromise, "it ships today, after its promise")
    do $$$AssertEquals(late.daysAfterPromise, 3)
    do $$$AssertTrue('fine.alreadyLate, "promised later")
    do $$$AssertTrue('fine.missesPromise, "ships before its promise")
    do $$$AssertEquals(result.summary.alreadyLate.stillShip.orders, 1)
}

/// an order that is stuck reserves nothing for its other lines
Method TestBlockedOrderReservesNothing()
{
    set model = ##class(MondayRush.Tests.PlanModel).New()
    do model.products.%Set("C", {"name": "Basket C", "unitPrice": 50})
    do model.parts.%Set("Y", {"name": "Part Y", "unitCost": 1})
    do model.bom.%Set("C", [{"part": "Y", "quantity": 1}])
    do ##class(MondayRush.Tests.PlanModel).Lot(model, "x", "2027-02-01 00:00:00", 1)
    set orders = ..NewOrders()
    // the first order needs X (there is one) and Y (there is none): it is stuck and must not keep the X
    set stuck = {"orderId": "stuck", "customerId": "C1", "customer": "Store one", "placed": "2026-12-05", "promise": "2026-12-12", "delivery": "2026-12-12", "lines": []}
    do stuck.lines.%Push({"lineId": "s1", "product": "B", "number": 10, "quantity": 1, "value": 100})
    do stuck.lines.%Push({"lineId": "s2", "product": "C", "number": 20, "quantity": 1, "value": 50})
    do orders.orders.%Push(stuck)
    do ..Order(orders, "next", "2026-12-13", 1)
    set result = ..Run(model, orders)
    do $$$AssertEquals(..Row(result, "stuck").verdict, "BLOCKED")
    do $$$AssertEquals(..Row(result, "stuck").limitingPart, "Y")
    do $$$AssertEquals(..Row(result, "next").verdict, "SHIPS_NOW", "the X that the stuck order did not take goes to the next one")
}

Method TestUnknownOrder()
{
    set result = ##class(MondayRush.StoreOrders).Current()
    set row = ##class(MondayRush.StoreOrders).Find(result, "no-such-order", .matches)
    do $$$AssertEquals(row, "")
    do $$$AssertEquals(matches, 0)
    set row = ##class(MondayRush.StoreOrders).Find(result, "abc", .matches)
    do $$$AssertEquals(row, "", "fewer than 6 characters name nothing")
    set first = result.rows.%Get(0)
    set row = ##class(MondayRush.StoreOrders).Find(result, $extract(first.orderId, 1, 8), .matches)
    do $$$AssertEquals(row.orderId, first.orderId, "the first characters of an id find it")
    set one = ##class(MondayRush.StoreOrders).Query("", "", "", "", "", "", "", "", "", "", .code, .error)
    do $$$AssertEquals(code, 200)
    set bad = ##class(MondayRush.StoreOrders).Query("maybe", "", "", "", "", "", "", "", "", "", .code, .error)
    do $$$AssertEquals(code, 400, "an unknown verdict is refused")
}

/// the real data: each order once, served in promise order, ids in the rows
Method TestRealOrdersAreOneRowEachInServingOrder()
{
    set result = ##class(MondayRush.StoreOrders).Current()
    set rows = result.rows, summary = result.summary
    do $$$AssertEquals(rows.%Size(), summary.orders)
    set verdicts = summary.verdicts
    do $$$AssertEquals(verdicts.%Get("SHIPS_NOW").orders + verdicts.%Get("SHIPS_WHEN").orders + verdicts.%Get("BLOCKED").orders, rows.%Size(), "every order has one verdict")
    set previous = "", seen = "", iterator = rows.%GetIterator()
    while iterator.%GetNext(.key, .row) {
        // promise date, then placed date, then id
        set stamp = row.promiseDate_"|"_row.placedDate_"|"_row.orderId
        do $$$AssertTrue((previous = "") || (previous '] stamp), "served in order: "_previous_" before "_stamp)
        set previous = stamp
        do $$$AssertEquals($data(seen(row.orderId)), 0, "order listed once")
        set seen(row.orderId) = ""
        do $$$AssertTrue(row.shipDate '< "2026-12-11" || (row.shipDate = ""), "never ships before asOf")
        if row.verdict = "SHIPS_NOW" do $$$AssertTrue((row.shortfall = "") && (row.limitingPart = ""), "ships now has no shortfall")
        if row.verdict = "BLOCKED" do $$$AssertTrue(row.limitingPart '= "", "blocked names a part")
        do $$$AssertTrue(row.evidence.%Size() <= 5, "at most five evidence lines")
        do $$$AssertEquals(row.facts.baskets, row.quantity, "the evidence quotes the quantity of the row")
        do $$$AssertEquals(row.facts.revenue, row.revenue, "and its revenue")
    }
}

/// a hold moves orders from "ships now" to "ships when", and releasing it gives back the exact summary
Method TestHeldLotChangesOrdersAndReleaseRestoresThem()
{
    set before = ##class(MondayRush.StoreOrders).Current()
    set was = before.summary.%ToJSON()
    // every lot of PART008 in stock, so the effect cannot depend on which lot the plan happens to use
    do ##class(MondayRush.Slack).Context(.model, .supply, .info, .base)
    set lots = [], iterator = model.lots.%GetIterator()
    while iterator.%GetNext(.key, .item) {
        if item.part = "PART008" do lots.%Push(item.uid)
    }
    do $$$AssertTrue(lots.%Size() > 0, "lots of PART008 are in stock")
    set digestBefore = ##class(MondayRush.Slack).PlanDigest()
    set iterator = lots.%GetIterator()
    while iterator.%GetNext(.key, .uid) {
        set held = ##class(MondayRush.Holds).Place(uid, "test", .code, .error)
        do $$$AssertEquals(code, 200)
    }
    set digestAfter = ##class(MondayRush.Slack).PlanDigest()
    set impact = ##class(MondayRush.Slack).Impact(digestBefore, digestAfter)
    do $$$AssertTrue(impact.ordersChanged.%Size() > 0, "some orders change verdict")
    set first = impact.ordersChanged.%Get(0)
    do $$$AssertEquals(first.from, "SHIPS_NOW")
    do $$$AssertEquals(first.to, "SHIPS_WHEN")
    do $$$AssertTrue(held.impact.ordersChanged.%Size() > 0, "the hold answer carries ordersChanged")
    do $$$AssertNotEquals(##class(MondayRush.StoreOrders).Current().summary.%ToJSON(), was, "the held lot changes the desk")
    set iterator = lots.%GetIterator()
    while iterator.%GetNext(.key, .uid) {
        do ##class(MondayRush.Holds).Release(uid, .code, .error)
    }
    do $$$AssertEquals(##class(MondayRush.StoreOrders).Current().summary.%ToJSON(), was, "release gives back the exact summary")
}

/// a settings change and a read: never the old desk
Method TestSettingsChangeNeverReadsAnOldDesk()
{
    set first = ##class(MondayRush.StoreOrders).Current().summary.%ToJSON()
    do $$$AssertStatusOK(##class(MondayRush.Config).SetMinDays(90))
    set strict = ##class(MondayRush.StoreOrders).Current().summary
    do $$$AssertEquals(strict.minDays, 90, "the desk reads the new day limit")
    do $$$AssertTrue(strict.verdicts.%Get("SHIPS_NOW").orders < ##class(%DynamicAbstractObject).%FromJSON(first).verdicts.%Get("SHIPS_NOW").orders, "fewer lots are usable, so fewer orders ship now")
    do $$$AssertStatusOK(##class(MondayRush.Config).SetMinDays(21))
    do $$$AssertEquals(##class(MondayRush.StoreOrders).Current().summary.%ToJSON(), first, "back to 21 days, back to the same desk")
}

/// what the desk ships now is a part of what the plan can pack, product by product
Method TestShipsNowIsWithinThePlan()
{
    set summary = ##class(MondayRush.StoreOrders).Current().summary
    set plan = ##class(MondayRush.Readiness).Report(##class(MondayRush.PlanData).Load(##class(MondayRush.Config).GetAsOf(), +##class(MondayRush.Config).GetMinDays()), ##class(MondayRush.Config).GetMode())
    set packable = plan.totals.buildableBaskets, byProduct = {}
    set iterator = plan.baskets.%GetIterator()
    while iterator.%GetNext(.key, .basket) {
        do byProduct.%Set(basket.productId, basket.buildable)
    }
    do $$$AssertTrue(summary.verdicts.%Get("SHIPS_NOW").baskets <= packable, "in total")
    set iterator = summary.shipsNowByProduct.%GetIterator()
    while iterator.%GetNext(.product, .units) {
        do $$$AssertTrue(units <= byProduct.%Get(product), product_": "_units_" ship now, the plan packs "_byProduct.%Get(product))
    }
}

/// the chat replies stay inside the message limit
Method TestWhatsAppOrderReplies()
{
    set orders = ##class(MondayRush.WhatsAppChat).Handle("t", "ORDERS")
    do $$$AssertTrue($length(orders) < 1000, "ORDERS fits: "_$length(orders))
    do $$$AssertTrue($length(orders, $char(10)) <= 5, "four lines or so")
    set first = ##class(MondayRush.StoreOrders).Current().rows.%Get(0)
    set one = ##class(MondayRush.WhatsAppChat).Handle("t", "ORDER "_$extract(first.orderId, 1, 8))
    do $$$AssertTrue($length(one) < 1000, "ORDER fits: "_$length(one))
    do $$$AssertTrue(one [ $extract(first.orderId, 1, 8), "it names the order")
    do $$$AssertTrue($length(one, $char(10)) <= 3, "two or three lines")
    set unknown = ##class(MondayRush.WhatsAppChat).Handle("t", "ORDER zzzzzz")
    do $$$AssertTrue(unknown [ "I do not know", "a friendly answer for an unknown id")
    do $$$AssertEquals($length(unknown, $char(10)), 1, "one line")
    do $$$AssertTrue($length(##class(MondayRush.WhatsAppChat).Help()) < 1000, "HELP fits")
    do $$$AssertTrue(##class(MondayRush.WhatsAppChat).Help() [ "ORDERS", "HELP lists ORDERS")
}

}
