/// tiny model: basket B ($100) = one part X ($10), supplier S. asOf 12-11, minDays 21
Class MondayRush.Tests.PlanModel
{

ClassMethod New() As %DynamicObject
{
    return {
        "asOf": "2026-12-11",
        "minDays": 21,
        "spread": "weekly",
        "includePast": 0,
        "elapsed": [],
        "demand": [],
        "products": {"B": {"name": "Basket", "unitPrice": 100}},
        "parts": {"X": {"name": "Part X", "unitCost": 10}},
        "bom": {"B": [{"part": "X", "quantity": 1}]},
        "lots": [],
        "poLines": [],
        "suppliers": {"S": {"name": "Supplier S", "delayDays": 3, "latePct": 10, "delivered": 10, "avgDaysLate": 3, "expectedDaysExact": 3, "leadDays": 5}},
        "partSuppliers": {"X": ["S"]}
    }
}

ClassMethod Demand(pModel As %DynamicObject, pId As %String, pDate As %String, pQuantity As %Integer, pProduct As %String = "B")
{
    set row = {"id": (pId), "product": (pProduct), "needDate": (pDate)}
    do row.%Set("quantity", pQuantity, "number")
    do pModel.demand.%Push(row)
}

ClassMethod Lot(pModel As %DynamicObject, pUid As %String, pExpires As %String, pQuantity As %Integer, pPart As %String = "X")
{
    set lot = {"uid": (pUid), "part": (pPart), "expires": (pExpires)}
    do lot.%Set("quantity", pQuantity, "number")
    do pModel.lots.%Push(lot)
}

// nothing shipped yet
ClassMethod Line(pModel As %DynamicObject, pLineId As %String, pRequested As %String, pQuantity As %Integer, pPart As %String = "X") As %DynamicObject
{
    set line = {"lineId": (pLineId), "poId": ("PO-"_pLineId), "part": (pPart), "supplier": "S", "requested": (pRequested), "shipments": []}
    do line.%Set("ordered", pQuantity, "number")
    do pModel.poLines.%Push(line)
    return line
}

// empty actual = still on the road
ClassMethod Shipment(pLine As %DynamicObject, pId As %String, pQuantity As %Integer, pEta As %String, pRequested As %String, pActual As %String = "")
{
    set shipment = {"id": (pId), "actual": (pActual), "eta": (pEta_" 09:00:00"), "requested": (pRequested_" 09:00:00")}
    do shipment.%Set("quantity", pQuantity, "number")
    do pLine.shipments.%Push(shipment)
}

}
